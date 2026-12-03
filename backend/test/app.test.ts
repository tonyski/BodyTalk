import assert from "node:assert/strict";
import { execFileSync } from "node:child_process";
import { createHash, createPrivateKey, createPublicKey, createSign, sign } from "node:crypto";
import type { KeyObject } from "node:crypto";
import { mkdtempSync, readFileSync, writeFileSync } from "node:fs";
import { tmpdir } from "node:os";
import { join } from "node:path";
import { test } from "node:test";
import { createApp } from "../src/app.ts";
import type { AppConfig } from "../src/app.ts";
import { signSession, verifySession, SESSION_TTL_SECONDS } from "../src/session.ts";
import { MemoryStore } from "../src/store.ts";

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

/** 签一份订阅凭证，字段默认是一笔一个月后到期的正式环境订阅 */
function transaction(fields: Record<string, unknown> = {}, chain = appStore) {
  const b64 = (value: unknown) => Buffer.from(JSON.stringify(value)).toString("base64url");
  const header = b64({ alg: "ES256", x5c: chain.x5c });
  const payload = b64({
    bundleId: BUNDLE_ID,
    productId: "com.bodytalk.app.pro.monthly",
    type: "Auto-Renewable Subscription",
    environment: "Production",
    signedDate: Date.now(),
    expiresDate: Date.now() + 30 * 86_400_000,
    ...fields,
  });
  const signature = sign("sha256", Buffer.from(`${header}.${payload}`), { key: chain.key, dsaEncoding: "ieee-p1363" });
  return `${header}.${payload}.${signature.toString("base64url")}`;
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
  const upstream = { totalTokens: 100 as number | undefined };

  const fetchStub = (async (input: RequestInfo | URL, init?: RequestInit) => {
    const body = JSON.parse(String(init?.body)) as Record<string, unknown>;
    upstreamCalls.push({ url: String(input), headers: new Headers(init?.headers), body });
    const usage = upstream.totalTokens === undefined ? "" : `,"usage":{"total_tokens":${upstream.totalTokens}}`;
    if (body.stream) {
      return new Response(
        `data: {"choices":[{"delta":{"content":"你好"}}]}\n\ndata: {"choices":[{"delta":{"content":""},"finish_reason":"stop"}]${usage}}\n\ndata: [DONE]\n\n`,
        { headers: { "content-type": "text/event-stream" } },
      );
    }
    return new Response(`{"choices":[{"message":{"content":"你好"}}]${usage}}`, {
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
const asChat = { "x-bodytalk-purpose": "chat" };
const beijingToday = () => new Date(Date.now() + 8 * 3600_000).toISOString().slice(0, 10);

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

test("每天新注册的设备数有上限", async () => {
  const { post, challenge } = setup({ allowDevAttestation: true, dailyNewDevices: 2 });
  const register = async (keyId: string) =>
    (await post("/attest/register", { keyId, attestation: "dev", challenge: await challenge() })).status;
  assert.equal(await register("a"), 200);
  assert.equal(await register("b"), 200);
  assert.equal(await register("c"), 503);
  // 已注册的设备重新注册不占名额
  assert.equal(await register("a"), 200);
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
  const followUp = { ...auth, "x-bodytalk-purpose": "chat-followup" };

  assert.equal((await post("/chat", chatBody, chat)).status, 200);
  assert.equal((await post("/chat", chatBody, chat)).status, 200);
  assert.equal((await post("/chat", chatBody, chat)).status, 429);

  // 后续轮次至少按 20 次提问的 3 倍留，不占提问次数
  for (let i = 0; i < 60; i++) assert.equal((await post("/chat", chatBody, followUp)).status, 200);
  assert.equal((await post("/chat", chatBody, followUp)).status, 429);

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

test("token 预算：按上游返回的实际用量累计，用完当天不再转发", async () => {
  const { post, signIn, store, upstream, upstreamCalls } = setup({ dailyTokensPerDevice: 250, dailyChatLimit: 100 });
  const { device, auth } = await signIn();
  const day = beijingToday();
  const chat = { ...auth, ...asChat };

  // 流式：用量在最后一个数据块里
  upstream.totalTokens = 100;
  await (await post("/chat", chatBody, chat)).text();
  assert.equal((await store.getTokens(device.keyId, day)).device, 100);

  // 非流式
  upstream.totalTokens = 120;
  await (await post("/chat", { ...chatBody, stream: false }, chat)).text();
  assert.equal((await store.getTokens(device.keyId, day)).device, 220);

  // 还没到 250，再放行一次；这次之后超了
  upstream.totalTokens = 80;
  await (await post("/chat", chatBody, chat)).text();
  assert.equal((await store.getTokens(device.keyId, day)).device, 300);

  const blocked = await post("/chat", chatBody, chat);
  assert.equal(blocked.status, 429);
  assert.equal(((await blocked.json()) as { error: string }).error, "daily_token_budget_reached");
  assert.equal(upstreamCalls.length, 3); // 被拦下的请求没有发给上游

  // 天气文案、周日来信不受单设备 token 预算限制，只看自己的次数上限
  assert.equal((await post("/chat", chatBody, auth)).status, 200);

  // 别的设备不受影响
  const another = await signIn();
  assert.equal((await post("/chat", chatBody, another.auth)).status, 200);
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

test("全局 token 预算：所有设备合计用完后，全部暂停", async () => {
  const { post, signIn, upstream } = setup({ dailyTokensGlobal: 150 });
  const first = await signIn();
  const second = await signIn();
  upstream.totalTokens = 100;
  await (await post("/chat", chatBody, first.auth)).text();
  await (await post("/chat", chatBody, second.auth)).text();

  for (const { auth } of [first, second]) {
    const response = await post("/chat", chatBody, auth);
    assert.equal(response.status, 503);
    assert.equal(((await response.json()) as { error: string }).error, "global_budget_exhausted");
  }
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

  // 会员 4 次：前面只成功问过 2 次（被 429 拦掉的不扣次数），升级后还能再问 2 次
  assert.equal((await post("/chat", chatBody, chat)).status, 200);
  assert.equal((await post("/chat", chatBody, chat)).status, 200);
  const proLimited = await post("/chat", chatBody, chat);
  assert.equal(proLimited.status, 429);
  assert.equal(((await proLimited.json()) as { pro: boolean }).pro, true);
});

test("订阅：过期了就回到免费额度；旧凭证不会把到期时间往前提", async () => {
  const { post, signIn, store, clock } = setup();
  const { device, auth } = await signIn();
  const until = Date.now() + 86_400_000;
  assert.equal((await post("/subscription", { transaction: transaction({ expiresDate: until }) }, auth)).status, 200);
  const old = await post("/subscription", { transaction: transaction({ expiresDate: Date.now() - 1000 }) }, auth);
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
  assert.equal(await status(transaction({ revocationDate: Date.now() })), 400);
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

test("订阅：设备重新注册不会丢掉会员", async () => {
  const { post, signIn, store } = setup();
  const { device, auth } = await signIn();
  await post("/subscription", { transaction: transaction() }, auth);
  await signIn(device);
  assert.ok((await store.getDevice(device.keyId))!.proUntil! > Date.now());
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
