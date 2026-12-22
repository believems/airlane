import { describe, it, expect } from '@ohos/hypium';
import { FormCardStore, FormCardData, formCardDataOf, parseFormCardData } from '../main/ets/store/FormCardStore';
import { AppSnapshot, PeerView, mergeSnapshot } from '../main/ets/runtime/Snapshot';
import { HistoryEntryRecord } from '../main/ets/core/history/HistoryPrune';
import { defaultSettings } from '../main/ets/store/SettingsStore';

/** 受控设备视图构造（在线/收藏/备注名组合——速发排序与别名解析断言源）。 */
function peerOf(fingerprint: string, alias: string, online: boolean, favorite: boolean,
  noteAlias: string | null): PeerView {
  const peer: PeerView = {
    fingerprint: fingerprint,
    alias: alias,
    noteAlias: noteAlias,
    deviceModel: 'model',
    deviceType: 'desktop',
    address: '10.0.0.1',
    port: 53317,
    online: online,
    trusted: false,
    favorite: favorite,
    lastSeenMs: 0,
    manual: false
  };
  return peer;
}

function historyOf(fileName: string, peerAlias: string, finishedAtMs: number,
  terminalState: string, direction: 'incoming' | 'outgoing'): HistoryEntryRecord {
  const record: HistoryEntryRecord = {
    direction: direction,
    peerFingerprint: 'fp-peer',
    peerAlias: peerAlias,
    fileName: fileName,
    size: 10,
    finishedAtMs: finishedAtMs,
    terminalState: terminalState,
    reason: ''
  };
  return record;
}

function snapshotOf(peers: PeerView[], history: HistoryEntryRecord[]): AppSnapshot {
  return mergeSnapshot(1, peers, [], null, history, defaultSettings(), '');
}

/**
 * 卡片数据持久面单测：preferences 内存态往返（save→load 字段全等）/损坏回退
 * 零值形态（坏 JSON/null/非对象→onlineCount 0/recent 空串/device 三空，合法
 * 部分覆盖）/引擎快照投影纯函数（在线计数=online 数、速发=收藏置顶在线前 3
 * 截断+备注名解析、recent=history 最新两条「fileName·别名·终态」摘要）。
 */
export default function formCardStoreTest() {
  describe('FormCardStoreTest', () => {
    it('formCardRoundTrip_saveLoad', 0, async () => {
      const store: FormCardStore = new FormCardStore(null);
      const data: FormCardData = {
        onlineCount: 2,
        recent1: 'a.txt · Mac · 成功',
        recent2: 'b.png · Phone · 失败',
        device1: { alias: 'Mac', fingerprint: 'fp-mac' },
        device2: { alias: 'Phone', fingerprint: 'fp-phone' },
        device3: { alias: '', fingerprint: '' }
      };
      await store.save(data);
      const back: FormCardData = store.load();
      expect(back.onlineCount).assertEqual(2);
      expect(back.recent1).assertEqual('a.txt · Mac · 成功');
      expect(back.recent2).assertEqual('b.png · Phone · 失败');
      expect(back.device1.alias).assertEqual('Mac');
      expect(back.device1.fingerprint).assertEqual('fp-mac');
      expect(back.device2.alias).assertEqual('Phone');
      expect(back.device2.fingerprint).assertEqual('fp-phone');
      expect(back.device3.alias).assertEqual('');
      expect(back.device3.fingerprint).assertEqual('');
      // JSON 序列化往返（跨进程持久面同形态）
      const parsed: FormCardData = parseFormCardData(JSON.stringify(data));
      expect(parsed.onlineCount).assertEqual(2);
      expect(parsed.device1.fingerprint).assertEqual('fp-mac');
      expect(parsed.device2.alias).assertEqual('Phone');
    });

    it('formCardLoad_corruptFallsBackZero', 0, () => {
      const payloads: (string | null)[] = [null, '{bad json', 'null', '42', '[]'];
      for (const payload of payloads) {
        const zero: FormCardData = parseFormCardData(payload);
        expect(zero.onlineCount).assertEqual(0);
        expect(zero.recent1).assertEqual('');
        expect(zero.recent2).assertEqual('');
        expect(zero.device1.alias).assertEqual('');
        expect(zero.device1.fingerprint).assertEqual('');
        expect(zero.device2.alias).assertEqual('');
        expect(zero.device2.fingerprint).assertEqual('');
        expect(zero.device3.alias).assertEqual('');
        expect(zero.device3.fingerprint).assertEqual('');
      }
      // 合法部分覆盖：在位字段保留，缺失字段零值兜底
      const partial: FormCardData = parseFormCardData('{"onlineCount":3,"recent1":"x"}');
      expect(partial.onlineCount).assertEqual(3);
      expect(partial.recent1).assertEqual('x');
      expect(partial.recent2).assertEqual('');
      expect(partial.device1.alias).assertEqual('');
      // 非法类型字段回落零值
      const badTypes: FormCardData = parseFormCardData('{"onlineCount":"many","device1":7}');
      expect(badTypes.onlineCount).assertEqual(0);
      expect(badTypes.device1.alias).assertEqual('');
    });

    it('formCardData_projection', 0, () => {
      // 在线 5 台（A/B/D/E/F），C 离线；收藏 B/D（B 携备注名）；速发=收藏置顶在线前 3=[B,D,A]
      const peers: PeerView[] = [
        peerOf('fp-a', 'A', true, false, null),
        peerOf('fp-b', 'B', true, true, '备注B'),
        peerOf('fp-c', 'C', false, true, null),
        peerOf('fp-d', 'D', true, true, null),
        peerOf('fp-e', 'E', true, false, null),
        peerOf('fp-f', 'F', true, false, null)
      ];
      const history: HistoryEntryRecord[] = [
        historyOf('older.txt', 'PeerOld', 1000, 'completed', 'incoming'),
        historyOf('newer.txt', 'PeerNew', 3000, 'completed', 'outgoing'),
        historyOf('mid.txt', 'PeerMid', 2000, 'cancelled', 'incoming')
      ];
      const snapshot: AppSnapshot = snapshotOf(peers, history);
      const data: FormCardData = formCardDataOf(snapshot, (state: string): string => `T:${state}`);
      expect(data.onlineCount).assertEqual(5);
      // 收藏置顶（B 备注名解析优先）+在线前 3 截断（E/F 落选）
      expect(data.device1.alias).assertEqual('备注B');
      expect(data.device1.fingerprint).assertEqual('fp-b');
      expect(data.device2.alias).assertEqual('D');
      expect(data.device2.fingerprint).assertEqual('fp-d');
      expect(data.device3.alias).assertEqual('A');
      expect(data.device3.fingerprint).assertEqual('fp-a');
      // recent=最新两条（finishedAtMs 降序，收发混合）「fileName·别名·终态」
      expect(data.recent1).assertEqual('newer.txt · PeerNew · T:completed');
      expect(data.recent2).assertEqual('mid.txt · PeerMid · T:cancelled');
      // 缺省终态解析=原始终态码（数据面零硬编码文案）
      const raw: FormCardData = formCardDataOf(snapshot);
      expect(raw.recent1).assertEqual('newer.txt · PeerNew · completed');
      // 空快照零值形态
      const empty: FormCardData = formCardDataOf(snapshotOf([], []));
      expect(empty.onlineCount).assertEqual(0);
      expect(empty.recent1).assertEqual('');
      expect(empty.recent2).assertEqual('');
      expect(empty.device1.alias).assertEqual('');
      expect(empty.device3.fingerprint).assertEqual('');
    });
  });
}
