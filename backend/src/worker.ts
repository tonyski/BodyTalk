// Cloudflare Worker 入口。业务逻辑还是 app.ts；这里只做两件事：
// 1. 从 Worker 的环境变量组装配置；
// 2. 把设备记录、当日用量和用过的挑战放进一个 Durable Object（自带 SQLite，强一致），
//    所有边缘节点共用同一份计数，限额不会因为请求落到不同节点而被绕过。
import { DurableObject } from "cloudflare:workers";
import { createApp } from "./app.ts";
import type { AppConfig } from "./app.ts";
import { ConfigError, configFromEnv } from "./settings.ts";
import { isNewerSubscription, mergeDay, reserve, settle, subscriptionStats, summarize } from "./store.ts";
import type { DayStats, Device, Ledger, Reservation, Stats, Store, Subscription, UsageKind, UsageRow } from "./store.ts";

interface WorkerEnv {
  STORE: DurableObjectNamespace<StoreObject>;
  [name: string]: unknown;
}

/** 全部状态只在一个实例里：这个 App 的量级远到不了单个 Durable Object 的上限，换来的是计数绝对准确。 */
export class StoreObject extends DurableObject<WorkerEnv> implements Store {
  private readonly sql: SqlStorage;
  private latestDay = "";
  private readonly ledger: Ledger = {
    read: (day, scope, kind) => this.read(day, scope, kind),
    bump: (day, scope, kind, amount) => this.bump(day, scope, kind, amount),
  };

  constructor(ctx: DurableObjectState, env: WorkerEnv) {
    super(ctx, env);
    this.sql = ctx.storage.sql;
    this.sql.exec(`
      CREATE TABLE IF NOT EXISTS devices (id TEXT PRIMARY KEY, public_key TEXT, counter INTEGER NOT NULL, created_at TEXT NOT NULL);
      CREATE TABLE IF NOT EXISTS usage (day TEXT NOT NULL, id TEXT NOT NULL, kind TEXT NOT NULL, value INTEGER NOT NULL, PRIMARY KEY (day, id, kind));
      CREATE TABLE IF NOT EXISTS subscriptions (
        id TEXT PRIMARY KEY, until INTEGER NOT NULL, signed_at INTEGER NOT NULL,
        notification INTEGER NOT NULL, purchase_at INTEGER NOT NULL, revoked INTEGER NOT NULL DEFAULT 0
      );
      CREATE TABLE IF NOT EXISTS used_challenges (value TEXT PRIMARY KEY, expires_at INTEGER NOT NULL);
      CREATE TABLE IF NOT EXISTS daily_stats (day TEXT PRIMARY KEY, data TEXT NOT NULL);
    `);
    // 1.4 加的会员到期时间：老库里没有这一列
    const columns = this.sql.exec<{ name: string }>("PRAGMA table_info(devices)").toArray();
    if (!columns.some((column) => column.name === "pro_until")) {
      this.sql.exec("ALTER TABLE devices ADD COLUMN pro_until INTEGER");
    }
    if (!columns.some((column) => column.name === "subscription_id")) {
      this.sql.exec("ALTER TABLE devices ADD COLUMN subscription_id TEXT");
    }
    // 1.5 加的本地时区：老库里没有这两列，没有的设备按东八区算
    if (!columns.some((column) => column.name === "utc_offset")) {
      this.sql.exec("ALTER TABLE devices ADD COLUMN utc_offset INTEGER");
    }
    if (!columns.some((column) => column.name === "utc_offset_at")) {
      this.sql.exec("ALTER TABLE devices ADD COLUMN utc_offset_at INTEGER");
    }
    const subscriptionColumns = this.sql.exec<{ name: string }>("PRAGMA table_info(subscriptions)").toArray();
    if (!subscriptionColumns.some((column) => column.name === "revoked")) {
      this.sql.exec("ALTER TABLE subscriptions ADD COLUMN revoked INTEGER NOT NULL DEFAULT 0");
    }
  }

