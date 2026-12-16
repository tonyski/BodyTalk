// 验证 App 发来的订阅凭证：StoreKit 2 的 Transaction.jwsRepresentation。
// 步骤对照 Apple 的 app-store-server-library：证书链追溯到 Apple Root CA - G3、
// 叶子和中间证书带 Apple 的标记扩展、ES256 签名正确，再看交易内容。
import { createPublicKey, createVerify, sign, X509Certificate } from "node:crypto";
import type { Subscription } from "./store.ts";

export interface StoreKitConfig {
  /** 接受哪些环境的交易，省略时只接受 Production。正式后台同时接受 Sandbox：TestFlight 和 App 审核的购买都是沙盒交易 */
  environments?: readonly ("Production" | "Sandbox")[];
  appAppleId?: number;
  serverAPI?: { issuerId: string; keyId: string; privateKey: string };
  /** App 的 Bundle ID，凭证必须是给这个 App 的 */
  bundleId: string;
  /** Apple Root CA - G3（PEM） */
  rootCA: string;
  /** 只用于本地联调：接受 Xcode 本地 StoreKit 测试签出的凭证（证书链不是 Apple 的，不验签） */
  allowXcode: boolean;
  /** 允许的订阅商品 ID 白名单（省略时不限制） */
  productIds?: readonly string[];
}

interface VerifiedSubscription {
  originalTransactionId: string;
  entitlement: Subscription;
  environment: string;
}

/** 证书扩展 1.2.840.113635.100.6.11.1（叶子：App Store 收据签名）的 OID 编码 */
const LEAF_OID = Buffer.from([0x06, 0x0a, 0x2a, 0x86, 0x48, 0x86, 0xf7, 0x63, 0x64, 0x06, 0x0b, 0x01]);
/** 证书扩展 1.2.840.113635.100.6.2.1（中间证书：Apple WWDR）的 OID 编码 */
const INTERMEDIATE_OID = Buffer.from([0x06, 0x0a, 0x2a, 0x86, 0x48, 0x86, 0xf7, 0x63, 0x64, 0x06, 0x02, 0x01]);

const acceptsEnvironment = (config: StoreKitConfig, environment: unknown) =>
  (config.environments ?? ["Production"]).some((item) => item === environment);

const decodeJson = (part: string): Record<string, unknown> => {
  const value: unknown = JSON.parse(Buffer.from(part, "base64url").toString("utf8"));
  if (!value || typeof value !== "object" || Array.isArray(value)) throw new Error("凭证格式不对");
  return value as Record<string, unknown>;
};

/** 缓存解析过的 Apple Root CA 证书，避免每次请求重复解析 PEM */
const rootCACache = new Map<string, X509Certificate>();
const cachedRootCA = (pem: string): X509Certificate => {
  let cert = rootCACache.get(pem);
  if (!cert) {
    cert = new X509Certificate(pem);
    rootCACache.set(pem, cert);
  }
  return cert;
};

/** ES256 的 r||s（各 32 字节）转成 DER 的 SEQUENCE { INTEGER r, INTEGER s } */
function p1363ToDer(signature: Buffer): Buffer {
  if (signature.length !== 64) throw new Error("签名长度不对");
  const integer = (part: Buffer) => {
    let start = 0;
    while (start < part.length - 1 && part[start] === 0) start++;
    const trimmed = part.subarray(start);
    const body = trimmed[0]! & 0x80 ? Buffer.concat([Buffer.from([0]), trimmed]) : trimmed;
    return Buffer.concat([Buffer.from([0x02, body.length]), body]);
  };
  const body = Buffer.concat([integer(signature.subarray(0, 32)), integer(signature.subarray(32))]);
  return Buffer.concat([Buffer.from([0x30, body.length]), body]);
}

