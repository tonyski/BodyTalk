// 后台只存两样东西：设备的匿名标识（App Attest 的 keyId 和公钥）和当日用量。
// 不存健康摘要，不存对话内容，也没有账号。
import { mkdir, readFile, rename, writeFile } from "node:fs/promises";
import { dirname } from "node:path";

/** chat = 用户的一次提问；followup = 同一次提问里查完数据后的后续轮次；system = 天气文案和周日来信 */
export type UsageKind = "chat" | "followup" | "system";

export interface Device {
  /** App Attest 的 keyId（base64） */
  id: string;
  /** 设备公钥（PEM）；开发联调用的免验证设备没有 */
  publicKey?: string;
  /** 最近一次 assertion 的计数器，用于防重放 */
  counter: number;
  createdAt: string;
}

export interface TokenUsage {
  device: number;
  global: number;
}

export interface Store {
  getDevice(id: string): Promise<Device | undefined>;
  putDevice(device: Device): Promise<void>;
  deleteDevice(id: string): Promise<void>;
  /** 计数器比库里的大才更新，返回是否更新了（原子操作，防止并发请求重复使用同一个计数器） */
  advanceCounter(id: string, counter: number): Promise<boolean>;
  /** 当天新注册的设备数 +1，返回加完后的数量 */
  countNewDevice(day: string): Promise<number>;
  /** 当日该类请求 +1，返回加完后的次数 */
  incrementUsage(id: string, day: string, kind: UsageKind): Promise<number>;
  getTokens(id: string, day: string): Promise<TokenUsage>;
  /** 记下这次请求实际用掉的 token（设备和全局各加一份） */
  addTokens(id: string, day: string, tokens: number): Promise<void>;
  /** 记下这个挑战已用过（记到 `expiresAt` 为止，顺手清掉 `now` 之前过期的）。之前没用过返回 true。 */
  useChallenge(challenge: string, expiresAt: number, now: number): Promise<boolean>;
}

interface DayUsage {
  requests: Record<string, Partial<Record<UsageKind, number>>>;
  tokens: Record<string, number>;
  globalTokens: number;
  newDevices: number;
}

interface Data {
  devices: Record<string, Device>;
  /** 只保留当天 */
  usage: Record<string, DayUsage>;
}

export class MemoryStore implements Store {
  protected data: Data = { devices: {}, usage: {} };

  /** 取当天的用量记录；过了一天就丢掉旧的 */
  private day(day: string): DayUsage {
    for (const key of Object.keys(this.data.usage)) {
      if (key !== day) delete this.data.usage[key];
    }
    return (this.data.usage[day] ??= { requests: {}, tokens: {}, globalTokens: 0, newDevices: 0 });
  }

  async getDevice(id: string) {
    return this.data.devices[id];
  }

  async putDevice(device: Device) {
    this.data.devices[device.id] = device;
    await this.persist();
  }

  async advanceCounter(id: string, counter: number) {
    const device = this.data.devices[id];
    if (!device || counter <= device.counter) return false;
    device.counter = counter;
    await this.persist();
    return true;
  }

  async deleteDevice(id: string) {
    delete this.data.devices[id];
    for (const usage of Object.values(this.data.usage)) {
      delete usage.requests[id];
      delete usage.tokens[id];
    }
    await this.persist();
  }

  async countNewDevice(day: string) {
    const usage = this.day(day);
    usage.newDevices += 1;
    await this.persist();
    return usage.newDevices;
  }

  async incrementUsage(id: string, day: string, kind: UsageKind) {
    const counts = (this.day(day).requests[id] ??= {});
    const next = (counts[kind] ?? 0) + 1;
    counts[kind] = next;
    await this.persist();
    return next;
  }

  async getTokens(id: string, day: string) {
    const usage = this.day(day);
    return { device: usage.tokens[id] ?? 0, global: usage.globalTokens };
  }

  async addTokens(id: string, day: string, tokens: number) {
    const usage = this.day(day);
    usage.tokens[id] = (usage.tokens[id] ?? 0) + tokens;
    usage.globalTokens += tokens;
    await this.persist();
  }

  // 用过的挑战只放内存：进程重启后清空，但挑战本身 5 分钟就过期，影响不大
  private usedChallenges = new Map<string, number>();

  async useChallenge(challenge: string, expiresAt: number, now: number) {
    for (const [value, expires] of this.usedChallenges) {
      if (expires <= now) this.usedChallenges.delete(value);
    }
    if (this.usedChallenges.has(challenge)) return false;
    this.usedChallenges.set(challenge, expiresAt);
    return true;
  }

  protected async persist(): Promise<void> {}
}

/** 单实例部署用的 JSON 文件存储。多实例或云函数无持久磁盘时，请用数据库实现 Store。 */
export class FileStore extends MemoryStore {
  private queue: Promise<void> = Promise.resolve();
  private readonly path: string;

  private constructor(path: string) {
    super();
    this.path = path;
  }

  static async open(path: string): Promise<FileStore> {
    const store = new FileStore(path);
    try {
      store.data = JSON.parse(await readFile(path, "utf8")) as Data;
    } catch {
      // 文件还不存在：从空开始
    }
    return store;
  }

  protected override persist(): Promise<void> {
    this.queue = this.queue.then(async () => {
      await mkdir(dirname(this.path), { recursive: true });
      const tmp = `${this.path}.tmp`;
      await writeFile(tmp, JSON.stringify(this.data));
      await rename(tmp, this.path);
    });
    return this.queue;
  }
}
