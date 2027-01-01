import { describe, it, expect } from '@ohos/hypium';
import { relationalStore } from '@kit.ArkData';
import { PeerNote, PEER_COLUMNS, HISTORY_COLUMNS, peerNoteFromRow, peerRowValues,
  historyRecordFromRow, historyRowValues, historyColumnsToAdd, historyColumnType } from '../main/ets/store/StoreSchema';
import { HistoryStore, GalleryStateUpdate } from '../main/ets/store/HistoryStore';
import { PeerStore } from '../main/ets/store/PeerStore';
import { SettingsStore, defaultSettings, parseSettings, SettingsSnapshot } from '../main/ets/store/SettingsStore';
import { AssetPinStore, PinAssetBackend } from '../main/ets/store/AssetPinStore';
import { PinStore } from '../main/ets/core/security/PeerPinMemory';
import { HistoryEntryRecord, HISTORY_LIMIT_PER_DIRECTION } from '../main/ets/core/history/HistoryPrune';
import { AccessGate } from '../main/ets/core/security/AccessPolicy';

/** 列序↔行值 zip 为行记录（映射纯函数往返的消费形态）。 */
function rowOf(columns: string[], values: (string | number | null)[]): Record<string, relationalStore.ValueType> {
  const row: Record<string, relationalStore.ValueType> = {};
  for (let i = 0; i < columns.length; i++) {
    row[columns[i]] = values[i];
  }
  return row;
}

function historyRecordOf(direction: 'incoming' | 'outgoing', finishedAtMs: number): HistoryEntryRecord {
  const record: HistoryEntryRecord = {
    direction: direction,
    peerFingerprint: 'fp-peer',
    peerAlias: 'PeerAlias',
    fileName: `file-${finishedAtMs}.txt`,
    size: 10,
    finishedAtMs: finishedAtMs,
    terminalState: 'completed',
    reason: ''
  };
  return record;
}

/**
 * 受控 fake asset 面：host 钉缓存同步语义（asset 设备 API 运行挂模拟器/真机）。
 * 对端记忆按指纹键+本机 PIN 独立键，读写删可观测。
 */
class FakePinAssetBackend implements PinAssetBackend {
  peers: Map<string, string> = new Map();
  ownPin: string | null = null;

  async loadFingerprints(): Promise<string[]> {
    return Array.from(this.peers.keys());
  }

  async loadPin(fingerprint: string): Promise<string | null> {
    const value: string | undefined = this.peers.get(fingerprint);
    return value === undefined ? null : value;
  }

  async savePin(fingerprint: string, pin: string): Promise<void> {
    this.peers.set(fingerprint, pin);
  }

  async removePin(fingerprint: string): Promise<void> {
    this.peers.delete(fingerprint);
  }

  async loadOwnPin(): Promise<string | null> {
    return this.ownPin;
  }

  async saveOwnPin(pin: string): Promise<void> {
    this.ownPin = pin;
  }

  async removeOwnPin(): Promise<void> {
    this.ownPin = null;
  }
}

/** 让出微任务队列：异步落库 fire-and-forget 落定。 */
async function flush(): Promise<void> {
  for (let i = 0; i < 8; i++) {
    await Promise.resolve();
  }
}

/**
 * 持久化壳单测：行↔记录映射往返（null 两态/八字段/null reason 兜底）/设置
 * 损坏回退默认档与部分覆盖/历史每方向 500 剪枝与方向化清空（rdb=null 内存
 * 形态）/asset PIN 同步缓存面契约与本机 PIN 写后即时刷新。PIN 值一律占位串。
 */
