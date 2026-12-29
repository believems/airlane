/**
 * 接收终态→历史记录映射纯函数（入史编排单源）：成功逐 saved 文件一条、
 * 失败/拒绝/取消逐 request.files 一条。direction 恒 incoming，对端身份取
 * request.sender。纯函数零副作用，host 单测可验。
 */
import { IncomingRequest, SavedFileSummary } from '../policy/IncomingTransferHandler';
import { HistoryEntryRecord } from '../core/history/HistoryPrune';

/**
 * 成功路径：每 saved 文件一条 completed 记录（终名/落盘大小取 SavedFileSummary；
 * 源路径=落盘终路径 finalPath，fileType 按 fileId 对位 request.files，缺对位 ''）。
 */
export function historyEntriesFromIncoming(request: IncomingRequest, saved: SavedFileSummary[],
  finishedAtMs: number): HistoryEntryRecord[] {
  const records: HistoryEntryRecord[] = [];
  for (const file of saved) {
    let fileType: string = '';
    for (const meta of request.files) {
      if (meta.id === file.fileId) {
        fileType = meta.fileType;
        break;
      }
    }
    const record: HistoryEntryRecord = {
      direction: 'incoming',
      peerFingerprint: request.sender.fingerprint,
      peerAlias: request.sender.alias,
      fileName: file.fileName,
      size: file.size,
      finishedAtMs: finishedAtMs,
      terminalState: 'completed',
      reason: '',
      sourcePath: file.finalPath,
      fileType: fileType,
      fileId: file.fileId
    };
    records.push(record);
  }
  return records;
}

/**
 * 失败/拒绝/取消路径：文件名取 request.files 逐项，终态由 reason 判别
 * （cancelled→cancelled；declined/decision_timeout→declined；其余→failed），
 * reason 透传保留诊断信息；fileType 同源 request.files，源路径 ''（未落盘不可得）。
 */
export function historyEntriesFromIncomingFailure(request: IncomingRequest, reason: string,
  finishedAtMs: number): HistoryEntryRecord[] {
  const terminalState: string = terminalStateForReason(reason);
  const records: HistoryEntryRecord[] = [];
  for (const file of request.files) {
    const record: HistoryEntryRecord = {
      direction: 'incoming',
      peerFingerprint: request.sender.fingerprint,
      peerAlias: request.sender.alias,
      fileName: file.fileName,
      size: file.size,
      finishedAtMs: finishedAtMs,
      terminalState: terminalState,
      reason: reason,
      sourcePath: '',
      fileType: file.fileType
    };
    records.push(record);
  }
  return records;
}

function terminalStateForReason(reason: string): string {
  if (reason === 'cancelled') {
    return 'cancelled';
  }
  if (reason === 'declined' || reason === 'decision_timeout') {
    return 'declined';
  }
  return 'failed';
}