function verifyPayload(config: StoreKitConfig, jws: string, allowLocal = false): Record<string, unknown> {
  const parts = jws.split(".");
  if (parts.length !== 3) throw new Error("凭证格式不对");
  const [headerPart, payloadPart, signaturePart] = parts as [string, string, string];
  const header = decodeJson(headerPart);
  const payload = decodeJson(payloadPart);

  const environment = String(payload.environment ?? "");
  const isXcode = environment === "Xcode";
  if (isXcode) {
    if (!config.allowXcode || !allowLocal) throw new Error("不接受 Xcode 本地测试的凭证");
  } else {
    if (environment && !acceptsEnvironment(config, environment)) throw new Error("环境不对");
    if (header.alg !== "ES256") throw new Error("签名算法不对");
    const chain = header.x5c;
    if (!Array.isArray(chain) || chain.length < 2 || !chain.every((item) => typeof item === "string")) {
      throw new Error("证书链不完整");
    }
    const leaf = new X509Certificate(Buffer.from(chain[0] as string, "base64"));
    const intermediate = new X509Certificate(Buffer.from(chain[1] as string, "base64"));
    const root = cachedRootCA(config.rootCA);
    const chainValid =
      leaf.checkIssued(intermediate) &&
      leaf.verify(intermediate.publicKey) &&
      intermediate.checkIssued(root) &&
      intermediate.verify(root.publicKey);
    if (!chainValid) throw new Error("证书链验证失败");
    if (!leaf.raw.includes(LEAF_OID) || !intermediate.raw.includes(INTERMEDIATE_OID)) {
      throw new Error("证书不是 App Store 签发的");
    }
    // 证书有效期按凭证的签发时间看（Apple 的库也是这样）：旧凭证的证书后来过期了，凭证本身仍然有效
    const signedAt = typeof payload.signedDate === "number" ? new Date(payload.signedDate) : new Date();
    if (!Number.isFinite(signedAt.getTime())) throw new Error("签发时间不对");
    for (const certificate of [leaf, intermediate]) {
      if (signedAt < new Date(certificate.validFrom) || signedAt > new Date(certificate.validTo)) {
        throw new Error("证书不在有效期内");
      }
    }
    // Workers 的 node:crypto 不认 verify() 里 { key: KeyObject, dsaEncoding } 这种写法，线上会直接抛错：
    // 跟 attest.ts 一样用 PEM 公钥 + DER 签名（JWS 里的 ES256 签名是 r||s 拼起来的 64 字节）
    const signed = createVerify("SHA256")
      .update(`${headerPart}.${payloadPart}`)
      .verify(createPublicKey(leaf.publicKey.export({ type: "spki", format: "pem" })), p1363ToDer(Buffer.from(signaturePart, "base64url")));
    if (!signed) throw new Error("签名不对");
  }

  return payload;
}

function numberField(value: unknown): number {
  if (typeof value !== "number" || !Number.isSafeInteger(value) || value < 0) throw new Error("日期不对");
  return value;
}

export function verifySubscription(config: StoreKitConfig, jws: string): VerifiedSubscription {
  const payload = verifyPayload(config, jws, true);
  const environment = String(payload.environment ?? "");
  if (environment !== "Xcode" && !acceptsEnvironment(config, environment)) throw new Error("环境不对");
  if (payload.bundleId !== config.bundleId || payload.type !== "Auto-Renewable Subscription") {
    throw new Error("不是这个 App 的订阅");
  }
  const { productId, originalTransactionId } = payload;
  if (typeof originalTransactionId !== "string" || !/^\d{1,32}$/.test(originalTransactionId)) {
    throw new Error("缺少原始交易标识");
  }
  if (typeof productId !== "string" || (config.productIds && !config.productIds.includes(productId))) {
    throw new Error("不是支持的订阅商品");
  }
  const expiresAt = numberField(payload.expiresDate);
  return {
    originalTransactionId, environment,
    entitlement: {
      id: `${environment}:${originalTransactionId}`,
      until: payload.revocationDate == null && payload.isUpgraded !== true ? expiresAt : 0,
      signedAt: numberField(payload.signedDate),
      purchaseAt: numberField(payload.purchaseDate),
      notification: false,
      revoked: payload.revocationDate != null,
    },
  };
}

function verifyRenewalInfo(config: StoreKitConfig, jws: unknown, transaction: VerifiedSubscription) {
  if (typeof jws !== "string") throw new Error("缺少续费信息");
  const renewal = verifyPayload(config, jws);
  if (renewal.originalTransactionId !== transaction.originalTransactionId || renewal.environment !== transaction.environment) {
    throw new Error("续费信息不匹配");
  }
  return renewal;
}

interface SubscriptionStatus {
  status?: unknown;
  signedTransactionInfo?: unknown;
  signedRenewalInfo?: unknown;
}

function untilForStatus(
  config: StoreKitConfig, status: SubscriptionStatus, transaction: VerifiedSubscription,
  renewal?: ReturnType<typeof verifyRenewalInfo>,
): number {
  switch (status.status) {
    case 1: return transaction.entitlement.until;
    case 4: return numberField((renewal ?? verifyRenewalInfo(config, status.signedRenewalInfo, transaction)).gracePeriodExpiresDate);
    case 2:
    case 3:
    case 5: return 0;
    default: throw new Error("订阅状态不对");
  }
}

