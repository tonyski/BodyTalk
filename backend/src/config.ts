// 从环境变量组装后台。Node 入口（server.ts）和 Bun 入口（bun.ts）共用。
import { readFileSync } from "node:fs";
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

export const app = createApp({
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

export const port = number("PORT", 8787);
