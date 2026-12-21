import { describe, it, expect } from '@ohos/hypium';
import { HistoryEntryRecord, HISTORY_LIMIT_PER_DIRECTION,
  pruneRecent } from '../main/ets/core/history/HistoryPrune';

function entry(direction: 'incoming' | 'outgoing', finishedAtMs: number): HistoryEntryRecord {
  const record: HistoryEntryRecord = {
    direction: direction,
    peerFingerprint: 'fp-peer',
    peerAlias: 'Peer',
    fileName: `file-${finishedAtMs}.txt`,
    size: 10,
    finishedAtMs: finishedAtMs,
    terminalState: 'completed',
    reason: ''
  };
  return record;
}

function countDirection(records: HistoryEntryRecord[], direction: 'incoming' | 'outgoing'): number {
  let count: number = 0;
  for (const record of records) {
    if (record.direction === direction) {
      count += 1;
    }
  }
  return count;
}

/**
 * HistoryPrune 单测：每方向按 finishedAtMs 降序取前 limit 独立剪枝；
 * 输出保持输入原相对序、输入不被改动；limit=0 空集。
 */
export default function historyPruneTest() {
  describe('HistoryPruneTest', () => {
    it('pruneRecent_keepsLatestPerDirection', 0, () => {
      expect(HISTORY_LIMIT_PER_DIRECTION).assertEqual(500);
      // 单方向 600 条（时间升序）→恰留最新 500
      const entries: HistoryEntryRecord[] = [];
      for (let i = 0; i < 600; i++) {
        entries.push(entry('incoming', i * 1000));
      }
      const kept: HistoryEntryRecord[] = pruneRecent(entries, HISTORY_LIMIT_PER_DIRECTION);
      expect(kept.length).assertEqual(500);
      expect(kept[0].finishedAtMs).assertEqual(100000);
      expect(kept[499].finishedAtMs).assertEqual(599000);
      for (const record of kept) {
        expect(record.finishedAtMs >= 100000).assertTrue();
      }
      // 输入不被改动
      expect(entries.length).assertEqual(600);
      expect(entries[0].finishedAtMs).assertEqual(0);
      // 时间降序输入同口径：留最新 500 且保持输入原相对序
      const descending: HistoryEntryRecord[] = [];
      for (let i = 599; i >= 0; i--) {
        descending.push(entry('incoming', i * 1000));
      }
      const keptDesc: HistoryEntryRecord[] = pruneRecent(descending, HISTORY_LIMIT_PER_DIRECTION);
      expect(keptDesc.length).assertEqual(500);
      expect(keptDesc[0].finishedAtMs).assertEqual(599000);
      expect(keptDesc[499].finishedAtMs).assertEqual(100000);
    });

    it('independentDirections', 0, () => {
      // incoming 600 + outgoing 10：各方向独立剪枝 500/10
      const entries: HistoryEntryRecord[] = [];
      for (let i = 0; i < 600; i++) {
        entries.push(entry('incoming', i * 1000));
      }
      for (let i = 0; i < 10; i++) {
        entries.push(entry('outgoing', i * 1000 + 500));
      }
      const kept: HistoryEntryRecord[] = pruneRecent(entries, HISTORY_LIMIT_PER_DIRECTION);
      expect(kept.length).assertEqual(510);
      expect(countDirection(kept, 'incoming')).assertEqual(500);
      expect(countDirection(kept, 'outgoing')).assertEqual(10);
    });

    it('underLimit_unchanged', 0, () => {
      // 50 条（双方向混排、时间乱序）→原序原样
      const entries: HistoryEntryRecord[] = [];
      for (let i = 0; i < 50; i++) {
        const direction: 'incoming' | 'outgoing' = i % 2 === 0 ? 'incoming' : 'outgoing';
        entries.push(entry(direction, (i * 37) % 50 * 1000));
      }
      const kept: HistoryEntryRecord[] = pruneRecent(entries, HISTORY_LIMIT_PER_DIRECTION);
      expect(kept.length).assertEqual(50);
      for (let i = 0; i < 50; i++) {
        expect(kept[i] === entries[i]).assertTrue();
      }
    });

    it('limitZero_empty', 0, () => {
      const entries: HistoryEntryRecord[] = [entry('incoming', 1000), entry('outgoing', 2000)];
      expect(pruneRecent(entries, 0).length).assertEqual(0);
    });
  });
}