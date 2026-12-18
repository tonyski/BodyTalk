import assert from "node:assert/strict";
import { execFileSync } from "node:child_process";
import { createHash, createPrivateKey, createPublicKey, createSign, sign, verify } from "node:crypto";
import type { KeyObject } from "node:crypto";
import { mkdtempSync, readFileSync, writeFileSync } from "node:fs";
import { tmpdir } from "node:os";
import { join } from "node:path";
import { test } from "node:test";
import { createApp } from "../src/app.ts";
import type { AppConfig } from "../src/app.ts";
import { signSession, verifySession, SESSION_TTL_SECONDS } from "../src/session.ts";
import { MemoryStore, mergeDay, summarize } from "../src/store.ts";

// ———— 测试替身：自己搭一条「根 → 中间 → 设备」证书链，模拟 App Attest ————

const APP_ID = "TEAM123456.com.bodytalk.app";
const dir = mkdtempSync(join(tmpdir(), "attest-test-"));
const openssl = (...args: string[]) => execFileSync("openssl", args, { cwd: dir, stdio: ["ignore", "pipe", "ignore"] });
const sha256 = (...parts: Uint8Array[]) => {
  const hash = createHash("sha256");
  for (const part of parts) hash.update(part);
  return hash.digest();
};

function newKey(name: string) {
  openssl("ecparam", "-name", "prime256v1", "-genkey", "-noout", "-out", `${name}.key`);
}

function makeCA(name: string, issuer?: string) {
  newKey(name);
  writeFileSync(join(dir, "ca.ext"), "basicConstraints=critical,CA:TRUE\nkeyUsage=critical,keyCertSign\n");
  openssl("req", "-new", "-key", `${name}.key`, "-subj", `/CN=Test ${name}`, "-out", `${name}.csr`);
  const signing = issuer
    ? ["-CA", `${issuer}.pem`, "-CAkey", `${issuer}.key`, "-CAcreateserial"]
    : ["-signkey", `${name}.key`];
  openssl("x509", "-req", "-in", `${name}.csr`, ...signing, "-days", "2", "-extfile", "ca.ext", "-out", `${name}.pem`);
  return readFileSync(join(dir, `${name}.pem`), "utf8");
}

const rootCA = makeCA("root");
makeCA("intermediate", "root");
const otherRootCA = makeCA("other-root");

const pemToDer = (pem: string) => Buffer.from(pem.replace(/-----[^-]+-----/g, "").replace(/\s/g, ""), "base64");

/** 测试用的极小 CBOR 编码器 */
function cbor(value: unknown): Buffer {
  const head = (major: number, length: number) =>
    length < 24
      ? Buffer.from([(major << 5) | length])
      : length < 256
        ? Buffer.from([(major << 5) | 24, length])
        : Buffer.from([(major << 5) | 25, length >> 8, length & 0xff]);
  if (typeof value === "string") return Buffer.concat([head(3, Buffer.byteLength(value)), Buffer.from(value)]);
  if (value instanceof Uint8Array) return Buffer.concat([head(2, value.length), value]);
  if (Array.isArray(value)) return Buffer.concat([head(4, value.length), ...value.map(cbor)]);
  const entries = Object.entries(value as object);
  return Buffer.concat([head(5, entries.length), ...entries.flatMap(([key, item]) => [cbor(key), cbor(item)])]);
}

interface FakeDevice {
  keyId: string;
  privateKey: KeyObject;
  attestation: (challenge: string, options?: { appId?: string; counter?: number; aaguid?: string }) => string;
  assertion: (challenge: string, counter: number, options?: { appId?: string }) => string;
}

let deviceCount = 0;

/** 一台假设备：生成密钥，并能按给定的挑战签出 attestation 和 assertion。 */
function fakeDevice(): FakeDevice {
  const name = `device-${++deviceCount}`;
  newKey(name);
  const privateKey = createPrivateKey(readFileSync(join(dir, `${name}.key`)));
  const jwk = createPublicKey(privateKey).export({ format: "jwk" });
  const point = Buffer.concat([Buffer.from([4]), Buffer.from(jwk.x!, "base64url"), Buffer.from(jwk.y!, "base64url")]);
  const keyHash = sha256(point);

  const authData = (appId: string, counter: number, aaguid?: string) => {
    const header = Buffer.concat([sha256(Buffer.from(appId)), Buffer.from([0x40]), Buffer.alloc(4)]);
    header.writeUInt32BE(counter, 33);
    if (aaguid === undefined) return header;
    return Buffer.concat([header, Buffer.from(aaguid.padEnd(16, "\0")), Buffer.from([0, 32]), keyHash]);
  };

  return {
    keyId: keyHash.toString("base64"),
    privateKey,
    attestation(challenge, options = {}) {
      const data = authData(options.appId ?? APP_ID, options.counter ?? 0, options.aaguid ?? "appattest");
      const nonce = sha256(data, sha256(Buffer.from(challenge)));
      // 设备证书带上 nonce 扩展：SEQUENCE { [1] { OCTET STRING nonce } }
      writeFileSync(join(dir, "leaf.ext"), `1.2.840.113635.100.8.2=DER:3024a1220420${nonce.toString("hex")}\n`);
      openssl("req", "-new", "-key", `${name}.key`, "-subj", `/CN=${name}`, "-out", `${name}.csr`);
      openssl(
        "x509", "-req", "-in", `${name}.csr`, "-CA", "intermediate.pem", "-CAkey", "intermediate.key",
        "-CAcreateserial", "-days", "1", "-extfile", "leaf.ext", "-out", `${name}.pem`,
      );
      return cbor({
        fmt: "apple-appattest",
        attStmt: {
          x5c: [
            pemToDer(readFileSync(join(dir, `${name}.pem`), "utf8")),
            pemToDer(readFileSync(join(dir, "intermediate.pem"), "utf8")),
          ],
          receipt: Buffer.from("receipt"),
        },
        authData: data,
      }).toString("base64");
    },
    assertion(challenge, counter, options = {}) {
      const data = authData(options.appId ?? APP_ID, counter);
      const nonce = sha256(data, sha256(Buffer.from(challenge)));
      const signature = createSign("SHA256").update(nonce).sign(privateKey);
      return cbor({ signature, authenticatorData: data }).toString("base64");
    },
  };
}

// ———— 测试替身：App Store 的「根 → 中间 → 签名」证书链，签出订阅凭证 ————

const BUNDLE_ID = "com.bodytalk.app";

function makeStoreKitChain(prefix: string, options: { leafOid?: boolean } = {}) {
  makeCA(`${prefix}-root`);
  newKey(`${prefix}-int`);
  writeFileSync(
    join(dir, `${prefix}-int.ext`),
    "basicConstraints=critical,CA:TRUE\nkeyUsage=critical,keyCertSign\n1.2.840.113635.100.6.2.1=ASN1:NULL\n",
  );
  openssl("req", "-new", "-key", `${prefix}-int.key`, "-subj", `/CN=${prefix} int`, "-out", `${prefix}-int.csr`);
  openssl(
    "x509", "-req", "-in", `${prefix}-int.csr`, "-CA", `${prefix}-root.pem`, "-CAkey", `${prefix}-root.key`,
    "-CAcreateserial", "-days", "2", "-extfile", `${prefix}-int.ext`, "-out", `${prefix}-int.pem`,
  );
  newKey(`${prefix}-leaf`);
  writeFileSync(join(dir, `${prefix}-leaf.ext`), options.leafOid === false ? "keyUsage=digitalSignature\n" : "1.2.840.113635.100.6.11.1=ASN1:NULL\n");
  openssl("req", "-new", "-key", `${prefix}-leaf.key`, "-subj", `/CN=${prefix} leaf`, "-out", `${prefix}-leaf.csr`);
  openssl(
    "x509", "-req", "-in", `${prefix}-leaf.csr`, "-CA", `${prefix}-int.pem`, "-CAkey", `${prefix}-int.key`,
    "-CAcreateserial", "-days", "1", "-extfile", `${prefix}-leaf.ext`, "-out", `${prefix}-leaf.pem`,
  );
  const read = (name: string) => readFileSync(join(dir, `${name}.pem`), "utf8");
  return {
    root: read(`${prefix}-root`),
    x5c: [read(`${prefix}-leaf`), read(`${prefix}-int`), read(`${prefix}-root`)].map((pem) => pemToDer(pem).toString("base64")),
    key: createPrivateKey(readFileSync(join(dir, `${prefix}-leaf.key`))),
  };
}

const appStore = makeStoreKitChain("appstore");
const fakeStore = makeStoreKitChain("fakestore");
const unmarkedStore = makeStoreKitChain("unmarked", { leafOid: false });

const purchaseDate = Date.now() - 86_400_000;

function signApplePayload(fields: Record<string, unknown>, chain = appStore) {
  const b64 = (value: unknown) => Buffer.from(JSON.stringify(value)).toString("base64url");
  const header = b64({ alg: "ES256", x5c: chain.x5c });
  const payload = b64(fields);
  const signature = sign("sha256", Buffer.from(`${header}.${payload}`), { key: chain.key, dsaEncoding: "ieee-p1363" });
  return `${header}.${payload}.${signature.toString("base64url")}`;
}

