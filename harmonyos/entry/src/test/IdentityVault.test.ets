import { describe, it, expect } from '@ohos/hypium';
import { splitPemChunks, joinPemChunks, joinKeyPem } from '../main/ets/netstack/IdentityVault';

/**
 * IdentityVault 存储层分片纯函数单测：splitPemChunks/joinPemChunks 按 asset
 * 单标签 1024B 上限切分/拼接的 round-trip 恒等（含夹具实际长度与边界长度）；
 * joinKeyPem 完整性闸（SECRET 头分片缺席显式抛错不静默重建，尾分片缺席按
 * 短 PEM 防御路径）；storeAsset/queryAsset 四标签布局的存→取对称重组。
 * 夹具常量字节精确复刻 rawfile/poc-identity*.pem（CRLF 行尾，长度断言钉死）。
 */

// rawfile/poc-identity-key.pem 字节精确复刻（1732B，CRLF 行尾）
const FIXTURE_KEY_PEM: string = [
  '-----BEGIN PRIVATE KEY-----',
  'MIIEvgIBADANBgkqhkiG9w0BAQEFAASCBKgwggSkAgEAAoIBAQCzGDdgVu3ALOYE',
  '12TKGbqWj1F0H1OuYb4JEL1qNZm+wBSjSOKyHaWl9DTFaWT+3TxK21dMz+xOl66A',
  'oHEfNlc4bHcpcwUP3lg9/idHyAgO08UGW2uG8yO+B1RNDA8trEH8LjStf86aEcsW',
  'ZXILkQ16I6JkjW+nBPeiEc+bTAelsRPcgHHXS+2/EcOivxQo2FqD3vVCnEHpqIjd',
  'YTha6mp18GPhcr4BwIipZKeUye7RvmTIzizdn4pghojN6wAC7yza2HU7BAQAbi4j',
  'aNfGUzjkmN2Ni0bbjUFH7zmHChjaZxStWlaTl70BwURCyeLhQof+a4oRJSbUSR/F',
  'OD0fbtxFAgMBAAECggEAGOaNDIAJnmaftJyeDtt07eoPUS3p3J0KZwhEzbeWIMdk',
  'Fy/TFSC6H1DM5YW53RW1hFLq2GswV90PDiNAly5fAiFSkBjF42bure/gVkKhnC4l',
  'frTHRoQXvBwYxH2gvqDsq7tg556VgyZmLj78lE8eqJS7x29Czt4J8Ca5zsXLamXw',
  '3fqrMFMMQq69X4dX/0i5RaAnWz3bYQCEvjKq7ajD5hF/T6msvqCw2aFETblld+I0',
  'KzY5O1rgKobbywNA6vHyTVtBZrY1zsHv1jlAihLA51cLIjeMRHqEX9UAiJotlseS',
  'oFanJ7/4EQy0FlAFrCHSaRnUZWcpSW6uLnhlR2xyAQKBgQDe3cWDkTsEZQp4vWBO',
  'wOFylYmrxuqYTj369iPbvmz/eBqeD+I9tUUPLc6vSGjGhepijq2z4VQDEFrvd2Az',
  'vztlurquG1Wxbxkp2xwVxbghZ5W+Jum9JJfCeARK6DLk1KPEO48EWBhLzomAABA6',
  'Sk9+sZgogcoWSIZgV7KSdpt3FQKBgQDNuIGVon3KZhTGyV4cM5NSg07alPH7c4ZD',
  'Ucq0CH65A/oIUIZ86zvh7ic41Rjrk0+DFhknzaeUpZsgXYlWxC8F2kj3ZD5ECyiN',
  '1ITB6LBcNKQ0fifC6jzx0pN9olxPpBKdUH53z9zyaFoCqKZxLqzz3a0EiBBBwFrr',
  'j4AqxuUccQKBgGCSHHoMPlSDK+xxsv+tGIO8RHGIujLRBI5whc08UKLKek4vd8th',
  'dtFC+iJ979jGQm/+f0pIw0yok57cTXVe0fAc37N96L3/9Bls9liA2m6vIfXJitMI',
  'vjHoK4QB5bu+YFAxtqEdQznl/zLV1DJN7PBrKBG1W8oYFxI8LgbFGkyZAoGBAMmP',
  'wceu0bkBk9HBcugG0I3EAfrAfOd2JVLITOdge2kjsFN9Mogqox2Wje9tO2F1kC5L',
  '9JG/Oja2m+t2Oh49UiVV3rAmE6vvkuiEFR84sbNmEI0uHh8oClaVj9VEw1V02Jgy',
  'SfdyPnV0MNzyCUJUDTlTNTZ/ag5CPdMXYuiGv+zBAoGBAJ2fFFmY1B7uJOAMJ45P',
  'd1m5qfOW6zzYtnlgdwVK4SzQEfKkzeN26l1eg7p6Ka+u9VbHzgZWV3uYSQYzHFPW',
  'HNk6aJC+WC8ln93fgP9hT5TWqUHpZWlSgQAVAIqBhnrwFuRzKmmui4zGGy7LAP51',
  'v8bvASWY8TXLb//dimg/z9Nn',
  '-----END PRIVATE KEY-----',
  ''
].join('\r\n');

