import { describe, it, expect } from '@ohos/hypium';
import { HistoryEntryRecord } from '../main/ets/core/history/HistoryPrune';
import { HistoryFilter, matchesHistoryFilter } from '../main/ets/ui/viewmodel/HistoryFilter';

const NOW_MS: number = 1766300000000;
const DAY_MS: number = 86400000;

function record(fileName: string, peerAlias: string, finishedAtMs: number,
  direction: 'incoming' | 'outgoing'): HistoryEntryRecord {
  const entry: HistoryEntryRecord = {
    direction: direction,
    peerFingerprint: 'fp-peer',
    peerAlias: peerAlias,
    fileName: fileName,
    size: 1024,
    finishedAtMs: finishedAtMs,
    terminalState: 'completed',
    reason: ''
  };
  return entry;
}

function filter(direction: 'incoming' | 'outgoing', query: string,
  timeWindow: 'all' | 'today' | 'week',
  fileType: 'all' | 'image' | 'video' | 'document' | 'archive' | 'clipboard'): HistoryFilter {
  const state: HistoryFilter = {
    direction: direction,
    query: query,
    timeWindow: timeWindow,
    fileType: fileType
  };
  return state;
}

function dayStartOf(nowMs: number): number {
  const date: Date = new Date(nowMs);
  date.setHours(0, 0, 0, 0);
  return date.getTime();
}