function transaction(fields: Record<string, unknown> = {}, chain = appStore) {
  return signApplePayload({
    bundleId: BUNDLE_ID,
    productId: "com.bodytalk.app.pro.monthly",
    originalTransactionId: "1700000000000001",
    type: "Auto-Renewable Subscription",
    environment: "Production",
    purchaseDate,
    signedDate: Date.now(),
    expiresDate: Date.now() + 30 * 86_400_000,
    ...fields,
  }, chain);
}

function appleNotification(notificationType: string, signedTransactionInfo: string, status: number, other: Record<string, unknown> = {}) {
  return signApplePayload({
    notificationType, signedDate: Date.now() + 1000,
    data: { bundleId: BUNDLE_ID, environment: "Production", signedTransactionInfo, status, ...other },
  });
}

// ———— 测试环境 ————

const config: AppConfig = {
  deepSeekApiKey: "sk-secret",
  deepSeekModel: "deepseek-flash",
  deepSeekBaseUrl: "https://deepseek.test",
  sessionSecret: "x".repeat(40),
  attest: { appId: APP_ID, rootCA, environment: "production" },
  allowDevAttestation: false,
  storeKit: { bundleId: BUNDLE_ID, rootCA: appStore.root, allowXcode: false },
  dailyChatLimit: 2,
  dailyChatLimitPro: 4,
  dailyPlanLimitPro: 2,
  dailyTokensReservedPro: 0,
  dailySystemLimit: 3,
  dailyTokensPerDevice: 1_000_000,
  dailyTokensPerDevicePro: 1_000_000,
  dailyTokensGlobal: 10_000_000,
  dailyNewDevices: 100,
  maxTokens: 1000,
};

function setup(overrides: Partial<AppConfig> = {}) {
  const upstreamCalls: { url: string; headers: Headers; body: Record<string, unknown> }[] = [];
  /** 上游每次回答声明用掉的 token；undefined 表示响应里不带 usage */
  const upstream = {
    totalTokens: 100 as number | undefined,
    status: 200,
    content: "你好",
    beforeResponse: undefined as (() => Promise<void>) | undefined,
  };

  const fetchStub = (async (input: RequestInfo | URL, init?: RequestInit) => {
    const body = JSON.parse(String(init?.body)) as Record<string, unknown>;
    upstreamCalls.push({ url: String(input), headers: new Headers(init?.headers), body });
    await upstream.beforeResponse?.();
    if (upstream.status !== 200) return new Response(null, { status: upstream.status });
    const usage = upstream.totalTokens === undefined ? "" : `,"usage":{"total_tokens":${upstream.totalTokens}}`;
    if (body.stream) {
      return new Response(
        `data: {"choices":[{"delta":{"content":"你好"}}]}\n\ndata: {"choices":[{"delta":{"content":""},"finish_reason":"stop"}]${usage}}\n\ndata: [DONE]\n\n`,
        { headers: { "content-type": "text/event-stream" } },
      );
    }
    return new Response(`{"choices":[{"message":{"content":${JSON.stringify(upstream.content)}}}]${usage}}`, {
      headers: { "content-type": "application/json" },
    });
  }) as typeof fetch;

  const store = new MemoryStore();
  // 用真实时间加偏移：测试证书是现签的，生效时间不能晚于后台眼里的「现在」
  const clock = { offset: 0 };
  const app = createApp({ config: { ...config, ...overrides }, store, fetch: fetchStub, now: () => Date.now() + clock.offset });

  const post = (path: string, body: unknown, headers: Record<string, string> = {}) =>
    app(
      new Request(`http://localhost${path}`, {
        method: "POST",
        headers: { "content-type": "application/json", ...headers },
        body: JSON.stringify(body),
      }),
    );

  const challenge = async () =>
    ((await (await app(new Request("http://localhost/attest/challenge"))).json()) as { challenge: string }).challenge;

  /** 注册一台假设备，返回带会话令牌的请求头 */
  async function signIn(device = fakeDevice()) {
    const value = await challenge();
    const response = await post("/attest/register", {
      keyId: device.keyId,
      attestation: device.attestation(value),
      challenge: value,
    });
    assert.equal(response.status, 200);
    const { token } = (await response.json()) as { token: string };
    return { device, token, auth: { authorization: `Bearer ${token}` } };
  }

  return { app, store, clock, post, challenge, signIn, upstreamCalls, upstream };
}

const chatBody = { model: "some-other-model", stream: true, max_tokens: 99999, messages: [{ role: "user", content: "hi" }] };
const asChat = { "x-bodytalk-purpose": "ask" };
const beijingToday = (offset = 0) => new Date(Date.now() + offset + 8 * 3600_000).toISOString().slice(0, 10);

// ———— 会话令牌 ————

test("会话令牌：签发、校验、过期、篡改", () => {
  const now = Date.now();
  const token = signSession("u1", "s".repeat(40), now);
  assert.equal(verifySession(token, "s".repeat(40), now), "u1");
  assert.equal(verifySession(token, "t".repeat(40), now), null);
  assert.equal(verifySession(token, "s".repeat(40), now + (SESSION_TTL_SECONDS + 1) * 1000), null);
  assert.equal(verifySession(token.slice(0, -2) + "xx", "s".repeat(40), now), null);
  assert.equal(verifySession("garbage", "s".repeat(40), now), null);
});

// ———— 设备验证 ————

test("设备注册：验证 attestation，签发会话", async () => {
  const { signIn, store } = setup();
  const { device, token } = await signIn();
  assert.equal(verifySession(token, config.sessionSecret), device.keyId);
  const stored = await store.getDevice(device.keyId);
  assert.match(stored!.publicKey!, /BEGIN PUBLIC KEY/);
  assert.equal(stored!.counter, 0);
});

test("设备注册：拒绝伪造或不匹配的 attestation", async () => {
  const { post, challenge, clock } = setup();
  const device = fakeDevice();
  const other = fakeDevice();

  const attempt = async (build: (value: string) => Record<string, unknown>) => {
    const value = await challenge();
    return (await post("/attest/register", { keyId: device.keyId, challenge: value, ...build(value) })).status;
  };

  // 挑战不是后台发的 / 已经用过
  assert.equal((await post("/attest/register", { keyId: device.keyId, attestation: "x", challenge: "made-up" })).status, 400);
  const used = await challenge();
  assert.equal((await post("/attest/register", { keyId: device.keyId, attestation: device.attestation(used), challenge: used })).status, 200);
  assert.equal((await post("/attest/register", { keyId: device.keyId, attestation: device.attestation(used), challenge: used })).status, 400);
  // 签名被改过：改了过期时间想延长有效期
  const [random, expires, signature] = (await challenge()).split(".");
  const tampered = `${random}.${Number(expires) + 60_000}.${signature}`;
  assert.equal((await post("/attest/register", { keyId: device.keyId, attestation: device.attestation(tampered), challenge: tampered })).status, 400);
  // 过期（5 分钟）
  const stale = await challenge();
  clock.offset += 5 * 60 * 1000 + 1;
  assert.equal((await post("/attest/register", { keyId: device.keyId, attestation: device.attestation(stale), challenge: stale })).status, 400);

  // attestation 是为另一个挑战签的
  assert.equal(await attempt(() => ({ attestation: device.attestation("another-challenge") })), 401);
  // 是别的 App 的
  assert.equal(await attempt((value) => ({ attestation: device.attestation(value, { appId: "OTHER.com.evil.app" }) })), 401);
  // 计数器不为 0
  assert.equal(await attempt((value) => ({ attestation: device.attestation(value, { counter: 3 }) })), 401);
  // 开发环境的设备连正式环境的后台
  assert.equal(await attempt((value) => ({ attestation: device.attestation(value, { aaguid: "appattestdevelop" }) })), 401);
  // keyId 和 attestation 里的密钥不是同一个
  assert.equal(await attempt((value) => ({ keyId: other.keyId, attestation: device.attestation(value) })), 401);
  // 乱码
  assert.equal(await attempt(() => ({ attestation: Buffer.from("garbage").toString("base64") })), 401);
  // 免验证的后门默认关闭
  assert.equal(await attempt(() => ({ attestation: "dev" })), 401);
});

test("设备注册：证书链不是 Apple 根证书签的就拒绝", async () => {
  const { post, challenge } = setup({ attest: { appId: APP_ID, rootCA: otherRootCA, environment: "production" } });
  const device = fakeDevice();
  const value = await challenge();
  const response = await post("/attest/register", { keyId: device.keyId, attestation: device.attestation(value), challenge: value });
  assert.equal(response.status, 401);
});

test("设备注册：开发环境的后台接受开发环境的设备", async () => {
  const { post, challenge } = setup({ attest: { appId: APP_ID, rootCA, environment: "development" } });
  const device = fakeDevice();
  const value = await challenge();
  const ok = await post("/attest/register", {
    keyId: device.keyId, attestation: device.attestation(value, { aaguid: "appattestdevelop" }), challenge: value,
  });
  assert.equal(ok.status, 200);
});

