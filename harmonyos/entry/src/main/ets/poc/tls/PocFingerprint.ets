import { cert } from '@kit.DeviceCertificateKit';
import { cryptoFramework } from '@kit.CryptoArchitectureKit';
import { pocEncodeUtf8 } from '../PocText';

const POC_HEX_CHARS = '0123456789abcdef';

export function pocBytesToHex(bytes: Uint8Array): string {
  let out = '';
  for (let i = 0; i < bytes.length; i++) {
    out += POC_HEX_CHARS.charAt((bytes[i] >>> 4) & 0x0f);
    out += POC_HEX_CHARS.charAt(bytes[i] & 0x0f);
  }
  return out;
}

/**
 * 指纹 = 证书 DER 的 SHA-256 十六进制（protocol.md 口径）。
 * 输入为任意 EncodingBlob（PEM/DER），统一经 createX509Cert→getEncoded 取 DER 后计算。
 */
export async function pocFingerprintOfBlob(blob: cert.EncodingBlob): Promise<string> {
  const x509: cert.X509Cert = await cert.createX509Cert(blob);
  const der: cert.EncodingBlob = await x509.getEncoded();
  const md: cryptoFramework.Md = cryptoFramework.createMd('SHA256');
  const input: cryptoFramework.DataBlob = { data: der.data };
  await md.update(input);
  const digest: cryptoFramework.DataBlob = await md.digest();
  return pocBytesToHex(digest.data);
}

export async function pocFingerprintOfPem(pem: string): Promise<string> {
  const blob: cert.EncodingBlob = {
    data: pocEncodeUtf8(pem),
    encodingFormat: cert.EncodingFormat.FORMAT_PEM
  };
  return await pocFingerprintOfBlob(blob);
}
