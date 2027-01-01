import { describe, it, expect } from '@ohos/hypium';
import { PeerRecord, PeerRegistry, NEVER_SEEN_MS } from '../main/ets/core/discovery/PeerRegistry';
import { DeviceInfo, makeOwnDeviceInfo } from '../main/ets/core/discovery/DeviceInfo';

function peerInfo(fingerprint: string, alias: string): DeviceInfo {
  return makeOwnDeviceInfo(fingerprint, 'TestModel', false, alias, 53317);
}

/**
 * PeerRegistry 单测：指纹键控 upsert（新建默认位/更新 lastSeen 保信任收藏）、
 * 自滤不入表（含指纹大小写/空白容错）、两指纹隔离、信任回落。
 * 时钟注入钉 lastSeen 值。
 */
export default function peerRegistryTest() {
  describe('PeerRegistryTest', () => {
    it('sameAddressMultipleRecords_snapshotInsertionOrder', 0, () => {
      // 同地址多记录（多设备共址/回显报文/对端换身份）：snapshot 保插入序，
      // 刷新不改序——地址反查首匹配可命中陈旧记录，register 回应钉扎期望
      // 因此取 announce 自述直传（replyExpectedFingerprint）
      const registry: PeerRegistry = new PeerRegistry(null, 'own-fp');
      registry.upsert(peerInfo('fp-stale', 'Echo'), '192.168.123.67');
      registry.upsert(peerInfo('fp-live', 'Admin'), '192.168.123.67');
      const snapshot: PeerRecord[] = registry.snapshot();
      expect(snapshot.length).assertEqual(2);
      expect(snapshot[0].info.fingerprint).assertEqual('fp-stale');
      expect(snapshot[1].info.fingerprint).assertEqual('fp-live');
      // 刷新既有记录不改插入序
      registry.upsert(peerInfo('fp-live', 'Admin'), '192.168.123.67');
      expect(registry.snapshot()[0].info.fingerprint).assertEqual('fp-stale');
      expect(registry.size()).assertEqual(2);
    });

    it('upsert_newPeerCreatesRecord', 0, () => {
      let now: number = 1000;
      const registry: PeerRegistry = new PeerRegistry((): number => now, 'own-fp');
      const accepted: boolean = registry.upsert(peerInfo('fp-a', 'Device A'), '192.168.1.2');
      expect(accepted).assertTrue();
      expect(registry.size()).assertEqual(1);
      const record: PeerRecord | null = registry.get('fp-a');
      expect(record === null).assertFalse();
      const peer: PeerRecord = record as PeerRecord;
      // 信任/收藏默认 false，lastSeen=注入时钟当前值
      expect(peer.trusted).assertFalse();
      expect(peer.favorite).assertFalse();
      expect(peer.lastSeenMs).assertEqual(1000);
      expect(peer.address).assertEqual('192.168.1.2');
      expect(peer.info.alias).assertEqual('Device A');
      expect(registry.snapshot().length).assertEqual(1);
    });

    it('upsert_updatesLastSeenKeepsTrust', 0, () => {
      let now: number = 1000;
      const registry: PeerRegistry = new PeerRegistry((): number => now, 'own-fp');
      registry.upsert(peerInfo('fp-a', 'Device A'), '192.168.1.2');
      registry.setTrusted('fp-a', true);
      registry.setFavorite('fp-a', true);
      now = 2000;
      // 同指纹再 upsert：lastSeen 更新、信任/收藏保留、info/address 刷新
      const accepted: boolean = registry.upsert(peerInfo('fp-a', 'Device A renamed'), '192.168.1.9');
      expect(accepted).assertTrue();
      expect(registry.size()).assertEqual(1);
      const peer: PeerRecord = registry.get('fp-a') as PeerRecord;
      expect(peer.lastSeenMs).assertEqual(2000);
      expect(peer.trusted).assertTrue();
      expect(peer.favorite).assertTrue();
      expect(peer.info.alias).assertEqual('Device A renamed');
      expect(peer.address).assertEqual('192.168.1.9');
    });

    it('selfAnnouncement_filtered', 0, () => {
      const registry: PeerRegistry = new PeerRegistry(null, 'own-fp');
      // 本机 announce 命中自滤：返回 false 不入表
      expect(registry.upsert(peerInfo('own-fp', 'Self'), '192.168.1.1')).assertFalse();
      expect(registry.size()).assertEqual(0);
      // 指纹大小写/空白容错口径同样命中自滤
      expect(registry.upsert(peerInfo(' OWN-FP ', 'Self'), '192.168.1.1')).assertFalse();
      expect(registry.size()).assertEqual(0);
      expect(registry.get('own-fp')).assertNull();
    });

    it('twoFingerprints_isolated', 0, () => {
      const registry: PeerRegistry = new PeerRegistry(null, 'own-fp');
      registry.upsert(peerInfo('fp-a', 'A'), '192.168.1.2');
      registry.upsert(peerInfo('fp-b', 'B'), '192.168.1.3');
      registry.setTrusted('fp-a', true);
      registry.setFavorite('fp-b', true);
      // 信任/收藏互不串扰
      expect(registry.isTrusted('fp-a')).assertTrue();
      expect(registry.isTrusted('fp-b')).assertFalse();
      expect((registry.get('fp-a') as PeerRecord).favorite).assertFalse();
      expect((registry.get('fp-b') as PeerRecord).trusted).assertFalse();
      expect(registry.size()).assertEqual(2);
    });

    it('trustToggles', 0, () => {
      const registry: PeerRegistry = new PeerRegistry(null, 'own-fp');
      registry.upsert(peerInfo('fp-a', 'A'), '192.168.1.2');
      registry.setTrusted('fp-a', true);
      expect(registry.isTrusted('fp-a')).assertTrue();
      // 信任回落
      registry.setTrusted('fp-a', false);
      expect(registry.isTrusted('fp-a')).assertFalse();
      // 未知指纹无信任位
      expect(registry.isTrusted('fp-unknown')).assertFalse();
    });

    it('remove_existingDeletesRecordWithFlags', 0, () => {
      const registry: PeerRegistry = new PeerRegistry(null, 'own-fp');
      registry.upsert(peerInfo('fp-a', 'A'), '192.168.1.2');
      registry.upsert(peerInfo('fp-b', 'B'), '192.168.1.3');
      registry.setTrusted('fp-a', true);
      registry.setFavorite('fp-a', true);
      // 删除即三清（peer＋信任＋收藏内联记录）：true＋记录消失＋信任位归 false
      expect(registry.remove('fp-a')).assertTrue();
      expect(registry.get('fp-a')).assertNull();
      expect(registry.isTrusted('fp-a')).assertFalse();
      expect(registry.size()).assertEqual(1);
      // 邻记录不受扰
      expect(registry.get('fp-b') !== null).assertTrue();
      // 再删同指纹 false（幂等无记录）
      expect(registry.remove('fp-a')).assertFalse();
    });

    it('remove_unknownReturnsFalse', 0, () => {
      const registry: PeerRegistry = new PeerRegistry(null, 'own-fp');
      expect(registry.remove('fp-unknown')).assertFalse();
      expect(registry.size()).assertEqual(0);
    });

    it('remove_ownFingerprintFalse', 0, () => {
      const registry: PeerRegistry = new PeerRegistry(null, 'own-fp');
      // 本机自滤永不在表：删除本机指纹恒 false（含大小写/空白容错口径）
      expect(registry.remove('own-fp')).assertFalse();
      expect(registry.remove(' OWN-FP ')).assertFalse();
      expect(registry.size()).assertEqual(0);
    });

    it('remove_normalizeKeyCaseAndWhitespace', 0, () => {
      const registry: PeerRegistry = new PeerRegistry(null, 'own-fp');
      registry.upsert(peerInfo('FP-Mixed', 'Mixed'), '192.168.1.2');
      // 归一键（trim+lowercase）命中：混合大小写＋空白删除成立
      expect(registry.remove(' fp-mIXed ')).assertTrue();
      expect(registry.get('fp-mixed')).assertNull();
      expect(registry.size()).assertEqual(0);
    });

    it('seedOffline_neverSeen_thenKeepsExisting', 0, () => {
      // 回填记录恒离线（时钟从 0 起算仍离线）、信任/收藏默认 false
      let now: number = 0;
      const registry: PeerRegistry = new PeerRegistry((): number => now, 'own-fp');
      expect(registry.seedOffline(peerInfo('fp-manual', '192.168.1.8:53317'), '192.168.1.8')).assertTrue();
      const seeded: PeerRecord | null = registry.get('fp-manual');
      expect(seeded === null).assertFalse();
      expect((seeded as PeerRecord).lastSeenMs).assertEqual(NEVER_SEEN_MS);
      expect(now - (seeded as PeerRecord).lastSeenMs <= 60000).assertFalse();
      expect((seeded as PeerRecord).trusted).assertFalse();
      expect((seeded as PeerRecord).address).assertEqual('192.168.1.8');
      // 重复回填不覆盖；重探 upsert 后再回填也不覆盖实报信息与在线态
      expect(registry.seedOffline(peerInfo('fp-manual', 'stale'), '10.0.0.1')).assertFalse();
      expect((registry.get('fp-manual') as PeerRecord).info.alias).assertEqual('192.168.1.8:53317');
      now = 5000;
      registry.upsert(peerInfo('fp-manual', 'ManualPeer'), '192.168.1.8');
      expect(registry.seedOffline(peerInfo('fp-manual', 'stale'), '10.0.0.1')).assertFalse();
      const refreshed: PeerRecord | null = registry.get('fp-manual');
      expect((refreshed as PeerRecord).info.alias).assertEqual('ManualPeer');
      expect((refreshed as PeerRecord).lastSeenMs).assertEqual(5000);
      // 自滤与归一键口径同 upsert
      expect(registry.seedOffline(peerInfo(' OWN-FP ', 'Self'), '192.168.1.1')).assertFalse();
      expect(registry.get('own-fp')).assertNull();
      expect(registry.size()).assertEqual(1);
    });
  });
}