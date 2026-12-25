import { describe, it, expect } from '@ohos/hypium';
import { CertSigner, IssuedPemPair, validateIssuedPemPair } from '../main/ets/core/identity/IdentityIssuance';
import { IdentitySource } from '../main/ets/core/identity/IdentitySource';
import { ProductionCertIssuer } from '../main/ets/netstack/ProductionCertIssuer';

/**
 * 断言助手：执行必抛错的动作，返回抛出的错误消息（未抛错返回空串）。
 */
function expectThrow(action: () => void): string {
  try {
    action();
  } catch (err) {
    return (err as Error).message;
  }
  return '';
}

const WELL_CERT_PEM = '-----BEGIN CERTIFICATE-----\nMIIBdzCCAS2gAwIBAgIQ7gKx9v\n-----END CERTIFICATE-----\n';
const WELL_KEY_PEM = '-----BEGIN PRIVATE KEY-----\nMIIEvQIBADANBgkqhkiG9w0BAQ\n-----END PRIVATE KEY-----\n';

function pairOf(certPem: string, keyPem: string): IssuedPemPair {
  return { certPem: certPem, keyPem: keyPem };
}

/**
 * 记录型假签发器：host 单测注入形态——记录调用次数与收到的 alias，
 * 可编程返回产物对或 reject（设备真实现=CertSignerFFI，napi 承载）。
 */
class FakeCertSigner implements CertSigner {
  calls: number = 0;
  lastAlias: string = '';
  pair: IssuedPemPair;
  failure: Error | null = null;

  constructor(pair: IssuedPemPair) {
    this.pair = pair;
  }

  async issueRaw(alias: string): Promise<IssuedPemPair> {
    this.calls += 1;
    this.lastAlias = alias;
    if (this.failure !== null) {
      return Promise.reject(this.failure);
    }
    return this.pair;
  }
}

/**
 * 记录型假指纹计算：记录调用次数与入参原文，可编程定值返回或 reject
 * （设备真实现=CertDigest.fingerprintOfPem，certFramework 承载）。
 */
class RecordingFingerprintOf {
  calls: number = 0;
  lastInput: string = '';
  value: string = '00112233445566778899aabbccddeeff00112233445566778899aabbccddeeff';
  failure: Error | null = null;

  compute(certPem: string): Promise<string> {
    this.calls += 1;
    this.lastInput = certPem;
    if (this.failure !== null) {
      return Promise.reject(this.failure);
    }
    return Promise.resolve(this.value);
  }
}

function issuerOf(signer: FakeCertSigner, alias: string, fp: RecordingFingerprintOf): ProductionCertIssuer {
  return new ProductionCertIssuer(signer, (): string => alias,
    (certPem: string): Promise<string> => fp.compute(certPem));
}

/**
 * IdentityIssuance 单测：签发产物 PEM 形态校验——合法头尾+非空双串零抛错；
 * 缺任一头尾标记/空串/纯空白/头尾间零内容/头尾不配对（槽位互换）均显式抛错
 * （FFI 输出损坏拦截，防静默入 asset 持久化为坏身份）。
 * ProductionCertIssuer 编排单测：三元组=signer 原文零变换+指纹定值；指纹恰
 * 调一次且入参=certPem（与证书绑定不与 key 绑定）；CN=aliasProvider 注入值
 * （vault 槽位名不透传）；signer/validate/指纹三路失败一律原样上抛零静默。
 */