test("续期：用 assertion 换新会话，计数器防重放", async () => {
  const { post, challenge, signIn } = setup();
  const { device } = await signIn();
  const renew = async (assertion: (value: string) => string, keyId = device.keyId) => {
    const value = await challenge();
    return (await post("/attest/session", { keyId, assertion: assertion(value), challenge: value })).status;
  };

  assert.equal(await renew((value) => device.assertion(value, 1)), 200);
  // 计数器没有递增：重放
  assert.equal(await renew((value) => device.assertion(value, 1)), 401);
  assert.equal(await renew((value) => device.assertion(value, 2)), 200);
  // 为别的挑战签的
  assert.equal(await renew(() => device.assertion("another-challenge", 3)), 401);
  // 别的 App
  assert.equal(await renew((value) => device.assertion(value, 3, { appId: "OTHER.com.evil.app" })), 401);
  // 别的设备的密钥签的
  const stranger = fakeDevice();
  assert.equal(await renew((value) => stranger.assertion(value, 3)), 401);
  // 后台不认识的设备：404，App 据此重新注册
  assert.equal(await renew((value) => stranger.assertion(value, 1), stranger.keyId), 404);
  // 两个请求同时用同一个计数器：只有一个能成功
  const statuses = await Promise.all([renew((value) => device.assertion(value, 9)), renew((value) => device.assertion(value, 9))]);
  assert.deepEqual(statuses.sort(), [200, 401]);
});

test("本地联调的免验证设备：只有显式打开才接受", async () => {
  const { post, challenge } = setup({ allowDevAttestation: true });
  const register = await post("/attest/register", { keyId: "dev-device", attestation: "dev", challenge: await challenge() });
  assert.equal(register.status, 200);
  const renew = await post("/attest/session", { keyId: "dev-device", assertion: "dev", challenge: await challenge() });
  assert.equal(renew.status, 200);
});

test("每天新注册的设备数有上限，但带有效付费凭证的新设备不受拦截", async () => {
  const { app, post, challenge } = setup({ allowDevAttestation: true, dailyNewDevices: 2 });
  const register = async (keyId: string, tx?: string) =>
    post("/attest/register", { keyId, attestation: "dev", challenge: await challenge(), ...(tx ? { transaction: tx } : {}) });
  assert.equal((await register("a")).status, 200);
  assert.equal((await register("b")).status, 200);
  assert.equal((await register("c")).status, 503);
  // 伪造或已过期的订阅凭证不能绕过闸门
  assert.equal((await register("c", "not.a.jws")).status, 503);
  assert.equal((await register("c", transaction({ expiresDate: Date.now() - 1000 }))).status, 503);
  // 有效付费凭证的新设备放行，并直接激活会员
  const paid = await register("paid-user", transaction());
  assert.equal(paid.status, 200);
  const { token } = (await paid.json()) as { token: string };
  const quota = await (await app(new Request("http://localhost/usage", { headers: { authorization: `Bearer ${token}` } }))).json() as { pro: boolean };
  assert.equal(quota.pro, true);
  // 已注册的设备重新注册不占名额
  assert.equal((await register("a")).status, 200);
});

// ———— 转发 ————

test("/chat：需要会话；注入模型和 Key；流式原样返回", async () => {
  const { post, signIn, upstreamCalls } = setup();
  assert.equal((await post("/chat", chatBody)).status, 401);
  assert.equal((await post("/chat", chatBody, { authorization: "Bearer nope" })).status, 401);

  const { auth } = await signIn();
  const response = await post("/chat", chatBody, auth);
  assert.equal(response.status, 200);
  assert.equal(response.headers.get("content-type"), "text/event-stream");
  assert.match(await response.text(), /你好/);

  const call = upstreamCalls[0]!;
  assert.equal(call.url, "https://deepseek.test/chat/completions");
  assert.equal(call.headers.get("authorization"), "Bearer sk-secret");
  assert.equal(call.body.model, "deepseek-flash"); // 客户端传的模型被覆盖
  assert.equal(call.body.max_tokens, 1000); // 单次上限被夹住
  assert.equal(call.body.stream, true);
  assert.deepEqual(call.body.stream_options, { include_usage: true });

  // 非流式不带 stream_options
  assert.equal((await post("/chat", { ...chatBody, stream: false }, auth)).status, 200);
  assert.equal("stream_options" in upstreamCalls[1]!.body, false);
});

test("/chat：只转发白名单字段，思考模式强制关闭", async () => {
  const { post, signIn, upstreamCalls } = setup();
  const { auth } = await signIn();
  const sneaky = {
    ...chatBody,
    thinking: { type: "enabled" },
    reasoning_effort: "max",
    n: 5,
    tools: [{ type: "function", function: { name: "get_sleep" } }],
    response_format: { type: "json_object" },
  };
  assert.equal((await post("/chat", sneaky, auth)).status, 200);

  const sent = upstreamCalls[0]!.body;
  assert.deepEqual(sent.thinking, { type: "disabled" });
  assert.equal("reasoning_effort" in sent, false);
  assert.equal("n" in sent, false);
  assert.deepEqual(sent.tools, sneaky.tools);
  assert.deepEqual(sent.response_format, { type: "json_object" });
});

test("/chat：拒绝过大、过长或格式不对的请求", async () => {
  const { app, post, signIn, upstreamCalls } = setup();
  const { auth } = await signIn();
  const huge = { messages: [{ role: "user", content: "x".repeat(70 * 1024) }] };
  assert.equal((await post("/chat", huge, auth)).status, 400);
  const tooMany = { messages: Array.from({ length: 41 }, () => ({ role: "user", content: "hi" })) };
  assert.equal((await post("/chat", tooMany, auth)).status, 400);
  assert.equal((await post("/chat", { messages: [] }, auth)).status, 400);
  assert.equal((await post("/chat", { nope: true }, auth)).status, 400);
  const raw = await app(new Request("http://localhost/chat", { method: "POST", headers: auth, body: "not json" }));
  assert.equal(raw.status, 400);
  assert.equal(upstreamCalls.length, 0);
});

// ———— 限额 ————

test("请求次数：提问、后续轮次、天气文案分开计数", async () => {
  const { post, signIn } = setup();
  const { auth } = await signIn();
  const chat = { ...auth, ...asChat };
  const followUp = { ...auth, "x-bodytalk-purpose": "tool-followup" };

  assert.equal((await post("/chat", chatBody, chat)).status, 200);
  assert.equal((await post("/chat", chatBody, chat)).status, 200);
  assert.equal((await post("/chat", chatBody, chat)).status, 429);

  // 追问必须带首轮签发的 turn 令牌，不带的直接拒收，不扣也不放行
  assert.equal((await post("/chat", chatBody, followUp)).status, 400);

  // 提问用完了，天气文案照常
  assert.equal((await post("/chat", chatBody, auth)).status, 200);
});

test("请求次数：按北京时间零点重置", async () => {
  const { post, signIn, clock } = setup();
  const { auth } = await signIn();
  const chat = { ...auth, ...asChat };
  // 拨到北京时间 23:59:59（UTC 15:59:59）
  const nextBeijingMidnight = Math.ceil((Date.now() + 8 * 3600_000) / 86_400_000) * 86_400_000 - 8 * 3600_000;
  clock.offset = nextBeijingMidnight - 1000 - Date.now();

  assert.equal((await post("/chat", chatBody, chat)).status, 200);
  assert.equal((await post("/chat", chatBody, chat)).status, 200);
  assert.equal((await post("/chat", chatBody, chat)).status, 429);
  clock.offset += 2000;
  assert.equal((await post("/chat", chatBody, chat)).status, 200);
});

test("请求次数：报了本地时区的设备按自己的零点重置", async () => {
  const { post, signIn, clock } = setup();
  const { auth } = await signIn();
  // 伦敦冬令时（UTC+0）
  const chat = { ...auth, ...asChat, "x-bodytalk-utc-offset": "0" };
  const nextUTCMidnight = Math.ceil(Date.now() / 86_400_000) * 86_400_000;
  clock.offset = nextUTCMidnight - 1000 - Date.now();

  assert.equal((await post("/chat", chatBody, chat)).status, 200);
  assert.equal((await post("/chat", chatBody, chat)).status, 200);
  assert.equal((await post("/chat", chatBody, chat)).status, 429);
  clock.offset += 2000;
  assert.equal((await post("/chat", chatBody, chat)).status, 200);
});

test("本地时区：重置时间按用户零点给，来回改时区刷不出额外次数", async () => {
  const { app, post, signIn, clock } = setup();
  const { auth } = await signIn();
  const usage = async (offset: string) => {
    const response = await app(new Request("http://localhost/usage", { headers: { ...auth, "x-bodytalk-utc-offset": offset } }));
    return await response.json() as { questionsRemaining: number; resetAt: number; plansResetAt: number };
  };
  // 纽约（UTC-5）：每天零点在 UTC 05:00；免费 AI 排课是一次性体验，不按周重置
  const ny = await usage("-300");
  assert.equal(new Date(ny.resetAt - 5 * 3600_000).getUTCHours(), 0);
  assert.equal(ny.plansResetAt, null);

  // 不合法的时区不认，仍按刚才记下的
  assert.equal((await usage("999")).resetAt, ny.resetAt);
  assert.equal((await usage("abc")).resetAt, ny.resetAt);

  // 刚改过时区，马上改回去不生效；隔够 20 小时才跟上
  const chat = { ...auth, ...asChat, "x-bodytalk-utc-offset": "-300" };
  assert.equal((await post("/chat", chatBody, chat)).status, 200);
  assert.equal((await post("/chat", chatBody, chat)).status, 200);
  assert.equal((await post("/chat", chatBody, chat)).status, 429);
  assert.equal((await post("/chat", chatBody, { ...chat, "x-bodytalk-utc-offset": "840" })).status, 429);
  assert.equal((await usage("840")).resetAt, ny.resetAt);
  clock.offset += 21 * 3600_000;
  const moved = await usage("840");
  assert.equal(new Date(moved.resetAt + 14 * 3600_000).getUTCHours(), 0);
});

