export type UsageKind = "chat" | "review" | "plan" | "adjust" | "letter" | "followup" | "system" | "suggestions";

export interface Device {
  id: string;
  publicKey?: string;
  counter: number;
  createdAt: string;
  proUntil?: number;
  subscriptionId?: string;
  /** App 报上来的本地时区（分钟，东八区是 480）：每天、每周的次数按用户自己的零点和周一重置 */
  utcOffset?: number;
  /** 上次改时区的时间：限制改的频率，来回改系统时区刷不出额外次数 */
  utcOffsetAt?: number;
}

export interface Subscription {
  id: string;
  until: number;
  signedAt: number;
  /** App Store notifications are authoritative for the transaction they describe. */
  notification: boolean;
  purchaseAt: number;
  revoked?: boolean;
}

export interface Reservation {
  day: string;
  scope: string;
  countDay: string;
  countScope: string;
  kind: UsageKind;
  limit: number;
  tokens: number;
  globalLimit: number;
  deviceLimit?: number;
}

export type ReservationFailure = "global_budget_exhausted" | "daily_token_budget_reached" | "daily_limit_reached";

export interface Ledger {
  read(day: string, scope: string, kind: string): number;
  bump(day: string, scope: string, kind: string, amount: number): number;
}

/** The caller runs each operation in one storage transaction. */
export function reserve(ledger: Ledger, request: Reservation): ReservationFailure | undefined {
  const { day, scope, countDay, countScope, kind, limit, tokens, globalLimit, deviceLimit } = request;
  if (ledger.read(day, "*", "tokens") + tokens > globalLimit) return "global_budget_exhausted";
  if (deviceLimit !== undefined && ledger.read(day, scope, "tokens") + tokens > deviceLimit) {
    return "daily_token_budget_reached";
  }
  if (ledger.read(countDay, countScope, kind) >= limit) {
    // 只记全局的「碰到上限」次数，给运营看免费额度卡住了多少人，不记是哪台设备
    ledger.bump(day, "*", `limit:${kind}`, 1);
    return "daily_limit_reached";
  }
  ledger.bump(countDay, countScope, kind, 1);
  ledger.bump(day, scope, "tokens", tokens);
  ledger.bump(day, "*", "tokens", tokens);
}

export function settle(ledger: Ledger, request: Reservation, actual: number, refundRequest: boolean): void {
  const difference = actual - request.tokens;
  if (difference !== 0) {
    ledger.bump(request.day, request.scope, "tokens", difference);
    ledger.bump(request.day, "*", "tokens", difference);
  }
  if (refundRequest) {
    ledger.bump(request.countDay, request.countScope, request.kind, -1);
  }
}

export function isNewerSubscription(existing: Subscription | undefined, next: Subscription): boolean {
  if (!existing) return true;
  if (existing.purchaseAt !== next.purchaseAt) return next.purchaseAt > existing.purchaseAt;
  if (next.revoked && !existing.revoked && next.signedAt >= existing.signedAt) return true;
  if (existing.revoked && !next.revoked) {
    return next.until > 0 && next.notification && next.signedAt > existing.signedAt;
  }
  // A refreshed transaction can still lack the renewal state needed to grant a grace period.
  if (existing.notification !== next.notification) return next.notification;
  if (existing.signedAt !== next.signedAt) return next.signedAt > existing.signedAt;
  return next.until < existing.until;
}

/** usage 表里的一行：day 是日期或 lifetime 之类的键，id 是设备、会员范围或 "*"（全局） */
export interface UsageRow {
  day: string;
  id: string;
  kind: string;
  value: number;
}

/** 运营统计里的一天：只有合计数，不带设备 */
export interface DayStats {
  day: string;
  /** 当天新注册的设备（装了 App 并同意 AI 的人才会注册） */
  newDevices: number;
  /** 当天用过 AI 的设备数 */
  aiDevices: number;
  /** 其中是会员的 */
  aiProDevices: number;
  tokens: number;
  /** 各用途的请求次数（chat、plan、review……） */
  requests: Record<string, number>;
  /** 各用途碰到次数上限被拦下的次数 */
  limitHits: Record<string, number>;
}

