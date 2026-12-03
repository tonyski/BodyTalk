// Cloudflare Worker 入口。业务逻辑还是 app.ts；这里只做两件事：
// 1. 从 Worker 的环境变量组装配置；
// 2. 把设备记录、当日用量和用过的挑战放进一个 Durable Object（自带 SQLite，强一致），
//    所有边缘节点共用同一份计数，限额不会因为请求落到不同节点而被绕过。
import { DurableObject } from "cloudflare:workers";
import { createApp } from "./app.ts";
import type { AppConfig } from "./app.ts";
import { ConfigError, configFromEnv } from "./settings.ts";
import type { Device, Store, TokenUsage, UsageKind } from "./store.ts";

interface WorkerEnv {
  STORE: DurableObjectNamespace<StoreObject>;
  [name: string]: unknown;
}

/** 全部状态只在一个实例里：这个 App 的量级远到不了单个 Durable Object 的上限，换来的是计数绝对准确。 */
export class StoreObject extends DurableObject<WorkerEnv> implements Store {
  private readonly sql: SqlStorage;
  /** 上次清理旧用量时的日期：换日后第一次写入时清掉前一天的记录 */
  private cleanedDay = "";

  constructor(ctx: DurableObjectState, env: WorkerEnv) {
    super(ctx, env);
    this.sql = ctx.storage.sql;
    this.sql.exec(`
      CREATE TABLE IF NOT EXISTS devices (id TEXT PRIMARY KEY, public_key TEXT, counter INTEGER NOT NULL, created_at TEXT NOT NULL);
      CREATE TABLE IF NOT EXISTS usage (day TEXT NOT NULL, id TEXT NOT NULL, kind TEXT NOT NULL, value INTEGER NOT NULL, PRIMARY KEY (day, id, kind));
      CREATE TABLE IF NOT EXISTS used_challenges (value TEXT PRIMARY KEY, expires_at INTEGER NOT NULL);
    `);
    // 1.4 加的会员到期时间：老库里没有这一列
    const columns = this.sql.exec<{ name: string }>("PRAGMA table_info(devices)").toArray();
    if (!columns.some((column) => column.name === "pro_until")) {
      this.sql.exec("ALTER TABLE devices ADD COLUMN pro_until INTEGER");
    }
  }

  /** 用量只保留当天。id 为 "*" 的行是所有设备合计（全局 token、新设备数）。 */
  private bump(day: string, id: string, kind: string, by: number): number {
    if (this.cleanedDay !== day) {
      this.sql.exec("DELETE FROM usage WHERE day <> ?", day);
      this.cleanedDay = day;
    }
    return this.sql
      .exec<{ value: number }>(
        "INSERT INTO usage (day, id, kind, value) VALUES (?, ?, ?, ?) ON CONFLICT DO UPDATE SET value = value + excluded.value RETURNING value",
        day, id, kind, by,
      )
      .one().value;
  }

  private read(day: string, id: string, kind: string): number {
    return this.sql.exec<{ value: number }>("SELECT value FROM usage WHERE day = ? AND id = ? AND kind = ?", day, id, kind).toArray()[0]?.value ?? 0;
  }

  async getDevice(id: string): Promise<Device | undefined> {
    const row = this.sql
      .exec<{ id: string; public_key: string | null; counter: number; created_at: string; pro_until: number | null }>(
        "SELECT * FROM devices WHERE id = ?", id,
      )
      .toArray()[0];
    if (!row) return undefined;
    return {
      id: row.id,
      publicKey: row.public_key ?? undefined,
      counter: row.counter,
      createdAt: row.created_at,
      proUntil: row.pro_until ?? undefined,
    };
  }

  async putDevice(device: Device) {
    // 不用 INSERT OR REPLACE：那样会把会员到期时间一起清掉
    this.sql.exec(
      `INSERT INTO devices (id, public_key, counter, created_at) VALUES (?, ?, ?, ?)
       ON CONFLICT (id) DO UPDATE SET public_key = excluded.public_key, counter = excluded.counter, created_at = excluded.created_at`,
      device.id, device.publicKey ?? null, device.counter, device.createdAt,
    );
  }

  async extendPro(id: string, until: number) {
    this.sql.exec("UPDATE devices SET pro_until = ? WHERE id = ? AND (pro_until IS NULL OR pro_until < ?)", until, id, until);
    return this.sql.exec<{ pro_until: number | null }>("SELECT pro_until FROM devices WHERE id = ?", id).toArray()[0]?.pro_until ?? 0;
  }

  async advanceCounter(id: string, counter: number) {
    return this.sql.exec("UPDATE devices SET counter = ? WHERE id = ? AND counter < ? RETURNING id", counter, id, counter).toArray().length === 1;
  }

  async deleteDevice(id: string) {
    this.sql.exec("DELETE FROM devices WHERE id = ?", id);
    this.sql.exec("DELETE FROM usage WHERE id = ?", id);
  }

  async countNewDevice(day: string) {
    return this.bump(day, "*", "new_devices", 1);
  }

  async consumeUsage(id: string, day: string, kind: UsageKind, limit: number) {
    if (this.cleanedDay !== day) {
      this.sql.exec("DELETE FROM usage WHERE day <> ?", day);
      this.cleanedDay = day;
    }
    if (this.read(day, id, kind) >= limit) return false;
    this.bump(day, id, kind, 1);
    return true;
  }

  async getTokens(id: string, day: string): Promise<TokenUsage> {
    return { device: this.read(day, id, "tokens"), global: this.read(day, "*", "tokens") };
  }

  async addTokens(id: string, day: string, tokens: number) {
    this.bump(day, id, "tokens", tokens);
    this.bump(day, "*", "tokens", tokens);
  }

  async useChallenge(challenge: string, expiresAt: number, now: number) {
    this.sql.exec("DELETE FROM used_challenges WHERE expires_at <= ?", now);
    const inserted = this.sql
      .exec("INSERT INTO used_challenges (value, expires_at) VALUES (?, ?) ON CONFLICT DO NOTHING RETURNING value", challenge, expiresAt)
      .toArray();
    return inserted.length === 1;
  }
}

export default {
  async fetch(request: Request, env: WorkerEnv, ctx: ExecutionContext): Promise<Response> {
    const stringEnv = Object.fromEntries(Object.entries(env).filter((entry): entry is [string, string] => typeof entry[1] === "string"));
    let config: AppConfig;
    try {
      config = configFromEnv(stringEnv);
    } catch (error) {
      if (!(error instanceof ConfigError)) throw error;
      console.error(error.message);
      return Response.json({ error: "misconfigured" }, { status: 500 });
    }

    // 用户在国内，Durable Object 放在亚太
    const stub = env.STORE.get(env.STORE.idFromName("global"), { locationHint: "apac" });
    const app = createApp({
      config,
      // RPC 存根的方法和 Store 接口一一对应
      store: stub as unknown as Store,
      waitUntil: (promise) => ctx.waitUntil(promise),
    });

    const response = await app(request);
    // 只记方法、路径和状态码；不记请求正文
    console.log(`${request.method} ${new URL(request.url).pathname} ${response.status}`);
    return response;
  },
};
