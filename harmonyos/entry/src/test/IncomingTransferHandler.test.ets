import { describe, it, expect } from '@ohos/hypium';
import { AcceptedFile, AuthorizationDecision, AuthorizationResult, IncomingRequest,
  IncomingTransferHandler, SavedFileSummary } from '../main/ets/policy/IncomingTransferHandler';
import { DeviceInfo, makeOwnDeviceInfo } from '../main/ets/core/discovery/DeviceInfo';
import { FileMetadata, makeFileMetadata } from '../main/ets/core/transfer/ProtocolMessages';

/**
 * 记录型测试桩：接口契约测试载体——六方法可构造可调用，调用轨迹入 calls；
 * authorize 桩返回 ACCEPT_PARTIAL 带 token 子集（部分接收语义可表达）。
 * 生产实现方=阶段 3 UI 装配。
 */
class RecordingHandler implements IncomingTransferHandler {
  calls: string[] = [];

  authorize(request: IncomingRequest): AuthorizationResult {
    this.calls.push('authorize');
    // 部分接收：3 文件中只接受前 2（token 子集）
    const accepted: AcceptedFile[] = [];
    for (let i = 0; i < 2 && i < request.files.length; i++) {
      const file: AcceptedFile = {
        fileId: request.files[i].id,
        token: `token-${request.files[i].id}`
      };
      accepted.push(file);
    }
    const result: AuthorizationResult = {
      decision: AuthorizationDecision.ACCEPT_PARTIAL,
      acceptedFiles: accepted
    };
    return result;
  }

  stagingPath(request: IncomingRequest, fileId: string): string {
    this.calls.push(`stagingPath:${fileId}`);
    return '/sandbox/staging';
  }

  onProgress(sessionId: string, fileId: string, progressPercent: number): void {
    this.calls.push(`onProgress:${sessionId}:${fileId}:${progressPercent}`);
  }

  onCompleted(sessionId: string, saved: SavedFileSummary[]): void {
    this.calls.push(`onCompleted:${sessionId}:${saved.length}`);
  }

  onFailed(sessionId: string, reason: string): void {
    this.calls.push(`onFailed:${sessionId}:${reason}`);
  }

  onCancelled(sessionId: string): void {
    this.calls.push(`onCancelled:${sessionId}`);
  }
}

/**
 * IncomingTransferHandler 接口契约测试：桩实现记录六方法调用全轨迹；
 * authorize 返回 ACCEPT_PARTIAL 带指定 token 子集——部分接收语义可表达。
 */
export default function incomingTransferHandlerTest() {
  describe('IncomingTransferHandlerTest', () => {
    it('sixMethodContract_recordingStub', 0, () => {
      const handler: RecordingHandler = new RecordingHandler();
      const sender: DeviceInfo = makeOwnDeviceInfo('fp-sender', 'SenderModel', false, 'Sender', 53317);
      const files: FileMetadata[] = [
        makeFileMetadata('f1', 'a.txt', 10, 'file', null, null),
        makeFileMetadata('f2', 'b.txt', 20, 'file', null, null),
        makeFileMetadata('f3', 'c.txt', 30, 'file', null, null)
      ];
      const request: IncomingRequest = {
        sender: sender,
        remoteAddress: '192.168.1.2',
        files: files,
        submittedPin: 'pin-stub'
      };
      // authorize：ACCEPT_PARTIAL + token 子集（2/3）
      const authorization: AuthorizationResult = handler.authorize(request);
      expect(authorization.decision).assertEqual(AuthorizationDecision.ACCEPT_PARTIAL);
      expect(authorization.acceptedFiles.length).assertEqual(2);
      expect(authorization.acceptedFiles[0].fileId).assertEqual('f1');
      expect(authorization.acceptedFiles[0].token).assertEqual('token-f1');
      expect(authorization.acceptedFiles[1].fileId).assertEqual('f2');
      expect(authorization.acceptedFiles[1].token).assertEqual('token-f2');
      // stagingPath：目录消费契约——返 staging 目录，fileName 由服务器消费方传入 Staging 编排拼接+冲突重命名
      expect(handler.stagingPath(request, 'f1')).assertEqual('/sandbox/staging');
      // 进度/完成/失败/取消回调全轨迹
      handler.onProgress('s-1', 'f1', 40);
      const saved: SavedFileSummary[] = [
        { fileId: 'f1', fileName: 'a.txt', finalPath: '/dl/a.txt', size: 10, sha256Hex: '00' },
        { fileId: 'f2', fileName: 'b.txt', finalPath: '/dl/b.txt', size: 20, sha256Hex: '11' }
      ];
      handler.onCompleted('s-1', saved);
      handler.onFailed('s-2', 'connection_lost');
      handler.onCancelled('s-3');
      expect(handler.calls.length).assertEqual(6);
      expect(handler.calls[0]).assertEqual('authorize');
      expect(handler.calls[1]).assertEqual('stagingPath:f1');
      expect(handler.calls[2]).assertEqual('onProgress:s-1:f1:40');
      expect(handler.calls[3]).assertEqual('onCompleted:s-1:2');
      expect(handler.calls[4]).assertEqual('onFailed:s-2:connection_lost');
      expect(handler.calls[5]).assertEqual('onCancelled:s-3');
    });
  });
}