export interface SubscriptionStats {
  /** 现在还在有效期内、没退款的订阅 */
  active: number;
  /** 后台见过的全部订阅（含已过期） */
  total: number;
  revoked: number;
  /** 每天新开始的订阅（按首次购买时间，北京时间的日期；含免费试用） */
  startedByDay: Record<string, number>;
}

export interface Stats {
  days: DayStats[];
  subscriptions: SubscriptionStats;
}

const DATE_KEY = /^\d{4}-\d{2}-\d{2}$/;

export function emptyDay(day: string): DayStats {
  return { day, newDevices: 0, aiDevices: 0, aiProDevices: 0, tokens: 0, requests: {}, limitHits: {} };
}

/** 把 usage 表里按日期记的行汇总成每天的合计；lifetime、week:、turn:、retry: 这些计数键不算 */
export function summarize(rows: UsageRow[], isPro: (id: string, day: string) => boolean): DayStats[] {
  const days = new Map<string, DayStats>();
  const active = new Map<string, Set<string>>();
  const add = (bucket: Record<string, number>, key: string, value: number) => {
    bucket[key] = (bucket[key] ?? 0) + value;
  };
  for (const { day, id, kind, value } of rows) {
    if (!DATE_KEY.test(day) || id.startsWith("turn:") || id.startsWith("retry:")) continue;
    const stats = days.get(day) ?? emptyDay(day);
    days.set(day, stats);
    if (id === "*") {
      if (kind === "new_devices") stats.newDevices += value;
      else if (kind === "tokens") stats.tokens += value;
      else if (kind.startsWith("limit:")) add(stats.limitHits, kind.slice(6), value);
    } else if (kind === "tokens") {
      const ids = active.get(day) ?? new Set<string>();
      active.set(day, ids);
      ids.add(id);
    } else {
      add(stats.requests, kind, value);
    }
  }
  for (const [day, ids] of active) {
    const stats = days.get(day)!;
    stats.aiDevices = ids.size;
    stats.aiProDevices = [...ids].filter((id) => id.startsWith("pro:") || isPro(id, day)).length;
  }
  return [...days.values()].sort((a, b) => a.day.localeCompare(b.day));
}

/** 同一天先归档了一部分、后来又补进来的，按项相加 */
export function mergeDay(a: DayStats, b: DayStats): DayStats {
  const sum = (x: Record<string, number>, y: Record<string, number>) => {
    const out = { ...x };
    for (const [key, value] of Object.entries(y)) out[key] = (out[key] ?? 0) + value;
    return out;
  };
  return {
    day: a.day,
    newDevices: a.newDevices + b.newDevices,
    aiDevices: a.aiDevices + b.aiDevices,
    aiProDevices: a.aiProDevices + b.aiProDevices,
    tokens: a.tokens + b.tokens,
    requests: sum(a.requests, b.requests),
    limitHits: sum(a.limitHits, b.limitHits),
  };
}

export function subscriptionStats(subscriptions: Subscription[], now: number, offsetMs: number): SubscriptionStats {
  const startedByDay: Record<string, number> = {};
  for (const { purchaseAt } of subscriptions) {
    const day = new Date(purchaseAt + offsetMs).toISOString().slice(0, 10);
    startedByDay[day] = (startedByDay[day] ?? 0) + 1;
  }
  return {
    active: subscriptions.filter((item) => item.until > now && !item.revoked).length,
    total: subscriptions.length,
    revoked: subscriptions.filter((item) => item.revoked).length,
    startedByDay,
  };
}

export interface Store {
  getDevice(id: string): Promise<Device | undefined>;
  putDevice(device: Device): Promise<void>;
  deleteDevice(id: string): Promise<void>;
  linkSubscription(deviceId: string, subscription: Subscription): Promise<number>;
  updateSubscription(subscription: Subscription): Promise<void>;
  advanceCounter(id: string, counter: number): Promise<boolean>;
  setUtcOffset(id: string, offset: number, at: number): Promise<void>;
  countNewDevice(day: string): Promise<number>;
  getUsage(day: string, scope: string, kind: UsageKind): Promise<number>;
  reserveRequest(request: Reservation): Promise<ReservationFailure | undefined>;
  settleRequest(request: Reservation, actual: number, refundRequest: boolean): Promise<void>;
  useChallenge(challenge: string, expiresAt: number, now: number): Promise<boolean>;
  /** 运营统计：since 这天（含）以后每天的合计和订阅概况，不含任何设备标识 */
  getStats(since: string, now: number, offsetMs: number): Promise<Stats>;
}

