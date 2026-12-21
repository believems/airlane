/**
 * 设备侧摘要承载（netstack 薄壳）：CryptoDigestSource 封装 cryptoFramework
 * createMd('SHA256')；fingerprintOfEncodingBlob 将任意 EncodingBlob（PEM/DER）
 * 统一经 createX509Cert→getEncoded 取 DER 后委托 core 编排。
 * 设备 API 运行验收挂真机，host 侧只保编译。
 */
import { cert } from '@kit.DeviceCertificateKit';
import { cryptoFramework } from '@kit.CryptoArchitectureKit';
import { DigestSource, fingerprintOfDer } from '../core/identity/Fingerprint';

export class CryptoDigestSource implements DigestSource {
  async sha256(data: Uint8Array): Promise<Uint8Array> {
    const md: cryptoFramework.Md = cryptoFramework.createMd('SHA256');
    const input: cryptoFramework.DataBlob = { data: data };
    await md.update(input);
    const digest: cryptoFramework.DataBlob = await md.digest();
    return digest.data;
  }
}

/**
 * 指纹 = 证书 DER 的 SHA-256 十六进制（protocol.md 口径）：
 * PEM/DER 入参统一归一为 DER 再计算，摘要器经注入供给。
 */
export async function fingerprintOfEncodingBlob(blob: cert.EncodingBlob, digest: DigestSource): Promise<string> {
  const x509: cert.X509Cert = await cert.createX509Cert(blob);
  const der: cert.EncodingBlob = await x509.getEncoded();
  return await fingerprintOfDer(der.data, digest);
}
