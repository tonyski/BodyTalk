// 从环境变量组装 AppConfig。Node / Bun 入口（config.ts）和 Cloudflare Worker 入口（worker.ts）共用。
import type { AppConfig } from "./app.ts";

export type Env = Record<string, string | undefined>;

/** 配置不对时抛出的错误，消息直接给部署的人看 */
export class ConfigError extends Error {}

/** `rootCA` 是 Apple App Attestation Root CA 的 PEM 文本；各入口自己决定从文件还是变量里读。 */
export function configFromEnv(env: Env, rootCA: string): { config: AppConfig; warnings: string[] } {
  const fail = (message: string): never => {
    throw new ConfigError(message);
  };
  const required = (name: string) => env[name] || fail(`缺少环境变量 ${name}，见 .env.example`);
  const number = (name: string, fallback: number) => {
    const value = Number(env[name] || fallback);
    return Number.isFinite(value) ? value : fail(`${name} 必须是数字`);
  };
  const warnings: string[] = [];

  const sessionSecret = required("SESSION_SECRET");
  if (sessionSecret.length < 32) fail("SESSION_SECRET 至少要 32 个字符");

  const allowDevAttestation = env.ALLOW_DEV_ATTEST === "1";
  if (allowDevAttestation) {
    if (env.NODE_ENV === "production") fail("ALLOW_DEV_ATTEST 不能在正式环境打开");
    warnings.push("ALLOW_DEV_ATTEST 已打开：任何人都能不经设备验证拿到会话令牌。只用于本地联调。");
  }
  if (!rootCA && !allowDevAttestation) fail("缺少 Apple App Attestation 根证书，见 README 的「设备验证」一节");

  const environment = env.APP_ATTEST_ENV || "production";
  if (environment !== "production" && environment !== "development" && environment !== "any") {
    fail("APP_ATTEST_ENV 只能是 production、development 或 any");
  }

  return {
    warnings,
    config: {
      deepSeekApiKey: required("DEEPSEEK_API_KEY"),
      deepSeekModel: env.DEEPSEEK_MODEL || "deepseek-flash",
      deepSeekBaseUrl: env.DEEPSEEK_BASE_URL || "https://api.deepseek.com",
      sessionSecret,
      attest: {
        appId: allowDevAttestation ? (env.APP_ATTEST_APP_ID ?? "") : required("APP_ATTEST_APP_ID"),
        rootCA,
        environment: environment as AppConfig["attest"]["environment"],
      },
      allowDevAttestation,
      dailyChatLimit: number("DAILY_CHAT_LIMIT", 30),
      dailySystemLimit: number("DAILY_SYSTEM_LIMIT", 20),
      dailyTokensPerDevice: number("DAILY_TOKENS_PER_DEVICE", 60_000),
      dailyTokensGlobal: number("DAILY_TOKENS_GLOBAL", 5_000_000),
      dailyNewDevices: number("DAILY_NEW_DEVICES", 500),
      maxTokens: 1000,
    },
  };
}
