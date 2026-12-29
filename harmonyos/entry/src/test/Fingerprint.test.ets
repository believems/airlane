import { describe, it, expect } from '@ohos/hypium';
import { bytesToHex, DigestSource, fingerprintOfDer, fingerprintsMatch } from '../main/ets/core/identity/Fingerprint';

/**
 * 记录型假摘要器：host 单测注入形态——记录调用次数与入参引用，
 * 返回 0..31 定值 32 字节（设备侧真实现=CryptoDigestSource，netstack 承载）。
 */
class RecordingDigestSource implements DigestSource {
  calls: number = 0;
  lastInput: Uint8Array | null = null;

  async sha256(data: Uint8Array): Promise<Uint8Array> {
    this.calls += 1;
    this.lastInput = data;
    const out: Uint8Array = new Uint8Array(32);
    for (let i = 0; i < 32; i++) {
      out[i] = i;
    }
    return out;
  }
}

/**
 * Fingerprint 单测：hex 已知向量、DER→摘要→hex 编排（摘要器恰调一次
 * 且入参=DER 原样）、比对容错（双侧 trim+lowercase；空指纹不可判匹配）。
 */
export default function fingerprintTest() {
  describe('FingerprintTest', () => {
    it('bytesToHex_knownVector', 0, () => {
      expect(bytesToHex(new Uint8Array([0x00, 0x0f, 0xff]))).assertEqual('000fff');
      expect(bytesToHex(new Uint8Array(0))).assertEqual('');
    });

    it('fingerprintOfDer_orchestration', 0, async () => {
      const der: Uint8Array = new Uint8Array([0x30, 0x82, 0x01, 0x0a]);
      const digest: RecordingDigestSource = new RecordingDigestSource();
      const fingerprint: string = await fingerprintOfDer(der, digest);
      // 结果=定值摘要（0..31 字节）的小写 hex
      expect(fingerprint).assertEqual('000102030405060708090a0b0c0d0e0f101112131415161718191a1b1c1d1e1f');
      // 摘要器恰被调一次，入参=DER 原样（同一引用，编排层不做拷贝/变换）
      expect(digest.calls).assertEqual(1);
      expect(digest.lastInput === der).assertTrue();
    });

    it('fingerprintsMatch_caseAndSpaceTolerant', 0, () => {
      // 大小写/空白容错：双侧 trim+lowercase 后比对
      expect(fingerprintsMatch('AB', 'ab')).assertTrue();
      expect(fingerprintsMatch(' ab ', 'AB')).assertTrue();
      expect(fingerprintsMatch('ab', 'cd')).assertFalse();
      // 空指纹不可判匹配——防把缺失当吻合（空 vs 空/单侧空/纯空白均 false）
      expect(fingerprintsMatch('', '')).assertFalse();
      expect(fingerprintsMatch('ab', '')).assertFalse();
      expect(fingerprintsMatch('  ', '')).assertFalse();
    });

    it('fingerprintsMatch_liveCrossCaseVector', 0, () => {
      // 真机互操作向量：Win 身份证书 SHA-256 大写自述 vs 设备侧 bytesToHex
      // 小写计算，同一证书必匹配（大小写非失配源）
      const upper: string = 'A9025B2E6592230A59E22457EF15881574BD93614C31CCA69CADE8D794935391';
      const lower: string = 'a9025b2e6592230a59e22457ef15881574bd93614c31cca69cade8d794935391';
      expect(fingerprintsMatch(upper, lower)).assertTrue();
      expect(fingerprintsMatch(` ${upper} `, lower)).assertTrue();
      // 同地址异证书（陈旧记录指纹）必失配
      expect(fingerprintsMatch('aaf74d0f00000000000000000000000000000000000000000000000000000000', lower)).assertFalse();
      // 非 hex 随机指纹（HTTP 模式）原样比对不剥字符
      expect(fingerprintsMatch('preview-mobile', 'preview-mobile')).assertTrue();
      expect(fingerprintsMatch('Preview-Mobile', 'preview-mobile')).assertTrue();
    });
  });
}
