import { describe, it, expect } from '@ohos/hypium';
import { progressSpeedBps, ProgressSpeedTracker, SPEED_HOLD_MIN_MS, batchActiveState, batchSummaryFromRows,
  latestTerminalRecord, BatchRow, BatchViewModel } from '../main/ets/ui/viewmodel/BatchViewModel';
import { BatchNavParam, BatchSessionSeed } from '../main/ets/ui/viewmodel/NavParams';
import { AppSnapshot, TransferView, mergeSnapshot } from '../main/ets/runtime/Snapshot';
import { defaultSettings } from '../main/ets/store/SettingsStore';
import { SendBatchOutcomeKind } from '../main/ets/core/transfer/OutboundQueue';
import { HistoryEntryRecord } from '../main/ets/core/history/HistoryPrune';

function row(sessionId: string, state: string): BatchRow {
  const r: BatchRow = {
    sessionId: sessionId, fingerprint: 'fp-' + sessionId, alias: sessionId,
    state: state, progress: 0, failureReason: '', speedBps: 0
  };
  return r;
}

function outgoingView(sessionId: string, percent: number): TransferView {
  const view: TransferView = {
    sessionId: sessionId, direction: 'outgoing', peerAlias: sessionId, peerFingerprint: 'fp-' + sessionId,
    state: 'transferring', sessionProgress: percent, fileCount: 1, files: [], failureReason: ''
  };
  return view;
}

function snapshotWith(active: TransferView[], history: HistoryEntryRecord[]): AppSnapshot {
  return mergeSnapshot(1, [], active, null, history, defaultSettings(), '');
}

/** 宏任务边界等待（两次刷新跨越真实毫秒，速度测量窗 >0）。 */
function sleepMs(ms: number): Promise<void> {
  return new Promise<void>((resolve: () => void) => {
    setTimeout(resolve, ms);
  });
}

function record(fp: string, direction: 'incoming' | 'outgoing', finishedAtMs: number,
  terminalState: string): HistoryEntryRecord {
  const r: HistoryEntryRecord = {
    direction: direction, peerFingerprint: fp, peerAlias: fp, fileName: 'f.txt',
    size: 1, finishedAtMs: finishedAtMs, terminalState: terminalState, reason: ''
  };
  return r;
}