test("token 预算：先按保守上限预留，再按上游的实际用量结算", async () => {
  const { post, signIn, store, upstream, upstreamCalls } = setup({ dailyTokensPerDevice: 430, dailyChatLimit: 100 });
  const { device, auth } = await signIn();
  const day = beijingToday();
  const chat = { ...auth, ...asChat };
  const short = { ...chatBody, max_tokens: 10 };

  upstream.totalTokens = 130;
  const streamed = await post("/chat", short, chat);
  assert.equal(streamed.status, 200);
  await streamed.text();
  assert.equal((await store.getTokens(device.keyId, day)).device, 130);

  upstream.totalTokens = 130;
  const buffered = await post("/chat", { ...short, stream: false }, chat);
  assert.equal(buffered.status, 200);
  await buffered.text();
  assert.equal((await store.getTokens(device.keyId, day)).device, 260);

  const blocked = await post("/chat", short, chat);
  assert.equal(blocked.status, 429);
  assert.equal(((await blocked.json()) as { error: string }).error, "daily_token_budget_reached");
  assert.equal(upstreamCalls.length, 2);

  // 首页那句话也算在这台设备的额度里：正常用远碰不到，碰到了 App 回落本地模板
  assert.equal((await post("/chat", short, auth)).status, 429);
  const another = await signIn();
  assert.equal((await post("/chat", short, another.auth)).status, 200);
});

test("token 预算：上游没给用量时按保守估算记账", async () => {
  const { post, signIn, store, upstream } = setup();
  const { device, auth } = await signIn();
  upstream.totalTokens = undefined;
  await (await post("/chat", chatBody, auth)).text();
  const day = beijingToday();
  // 估算 = 请求体长度的一半 + 单次回答上限，一定不小于单次回答上限
  assert.ok((await store.getTokens(device.keyId, day)).device >= 1000);
});

test("token 预算：客户端中途断开也会记账", async () => {
  const { post, signIn, store } = setup();
  const { device, auth } = await signIn();
  const response = await post("/chat", chatBody, auth);
  await response.body!.cancel();
  const day = beijingToday();
  assert.ok((await store.getTokens(device.keyId, day)).device > 0);
});

test("全局 token 预算：并发请求共享预留，结算后释放未使用额度", async () => {
  const { post, signIn, upstream } = setup({ dailyTokensGlobal: 400 });
  const first = await signIn();
  const second = await signIn();
  const short = { ...chatBody, max_tokens: 10 };
  let start!: () => void;
  const started = new Promise<void>((resolve) => { start = resolve; });
  let release!: () => void;
  const wait = new Promise<void>((resolve) => { release = resolve; });
  upstream.beforeResponse = async () => { start(); await wait; };

  const firstReply = post("/chat", short, first.auth);
  await started;
  try {
    const blocked = await post("/chat", short, second.auth);
    assert.equal(blocked.status, 503);
    assert.equal(((await blocked.json()) as { error: string }).error, "global_budget_exhausted");
  } finally {
    release();
  }
  await (await firstReply).text();
  assert.equal((await post("/chat", short, second.auth)).status, 200);
});

test("免费请求用完一般预算后，会员仍可使用预留容量", async () => {
  const { post, signIn, upstream } = setup({ dailyTokensGlobal: 650, dailyTokensReservedPro: 420 });
  const free = await signIn();
  const member = await signIn();
  upstream.totalTokens = 100;
  const short = { ...chatBody, stream: false, max_tokens: 1 };
  const headers = { ...free.auth, ...asChat };
  const first = await post("/chat", short, headers);
  assert.equal(first.status, 200);
  await first.text();
  assert.equal((await post("/chat", short, headers)).status, 503);
  assert.equal((await post("/subscription", { transaction: transaction() }, member.auth)).status, 200);
  assert.equal((await post("/chat", short, { ...member.auth, ...asChat })).status, 200);
});

test("跨日流式结算保留新一天计数", async () => {
  const { post, signIn, clock, store } = setup({ dailyChatLimit: 1 });
  const { device, auth } = await signIn();
  const chat = { ...auth, ...asChat };
  const nextBeijingMidnight = Math.ceil((Date.now() + 8 * 3600_000) / 86_400_000) * 86_400_000 - 8 * 3600_000;
  clock.offset = nextBeijingMidnight - 1000 - Date.now();
  const yesterday = new Date(Date.now() + clock.offset + 8 * 3600_000).toISOString().slice(0, 10);
  const previous = await post("/chat", chatBody, chat);
  clock.offset += 2000;
  assert.equal((await post("/chat", chatBody, chat)).status, 200);
  await previous.text();
  assert.equal((await store.getTokens(device.keyId, yesterday)).device, 100);
  assert.equal((await post("/chat", chatBody, chat)).status, 429);
});

test("练完复盘不占每天那一问：免费每天最多复盘 3 次，会员按提问上限", async () => {
  const { post, signIn, app } = setup({ dailyChatLimit: 1, dailyChatLimitPro: 2 });
  const { auth } = await signIn();
  const review = { ...auth, "x-bodytalk-purpose": "review" };
  const ask = { ...auth, "x-bodytalk-purpose": "ask" };
  const remaining = async (headers: Record<string, string>) =>
    (await (await app(new Request("http://localhost/usage", { headers }))).json() as { questionsRemaining: number }).questionsRemaining;
  // 复盘拿得到续轮令牌，查数据的后续轮次照常走，且不占每天的提问额度
  const first = await post("/chat", chatBody, review);
  assert.equal(first.status, 200);
  const turn = first.headers.get("x-bodytalk-turn");
  assert.ok(turn);
  await first.text();
  assert.equal((await post("/chat", chatBody, { ...auth, "x-bodytalk-purpose": "tool-followup", "x-bodytalk-turn": turn })).status, 200);
  assert.equal(await remaining(auth), 1);
  assert.equal((await post("/chat", chatBody, ask)).status, 200);
  assert.equal((await post("/chat", chatBody, ask)).status, 429);
  // 当天那一问用掉之后照样能复盘，一天最多 3 次
  assert.equal((await post("/chat", chatBody, review)).status, 200);
  assert.equal((await post("/chat", chatBody, review)).status, 200);
  const capped = await post("/chat", chatBody, review);
  assert.equal(capped.status, 429);
  assert.equal(capped.headers.get("x-bodytalk-error"), "daily_limit_reached");

  const member = await signIn();
  assert.equal((await post("/subscription", { transaction: transaction() }, member.auth)).status, 200);
  assert.equal((await post("/chat", chatBody, { ...member.auth, "x-bodytalk-purpose": "review" })).status, 200);
  assert.equal(await remaining(member.auth), 2);
});

test("没答完的那一问当天可以重问两次，不另算；换个问题或换台设备不认", async () => {
  const { post, signIn } = setup({ dailyChatLimit: 1 });
  const { auth } = await signIn();
  const other = await signIn();
  const ask = { ...auth, "x-bodytalk-purpose": "ask" };
  const first = await post("/chat", chatBody, ask);
  const token = first.headers.get("x-bodytalk-turn");
  assert.ok(token);
  await first.text();
  assert.equal((await post("/chat", chatBody, ask)).status, 429);
  const different = { ...chatBody, messages: [{ role: "user", content: "another question" }] };
  assert.equal((await post("/chat", different, { ...ask, "x-bodytalk-retry": token })).status, 429);
  assert.equal((await post("/chat", chatBody, { ...other.auth, "x-bodytalk-purpose": "ask", "x-bodytalk-retry": token })).status, 200);
  assert.equal((await post("/chat", chatBody, { ...other.auth, "x-bodytalk-purpose": "ask", "x-bodytalk-retry": token })).status, 429);
  // 重问拿到的新令牌沿用同一个根：一共只能重问两次
  const second = await post("/chat", chatBody, { ...ask, "x-bodytalk-retry": token });
  assert.equal(second.status, 200);
  const renewed = second.headers.get("x-bodytalk-turn");
  assert.ok(renewed);
  await second.text();
  assert.equal((await post("/chat", chatBody, { ...ask, "x-bodytalk-retry": renewed })).status, 200);
  assert.equal((await post("/chat", chatBody, { ...ask, "x-bodytalk-retry": renewed })).status, 429);
  assert.equal((await post("/chat", chatBody, { ...ask, "x-bodytalk-retry": token })).status, 429);
});