export default function historyFilterTest() {
  describe('historyFilterTest', () => {
    it('matches_caseInsensitiveQuery', 0, () => {
      const entry: HistoryEntryRecord = record('Report.PDF', 'ARM Mac', NOW_MS, 'incoming');
      // 文件名大小写变体命中
      expect(matchesHistoryFilter(entry, filter('incoming', 'report', 'all', 'all'), NOW_MS)).assertTrue();
      expect(matchesHistoryFilter(entry, filter('incoming', 'REPORT', 'all', 'all'), NOW_MS)).assertTrue();
      expect(matchesHistoryFilter(entry, filter('incoming', 'pOrT.pDf', 'all', 'all'), NOW_MS)).assertTrue();
      // 对端名大小写变体命中
      expect(matchesHistoryFilter(entry, filter('incoming', 'mac', 'all', 'all'), NOW_MS)).assertTrue();
      expect(matchesHistoryFilter(entry, filter('incoming', 'arm', 'all', 'all'), NOW_MS)).assertTrue();
      // 未命中子串/空查询恒过
      expect(matchesHistoryFilter(entry, filter('incoming', 'xyz', 'all', 'all'), NOW_MS)).assertFalse();
      expect(matchesHistoryFilter(entry, filter('incoming', '', 'all', 'all'), NOW_MS)).assertTrue();
    });

    it('matches_timeWindows', 0, () => {
      const dayStart: number = dayStartOf(NOW_MS);
      // today 边界=当日 0 点（含边界，前一刻不中）
      const atMidnight: HistoryEntryRecord = record('a.txt', 'P', dayStart, 'incoming');
      const beforeMidnight: HistoryEntryRecord = record('a.txt', 'P', dayStart - 1, 'incoming');
      expect(matchesHistoryFilter(atMidnight, filter('incoming', '', 'today', 'all'), NOW_MS)).assertTrue();
      expect(matchesHistoryFilter(beforeMidnight, filter('incoming', '', 'today', 'all'), NOW_MS)).assertFalse();
      // week=近 7 天（含 7 天前边界，超出即不中）
      const weekEdge: HistoryEntryRecord = record('a.txt', 'P', NOW_MS - 7 * DAY_MS, 'incoming');
      const beyondWeek: HistoryEntryRecord = record('a.txt', 'P', NOW_MS - 7 * DAY_MS - 1, 'incoming');
      expect(matchesHistoryFilter(weekEdge, filter('incoming', '', 'week', 'all'), NOW_MS)).assertTrue();
      expect(matchesHistoryFilter(beyondWeek, filter('incoming', '', 'week', 'all'), NOW_MS)).assertFalse();
      // all 恒真（远古记录亦过）
      const ancient: HistoryEntryRecord = record('a.txt', 'P', 0, 'incoming');
      expect(matchesHistoryFilter(ancient, filter('incoming', '', 'all', 'all'), NOW_MS)).assertTrue();
      expect(matchesHistoryFilter(ancient, filter('incoming', '', 'today', 'all'), NOW_MS)).assertFalse();
      expect(matchesHistoryFilter(ancient, filter('incoming', '', 'week', 'all'), NOW_MS)).assertFalse();
    });

    it('matches_fileTypeChips', 0, () => {
      const imageExts: string[] = ['png', 'jpg', 'jpeg', 'gif', 'webp', 'heic'];
      const videoExts: string[] = ['mp4', 'mov', 'avi', 'mkv'];
      const documentExts: string[] = ['pdf', 'doc', 'docx', 'txt', 'md', 'xls', 'xlsx', 'ppt'];
      const archiveExts: string[] = ['zip', 'rar', '7z', 'tar', 'gz'];
      for (const ext of imageExts) {
        const entry: HistoryEntryRecord = record(`photo.${ext}`, 'P', NOW_MS, 'incoming');
        expect(matchesHistoryFilter(entry, filter('incoming', '', 'all', 'image'), NOW_MS)).assertTrue();
        expect(matchesHistoryFilter(entry, filter('incoming', '', 'all', 'video'), NOW_MS)).assertFalse();
      }
      for (const ext of videoExts) {
        const entry: HistoryEntryRecord = record(`clip.${ext}`, 'P', NOW_MS, 'incoming');
        expect(matchesHistoryFilter(entry, filter('incoming', '', 'all', 'video'), NOW_MS)).assertTrue();
        expect(matchesHistoryFilter(entry, filter('incoming', '', 'all', 'image'), NOW_MS)).assertFalse();
      }
      for (const ext of documentExts) {
        const entry: HistoryEntryRecord = record(`file.${ext}`, 'P', NOW_MS, 'incoming');
        expect(matchesHistoryFilter(entry, filter('incoming', '', 'all', 'document'), NOW_MS)).assertTrue();
        expect(matchesHistoryFilter(entry, filter('incoming', '', 'all', 'archive'), NOW_MS)).assertFalse();
      }
      for (const ext of archiveExts) {
        const entry: HistoryEntryRecord = record(`pack.${ext}`, 'P', NOW_MS, 'incoming');
        expect(matchesHistoryFilter(entry, filter('incoming', '', 'all', 'archive'), NOW_MS)).assertTrue();
        expect(matchesHistoryFilter(entry, filter('incoming', '', 'all', 'document'), NOW_MS)).assertFalse();
      }
      // 大写扩展名同映射（大小写不敏感）
      const upper: HistoryEntryRecord = record('PHOTO.JPG', 'P', NOW_MS, 'incoming');
      expect(matchesHistoryFilter(upper, filter('incoming', '', 'all', 'image'), NOW_MS)).assertTrue();
      // clipboard=fileName 前缀命中（非扩展名）
      const clipText: HistoryEntryRecord = record('clipboard.txt', 'P', NOW_MS, 'incoming');
      const clipImage: HistoryEntryRecord = record('clipboard.png', 'P', NOW_MS, 'incoming');
      const notClip: HistoryEntryRecord = record('myclipboard.txt', 'P', NOW_MS, 'incoming');
      expect(matchesHistoryFilter(clipText, filter('incoming', '', 'all', 'clipboard'), NOW_MS)).assertTrue();
      expect(matchesHistoryFilter(clipImage, filter('incoming', '', 'all', 'clipboard'), NOW_MS)).assertTrue();
      expect(matchesHistoryFilter(notClip, filter('incoming', '', 'all', 'clipboard'), NOW_MS)).assertFalse();
      // 未匹配扩展/无扩展：五类具体 chips 全不中，all 恒真
      const unmatched: HistoryEntryRecord[] = [
        record('song.mp3', 'P', NOW_MS, 'incoming'),
        record('data.csv', 'P', NOW_MS, 'incoming'),
        record('file.xyz', 'P', NOW_MS, 'incoming'),
        record('README', 'P', NOW_MS, 'incoming')
      ];
      const chips: ('image' | 'video' | 'document' | 'archive' | 'clipboard')[] =
        ['image', 'video', 'document', 'archive', 'clipboard'];
      for (const entry of unmatched) {
        for (const chip of chips) {
          expect(matchesHistoryFilter(entry, filter('incoming', '', 'all', chip), NOW_MS)).assertFalse();
        }
        expect(matchesHistoryFilter(entry, filter('incoming', '', 'all', 'all'), NOW_MS)).assertTrue();
      }
    });

    it('intersection_semantics', 0, () => {
      const dayStart: number = dayStartOf(NOW_MS);
      const entry: HistoryEntryRecord = record('photo.jpg', 'Pixel 8', dayStart + 1000, 'incoming');
      // 方向+搜索+时间+类型四条件全过才真
      expect(matchesHistoryFilter(entry, filter('incoming', 'PHO', 'today', 'image'), NOW_MS)).assertTrue();
      // 单条件破坏即假（组合交集）
      expect(matchesHistoryFilter(entry, filter('outgoing', 'PHO', 'today', 'image'), NOW_MS)).assertFalse();
      expect(matchesHistoryFilter(entry, filter('incoming', 'video', 'today', 'image'), NOW_MS)).assertFalse();
      expect(matchesHistoryFilter(entry, filter('incoming', 'PHO', 'week', 'video'), NOW_MS)).assertFalse();
      const oldEntry: HistoryEntryRecord = record('photo.jpg', 'Pixel 8', NOW_MS - 30 * DAY_MS, 'incoming');
      expect(matchesHistoryFilter(oldEntry, filter('incoming', 'PHO', 'today', 'image'), NOW_MS)).assertFalse();
      expect(matchesHistoryFilter(oldEntry, filter('incoming', 'PHO', 'all', 'image'), NOW_MS)).assertTrue();
    });
  });
}