export default function storeMappingTest() {
  describe('StoreMappingTest', () => {
    it('peerNoteRow_roundtrip', 0, () => {
      // null noteAlias + manual=false 态往返
      const cleared: PeerNote = { fingerprint: 'fp-a', noteAlias: null, manual: false, address: '', port: 0 };
      const clearedRow: Record<string, relationalStore.ValueType> = rowOf(PEER_COLUMNS, peerRowValues(cleared));
      const clearedBack: PeerNote | null = peerNoteFromRow(clearedRow);
      expect(clearedBack !== null).assertTrue();
      const clearedNote: PeerNote = clearedBack as PeerNote;
      expect(clearedNote.fingerprint).assertEqual('fp-a');
      expect(clearedNote.noteAlias).assertNull();
      expect(clearedNote.manual).assertFalse();
      expect(clearedNote.address).assertEqual('');
      expect(clearedNote.port).assertEqual(0);
      // 非空 noteAlias + manual=true 态往返（手动录入连接参数）
      const noted: PeerNote = { fingerprint: 'fp-b', noteAlias: '备注名', manual: true, address: '192.168.1.5', port: 53317 };
      const notedRow: Record<string, relationalStore.ValueType> = rowOf(PEER_COLUMNS, peerRowValues(noted));
      const notedBack: PeerNote | null = peerNoteFromRow(notedRow);
      expect(notedBack !== null).assertTrue();
      const notedNote: PeerNote = notedBack as PeerNote;
      expect(notedNote.fingerprint).assertEqual('fp-b');
      expect(notedNote.noteAlias).assertEqual('备注名');
      expect(notedNote.manual).assertTrue();
      expect(notedNote.address).assertEqual('192.168.1.5');
      expect(notedNote.port).assertEqual(53317);
      // 缺指纹键的行不可映射
      expect(peerNoteFromRow(rowOf([], []))).assertNull();
    });

    it('historyRecordRow_roundtrip', 0, () => {
      const record: HistoryEntryRecord = {
        direction: 'incoming',
        peerFingerprint: 'fp-peer',
        peerAlias: 'PeerAlias',
        fileName: 'a.txt',
        size: 42,
        finishedAtMs: 1700000000000,
        terminalState: 'completed',
        reason: ''
      };
      const row: Record<string, relationalStore.ValueType> = rowOf(HISTORY_COLUMNS, historyRowValues(record));
      const back: HistoryEntryRecord | null = historyRecordFromRow(row);
      expect(back !== null).assertTrue();
      const restored: HistoryEntryRecord = back as HistoryEntryRecord;
      // 八字段全等往返
      expect(restored.direction).assertEqual('incoming');
      expect(restored.peerFingerprint).assertEqual('fp-peer');
      expect(restored.peerAlias).assertEqual('PeerAlias');
      expect(restored.fileName).assertEqual('a.txt');
      expect(restored.size).assertEqual(42);
      expect(restored.finishedAtMs).assertEqual(1700000000000);
      expect(restored.terminalState).assertEqual('completed');
      expect(restored.reason).assertEqual('');
      // null reason 兜底空串
      const nullReasonRow: Record<string, relationalStore.ValueType> = rowOf(HISTORY_COLUMNS, historyRowValues(record));
      nullReasonRow['reason'] = null;
      const nullReasonBack: HistoryEntryRecord | null = historyRecordFromRow(nullReasonRow);
      expect(nullReasonBack !== null).assertTrue();
      expect((nullReasonBack as HistoryEntryRecord).reason).assertEqual('');
      // 非法方向不可映射
      const badDirectionRow: Record<string, relationalStore.ValueType> = rowOf(HISTORY_COLUMNS, historyRowValues(record));
      badDirectionRow['direction'] = 'sideways';
      expect(historyRecordFromRow(badDirectionRow)).assertNull();
    });

    it('historyRecordRow_roundtripTenFields', 0, () => {
      const record: HistoryEntryRecord = {
        direction: 'outgoing',
        peerFingerprint: 'fp-peer',
        peerAlias: 'PeerAlias',
        fileName: 'a.txt',
        size: 42,
        finishedAtMs: 1700000000000,
        terminalState: 'failed',
        reason: 'connection_lost',
        sourcePath: '/sandbox/a.txt',
        fileType: 'text/plain'
      };
      const row: Record<string, relationalStore.ValueType> = rowOf(HISTORY_COLUMNS, historyRowValues(record));
      const back: HistoryEntryRecord | null = historyRecordFromRow(row);
      expect(back !== null).assertTrue();
      const restored: HistoryEntryRecord = back as HistoryEntryRecord;
      // 十字段全等往返（源路径/文件类型入史）
      expect(restored.direction).assertEqual('outgoing');
      expect(restored.peerFingerprint).assertEqual('fp-peer');
      expect(restored.peerAlias).assertEqual('PeerAlias');
      expect(restored.fileName).assertEqual('a.txt');
      expect(restored.size).assertEqual(42);
      expect(restored.finishedAtMs).assertEqual(1700000000000);
      expect(restored.terminalState).assertEqual('failed');
      expect(restored.reason).assertEqual('connection_lost');
      expect(restored.sourcePath).assertEqual('/sandbox/a.txt');
      expect(restored.fileType).assertEqual('text/plain');
      // 列迁移纯函数：空输入=全量新建（DDL 含全列）返 []
      expect(historyColumnsToAdd([]).length).assertEqual(0);
      // 八列旧库→缺失清单含 source_path/file_type＋gallery 四列（供 ALTER TABLE，零 UPDATE 回填）
      const legacyEight: string[] = ['direction', 'peer_fingerprint', 'peer_alias', 'file_name',
        'size', 'finished_at_ms', 'terminal_state', 'reason'];
      const missing: string[] = historyColumnsToAdd(legacyEight);
      expect(missing.length).assertEqual(6);
      expect(missing[0]).assertEqual('source_path');
      expect(missing[1]).assertEqual('file_type');
      expect(missing).assertContain('gallery_uri');
      expect(missing).assertContain('gallery_pending');
      expect(missing).assertContain('gallery_keep_copy');
      expect(missing).assertContain('file_id');
      // 十列旧库（gallery 前）→缺失清单恰 gallery 四列
      const legacyTen: string[] = legacyEight.concat(['source_path', 'file_type']);
      const galleryMissing: string[] = historyColumnsToAdd(legacyTen);
      expect(galleryMissing.length).assertEqual(4);
      expect(galleryMissing).assertContain('gallery_uri');
      expect(galleryMissing).assertContain('file_id');
      // 部分列→全缺失清单（已含列排除）
      const partial: string[] = historyColumnsToAdd(['direction']);
      expect(partial.length).assertEqual(HISTORY_COLUMNS.length - 1);
      expect(partial.indexOf('direction')).assertEqual(-1);
      expect(partial.indexOf('source_path') >= 0).assertTrue();
      expect(partial.indexOf('file_type') >= 0).assertTrue();
      // 全列在表→[]
      expect(historyColumnsToAdd(HISTORY_COLUMNS).length).assertEqual(0);
    });

    it('historyRow_legacyEightColumnMapsEmpty', 0, () => {
      // I5：八列旧行新列缺失/NULL→映射层产出十字段且新字段 ''（迁移零回填口径闭环）
      const legacyColumns: string[] = ['direction', 'peer_fingerprint', 'peer_alias', 'file_name',
        'size', 'finished_at_ms', 'terminal_state', 'reason'];
      const legacyValues: (string | number | null)[] = ['outgoing', 'fp-peer', 'PeerAlias', 'a.txt',
        42, 1700000000000, 'failed', 'connection_lost'];
      const row: Record<string, relationalStore.ValueType> = rowOf(legacyColumns, legacyValues);
      const back: HistoryEntryRecord | null = historyRecordFromRow(row);
      expect(back !== null).assertTrue();
      const restored: HistoryEntryRecord = back as HistoryEntryRecord;
      expect(restored.sourcePath).assertEqual('');
      expect(restored.fileType).assertEqual('');
      expect(restored.reason).assertEqual('connection_lost');
      // 显式 NULL 两列同映射 ''（ALTER ADD COLUMN 后存量行形态）
      const nullRow: Record<string, relationalStore.ValueType> = rowOf(HISTORY_COLUMNS, historyRowValues(restored));
      nullRow['source_path'] = null;
      nullRow['file_type'] = null;
      const nullBack: HistoryEntryRecord | null = historyRecordFromRow(nullRow);
      expect(nullBack !== null).assertTrue();
      expect((nullBack as HistoryEntryRecord).sourcePath).assertEqual('');
      expect((nullBack as HistoryEntryRecord).fileType).assertEqual('');
    });

    it('historyRow_galleryFourColumnsRoundtrip', 0, () => {
      const record: HistoryEntryRecord = {
        direction: 'incoming',
        peerFingerprint: 'fp-peer',
        peerAlias: 'PeerAlias',
        fileName: 'a.png',
        size: 42,
        finishedAtMs: 1700000000000,
        terminalState: 'completed',
        reason: '',
        sourcePath: '/dl/a.png',
        fileType: 'image/png',
        galleryUri: 'file://media/Photo/1/a.png',
        galleryPending: true,
        galleryKeepCopy: false,
        fileId: 'f1'
      };
      const row: Record<string, relationalStore.ValueType> = rowOf(HISTORY_COLUMNS, historyRowValues(record));
      const back: HistoryEntryRecord | null = historyRecordFromRow(row);
      expect(back !== null).assertTrue();
      const restored: HistoryEntryRecord = back as HistoryEntryRecord;
      expect(restored.galleryUri).assertEqual('file://media/Photo/1/a.png');
      expect(restored.galleryPending).assertTrue();
      expect(restored.galleryKeepCopy).assertFalse();
      expect(restored.fileId).assertEqual('f1');
      // 布尔以 INTEGER 1/0 承载
      expect(row['gallery_pending']).assertEqual(1);
      expect(row['gallery_keep_copy']).assertEqual(0);
      // 缺省（存量行 NULL）→ ''/false 闭环
      const nullRow: Record<string, relationalStore.ValueType> = rowOf(HISTORY_COLUMNS, historyRowValues(record));
      nullRow['gallery_uri'] = null;
      nullRow['gallery_pending'] = null;
      nullRow['gallery_keep_copy'] = null;
      nullRow['file_id'] = null;
      const nullBack: HistoryEntryRecord | null = historyRecordFromRow(nullRow);
      expect(nullBack !== null).assertTrue();
      expect((nullBack as HistoryEntryRecord).galleryUri).assertEqual('');
      expect((nullBack as HistoryEntryRecord).galleryPending).assertFalse();
      expect((nullBack as HistoryEntryRecord).galleryKeepCopy).assertFalse();
      expect((nullBack as HistoryEntryRecord).fileId).assertEqual('');
      // 列类型单源：布尔列 INTEGER，余 TEXT
      expect(historyColumnType('gallery_pending')).assertEqual('INTEGER');
      expect(historyColumnType('gallery_keep_copy')).assertEqual('INTEGER');
      expect(historyColumnType('gallery_uri')).assertEqual('TEXT');
      expect(historyColumnType('file_id')).assertEqual('TEXT');
    });

    it('historyStore_galleryStatesUpdateQueryClear', 0, async () => {
      const store: HistoryStore = new HistoryStore(null);
      const incoming: HistoryEntryRecord = {
        direction: 'incoming', peerFingerprint: 'fp', peerAlias: 'P', fileName: 'a.png',
        size: 1, finishedAtMs: 100, terminalState: 'completed', reason: '',
        sourcePath: '/dl/a.png', fileType: 'image/png', fileId: 'f1'
      };
      const outgoing: HistoryEntryRecord = {
        direction: 'outgoing', peerFingerprint: 'fp', peerAlias: 'P', fileName: 'b.png',
        size: 1, finishedAtMs: 100, terminalState: 'completed', reason: '',
        sourcePath: '/dl/a.png', fileType: 'image/png'
      };
      await store.insertEntries([incoming, outgoing]);
      // pending 登记（携 keepCopy 快照）
      const pendingUpdate: GalleryStateUpdate[] = [{ sourcePath: '/dl/a.png', galleryPending: true, galleryKeepCopy: false }];
      await store.updateGalleryStates(pendingUpdate);
      let pending: HistoryEntryRecord[] = await store.queryGalleryPending();
      expect(pending.length).assertEqual(1);
      expect(pending[0].direction).assertEqual('incoming');
      expect(pending[0].galleryKeepCopy).assertFalse();
      // 回补 galleryUri＋清 pending 同语句
      const savedUpdate: GalleryStateUpdate[] = [{ sourcePath: '/dl/a.png', galleryUri: 'file://media/Photo/1/a.png', galleryPending: false }];
      await store.updateGalleryStates(savedUpdate);
      pending = await store.queryGalleryPending();
      expect(pending.length).assertEqual(0);
      const recent: HistoryEntryRecord[] = await store.queryRecent('incoming', 10);
      expect(recent[0].galleryUri).assertEqual('file://media/Photo/1/a.png');
      // 再登记→clearGalleryPending 清空
      await store.updateGalleryStates(pendingUpdate);
      expect((await store.queryGalleryPending()).length).assertEqual(1);
      await store.clearGalleryPending();
      expect((await store.queryGalleryPending()).length).assertEqual(0);
    });

    it('parseSettings_nullAndBadJsonFallBack', 0, () => {
      // null/坏 JSON/非对象载荷→默认档全字段（损坏恢复语义）
      const payloads: (string | null)[] = [null, 'not-json', '123', '[1,2]', '"text"'];
      for (const payload of payloads) {
        const settings: SettingsSnapshot = parseSettings(payload);
        expect(settings.gate).assertEqual(AccessGate.ASK);
        expect(settings.notifyRequest).assertTrue();
        expect(settings.notifyComplete).assertTrue();
        expect(settings.notifyFail).assertTrue();
        expect(settings.alias).assertEqual('我的鸿蒙设备');
        expect(settings.language).assertEqual('zh_CN');
      }
    });

    it('parseSettings_partialOverride', 0, () => {
      // 合法部分覆盖 gate/alias，其余默认
      const partial: SettingsSnapshot = parseSettings('{"gate":"full_access","alias":"测试别名"}');
      expect(partial.gate).assertEqual(AccessGate.FULL_ACCESS);
      expect(partial.alias).assertEqual('测试别名');
      expect(partial.notifyRequest).assertTrue();
      expect(partial.notifyComplete).assertTrue();
      expect(partial.notifyFail).assertTrue();
      expect(partial.language).assertEqual('zh_CN');
      // 通知开关与语言覆盖
      const flags: SettingsSnapshot = parseSettings('{"notifyRequest":false,"language":"en_US"}');
      expect(flags.notifyRequest).assertFalse();
      expect(flags.notifyComplete).assertTrue();
      expect(flags.language).assertEqual('en_US');
      expect(flags.gate).assertEqual(AccessGate.ASK);
      // 非法门卫档/非法语言回落默认
      const invalid: SettingsSnapshot = parseSettings('{"gate":"bogus","language":"fr_FR"}');
      expect(invalid.gate).assertEqual(AccessGate.ASK);
      expect(invalid.language).assertEqual('zh_CN');
    });

    it('defaultSettings_values', 0, () => {
      const settings: SettingsSnapshot = defaultSettings();
      expect(settings.gate).assertEqual(AccessGate.ASK);
      expect(settings.notifyRequest).assertTrue();
      expect(settings.notifyComplete).assertTrue();
      expect(settings.notifyFail).assertTrue();
      expect(settings.alias).assertEqual('我的鸿蒙设备');
      expect(settings.language).assertEqual('zh_CN');
    });

    it('parseSettings_phase4Defaults', 0, () => {
      // null 输入→九新字段全默认（剪贴板双开关开/截图与 Web 关/目标与口令空/规则空）
      const settings: SettingsSnapshot = parseSettings(null);
      expect(settings.clipboardTextSync).assertTrue();
      expect(settings.clipboardImageSync).assertTrue();
      expect(settings.clipboardTarget).assertEqual('');
      expect(settings.screenshotWatch).assertFalse();
      expect(settings.screenshotTarget).assertEqual('');
      expect((settings.screenshotRules ?? []).length).assertEqual(0);
      expect(settings.webShare).assertFalse();
      expect(settings.webShareToken).assertEqual('');
      expect(settings.publicDownloadUri).assertEqual('');
    });

    it('parseSettings_phase4PartialOverride', 0, () => {
      // 合法部分覆盖三字段，其余默认（JSON 键名=字段名同构）
      const settings: SettingsSnapshot = parseSettings(
        '{"clipboardTextSync":false,"webShareToken":"abcd2345","screenshotRules":["S*"]}');
      expect(settings.clipboardTextSync).assertFalse();
      expect(settings.webShareToken).assertEqual('abcd2345');
      const rules: string[] = settings.screenshotRules ?? [];
      expect(rules.length).assertEqual(1);
      expect(rules[0]).assertEqual('S*');
      expect(settings.clipboardImageSync).assertTrue();
      expect(settings.clipboardTarget).assertEqual('');
      expect(settings.screenshotWatch).assertFalse();
      expect(settings.screenshotTarget).assertEqual('');
      expect(settings.webShare).assertFalse();
      expect(settings.publicDownloadUri).assertEqual('');
    });

    it('parseSettings_phase4BadValuesFallBack', 0, () => {
      // 指纹非字符串回落 ''；规则数组含非字符串项过滤保留合法项；口令非字符串回落 ''
      const settings: SettingsSnapshot = parseSettings(
        '{"clipboardTarget":123,"screenshotRules":["a",5],"webShareToken":true}');
      expect(settings.clipboardTarget).assertEqual('');
      const rules: string[] = settings.screenshotRules ?? [];
      expect(rules.length).assertEqual(1);
      expect(rules[0]).assertEqual('a');
      expect(settings.webShareToken).assertEqual('');
      // 规则非数组回落 []；布尔开关非 boolean 回落默认档
      const bad: SettingsSnapshot = parseSettings(
        '{"screenshotRules":"not-array","clipboardTextSync":"yes","screenshotWatch":1,"webShare":null}');
      expect((bad.screenshotRules ?? []).length).assertEqual(0);
      expect(bad.clipboardTextSync).assertTrue();
      expect(bad.screenshotWatch).assertFalse();
      expect(bad.webShare).assertFalse();
      // 目标/URI 合法字符串覆盖（'' 未选态为合法值原样保留）
      const targets: SettingsSnapshot = parseSettings(
        '{"clipboardTarget":"fp-a","screenshotTarget":"fp-b","publicDownloadUri":"file://docs/dir"}');
      expect(targets.clipboardTarget).assertEqual('fp-a');
      expect(targets.screenshotTarget).assertEqual('fp-b');
      expect(targets.publicDownloadUri).assertEqual('file://docs/dir');
    });

    it('defaultSettings_phase4Values', 0, () => {
      const settings: SettingsSnapshot = defaultSettings();
      expect(settings.clipboardTextSync).assertTrue();
      expect(settings.clipboardImageSync).assertTrue();
      expect(settings.clipboardTarget).assertEqual('');
      expect(settings.screenshotWatch).assertFalse();
      expect(settings.screenshotTarget).assertEqual('');
      expect((settings.screenshotRules ?? []).length).assertEqual(0);
      expect(settings.webShare).assertFalse();
      expect(settings.webShareToken).assertEqual('');
      expect(settings.publicDownloadUri).assertEqual('');
    });

    it('parseSettings_appearanceWhitelist', 0, () => {
      // 合法三值直通
      expect(parseSettings('{"appearance":"system"}').appearance).assertEqual('system');
      expect(parseSettings('{"appearance":"light"}').appearance).assertEqual('light');
      expect(parseSettings('{"appearance":"dark"}').appearance).assertEqual('dark');
      // 非法串/数字/缺失键→system（跟随系统兜底）
      expect(parseSettings('{"appearance":"blue"}').appearance).assertEqual('system');
      expect(parseSettings('{"appearance":123}').appearance).assertEqual('system');
      expect(parseSettings('{"alias":"A"}').appearance).assertEqual('system');
      // null 输入→默认档含 appearance；坏 JSON→默认档
      expect(parseSettings(null).appearance).assertEqual('system');
      expect(parseSettings('{bad').appearance).assertEqual('system');
    });

    it('parseSettings_legacyJsonZeroBreak', 0, () => {
      // 存量偏好 JSON（无 appearance 键）：既有 15 字段值全等+appearance 回落 system
      const legacy: string = '{"gate":"trusted_only","notifyRequest":false,"notifyComplete":false,' +
        '"notifyFail":false,"alias":"存量别名","language":"en_US","clipboardTextSync":false,' +
        '"clipboardImageSync":false,"clipboardTarget":"fp-a","screenshotWatch":true,' +
        '"screenshotTarget":"fp-b","screenshotRules":["S*"],"webShare":true,' +
        '"webShareToken":"abcd2345","publicDownloadUri":"file://docs/dir"}';
      const settings: SettingsSnapshot = parseSettings(legacy);
      expect(settings.gate).assertEqual(AccessGate.TRUSTED_ONLY);
      expect(settings.notifyRequest).assertFalse();
      expect(settings.notifyComplete).assertFalse();
      expect(settings.notifyFail).assertFalse();
      expect(settings.alias).assertEqual('存量别名');
      expect(settings.language).assertEqual('en_US');
      expect(settings.clipboardTextSync).assertFalse();
      expect(settings.clipboardImageSync).assertFalse();
      expect(settings.clipboardTarget).assertEqual('fp-a');
      expect(settings.screenshotWatch).assertTrue();
      expect(settings.screenshotTarget).assertEqual('fp-b');
      const rules: string[] = settings.screenshotRules ?? [];
      expect(rules.length).assertEqual(1);
      expect(rules[0]).assertEqual('S*');
      expect(settings.webShare).assertTrue();
      expect(settings.webShareToken).assertEqual('abcd2345');
      expect(settings.publicDownloadUri).assertEqual('file://docs/dir');
      expect(settings.appearance).assertEqual('system');
    });

    it('defaultSettings_appearanceSystem', 0, () => {
      expect(defaultSettings().appearance).assertEqual('system');
    });

    it('parseSettings_unknownPersistedKeysIgnored', 0, () => {
      // 启动装载容忍面：持久化载荷混入本版本不认识的键（含各值形态——
      // 已移除功能残留的偏好内容）时，装载不报错、不进异常态——未知键一律
      // 忽略，已知键照常覆盖，其余回落默认。
      const stale: string = '{"gate":"full_access","legacyTransportStack":"netstack",' +
        '"removedCount":3,"removedFlag":true,"removedNested":{"a":1}}';
      const settings: SettingsSnapshot = parseSettings(stale);
      expect(settings.gate).assertEqual(AccessGate.FULL_ACCESS);
      expect(settings.alias).assertEqual('我的鸿蒙设备');
      expect(settings.notifyRequest).assertTrue();
      expect(settings.language).assertEqual('zh_CN');
      expect(settings.webShare).assertFalse();
      // 纯未知键载荷（无任何已知键）→默认档，同样零异常
      const onlyUnknown: SettingsSnapshot = parseSettings('{"legacyTransportStack":"netstack"}');
      expect(onlyUnknown.gate).assertEqual(AccessGate.ASK);
      expect(onlyUnknown.alias).assertEqual('我的鸿蒙设备');
    });

    it('historyInsert_prunesPerDirection', 0, async () => {
      expect(HISTORY_LIMIT_PER_DIRECTION).assertEqual(500);
      const store: HistoryStore = new HistoryStore(null);
      // 同方向 600 条→恰 500 最新（finishedAtMs 降序首 599 尾 100）
      const batch: HistoryEntryRecord[] = [];
      for (let i = 0; i < 600; i++) {
        batch.push(historyRecordOf('incoming', i));
      }
      await store.insertEntries(batch);
      const recent: HistoryEntryRecord[] = await store.queryRecent('incoming', 600);
      expect(recent.length).assertEqual(500);
      expect(recent[0].finishedAtMs).assertEqual(599);
      expect(recent[499].finishedAtMs).assertEqual(100);
      // 另一方向独立剪枝互不牵连
      const outgoing: HistoryEntryRecord[] = [];
      for (let i = 0; i < 10; i++) {
        outgoing.push(historyRecordOf('outgoing', 1000 + i));
      }
      await store.insertEntries(outgoing);
      expect((await store.queryRecent('outgoing', 600)).length).assertEqual(10);
      expect((await store.queryRecent('incoming', 600)).length).assertEqual(500);
      // limit 参数截取最新 N
      expect((await store.queryRecent('incoming', 3))[0].finishedAtMs).assertEqual(599);
    });

    it('deleteEntries_clearsDirectionOnly', 0, async () => {
      const store: HistoryStore = new HistoryStore(null);
      const entries: HistoryEntryRecord[] = [
        historyRecordOf('incoming', 1), historyRecordOf('incoming', 2),
        historyRecordOf('outgoing', 3), historyRecordOf('outgoing', 4)
      ];
      await store.insertEntries(entries);
      await store.deleteEntries('incoming');
      // 仅清当前方向，另一方向全在（方向化清空）
      expect((await store.queryRecent('incoming', 10)).length).assertEqual(0);
      expect((await store.queryRecent('outgoing', 10)).length).assertEqual(2);
    });

    it('pinCache_syncFaceImplementsPinStore', 0, async () => {
      const backend: FakePinAssetBackend = new FakePinAssetBackend();
      backend.peers.set('fp-pre', 'pin-stub');
      const store: AssetPinStore = new AssetPinStore(backend);
      // 同步契约面赋值（PinStore 四 API 同步签名兑现）
      const pinStore: PinStore = store;
      // preload 预载 asset 对端 PIN 全量入缓存
      await store.preload();
      expect(pinStore.load('fp-pre')).assertEqual('pin-stub');
      expect(pinStore.listFingerprints()).assertContain('fp-pre');
      // save 同步返回后 load 即命中+list 即含（缓存消费真值面）
      pinStore.save('fp-new', 'pin-stub');
      expect(pinStore.load('fp-new')).assertEqual('pin-stub');
      expect(pinStore.listFingerprints()).assertContain('fp-new');
      await flush();
      expect(backend.peers.get('fp-new')).assertEqual('pin-stub');
      // delete 同步失效+异步落 asset
      pinStore.delete('fp-new');
      expect(pinStore.load('fp-new')).assertNull();
      expect(pinStore.listFingerprints().indexOf('fp-new')).assertEqual(-1);
      await flush();
      expect(backend.peers.has('fp-new')).assertFalse();
      // null 后端内存形态（host/emulator 兜底）：preload 可落定+同步面可用
      const memoryOnly: AssetPinStore = new AssetPinStore(null);
      await memoryOnly.preload();
      memoryOnly.save('fp-mem', 'pin-stub');
      expect(memoryOnly.load('fp-mem')).assertEqual('pin-stub');
    });

    it('ownPinWriteRefreshesCache', 0, async () => {
      const backend: FakePinAssetBackend = new FakePinAssetBackend();
      const store: AssetPinStore = new AssetPinStore(backend);
      // storeOwnPin 后内存缓存即时新值（统一缓存架构，pinGate 同步消费面）
      await store.storeOwnPin('pin-stub');
      expect(store.ownPin()).assertEqual('pin-stub');
      expect(await store.loadOwnPin()).assertEqual('pin-stub');
      expect(backend.ownPin).assertEqual('pin-stub');
      // deleteOwnPin 后缓存空
      await store.deleteOwnPin();
      expect(store.ownPin()).assertNull();
      expect(await store.loadOwnPin()).assertNull();
      expect(backend.ownPin).assertNull();
    });

    it('peerStore_memoryUpsertQueryRemove', 0, async () => {
      const store: PeerStore = new PeerStore(null);
      const note: PeerNote = { fingerprint: 'fp-1', noteAlias: '备注', manual: true, address: '192.168.1.9', port: 53317 };
      await store.upsertNote(note);
      let all: PeerNote[] = await store.queryNotes();
      expect(all.length).assertEqual(1);
      expect(all[0].noteAlias).assertEqual('备注');
      expect(all[0].manual).assertTrue();
      // 同指纹 upsert 覆盖不增行
      const updated: PeerNote = { fingerprint: 'fp-1', noteAlias: null, manual: false, address: '', port: 0 };
      await store.upsertNote(updated);
      all = await store.queryNotes();
      expect(all.length).assertEqual(1);
      expect(all[0].noteAlias).assertNull();
      // removeNote 清除
      await store.removeNote('fp-1');
      expect((await store.queryNotes()).length).assertEqual(0);
    });

    it('settingsStore_memorySaveLoad', 0, async () => {
      const store: SettingsStore = new SettingsStore(null);
      // prefs=null 内存态初始默认档
      const initial: SettingsSnapshot = await store.load();
      expect(initial.gate).assertEqual(AccessGate.ASK);
      expect(initial.alias).assertEqual('我的鸿蒙设备');
      // save→load 全字段往返
      const custom: SettingsSnapshot = {
        gate: AccessGate.OFF,
        notifyRequest: false,
        notifyComplete: true,
        notifyFail: false,
        alias: '自定义别名',
        language: 'en_US'
      };
      await store.save(custom);
      const back: SettingsSnapshot = await store.load();
      expect(back.gate).assertEqual(AccessGate.OFF);
      expect(back.notifyRequest).assertFalse();
      expect(back.notifyComplete).assertTrue();
      expect(back.notifyFail).assertFalse();
      expect(back.alias).assertEqual('自定义别名');
      expect(back.language).assertEqual('en_US');
    });
  });
}