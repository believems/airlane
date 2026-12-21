/**
 * 指纹计算纯函数层（protocol.md 口径：指纹=证书 DER 的 SHA-256 十六进制）：
 * bytesToHex 字节→小写 hex；fingerprintOfDer 编排 DER→SHA-256→hex
 * （摘要经 DigestSource 注入——设备侧 cryptoFramework 承载归 netstack/CertDigest，
 * host 单测注入假摘要器）；fingerprintsMatch 比对容错单源。
 */

const HEX_CHARS = '0123456789abcdef';

export function bytesToHex(bytes: Uint8Array): string {
  let out = '';
  for (let i = 0; i < bytes.length; i++) {
    out += HEX_CHARS.charAt((bytes[i] >>> 4) & 0x0f);
    out += HEX_CHARS.charAt(bytes[i] & 0x0f);
  }
  return out;
}

export interface DigestSource {
  sha256(data: Uint8Array): Promise<Uint8Array>;
}

/**
 * DER→SHA-256→hex 编排：cert 侧取 DER 的设备调用归 netstack，
 * 本函数只做摘要与 hex 化编排，摘要器入参原样透传。
 */
export async function fingerprintOfDer(der: Uint8Array, digest: DigestSource): Promise<string> {
  const hash: Uint8Array = await digest.sha256(der);
  return bytesToHex(hash);
}

/**
 * 指纹比对容错单源：双侧 trim+lowercase（对端 hex 大小写/空白形态不一）；
 * 空指纹不可判匹配——防把缺失当吻合。
 */
export function fingerprintsMatch(a: string, b: string): boolean {
  const left: string = a.trim().toLowerCase();
  const right: string = b.trim().toLowerCase();
  if (left === '' || right === '') {
    return false;
  }
  return left === right;
}
