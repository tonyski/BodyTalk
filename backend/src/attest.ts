// Apple App Attest 的服务端验证：证明请求来自一台真实设备上、未被篡改的本 App。
// 步骤对照 Apple 文档 “Validating apps that connect to your server”。
//
// 注意：认证数据的字节布局按 WebAuthn 的格式解析（rpIdHash 32 + flags 1 + counter 4 + …）。
// 这部分只用自制的测试数据验证过，还没有拿真机产生的数据跑过。
import { createHash, createPublicKey, createVerify, X509Certificate } from "node:crypto";
import { decodeCbor } from "./cbor.ts";

export interface AttestConfig {
  /** `<TeamID>.<BundleID>`，例如 ABCDE12345.com.bodytalk.app */
  appId: string;
  /** Apple App Attestation Root CA（PEM） */
  rootCA: string;
  /** production：只接受正式环境；development：只接受开发环境；any：都接受（仅用于联调） */
  environment: "production" | "development" | "any";
}

const sha256 = (...parts: Uint8Array[]) => {
  const hash = createHash("sha256");
  for (const part of parts) hash.update(part);
  return hash.digest();
};

const AAGUID_PRODUCTION = Buffer.concat([Buffer.from("appattest"), Buffer.alloc(7)]);
// Apple 的两篇文档对开发环境的取值写法不一致，两个都接受
const AAGUID_DEVELOPMENT = [Buffer.from("appattestdevelop"), Buffer.from("appattestsandbox")];

/** 证书扩展 1.2.840.113635.100.8.2 的 OID 编码 */
const NONCE_OID = Buffer.from([0x06, 0x09, 0x2a, 0x86, 0x48, 0x86, 0xf7, 0x63, 0x64, 0x08, 0x02]);

interface Tlv {
  tag: number;
  value: Buffer;
  end: number;
}

function readTlv(der: Buffer, offset: number): Tlv {
  if (offset + 2 > der.length) throw new Error("DER 格式不对");
  const tag = der[offset]!;
  let length = der[offset + 1]!;
  let start = offset + 2;
  if (length & 0x80) {
    const count = length & 0x7f;
    if (count === 0 || count > 2 || start + count > der.length) throw new Error("DER 格式不对");
    length = der.readUIntBE(start, count);
    start += count;
  }
  if (start + length > der.length) throw new Error("DER 格式不对");
  return { tag, value: der.subarray(start, start + length), end: start + length };
}

/** 从叶子证书里取出 nonce：扩展值是一个 SEQUENCE，里面只有一个 OCTET STRING。 */
function nonceFromCertificate(der: Buffer): Buffer {
  const at = der.indexOf(NONCE_OID);
  if (at < 0) throw new Error("证书里没有 nonce 扩展");
  let tlv = readTlv(der, at + NONCE_OID.length);
  if (tlv.tag === 0x01) tlv = readTlv(der, tlv.end); // 可选的 critical 标志
  if (tlv.tag !== 0x04) throw new Error("nonce 扩展格式不对");
  // 一层层往里找，直到遇到 OCTET STRING
  let inner = tlv.value;
  for (let depth = 0; depth < 4; depth++) {
    const next = readTlv(inner, 0);
    if (next.tag === 0x04) return next.value;
    if ((next.tag & 0x20) === 0) break;
    inner = next.value;
  }
  throw new Error("nonce 扩展格式不对");
}

function parseAuthData(authData: Buffer) {
  if (authData.length < 37) throw new Error("认证数据太短");
  return {
    rpIdHash: authData.subarray(0, 32),
    counter: authData.readUInt32BE(33),
    // 以下只在注册（attestation）时存在
    aaguid: authData.subarray(37, 53),
    credentialId:
      authData.length >= 55 ? authData.subarray(55, 55 + authData.readUInt16BE(53)) : Buffer.alloc(0),
  };
}

function bytes(value: unknown): Buffer {
  if (!(value instanceof Uint8Array)) throw new Error("字段类型不对");
  return Buffer.from(value);
}

/**
 * 验证注册时的 attestation。成功返回这台设备的公钥（PEM），之后用它验证 assertion。
 * `keyId` 是 App 生成密钥时拿到的标识（base64）；`challenge` 是后台刚发给它的一次性挑战。
 */
