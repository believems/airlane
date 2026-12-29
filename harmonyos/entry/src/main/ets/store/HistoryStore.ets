/**
 * RDB 传输历史库：insert 后按方向剪枝（HISTORY_LIMIT_PER_DIRECTION=500，
 * pruneRecent 语义同 core 单源），queryRecent 按时间降序取最新 N 条，
 * deleteEntries 方向化清空（仅清当前方向不动另一方向）。rdb=null 内存形态
 * （host/emulator 兜底）；建表 DDL 由装配侧开库后执行（StoreSchema 单源）。
 * 开库即驱动列迁移（historyColumnsToAdd 缺失清单→ALTER TABLE ADD COLUMN，
 * 迁移零 UPDATE 回填——存量行新列 NULL 读回映射 ''）；持久操作先行 await
 * 迁移落定，迁移异常静默兜底（读面对缺列容错映射 ''）。
 */
import { relationalStore } from '@kit.ArkData';
import { HistoryEntryRecord, pruneRecent, HISTORY_LIMIT_PER_DIRECTION } from '../core/history/HistoryPrune';
import { HISTORY_TABLE, HISTORY_COLUMNS, historyRecordFromRow, historyRowValues, valuesBucket,
  historyColumnsToAdd, historyColumnType } from './StoreSchema';

/** 历史源路径改写对（沙箱存量迁移连带：from=旧沙箱绝对路径/to=公共目录绝对路径）。 */
export interface SourcePathRewrite {
  from: string;
  to: string;
}

/**
 * 图库态最小更新面（按 source_path 现势＋direction incoming 定位，updateSourcePaths
 * 同构）：galleryUri 回补＋pending 清位＋keepCopy 快照可同语句；仅覆盖提供的字段。
 */
export interface GalleryStateUpdate {
  sourcePath: string;
  galleryUri?: string;
  galleryPending?: boolean;
  galleryKeepCopy?: boolean;
}

export class HistoryStore {
  private rdb: relationalStore.RdbStore | null;
  private memory: HistoryEntryRecord[] = [];
  private migration: Promise<void> | null = null;

  constructor(rdb: relationalStore.RdbStore | null) {
    this.rdb = rdb;
    if (rdb !== null) {
      this.migration = this.migrateColumns(rdb);
    }
  }

