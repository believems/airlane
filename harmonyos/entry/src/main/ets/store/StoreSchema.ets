/**
 * 持久化 schema（设备侧 RDB 建表 DDL/列名/行↔记录映射纯函数）：设备表承载
 * 备注名与手动录入连接参数，历史表承载十字段终态记录（源路径/文件类型
 * 两列可空——旧库 ALTER ADD COLUMN 后存量行 NULL，读回映射 '' 闭环，
 * 迁移零 UPDATE 回填）。映射纯函数零设备 API 直依 host 可验；建表 DDL 由
 * 装配侧开库后执行（本模块导出单源）。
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
  'terminal_state TEXT NOT NULL, reason TEXT NOT NULL, source_path TEXT, file_type TEXT, ' +
  'gallery_uri TEXT, gallery_pending INTEGER, gallery_keep_copy INTEGER, file_id TEXT)';

/** 列序单源：行值数组与列名按序 zip（peerRowValues/historyRowValues 同序）。 */
export const PEER_COLUMNS: string[] = ['fingerprint', 'note_alias', 'manual', 'address', 'port'];
export const HISTORY_COLUMNS: string[] = ['direction', 'peer_fingerprint', 'peer_alias', 'file_name',
  'size', 'finished_at_ms', 'terminal_state', 'reason', 'source_path', 'file_type',
  'gallery_uri', 'gallery_pending', 'gallery_keep_copy', 'file_id'];

/**
 * 历史表列类型单源（列迁移 ALTER 类型随列定义）：gallery_pending/gallery_keep_copy
 * 布尔以 INTEGER 承载（1/0），其余 TEXT。新装建表 DDL 与存量库 ALTER 同型，
 * 读回 numberOf/stringOf 口径一致（迁移零 UPDATE 回填，存量行 NULL 读回缺省）。
 */
export function historyColumnType(column: string): string {
  if (column === 'gallery_pending' || column === 'gallery_keep_copy' ||
    column === 'size' || column === 'finished_at_ms') {
    return 'INTEGER';
  }
  return 'TEXT';
}

/**
 * 历史表列迁移清单（ALTER TABLE 驱动单源）：已含列排除；空输入=全量新建
 * （建表 DDL 含全列）返回 []；缺列返回缺失清单。迁移零 UPDATE 回填——
 * ALTER ADD COLUMN 后存量行新列 NULL，读回映射 '' 即口径闭环。
 */
export function historyColumnsToAdd(existingColumnNames: string[]): string[] {
  if (existingColumnNames.length === 0) {
    return [];
  }
  const missing: string[] = [];
  for (const column of HISTORY_COLUMNS) {
    if (existingColumnNames.indexOf(column) < 0) {
      missing.push(column);
    }
  }
  return missing;
}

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

/**
 * 行→历史记录：方向非法/必需字段缺失归 null；null reason 兜底空串；
 * 源路径/文件类型 NULL/缺列（八列旧行）一律映射 ''（迁移零回填闭环）。
 */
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
  const sourcePathValue: string | null = stringOf(row, 'source_path');
  const fileTypeValue: string | null = stringOf(row, 'file_type');
  const galleryUriValue: string | null = stringOf(row, 'gallery_uri');
  const galleryPendingValue: number | null = numberOf(row, 'gallery_pending');
  const galleryKeepCopyValue: number | null = numberOf(row, 'gallery_keep_copy');
  const fileIdValue: string | null = stringOf(row, 'file_id');
  const record: HistoryEntryRecord = {
    direction: direction,
    peerFingerprint: peerFingerprint,
    peerAlias: peerAlias,
    fileName: fileName,
    size: size,
    finishedAtMs: finishedAtMs,
    terminalState: terminalState,
    reason: reasonValue !== null ? reasonValue : '',
    sourcePath: sourcePathValue !== null ? sourcePathValue : '',
    fileType: fileTypeValue !== null ? fileTypeValue : '',
    galleryUri: galleryUriValue !== null ? galleryUriValue : '',
    galleryPending: galleryPendingValue !== null && galleryPendingValue !== 0,
    galleryKeepCopy: galleryKeepCopyValue !== null && galleryKeepCopyValue !== 0,
    fileId: fileIdValue !== null ? fileIdValue : ''
  };
  return record;
}

/** 历史记录→行值（列序 HISTORY_COLUMNS 十四字段全量；可选字段缺省 ''/0）。 */
export function historyRowValues(record: HistoryEntryRecord): (string | number)[] {
  return [record.direction, record.peerFingerprint, record.peerAlias, record.fileName,
    record.size, record.finishedAtMs, record.terminalState, record.reason,
    record.sourcePath ?? '', record.fileType ?? '',
    record.galleryUri ?? '', record.galleryPending ? 1 : 0, record.galleryKeepCopy ? 1 : 0,
    record.fileId ?? ''];
}

/** 列名+行值 zip 为 RDB 写入桶（insert/update 消费）。 */
export function valuesBucket(columns: string[], values: (string | number | null)[]): relationalStore.ValuesBucket {
  const bucket: relationalStore.ValuesBucket = {};
  for (let i = 0; i < columns.length; i++) {
    bucket[columns[i]] = values[i];
  }
  return bucket;
}