  private prune(day: string): void {
    if (day <= this.latestDay) return;
    // Keep yesterday for streams that started before midnight, and keep "lifetime" trial counters forever.
    // Only prune date-formatted daily rows (YYYY-MM-DD) and legacy weekly rows ("week:<Monday>").
    const previous = new Date(Date.parse(day) - 86_400_000).toISOString().slice(0, 10);
    const lastWeek = new Date(Date.parse(day) - 8 * 86_400_000).toISOString().slice(0, 10);
    // 删之前先把这些天汇总成合计留给运营统计，明细（哪台设备用了几次）照旧删掉
    this.archive(this.usageRows("day < ?", previous));
    this.sql.exec(
      "DELETE FROM usage WHERE (day GLOB '[0-9][0-9][0-9][0-9]-[0-9][0-9]-[0-9][0-9]' AND day < ?) OR day = 'trial' OR (day LIKE 'week:%' AND day < ?)",
      previous, `week:${lastWeek}`,
    );
    this.latestDay = day;
  }
  private usageRows(where: string, ...bindings: string[]): UsageRow[] {
    return this.sql
      .exec<{ day: string; id: string; kind: string; value: number }>(
        `SELECT day, id, kind, value FROM usage WHERE day GLOB '[0-9][0-9][0-9][0-9]-[0-9][0-9]-[0-9][0-9]' AND ${where}`, ...bindings,
      )
      .toArray();
  }

  /** 设备在某天是不是会员：按订阅（或老版本记的）到期时间 */
  private proChecker(): (id: string, day: string) => boolean {
    const until = new Map(
      this.sql
        .exec<{ id: string; until: number | null }>(
          `SELECT d.id, CASE WHEN d.subscription_id IS NULL THEN d.pro_until ELSE s.until END AS until
           FROM devices d LEFT JOIN subscriptions s ON d.subscription_id = s.id WHERE d.subscription_id IS NOT NULL OR d.pro_until IS NOT NULL`,
        )
        .toArray()
        .map((row) => [row.id, row.until ?? 0]),
    );
    return (id, day) => (until.get(id) ?? 0) > Date.parse(day);
  }

  private storedDay(day: string): DayStats | undefined {
    const row = this.sql.exec<{ data: string }>("SELECT data FROM daily_stats WHERE day = ?", day).toArray()[0];
    return row ? (JSON.parse(row.data) as DayStats) : undefined;
  }

  private archive(rows: UsageRow[]): void {
    if (rows.length === 0) return;
    for (const summary of summarize(rows, this.proChecker())) {
      const existing = this.storedDay(summary.day);
      const merged = existing ? mergeDay(existing, summary) : summary;
      this.sql.exec(
        "INSERT INTO daily_stats (day, data) VALUES (?, ?) ON CONFLICT (day) DO UPDATE SET data = excluded.data",
        merged.day, JSON.stringify(merged),
      );
    }
  }

  async getStats(since: string, now: number, offsetMs: number): Promise<Stats> {
    const byDay = new Map<string, DayStats>();
    const stored = this.sql.exec<{ data: string }>("SELECT data FROM daily_stats WHERE day >= ?", since).toArray();
    for (const { data } of stored) {
      const day = JSON.parse(data) as DayStats;
      byDay.set(day.day, day);
    }
    for (const live of summarize(this.usageRows("day >= ?", since), this.proChecker())) {
      const existing = byDay.get(live.day);
      byDay.set(live.day, existing ? mergeDay(existing, live) : live);
    }
    const subscriptions = this.sql
      .exec<{ id: string; until: number; signed_at: number; notification: number; purchase_at: number; revoked: number }>(
        "SELECT id, until, signed_at, notification, purchase_at, revoked FROM subscriptions",
      )
      .toArray()
      .map((row) => ({
        id: row.id, until: row.until, signedAt: row.signed_at, notification: row.notification === 1,
        purchaseAt: row.purchase_at, revoked: row.revoked === 1,
      }));
    return {
      days: [...byDay.values()].sort((a, b) => a.day.localeCompare(b.day)),
      subscriptions: subscriptionStats(subscriptions, now, offsetMs),
    };
  }

  private bump(day: string, id: string, kind: string, by: number): number {
    return this.sql
      .exec<{ value: number }>(
        "INSERT INTO usage (day, id, kind, value) VALUES (?, ?, ?, MAX(0, ?)) ON CONFLICT DO UPDATE SET value = MAX(0, value + ?) RETURNING value",
        day, id, kind, by, by,
      )
      .one().value;
  }

  private read(day: string, id: string, kind: string): number {
    return this.sql.exec<{ value: number }>("SELECT value FROM usage WHERE day = ? AND id = ? AND kind = ?", day, id, kind).toArray()[0]?.value ?? 0;
  }

