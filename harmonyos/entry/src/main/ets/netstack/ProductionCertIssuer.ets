/**
 * 生产证书签发编排件（netstack，implements CertIssuer）：signer/别名供给/
 * 指纹计算三注入（对齐 TlsOutboundClient 构造注入先例）。CN=设备别名
 * （aliasProvider 供给——vault 槽位名参数不用于 CN，身份恒定防指纹漂移）；
 * 指纹恒经注入 fingerprintOf 以证书实际 DER 复算（与 IdentityVault.load
 * 复算口径双层一致）。signer reject/形态校验抛错/fingerprintOf reject 一律
 * 原样上抛——零夹具回退（签发失败显式呈报，AppHost bootstrap 容错日志面消费）。
 * 零 `.so` import（FFI 壳隔离在 CertSignerFFI，host 测试 import 图安全）。
 */
import { CertIssuer } from './IdentityVault';
import { IdentitySource } from '../core/identity/IdentitySource';
import { CertSigner, IssuedPemPair, validateIssuedPemPair } from '../core/identity/IdentityIssuance';

export class ProductionCertIssuer implements CertIssuer {
  private signer: CertSigner;
  private aliasProvider: () => string;
  private fingerprintOf: (certPem: string) => Promise<string>;

  constructor(signer: CertSigner, aliasProvider: () => string,
    fingerprintOf: (certPem: string) => Promise<string>) {
    this.signer = signer;
    this.aliasProvider = aliasProvider;
    this.fingerprintOf = fingerprintOf;
  }

  async issue(alias: string): Promise<IdentitySource> {
    // alias=asset 槽位名（vault 语义）；CN 走注入的设备别名供给
    const pair: IssuedPemPair = await this.signer.issueRaw(this.aliasProvider());
    validateIssuedPemPair(pair);
    const fingerprintHex: string = await this.fingerprintOf(pair.certPem);
    return { certPem: pair.certPem, keyPem: pair.keyPem, fingerprintHex: fingerprintHex };
  }
}