// rawfile/poc-identity.pem 字节精确复刻（1220B，CRLF 行尾）
const FIXTURE_CERT_PEM: string = [
  '-----BEGIN CERTIFICATE-----',
  'MIIDSjCCAjKgAwIBAgIUAiD+jtujoRuPSZlqjqWh+e8w6cEwDQYJKoZIhvcNAQEL',
  'BQAwFjEUMBIGA1UEAwwLQWlyTGFuZSBQb0MwHhcNMjYxMjIwMTIyNTI3WhcNMzYx',
  'MjE3MTIyNTI3WjAWMRQwEgYDVQQDDAtBaXJMYW5lIFBvQzCCASIwDQYJKoZIhvcN',
  'AQEBBQADggEPADCCAQoCggEBALMYN2BW7cAs5gTXZMoZupaPUXQfU65hvgkQvWo1',
  'mb7AFKNI4rIdpaX0NMVpZP7dPErbV0zP7E6XroCgcR82VzhsdylzBQ/eWD3+J0fI',
  'CA7TxQZba4bzI74HVE0MDy2sQfwuNK1/zpoRyxZlcguRDXojomSNb6cE96IRz5tM',
  'B6WxE9yAcddL7b8Rw6K/FCjYWoPe9UKcQemoiN1hOFrqanXwY+FyvgHAiKlkp5TJ',
  '7tG+ZMjOLN2fimCGiM3rAALvLNrYdTsEBABuLiNo18ZTOOSY3Y2LRtuNQUfvOYcK',
  'GNpnFK1aVpOXvQHBRELJ4uFCh/5rihElJtRJH8U4PR9u3EUCAwEAAaOBjzCBjDAd',
  'BgNVHQ4EFgQUaTGmIuzh4rhr68czL/n4u0NmoDEwHwYDVR0jBBgwFoAUaTGmIuzh',
  '4rhr68czL/n4u0NmoDEwDwYDVR0TAQH/BAUwAwEB/zAdBgNVHSUEFjAUBggrBgEF',
  'BQcDAQYIKwYBBQUHAwIwGgYDVR0RBBMwEYIJbG9jYWxob3N0hwR/AAABMA0GCSqG',
  'SIb3DQEBCwUAA4IBAQBOw55ZrZuka3l0pRUHbjNE3ZinqY400nF4EKh6ffgGA0sL',
  'qcr1LMilwZYX+TfsKmDkDPnZG4lDXN4hjPykRu1MFY09k2owZgZ494wdzO3W/Vyw',
  'xc+vLUI2LvmhAwQ6b8fK06SZn/hxyFWWz+y+UAARhkg4V+OD0sKG19qagdqw8DQU',
  'JXWce433R8Rs6139A8UNnHyG1DmKq0sjCm3+tWUNK20c27qdON5wE7F58mvv3lLg',
  '7HTmIQLKXJ6/mQAnZ0TFfE/50HX/FgoSYSNyXnYmiHzI8Y67y9H9O01T9tVI+5gF',
  'y6O2tSucVM79udfxD0kNd5BSUZ1U3aTnSv/BHig+',
  '-----END CERTIFICATE-----',
  ''
].join('\r\n');

