/**
 * 历史剪枝纯函数（B 稿 §3.5）：每方向保留最近 limit 条终态记录
 * （按 finishedAtMs 降序取前 limit，收/发各自独立剪枝，默认 500 对齐
 * 双端 OutgoingHistoryStore 上限口径）。输入即终态持久集——剪枝只作用于
 * 持久历史不作用于活跃会话视图（由调用方保证）；输出保持输入原相对序，
 * 输入不被改动。RDB 落库归阶段 3。
 */

export const HISTORY_LIMIT_PER_DIRECTION = 500;

export interface HistoryEntryRecord {
  direction: 'incoming' | 'outgoing';
  peerFingerprint: string;
  peerAlias: string;
  fileName: string;
  size: number;
  finishedAtMs: number;
  terminalState: string;
  reason: string;
}

export function pruneRecent(entries: HistoryEntryRecord[], limit: number): HistoryEntryRecord[] {
  if (limit <= 0) {
    return [];
  }
  const kept: Set<HistoryEntryRecord> = new Set();
  collectLatest(entries, 'incoming', limit, kept);
  collectLatest(entries, 'outgoing', limit, kept);
  const out: HistoryEntryRecord[] = [];
  for (const record of entries) {
    if (kept.has(record)) {
      out.push(record);
    }
  }
  return out;
}

/**
 * 单方向取最近 limit 条入保留集：未超限全留；超限按 finishedAtMs 降序
 * 排序副本取前 limit（稳定排序，同时间戳保持输入序）。
 */
function collectLatest(entries: HistoryEntryRecord[], direction: 'incoming' | 'outgoing',
  limit: number, kept: Set<HistoryEntryRecord>): void {
  const directional: HistoryEntryRecord[] = [];
  for (const record of entries) {
    if (record.direction === direction) {
      directional.push(record);
    }
  }
  if (directional.length <= limit) {
    for (const record of directional) {
      kept.add(record);
    }
    return;
  }
  const sorted: HistoryEntryRecord[] = directional.slice();
  sorted.sort((a: HistoryEntryRecord, b: HistoryEntryRecord): number => b.finishedAtMs - a.finishedAtMs);
  for (let i = 0; i < limit; i++) {
    kept.add(sorted[i]);
  }
}