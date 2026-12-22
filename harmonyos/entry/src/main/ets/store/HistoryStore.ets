/**
 * RDB 传输历史库：insert 后按方向剪枝（HISTORY_LIMIT_PER_DIRECTION=500，
 * pruneRecent 语义同 core 单源），queryRecent 按时间降序取最新 N 条，
 * deleteEntries 方向化清空（仅清当前方向不动另一方向）。rdb=null 内存形态
 * （host/emulator 兜底）；建表 DDL 由装配侧开库后执行（StoreSchema 单源）。
 */
import { relationalStore } from '@kit.ArkData';
import { HistoryEntryRecord, pruneRecent, HISTORY_LIMIT_PER_DIRECTION } from '../core/history/HistoryPrune';
import { HISTORY_TABLE, HISTORY_COLUMNS, historyRecordFromRow, historyRowValues, valuesBucket } from './StoreSchema';

export class HistoryStore {
  private rdb: relationalStore.RdbStore | null;
  private memory: HistoryEntryRecord[] = [];

  constructor(rdb: relationalStore.RdbStore | null) {
    this.rdb = rdb;
  }

  async insertEntries(records: HistoryEntryRecord[]): Promise<void> {
    if (records.length === 0) {
      return;
    }
    const rdb: relationalStore.RdbStore | null = this.rdb;
    if (rdb === null) {
      for (const record of records) {
        this.memory.push(record);
      }
      this.memory = pruneRecent(this.memory, HISTORY_LIMIT_PER_DIRECTION);
      return;
    }
    for (const record of records) {
      await rdb.insert(HISTORY_TABLE, valuesBucket(HISTORY_COLUMNS, historyRowValues(record)));
    }
    await this.prunePersistent(rdb, 'incoming');
    await this.prunePersistent(rdb, 'outgoing');
  }

  async queryRecent(direction: 'incoming' | 'outgoing', limit: number): Promise<HistoryEntryRecord[]> {
    const rdb: relationalStore.RdbStore | null = this.rdb;
    if (rdb === null) {
      const directional: HistoryEntryRecord[] = this.memory.filter(
        (record: HistoryEntryRecord): boolean => record.direction === direction);
      directional.sort((a: HistoryEntryRecord, b: HistoryEntryRecord): number => b.finishedAtMs - a.finishedAtMs);
      return directional.slice(0, limit);
    }
    const predicates: relationalStore.RdbPredicates = new relationalStore.RdbPredicates(HISTORY_TABLE);
    predicates.equalTo('direction', direction);
    predicates.orderByDesc('finished_at_ms');
    predicates.limitAs(limit);
    const resultSet: relationalStore.ResultSet = await rdb.query(predicates);
    const records: HistoryEntryRecord[] = [];
    while (resultSet.goToNextRow()) {
      const record: HistoryEntryRecord | null = historyRecordFromRow(this.readRow(resultSet));
      if (record !== null) {
        records.push(record);
      }
    }
    resultSet.close();
    return records;
  }

  async deleteEntries(direction: 'incoming' | 'outgoing'): Promise<void> {
    const rdb: relationalStore.RdbStore | null = this.rdb;
    if (rdb === null) {
      this.memory = this.memory.filter((record: HistoryEntryRecord): boolean => record.direction !== direction);
      return;
    }
    const predicates: relationalStore.RdbPredicates = new relationalStore.RdbPredicates(HISTORY_TABLE);
    predicates.equalTo('direction', direction);
    await rdb.delete(predicates);
  }

  /** 持久集按方向剪枝：保留 finished_at_ms 最新 500 行（rowid 次级定序），余行删除。 */
  private async prunePersistent(rdb: relationalStore.RdbStore, direction: 'incoming' | 'outgoing'): Promise<void> {
    await rdb.executeSql(
      `DELETE FROM ${HISTORY_TABLE} WHERE direction = ? AND rowid NOT IN ` +
      `(SELECT rowid FROM ${HISTORY_TABLE} WHERE direction = ? ORDER BY finished_at_ms DESC, rowid DESC LIMIT ?)`,
      [direction, direction, HISTORY_LIMIT_PER_DIRECTION]);
  }

  private readRow(resultSet: relationalStore.ResultSet): Record<string, relationalStore.ValueType> {
    const row: Record<string, relationalStore.ValueType> = {};
    const textColumns: string[] = ['direction', 'peer_fingerprint', 'peer_alias', 'file_name', 'terminal_state', 'reason'];
    for (const column of textColumns) {
      const index: number = resultSet.getColumnIndex(column);
      row[column] = resultSet.isColumnNull(index) ? null : resultSet.getString(index);
    }
    const numericColumns: string[] = ['size', 'finished_at_ms'];
    for (const column of numericColumns) {
      const index: number = resultSet.getColumnIndex(column);
      row[column] = resultSet.isColumnNull(index) ? null : resultSet.getLong(index);
    }
    return row;
  }
}