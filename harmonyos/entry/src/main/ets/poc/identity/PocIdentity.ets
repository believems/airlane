import { common } from '@kit.AbilityKit';
import { util } from '@kit.ArkTS';
import { cert } from '@kit.DeviceCertificateKit';
import { encodeUtf8 } from '../../core/Text';
import { IdentitySource } from '../../core/identity/IdentitySource';
import { CryptoDigestSource, fingerprintOfEncodingBlob } from '../../netstack/CertDigest';
import { PocLog } from '../PocLog';

export const POC_CERT_RAWFILE = 'poc-identity.pem';
export const POC_KEY_RAWFILE = 'poc-identity-key.pem';

/**
 * PoC 身份：预置自签证书（任务书两步走第一步，运行时 NDK/openssl 签发后置）。
 * 证书随 rawfile 打包，身份跨重启恒定防指纹漂移；真实产品形态为 asset 持久化。
 */
export class PocIdentity implements IdentitySource {
  certPem: string = '';
  keyPem: string = '';
  fingerprintHex: string = '';

  async load(context: common.UIAbilityContext): Promise<void> {
    const manager = context.resourceManager;
    const certBytes: Uint8Array = await manager.getRawFileContent(POC_CERT_RAWFILE);
    const keyBytes: Uint8Array = await manager.getRawFileContent(POC_KEY_RAWFILE);
    const decoder = new util.TextDecoder('utf-8');
    this.certPem = decoder.decodeToString(certBytes);
    this.keyPem = decoder.decodeToString(keyBytes);
    const certBlob: cert.EncodingBlob = {
      data: encodeUtf8(this.certPem),
      encodingFormat: cert.EncodingFormat.FORMAT_PEM
    };
    this.fingerprintHex = await fingerprintOfEncodingBlob(certBlob, new CryptoDigestSource());
    PocLog.append('identity',
      `fp=${this.fingerprintHex.slice(0, 16)}… cert=${this.certPem.length}B key=${this.keyPem.length}B`);
  }
}
