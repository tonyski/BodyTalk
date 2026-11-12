// 后台自己的会话令牌：HS256 JWT，只带用户 ID 和过期时间。
import { createHmac, timingSafeEqual } from "node:crypto";

const b64url = (input: Buffer | string) => Buffer.from(input).toString("base64url");

export const SESSION_TTL_SECONDS = 60 * 60 * 24 * 90;

export function signSession(userId: string, secret: string, now = Date.now()): string {
  const header = b64url(JSON.stringify({ alg: "HS256", typ: "JWT" }));
  const iat = Math.floor(now / 1000);
  const payload = b64url(JSON.stringify({ sub: userId, iat, exp: iat + SESSION_TTL_SECONDS }));
  const signature = createHmac("sha256", secret).update(`${header}.${payload}`).digest("base64url");
  return `${header}.${payload}.${signature}`;
}

/** 返回用户 ID；签名不对或已过期返回 null。 */
export function verifySession(token: string, secret: string, now = Date.now()): string | null {
  const parts = token.split(".");
  if (parts.length !== 3) return null;
  const [header, payload, signature] = parts as [string, string, string];
  const expected = createHmac("sha256", secret).update(`${header}.${payload}`).digest();
  const given = Buffer.from(signature, "base64url");
  if (given.length !== expected.length || !timingSafeEqual(given, expected)) return null;
  try {
    const claims = JSON.parse(Buffer.from(payload, "base64url").toString()) as { sub?: unknown; exp?: unknown };
    if (typeof claims.sub !== "string" || typeof claims.exp !== "number") return null;
    if (claims.exp * 1000 <= now) return null;
    return claims.sub;
  } catch {
    return null;
  }
}