test("免费 AI 排课是一次性的 3 次（独立于提问次数），上游拒绝时返还，跨周不重置", async () => {
  const { app, post, signIn, upstream, clock } = setup();
  const { auth } = await signIn();
  const plan = { ...auth, "x-bodytalk-purpose": "plan" };
  upstream.status = 503;
  const request = { ...chatBody, stream: false };
  assert.equal((await post("/chat", request, plan)).status, 502);
  upstream.status = 200;
  assert.equal((await post("/chat", request, plan)).status, 502); // No valid plan returned
  upstream.content = JSON.stringify({ days: [{ date: beijingToday(), intensity: "rest" }] });
  assert.equal((await post("/chat", request, plan)).status, 200);
  assert.equal((await post("/chat", request, plan)).status, 200);
  assert.equal((await post("/chat", request, plan)).status, 200);
  const repeated = await post("/chat", request, plan);
  assert.equal(repeated.status, 429);
  assert.equal(repeated.headers.get("x-bodytalk-error"), "plan_membership_required");
  const quota = await app(new Request("http://localhost/usage", { headers: auth }));
  const snapshot = await quota.json() as {
    questionsRemaining: number; plansRemaining: number; freePlansLimit: number; resetAt: number; plansResetAt: number | null;
  };
  assert.equal(snapshot.questionsRemaining, 2);
  assert.equal(snapshot.plansRemaining, 0);
  assert.equal(snapshot.freePlansLimit, 3);
  assert.ok(snapshot.resetAt > Date.now());
  assert.equal(snapshot.plansResetAt, null);
  // 跨到下周不会重置免费体验次数
  clock.offset += 8 * 86_400_000;
  upstream.content = JSON.stringify({ days: [{ date: beijingToday(clock.offset), intensity: "rest" }] });
  assert.equal((await post("/chat", request, plan)).status, 429);
  // 开通会员后即可每日排课，plansResetAt 同步为每日重置时间
  assert.equal((await post("/subscription", { transaction: transaction({ expiresDate: Date.now() + clock.offset + 86_400_000 }) }, auth)).status, 200);
  assert.equal((await post("/chat", request, plan)).status, 200);
});

test("免费的排课和调整共用一次性的 3 次；会员的调整和排课共用每天的次数", async () => {
  const { app, post, signIn, upstream, clock } = setup();
  const { auth } = await signIn();
  const plan = { ...auth, "x-bodytalk-purpose": "plan" };
  const adjust = { ...auth, "x-bodytalk-purpose": "plan-adjust" };
  const request = { ...chatBody, stream: false };
  const usage = async () =>
    (({ plansRemaining, adjustsRemaining, freePlansLimit, freeAdjustsLimit }) =>
      ({ plansRemaining, adjustsRemaining, freePlansLimit, freeAdjustsLimit }))(
      await (await app(new Request("http://localhost/usage", { headers: auth }))).json() as {
        plansRemaining: number; adjustsRemaining: number; freePlansLimit: number; freeAdjustsLimit: number;
      });
  assert.deepEqual(await usage(), { plansRemaining: 3, adjustsRemaining: 3, freePlansLimit: 3, freeAdjustsLimit: 3 });
  // 没调成的不算
  assert.equal((await post("/chat", request, adjust)).status, 502);
  upstream.content = JSON.stringify({ days: [{ date: beijingToday(), intensity: "rest" }] });
  assert.equal((await post("/chat", request, adjust)).status, 200);
  // 调了 1 次，排课能用的也跟着少 1 次
  assert.deepEqual(await usage(), { plansRemaining: 2, adjustsRemaining: 2, freePlansLimit: 3, freeAdjustsLimit: 3 });
  assert.equal((await post("/chat", request, plan)).status, 200);
  assert.equal((await post("/chat", request, adjust)).status, 200);
  assert.equal((await usage()).plansRemaining, 0);
  for (const headers of [adjust, plan]) {
    const blocked = await post("/chat", request, headers);
    assert.equal(blocked.status, 429);
    assert.equal(blocked.headers.get("x-bodytalk-error"), "plan_membership_required");
  }
  // 不重置
  clock.offset += 8 * 86_400_000;
  upstream.content = JSON.stringify({ days: [{ date: beijingToday(clock.offset), intensity: "rest" }] });
  assert.equal((await post("/chat", request, adjust)).status, 429);
  // 会员：调整和排课共用每天的次数（测试里每天 2 次）
  assert.equal((await post("/subscription", { transaction: transaction({ expiresDate: Date.now() + clock.offset + 86_400_000 }) }, auth)).status, 200);
  assert.equal((await usage()).adjustsRemaining, 2);
  assert.equal((await post("/chat", request, adjust)).status, 200);
  assert.equal((await post("/chat", request, plan)).status, 200);
  assert.equal((await usage()).adjustsRemaining, 0);
  assert.equal((await post("/chat", request, adjust)).status, 429);
});

test("早先单独计的免费调整次数算进共用的 3 次", async () => {
  const { app, post, signIn, store, upstream } = setup();
  const { auth, device } = await signIn();
  const plan = { ...auth, "x-bodytalk-purpose": "plan" };
  const request = { ...chatBody, stream: false };
  // 旧版后台：调整记在 lifetime 的 adjust 下，用过 2 次
  for (let i = 0; i < 2; i++) {
    await store.reserveRequest({
      day: "lifetime", scope: device.keyId, kind: "adjust", tokens: 0, limit: 2,
      countDay: "lifetime", countScope: device.keyId, globalLimit: Number.MAX_SAFE_INTEGER,
      deviceLimit: Number.MAX_SAFE_INTEGER,
    });
  }
  const remaining = async () =>
    (await (await app(new Request("http://localhost/usage", { headers: auth }))).json() as { plansRemaining: number }).plansRemaining;
  assert.equal(await remaining(), 1);
  upstream.content = JSON.stringify({ days: [{ date: beijingToday(), intensity: "rest" }] });
  assert.equal((await post("/chat", request, plan)).status, 200);
  assert.equal(await remaining(), 0);
  assert.equal((await post("/chat", request, plan)).status, 429);
});

test("AI 周日来信免费和会员一样每周都写，只有按日的防滥用上限", async () => {
  const { post, signIn, clock } = setup({ dailySystemLimit: 2 });
  const { auth } = await signIn();
  const letter = { ...auth, "x-bodytalk-purpose": "letter" };
  const request = { ...chatBody, stream: false };
  assert.equal((await post("/chat", request, letter)).status, 200);
  assert.equal((await post("/chat", request, letter)).status, 200);
  const blocked = await post("/chat", request, letter);
  assert.equal(blocked.status, 429);
  assert.equal(blocked.headers.get("x-bodytalk-error"), "daily_limit_reached");
  // 第二天又能写，不是一次性体验
  clock.offset += 86_400_000;
  assert.equal((await post("/chat", request, letter)).status, 200);
});

test("/chat：认不出的用途直接拒绝，不再兜底成另一份次数", async () => {
  const { post, signIn } = setup();
  const { auth } = await signIn();
  const request = { ...chatBody, stream: false };
  assert.equal((await post("/chat", request, { ...auth, "x-bodytalk-purpose": "anything" })).status, 400);
  assert.equal((await post("/chat", request, { ...auth, "x-bodytalk-purpose": "system" })).status, 200);
});

test("排课回包缺日期或训练天数错误时返还体验；有效草案才扣次", async () => {
  const { post, signIn, upstream, upstreamCalls } = setup();
  const { auth } = await signIn();
  const headers = { ...auth, "x-bodytalk-purpose": "plan" };
  const dates = ["2026-12-03", "2026-12-04"];
  const request = { ...chatBody, stream: false, plan_validation: {
    editableDates: dates, originalDays: [], trainingDays: 1,
  } };
  const rest = (date: string) => ({ date, title: "Rest", intensity: "rest" });
  upstream.content = JSON.stringify({ days: [rest(dates[0]!)] });
  assert.equal((await post("/chat", request, headers)).status, 502);
  upstream.content = JSON.stringify({ days: dates.map(rest) });
  assert.equal((await post("/chat", request, headers)).status, 502);
  upstream.content = JSON.stringify({ days: [
    { date: dates[0], title: "Run", intensity: "easy", minutes: 30 }, rest(dates[1]!),
  ] });
  // 前两次失败都返还了：免费的 3 次都还能用，第 4 次才拦
  for (let i = 0; i < 3; i++) assert.equal((await post("/chat", request, headers)).status, 200);
  assert.equal((await post("/chat", request, headers)).status, 429);
  assert.ok(upstreamCalls.every(({ body }) => body.plan_validation === undefined));
});

test("新排一周带着比赛定死的跑步：漏排能改的日子照样返还体验", async () => {
  const { post, signIn, upstream } = setup();
  const { auth } = await signIn();
  const headers = { ...auth, "x-bodytalk-purpose": "plan" };
  const dates = ["2026-12-03", "2026-12-04"];
  const fixed = { date: "2026-12-05", title: "Easy Run", intensity: "easy", minutes: 35, sport: "running" };
  const rest = (date: string) => ({ date, title: "Rest", intensity: "rest" });
  const validation = { editableDates: dates, originalDays: [fixed], trainingDays: 2 };
  const run = { date: dates[0], title: "Strength", intensity: "easy", minutes: 30, sport: "strength" };
  // 只排了一天：新排一周就是没排满
  upstream.content = JSON.stringify({ days: [run] });
  const plan_validation = { ...validation, adjustment: false };
  assert.equal((await post("/chat", { ...chatBody, stream: false, plan_validation }, headers)).status, 502);
  // 改已有的一周：只回改了的那天是对的
  const adjusting = { ...validation, adjustment: true };
  assert.equal((await post("/chat", { ...chatBody, stream: false, plan_validation: adjusting }, headers)).status, 200);
  // 两天都排了：照常通过
  upstream.content = JSON.stringify({ days: [run, rest(dates[1]!)] });
  assert.equal((await post("/chat", { ...chatBody, stream: false, plan_validation }, headers)).status, 200);
  // adjustment 不是布尔值：当成没带校验信息的请求拒掉
  const bad = { ...validation, adjustment: "no" };
  assert.notEqual((await post("/chat", { ...chatBody, stream: false, plan_validation: bad }, headers)).status, 200);
});

