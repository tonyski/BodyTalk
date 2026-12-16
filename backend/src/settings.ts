// 从 Worker 的环境变量组装 AppConfig。
import type { AppConfig } from "./app.ts";

export type Env = Record<string, string | undefined>;

/** 配置不对时抛出的错误，消息直接给部署的人看 */
export class ConfigError extends Error {}

export function configFromEnv(env: Env): AppConfig {
  const fail = (message: string): never => {
    throw new ConfigError(message);
  };
  const required = (name: string) => env[name] || fail(`缺少环境变量 ${name}，见 wrangler.toml 和 .dev.vars.example`);
  const number = (name: string, fallback: number) => {
    const value = Number(env[name] || fallback);
    return Number.isSafeInteger(value) && value >= 0 ? value : fail(`${name} 必须是非负整数`);
  };

  const sessionSecret = required("SESSION_SECRET");
  if (sessionSecret.length < 32) fail("SESSION_SECRET 至少要 32 个字符");

  const adminToken = env.ADMIN_TOKEN || undefined;
  if (adminToken && adminToken.length < 32) fail("ADMIN_TOKEN 至少要 32 个字符");

  const allowDevAttestation = env.ALLOW_DEV_ATTEST === "1";
  // 打开后任何人都能不经设备验证拿到会话令牌，只允许在 NODE_ENV=development 时打开
  if (allowDevAttestation && env.NODE_ENV !== "development") fail("ALLOW_DEV_ATTEST 只能在 NODE_ENV=development 时打开");
  // Apple App Attestation Root CA 的 PEM 文本（公开证书，写在 wrangler.toml 里）
  const rootCA = env.APP_ATTEST_ROOT_CA ?? "";
  if (!rootCA && !allowDevAttestation) fail("缺少 Apple App Attestation 根证书，见 README 的「设备验证」一节");

  const environment = env.APP_ATTEST_ENV || "production";
  if (environment !== "production" && environment !== "development" && environment !== "any") {
    fail("APP_ATTEST_ENV 只能是 production、development 或 any");
  }

  // 订阅凭证的 Bundle ID 默认取 APP_ATTEST_APP_ID 里 TeamID 后面那段
  const appId = env.APP_ATTEST_APP_ID ?? "";
  const dot = appId.indexOf(".");
  const bundleId = env.APP_BUNDLE_ID || (dot >= 0 ? appId.slice(dot + 1) : "");
  if (!bundleId) fail("缺少 APP_BUNDLE_ID（或 APP_ATTEST_APP_ID）");
  // Apple Root CA - G3 的 PEM 文本（公开证书，写在 wrangler.toml 里）
  const storeKitRootCA = env.APPLE_ROOT_CA_G3 ?? "";
  if (!storeKitRootCA && !allowDevAttestation) fail("缺少 Apple Root CA - G3，见 README 的「订阅」一节");

  // 逗号分隔，如 "Production,Sandbox"
  const storeKitEnvironments = (env.STOREKIT_ENV || "Production").split(",").map((item) => item.trim());
  if (!storeKitEnvironments.every((item) => item === "Production" || item === "Sandbox")) {
    return fail("STOREKIT_ENV 只能是 Production、Sandbox，或用逗号同时写两个");
  }
  const serverAPI = env.APPLE_IAP_ISSUER_ID || env.APPLE_IAP_KEY_ID || env.APPLE_IAP_PRIVATE_KEY
    ? {
        issuerId: required("APPLE_IAP_ISSUER_ID"),
        keyId: required("APPLE_IAP_KEY_ID"),
        privateKey: required("APPLE_IAP_PRIVATE_KEY"),
      }
    : undefined;
  const dailyTokensGlobal = number("DAILY_TOKENS_GLOBAL", 5_000_000);
  const dailyTokensReservedPro = number("DAILY_TOKENS_RESERVED_PRO", Math.floor(dailyTokensGlobal / 5));
  if (dailyTokensReservedPro > dailyTokensGlobal) return fail("DAILY_TOKENS_RESERVED_PRO 不能超过全局预算");

  return {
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
    storeKit: {
      bundleId,
      rootCA: storeKitRootCA,
      environments: storeKitEnvironments as ("Production" | "Sandbox")[],
      appAppleId: env.APPLE_APP_ID ? number("APPLE_APP_ID", 0) : undefined,
      serverAPI,
      allowXcode: allowDevAttestation,
      productIds: ["com.bodytalk.app.pro.yearly", "com.bodytalk.app.pro.monthly"],
    },
    dailyChatLimit: number("DAILY_CHAT_LIMIT", 1),
    dailyChatLimitPro: number("DAILY_CHAT_LIMIT_PRO", 200),
    dailyPlanLimitPro: number("DAILY_PLAN_LIMIT_PRO", 20),
    dailyTokensReservedPro,
    dailySystemLimit: number("DAILY_SYSTEM_LIMIT", 20),
    dailyTokensPerDevice: number("DAILY_TOKENS_PER_DEVICE", 150_000),
    dailyTokensPerDevicePro: number("DAILY_TOKENS_PER_DEVICE_PRO", 800_000),
    dailyTokensGlobal,
    dailyNewDevices: number("DAILY_NEW_DEVICES", 500),
    maxTokens: 1000,
    adminToken,
  };
}