  async insertEntries(records: HistoryEntryRecord[]): Promise<void> {
    if (records.length === 0) {
      return;
    }
    const migration: Promise<void> | null = this.migration;
    if (migration !== null) {
      await migration;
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
    const migration: Promise<void> | null = this.migration;
    if (migration !== null) {
      await migration;
    }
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
    const migration: Promise<void> | null = this.migration;
    if (migration !== null) {
      await migration;
    }
    const rdb: relationalStore.RdbStore | null = this.rdb;
    if (rdb === null) {
      this.memory = this.memory.filter((record: HistoryEntryRecord): boolean => record.direction !== direction);
      return;
    }
    const predicates: relationalStore.RdbPredicates = new relationalStore.RdbPredicates(HISTORY_TABLE);
    predicates.equalTo('direction', direction);
    await rdb.delete(predicates);
  }

  /**
   * 源路径批量改写（沙箱存量迁移连带，最小更新面）：逐对按 source_path 旧值
   * 定位 UPDATE 新值（from 值即迁移前沙箱绝对路径，天然唯一定位键）；rdb=null
   * 内存形态同语义改写。
   */
  async updateSourcePaths(rewrites: SourcePathRewrite[]): Promise<void> {
    if (rewrites.length === 0) {
      return;
    }
    const migration: Promise<void> | null = this.migration;
    if (migration !== null) {
      await migration;
    }
    const rdb: relationalStore.RdbStore | null = this.rdb;
    if (rdb === null) {
      for (const record of this.memory) {
        const sourcePath: string = record.sourcePath ?? '';
        for (const rewrite of rewrites) {
          if (sourcePath === rewrite.from) {
            record.sourcePath = rewrite.to;
            break;
          }
        }
      }
      return;
    }
    for (const rewrite of rewrites) {
      const predicates: relationalStore.RdbPredicates = new relationalStore.RdbPredicates(HISTORY_TABLE);
      predicates.equalTo('source_path', rewrite.from);
      const bucket: relationalStore.ValuesBucket = { 'source_path': rewrite.to };
      await rdb.update(bucket, predicates);
    }
  }

  /**
   * 图库态批量更新（galleryUri 回补＋pending 清位＋keepCopy 快照，最小更新面）：
   * 逐条按 source_path 现势＋direction incoming 定位 UPDATE 提供字段；rdb=null
   * 内存形态同语义。source_path 为落盘终路径（冲突改名保证批内唯一），定位键天然唯一。
   */
  async updateGalleryStates(updates: GalleryStateUpdate[]): Promise<void> {
    if (updates.length === 0) {
      return;
    }
    const migration: Promise<void> | null = this.migration;
    if (migration !== null) {
      await migration;
    }
    const rdb: relationalStore.RdbStore | null = this.rdb;
    if (rdb === null) {
      for (const record of this.memory) {
        if (record.direction !== 'incoming') {
          continue;
        }
        for (const update of updates) {
          if ((record.sourcePath ?? '') === update.sourcePath) {
            if (update.galleryUri !== undefined) {
              record.galleryUri = update.galleryUri;
            }
            if (update.galleryPending !== undefined) {
              record.galleryPending = update.galleryPending;
            }
            if (update.galleryKeepCopy !== undefined) {
              record.galleryKeepCopy = update.galleryKeepCopy;
            }
            break;
          }
        }
      }
      return;
    }
    for (const update of updates) {
      const bucket: relationalStore.ValuesBucket = {};
      if (update.galleryUri !== undefined) {
        bucket['gallery_uri'] = update.galleryUri;
      }
      if (update.galleryPending !== undefined) {
        bucket['gallery_pending'] = update.galleryPending ? 1 : 0;
      }
      if (update.galleryKeepCopy !== undefined) {
        bucket['gallery_keep_copy'] = update.galleryKeepCopy ? 1 : 0;
      }
      const predicates: relationalStore.RdbPredicates = new relationalStore.RdbPredicates(HISTORY_TABLE);
      predicates.equalTo('source_path', update.sourcePath);
      predicates.equalTo('direction', 'incoming');
      await rdb.update(bucket, predicates);
    }
  }

  /**
   * 待存清单查询（gallery_pending=1 的 incoming 行，补存链唯一消费面）：按
   * finished_at_ms 降序；存量/迁移行结构上无标记（列迁移读回 false）天然不入清单。
   */
  async queryGalleryPending(): Promise<HistoryEntryRecord[]> {
    const migration: Promise<void> | null = this.migration;
    if (migration !== null) {
      await migration;
    }
    const rdb: relationalStore.RdbStore | null = this.rdb;
    if (rdb === null) {
      const pending: HistoryEntryRecord[] = this.memory.filter(
        (record: HistoryEntryRecord): boolean => record.direction === 'incoming' && record.galleryPending === true);
      pending.sort((a: HistoryEntryRecord, b: HistoryEntryRecord): number => b.finishedAtMs - a.finishedAtMs);
      return pending;
    }
    const predicates: relationalStore.RdbPredicates = new relationalStore.RdbPredicates(HISTORY_TABLE);
    predicates.equalTo('direction', 'incoming');
    predicates.equalTo('gallery_pending', 1);
    predicates.orderByDesc('finished_at_ms');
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

  /** 待存清单清空（图库开关现势关补存消费时懒清——用户显式关闭意图优先于延后执行）。 */
  async clearGalleryPending(): Promise<void> {
    const migration: Promise<void> | null = this.migration;
    if (migration !== null) {
      await migration;
    }
    const rdb: relationalStore.RdbStore | null = this.rdb;
    if (rdb === null) {
      for (const record of this.memory) {
        if (record.galleryPending === true) {
          record.galleryPending = false;
        }
      }
      return;
    }
    const predicates: relationalStore.RdbPredicates = new relationalStore.RdbPredicates(HISTORY_TABLE);
    predicates.equalTo('gallery_pending', 1);
    const bucket: relationalStore.ValuesBucket = { 'gallery_pending': 0 };
    await rdb.update(bucket, predicates);
  }

  /** 持久集按方向剪枝：保留 finished_at_ms 最新 500 行（rowid 次级定序），余行删除。 */
  private async prunePersistent(rdb: relationalStore.RdbStore, direction: 'incoming' | 'outgoing'): Promise<void> {
    await rdb.executeSql(
      `DELETE FROM ${HISTORY_TABLE} WHERE direction = ? AND rowid NOT IN ` +
      `(SELECT rowid FROM ${HISTORY_TABLE} WHERE direction = ? ORDER BY finished_at_ms DESC, rowid DESC LIMIT ?)`,
      [direction, direction, HISTORY_LIMIT_PER_DIRECTION]);
  }

  /**
   * 列迁移执行面（设备侧）：PRAGMA table_info 取现势列名→historyColumnsToAdd
   * 缺失清单→逐列 ALTER TABLE ADD COLUMN（类型随 historyColumnType 单源，可空，
   * 存量行 NULL 读回映射缺省，零 UPDATE 回填）。异常静默兜底（读面对缺列容错）。
   */
  private async migrateColumns(rdb: relationalStore.RdbStore): Promise<void> {
    try {
      const resultSet: relationalStore.ResultSet =
        await rdb.querySql(`PRAGMA table_info(${HISTORY_TABLE})`, []);
      const names: string[] = [];
      const nameIndex: number = resultSet.getColumnIndex('name');
      while (resultSet.goToNextRow()) {
        names.push(resultSet.getString(nameIndex));
      }
      resultSet.close();
      const missing: string[] = historyColumnsToAdd(names);
      for (const column of missing) {
        await rdb.executeSql(`ALTER TABLE ${HISTORY_TABLE} ADD COLUMN ${column} ${historyColumnType(column)}`);
      }
    } catch (err) {
      // 迁移异常静默兜底（读面缺列容错映射 ''，不阻断历史读写）
    }
  }

  private readRow(resultSet: relationalStore.ResultSet): Record<string, relationalStore.ValueType> {
    const row: Record<string, relationalStore.ValueType> = {};
    const textColumns: string[] = ['direction', 'peer_fingerprint', 'peer_alias', 'file_name',
      'terminal_state', 'reason', 'source_path', 'file_type', 'gallery_uri', 'file_id'];
    for (const column of textColumns) {
      const index: number = resultSet.getColumnIndex(column);
      row[column] = index < 0 || resultSet.isColumnNull(index) ? null : resultSet.getString(index);
    }
    const numericColumns: string[] = ['size', 'finished_at_ms', 'gallery_pending', 'gallery_keep_copy'];
    for (const column of numericColumns) {
      const index: number = resultSet.getColumnIndex(column);
      row[column] = index < 0 || resultSet.isColumnNull(index) ? null : resultSet.getLong(index);
    }
    return row;
  }
}