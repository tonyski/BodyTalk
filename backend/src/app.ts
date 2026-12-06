// 只做四件事：确认请求来自真实设备上的本 App、认订阅、按设备限额、带上 DeepSeek Key 转发并流式返回。
// 没有账号。不存也不记录请求正文。
import { createHmac, randomBytes, timingSafeEqual } from "node:crypto";
import { verifyAssertion, verifyAttestation } from "./attest.ts";
import type { AttestConfig } from "./attest.ts";
import { planValidation, usablePlan } from "./plan.ts";
import { signSession, verifySession } from "./session.ts";
import { getSubscriptionStatus, verifyNotification, verifySubscription } from "./storekit.ts";
import type { StoreKitConfig } from "./storekit.ts";
import type { Device, Reservation, Store, UsageKind } from "./store.ts";

export interface AppConfig {
  deepSeekApiKey: string;
  deepSeekModel: string;
  deepSeekBaseUrl: string;
  sessionSecret: string;
  attest: AttestConfig;
  /** 仅本地联调：接受 attestation / assertion 为 "dev" 的免验证设备。正式环境必须关闭。 */
  allowDevAttestation: boolean;
  storeKit: StoreKitConfig;
  /** 每台设备每天的提问次数（免费） */
  dailyChatLimit: number;
  /** 会员每天的提问次数 */
  dailyChatLimitPro: number;
  dailyPlanLimitPro: number;
  dailyTokensReservedPro: number;
  /** 天气文案和周日来信不计入提问次数，但有一个兜底上限 */
  dailySystemLimit: number;
  /** 每台设备每天的 token 预算（输入 + 输出，按上游返回的实际用量累计） */
  dailyTokensPerDevice: number;
  /** 会员每台设备每天的 token 预算 */
  dailyTokensPerDevicePro: number;
  /** 所有设备合计的每天 token 预算：总闸，保证一天的花费有上限 */
  dailyTokensGlobal: number;
  /** 每天最多接受多少台新设备注册：重装 App 会得到一个新设备，这是防止靠重装绕过限额的闸 */
  dailyNewDevices: number;
  /** 单次回答的 token 上限 */
  maxTokens: number;
}

export interface AppDeps {
  config: AppConfig;
  store: Store;
  fetch?: typeof fetch;
  now?: () => number;
  /** 云函数平台（如 Cloudflare Workers）用：响应结束后还要把记账做完 */
  waitUntil?: (promise: Promise<unknown>) => void;
}

const errorMessage = (error: unknown) => (error instanceof Error ? error.message : String(error));

const json = (status: number, body: unknown) =>
  new Response(JSON.stringify(body), { status, headers: { "content-type": "application/json; charset=utf-8" } });

const MAX_BODY_BYTES = 64 * 1024;
const MAX_MESSAGES = 40;
const CHALLENGE_TTL_MS = 5 * 60 * 1000;
const BEIJING_OFFSET_MS = 8 * 60 * 60 * 1000;
const DAY_MS = 86_400_000;
const TURN_TTL_MS = 5 * 60 * 1000;
const FREE_WEEKLY_PLANS = 1;

