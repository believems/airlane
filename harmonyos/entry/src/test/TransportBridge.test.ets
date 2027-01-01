import { describe, it, expect } from '@ohos/hypium';
import { TransportBridge, TransportEvent, TransportRequestEvent, TransportUploadSettledEvent,
  TransportOutboundOutcomeEvent, TransportExchangeSpec, TransportSessionFile } from '../main/ets/netstack/TransportBridge';
import { FakeTransportBridge } from '../main/ets/netstack/FakeTransportBridge';

/**
 * 桥契约接口形态与 fake 行为用例：事件九类字段完备性（联合类型判别＋
 * 全字段值传播）、控制面方法参数透传（调用记录断言面）、fake 事件注入
 * 与缓存分发行为。
 */
export default function transportBridgeTest() {
  describe('transportBridgeTest', () => {
    it('logEvent_fieldsComplete', 0, () => {
      const fake: FakeTransportBridge = new FakeTransportBridge();
      const seen: TransportEvent[] = [];
      fake.onEvent((event: TransportEvent): void => { seen.push(event); });
      fake.emit({ kind: 'log', line: 'conn#1 接入' });
      expect(seen.length).assertEqual(1);
      const first: TransportEvent = seen[0];
      expect(first.kind).assertEqual('log');
      if (first.kind === 'log') {
        expect(first.line).assertEqual('conn#1 接入');
      }
    });

    it('requestEvent_fieldsComplete', 0, () => {
      const fake: FakeTransportBridge = new FakeTransportBridge();
      const seen: TransportEvent[] = [];
      fake.onEvent((event: TransportEvent): void => { seen.push(event); });
      fake.emit({
        kind: 'request', reqId: 7, method: 'POST',
        path: '/api/localsend/v2/prepare-upload?pin=1234', submittedPin: '1234',
        bodyText: '{"alias":"对端"}', bodyTextFile: '', bodyTruncated: false,
        remoteAddress: '192.168.1.9'
      });
      const first: TransportEvent = seen[0];
      expect(first.kind).assertEqual('request');
      if (first.kind === 'request') {
        expect(first.reqId).assertEqual(7);
        expect(first.method).assertEqual('POST');
        expect(first.path).assertEqual('/api/localsend/v2/prepare-upload?pin=1234');
        expect(first.submittedPin).assertEqual('1234');
        expect(first.bodyText).assertEqual('{"alias":"对端"}');
        expect(first.bodyTextFile).assertEqual('');
        expect(first.bodyTruncated).assertEqual(false);
        expect(first.remoteAddress).assertEqual('192.168.1.9');
      }
    });

    it('requestEvent_bodyTruncatedForm', 0, () => {
      const fake: FakeTransportBridge = new FakeTransportBridge();
      const seen: TransportRequestEvent[] = [];
      fake.onEvent((event: TransportEvent): void => {
        if (event.kind === 'request') {
          seen.push(event);
        }
      });
      fake.emit({
        kind: 'request', reqId: 8, method: 'POST', path: '/register', submittedPin: '',
        bodyText: '', bodyTextFile: '/staging/req-8.body', bodyTruncated: true,
        remoteAddress: '10.0.0.2'
      });
      expect(seen[0].bodyTextFile).assertEqual('/staging/req-8.body');
      expect(seen[0].bodyTruncated).assertEqual(true);
    });

    it('uploadProgressEvent_fieldsComplete', 0, () => {
      const fake: FakeTransportBridge = new FakeTransportBridge();
      const seen: TransportEvent[] = [];
      fake.onEvent((event: TransportEvent): void => { seen.push(event); });
      fake.emit({ kind: 'uploadProgress', sessionId: 's1', fileId: 'f1', percent: 55 });
      const first: TransportEvent = seen[0];
      expect(first.kind).assertEqual('uploadProgress');
      if (first.kind === 'uploadProgress') {
        expect(first.sessionId).assertEqual('s1');
        expect(first.fileId).assertEqual('f1');
        expect(first.percent).assertEqual(55);
      }
    });

    it('uploadSettledEvent_fieldsComplete', 0, () => {
      const fake: FakeTransportBridge = new FakeTransportBridge();
      const seen: TransportUploadSettledEvent[] = [];
      fake.onEvent((event: TransportEvent): void => {
        if (event.kind === 'uploadSettled') {
          seen.push(event);
        }
      });
      fake.emit({
        kind: 'uploadSettled', sessionId: 's1', fileId: 'f1', outcome: 'completed',
        statusCode: 204, reason: '', finalPath: '/staging/a.txt', size: 1024,
        sha256Hex: 'ab12', sha256Matched: true, renamed: true
      });
      const first: TransportUploadSettledEvent = seen[0];
      expect(first.outcome).assertEqual('completed');
      expect(first.statusCode).assertEqual(204);
      expect(first.reason).assertEqual('');
      expect(first.finalPath).assertEqual('/staging/a.txt');
      expect(first.size).assertEqual(1024);
      expect(first.sha256Hex).assertEqual('ab12');
      expect(first.sha256Matched).assertEqual(true);
      expect(first.renamed).assertEqual(true);
    });

    it('uploadSettledEvent_errorReasonFamily', 0, () => {
      const fake: FakeTransportBridge = new FakeTransportBridge();
      const seen: TransportUploadSettledEvent[] = [];
      fake.onEvent((event: TransportEvent): void => {
        if (event.kind === 'uploadSettled') {
          seen.push(event);
        }
      });
      fake.emit({
        kind: 'uploadSettled', sessionId: 's2', fileId: 'f2', outcome: 'error',
        statusCode: 500, reason: 'upload_stalled', finalPath: '', size: 0,
        sha256Hex: '', sha256Matched: false, renamed: false
      });
      expect(seen[0].outcome).assertEqual('error');
      expect(seen[0].reason).assertEqual('upload_stalled');
      expect(seen[0].statusCode).assertEqual(500);
    });

    it('sessionIdleTimeoutEvent_fieldsComplete', 0, () => {
      const fake: FakeTransportBridge = new FakeTransportBridge();
      const seen: TransportEvent[] = [];
      fake.onEvent((event: TransportEvent): void => { seen.push(event); });
      fake.emit({ kind: 'sessionIdleTimeout', sessionId: 's3' });
      const first: TransportEvent = seen[0];
      expect(first.kind).assertEqual('sessionIdleTimeout');
      if (first.kind === 'sessionIdleTimeout') {
        expect(first.sessionId).assertEqual('s3');
      }
    });

    it('decisionTimeoutEvent_fieldsComplete', 0, () => {
      const fake: FakeTransportBridge = new FakeTransportBridge();
      const seen: TransportEvent[] = [];
      fake.onEvent((event: TransportEvent): void => { seen.push(event); });
      fake.emit({ kind: 'decisionTimeout', sessionId: 's4', reqId: 12 });
      const first: TransportEvent = seen[0];
      expect(first.kind).assertEqual('decisionTimeout');
      if (first.kind === 'decisionTimeout') {
        expect(first.sessionId).assertEqual('s4');
        expect(first.reqId).assertEqual(12);
      }
    });

    it('outboundOutcomeEvent_fieldsComplete', 0, () => {
      const fake: FakeTransportBridge = new FakeTransportBridge();
      const seen: TransportOutboundOutcomeEvent[] = [];
      fake.onEvent((event: TransportEvent): void => {
        if (event.kind === 'outboundOutcome') {
          seen.push(event);
        }
      });
      fake.emit({
        kind: 'outboundOutcome', reqId: 21, ok: true, statusCode: 200,
        responseText: 'HTTP/1.1 200 OK', bodyText: '{"sessionId":"x"}', errorText: '',
        timedOut: false, fingerprintHex: 'aa55', fingerprintMatches: true
      });
      const first: TransportOutboundOutcomeEvent = seen[0];
      expect(first.reqId).assertEqual(21);
      expect(first.ok).assertEqual(true);
      expect(first.statusCode).assertEqual(200);
      expect(first.responseText).assertEqual('HTTP/1.1 200 OK');
      expect(first.bodyText).assertEqual('{"sessionId":"x"}');
      expect(first.errorText).assertEqual('');
      expect(first.timedOut).assertEqual(false);
      expect(first.fingerprintHex).assertEqual('aa55');
      expect(first.fingerprintMatches).assertEqual(true);
    });

    it('exchangeFlowCreditEvent_fieldsComplete', 0, () => {
      const fake: FakeTransportBridge = new FakeTransportBridge();
      const seen: TransportEvent[] = [];
      fake.onEvent((event: TransportEvent): void => { seen.push(event); });
      fake.emit({ kind: 'exchangeFlowCredit', reqId: 31 });
      const first: TransportEvent = seen[0];
      expect(first.kind).assertEqual('exchangeFlowCredit');
      if (first.kind === 'exchangeFlowCredit') {
        expect(first.reqId).assertEqual(31);
      }
    });

    it('outboundProgressEvent_fieldsComplete', 0, () => {
      const fake: FakeTransportBridge = new FakeTransportBridge();
      const seen: TransportEvent[] = [];
      fake.onEvent((event: TransportEvent): void => { seen.push(event); });
      fake.emit({ kind: 'outboundProgress', reqId: 4294967297, percent: 43, bytes: 262144, size: 614400 });
      const first: TransportEvent = seen[0];
      expect(first.kind).assertEqual('outboundProgress');
      if (first.kind === 'outboundProgress') {
        expect(first.reqId).assertEqual(4294967297);
        expect(first.percent).assertEqual(43);
        expect(first.bytes).assertEqual(262144);
        expect(first.size).assertEqual(614400);
      }
    });

    it('serverFatalEvent_fieldsComplete', 0, () => {
      const fake: FakeTransportBridge = new FakeTransportBridge();
      const seen: TransportEvent[] = [];
      fake.onEvent((event: TransportEvent): void => { seen.push(event); });
      fake.emit({ kind: 'serverFatal', errorText: 'acceptor 判死: errno 9' });
      const first: TransportEvent = seen[0];
      expect(first.kind).assertEqual('serverFatal');
      if (first.kind === 'serverFatal') {
        expect(first.errorText).assertEqual('acceptor 判死: errno 9');
      }
    });

    it('startServer_configPassthroughAndResolve', 0, (done: () => void) => {
      const fake: FakeTransportBridge = new FakeTransportBridge();
      fake.startServer({ certPem: 'CERT', keyPem: 'KEY', port: 53317 }).then((): void => {
        expect(fake.calls.length).assertEqual(1);
        expect(fake.calls[0].method).assertEqual('startServer');
        if (fake.calls[0].method === 'startServer') {
          expect(fake.calls[0].config.certPem).assertEqual('CERT');
          expect(fake.calls[0].config.keyPem).assertEqual('KEY');
          expect(fake.calls[0].config.port).assertEqual(53317);
        }
        done();
      });
    });

    it('startServer_errorInjectionRejects', 0, (done: () => void) => {
      const fake: FakeTransportBridge = new FakeTransportBridge();
      fake.startServerError = new Error('listen 失败');
      fake.startServer({ certPem: 'CERT', keyPem: 'KEY', port: 53317 }).catch((err: Error): void => {
        expect(err.message).assertEqual('listen 失败');
        done();
      });
    });

    it('respondControl_argsPassthrough', 0, () => {
      const fake: FakeTransportBridge = new FakeTransportBridge();
      fake.respondControl(42, 200, 'application/json', '{"sessionId":"s"}');
      expect(fake.calls.length).assertEqual(1);
      if (fake.calls[0].method === 'respondControl') {
        expect(fake.calls[0].reqId).assertEqual(42);
        expect(fake.calls[0].statusCode).assertEqual(200);
        expect(fake.calls[0].contentType).assertEqual('application/json');
        expect(fake.calls[0].body).assertEqual('{"sessionId":"s"}');
      }
    });

    it('registerSession_filesAndStagingDirPassthrough', 0, () => {
      const fake: FakeTransportBridge = new FakeTransportBridge();
      const files: TransportSessionFile[] = [{
        fileId: 'f1', fileName: 'a.txt', sha256: 'ab12', size: 10, token: 't1'
      }];
      fake.registerSession('s1', files, '/staging');
      if (fake.calls[0].method === 'registerSession') {
        expect(fake.calls[0].sessionId).assertEqual('s1');
        expect(fake.calls[0].stagingDir).assertEqual('/staging');
        expect(fake.calls[0].files.length).assertEqual(1);
        expect(fake.calls[0].files[0].fileId).assertEqual('f1');
        expect(fake.calls[0].files[0].fileName).assertEqual('a.txt');
        expect(fake.calls[0].files[0].sha256).assertEqual('ab12');
        expect(fake.calls[0].files[0].size).assertEqual(10);
        expect(fake.calls[0].files[0].token).assertEqual('t1');
      }
    });

    it('cancelAndUpdatePinGate_passthrough', 0, () => {
      const fake: FakeTransportBridge = new FakeTransportBridge();
      fake.cancelSession('s9');
      fake.updatePinGate(true);
      fake.setDebugLog(false);
      if (fake.calls[0].method === 'cancelSession') {
        expect(fake.calls[0].sessionId).assertEqual('s9');
      }
      if (fake.calls[1].method === 'updatePinGate') {
        expect(fake.calls[1].enabled).assertEqual(true);
      }
      if (fake.calls[2].method === 'setDebugLog') {
        expect(fake.calls[2].enabled).assertEqual(false);
      }
    });

    it('exchangeSpecs_passthrough', 0, () => {
      const fake: FakeTransportBridge = new FakeTransportBridge();
      const spec: TransportExchangeSpec = {
        address: '192.168.1.9', port: 53317, certPem: 'CERT', keyPem: 'KEY',
        expectedFingerprint: 'aa55', requestText: 'REGISTER', timeoutMs: 8000
      };
      fake.exchange(1, spec);
      fake.exchangeUpload(2, {
        address: '192.168.1.9', port: 53317, certPem: 'CERT', keyPem: 'KEY',
        expectedFingerprint: 'aa55', requestText: 'PREPARE', timeoutMs: 70000,
        headerText: 'POST /upload HTTP/1.1', sourcePath: '/files/a.txt', size: 100
      });
      fake.exchangeUploadChunked(3, {
        address: '192.168.1.9', port: 53317, certPem: 'CERT', keyPem: 'KEY',
        expectedFingerprint: 'aa55', requestText: 'PREPARE', timeoutMs: 70000,
        headerText: 'POST /upload HTTP/1.1', size: 100
      });
      if (fake.calls[0].method === 'exchange') {
        expect(fake.calls[0].reqId).assertEqual(1);
        expect(fake.calls[0].spec.address).assertEqual('192.168.1.9');
        expect(fake.calls[0].spec.timeoutMs).assertEqual(8000);
      }
      if (fake.calls[1].method === 'exchangeUpload') {
        expect(fake.calls[1].spec.sourcePath).assertEqual('/files/a.txt');
        expect(fake.calls[1].spec.size).assertEqual(100);
      }
      if (fake.calls[2].method === 'exchangeUploadChunked') {
        expect(fake.calls[2].spec.headerText).assertEqual('POST /upload HTTP/1.1');
        expect(fake.calls[2].spec.size).assertEqual(100);
      }
    });

    it('chunkProvide_returnTiers', 0, () => {
      const fake: FakeTransportBridge = new FakeTransportBridge();
      fake.chunkProvideAccepts = true;
      expect(fake.chunkProvide(5, new ArrayBuffer(8))).assertEqual(true);
      fake.chunkProvideAccepts = false;
      expect(fake.chunkProvide(6, new ArrayBuffer(8))).assertEqual(false);
      if (fake.calls[1].method === 'chunkProvide') {
        expect(fake.calls[1].reqId).assertEqual(6);
        expect(fake.calls[1].data.byteLength).assertEqual(8);
      }
    });

    it('cancelExchange_passthrough', 0, () => {
      const fake: FakeTransportBridge = new FakeTransportBridge();
      fake.cancelExchange(77);
      if (fake.calls[0].method === 'cancelExchange') {
        expect(fake.calls[0].reqId).assertEqual(77);
      }
    });

    it('discoveryPlaceholders_reject', 0, (done: () => void) => {
      const fake: FakeTransportBridge = new FakeTransportBridge();
      let rejected: number = 0;
      fake.discoveryAnnounce().catch((): void => {
        rejected += 1;
        if (rejected === 2) {
          done();
        }
      });
      fake.discoveryRecv().catch((): void => {
        rejected += 1;
        if (rejected === 2) {
          done();
        }
      });
    });

    it('callOrder_recordedSequentially', 0, () => {
      const fake: FakeTransportBridge = new FakeTransportBridge();
      fake.stopServer();
      fake.setDebugLog(true);
      fake.cancelSession('s1');
      expect(fake.calls.length).assertEqual(3);
      expect(fake.calls[0].method).assertEqual('stopServer');
      expect(fake.calls[1].method).assertEqual('setDebugLog');
      expect(fake.calls[2].method).assertEqual('cancelSession');
    });

    it('dispatchQueued_preservesOrder', 0, () => {
      const fake: FakeTransportBridge = new FakeTransportBridge();
      const seen: string[] = [];
      fake.onEvent((event: TransportEvent): void => { seen.push(event.kind); });
      fake.queue({ kind: 'log', line: 'a' });
      fake.queue({ kind: 'uploadProgress', sessionId: 's', fileId: 'f', percent: 5 });
      fake.queue({ kind: 'serverFatal', errorText: 'x' });
      expect(seen.length).assertEqual(0);
      fake.dispatchQueued();
      expect(seen.length).assertEqual(3);
      expect(seen[0]).assertEqual('log');
      expect(seen[1]).assertEqual('uploadProgress');
      expect(seen[2]).assertEqual('serverFatal');
      expect(fake.pendingEvents.length).assertEqual(0);
    });

    it('emitWithoutRegistration_noCrash', 0, () => {
      const fake: FakeTransportBridge = new FakeTransportBridge();
      fake.emit({ kind: 'log', line: 'orphan' });
      expect(fake.emittedEvents.length).assertEqual(1);
    });

    it('lateRegistration_receivesSubsequentEvents', 0, () => {
      const fake: FakeTransportBridge = new FakeTransportBridge();
      fake.emit({ kind: 'log', line: 'before' });
      const seen: string[] = [];
      fake.onEvent((event: TransportEvent): void => { seen.push(event.kind); });
      fake.emit({ kind: 'log', line: 'after' });
      expect(seen.length).assertEqual(1);
      expect(seen[0]).assertEqual('log');
    });
  });
}
