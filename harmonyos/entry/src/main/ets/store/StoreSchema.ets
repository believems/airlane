/**
 * 持久化 schema（设备侧 RDB 建表 DDL/列名/行↔记录映射纯函数）：设备表承载
 * 备注名与手动录入连接参数，历史表承载八字段终态记录。映射纯函数零设备 API
 * 直依 host 可验；建表 DDL 由装配侧开库后执行（本模块导出单源）。
 */
import { relationalStore } from '@kit.ArkData';
import { HistoryEntryRecord } from '../core/history/HistoryPrune';

export const PEER_TABLE = 'peer_note';
export const HISTORY_TABLE = 'transfer_history';

export const CREATE_PEER_TABLE_SQL: string =
  `CREATE TABLE IF NOT EXISTS ${PEER_TABLE} (fingerprint TEXT PRIMARY KEY, note_alias TEXT, ` +
  'manual INTEGER NOT NULL, address TEXT NOT NULL, port INTEGER NOT NULL)';
export const CREATE_HISTORY_TABLE_SQL: string =
  `CREATE TABLE IF NOT EXISTS ${HISTORY_TABLE} (direction TEXT NOT NULL, peer_fingerprint TEXT NOT NULL, ` +
  'peer_alias TEXT NOT NULL, file_name TEXT NOT NULL, size INTEGER NOT NULL, finished_at_ms INTEGER NOT NULL, ' +
  'terminal_state TEXT NOT NULL, reason TEXT NOT NULL)';

/** 列序单源：行值数组与列名按序 zip（peerRowValues/historyRowValues 同序）。 */
export const PEER_COLUMNS: string[] = ['fingerprint', 'note_alias', 'manual', 'address', 'port'];
export const HISTORY_COLUMNS: string[] = ['direction', 'peer_fingerprint', 'peer_alias', 'file_name',
  'size', 'finished_at_ms', 'terminal_state', 'reason'];

/** 设备备注持久记录：manual=true 时 address/port 为手动录入连接参数。 */
export interface PeerNote {
  fingerprint: string;
  noteAlias: string | null;
  manual: boolean;
  address: string;
  port: number;
}

function stringOf(row: Record<string, relationalStore.ValueType>, column: string): string | null {
  const value: relationalStore.ValueType | undefined = row[column];
  return typeof value === 'string' ? value as string : null;
}

function numberOf(row: Record<string, relationalStore.ValueType>, column: string): number | null {
  const value: relationalStore.ValueType | undefined = row[column];
  return typeof value === 'number' ? value as number : null;
}

/** 行→设备备注：缺指纹键不可映射归 null；manual 以 0/1 承载布尔。 */
export function peerNoteFromRow(row: Record<string, relationalStore.ValueType>): PeerNote | null {
  const fingerprint: string | null = stringOf(row, 'fingerprint');
  if (fingerprint === null || fingerprint === '') {
    return null;
  }
  const manualValue: number | null = numberOf(row, 'manual');
  const portValue: number | null = numberOf(row, 'port');
  const addressValue: string | null = stringOf(row, 'address');
  const note: PeerNote = {
    fingerprint: fingerprint,
    noteAlias: stringOf(row, 'note_alias'),
    manual: manualValue !== null && manualValue !== 0,
    address: addressValue !== null ? addressValue : '',
    port: portValue !== null ? portValue : 0
  };
  return note;
}

/** 设备备注→行值（列序 PEER_COLUMNS；null noteAlias 直存 null）。 */
export function peerRowValues(note: PeerNote): (string | number | null)[] {
  return [note.fingerprint, note.noteAlias, note.manual ? 1 : 0, note.address, note.port];
}

/** 行→历史记录：方向非法/必需字段缺失归 null；null reason 兜底空串。 */
export function historyRecordFromRow(row: Record<string, relationalStore.ValueType>): HistoryEntryRecord | null {
  const direction: string | null = stringOf(row, 'direction');
  if (direction !== 'incoming' && direction !== 'outgoing') {
    return null;
  }
  const peerFingerprint: string | null = stringOf(row, 'peer_fingerprint');
  const peerAlias: string | null = stringOf(row, 'peer_alias');
  const fileName: string | null = stringOf(row, 'file_name');
  const size: number | null = numberOf(row, 'size');
  const finishedAtMs: number | null = numberOf(row, 'finished_at_ms');
  const terminalState: string | null = stringOf(row, 'terminal_state');
  if (peerFingerprint === null || peerAlias === null || fileName === null ||
    size === null || finishedAtMs === null || terminalState === null) {
    return null;
  }
  const reasonValue: string | null = stringOf(row, 'reason');
  const record: HistoryEntryRecord = {
    direction: direction,
    peerFingerprint: peerFingerprint,
    peerAlias: peerAlias,
    fileName: fileName,
    size: size,
    finishedAtMs: finishedAtMs,
    terminalState: terminalState,
    reason: reasonValue !== null ? reasonValue : ''
  };
  return record;
}

/** 历史记录→行值（列序 HISTORY_COLUMNS，八字段全量）。 */
export function historyRowValues(record: HistoryEntryRecord): (string | number)[] {
  return [record.direction, record.peerFingerprint, record.peerAlias, record.fileName,
    record.size, record.finishedAtMs, record.terminalState, record.reason];
}

/** 列名+行值 zip 为 RDB 写入桶（insert/update 消费）。 */
export function valuesBucket(columns: string[], values: (string | number | null)[]): relationalStore.ValuesBucket {
  const bucket: relationalStore.ValuesBucket = {};
  for (let i = 0; i < columns.length; i++) {
    bucket[columns[i]] = values[i];
  }
  return bucket;
}