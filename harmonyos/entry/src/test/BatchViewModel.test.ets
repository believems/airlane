import { describe, it, expect } from '@ohos/hypium';
import { progressSpeedBps, batchActiveState, batchSummaryFromRows, latestTerminalRecord,
  BatchRow } from '../main/ets/ui/viewmodel/BatchViewModel';
import { SendBatchOutcomeKind } from '../main/ets/core/transfer/OutboundQueue';
import { HistoryEntryRecord } from '../main/ets/core/history/HistoryPrune';

function row(sessionId: string, state: string): BatchRow {
  const r: BatchRow = {
    sessionId: sessionId, fingerprint: 'fp-' + sessionId, alias: sessionId,
    state: state, progress: 0, failureReason: '', speedBps: 0
  };
  return r;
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
