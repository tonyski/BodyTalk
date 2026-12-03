// 只做四件事：确认请求来自真实设备上的本 App、认订阅、按设备限额、带上 DeepSeek Key 转发并流式返回。
// 没有账号。不存也不记录请求正文。
import { createHmac, randomBytes, timingSafeEqual } from "node:crypto";
import { verifyAssertion, verifyAttestation } from "./attest.ts";
import type { AttestConfig } from "./attest.ts";
import { signSession, verifySession } from "./session.ts";
import { verifySubscription } from "./storekit.ts";
import type { StoreKitConfig } from "./storekit.ts";
import type { Store, UsageKind } from "./store.ts";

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

export function createApp(deps: AppDeps): (request: Request) => Promise<Response> {
  const { config, store } = deps;
  const fetchImpl = deps.fetch ?? fetch;
  const now = deps.now ?? Date.now;
  // 「今天」按北京时间算，限额在用户那边的零点重置
  const today = () => new Date(now() + BEIJING_OFFSET_MS).toISOString().slice(0, 10);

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
    let expiresAt: number;
    try {
      expiresAt = verifySubscription(config.storeKit, transaction).expiresAt;
    } catch (error) {
      console.warn(`订阅凭证验证失败：${errorMessage(error)}`);
      return json(400, { error: "invalid_transaction" });
    }
    const proUntil = await store.extendPro(deviceId, expiresAt);
    return json(200, { pro: proUntil > now(), until: proUntil });
  }

  async function chat(request: Request): Promise<Response> {
    const deviceId = authenticate(request);
    const device = deviceId ? await store.getDevice(deviceId) : undefined;
    if (!deviceId || !device) return json(401, { error: "unauthorized" });
    // 会员只看到期时间：退款要到原定的到期时间才失效，最多晚一个周期，换来不用接 Apple 的服务器通知
    const pro = (device.proUntil ?? 0) > now();
    const chatLimit = pro ? config.dailyChatLimitPro : config.dailyChatLimit;
    const tokensPerDevice = pro ? config.dailyTokensPerDevicePro : config.dailyTokensPerDevice;

    const body = await readJson(request);
    if (!body || !Array.isArray(body.messages) || body.messages.length === 0 || body.messages.length > MAX_MESSAGES) {
      return json(400, { error: "invalid_body" });
    }

    const day = today();

    const purpose = request.headers.get("x-bodytalk-purpose");
    const kind: UsageKind = purpose === "chat" ? "chat" : purpose === "chat-followup" ? "followup" : "system";

    // token 预算：先看用掉了多少，用完就不再转发。
    // 单设备预算只拦提问和排课：天气文案、周日来信有自己的次数上限，不能因为当天问多了就写不出来。
    // 用量仍然照常累计，全局预算对所有请求都生效。
    const spent = await store.getTokens(deviceId, day);
    if (spent.global >= config.dailyTokensGlobal) return json(503, { error: "global_budget_exhausted" });
    if (kind !== "system" && spent.device >= tokensPerDevice) {
      return json(429, { error: "daily_token_budget_reached", pro });
    }

    // 请求次数
    // 一次提问最多带 3 轮查数据后的后续请求，问题选项也算在后续轮次里。
    // 免费的提问次数少，后续轮次至少按 20 次提问留：不然换几批问题选项就把查数据的轮次占光了。
    // 真正控成本的是上面的 token 预算
    const limit = { chat: chatLimit, followup: Math.max(chatLimit, 20) * 3, system: config.dailySystemLimit }[kind];
    if (!(await store.consumeUsage(deviceId, day, kind, limit))) {
      return json(429, { error: "daily_limit_reached", limit, pro });
    }

    // 只转发白名单里的字段。模型、token 上限、思考模式由后台决定，客户端传什么都不算：
    // 否则拿到会话令牌的人可以打开思考模式或换贵的模型来烧钱。
    const maxTokens = Math.min(
      typeof body.max_tokens === "number" && body.max_tokens > 0 ? body.max_tokens : config.maxTokens,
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
    const payload = JSON.stringify(upstreamBody);

    let upstream: Response;
    try {
      upstream = await fetchImpl(`${config.deepSeekBaseUrl}/chat/completions`, {
        method: "POST",
        headers: { "content-type": "application/json", authorization: `Bearer ${config.deepSeekApiKey}` },
        body: payload,
        signal: request.signal,
      });
    } catch {
      return json(502, { error: "upstream_unreachable" });
    }
    if (!upstream.ok || !upstream.body) {
      // 不把上游的错误正文透给客户端（里面可能带 Key 相关信息）
      return json(502, { error: "upstream_error", status: upstream.status });
    }

    // 记账：以上游返回的 usage.total_tokens 为准（流式时在最后一个数据块里）。
    // 万一拿不到（连接中断、格式变了），按偏保守的估算记，宁可多记也不漏记。
    const estimate = Math.ceil(payload.length / 2) + maxTokens;
    const decoder = new TextDecoder();
    const reader = upstream.body.getReader();
    let tail = "";
    let recorded = false;
    const record = async () => {
      if (recorded) return;
      recorded = true;
      const matches = [...tail.matchAll(/"total_tokens"\s*:\s*(\d+)/g)];
      const actual = matches.length > 0 ? Number(matches.at(-1)![1]) : undefined;
      await store.addTokens(deviceId, day, actual ?? estimate);
    };

    const stream = new ReadableStream<Uint8Array>({
      async pull(controller) {
        try {
          const { done, value } = await reader.read();
          if (done) {
            await record();
            controller.close();
            return;
          }
          // usage 在响应的末尾，留最后一小段文本就够了
          tail = (tail + decoder.decode(value, { stream: true })).slice(-4000);
          controller.enqueue(value);
        } catch (error) {
          await record();
          controller.error(error);
        }
      },
      async cancel(reason) {
        await reader.cancel(reason).catch(() => {});
        const recording = record();
        deps.waitUntil?.(recording);
        await recording;
      },
    });

    return new Response(stream, {
      status: 200,
      headers: {
        "content-type": upstream.headers.get("content-type") ?? "application/json",
        "cache-control": "no-store",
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
      if (request.method === "DELETE" && pathname === "/device") return await deleteDevice(request);
      if (request.method === "GET" && pathname === "/health") return json(200, { ok: true });
      return json(404, { error: "not_found" });
    } catch (error) {
      console.error(`内部错误：${errorMessage(error)}`);
      return json(500, { error: "internal_error" });
    }
  };
}