const ASSET_TAG_MAX_BYTES = 1024;

/** 定长 ASCII 样本（base64 字母表循环）：字节数=字符数，等价 PEM 字节形态。 */
function asciiOfLength(length: number): string {
  const alphabet: string = 'ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/';
  let text: string = '';
  for (let i: number = 0; i < length; i += 1) {
    text += alphabet.charAt(i % alphabet.length);
  }
  return text;
}

/** 断言助手：执行必抛错的动作，返回抛出的错误消息（未抛错返回空串）。 */
function expectThrow(action: () => void): string {
  try {
    action();
  } catch (err) {
    return (err as Error).message;
  }
  return '';
}

/** 断言助手：分片序列逐片长度合规（非空且 ≤1024B）并返回长度序列。 */
function chunkLengths(chunks: string[]): number[] {
  const lengths: number[] = [];
  for (let i: number = 0; i < chunks.length; i += 1) {
    lengths.push(chunks[i].length);
  }
  return lengths;
}

export default function identityVaultTest() {
  describe('IdentityVaultTest', () => {
    it('fixtureConstants_matchRawfileByteLengths', 0, () => {
      // 夹具复刻字节精确性钉死（与 rawfile/poc-identity*.pem 同长）
      expect(FIXTURE_KEY_PEM.length).assertEqual(1732);
      expect(FIXTURE_CERT_PEM.length).assertEqual(1220);
    });

    it('splitPemChunks_roundTripFixtureKey', 0, () => {
      const chunks: string[] = splitPemChunks(FIXTURE_KEY_PEM);
      // 1732B → 1024+708 两片，逐片不超 asset 单标签上限
      expect(chunkLengths(chunks)).assertDeepEquals([1024, 708]);
      expect(joinPemChunks(chunks)).assertEqual(FIXTURE_KEY_PEM);
    });

    it('splitPemChunks_roundTripFixtureCert', 0, () => {
      const chunks: string[] = splitPemChunks(FIXTURE_CERT_PEM);
      // 1220B → 1024+196 两片
      expect(chunkLengths(chunks)).assertDeepEquals([1024, 196]);
      expect(joinPemChunks(chunks)).assertEqual(FIXTURE_CERT_PEM);
    });

    it('splitPemChunks_roundTripRuntimeKeyLength1704', 0, () => {
      // 运行时签发 RSA-2048 PKCS#8 PEM 实际长度形态（1704B）
      const pem: string = asciiOfLength(1704);
      const chunks: string[] = splitPemChunks(pem);
      expect(chunkLengths(chunks)).assertDeepEquals([1024, 680]);
      expect(joinPemChunks(chunks)).assertEqual(pem);
    });

    it('splitPemChunks_boundaryExact1024', 0, () => {
      const pem: string = asciiOfLength(1024);
      const chunks: string[] = splitPemChunks(pem);
      expect(chunkLengths(chunks)).assertDeepEquals([1024]);
      expect(joinPemChunks(chunks)).assertEqual(pem);
    });

    it('splitPemChunks_boundary1025', 0, () => {
      const pem: string = asciiOfLength(1025);
      const chunks: string[] = splitPemChunks(pem);
      expect(chunkLengths(chunks)).assertDeepEquals([1024, 1]);
      expect(joinPemChunks(chunks)).assertEqual(pem);
    });

    it('splitPemChunks_boundary2048', 0, () => {
      const pem: string = asciiOfLength(2048);
      const chunks: string[] = splitPemChunks(pem);
      expect(chunkLengths(chunks)).assertDeepEquals([1024, 1024]);
      expect(joinPemChunks(chunks)).assertEqual(pem);
    });

    it('splitPemChunks_emptyStringAndEmptyJoin', 0, () => {
      expect(splitPemChunks('').length).assertEqual(0);
      expect(joinPemChunks([])).assertEqual('');
      expect(joinPemChunks(splitPemChunks(''))).assertEqual('');
    });

    it('splitPemChunks_threeChunksBeyondStorageLayout', 0, () => {
      // 纯函数通用性：2049B → 三片 round-trip 恒等（存储层四标签容量闸另钉）
      const pem: string = asciiOfLength(2049);
      const chunks: string[] = splitPemChunks(pem);
      expect(chunkLengths(chunks)).assertDeepEquals([1024, 1024, 1]);
      expect(joinPemChunks(chunks)).assertEqual(pem);
    });

    it('joinKeyPem_rejectsMissingHeadChunk', 0, () => {
      // SECRET 头分片缺席（空串归一形态）→ 显式抛错不静默重建
      expect(expectThrow((): void => {
        joinKeyPem('', '');
      }).length > 0).assertTrue();
      expect(expectThrow((): void => {
        joinKeyPem('', 'tail-chunk');
      }).length > 0).assertTrue();
    });

    it('joinKeyPem_shortPemHeadOnlyAndFullJoin', 0, () => {
      // 尾分片缺席（空串）→ keyPem=头分片（短 PEM 防御路径）
      expect(joinKeyPem('short-key', '')).assertEqual('short-key');
      expect(joinKeyPem('head-', 'tail')).assertEqual('head-tail');
    });

    it('storeQuerySymmetry_fixturePairFourLabels', 0, () => {
      // storeAsset 四标签布局 → queryAsset 重组表达式对称恒等（夹具对）
      const keyChunks: string[] = splitPemChunks(FIXTURE_KEY_PEM);
      const certChunks: string[] = splitPemChunks(FIXTURE_CERT_PEM);
      const secret: string = keyChunks[0];
      const keyTail: string = keyChunks.length > 1 ? keyChunks[1] : '';
      const certHead: string = certChunks[0];
      const certTail: string = certChunks.length > 1 ? certChunks[1] : '';
      expect(joinKeyPem(secret, keyTail)).assertEqual(FIXTURE_KEY_PEM);
      expect(joinPemChunks([certHead, certTail])).assertEqual(FIXTURE_CERT_PEM);
    });

    it('storeQuerySymmetry_shortPemTailLabelsAbsent', 0, () => {
      // 短 PEM（≤1024B）：尾标签不写（空串归一）→ 重组恒等
      const shortKey: string = asciiOfLength(100);
      const shortCert: string = asciiOfLength(50);
      const keyChunks: string[] = splitPemChunks(shortKey);
      const certChunks: string[] = splitPemChunks(shortCert);
      expect(keyChunks.length).assertEqual(1);
      expect(certChunks.length).assertEqual(1);
      expect(joinKeyPem(keyChunks[0], '')).assertEqual(shortKey);
      expect(joinPemChunks([certChunks[0], ''])).assertEqual(shortCert);
    });

    it('chunkSizes_allWithinAssetTagLimit', 0, () => {
      // 夹具对+运行时长样本：逐片非空且 ≤1024B（asset 单标签硬限）
      const samples: string[] = [FIXTURE_KEY_PEM, FIXTURE_CERT_PEM, asciiOfLength(1704), asciiOfLength(1732)];
      for (let s: number = 0; s < samples.length; s += 1) {
        const chunks: string[] = splitPemChunks(samples[s]);
        for (let i: number = 0; i < chunks.length; i += 1) {
          expect(chunks[i].length > 0).assertTrue();
          expect(chunks[i].length <= ASSET_TAG_MAX_BYTES).assertTrue();
        }
      }
    });
  });
}