test("排课草案违反雷雨或阵雨的强度限制时返还体验", async () => {
  const { post, signIn, upstream } = setup();
  const { auth } = await signIn();
  const headers = { ...auth, "x-bodytalk-purpose": "plan" };
  const [today, tomorrow, later] = ["2026-12-03", "2026-12-04", "2026-12-05"];
  const validation = { editableDates: [today, tomorrow, later], originalDays: [], trainingDays: 1 };
  const request = { ...chatBody, stream: false };
  const rest = (date: string) => ({ date, title: "Rest", intensity: "rest" });
  const run = { date: tomorrow, title: "Run", minutes: 30, intensity: "moderate" };
  upstream.content = JSON.stringify({ days: [rest(today), run, rest(later)] });
  for (const limit of ["rest", "easy"]) {
    const plan_validation = { ...validation, intensityLimits: { [today]: limit, [tomorrow]: limit } };
    assert.equal((await post("/chat", { ...request, plan_validation }, headers)).status, 502);
  }
  upstream.content = JSON.stringify({ days: [rest(today), rest(tomorrow), { ...run, date: later }] });
  const plan_validation = { ...validation, intensityLimits: { [today]: "rest", [tomorrow]: "rest" } };
  assert.equal((await post("/chat", { ...request, plan_validation }, headers)).status, 200);
});

test("提问工具后续轮次与原始会话绑定，每次提问最多三轮", async () => {
  const { post, signIn, app } = setup();
  const first = await signIn();
  const second = await signIn();
  const response = await post("/chat", chatBody, { ...first.auth, "x-bodytalk-purpose": "ask" });
  const turn = response.headers.get("x-bodytalk-turn");
  assert.ok(turn);
  await response.text();
  const followup = { "x-bodytalk-purpose": "tool-followup", "x-bodytalk-turn": turn };
  assert.equal((await post("/chat", chatBody, { ...second.auth, ...followup })).status, 400);
  for (let index = 0; index < 3; index++) {
    assert.equal((await post("/chat", chatBody, { ...first.auth, ...followup })).status, 200);
  }
  assert.equal((await post("/chat", chatBody, { ...first.auth, ...followup })).status, 429);
  // 三轮追问都不占提问次数：只扣了首轮那一次
  const quota = await (await app(new Request("http://localhost/usage", { headers: first.auth }))).json() as { questionsRemaining: number };
  assert.equal(quota.questionsRemaining, 1);
});

// ———— 其他 ————

// ———— 订阅 ————

test("订阅：凭证验证通过后，这台设备按会员额度算", async () => {
  const { post, signIn, store } = setup();
  const { device, auth } = await signIn();
  const chat = { ...auth, ...asChat };
  assert.equal((await post("/chat", chatBody, chat)).status, 200);
  assert.equal((await post("/chat", chatBody, chat)).status, 200);
  const limited = await post("/chat", chatBody, chat);
  assert.equal(limited.status, 429);
  assert.equal(((await limited.json()) as { pro: boolean }).pro, false);

  const response = await post("/subscription", { transaction: transaction() }, auth);
  assert.equal(response.status, 200);
  assert.equal(((await response.json()) as { pro: boolean }).pro, true);
  assert.ok((await store.getDevice(device.keyId))!.proUntil! > Date.now());

  // 会员额度从激活时可用，之后所有设备共用。
  for (let index = 0; index < config.dailyChatLimitPro; index++) {
    assert.equal((await post("/chat", chatBody, chat)).status, 200);
  }
  const proLimited = await post("/chat", chatBody, chat);
  assert.equal(proLimited.status, 429);
  assert.equal(((await proLimited.json()) as { pro: boolean }).pro, true);
});

test("订阅：过期了就回到免费额度；旧凭证不会把到期时间往前提", async () => {
  const { post, signIn, store, clock } = setup();
  const { device, auth } = await signIn();
  const until = Date.now() + 86_400_000;
  assert.equal((await post("/subscription", { transaction: transaction({ expiresDate: until }) }, auth)).status, 200);
  const old = await post("/subscription", { transaction: transaction({ expiresDate: Date.now() - 1000, purchaseDate: purchaseDate - 86_400_000 }) }, auth);
  assert.equal(((await old.json()) as { pro: boolean }).pro, true);
  assert.equal((await store.getDevice(device.keyId))!.proUntil, until);

  clock.offset = 2 * 86_400_000;
  const chat = { ...auth, ...asChat };
  assert.equal((await post("/chat", chatBody, chat)).status, 200);
  assert.equal((await post("/chat", chatBody, chat)).status, 200);
  assert.equal((await post("/chat", chatBody, chat)).status, 429);
});

test("订阅：拒绝伪造、篡改或不对的凭证", async () => {
  const { post, signIn, store } = setup();
  const { device, auth } = await signIn();
  const status = async (value: unknown) => (await post("/subscription", { transaction: value }, auth)).status;

  assert.equal(await status(transaction({}, fakeStore)), 400); // 不是 Apple 根证书签的
  assert.equal(await status(transaction({}, unmarkedStore)), 400); // 叶子证书没有 App Store 标记
  assert.equal(await status(transaction({ bundleId: "com.other.app" })), 400);
  assert.equal(await status(transaction({ type: "Non-Consumable" })), 400);
  assert.equal(await status(transaction({ environment: "Sandbox" })), 400);
  assert.equal(await status(transaction({ environment: "Xcode" })), 400);
  // 改了到期时间，签名就对不上
  const [header, payload, signature] = transaction().split(".");
  const forged = { ...JSON.parse(Buffer.from(payload!, "base64url").toString()), expiresDate: Date.now() + 10 * 365 * 86_400_000 };
  assert.equal(await status(`${header}.${Buffer.from(JSON.stringify(forged)).toString("base64url")}.${signature}`), 400);
  assert.equal(await status("not-a-jws"), 400);
  assert.equal(await status(42), 400);
  assert.equal((await store.getDevice(device.keyId))!.proUntil, undefined);

  // 没有会话不能上报
  assert.equal((await post("/subscription", { transaction: transaction() })).status, 401);
});

test("订阅：本地联调时接受 Xcode 的 StoreKit 测试凭证", async () => {
  const { post, signIn } = setup({ storeKit: { bundleId: BUNDLE_ID, rootCA: appStore.root, allowXcode: true } });
  const { auth } = await signIn();
  const unsigned = transaction({ environment: "Xcode" }, fakeStore);
  assert.equal((await post("/subscription", { transaction: unsigned }, auth)).status, 200);
});

test("订阅：正式后台同时接受沙盒交易（TestFlight、App 审核），沙盒会员和正式会员分开记账", async () => {
  const both = { bundleId: BUNDLE_ID, rootCA: appStore.root, allowXcode: false, environments: ["Production", "Sandbox"] as const };
  const { app, post, signIn } = setup({ storeKit: both });
  const sandboxUser = await signIn();
  const productionUser = await signIn();
  const sandbox = transaction({ environment: "Sandbox" });
  const usage = async (auth: Record<string, string>) =>
    (await (await app(new Request("http://localhost/usage", { headers: auth }))).json()) as { pro: boolean };

  const reply = await post("/subscription", { transaction: sandbox }, sandboxUser.auth);
  assert.equal(reply.status, 200);
  assert.equal(((await reply.json()) as { pro: boolean }).pro, true);
  assert.equal((await post("/subscription", { transaction: transaction() }, productionUser.auth)).status, 200);
  // Xcode 本地凭证照样不收
  assert.equal((await post("/subscription", { transaction: transaction({ environment: "Xcode" }) }, sandboxUser.auth)).status, 400);

  // 沙盒退款只撤销沙盒会员：同一个 originalTransactionId 的正式会员不受影响
  const signedPayload = signApplePayload({
    notificationType: "REFUND", signedDate: Date.now() + 1000,
    data: { bundleId: BUNDLE_ID, environment: "Sandbox", status: 5,
      signedTransactionInfo: transaction({ environment: "Sandbox", revocationDate: Date.now() }) },
  });
  assert.equal((await post("/subscription/notifications", { signedPayload })).status, 204);
  assert.equal((await usage(sandboxUser.auth)).pro, false);
  assert.equal((await usage(productionUser.auth)).pro, true);
});

test("订阅：只接受沙盒时不收正式交易", async () => {
  const { post, signIn } = setup({ storeKit: { bundleId: BUNDLE_ID, rootCA: appStore.root, allowXcode: false, environments: ["Sandbox"] } });
  const { auth } = await signIn();
  assert.equal((await post("/subscription", { transaction: transaction() }, auth)).status, 400);
  assert.equal((await post("/subscription", { transaction: transaction({ environment: "Sandbox" }) }, auth)).status, 200);
});