export function verifyAttestation(
  config: AttestConfig,
  input: { attestation: Uint8Array; keyId: string; challenge: string },
  now = new Date(),
): { publicKey: string } {
  const object = decodeCbor(input.attestation);
  if (!object || typeof object !== "object" || Array.isArray(object) || object instanceof Uint8Array) {
    throw new Error("attestation 格式不对");
  }
  if (object.fmt !== "apple-appattest") throw new Error("attestation 类型不对");
  const statement = object.attStmt;
  if (!statement || typeof statement !== "object" || Array.isArray(statement) || statement instanceof Uint8Array) {
    throw new Error("attestation 格式不对");
  }
  const chain = statement.x5c;
  if (!Array.isArray(chain) || chain.length < 2) throw new Error("证书链不完整");
  const authData = bytes(object.authData);

  // 1. 证书链：叶子 ← 中间证书 ← Apple App Attest 根证书
  const leaf = new X509Certificate(bytes(chain[0]));
  const intermediate = new X509Certificate(bytes(chain[1]));
  const root = new X509Certificate(config.rootCA);
  const chainValid =
    leaf.checkIssued(intermediate) &&
    leaf.verify(intermediate.publicKey) &&
    intermediate.checkIssued(root) &&
    intermediate.verify(root.publicKey);
  if (!chainValid) throw new Error("证书链验证失败");
  for (const certificate of [leaf, intermediate]) {
    if (now < new Date(certificate.validFrom) || now > new Date(certificate.validTo)) {
      throw new Error("证书不在有效期内");
    }
  }

  // 2–4. nonce = SHA256(authData || SHA256(challenge))，必须等于叶子证书扩展里的值
  const nonce = sha256(authData, sha256(Buffer.from(input.challenge)));
  if (!nonce.equals(nonceFromCertificate(leaf.raw))) throw new Error("nonce 不匹配");

  // 5. 公钥（X9.62 未压缩点）的 SHA256 必须等于 keyId
  const jwk = leaf.publicKey.export({ format: "jwk" });
  if (jwk.kty !== "EC" || jwk.crv !== "P-256" || !jwk.x || !jwk.y) throw new Error("公钥类型不对");
  const point = Buffer.concat([Buffer.from([0x04]), Buffer.from(jwk.x, "base64url"), Buffer.from(jwk.y, "base64url")]);
  const keyId = Buffer.from(input.keyId, "base64");
  if (!sha256(point).equals(keyId)) throw new Error("keyId 和公钥不匹配");

  const data = parseAuthData(authData);
  // 6. 必须是给这个 App 的
  if (!data.rpIdHash.equals(sha256(Buffer.from(config.appId)))) throw new Error("不是这个 App 的 attestation");
  // 7. 新密钥的计数器必须是 0
  if (data.counter !== 0) throw new Error("计数器不为 0");
  // 8. 环境
  const isProduction = data.aaguid.equals(AAGUID_PRODUCTION);
  const isDevelopment = AAGUID_DEVELOPMENT.some((value) => data.aaguid.equals(value));
  const environmentOk =
    config.environment === "any"
      ? isProduction || isDevelopment
      : config.environment === "production"
        ? isProduction
        : isDevelopment;
  if (!environmentOk) throw new Error("App Attest 环境不对");
  // 9. credentialId 必须等于 keyId
  if (!data.credentialId.equals(keyId)) throw new Error("credentialId 和 keyId 不匹配");

  return { publicKey: leaf.publicKey.export({ type: "spki", format: "pem" }).toString() };
}

/**
 * 验证之后每次换取会话时的 assertion。成功返回新的计数器，调用方要存下来：
 * 计数器必须单调递增，这样截获的 assertion 不能重放。
 */
export function verifyAssertion(
  config: AttestConfig,
  input: { assertion: Uint8Array; clientData: Uint8Array; publicKey: string; previousCounter: number },
): { counter: number } {
  const object = decodeCbor(input.assertion);
  if (!object || typeof object !== "object" || Array.isArray(object) || object instanceof Uint8Array) {
    throw new Error("assertion 格式不对");
  }
  const signature = bytes(object.signature);
  const authData = bytes(object.authenticatorData);

  // nonce = SHA256(authenticatorData || SHA256(clientData))，签名是对 nonce 做的
  const nonce = sha256(authData, sha256(input.clientData));
  const valid = createVerify("SHA256").update(nonce).verify(createPublicKey(input.publicKey), signature);
  if (!valid) throw new Error("assertion 签名不对");

  const data = parseAuthData(authData);
  if (!data.rpIdHash.equals(sha256(Buffer.from(config.appId)))) throw new Error("不是这个 App 的 assertion");
  if (data.counter <= input.previousCounter) throw new Error("计数器没有递增");
  return { counter: data.counter };
}
