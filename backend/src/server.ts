// Node HTTP 入口。业务逻辑在 app.ts 里，是标准的 Request → Response，
// 换到云函数时只需要换这一层适配。
import { readFileSync } from "node:fs";
import { createServer } from "node:http";
import { Readable } from "node:stream";
import { createApp } from "./app.ts";
import { FileStore } from "./store.ts";

function fail(message: string): never {
  console.error(message);
  process.exit(1);
}

function required(name: string): string {
  return process.env[name] || fail(`缺少环境变量 ${name}，见 .env.example`);
}

const number = (name: string, fallback: number) => Number(process.env[name] ?? fallback);

const sessionSecret = required("SESSION_SECRET");
if (sessionSecret.length < 32) fail("SESSION_SECRET 至少要 32 个字符");

const allowDevAttestation = process.env.ALLOW_DEV_ATTEST === "1";
if (allowDevAttestation) {
  if (process.env.NODE_ENV === "production") fail("ALLOW_DEV_ATTEST 不能在正式环境打开");
  console.warn("ALLOW_DEV_ATTEST 已打开：任何人都能不经设备验证拿到会话令牌。只用于本地联调。");
}

// 根证书从 https://www.apple.com/certificateauthority/private/ 下载（Apple App Attestation Root CA）
const rootCAFile = process.env.APP_ATTEST_ROOT_CA_FILE;
const rootCA = rootCAFile ? readFileSync(rootCAFile, "utf8") : "";
if (!rootCA && !allowDevAttestation) fail("缺少 APP_ATTEST_ROOT_CA_FILE，见 README 的「设备验证」一节");

const environment = process.env.APP_ATTEST_ENV ?? "production";
if (environment !== "production" && environment !== "development" && environment !== "any") {
  fail("APP_ATTEST_ENV 只能是 production、development 或 any");
}

const app = createApp({
  config: {
    deepSeekApiKey: required("DEEPSEEK_API_KEY"),
    deepSeekModel: process.env.DEEPSEEK_MODEL ?? "deepseek-flash",
    deepSeekBaseUrl: process.env.DEEPSEEK_BASE_URL ?? "https://api.deepseek.com",
    sessionSecret,
    attest: {
      appId: allowDevAttestation ? (process.env.APP_ATTEST_APP_ID ?? "") : required("APP_ATTEST_APP_ID"),
      rootCA,
      environment,
    },
    allowDevAttestation,
    dailyChatLimit: number("DAILY_CHAT_LIMIT", 30),
    dailySystemLimit: number("DAILY_SYSTEM_LIMIT", 20),
    dailyTokensPerDevice: number("DAILY_TOKENS_PER_DEVICE", 60_000),
    dailyTokensGlobal: number("DAILY_TOKENS_GLOBAL", 5_000_000),
    dailyNewDevices: number("DAILY_NEW_DEVICES", 500),
    maxTokens: 1000,
  },
  store: await FileStore.open(process.env.DATA_FILE ?? "./data/devices.json"),
});

const port = number("PORT", 8787);

createServer(async (req, res) => {
  const controller = new AbortController();
  res.on("close", () => controller.abort());

  const hasBody = req.method !== "GET" && req.method !== "HEAD";
  let request: Request;
  try {
    request = new Request(new URL(req.url ?? "/", `http://${req.headers.host ?? "localhost"}`), {
      method: req.method,
      headers: Object.entries(req.headers).flatMap(([key, value]) =>
        value === undefined ? [] : [[key, Array.isArray(value) ? value.join(", ") : value] as [string, string]],
      ),
      body: hasBody ? (Readable.toWeb(req) as ReadableStream) : undefined,
      duplex: "half",
      signal: controller.signal,
    } as RequestInit);
  } catch {
    // 畸形的 URL 或请求头：回 400，而不是让未捕获的异常把进程带走
    res.writeHead(400).end();
    return;
  }

  const response = await app(request);
  res.writeHead(response.status, Object.fromEntries(response.headers));
  if (response.body) {
    try {
      for await (const chunk of response.body) res.write(chunk);
    } catch {
      // 客户端断开或上游中断
    }
  }
  res.end();
  // 只记方法、路径和状态码；不记请求正文
  console.log(`${req.method} ${new URL(request.url).pathname} ${response.status}`);
}).listen(port, () => console.log(`bodytalk-backend 监听 :${port}`));
