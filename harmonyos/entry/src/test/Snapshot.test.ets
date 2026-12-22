import { describe, it, expect } from '@ohos/hypium';
import { TransferMachine, TransferSessionState, TransferFileState, TransferEventKind } from '../main/ets/core/session/TransferMachine';
import { SendBatchOutcomeKind } from '../main/ets/core/transfer/OutboundQueue';
import { HistoryEntryRecord } from '../main/ets/core/history/HistoryPrune';
import { AccessGate } from '../main/ets/core/security/AccessPolicy';
import { PeerView, TransferView, FileLineView, BatchView, AppSnapshot, SettingsSnapshot,
  resolvedAlias, transferViewFromMachine, mergeSnapshot, staleSnapshot,
  PEER_ONLINE_TIMEOUT_MS } from '../main/ets/runtime/Snapshot';

class FakeClock {
  nowMs: number = 0;
}

function makePeer(noteAlias: string | null): PeerView {
  const peer: PeerView = {
    fingerprint: 'fp-peer',
    alias: 'OrigAlias',
    noteAlias: noteAlias,
    deviceModel: 'PeerModel',
    deviceType: 'mobile',
    address: '192.168.1.9',
    port: 53317,
    online: true,
    trusted: false,
    favorite: false,
    lastSeenMs: 0,
    manual: false
  };
  return peer;
}

function makeSettings(): SettingsSnapshot {
  const settings: SettingsSnapshot = {
    gate: AccessGate.ASK,
    notifyRequest: true,
    notifyComplete: true,
    notifyFail: true,
    alias: '我的鸿蒙设备',
    language: 'zh_CN'
  };
  return settings;
}

/**
 * 快照模型单测：状态机投影全等 / 别名优先级 / 七输入合并全形 /
 * R1 迟到快照丢弃判定（序号相等或更旧即丢弃）。
 */
