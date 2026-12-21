/**
 * 身份供给契约（B 稿 §7）：出站出示与监听同一张证书——
 * certPem/keyPem/fingerprintHex 三元组，身份恒定防指纹漂移。
 * 实现形态：预置证书联调（poc/identity/PocIdentity）与
 * asset 持久化生产（netstack/IdentityVault）。
 */
export interface IdentitySource {
  readonly certPem: string;
  readonly keyPem: string;
  readonly fingerprintHex: string;
}
