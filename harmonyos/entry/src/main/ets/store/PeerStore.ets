/**
 * RDB 设备表库：备注名/手动录入连接参数持久面（指纹键控 upsert 覆盖不增行）。
 * 信任/收藏位为会话生命周期内存态（PeerRegistry 承载），本表不承载。
 * rdb=null 内存形态（host/emulator 兜底）；建表 DDL 由装配侧开库后执行。
 */
import { relationalStore } from '@kit.ArkData';
import { PeerNote, PEER_TABLE, PEER_COLUMNS, peerNoteFromRow, peerRowValues, valuesBucket } from './StoreSchema';

export class PeerStore {
  private rdb: relationalStore.RdbStore | null;
  private memory: Map<string, PeerNote> = new Map();

  constructor(rdb: relationalStore.RdbStore | null) {
    this.rdb = rdb;
  }

  async upsertNote(note: PeerNote): Promise<void> {
    const rdb: relationalStore.RdbStore | null = this.rdb;
    if (rdb === null) {
      this.memory.set(note.fingerprint, note);
      return;
    }
    // 指纹 PRIMARY KEY + ON_CONFLICT_REPLACE：存在即覆盖，原子 upsert
    await rdb.insert(PEER_TABLE, valuesBucket(PEER_COLUMNS, peerRowValues(note)),
      relationalStore.ConflictResolution.ON_CONFLICT_REPLACE);
  }

  async removeNote(fingerprint: string): Promise<void> {
    const rdb: relationalStore.RdbStore | null = this.rdb;
    if (rdb === null) {
      this.memory.delete(fingerprint);
      return;
    }
    const predicates: relationalStore.RdbPredicates = new relationalStore.RdbPredicates(PEER_TABLE);
    predicates.equalTo('fingerprint', fingerprint);
    await rdb.delete(predicates);
  }

  async queryNotes(): Promise<PeerNote[]> {
    const rdb: relationalStore.RdbStore | null = this.rdb;
    if (rdb === null) {
      return Array.from(this.memory.values());
    }
    const predicates: relationalStore.RdbPredicates = new relationalStore.RdbPredicates(PEER_TABLE);
    const resultSet: relationalStore.ResultSet = await rdb.query(predicates);
    const notes: PeerNote[] = [];
    while (resultSet.goToNextRow()) {
      const note: PeerNote | null = peerNoteFromRow(this.readRow(resultSet));
      if (note !== null) {
        notes.push(note);
      }
    }
    resultSet.close();
    return notes;
  }

  private readRow(resultSet: relationalStore.ResultSet): Record<string, relationalStore.ValueType> {
    const row: Record<string, relationalStore.ValueType> = {};
    const textColumns: string[] = ['fingerprint', 'note_alias', 'address'];
    for (const column of textColumns) {
      const index: number = resultSet.getColumnIndex(column);
      row[column] = resultSet.isColumnNull(index) ? null : resultSet.getString(index);
    }
    const numericColumns: string[] = ['manual', 'port'];
    for (const column of numericColumns) {
      const index: number = resultSet.getColumnIndex(column);
      row[column] = resultSet.isColumnNull(index) ? null : resultSet.getLong(index);
    }
    return row;
  }
}