export function createApp(deps: AppDeps): (request: Request) => Promise<Response> {
  const { config, store } = deps;
  const fetchImpl = deps.fetch ?? fetch;
  const now = deps.now ?? Date.now;
  const quotaDay = (time: number) => new Date(time + BEIJING_OFFSET_MS).toISOString().slice(0, 10);
  const today = () => quotaDay(now());
  /** 免费 AI 排课按北京时间的周（周一起）计一次：返回计数键和下周一零点 */
  const freePlanWeek = (time: number) => {
    const dayIndex = Math.floor((time + BEIJING_OFFSET_MS) / DAY_MS);
    const monday = dayIndex - ((dayIndex + 3) % 7);
    return {
      key: `week:${new Date(monday * DAY_MS).toISOString().slice(0, 10)}`,
      resetAt: (monday + 7) * DAY_MS - BEIJING_OFFSET_MS,
    };
  };
  const scopeFor = (device: Device, pro: boolean) => pro && device.subscriptionId ? `pro:${device.subscriptionId}` : device.id;
  const turnSecret = `${config.sessionSecret}:turn`;

  function turnClaims(request: Request, deviceId: string) {
    const token = request.headers.get("x-bodytalk-turn");
    if (!token || token.length > 1024) return null;
    const claims = verifySession(token, turnSecret, now());
    if (!claims) return null;
    const [owner, turnId, started] = claims.split("\n");
    const startedAt = Number(started);
    if (owner !== deviceId || !turnId || !Number.isFinite(startedAt) || now() - startedAt > TURN_TTL_MS) return null;
    return { turnId, day: quotaDay(startedAt) };
  }

  async function quota(device: Device) {
    const time = now();
    const day = quotaDay(time);
    const pro = (device.proUntil ?? 0) > time;
    const scope = scopeFor(device, pro);
    const questionsLimit = pro ? config.dailyChatLimitPro : config.dailyChatLimit;
    const plansLimit = pro ? config.dailyPlanLimitPro : FREE_WEEKLY_PLANS;
    const week = freePlanWeek(time);
    const resetAt = (Math.floor((time + BEIJING_OFFSET_MS) / DAY_MS) + 1) * DAY_MS - BEIJING_OFFSET_MS;
    const [questions, plans] = await Promise.all([
      store.getUsage(day, scope, "chat"),
      store.getUsage(pro ? day : week.key, scope, "plan"),
    ]);
    return {
      pro, questionsLimit, questionsRemaining: Math.max(0, questionsLimit - questions),
      plansLimit, plansRemaining: Math.max(0, plansLimit - plans),
      freeQuestionsLimit: config.dailyChatLimit, memberQuestionsLimit: config.dailyChatLimitPro,
      memberPlansLimit: config.dailyPlanLimitPro,
      resetAt,
      // 免费的 AI 排课每周一重置，会员的每天重置
      plansResetAt: pro ? resetAt : week.resetAt,
    };
  }

  // 一次性挑战，5 分钟内有效，用过即废。格式是「随机数.过期时间.签名」：发出时不用存储，
  // 用的时候先验签名和过期时间，通过了才在 store 里记一笔「已用过」。
  // 这样不需要登录的 GET /attest/challenge 不碰存储，伪造的挑战也碰不到存储。
  const signChallenge = (body: string) =>
    createHmac("sha256", config.sessionSecret).update(`challenge:${body}`).digest();

  function issueChallenge(): string {
    const body = `${randomBytes(32).toString("base64url")}.${now() + CHALLENGE_TTL_MS}`;
    return `${body}.${signChallenge(body).toString("base64url")}`;
  }

  async function consumeChallenge(challenge: string): Promise<boolean> {
    const parts = challenge.split(".");
    if (challenge.length > 128 || parts.length !== 3) return false;
    const body = `${parts[0]}.${parts[1]}`;
    const given = Buffer.from(parts[2]!, "base64url");
    const expected = signChallenge(body);
    if (given.length !== expected.length || !timingSafeEqual(given, expected)) return false;
    const expiresAt = Number(parts[1]);
    if (!(expiresAt > now())) return false;
    return store.useChallenge(challenge, expiresAt, now());
  }

  function authenticate(request: Request): string | null {
    const header = request.headers.get("authorization") ?? "";
    if (!header.startsWith("Bearer ")) return null;
    return verifySession(header.slice(7), config.sessionSecret, now());
  }

  /** 读 JSON 请求体；超过上限就中途放弃，不把整个超大请求读进内存。 */
  async function readJson(request: Request): Promise<Record<string, unknown> | null> {
    if (Number(request.headers.get("content-length") ?? 0) > MAX_BODY_BYTES) return null;
    const reader = request.body?.getReader();
    if (!reader) return null;
    const chunks: Uint8Array[] = [];
    let size = 0;
    for (;;) {
      const { done, value } = await reader.read();
      if (done) break;
      size += value.byteLength;
      if (size > MAX_BODY_BYTES) {
        await reader.cancel();
        return null;
      }
      chunks.push(value);
    }
    try {
      const value: unknown = JSON.parse(Buffer.concat(chunks).toString("utf8"));
      return value && typeof value === "object" && !Array.isArray(value) ? (value as Record<string, unknown>) : null;
    } catch {
      return null;
    }
  }

  const session = (deviceId: string) => json(200, { token: signSession(deviceId, config.sessionSecret, now()) });

  /** 新设备注册：验证 attestation，记下公钥。 */
  async function register(request: Request): Promise<Response> {
    const body = await readJson(request);
    const keyId = body?.keyId;
    const attestation = body?.attestation;
    const challenge = body?.challenge;
    if (typeof keyId !== "string" || keyId.length > 128 || typeof attestation !== "string" || typeof challenge !== "string") {
      return json(400, { error: "invalid_body" });
    }
    if (!(await consumeChallenge(challenge))) return json(400, { error: "invalid_challenge" });

    let publicKey: string | undefined;
    if (attestation === "dev") {
      if (!config.allowDevAttestation) return json(401, { error: "attestation_failed" });
    } else {
      try {
        const verified = verifyAttestation(
          config.attest,
          { attestation: Buffer.from(attestation, "base64"), keyId, challenge },
          new Date(now()),
        );
        publicKey = verified.publicKey;
      } catch (error) {
        // 只记失败原因（如「nonce 不匹配」），不记请求内容
        console.warn(`attestation 验证失败：${errorMessage(error)}`);
        return json(401, { error: "attestation_failed" });
      }
    }

    if (!(await store.getDevice(keyId))) {
      if ((await store.countNewDevice(today())) > config.dailyNewDevices) {
        return json(503, { error: "registration_paused" });
      }
    }
    await store.putDevice({ id: keyId, publicKey, counter: 0, createdAt: new Date(now()).toISOString() });
    return session(keyId);
  }

  /** 已注册的设备换新的会话令牌：验证 assertion。 */
  async function renew(request: Request): Promise<Response> {
    const body = await readJson(request);
    const keyId = body?.keyId;
    const assertion = body?.assertion;
    const challenge = body?.challenge;
    if (typeof keyId !== "string" || typeof assertion !== "string" || typeof challenge !== "string") {
      return json(400, { error: "invalid_body" });
    }
    if (!(await consumeChallenge(challenge))) return json(400, { error: "invalid_challenge" });

    const device = await store.getDevice(keyId);
    // 404 告诉 App：这台设备后台不认识（比如记录被清了），需要重新注册
    if (!device) return json(404, { error: "unknown_device" });

    if (!device.publicKey) {
      if (!config.allowDevAttestation || assertion !== "dev") return json(401, { error: "assertion_failed" });
      return session(keyId);
    }
    try {
      const { counter } = verifyAssertion(config.attest, {
        assertion: Buffer.from(assertion, "base64"),
        clientData: Buffer.from(challenge),
        publicKey: device.publicKey,
        previousCounter: device.counter,
      });
      // 只有计数器确实比库里大才算数：两个请求同时拿同一份旧记录验证通过时，只有一个能写进去
      if (!(await store.advanceCounter(keyId, counter))) throw new Error("计数器没有递增");
    } catch (error) {
      console.warn(`assertion 验证失败：${errorMessage(error)}`);
      return json(401, { error: "assertion_failed" });
    }
    return session(keyId);
  }

  /** App 上报订阅凭证（启动时、买完、续费后）：验证通过就记下这台设备的会员到期时间。 */
  async function subscription(request: Request): Promise<Response> {
    const deviceId = authenticate(request);
    if (!deviceId || !(await store.getDevice(deviceId))) return json(401, { error: "unauthorized" });
    const body = await readJson(request);
    const transaction = body?.transaction;
    if (typeof transaction !== "string" || transaction.length > 32 * 1024) return json(400, { error: "invalid_body" });
    let verified: ReturnType<typeof verifySubscription>;
    try {
      verified = verifySubscription(config.storeKit, transaction);
    } catch (error) {
      console.warn(`订阅凭证验证失败：${errorMessage(error)}`);
      return json(400, { error: "invalid_transaction" });
    }
    let entitlement = verified.entitlement;
    if (config.storeKit.serverAPI && verified.environment !== "Xcode" && !entitlement.revoked) {
      try {
        entitlement = await getSubscriptionStatus(config.storeKit, verified, fetchImpl, now());
      } catch {
        return json(503, { error: "subscription_status_unavailable" });
      }
    }
    const until = await store.linkSubscription(deviceId, entitlement);
    const device = await store.getDevice(deviceId);
    if (!device) return json(401, { error: "unauthorized" });
    return json(200, { ...(await quota(device)), until });
  }

  async function subscriptionNotification(request: Request): Promise<Response> {
    const body = await readJson(request);
    if (typeof body?.signedPayload !== "string") return json(400, { error: "invalid_body" });
    let entitlement: Awaited<ReturnType<typeof verifyNotification>>;
    try {
      entitlement = verifyNotification(config.storeKit, body.signedPayload);
    } catch {
      return json(400, { error: "invalid_notification" });
    }
    if (entitlement) await store.updateSubscription(entitlement);
    return new Response(null, { status: 204 });
  }

  async function chat(request: Request): Promise<Response> {
    const deviceId = authenticate(request);
    const device = deviceId ? await store.getDevice(deviceId) : undefined;
    if (!deviceId || !device) return json(401, { error: "unauthorized" });
    const startedAt = now();
    const pro = (device.proUntil ?? 0) > startedAt;
    const chatLimit = pro ? config.dailyChatLimitPro : config.dailyChatLimit;
    const tokensPerDevice = pro ? config.dailyTokensPerDevicePro : config.dailyTokensPerDevice;

    const body = await readJson(request);
    if (!body || !Array.isArray(body.messages) || body.messages.length === 0 || body.messages.length > MAX_MESSAGES) {
      return json(400, { error: "invalid_body" });
    }

    const day = quotaDay(startedAt);
    const scope = scopeFor(device, pro);
    const purpose = request.headers.get("x-bodytalk-purpose");
    // 追问只认首轮签发的 turn 令牌（每轮最多 3 次），不能用来绕开每天的提问次数
    const isFollowup = purpose === "tool-followup" || purpose === "chat-followup";
    const turn = isFollowup ? turnClaims(request, deviceId) : null;
    if (isFollowup && !turn) return json(400, { error: "invalid_turn" });
    const kind: UsageKind = purpose === "chat" || purpose === "ask"
      ? "chat"
      : purpose === "plan"
        ? "plan"
        : isFollowup
          ? "followup"
          : purpose === "suggestions" ? "suggestions" : "system";
    const limits = {
      chat: chatLimit,
      plan: pro ? config.dailyPlanLimitPro : FREE_WEEKLY_PLANS,
      followup: 3,
      suggestions: Math.max(chatLimit, 20),
      system: config.dailySystemLimit,
    };

    const maxTokens = Math.min(
      typeof body.max_tokens === "number" && Number.isInteger(body.max_tokens) && body.max_tokens > 0 ? body.max_tokens : config.maxTokens,
      config.maxTokens,
    );
    const isStream = body.stream === true;
    const upstreamBody: Record<string, unknown> = {
      model: config.deepSeekModel,
      messages: body.messages,
      stream: isStream,
      max_tokens: maxTokens,
      thinking: { type: "disabled" },
    };
    if (isStream) upstreamBody.stream_options = { include_usage: true };
    if (Array.isArray(body.tools)) upstreamBody.tools = body.tools;
    if (body.response_format && typeof body.response_format === "object") {
      upstreamBody.response_format = body.response_format;
    }
    const validation = kind === "plan" ? planValidation(body.plan_validation) : undefined;
    if (kind === "plan" && body.plan_validation !== undefined && (isStream || !validation)) {
      return json(400, { error: "invalid_plan_validation" });
    }
    const payload = JSON.stringify(upstreamBody);
    const tokens = Buffer.byteLength(payload) + body.messages.length * 16 + 64 + maxTokens;
    const reservation: Reservation = {
      day, scope, kind, tokens, limit: limits[kind],
      countDay: turn?.day ?? (kind === "plan" && !pro ? freePlanWeek(startedAt).key : day),
      countScope: turn ? `turn:${deviceId}:${turn.turnId}` : scope,
      globalLimit: config.dailyTokensGlobal - (pro ? 0 : config.dailyTokensReservedPro),
      deviceLimit: kind === "system" ? undefined : tokensPerDevice,
    };
    const blocked = await store.reserveRequest(reservation);
    if (blocked === "global_budget_exhausted") return json(503, { error: blocked });
    if (blocked) {
      const error = kind === "plan" && !pro && blocked === "daily_limit_reached" ? "plan_membership_required" : blocked;
      return Response.json({ error, limit: limits[kind], ...(await quota(device)) }, {
        status: 429,
        headers: { "x-bodytalk-error": error, "x-bodytalk-is-pro": String(pro), "cache-control": "no-store" },
      });
    }

    let upstream: Response;
    try {
      upstream = await fetchImpl(`${config.deepSeekBaseUrl}/chat/completions`, {
        method: "POST",
        headers: { "content-type": "application/json", authorization: `Bearer ${config.deepSeekApiKey}` },
        body: payload,
        signal: request.signal,
      });
    } catch {
      // The provider may have started processing. Keep the reserved tokens, refund the user-facing request.
      await store.settleRequest(reservation, reservation.tokens, true);
      return json(502, { error: "upstream_unreachable" });
    }
    if (!upstream.ok || !upstream.body) {
      await upstream.body?.cancel().catch(() => {});
      await store.settleRequest(reservation, 0, true);
      return json(502, { error: "upstream_error", status: upstream.status });
    }

    if (kind === "plan" && !isStream) {
      let billed = reservation.tokens;
      let raw: string;
      try {
        raw = await upstream.text();
        const result = JSON.parse(raw) as {
          choices?: Array<{ finish_reason?: string; message?: { content?: string } }>;
          usage?: { total_tokens?: number };
        };
        const total = result.usage?.total_tokens;
        if (total !== undefined && Number.isSafeInteger(total) && total >= 0) billed = total;
        const choice = result.choices?.[0];
        const contents = JSON.parse(choice?.message?.content ?? "") as { days?: unknown };
        if (choice?.finish_reason === "length" || !usablePlan(contents?.days, validation)) {
          throw new Error("Incomplete AI plan");
        }
      } catch {
        await store.settleRequest(reservation, billed, true);
        return json(502, { error: "upstream_invalid_plan" });
      }
      await store.settleRequest(reservation, billed, false);
      return new Response(raw, {
        status: 200,
        headers: { "content-type": "application/json; charset=utf-8", "cache-control": "no-store" },
      });
    }

    const decoder = new TextDecoder();
    const reader = upstream.body.getReader();
    let pending = "";
    let actual: number | undefined;
    let recording: Promise<void> | undefined;
    function readUsage(value: string): void {
      try {
        const response: { usage?: { total_tokens?: number } } = JSON.parse(value);
        const total = response?.usage?.total_tokens;
        if (total !== undefined && Number.isSafeInteger(total) && total >= 0) actual = total;
      } catch {
        // Truncated chunks or a terminal [DONE] marker carry no usage.
      }
    }
    function record(refund = false): Promise<void> {
      if (recording) return recording;
      if (isStream) {
        if (pending.startsWith("data:")) readUsage(pending.slice(5).trim());
      } else {
        readUsage(pending);
      }
      recording = store.settleRequest(reservation, actual ?? reservation.tokens, refund);
      deps.waitUntil?.(recording);
      return recording;
    }

    const stream = new ReadableStream<Uint8Array>({
      async pull(controller) {
        try {
          const { done, value } = await reader.read();
          if (done) {
            pending += decoder.decode();
            await record();
            controller.close();
            return;
          }
          pending += decoder.decode(value, { stream: true });
          if (isStream) {
            const lines = pending.split("\n");
            pending = lines.pop() ?? "";
            for (const line of lines) if (line.startsWith("data:")) readUsage(line.slice(5).trim());
          }
          if (pending.length > MAX_BODY_BYTES) pending = pending.slice(-MAX_BODY_BYTES);
          controller.enqueue(value);
        } catch (error) {
          try { await record(true); } finally { controller.error(error); }
        }
      },
      async cancel(reason) {
        await reader.cancel(reason).catch(() => {});
        await record();
      },
    });

    const nextTurn = (kind === "chat" || kind === "plan") && isStream
      ? signSession(`${deviceId}\n${randomBytes(16).toString("hex")}\n${startedAt}`, turnSecret, startedAt)
      : undefined;
    return new Response(stream, {
      status: 200,
      headers: {
        "content-type": upstream.headers.get("content-type") ?? "application/json",
        "cache-control": "no-store",
        ...(nextTurn ? { "x-bodytalk-turn": nextTurn } : {}),
      },
    });
  }

  /** App 里「删除全部数据」时调用：删掉这台设备在后台的记录。 */
  async function deleteDevice(request: Request): Promise<Response> {
    const deviceId = authenticate(request);
    if (!deviceId) return json(401, { error: "unauthorized" });
    await store.deleteDevice(deviceId);
    return new Response(null, { status: 204 });
  }

  return async (request) => {
    const { pathname } = new URL(request.url);
    try {
      if (request.method === "GET" && pathname === "/attest/challenge") return json(200, { challenge: issueChallenge() });
      if (request.method === "POST" && pathname === "/attest/register") return await register(request);
      if (request.method === "POST" && pathname === "/attest/session") return await renew(request);
      if (request.method === "POST" && pathname === "/chat") return await chat(request);
      if (request.method === "POST" && pathname === "/subscription") return await subscription(request);
      if (request.method === "POST" && pathname === "/subscription/notifications") return await subscriptionNotification(request);
      if (request.method === "GET" && pathname === "/usage") {
        const deviceId = authenticate(request);
        const device = deviceId ? await store.getDevice(deviceId) : undefined;
        return device ? json(200, await quota(device)) : json(401, { error: "unauthorized" });
      }
      if (request.method === "DELETE" && pathname === "/device") return await deleteDevice(request);
      if (request.method === "GET" && pathname === "/health") return json(200, { ok: true });
      return json(404, { error: "not_found" });
    } catch (error) {
      console.error(`内部错误：${errorMessage(error)}`);
      return json(500, { error: "internal_error" });
    }
  };
}