test("订阅：设备重新注册不会丢掉会员", async () => {
  const { post, signIn, store } = setup();
  const { device, auth } = await signIn();
  await post("/subscription", { transaction: transaction() }, auth);
  await signIn(device);
  assert.ok((await store.getDevice(device.keyId))!.proUntil! > Date.now());
});

test("同一订阅跨设备共享额度，退款撤销，并拒绝旧凭证恢复会员", async () => {
  const { app, post, signIn } = setup();
  const first = await signIn();
  const second = await signIn();
  const receipt = transaction();
  for (const { auth } of [first, second]) assert.equal((await post("/subscription", { transaction: receipt }, auth)).status, 200);
  const plan = { "x-bodytalk-purpose": "plan" };
  assert.equal((await post("/chat", chatBody, { ...first.auth, ...plan })).status, 200);
  assert.equal((await post("/chat", chatBody, { ...second.auth, ...plan })).status, 200);
  assert.equal((await post("/chat", chatBody, { ...first.auth, ...plan })).status, 429);

  const signedPayload = appleNotification("REFUND", transaction({ revocationDate: Date.now() }), 5);
  assert.equal((await post("/subscription/notifications", { signedPayload })).status, 204);
  const stale = await post("/subscription", { transaction: receipt }, first.auth);
  assert.equal((await stale.json() as { pro: boolean }).pro, false);
  const other = await app(new Request("http://localhost/usage", { headers: second.auth }));
  assert.equal((await other.json() as { pro: boolean }).pro, false);
});

test("同一周期的 StoreKit 退款凭证覆盖旧开通通知，旧凭证不能恢复会员", async () => {
  const { post, signIn } = setup();
  const { auth } = await signIn();
  const current = transaction();
  const signedPayload = appleNotification("SUBSCRIBED", current, 1);
  assert.equal((await post("/subscription/notifications", { signedPayload })).status, 204);
  assert.equal((await (await post("/subscription", { transaction: current }, auth)).json() as { pro: boolean }).pro, true);
  const revoked = transaction({ revocationDate: Date.now(), signedDate: Date.now() + 2000 });
  const refund = await post("/subscription", { transaction: revoked }, auth);
  assert.equal((await refund.json() as { pro: boolean }).pro, false);
  const reissued = transaction({ signedDate: Date.now() + 3000 });
  const rejected = await post("/subscription", { transaction: reissued }, auth);
  assert.equal((await rejected.json() as { pro: boolean }).pro, false);
  // 延迟或重放的旧开通通知不能复活已撤销的订阅
  assert.equal((await post("/subscription/notifications", { signedPayload })).status, 204);
  assert.equal((await (await post("/subscription", { transaction: reissued }, auth)).json() as { pro: boolean }).pro, false);
  // 晚于撤销的 REFUND_REVERSED 通知可以恢复
  const reversed = signApplePayload({
    notificationType: "REFUND_REVERSED", signedDate: Date.now() + 4000,
    data: { bundleId: BUNDLE_ID, environment: "Production", signedTransactionInfo: reissued, status: 1 },
  });
  assert.equal((await post("/subscription/notifications", { signedPayload: reversed })).status, 204);
  assert.equal((await (await post("/subscription", { transaction: reissued }, auth)).json() as { pro: boolean }).pro, true);
});

test("App Store Server API 同步使用 Apple 签发时间，不会被本地时钟偏快阻塞后续退款通知", async () => {
  const apiKey = appStore.key.export({ type: "pkcs8", format: "pem" }).toString();
  const receiptSignedAt = Date.now();
  const receipt = transaction({ signedDate: receiptSignedAt });
  const renewal = signApplePayload({
    environment: "Production", originalTransactionId: "1700000000000001", signedDate: receiptSignedAt + 500,
  });
  const store = new MemoryStore();
  let returnedAppId = 6833844171;
  // 本地时钟比 Apple 快 10 秒
  const app = createApp({
    config: {
      ...config,
      storeKit: {
        ...config.storeKit,
        appAppleId: 6833844170,
        serverAPI: { issuerId: "issuer", keyId: "key", privateKey: apiKey },
      },
    },
    store,
    now: () => receiptSignedAt + 10_000,
    fetch: (async (input: RequestInfo | URL, init?: RequestInit) => {
      assert.equal(String(input), "https://api.storekit.apple.com/inApps/v1/subscriptions/1700000000000001");
      const token = new Headers(init?.headers).get("authorization")?.slice(7);
      assert.ok(token);
      const [header, claims, signature] = token.split(".") as [string, string, string];
      const decode = (part: string) => JSON.parse(Buffer.from(part, "base64url").toString());
      assert.deepEqual(decode(header), { alg: "ES256", kid: "key", typ: "JWT" });
      const iat = Math.floor((receiptSignedAt + 10_000) / 1000);
      assert.deepEqual(decode(claims), { iss: "issuer", iat, exp: iat + 300, aud: "appstoreconnect-v1", bid: BUNDLE_ID });
      assert.ok(verify("sha256", Buffer.from(`${header}.${claims}`), {
        key: createPublicKey(appStore.key), dsaEncoding: "ieee-p1363",
      }, Buffer.from(signature, "base64url")));
      return Response.json({
        bundleId: BUNDLE_ID, environment: "Production", appAppleId: returnedAppId,
        data: [{ lastTransactions: [{
          originalTransactionId: "1700000000000001", status: 1,
          signedTransactionInfo: receipt, signedRenewalInfo: renewal,
        }] }],
      });
    }) as typeof fetch,
  });
  const challenge = ((await (await app(new Request("http://localhost/attest/challenge"))).json()) as { challenge: string }).challenge;
  const device = fakeDevice();
  const { token } = (await (await app(new Request("http://localhost/attest/register", {
    method: "POST", headers: { "content-type": "application/json" },
    body: JSON.stringify({ keyId: device.keyId, attestation: device.attestation(challenge), challenge }),
  }))).json()) as { token: string };
  const auth = { authorization: `Bearer ${token}`, "content-type": "application/json" };

  const sync = () => app(new Request("http://localhost/subscription", {
    method: "POST", headers: auth, body: JSON.stringify({ transaction: receipt }),
  }));
  assert.equal((await sync()).status, 503);
  assert.equal((await store.getDevice(device.keyId))?.subscriptionId, undefined);
  returnedAppId = 6833844170;
  const linked = await sync();
  assert.equal(linked.status, 200);
  assert.equal(((await linked.json()) as { pro: boolean }).pro, true);

  // 随后到达的 REFUND 通知签发时间晚于 receiptSignedAt，但早于 Worker 的本地时钟
  const refund = signApplePayload({
    notificationType: "REFUND", signedDate: receiptSignedAt + 1000,
    data: {
      bundleId: BUNDLE_ID, environment: "Production", appAppleId: 6833844170,
      signedTransactionInfo: transaction({ revocationDate: receiptSignedAt + 1000, signedDate: receiptSignedAt + 1000 }),
      status: 5,
    },
  });
  assert.equal((await app(new Request("http://localhost/subscription/notifications", {
    method: "POST", headers: { "content-type": "application/json" }, body: JSON.stringify({ signedPayload: refund }),
  }))).status, 204);
  const usage = await app(new Request("http://localhost/usage", { headers: auth }));
  assert.equal(((await usage.json()) as { pro: boolean }).pro, false);
});

test("排课调整和原安排一样（只改标题编码、超出显示长度的文字或非法项目）时说不用改，并返还体验", async () => {
  const { post, signIn, upstream } = setup();
  const { auth } = await signIn();
  const headers = { ...auth, "x-bodytalk-purpose": "plan" };
  const date = "2026-12-03";
  const title = "Café " + "🚴‍♀️".repeat(43);
  const day = { date, title, intensity: "easy", minutes: 30, sport: "cycling" };
  const request = {
    ...chatBody, stream: false,
    plan_validation: {
      editableDates: [date],
      originalDays: [day],
    },
  };
  upstream.content = JSON.stringify({ days: [{ ...day, title: title.normalize("NFD"), sport: "cardio" }] });
  const unchanged = await post("/chat", request, headers);
  assert.equal(unchanged.status, 422);
  assert.equal(unchanged.headers.get("x-bodytalk-error"), "plan_unchanged");
  upstream.content = JSON.stringify({ days: [{ ...day, title: title + " extra" }] });
  assert.equal((await post("/chat", request, headers)).status, 422);
  upstream.content = JSON.stringify({ days: [{ ...day, sport: "walking" }] });
  assert.equal((await post("/chat", request, headers)).status, 200);
});

test("原样返回但不合要求的调整稿仍算无效：天数对不上、违反天气限制", async () => {
  const { post, signIn, upstream } = setup();
  const { auth } = await signIn();
  const headers = { ...auth, "x-bodytalk-purpose": "plan" };
  const locked = { date: "2026-12-02", title: "Ride", intensity: "easy", minutes: 30, sport: "cycling" };
  const day = { date: "2026-12-03", title: "Run", intensity: "hard", minutes: 45, sport: "running" };
  const body = (validation: Record<string, unknown>) => ({
    ...chatBody, stream: false,
    plan_validation: { editableDates: [day.date], originalDays: [locked, day], ...validation },
  });
  upstream.content = JSON.stringify({ days: [day] });
  assert.equal((await post("/chat", body({ trainingDays: 1 }), headers)).status, 502);
  assert.equal((await post("/chat", body({ intensityLimits: { [day.date]: "rest" } }), headers)).status, 502);
  upstream.content = JSON.stringify({ days: [day] });
  assert.equal((await post("/chat", body({}), headers)).status, 422);
});

