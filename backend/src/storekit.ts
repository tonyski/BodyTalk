// 验证 App 发来的订阅凭证：StoreKit 2 的 Transaction.jwsRepresentation。
// 步骤对照 Apple 的 app-store-server-library：证书链追溯到 Apple Root CA - G3、
// 叶子和中间证书带 Apple 的标记扩展、ES256 签名正确，再看交易内容。
import { verify, X509Certificate } from "node:crypto";

export interface StoreKitConfig {
  /** App 的 Bundle ID，凭证必须是给这个 App 的 */
  bundleId: string;
  /** Apple Root CA - G3（PEM） */
  rootCA: string;
  /** 只用于本地联调：接受 Xcode 本地 StoreKit 测试签出的凭证（证书链不是 Apple 的，不验签） */
  allowXcode: boolean;
  /** 允许的订阅商品 ID 白名单（省略时不限制） */
  productIds?: readonly string[];
}

export interface VerifiedSubscription {
  /** 会员到期时间（毫秒） */
  expiresAt: number;
  productId: string;
  environment: string;
}

/** 证书扩展 1.2.840.113635.100.6.11.1（叶子：App Store 收据签名）的 OID 编码 */
const LEAF_OID = Buffer.from([0x06, 0x0a, 0x2a, 0x86, 0x48, 0x86, 0xf7, 0x63, 0x64, 0x06, 0x0b, 0x01]);
/** 证书扩展 1.2.840.113635.100.6.2.1（中间证书：Apple WWDR）的 OID 编码 */
const INTERMEDIATE_OID = Buffer.from([0x06, 0x0a, 0x2a, 0x86, 0x48, 0x86, 0xf7, 0x63, 0x64, 0x06, 0x02, 0x01]);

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

/** 验证一笔订阅交易。凭证不可信时抛错；可信就返回到期时间（可能已经过期，由调用方判断）。 */
export function verifySubscription(config: StoreKitConfig, jws: string): VerifiedSubscription {
  const parts = jws.split(".");
  if (parts.length !== 3) throw new Error("凭证格式不对");
  const [headerPart, payloadPart, signaturePart] = parts as [string, string, string];
  const header = decodeJson(headerPart);
  const payload = decodeJson(payloadPart);

  const environment = String(payload.environment ?? "");
  const isXcode = environment === "Xcode";
  if (isXcode) {
    if (!config.allowXcode) throw new Error("不接受 Xcode 本地测试的凭证");
  } else {
    if (environment !== "Production" && environment !== "Sandbox") throw new Error("环境不对");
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
    const signed = verify(
      "sha256",
      Buffer.from(`${headerPart}.${payloadPart}`),
      { key: leaf.publicKey, dsaEncoding: "ieee-p1363" },
      Buffer.from(signaturePart, "base64url"),
    );
    if (!signed) throw new Error("签名不对");
  }

  if (payload.bundleId !== config.bundleId) throw new Error("不是这个 App 的凭证");
  if (payload.type !== "Auto-Renewable Subscription") throw new Error("不是订阅");
  if (payload.revocationDate != null) throw new Error("已退款或撤销");
  if (typeof payload.expiresDate !== "number" || typeof payload.productId !== "string") {
    throw new Error("凭证缺少字段");
  }
  if (config.productIds && !config.productIds.includes(payload.productId)) {
    throw new Error("不是支持的订阅商品");
  }
  return { expiresAt: payload.expiresDate, productId: payload.productId, environment };
}
