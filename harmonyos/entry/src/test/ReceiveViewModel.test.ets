import { describe, it, expect } from '@ohos/hypium';
import { basenameOf, renamedPairsFromSaved, incomingTerminalFromHistory,
  requestTotalBytes, receiveWaitExpired, RECEIVE_INIT_WAIT_MS, ReceiveViewModel } from '../main/ets/ui/viewmodel/ReceiveViewModel';
import { SavedFileSummary, IncomingRequest } from '../main/ets/policy/IncomingTransferHandler';
import { HistoryEntryRecord } from '../main/ets/core/history/HistoryPrune';
import { makeFileMetadata } from '../main/ets/core/transfer/ProtocolMessages';
import { AppSnapshot, TransferView, mergeSnapshot } from '../main/ets/runtime/Snapshot';
import { defaultSettings } from '../main/ets/store/SettingsStore';

function saved(fileName: string, finalPath: string): SavedFileSummary {
  const s: SavedFileSummary = {
    fileId: 'f1', fileName: fileName, finalPath: finalPath, size: 10, sha256Hex: ''
  };
  return s;
}

function incomingView(sessionId: string, percent: number): TransferView {
  const view: TransferView = {
    sessionId: sessionId, direction: 'incoming', peerAlias: 'a', peerFingerprint: 'fp',
    state: 'transferring', sessionProgress: percent, fileCount: 1, files: [], failureReason: ''
  };
  return view;
}

function snapshotWith(active: TransferView[]): AppSnapshot {
  return mergeSnapshot(1, [], active, null, [], defaultSettings(), '');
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

export default function receiveViewModelTest() {
  describe('receiveViewModelTest', () => {
    it('basenameOf_bothSeparators', 0, () => {
      expect(basenameOf('/data/storage/Download/AirLane/photo.jpg')).assertEqual('photo.jpg');
      expect(basenameOf('C:\\Users\\a\\b.txt')).assertEqual('b.txt');
      expect(basenameOf('plain.txt')).assertEqual('plain.txt');
    });

    it('renamedPairsFromSaved_minor5BasenameCompare', 0, () => {
      const list: SavedFileSummary[] = [
        saved('photo.jpg', '/data/Download/AirLane/photo (1).jpg'),
        saved('report.pdf', '/data/Download/AirLane/report.pdf')
      ];
      const pairs = renamedPairsFromSaved(list);
      expect(pairs.length).assertEqual(1);
      expect(pairs[0].original).assertEqual('photo.jpg');
      expect(pairs[0].final).assertEqual('photo (1).jpg');
      expect(renamedPairsFromSaved([saved('a.txt', '/x/a.txt')]).length).assertEqual(0);
    });

    it('incomingTerminalFromHistory_filtersAndPicksLatest', 0, () => {
      const history: HistoryEntryRecord[] = [
        record('fp-a', 'incoming', 1000, 'failed'),
        record('fp-a', 'incoming', 5000, 'completed'),
        record('fp-a', 'outgoing', 9000, 'completed'),
        record('fp-b', 'incoming', 9000, 'completed')
      ];
      const latest = incomingTerminalFromHistory(history, 'fp-a', 1000);
      expect(latest !== null).assertTrue();
      if (latest !== null) {
        expect(latest.finishedAtMs).assertEqual(5000);
        expect(latest.terminalState).assertEqual('completed');
      }
      expect(incomingTerminalFromHistory(history, 'fp-a', 6000)).assertNull();
    });

    it('requestTotalBytes_sumAndNull', 0, () => {
      const request: IncomingRequest = {
        sender: {
          alias: 'X', version: '2.2', deviceModel: 'M', deviceType: 'mobile',
          fingerprint: 'fp', port: 53317, protocol: 'https', download: false, announce: false
        },
        remoteAddress: '192.168.1.1',
        files: [makeFileMetadata('a', 'a.txt', 100, 'text/plain', null, null),
          makeFileMetadata('b', 'b.txt', 250, 'text/plain', null, null)],
        submittedPin: null
      };
      expect(requestTotalBytes(request)).assertEqual(350);
      expect(requestTotalBytes(null)).assertEqual(0);
    });

    it('receiveProgress_staleInit_autoRoutesDone', 0, () => {
      // init 后等待窗届满仍无活跃会话且无历史终态→过期态（死页兜底回退失败态）
      expect(receiveWaitExpired(1000, 1000 + RECEIVE_INIT_WAIT_MS, false, false)).assertTrue();
      expect(receiveWaitExpired(1000, 1000 + RECEIVE_INIT_WAIT_MS + 2000, false, false)).assertTrue();
      // 等待窗未届满→不判过期
      expect(receiveWaitExpired(1000, 1000 + RECEIVE_INIT_WAIT_MS - 1, false, false)).assertFalse();
      expect(receiveWaitExpired(1000, 1000, false, false)).assertFalse();
      // 活跃会话出现→不判过期（兜底计时取消语义）
      expect(receiveWaitExpired(1000, 999999, true, false)).assertFalse();
      // 历史终态匹配→不判过期（正常终态路由优先）
      expect(receiveWaitExpired(1000, 999999, false, true)).assertFalse();
      expect(receiveWaitExpired(1000, 999999, true, true)).assertFalse();
    });

    it('receiveWait_raceDeclinedHistoryMatches', 0, () => {
      // 竞态超时服务器侧已入史 declined（decision_timeout）：等待窗内历史终态可匹配
      const history: HistoryEntryRecord[] = [
        record('fp-a', 'incoming', 5000, 'declined')
      ];
      const matched = incomingTerminalFromHistory(history, 'fp-a', 1000);
      expect(matched !== null).assertTrue();
      if (matched !== null) {
        expect(matched.terminalState).assertEqual('declined');
      }
      // 终态匹配即不判过期（走正常终态路由而非死页兜底）
      expect(receiveWaitExpired(1000, 999999, false, matched !== null)).assertFalse();
    });

    it('receiveViewModel_speedHoldsBetweenProgressSteps', 0, async () => {
      // 快照在两次进度上报之间刷新（百分比未变）→速度沿用上次读数，不掉 0
      const request: IncomingRequest = {
        sender: {
          alias: 'X', version: '2.2', deviceModel: 'M', deviceType: 'mobile',
          fingerprint: 'fp', port: 53317, protocol: 'https', download: false, announce: false
        },
        remoteAddress: '192.168.1.1',
        files: [makeFileMetadata('a', 'a.bin', 1000, 'application/octet-stream', null, null)],
        submittedPin: null
      };
      const vm: ReceiveViewModel = new ReceiveViewModel();
      vm.init('s1', request);
      vm.refresh(snapshotWith([incomingView('s1', 0)]));
      await sleepMs(10);
      vm.refresh(snapshotWith([incomingView('s1', 50)]));
      const measured: number = vm.speedBps;
      expect(measured > 0).assertTrue();
      vm.refresh(snapshotWith([incomingView('s1', 50)]));
      vm.refresh(snapshotWith([incomingView('s1', 50)]));
      expect(vm.speedBps).assertEqual(measured);
      vm.dispose();
    });
  });
}
