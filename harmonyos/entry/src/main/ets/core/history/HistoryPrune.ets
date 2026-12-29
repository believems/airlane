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
  /** 源路径（收向=落盘终路径；发向=数据源 URI/沙箱路径；''=不可得）——揭示与发向重试重建消费。 */
  sourcePath?: string;
  /** 文件类型（透传 FileMetadata.fileType，如 'text/plain'/'image/png'；''=未知）——重试规格重建消费。 */
  fileType?: string;
  /** 图库资产 URI（file://media/…；''/缺省＝未存）——揭示优先相册定位与徽章数据源。 */
  galleryUri?: string;
  /** 待存标记（仅接收完成时登记，存量/迁移行恒 false——存量不回补由数据形态守住）——补存链唯一消费面。 */
  galleryPending?: boolean;
  /** 接收时下载副本开关快照（补存清理决策输入，会话退役不丢）——后置清理消费。 */
  galleryKeepCopy?: boolean;
  /** SavedFileSummary.fileId 透传（完成页徽章对位键，多命中取 finishedAtMs 最新）。 */
  fileId?: string;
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