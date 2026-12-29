import { describe, it, expect } from '@ohos/hypium';
import { IncomingRequest, SavedFileSummary } from '../main/ets/policy/IncomingTransferHandler';
import { DeviceInfo, makeOwnDeviceInfo } from '../main/ets/core/discovery/DeviceInfo';
import { FileMetadata, makeFileMetadata } from '../main/ets/core/transfer/ProtocolMessages';
import { HistoryEntryRecord } from '../main/ets/core/history/HistoryPrune';
import { historyEntriesFromIncoming,
  historyEntriesFromIncomingFailure } from '../main/ets/runtime/HistoryRecorder';
import { historyEntriesFromOutbound } from '../main/ets/runtime/OutboundCoordinator';
import { OutboundSpec } from '../main/ets/core/transfer/OutboundQueue';
import { PinPromptPolicy } from '../main/ets/core/session/RetrySpec';

function makeRequest(): IncomingRequest {
  const sender: DeviceInfo = makeOwnDeviceInfo('fp-sender', 'SenderModel', false, 'SenderAlias', 53317);
  const files: FileMetadata[] = [
    makeFileMetadata('f1', 'a.txt', 10, 'text/plain', null, null),
    makeFileMetadata('f2', 'b.txt', 20, 'text/plain', null, null)
  ];
  const request: IncomingRequest = {
    sender: sender,
    remoteAddress: '192.168.1.2',
    files: files,
    submittedPin: 'pin-stub'
  };
  return request;
}

/**
 * 接收历史映射纯函数单测：成功逐 saved 文件一条 completed；失败/拒绝/取消
 * 逐 request.files 一条，终态由 reason 判别（cancelled/declined/decision_timeout）。
 */