export class MemoryStore implements Store {
  private devices = new Map<string, Device>();
  private subscriptions = new Map<string, Subscription>();
  private usage = new Map<string, Map<string, Map<string, number>>>();
  private usedChallenges = new Map<string, number>();

  private ledger: Ledger = {
    read: (day, scope, kind) => this.usage.get(day)?.get(scope)?.get(kind) ?? 0,
    bump: (day, scope, kind, amount) => {
      const scopes = this.usage.get(day) ?? new Map<string, Map<string, number>>();
      this.usage.set(day, scopes);
      const kinds = scopes.get(scope) ?? new Map<string, number>();
      scopes.set(scope, kinds);
      const value = Math.max(0, (kinds.get(kind) ?? 0) + amount);
      kinds.set(kind, value);
      return value;
    },
  };

  async getDevice(id: string) {
    const device = this.devices.get(id);
    if (!device) return undefined;
    const subscription = device.subscriptionId ? this.subscriptions.get(device.subscriptionId) : undefined;
    return { ...device, proUntil: subscription?.until ?? device.proUntil };
  }

  async putDevice(device: Device) {
    this.devices.set(device.id, { ...this.devices.get(device.id), ...device });
  }

  private recordSubscription(subscription: Subscription) {
    if (isNewerSubscription(this.subscriptions.get(subscription.id), subscription)) {
      this.subscriptions.set(subscription.id, subscription);
    }
  }

  async linkSubscription(id: string, subscription: Subscription) {
    const device = this.devices.get(id);
    if (!device) return 0;
    this.recordSubscription(subscription);
    const existing = device.subscriptionId ? this.subscriptions.get(device.subscriptionId) : undefined;
    const next = this.subscriptions.get(subscription.id)!;
    if (existing && existing.id !== next.id && existing.until > next.until) return existing.until;
    device.subscriptionId = next.id;
    return next.until;
  }

  async updateSubscription(subscription: Subscription) {
    this.recordSubscription(subscription);
  }

  async advanceCounter(id: string, counter: number) {
    const device = this.devices.get(id);
    if (!device || counter <= device.counter) return false;
    device.counter = counter;
    return true;
  }

  async setUtcOffset(id: string, offset: number, at: number) {
    const device = this.devices.get(id);
    if (device) Object.assign(device, { utcOffset: offset, utcOffsetAt: at });
  }

  async deleteDevice(id: string) {
    this.devices.delete(id);
    for (const scopes of this.usage.values()) scopes.delete(id);
  }

  async countNewDevice(day: string) {
    return this.ledger.bump(day, "*", "new_devices", 1);
  }

  async getUsage(day: string, scope: string, kind: UsageKind) {
    return this.ledger.read(day, scope, kind);
  }

  async getTokens(id: string, day: string) {
    return { device: this.ledger.read(day, id, "tokens"), global: this.ledger.read(day, "*", "tokens") };
  }

  async reserveRequest(request: Reservation) {
    return reserve(this.ledger, request);
  }

  async settleRequest(request: Reservation, actual: number, refundRequest: boolean) {
    settle(this.ledger, request, actual, refundRequest);
  }

  async getStats(since: string, now: number, offsetMs: number): Promise<Stats> {
    const rows: UsageRow[] = [];
    for (const [day, scopes] of this.usage) {
      for (const [id, kinds] of scopes) for (const [kind, value] of kinds) rows.push({ day, id, kind, value });
    }
    const isPro = (id: string, day: string) => {
      const device = this.devices.get(id);
      const subscription = device?.subscriptionId ? this.subscriptions.get(device.subscriptionId) : undefined;
      return (subscription?.until ?? device?.proUntil ?? 0) > Date.parse(day);
    };
    return {
      days: summarize(rows, isPro).filter((item) => item.day >= since),
      subscriptions: subscriptionStats([...this.subscriptions.values()], now, offsetMs),
    };
  }

  async useChallenge(challenge: string, expiresAt: number, now: number) {
    for (const [value, expires] of this.usedChallenges) {
      if (expires <= now) this.usedChallenges.delete(value);
    }
    if (this.usedChallenges.has(challenge)) return false;
    this.usedChallenges.set(challenge, expiresAt);
    return true;
  }
}