export default function batchViewModelTest() {
  describe('batchViewModelTest', () => {
    it('progressSpeedBps_windowAndGuards', 0, () => {
      expect(progressSpeedBps(0, 0, 50, 1000, 1000)).assertEqual(500);
      expect(progressSpeedBps(50, 1000, 50, 1000, 1000)).assertEqual(0);
      expect(progressSpeedBps(50, 1000, 40, 2000, 1000)).assertEqual(0);
      expect(progressSpeedBps(0, 0, 100, 2000, 2048)).assertEqual(1024);
    });

    it('progressSpeedTracker_holdsBetweenSteps', 0, () => {
      // 5% 步进、步进间隔 1s：两次步进之间的刷新沿用上次读数，不掉 0
      const tracker: ProgressSpeedTracker = new ProgressSpeedTracker();
      expect(tracker.push(0, 0, 1000)).assertEqual(0);
      expect(tracker.push(5, 1000, 1000)).assertEqual(50);
      expect(tracker.push(5, 1400, 1000)).assertEqual(50);
      expect(tracker.push(5, 1999, 1000)).assertEqual(50);
      expect(tracker.push(10, 2000, 1000)).assertEqual(50);
      expect(tracker.push(10, 2500, 1000)).assertEqual(50);
    });

    it('progressSpeedTracker_zeroAfterHoldBound', 0, () => {
      // 保持界＝max(下限, 2×步进间隔)：步进间隔 1s→界取下限 5s；步进间隔 10s→界 20s。
      // 界内沿用、超界归 0（真实停滞可见）；新步进到来重新测得
      const tracker: ProgressSpeedTracker = new ProgressSpeedTracker();
      tracker.push(0, 0, 1000);
      tracker.push(5, 1000, 1000);
      expect(tracker.push(5, 1000 + SPEED_HOLD_MIN_MS, 1000)).assertEqual(50);
      expect(tracker.push(5, 1000 + SPEED_HOLD_MIN_MS + 1, 1000)).assertEqual(0);
      expect(tracker.push(10, 11000, 1000)).assertEqual(5);
      expect(tracker.push(10, 11000 + 20000, 1000)).assertEqual(5);
      expect(tracker.push(10, 11000 + 20001, 1000)).assertEqual(0);
    });

    it('progressSpeedTracker_regressionRebaselines', 0, () => {
      // 首样本非 0 只作基线；进度回退（新会话复用跟踪器）→以本样本重建基线，下次步进重新测得
      const tracker: ProgressSpeedTracker = new ProgressSpeedTracker();
      expect(tracker.push(40, 0, 1000)).assertEqual(0);
      expect(tracker.push(50, 1000, 1000)).assertEqual(100);
      expect(tracker.push(20, 2000, 1000)).assertEqual(0);
      expect(tracker.push(25, 3000, 1000)).assertEqual(50);
    });

    it('progressSpeedTracker_zeroTotalAndSameMsStep', 0, () => {
      // 总字节 0（未知）→不呈现估造速度
      const zero: ProgressSpeedTracker = new ProgressSpeedTracker();
      expect(zero.push(0, 0, 0)).assertEqual(0);
      expect(zero.push(50, 1000, 0)).assertEqual(0);
      // 同一毫秒内连到的步进并入下一拍测量：读数不变、计时点不前移
      const same: ProgressSpeedTracker = new ProgressSpeedTracker();
      expect(same.push(0, 1000, 1000)).assertEqual(0);
      expect(same.push(10, 2000, 1000)).assertEqual(100);
      expect(same.push(15, 2000, 1000)).assertEqual(100);
      expect(same.push(20, 3000, 1000)).assertEqual(100);
    });

    it('batchViewModel_speedHoldsBetweenProgressSteps', 0, async () => {
      // 快照在两次进度上报之间刷新（百分比未变）→速度沿用上次读数；终态归 0
      const vm: BatchViewModel = new BatchViewModel();
      const seed: BatchSessionSeed = { sessionId: 's1', fingerprint: 'fp-s1', alias: 's1' };
      const param: BatchNavParam = { sessions: [seed], totalBytes: 1000, startedAtMs: 0 };
      vm.init(param);
      vm.refresh(snapshotWith([outgoingView('s1', 0)], []));
      await sleepMs(10);
      vm.refresh(snapshotWith([outgoingView('s1', 50)], []));
      const measured: number = vm.rows[0].speedBps;
      expect(measured > 0).assertTrue();
      vm.refresh(snapshotWith([outgoingView('s1', 50)], []));
      vm.refresh(snapshotWith([outgoingView('s1', 50)], []));
      expect(vm.rows[0].speedBps).assertEqual(measured);
      const history: HistoryEntryRecord[] = [record('fp-s1', 'outgoing', 5000, 'completed')];
      vm.refresh(snapshotWith([], history));
      expect(vm.rows[0].state).assertEqual('completed');
      expect(vm.rows[0].speedBps).assertEqual(0);
    });

    it('batchActiveState_queuedVsSending', 0, () => {
      expect(batchActiveState('queued')).assertEqual('queued');
      expect(batchActiveState('preparing')).assertEqual('sending');
      expect(batchActiveState('transferring')).assertEqual('sending');
      expect(batchActiveState('paused')).assertEqual('sending');
    });

    it('batchSummaryFromRows_fourKinds', 0, () => {
      expect(batchSummaryFromRows([row('a', 'completed'), row('b', 'completed')]).outcome)
        .assertEqual(SendBatchOutcomeKind.ALL_SUCCEEDED);
      expect(batchSummaryFromRows([row('a', 'failed'), row('b', 'cancelled')]).outcome)
        .assertEqual(SendBatchOutcomeKind.ALL_FAILED);
      expect(batchSummaryFromRows([row('a', 'completed'), row('b', 'failed')]).outcome)
        .assertEqual(SendBatchOutcomeKind.PARTIALLY_SUCCEEDED);
      expect(batchSummaryFromRows([row('a', 'completed'), row('b', 'sending')]).outcome).assertNull();
    });

    it('latestTerminalRecord_filtersAndPicksLatest', 0, () => {
      const history: HistoryEntryRecord[] = [
        record('fp-a', 'outgoing', 1000, 'failed'),
        record('fp-a', 'outgoing', 5000, 'completed'),
        record('fp-a', 'incoming', 9000, 'completed'),
        record('fp-b', 'outgoing', 9000, 'failed'),
        record('fp-a', 'outgoing', 500, 'failed')
      ];
      const latest: HistoryEntryRecord | null = latestTerminalRecord(history, 'fp-a', 1000);
      expect(latest !== null).assertTrue();
      if (latest !== null) {
        expect(latest.finishedAtMs).assertEqual(5000);
        expect(latest.terminalState).assertEqual('completed');
      }
      expect(latestTerminalRecord(history, 'fp-a', 6000)).assertNull();
      expect(latestTerminalRecord(history, 'fp-none', 0)).assertNull();
    });
  });
}