test("调整稿一天都没改（空列表或只有锁定日期）时按原安排校验：合要求说不用改，不合要求算无效", async () => {
  const { post, signIn, upstream } = setup();
  const { auth } = await signIn();
  const headers = { ...auth, "x-bodytalk-purpose": "plan" };
  const locked = { date: "2026-12-02", title: "Ride", intensity: "easy", minutes: 30, sport: "cycling" };
  const day = { date: "2026-12-03", title: "Run", intensity: "hard", minutes: 45, sport: "running" };
  const body = (validation: Record<string, unknown>) => ({
    ...chatBody, stream: false,
    plan_validation: { editableDates: [day.date], originalDays: [locked, day], ...validation },
  });
  for (const days of [[], [locked]]) {
    upstream.content = JSON.stringify({ days });
    const unchanged = await post("/chat", body({ trainingDays: 2 }), headers);
    assert.equal(unchanged.status, 422);
    assert.equal(unchanged.headers.get("x-bodytalk-error"), "plan_unchanged");
    assert.equal((await post("/chat", body({ trainingDays: 1 }), headers)).status, 502);
    assert.equal((await post("/chat", body({ intensityLimits: { [day.date]: "easy" } }), headers)).status, 502);
  }
  // 新排一周（没有原安排）一天都没给仍是无效
  upstream.content = JSON.stringify({ days: [] });
  const fresh = { ...chatBody, stream: false, plan_validation: { editableDates: [day.date], originalDays: [] } };
  assert.equal((await post("/chat", fresh, headers)).status, 502);
});

test("调整稿忽略原计划中锁定的日期，但拒绝计划范围外的日期", async () => {
  const { post, signIn, upstream } = setup();
  const { auth } = await signIn();
  const headers = { ...auth, "x-bodytalk-purpose": "plan" };
  const locked = { date: "2026-12-02", title: "Run", intensity: "hard", minutes: 45 };
  const editable = { date: "2026-12-03", title: "Ride", intensity: "moderate", minutes: 40 };
  const request = {
    ...chatBody, stream: false,
    plan_validation: { editableDates: [editable.date], originalDays: [locked, editable] },
  };
  const rest = { date: editable.date, title: "Rest", intensity: "rest" };
  upstream.content = JSON.stringify({ days: [rest, { ...locked, date: "2026-12-01" }] });
  assert.equal((await post("/chat", request, headers)).status, 502);
  upstream.content = JSON.stringify({ days: [rest, locked] });
  assert.equal((await post("/chat", request, headers)).status, 200);
});

test("账单宽限期使用 Apple 签名的宽限到期时间", async () => {
  const { post, signIn } = setup();
  const { auth } = await signIn();
  const receipt = transaction({ expiresDate: Date.now() - 1000 });
  const grace = Date.now() + 86_400_000;
  const renewal = signApplePayload({
    environment: "Production", originalTransactionId: "1700000000000001",
    signedDate: Date.now(), gracePeriodExpiresDate: grace,
  });
  const signedPayload = appleNotification("DID_FAIL_TO_RENEW", receipt, 4, { signedRenewalInfo: renewal });
  assert.equal((await post("/subscription/notifications", { signedPayload })).status, 204);
  const response = await post("/subscription", { transaction: receipt }, auth);
  assert.equal((await response.json() as { until: number }).until, grace);
});

test("DELETE /device：删除设备记录，旧令牌失效", async () => {
  const { app, post, signIn, store } = setup();
  const { device, auth } = await signIn();
  const response = await app(new Request("http://localhost/device", { method: "DELETE", headers: auth }));
  assert.equal(response.status, 204);
  assert.equal(await store.getDevice(device.keyId), undefined);
  assert.equal((await post("/chat", chatBody, auth)).status, 401);
  assert.equal((await app(new Request("http://localhost/device", { method: "DELETE" }))).status, 401);
});

test("未知路径返回 404", async () => {
  const { app } = setup();
  assert.equal((await app(new Request("http://localhost/nope"))).status, 404);
  assert.equal((await app(new Request("http://localhost/health"))).status, 200);
});

// ———— 运营统计 ————

test("运营统计：没设令牌就没有这个接口，令牌不对拒绝", async () => {
  const plain = setup();
  assert.equal((await plain.app(new Request("http://localhost/admin/stats"))).status, 404);
  const { app } = setup({ adminToken: "a".repeat(32) });
  assert.equal((await app(new Request("http://localhost/admin/stats"))).status, 401);
  const wrong = new Request("http://localhost/admin/stats", { headers: { authorization: `Bearer ${"b".repeat(32)}` } });
  assert.equal((await app(wrong)).status, 401);
});

test("运营统计：只给每天的合计，不带设备标识，碰到上限的次数也记下", async () => {
  const adminToken = "a".repeat(32);
  const { app, post, signIn } = setup({ adminToken });
  const first = await signIn();
  const second = await signIn();
  for (let i = 0; i < 3; i++) await post("/chat", chatBody, { ...first.auth, ...asChat });
  await post("/chat", chatBody, { ...second.auth, ...asChat });

  const response = await app(new Request("http://localhost/admin/stats?days=7", { headers: { authorization: `Bearer ${adminToken}` } }));
  assert.equal(response.status, 200);
  const text = await response.text();
  assert.ok(!text.includes(first.device.keyId) && !text.includes(second.device.keyId));
  const stats = JSON.parse(text) as { days: { day: string; newDevices: number; aiDevices: number; requests: Record<string, number>; limitHits: Record<string, number> }[]; subscriptions: { active: number } };
  const today = stats.days.find((day) => day.day === beijingToday())!;
  assert.equal(today.newDevices, 2);
  assert.equal(today.aiDevices, 2);
  // 免费每天 2 问：第一台问了 3 次，被拦下 1 次
  assert.equal(today.requests.chat, 3);
  assert.equal(today.limitHits.chat, 1);
  assert.equal(stats.subscriptions.active, 0);
});

test("运营统计：汇总时跳过终身次数、追问和重问的计数键，会员范围算会员", () => {
  const rows = [
    { day: "2026-12-01", id: "*", kind: "new_devices", value: 2 },
    { day: "2026-12-01", id: "d1", kind: "tokens", value: 500 },
    { day: "2026-12-01", id: "d1", kind: "plan", value: 1 },
    { day: "2026-12-01", id: "pro:s1", kind: "tokens", value: 900 },
    { day: "2026-12-01", id: "pro:s1", kind: "chat", value: 4 },
    { day: "2026-12-01", id: "turn:d1:t", kind: "followup", value: 2 },
    { day: "lifetime", id: "d1", kind: "plan", value: 3 },
  ];
  const [day] = summarize(rows, () => false);
  assert.deepEqual(day, {
    day: "2026-12-01", newDevices: 2, aiDevices: 2, aiProDevices: 1, tokens: 0,
    requests: { plan: 1, chat: 4 }, limitHits: {},
  });
  assert.deepEqual(mergeDay(day!, day!).requests, { plan: 2, chat: 8 });
});

test("排课按用户的恢复天数校验两次高强度的间隔，并拦住超过周量上限的稿子", async () => {
  const { post, signIn, upstream } = setup();
  const { auth } = await signIn();
  const headers = { ...auth, "x-bodytalk-purpose": "plan" };
  const locked = { date: "2026-12-01", title: "Intervals", intensity: "hard", minutes: 45, sport: "running" };
  const editable = { date: "2026-12-03", title: "Ride", intensity: "easy", minutes: 30, sport: "cycling" };
  const body = (validation: Record<string, unknown>) => ({
    ...chatBody, stream: false,
    plan_validation: { editableDates: [editable.date], originalDays: [locked, editable], adjustment: true, ...validation },
  });
  // 隔一天（周二到周四）再练重：默认间隔 2 可以，恢复要 2 天（间隔 3）的人不行
  upstream.content = JSON.stringify({ days: [{ ...editable, intensity: "hard", minutes: 40 }] });
  assert.equal((await post("/chat", body({}), headers)).status, 200);
  assert.equal((await post("/chat", body({ minHardSpacing: 3 }), headers)).status, 502);
  // 整周 45 + 60 = 105 分钟：上限 100 拦下，上限 105 放行
  upstream.content = JSON.stringify({ days: [{ ...editable, minutes: 60 }] });
  assert.equal((await post("/chat", body({ weeklyMinutesCap: 100 }), headers)).status, 502);
  assert.equal((await post("/chat", body({ weeklyMinutesCap: 105 }), headers)).status, 200);
  // 量特别大的人上限超过一周装得下的量：照样放行，不能整份请求失败
  assert.equal((await post("/chat", body({ weeklyMinutesCap: 2500 }), headers)).status, 200);
  // 不合法的参数整份校验作废
  assert.notEqual((await post("/chat", body({ minHardSpacing: 1 }), headers)).status, 200);
});
