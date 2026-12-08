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
  if (ledger.read(countDay, countScope, kind) >= limit) return "daily_limit_reached";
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

  async useChallenge(challenge: string, expiresAt: number, now: number) {
    for (const [value, expires] of this.usedChallenges) {
      if (expires <= now) this.usedChallenges.delete(value);
    }
    if (this.usedChallenges.has(challenge)) return false;
    this.usedChallenges.set(challenge, expiresAt);
    return true;
  }
}
