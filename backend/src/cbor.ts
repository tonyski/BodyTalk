// 极小的 CBOR 解码器，只支持 App Attest 用到的子集：
// 无符号/负整数、字节串、文本串、数组、映射、简单值，且都是定长编码。
export type CborValue = number | string | Uint8Array | CborValue[] | { [key: string]: CborValue } | boolean | null;

export function decodeCbor(input: Uint8Array): CborValue {
  const bytes = Buffer.from(input.buffer, input.byteOffset, input.byteLength);
  let offset = 0;

  function fail(): never {
    throw new Error("CBOR 格式不对");
  }

  function readLength(info: number): number {
    if (info < 24) return info;
    const size = info === 24 ? 1 : info === 25 ? 2 : info === 26 ? 4 : fail();
    if (offset + size > bytes.length) fail();
    const value = bytes.readUIntBE(offset, size);
    offset += size;
    return value;
  }

  function read(depth: number): CborValue {
    if (depth > 8 || offset >= bytes.length) fail();
    const head = bytes[offset++]!;
    const major = head >> 5;
    const info = head & 0x1f;
    switch (major) {
      case 0:
        return readLength(info);
      case 1:
        return -1 - readLength(info);
      case 2:
      case 3: {
        const length = readLength(info);
        if (offset + length > bytes.length) fail();
        const slice = bytes.subarray(offset, offset + length);
        offset += length;
        return major === 2 ? new Uint8Array(slice) : slice.toString("utf8");
      }
      case 4: {
        const length = readLength(info);
        if (length > 64) fail();
        return Array.from({ length }, () => read(depth + 1));
      }
      case 5: {
        const length = readLength(info);
        if (length > 64) fail();
        const map: { [key: string]: CborValue } = {};
        for (let i = 0; i < length; i++) {
          const key = read(depth + 1);
          if (typeof key !== "string") fail();
          map[key] = read(depth + 1);
        }
        return map;
      }
      case 7:
        if (info === 20) return false;
        if (info === 21) return true;
        if (info === 22) return null;
        return fail();
      default:
        return fail();
    }
  }

  return read(0);
}