export default function identityIssuanceTest() {
  describe('IdentityIssuanceTest', () => {
    it('validateIssuedPemPair_acceptsWellFormedPair', 0, () => {
      expect(expectThrow((): void => {
        validateIssuedPemPair(pairOf(WELL_CERT_PEM, WELL_KEY_PEM));
      })).assertEqual('');
    });

    it('validateIssuedPemPair_rejectsMissingMarkers', 0, () => {
      // 缺 BEGIN CERTIFICATE
      expect(expectThrow((): void => {
        validateIssuedPemPair(pairOf(WELL_CERT_PEM.replace('-----BEGIN CERTIFICATE-----', ''), WELL_KEY_PEM));
      }).length > 0).assertTrue();
      // 缺 END CERTIFICATE
      expect(expectThrow((): void => {
        validateIssuedPemPair(pairOf(WELL_CERT_PEM.replace('-----END CERTIFICATE-----', ''), WELL_KEY_PEM));
      }).length > 0).assertTrue();
      // 缺 BEGIN PRIVATE KEY
      expect(expectThrow((): void => {
        validateIssuedPemPair(pairOf(WELL_CERT_PEM, WELL_KEY_PEM.replace('-----BEGIN PRIVATE KEY-----', '')));
      }).length > 0).assertTrue();
      // 缺 END PRIVATE KEY
      expect(expectThrow((): void => {
        validateIssuedPemPair(pairOf(WELL_CERT_PEM, WELL_KEY_PEM.replace('-----END PRIVATE KEY-----', '')));
      }).length > 0).assertTrue();
    });

    it('validateIssuedPemPair_rejectsEmptyAndBlank', 0, () => {
      // 空串（cert 槽/key 槽各一）
      expect(expectThrow((): void => {
        validateIssuedPemPair(pairOf('', WELL_KEY_PEM));
      }).length > 0).assertTrue();
      expect(expectThrow((): void => {
        validateIssuedPemPair(pairOf(WELL_CERT_PEM, ''));
      }).length > 0).assertTrue();
      // 纯空白
      expect(expectThrow((): void => {
        validateIssuedPemPair(pairOf('  \n\t ', WELL_KEY_PEM));
      }).length > 0).assertTrue();
      expect(expectThrow((): void => {
        validateIssuedPemPair(pairOf(WELL_CERT_PEM, ' \t\n'));
      }).length > 0).assertTrue();
      // 头尾在位但间零内容（含纯空白体）
      expect(expectThrow((): void => {
        validateIssuedPemPair(pairOf('-----BEGIN CERTIFICATE-----\n-----END CERTIFICATE-----', WELL_KEY_PEM));
      }).length > 0).assertTrue();
      expect(expectThrow((): void => {
        validateIssuedPemPair(pairOf(WELL_CERT_PEM, '-----BEGIN PRIVATE KEY-----\n  \n-----END PRIVATE KEY-----'));
      }).length > 0).assertTrue();
    });

    it('validateIssuedPemPair_rejectsCrossedPair', 0, () => {
      // cert 槽装私钥头尾
      expect(expectThrow((): void => {
        validateIssuedPemPair(pairOf(WELL_KEY_PEM, WELL_KEY_PEM));
      }).length > 0).assertTrue();
      // key 槽装证书头尾
      expect(expectThrow((): void => {
        validateIssuedPemPair(pairOf(WELL_CERT_PEM, WELL_CERT_PEM));
      }).length > 0).assertTrue();
      // 单槽头尾不配对（BEGIN CERTIFICATE 配 END PRIVATE KEY）
      expect(expectThrow((): void => {
        validateIssuedPemPair(pairOf('-----BEGIN CERTIFICATE-----\nMIIBdz\n-----END PRIVATE KEY-----', WELL_KEY_PEM));
      }).length > 0).assertTrue();
    });

    it('productionCertIssuer_issueReturnsTripleFromSigner', 0, async () => {
      const signer: FakeCertSigner = new FakeCertSigner(pairOf(WELL_CERT_PEM, WELL_KEY_PEM));
      const fp: RecordingFingerprintOf = new RecordingFingerprintOf();
      const issuer: ProductionCertIssuer = issuerOf(signer, '设备别名', fp);
      const identity: IdentitySource = await issuer.issue('airlane-identity');
      // 三元组=signer 原文零变换+指纹定值
      expect(identity.certPem).assertEqual(WELL_CERT_PEM);
      expect(identity.keyPem).assertEqual(WELL_KEY_PEM);
      expect(identity.fingerprintHex).assertEqual(fp.value);
    });

    it('productionCertIssuer_issueComputesFingerprintFromCert', 0, async () => {
      const signer: FakeCertSigner = new FakeCertSigner(pairOf(WELL_CERT_PEM, WELL_KEY_PEM));
      const fp: RecordingFingerprintOf = new RecordingFingerprintOf();
      const issuer: ProductionCertIssuer = issuerOf(signer, '设备别名', fp);
      await issuer.issue('airlane-identity');
      // 指纹恰调一次且入参=certPem 原文（与证书绑定，不与 key 绑定）
      expect(fp.calls).assertEqual(1);
      expect(fp.lastInput).assertEqual(WELL_CERT_PEM);
    });

    it('productionCertIssuer_issuePassesDeviceAliasToSigner', 0, async () => {
      const signer: FakeCertSigner = new FakeCertSigner(pairOf(WELL_CERT_PEM, WELL_KEY_PEM));
      const fp: RecordingFingerprintOf = new RecordingFingerprintOf();
      const issuer: ProductionCertIssuer = issuerOf(signer, '我的鸿蒙设备', fp);
      await issuer.issue('airlane-identity');
      // CN=aliasProvider 注入值——vault 槽位名不透传（P10 语义）
      expect(signer.calls).assertEqual(1);
      expect(signer.lastAlias).assertEqual('我的鸿蒙设备');
    });

    it('productionCertIssuer_issueRejectsSignerFailure', 0, async () => {
      const signer: FakeCertSigner = new FakeCertSigner(pairOf(WELL_CERT_PEM, WELL_KEY_PEM));
      const failure: Error = new Error('ndk issue fail');
      signer.failure = failure;
      const fp: RecordingFingerprintOf = new RecordingFingerprintOf();
      const issuer: ProductionCertIssuer = issuerOf(signer, '设备别名', fp);
      let caught: Error | null = null;
      try {
        await issuer.issue('airlane-identity');
      } catch (err) {
        caught = err as Error;
      }
      // 原样上抛零吞（同一错误对象），指纹计算不可达
      expect(caught === failure).assertTrue();
      expect(fp.calls).assertEqual(0);
    });

    it('productionCertIssuer_issueRejectsMalformedPair', 0, async () => {
      const malformed: IssuedPemPair = pairOf(WELL_CERT_PEM.replace('-----BEGIN CERTIFICATE-----', ''), WELL_KEY_PEM);
      const signer: FakeCertSigner = new FakeCertSigner(malformed);
      const fp: RecordingFingerprintOf = new RecordingFingerprintOf();
      const issuer: ProductionCertIssuer = issuerOf(signer, '设备别名', fp);
      let threw: boolean = false;
      try {
        await issuer.issue('airlane-identity');
      } catch (err) {
        threw = true;
      }
      // validate 抛错上抛（零静默），指纹计算不可达
      expect(threw).assertTrue();
      expect(fp.calls).assertEqual(0);
    });

    it('productionCertIssuer_issueRejectsFingerprintFailure', 0, async () => {
      const signer: FakeCertSigner = new FakeCertSigner(pairOf(WELL_CERT_PEM, WELL_KEY_PEM));
      const fp: RecordingFingerprintOf = new RecordingFingerprintOf();
      const failure: Error = new Error('digest fail');
      fp.failure = failure;
      const issuer: ProductionCertIssuer = issuerOf(signer, '设备别名', fp);
      let caught: Error | null = null;
      try {
        await issuer.issue('airlane-identity');
      } catch (err) {
        caught = err as Error;
      }
      expect(caught === failure).assertTrue();
    });
  });
}