  async getDevice(id: string): Promise<Device | undefined> {
    const row = this.sql
      .exec<{
        id: string; public_key: string | null; counter: number; created_at: string; pro_until: number | null;
        subscription_id: string | null; utc_offset: number | null; utc_offset_at: number | null;
      }>(
        `SELECT d.id, d.public_key, d.counter, d.created_at, d.subscription_id, d.utc_offset, d.utc_offset_at,
         CASE WHEN d.subscription_id IS NULL THEN d.pro_until ELSE s.until END AS pro_until
         FROM devices d LEFT JOIN subscriptions s ON d.subscription_id = s.id WHERE d.id = ?`, id,
      )
      .toArray()[0];
    if (!row) return undefined;
    return {
      id: row.id,
      publicKey: row.public_key ?? undefined,
      counter: row.counter,
      createdAt: row.created_at,
      proUntil: row.pro_until ?? undefined,
      subscriptionId: row.subscription_id ?? undefined,
      utcOffset: row.utc_offset ?? undefined,
      utcOffsetAt: row.utc_offset_at ?? undefined,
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

  private subscription(id: string): Subscription | undefined {
    const row = this.sql.exec<{ until: number; signed_at: number; notification: number; purchase_at: number; revoked: number }>(
      "SELECT until, signed_at, notification, purchase_at, revoked FROM subscriptions WHERE id = ?", id,
    ).toArray()[0];
    if (row) return { id, until: row.until, signedAt: row.signed_at, notification: row.notification === 1, purchaseAt: row.purchase_at, revoked: row.revoked === 1 };
  }

  private recordSubscription(subscription: Subscription): void {
    if (!isNewerSubscription(this.subscription(subscription.id), subscription)) return;
    this.sql.exec(
      `INSERT INTO subscriptions (id, until, signed_at, notification, purchase_at, revoked) VALUES (?, ?, ?, ?, ?, ?)
       ON CONFLICT (id) DO UPDATE SET until = excluded.until, signed_at = excluded.signed_at,
       notification = excluded.notification, purchase_at = excluded.purchase_at, revoked = excluded.revoked`,
      subscription.id, subscription.until, subscription.signedAt, Number(subscription.notification), subscription.purchaseAt,
      Number(subscription.revoked === true),
    );
  }

  async linkSubscription(deviceId: string, subscription: Subscription) {
    return this.ctx.storage.transactionSync(() => {
      const device = this.sql.exec<{ subscription_id: string | null }>(
        "SELECT subscription_id FROM devices WHERE id = ?", deviceId,
      ).toArray()[0];
      if (!device) return 0;
      this.recordSubscription(subscription);
      const next = this.subscription(subscription.id)!;
      const existing = device.subscription_id ? this.subscription(device.subscription_id) : undefined;
      if (existing && existing.id !== next.id && existing.until > next.until) return existing.until;
      this.sql.exec("UPDATE devices SET subscription_id = ?, pro_until = NULL WHERE id = ?", next.id, deviceId);
      return next.until;
    });
  }

  async updateSubscription(subscription: Subscription) {
    this.ctx.storage.transactionSync(() => this.recordSubscription(subscription));
  }

  async advanceCounter(id: string, counter: number) {
    return this.sql.exec("UPDATE devices SET counter = ? WHERE id = ? AND counter < ? RETURNING id", counter, id, counter).toArray().length === 1;
  }

  async setUtcOffset(id: string, offset: number, at: number) {
    this.sql.exec("UPDATE devices SET utc_offset = ?, utc_offset_at = ? WHERE id = ?", offset, at, id);
  }

  async deleteDevice(id: string) {
    this.sql.exec("DELETE FROM devices WHERE id = ?", id);
    this.sql.exec("DELETE FROM usage WHERE id = ?", id);
  }

  async countNewDevice(day: string) {
    this.prune(day);
    return this.bump(day, "*", "new_devices", 1);
  }

  async getUsage(day: string, scope: string, kind: UsageKind) {
    return this.read(day, scope, kind);
  }

  async reserveRequest(request: Reservation) {
    this.prune(request.day);
    return this.ctx.storage.transactionSync(() => reserve(this.ledger, request));
  }

  async settleRequest(request: Reservation, actual: number, refundRequest: boolean) {
    this.ctx.storage.transactionSync(() => settle(this.ledger, request, actual, refundRequest));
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