const entitlementEvents = new Set([
  "SUBSCRIBED", "DID_RENEW", "DID_FAIL_TO_RENEW", "EXPIRED", "GRACE_PERIOD_EXPIRED",
  "REFUND", "REFUND_REVERSED", "REVOKE", "RENEWAL_EXTENDED", "OFFER_REDEEMED",
]);

export function verifyNotification(config: StoreKitConfig, jws: string): Subscription | undefined {
  const notification = verifyPayload(config, jws);
  if (!entitlementEvents.has(String(notification.notificationType))) return undefined;
  const data = notification.data as (SubscriptionStatus & { bundleId?: unknown; appAppleId?: unknown; environment?: unknown }) | undefined;
  if (!data || data.bundleId !== config.bundleId || !acceptsEnvironment(config, data.environment) ||
      (config.appAppleId !== undefined && data.environment === "Production" && data.appAppleId !== config.appAppleId) ||
      typeof data.signedTransactionInfo !== "string") {
    throw new Error("通知与 App 不匹配");
  }
  const transaction = verifySubscription(config, data.signedTransactionInfo);
  if (transaction.environment !== data.environment) throw new Error("交易环境不匹配");
  const revoked = data.status === 5 || notification.notificationType === "REFUND" || notification.notificationType === "REVOKE";
  const until = revoked ? 0 : untilForStatus(config, data, transaction);
  return { ...transaction.entitlement, until, revoked, signedAt: numberField(notification.signedDate), notification: true };
}

export async function getSubscriptionStatus(
  config: StoreKitConfig, transaction: VerifiedSubscription, fetchImpl: typeof fetch, now: number,
): Promise<Subscription> {
  if (!config.serverAPI) return transaction.entitlement;
  const { issuerId, keyId, privateKey } = config.serverAPI;
  const iat = Math.floor(now / 1000);
  const encode = (value: object) => Buffer.from(JSON.stringify(value)).toString("base64url");
  const jwt = `${encode({ alg: "ES256", kid: keyId, typ: "JWT" })}.${encode({
    iss: issuerId, iat, exp: iat + 300, aud: "appstoreconnect-v1", bid: config.bundleId,
  })}`;
  const signature = sign("sha256", Buffer.from(jwt), { key: privateKey, dsaEncoding: "ieee-p1363" });
  const host = transaction.environment === "Sandbox" ? "api.storekit-sandbox.apple.com" : "api.storekit.apple.com";
  const response = await fetchImpl(`https://${host}/inApps/v1/subscriptions/${transaction.originalTransactionId}`, {
    headers: { authorization: `Bearer ${jwt}.${signature.toString("base64url")}` },
    signal: AbortSignal.timeout(5000),
  });
  if (!response.ok) throw new Error("Apple 订阅状态查询失败");
  const payload = await response.json() as {
    bundleId?: string; environment?: string; appAppleId?: number;
    data?: Array<{ lastTransactions?: Array<SubscriptionStatus & { originalTransactionId?: string }> }>;
  };
  if (payload.bundleId !== config.bundleId || payload.environment !== transaction.environment ||
      (config.appAppleId !== undefined && payload.environment === "Production" && payload.appAppleId !== config.appAppleId)) {
    throw new Error("Apple 订阅状态与 App 不匹配");
  }
  const status = payload.data?.flatMap((group) => group.lastTransactions ?? [])
    .find((item) => item.originalTransactionId === transaction.originalTransactionId);
  if (typeof status?.signedTransactionInfo !== "string") throw new Error("Apple 未返回订阅状态");
  const latest = verifySubscription(config, status.signedTransactionInfo);
  if (latest.originalTransactionId !== transaction.originalTransactionId) throw new Error("Apple 返回的交易不匹配");
  const renewal = status.signedRenewalInfo === undefined
    ? undefined : verifyRenewalInfo(config, status.signedRenewalInfo, latest);
  const signedAt = renewal
    ? Math.max(latest.entitlement.signedAt, numberField(renewal.signedDate))
    : latest.entitlement.signedAt;
  const revoked = status.status === 5 || latest.entitlement.revoked === true;
  return {
    ...latest.entitlement, until: revoked ? 0 : untilForStatus(config, status, latest, renewal),
    revoked, signedAt, notification: true,
  };
}