export default function historyRecorderTest() {
  describe('HistoryRecorderTest', () => {
    it('historyEntriesFromIncoming_mapsEachSavedFile', 0, () => {
      const request: IncomingRequest = makeRequest();
      const saved: SavedFileSummary[] = [
        { fileId: 'f1', fileName: 'a.txt', finalPath: '/dl/a.txt', size: 10, sha256Hex: 'aa' },
        { fileId: 'f2', fileName: 'b-renamed.txt', finalPath: '/dl/b-renamed.txt', size: 20, sha256Hex: 'bb' }
      ];
      const records: HistoryEntryRecord[] = historyEntriesFromIncoming(request, saved, 5000);
      expect(records.length).assertEqual(2);
      expect(records[0].direction).assertEqual('incoming');
      expect(records[0].peerFingerprint).assertEqual('fp-sender');
      expect(records[0].peerAlias).assertEqual('SenderAlias');
      // 终名/落盘大小取 SavedFileSummary（冲突重命名后终名）
      expect(records[0].fileName).assertEqual('a.txt');
      expect(records[0].size).assertEqual(10);
      expect(records[0].finishedAtMs).assertEqual(5000);
      expect(records[0].terminalState).assertEqual('completed');
      expect(records[0].reason).assertEqual('');
      expect(records[1].fileName).assertEqual('b-renamed.txt');
      expect(records[1].size).assertEqual(20);
      expect(records[1].terminalState).assertEqual('completed');
      expect(records[1].peerFingerprint).assertEqual('fp-sender');
      // fileId 透传（完成页徽章对位键）
      expect(records[0].fileId).assertEqual('f1');
      expect(records[1].fileId).assertEqual('f2');
    });

    it('historyEntriesFromIncomingFailure_failedReasonPassthrough', 0, () => {
      const request: IncomingRequest = makeRequest();
      const records: HistoryEntryRecord[] = historyEntriesFromIncomingFailure(request, 'sha256_mismatch', 7000);
      // 文件名取 request.files 逐项（非 saved）
      expect(records.length).assertEqual(2);
      expect(records[0].direction).assertEqual('incoming');
      expect(records[0].peerFingerprint).assertEqual('fp-sender');
      expect(records[0].peerAlias).assertEqual('SenderAlias');
      expect(records[0].fileName).assertEqual('a.txt');
      expect(records[0].size).assertEqual(10);
      expect(records[0].finishedAtMs).assertEqual(7000);
      expect(records[0].terminalState).assertEqual('failed');
      expect(records[0].reason).assertEqual('sha256_mismatch');
      expect(records[1].fileName).assertEqual('b.txt');
      expect(records[1].terminalState).assertEqual('failed');
      expect(records[1].reason).assertEqual('sha256_mismatch');
    });

    it('historyEntries_sourcePathIncoming', 0, () => {
      const request: IncomingRequest = makeRequest();
      const saved: SavedFileSummary[] = [
        { fileId: 'f1', fileName: 'a.txt', finalPath: '/dl/a.txt', size: 10, sha256Hex: 'aa' },
        { fileId: 'f2', fileName: 'b-renamed.txt', finalPath: '/dl/b-renamed.txt', size: 20, sha256Hex: 'bb' }
      ];
      const records: HistoryEntryRecord[] = historyEntriesFromIncoming(request, saved, 5000);
      // 收向源路径=落盘终路径；fileType 按 fileId 对位 request.files
      expect(records[0].sourcePath).assertEqual('/dl/a.txt');
      expect(records[0].fileType).assertEqual('text/plain');
      expect(records[1].sourcePath).assertEqual('/dl/b-renamed.txt');
      expect(records[1].fileType).assertEqual('text/plain');
      // fileId 不在 request.files→fileType '' 兜底（源路径仍在位）
      const orphan: SavedFileSummary[] = [
        { fileId: 'f-unknown', fileName: 'c.txt', finalPath: '/dl/c.txt', size: 5, sha256Hex: 'cc' }
      ];
      const orphanRecords: HistoryEntryRecord[] = historyEntriesFromIncoming(request, orphan, 6000);
      expect(orphanRecords[0].sourcePath).assertEqual('/dl/c.txt');
      expect(orphanRecords[0].fileType).assertEqual('');
      // 失败路径：fileType 同源 request.files + sourcePath ''（未落盘不可得）
      const failed: HistoryEntryRecord[] = historyEntriesFromIncomingFailure(request, 'sha256_mismatch', 7000);
      expect(failed[0].fileType).assertEqual('text/plain');
      expect(failed[0].sourcePath).assertEqual('');
      expect(failed[1].fileType).assertEqual('text/plain');
      expect(failed[1].sourcePath).assertEqual('');
    });

    it('historyEntries_sourcePathOutbound', 0, () => {
      const spec: OutboundSpec = {
        targetFingerprint: 'fp-target',
        targetAlias: 'TargetAlias',
        targetAddress: '192.168.1.4',
        targetPort: 53317,
        files: [
          makeFileMetadata('f1', 'a.txt', 10, 'text/plain', null, null),
          makeFileMetadata('f2', 'b.png', 20, 'image/png', null, null)
        ],
        pinPromptPolicy: PinPromptPolicy.PROMPT
      };
      const sources: Record<string, string> = { 'f1': '/sandbox/a.txt' };
      const records: HistoryEntryRecord[] = historyEntriesFromOutbound(spec, spec.files,
        'failed', 'connection_lost', 9000, sources);
      // 发向源路径=fileSources[fileId]；缺映射键→''；fileType 透传 FileMetadata
      expect(records[0].sourcePath).assertEqual('/sandbox/a.txt');
      expect(records[0].fileType).assertEqual('text/plain');
      expect(records[1].sourcePath).assertEqual('');
      expect(records[1].fileType).assertEqual('image/png');
      expect(records[0].terminalState).assertEqual('failed');
      expect(records[0].reason).assertEqual('connection_lost');
    });

    it('historyEntriesFromIncomingFailure_cancelledAndDeclined', 0, () => {
      const request: IncomingRequest = makeRequest();
      // 取消路径
      const cancelled: HistoryEntryRecord[] = historyEntriesFromIncomingFailure(request, 'cancelled', 8000);
      expect(cancelled.length).assertEqual(2);
      expect(cancelled[0].terminalState).assertEqual('cancelled');
      expect(cancelled[0].fileName).assertEqual('a.txt');
      // 拒绝路径（用户拒绝）
      const declined: HistoryEntryRecord[] = historyEntriesFromIncomingFailure(request, 'declined', 9000);
      expect(declined[0].terminalState).assertEqual('declined');
      expect(declined[0].reason).assertEqual('declined');
      // 决策超时路径
      const timedOut: HistoryEntryRecord[] = historyEntriesFromIncomingFailure(request, 'decision_timeout', 9500);
      expect(timedOut[0].terminalState).assertEqual('declined');
      expect(timedOut[0].reason).assertEqual('decision_timeout');
    });
  });
}