export default function snapshotTest() {
  describe('SnapshotTest', () => {
    it('transferViewFromMachine_projectsStates', 0, () => {
      const clock: FakeClock = new FakeClock();
      const machine: TransferMachine = new TransferMachine('s-1',
        (kind: TransferEventKind, sequence: number, payload: string): void => {
        }, (): number => clock.nowMs);
      machine.addFile('f1', 'a.txt');
      machine.addFile('f2', 'b.txt');
      machine.transition(TransferSessionState.QUEUED);
      machine.transition(TransferSessionState.PREPARING);
      machine.transition(TransferSessionState.TRANSFERRING);
      machine.setFileProgress('f1', 40);
      machine.setFileProgress('f2', 60);
      const view: TransferView = transferViewFromMachine('s-1', 'incoming', 'PeerAlias', 'fp-peer',
        ['f1', 'f2'], machine);
      expect(view.sessionId).assertEqual('s-1');
      expect(view.direction).assertEqual('incoming');
      expect(view.peerAlias).assertEqual('PeerAlias');
      expect(view.peerFingerprint).assertEqual('fp-peer');
      expect(view.state).assertEqual(TransferSessionState.TRANSFERRING);
      expect(view.fileCount).assertEqual(2);
      // 会话进度=文件均值 (40+60)/2=50
      expect(view.sessionProgress).assertEqual(50);
      expect(view.files.length).assertEqual(2);
      expect(view.files[0].fileId).assertEqual('f1');
      expect(view.files[0].fileName).assertEqual('a.txt');
      expect(view.files[0].progress).assertEqual(40);
      expect(view.files[0].state).assertEqual(TransferFileState.TRANSFERRING);
      expect(view.files[1].fileId).assertEqual('f2');
      expect(view.files[1].fileName).assertEqual('b.txt');
      expect(view.files[1].progress).assertEqual(60);
      expect(view.files[1].state).assertEqual(TransferFileState.TRANSFERRING);
      // 机器无失败原因查询面：投影置空串
      expect(view.failureReason).assertEqual('');
    });

    it('resolvedAlias_noteOverrides', 0, () => {
      // null 备注回落对端别名
      expect(resolvedAlias(makePeer(null))).assertEqual('OrigAlias');
      // 空串备注同样回落
      expect(resolvedAlias(makePeer(''))).assertEqual('OrigAlias');
      // 非空备注优先
      expect(resolvedAlias(makePeer('NoteAlias'))).assertEqual('NoteAlias');
    });

    it('mergeSnapshot_fullShape', 0, () => {
      // 离线沉底阈值单源钉值
      expect(PEER_ONLINE_TIMEOUT_MS).assertEqual(90000);
      const peers: PeerView[] = [makePeer('NoteAlias')];
      const fileLine: FileLineView = { fileId: 'f1', fileName: 'a.txt', progress: 40, state: 'transferring' };
      const active: TransferView[] = [{
        sessionId: 's-1',
        direction: 'incoming',
        peerAlias: 'PeerAlias',
        peerFingerprint: 'fp-peer',
        state: 'transferring',
        sessionProgress: 40,
        fileCount: 1,
        files: [fileLine],
        failureReason: ''
      }];
      const batch: BatchView = {
        sessionIdList: ['s-1'],
        outcome: SendBatchOutcomeKind.ALL_SUCCEEDED,
        succeeded: 1,
        total: 1
      };
      const history: HistoryEntryRecord[] = [{
        direction: 'incoming',
        peerFingerprint: 'fp-peer',
        peerAlias: 'PeerAlias',
        fileName: 'a.txt',
        size: 10,
        finishedAtMs: 1000,
        terminalState: 'completed',
        reason: ''
      }];
      const settings: SettingsSnapshot = makeSettings();
      const snapshot: AppSnapshot = mergeSnapshot(7, peers, active, batch, history, settings, '');
      expect(snapshot.sequence).assertEqual(7);
      expect(snapshot.peers.length).assertEqual(1);
      expect(snapshot.peers[0].fingerprint).assertEqual('fp-peer');
      expect(snapshot.activeTransfers.length).assertEqual(1);
      expect(snapshot.activeTransfers[0].sessionId).assertEqual('s-1');
      expect(snapshot.batch !== null).assertEqual(true);
      expect(snapshot.batch!.outcome).assertEqual(SendBatchOutcomeKind.ALL_SUCCEEDED);
      expect(snapshot.batch!.succeeded).assertEqual(1);
      expect(snapshot.batch!.total).assertEqual(1);
      expect(snapshot.history.length).assertEqual(1);
      expect(snapshot.history[0].terminalState).assertEqual('completed');
      expect(snapshot.settings.gate).assertEqual(AccessGate.ASK);
      expect(snapshot.settings.alias).assertEqual('我的鸿蒙设备');
      expect(snapshot.runtimeError).assertEqual('');
      // batch=null 形态
      const noBatch: AppSnapshot = mergeSnapshot(8, [], [], null, [], settings, 'engine-down');
      expect(noBatch.batch).assertEqual(null);
      expect(noBatch.runtimeError).assertEqual('engine-down');
      expect(noBatch.sequence).assertEqual(8);
    });

    it('staleSnapshot_dropsEqualAndOlder', 0, () => {
      const settings: SettingsSnapshot = makeSettings();
      const applied: AppSnapshot = mergeSnapshot(5, [], [], null, [], settings, '');
      const incomingEqual: AppSnapshot = mergeSnapshot(5, [], [], null, [], settings, '');
      const incomingOlder: AppSnapshot = mergeSnapshot(4, [], [], null, [], settings, '');
      const incomingNewer: AppSnapshot = mergeSnapshot(6, [], [], null, [], settings, '');
      // 相等序号→丢弃
      expect(staleSnapshot(applied, incomingEqual)).assertEqual(true);
      // 更旧序号→丢弃
      expect(staleSnapshot(applied, incomingOlder)).assertEqual(true);
      // 更新序号→不丢弃
      expect(staleSnapshot(applied, incomingNewer)).assertEqual(false);
    });
  });
}
