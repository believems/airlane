/**
 * 预置证书联调签发器（D1 甲，poc 侧接线）：implements CertIssuer，从 rawfile
 * 取预置自签证书/密钥（PocIdentity 同形态）返回身份三元组，供 IdentityVault
 * 首启动签发入 asset。每包同指纹仅联调用——每设备唯一指纹的 NDK OpenSSL FFI
 * 签发单点真机批前补齐。
 */
import { common } from '@kit.AbilityKit';
import { cert } from '@kit.DeviceCertificateKit';
import { CertIssuer } from '../../netstack/IdentityVault';
import { IdentitySource } from '../../core/identity/IdentitySource';
import { encodeUtf8, decodeUtf8 } from '../../core/Text';
import { CryptoDigestSource, fingerprintOfEncodingBlob } from '../../netstack/CertDigest';
import { POC_CERT_RAWFILE, POC_KEY_RAWFILE } from './PocIdentity';

export class PocCertIssuer implements CertIssuer {
  private context: common.UIAbilityContext;

  constructor(context: common.UIAbilityContext) {
    this.context = context;
  }

  async issue(alias: string): Promise<IdentitySource> {
    const manager = this.context.resourceManager;
    const certBytes: Uint8Array = await manager.getRawFileContent(POC_CERT_RAWFILE);
    const keyBytes: Uint8Array = await manager.getRawFileContent(POC_KEY_RAWFILE);
    const certPem: string = decodeUtf8(certBytes);
    const keyPem: string = decodeUtf8(keyBytes);
    const blob: cert.EncodingBlob = {
      data: encodeUtf8(certPem),
      encodingFormat: cert.EncodingFormat.FORMAT_PEM
    };
    const fingerprintHex: string = await fingerprintOfEncodingBlob(blob, new CryptoDigestSource());
    const issued: IdentitySource = { certPem: certPem, keyPem: keyPem, fingerprintHex: fingerprintHex };
    return issued;
  }
}
