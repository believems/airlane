import { describe, it, expect } from '@ohos/hypium';
import { DeviceInfo, makeOwnDeviceInfo } from '../main/ets/core/discovery/DeviceInfo';
import { IdentitySource } from '../main/ets/core/identity/IdentitySource';
import { makeFileMetadata } from '../main/ets/core/transfer/ProtocolMessages';
import { OutboundSpec, OutboundResult } from '../main/ets/core/transfer/OutboundQueue';
import { PinPromptPolicy } from '../main/ets/core/session/RetrySpec';
import { ExchangeOutcome } from '../main/ets/core/transfer/ExchangeOutcome';
import { FakeTransportBridge, RecordedExchange, RecordedExchangeUpload,
  RecordedExchangeUploadChunked, RecordedChunkProvide, RecordedCancelExchange } from '../main/ets/netstack/FakeTransportBridge';
import { TransportOutboundOutcomeEvent } from '../main/ets/netstack/TransportBridge';
import { NativeOutboundClient, NativeOutboundDeps } from '../main/ets/netstack/NativeOutboundClient';

/**
 * NativeOutboundClient 用例（出站切换面）：出站事件自有监听（outcome 等待方
 * 路由/字段封送/无等待方落日志）、读源两档（fd 直读主档 spec.sourcePath/
 * 归一失败桥喂兜底/主档 open 失败重试兜底；fd 直读 outboundProgress 进度
 * 路由＋起止诊断日志）、桥喂反压接线（chunkProvide false 停推候
 * exchangeFlowCredit 续推/上界判停取消）、两档读失败与短读归
 * file_not_found、prepare 指纹失配即败/全端口不可达 connection_lost/PIN 路径
 * 拼装/204 短路/失败码族映射、cancelInFlight 远端会话权威、桥喂进度计量。
 * PIN 一律占位串。
 */

const IDENTITY: IdentitySource = { certPem: 'CERT-PEM', keyPem: 'KEY-PEM', fingerprintHex: 'aa11bb22' };
const REMOTE_FP: string = 'ff99887766554433';
// prepare-upload 200 授权回包（remote 会话权威＋files map 键=远端 fileId 值=token）
const GRANT_BODY: string = '{"sessionId":"remote-1","files":{"f1":"token-1"}}';

interface ProgressRecord {
  sessionId: string;
  fileId: string;
  percent: number;
}

interface SourceState {
  sourcePaths: Record<string, string>;
  sizes: Record<string, number>;
  readFailFileIds: string[];
  logs: string[];
  progress: ProgressRecord[];
}

interface OutboundHarness {
  fake: FakeTransportBridge;
  client: NativeOutboundClient;
  state: SourceState;
}

function ownInfoOf(): DeviceInfo {
  return makeOwnDeviceInfo('aa11bb22', 'HmosDev', false, '本机设备', 53317);
}

function makeHarness(pin: string | null): OutboundHarness {
  const fake: FakeTransportBridge = new FakeTransportBridge();
  const state: SourceState = {
    sourcePaths: {},
    sizes: {},
    readFailFileIds: [],
    logs: [],
    progress: []
  };
  const deps: NativeOutboundDeps = {
    bridge: fake,
    identity: IDENTITY,
    ownInfo: ownInfoOf,
    loadPin: (fingerprint: string): string | null => pin,
    resolveSource: (fileId: string): string | null => {
      const path: string | undefined = state.sourcePaths[fileId];
      return path !== undefined ? path : null;
    },
    readFileChunk: (fileId: string, offset: number, length: number): Promise<ArrayBuffer> => {
      if (state.readFailFileIds.indexOf(fileId) >= 0) {
        return Promise.reject(new Error('读源失败'));
      }
      const total: number = state.sizes[fileId] ?? 0;
      const available: number = Math.max(0, total - offset);
      const take: number = Math.min(length, available);
      return Promise.resolve(new ArrayBuffer(take));
    },
    log: (line: string): void => {
      state.logs.push(line);
    },
    onUploadProgress: (sessionId: string, fileId: string, percent: number): void => {
      state.progress.push({ sessionId: sessionId, fileId: fileId, percent: percent });
    },
    creditInactivityTimeoutMs: 80
  };
  const client: NativeOutboundClient = new NativeOutboundClient(deps);
  return { fake: fake, client: client, state: state };
}

function makeSpec(size: number): OutboundSpec {
  return {
    targetFingerprint: REMOTE_FP,
    targetAlias: '对端',
    targetAddress: '192.168.1.50',
    targetPort: 53317,
    files: [makeFileMetadata('f1', 'hello.bin', size, 'application/octet-stream', null, null)],
    pinPromptPolicy: PinPromptPolicy.FAIL_FAST
  };
}

function outcomeEvent(reqId: number, ok: boolean, statusCode: number, bodyText: string,
  errorText: string = '', fingerprintHex: string = '', fingerprintMatches: boolean = true,
  timedOut: boolean = false): TransportOutboundOutcomeEvent {
  return {
    kind: 'outboundOutcome',
    reqId: reqId,
    ok: ok,
    statusCode: statusCode,
    responseText: 'HTTP/1.1 ' + statusCode,
    bodyText: bodyText,
    errorText: errorText,
    timedOut: timedOut,
    fingerprintHex: fingerprintHex,
    fingerprintMatches: fingerprintMatches
  };
}

function exchangeCalls(fake: FakeTransportBridge): RecordedExchange[] {
  const out: RecordedExchange[] = [];
  for (const call of fake.calls) {
    if (call.method === 'exchange') {
      out.push(call);
    }
  }
  return out;
}

function chunkProvideCalls(fake: FakeTransportBridge): RecordedChunkProvide[] {
  const out: RecordedChunkProvide[] = [];
  for (const call of fake.calls) {
    if (call.method === 'chunkProvide') {
      out.push(call);
    }
  }
  return out;
}

function findCancelExchange(fake: FakeTransportBridge): RecordedCancelExchange | null {
  for (const call of fake.calls) {
    if (call.method === 'cancelExchange') {
      return call;
    }
  }
  return null;
}

function firstUploadCall(fake: FakeTransportBridge): RecordedExchangeUpload | null {
  for (const call of fake.calls) {
    if (call.method === 'exchangeUpload') {
      return call;
    }
  }
  return null;
}

function firstChunkedCall(fake: FakeTransportBridge): RecordedExchangeUploadChunked | null {
  for (const call of fake.calls) {
    if (call.method === 'exchangeUploadChunked') {
      return call;
    }
  }
  return null;
}

/** 微任务链冲刷（宏任务边界让全部 pending 微任务先行——emit→resolver→续链）。 */
async function flush(): Promise<void> {
  await new Promise<void>((resolve: () => void) => {
    setTimeout(resolve, 0);
  });
}

/** prepare/upload 响应收拢注入（ok=true——响应到达即传输层成功，状态码语义归 lane 判定）。 */
function settlePrepare(fake: FakeTransportBridge, status: number, body: string): void {
  const exchanges: RecordedExchange[] = exchangeCalls(fake);
  if (exchanges.length > 0) {
    fake.emit(outcomeEvent(exchanges[0].reqId, true, status, body));
  }
}

function settleUpload(fake: FakeTransportBridge, kind: string, status: number,
  errorText: string = ''): void {
  let reqId: number = -1;
  if (kind === 'exchangeUpload') {
    const upload: RecordedExchangeUpload | null = firstUploadCall(fake);
    reqId = upload !== null ? upload.reqId : -1;
  } else {
    const chunked: RecordedExchangeUploadChunked | null = firstChunkedCall(fake);
    reqId = chunked !== null ? chunked.reqId : -1;
  }
  if (reqId >= 0) {
    fake.emit(outcomeEvent(reqId, true, status, '', errorText));
  }
}

export default function nativeOutboundClientTest() {
  describe('NativeOutboundClientTest', () => {

    it('register_outcomeFieldsMappedAndSpecCarried', 0, async () => {
      const harness: OutboundHarness = makeHarness(null);
      const pending: Promise<ExchangeOutcome> = harness.client.register('192.168.1.50', 53317,
        ownInfoOf(), REMOTE_FP);
      const exchange: RecordedExchange = exchangeCalls(harness.fake)[0];
      expect(exchange.spec.address).assertEqual('192.168.1.50');
      expect(exchange.spec.port).assertEqual(53317);
      expect(exchange.spec.certPem).assertEqual('CERT-PEM');
      expect(exchange.spec.keyPem).assertEqual('KEY-PEM');
      expect(exchange.spec.expectedFingerprint).assertEqual(REMOTE_FP);
      expect(exchange.spec.requestText.indexOf('POST /api/localsend/v2/register')).assertEqual(0);
      expect(exchange.spec.requestText.indexOf('Content-Type: application/json') > 0).assertTrue();
      harness.fake.emit(outcomeEvent(exchange.reqId, false, 0, '', 'connection_lost', '', false, false));
      const outcome: ExchangeOutcome = await pending;
      expect(outcome.ok).assertFalse();
      expect(outcome.errorText).assertEqual('connection_lost');
      expect(outcome.timedOut).assertFalse();
      expect(outcome.fingerprintHex).assertEqual('');
      expect(outcome.fingerprintMatches).assertFalse();
    });

    it('fetchInfo_getRequestBuilt', 0, async () => {
      const harness: OutboundHarness = makeHarness(null);
      const pending: Promise<ExchangeOutcome> = harness.client.fetchInfo('192.168.1.50', 53318, REMOTE_FP);
      const exchange: RecordedExchange = exchangeCalls(harness.fake)[0];
      expect(exchange.spec.requestText.indexOf('GET /api/localsend/v2/info')).assertEqual(0);
      expect(exchange.spec.port).assertEqual(53318);
      harness.fake.emit(outcomeEvent(exchange.reqId, true, 200, '{"fingerprint":"ff99"}'));
      const outcome: ExchangeOutcome = await pending;
      expect(outcome.ok).assertTrue();
      expect(outcome.statusCode).assertEqual(200);
      expect(outcome.bodyText).assertEqual('{"fingerprint":"ff99"}');
    });

    it('outcome_unwaitedLoggedNoCrash', 0, () => {
      const harness: OutboundHarness = makeHarness(null);
      harness.fake.emit(outcomeEvent(9999, false, 0, '', 'exchange_busy'));
      const logged: string | undefined = harness.state.logs.find((line: string): boolean =>
        line.indexOf('outboundOutcome 无等待方') >= 0);
      expect(logged !== undefined).assertTrue();
    });

    it('start_fdDirectPath_specCarriesSourceAndSize', 0, async () => {
      const harness: OutboundHarness = makeHarness(null);
      harness.state.sourcePaths['f1'] = '/data/storage/sandbox/hello.bin';
      harness.state.sizes['f1'] = 2048;
      const pending: Promise<OutboundResult> = harness.client.start(makeSpec(2048), 's-1');
      settlePrepare(harness.fake, 200, GRANT_BODY);
      await flush();
      const upload: RecordedExchangeUpload | null = firstUploadCall(harness.fake);
      expect(upload !== null).assertTrue();
      if (upload !== null) {
        expect(upload.spec.sourcePath).assertEqual('/data/storage/sandbox/hello.bin');
        expect(upload.spec.size).assertEqual(2048);
        expect(upload.spec.headerText.indexOf('POST /api/localsend/v2/upload?sessionId=remote-1&fileId=f1&token=token-1')).assertEqual(0);
        expect(upload.spec.headerText.indexOf('Content-Length: 2048') > 0).assertTrue();
      }
      settleUpload(harness.fake, 'exchangeUpload', 204);
      const result: OutboundResult = await pending;
      expect(result.success).assertTrue();
      expect(result.failureCode).assertEqual('');
    });

    it('start_fdDirectProgress_routedToUploadProgressWithLogs', 0, async () => {
      const harness: OutboundHarness = makeHarness(null);
      harness.state.sourcePaths['f1'] = '/storage/Users/currentUser/Download/com.believems.hmos.airlane/big.bin';
      harness.state.sizes['f1'] = 1024;
      const pending: Promise<OutboundResult> = harness.client.start(makeSpec(1024), 's-fd');
      settlePrepare(harness.fake, 200, GRANT_BODY);
      await flush();
      const upload: RecordedExchangeUpload | null = firstUploadCall(harness.fake);
      expect(upload !== null).assertTrue();
      if (upload !== null) {
        // 底座逐整数百分点回投→本地会话/文件键驱动进度回调（超域钳 100）
        harness.fake.emit({ kind: 'outboundProgress', reqId: upload.reqId, percent: 43, bytes: 440, size: 1024 });
        harness.fake.emit({ kind: 'outboundProgress', reqId: upload.reqId, percent: 120, bytes: 1024, size: 1024 });
        // 未知 reqId（非本客户端在途 exchange）静默忽略
        harness.fake.emit({ kind: 'outboundProgress', reqId: upload.reqId + 1, percent: 50, bytes: 1, size: 2 });
        expect(harness.state.progress.length).assertEqual(2);
        expect(harness.state.progress[0].sessionId).assertEqual('s-fd');
        expect(harness.state.progress[0].fileId).assertEqual('f1');
        expect(harness.state.progress[0].percent).assertEqual(43);
        expect(harness.state.progress[1].percent).assertEqual(100);
        // 起止诊断日志：fileId/尺寸/档位（fd 直读＋源路径）/结果/状态
        const startLine: string | undefined = harness.state.logs.find((line: string): boolean =>
          line.indexOf('出站 upload 开始 f1 1024B fd 直读 /storage/Users/currentUser/Download/') === 0);
        expect(startLine !== undefined).assertTrue();
        settleUpload(harness.fake, 'exchangeUpload', 204);
        const result: OutboundResult = await pending;
        expect(result.success).assertTrue();
        const endLine: string | undefined = harness.state.logs.find((line: string): boolean =>
          line.indexOf('出站 upload 结束 f1 ok=true 状态 204 ') === 0);
        expect(endLine !== undefined).assertTrue();
        // 收口后路由表摘除：迟到进度件不再驱动回调
        harness.fake.emit({ kind: 'outboundProgress', reqId: upload.reqId, percent: 99, bytes: 900, size: 1024 });
        expect(harness.state.progress.length).assertEqual(2);
      }
    });

    it('start_fdReadFailed_mapsToFileNotFoundWithoutFallback', 0, async () => {
      const harness: OutboundHarness = makeHarness(null);
      harness.state.sourcePaths['f1'] = '/storage/Users/currentUser/Download/gone.bin';
      harness.state.sizes['f1'] = 512;
      const pending: Promise<OutboundResult> = harness.client.start(makeSpec(512), 's-rf');
      settlePrepare(harness.fake, 200, GRANT_BODY);
      await flush();
      const upload: RecordedExchangeUpload | null = firstUploadCall(harness.fake);
      expect(upload !== null).assertTrue();
      if (upload !== null) {
        // open 成功后读失败＝源不可读明确终态（file_not_found 不可重试），不落桥喂兜底
        harness.fake.emit(outcomeEvent(upload.reqId, false, 0, '', 'upload_source_read_failed: errno 13'));
      }
      const result: OutboundResult = await pending;
      expect(result.success).assertFalse();
      expect(result.failureCode).assertEqual('file_not_found');
      expect(harness.fake.callIndexOf('exchangeUploadChunked')).assertEqual(-1);
      const endLine: string | undefined = harness.state.logs.find((line: string): boolean =>
        line.indexOf('出站 upload 结束 f1 ok=false 状态 0 ') === 0 &&
        line.indexOf('upload_source_read_failed: errno 13') > 0);
      expect(endLine !== undefined).assertTrue();
    });

    it('start_fdShortRead_mapsToFileNotFound', 0, async () => {
      const harness: OutboundHarness = makeHarness(null);
      harness.state.sourcePaths['f1'] = '/data/storage/sandbox/short.bin';
      harness.state.sizes['f1'] = 512;
      const pending: Promise<OutboundResult> = harness.client.start(makeSpec(512), 's-sr');
      settlePrepare(harness.fake, 200, GRANT_BODY);
      await flush();
      const upload: RecordedExchangeUpload | null = firstUploadCall(harness.fake);
      expect(upload !== null).assertTrue();
      if (upload !== null) {
        harness.fake.emit(outcomeEvent(upload.reqId, false, 0, '', 'upload_source_short_read'));
      }
      const result: OutboundResult = await pending;
      expect(result.success).assertFalse();
      expect(result.failureCode).assertEqual('file_not_found');
      expect(harness.fake.callIndexOf('exchangeUploadChunked')).assertEqual(-1);
    });

    it('start_chunkedTier_startLogNamesBridgeFeed', 0, async () => {
      const harness: OutboundHarness = makeHarness(null);
      harness.state.sizes['f1'] = 2048;
      const pending: Promise<OutboundResult> = harness.client.start(makeSpec(2048), 's-br');
      settlePrepare(harness.fake, 200, GRANT_BODY);
      await flush();
      const startLine: string | undefined = harness.state.logs.find((line: string): boolean =>
        line === '出站 upload 开始 f1 2048B 桥喂');
      expect(startLine !== undefined).assertTrue();
      settleUpload(harness.fake, 'exchangeUploadChunked', 204);
      const result: OutboundResult = await pending;
      expect(result.success).assertTrue();
    });

    it('start_sourceUnresolvable_chunkedFallback', 0, async () => {
      const harness: OutboundHarness = makeHarness(null);
      harness.state.sizes['f1'] = 2048;
      const pending: Promise<OutboundResult> = harness.client.start(makeSpec(2048), 's-2');
      settlePrepare(harness.fake, 200, GRANT_BODY);
      await flush();
      expect(harness.fake.callIndexOf('exchangeUpload')).assertEqual(-1);
      const chunked: RecordedExchangeUploadChunked | null =
        firstChunkedCall(harness.fake);
      expect(chunked !== null).assertTrue();
      if (chunked !== null) {
        expect(chunked.spec.size).assertEqual(2048);
      }
      settleUpload(harness.fake, 'exchangeUploadChunked', 204);
      const result: OutboundResult = await pending;
      expect(result.success).assertTrue();
      // 桥喂逐块供块（1MiB 粒度→2048 单块）
      const provides: RecordedChunkProvide[] = chunkProvideCalls(harness.fake);
      expect(provides.length).assertEqual(1);
      expect(provides[0].data.byteLength).assertEqual(2048);
    });

    it('start_fdOpenFailed_fallsBackToChunked', 0, async () => {
      const harness: OutboundHarness = makeHarness(null);
      harness.state.sourcePaths['f1'] = '/storage/media/foreign.bin';
      harness.state.sizes['f1'] = 512;
      const pending: Promise<OutboundResult> = harness.client.start(makeSpec(512), 's-3');
      settlePrepare(harness.fake, 200, GRANT_BODY);
      await flush();
      const upload: RecordedExchangeUpload | null = firstUploadCall(harness.fake);
      expect(upload !== null).assertTrue();
      if (upload !== null) {
        harness.fake.emit(outcomeEvent(upload.reqId, false, 0, '', 'upload_source_open_failed: errno 13'));
      }
      await flush();
      const chunked: RecordedExchangeUploadChunked | null =
        firstChunkedCall(harness.fake);
      expect(chunked !== null).assertTrue();
      settleUpload(harness.fake, 'exchangeUploadChunked', 204);
      const result: OutboundResult = await pending;
      expect(result.success).assertTrue();
    });

    it('backpressure_windowFullWaitsForCreditThenResumes', 0, async () => {
      const harness: OutboundHarness = makeHarness(null);
      harness.state.sizes['f1'] = 2048;
      harness.fake.chunkProvideAccepts = false;
      const pending: Promise<OutboundResult> = harness.client.start(makeSpec(2048), 's-4');
      settlePrepare(harness.fake, 200, GRANT_BODY);
      await flush();
      // 供块被拒（信用窗满）→ 停推候 credit
      const chunked: RecordedExchangeUploadChunked | null =
        firstChunkedCall(harness.fake);
      expect(chunked !== null).assertTrue();
      await new Promise<void>((resolve: () => void) => {
        setTimeout(resolve, 20);
      });
      const stalled: RecordedChunkProvide[] = chunkProvideCalls(harness.fake);
      expect(stalled.length).assertEqual(1);
      // credit 到达＋受理恢复 → 续推完成
      harness.fake.chunkProvideAccepts = true;
      if (chunked !== null) {
        harness.fake.emit({ kind: 'exchangeFlowCredit', reqId: chunked.reqId });
      }
      await new Promise<void>((resolve: () => void) => {
        setTimeout(resolve, 20);
      });
      settleUpload(harness.fake, 'exchangeUploadChunked', 204);
      const result: OutboundResult = await pending;
      expect(result.success).assertTrue();
      const provides: RecordedChunkProvide[] = chunkProvideCalls(harness.fake);
      expect(provides.length).assertEqual(2);
      expect(provides[1].data.byteLength).assertEqual(2048);
    });

    it('backpressure_creditTimeoutCancelsExchange', 0, async () => {
      const harness: OutboundHarness = makeHarness(null);
      harness.state.sizes['f1'] = 2048;
      harness.fake.chunkProvideAccepts = false;
      const pending: Promise<OutboundResult> = harness.client.start(makeSpec(2048), 's-5');
      settlePrepare(harness.fake, 200, GRANT_BODY);
      await flush();
      // 信用窗持续满（无 credit）→ 上界判停取消收口
      await new Promise<void>((resolve: () => void) => {
        setTimeout(resolve, 200);
      });
      expect(findCancelExchange(harness.fake) !== null).assertTrue();
      const chunked: RecordedExchangeUploadChunked | null =
        firstChunkedCall(harness.fake);
      if (chunked !== null) {
        harness.fake.emit(outcomeEvent(chunked.reqId, false, 0, '', 'cancelled'));
      }
      const result: OutboundResult = await pending;
      expect(result.success).assertFalse();
      expect(result.failureCode).assertEqual('connection_lost');
    });

    it('chunked_readFailure_mapsFileNotFoundAndCancels', 0, async () => {
      const harness: OutboundHarness = makeHarness(null);
      harness.state.sizes['f1'] = 2048;
      harness.state.readFailFileIds.push('f1');
      const pending: Promise<OutboundResult> = harness.client.start(makeSpec(2048), 's-6');
      settlePrepare(harness.fake, 200, GRANT_BODY);
      await flush();
      const result: OutboundResult = await pending;
      expect(result.success).assertFalse();
      expect(result.failureCode).assertEqual('file_not_found');
      expect(findCancelExchange(harness.fake) !== null).assertTrue();
    });

    it('chunked_shortRead_mapsFileNotFound', 0, async () => {
      const harness: OutboundHarness = makeHarness(null);
      // 读源恒返空（EOF 短读）
      const pending: Promise<OutboundResult> = harness.client.start(makeSpec(2048), 's-7');
      settlePrepare(harness.fake, 200, GRANT_BODY);
      await flush();
      const result: OutboundResult = await pending;
      expect(result.success).assertFalse();
      expect(result.failureCode).assertEqual('file_not_found');
    });

    it('chunked_progressPercentMonotonic', 0, async () => {
      const harness: OutboundHarness = makeHarness(null);
      // 2.5MiB：1MiB 粒度三块（40%/80%/100%）
      harness.state.sizes['f1'] = 2621440;
      const pending: Promise<OutboundResult> = harness.client.start(makeSpec(2621440), 's-8');
      settlePrepare(harness.fake, 200, GRANT_BODY);
      await flush();
      settleUpload(harness.fake, 'exchangeUploadChunked', 204);
      const result: OutboundResult = await pending;
      expect(result.success).assertTrue();
      expect(harness.state.progress.length).assertEqual(3);
      expect(harness.state.progress[0].percent).assertEqual(40);
      expect(harness.state.progress[1].percent).assertEqual(80);
      expect(harness.state.progress[2].percent).assertEqual(100);
      expect(harness.state.progress[0].sessionId).assertEqual('s-8');
      expect(harness.state.progress[0].fileId).assertEqual('f1');
    });

    it('prepare_fingerprintMismatch_failsImmediatelyWithoutFallback', 0, async () => {
      const harness: OutboundHarness = makeHarness(null);
      harness.state.sourcePaths['f1'] = '/data/storage/sandbox/hello.bin';
      const pending: Promise<OutboundResult> = harness.client.start(makeSpec(2048), 's-9');
      const exchange: RecordedExchange = exchangeCalls(harness.fake)[0];
      harness.fake.emit(outcomeEvent(exchange.reqId, false, 0, '', 'fingerprint_mismatch',
        '000011112222', false));
      const result: OutboundResult = await pending;
      expect(result.success).assertFalse();
      expect(result.failureCode).assertEqual('fingerprint_mismatch');
      // E2 单档：失配即败不兜底下一端口（exchange 恰一次）
      expect(exchangeCalls(harness.fake).length).assertEqual(1);
    });

    it('prepare_allPortsUnreachable_connectionLost', 0, async () => {
      const harness: OutboundHarness = makeHarness(null);
      const pending: Promise<OutboundResult> = harness.client.start(makeSpec(2048), 's-10');
      const ports: number[] = [53317, 53318, 53319];
      for (const port of ports) {
        const exchanges: RecordedExchange[] = exchangeCalls(harness.fake);
        harness.fake.emit(outcomeEvent(exchanges[exchanges.length - 1].reqId, false, 0, '',
          'connect 失败: errno 111'));
        await flush();
      }
      const result: OutboundResult = await pending;
      expect(result.success).assertFalse();
      expect(result.failureCode).assertEqual('connection_lost');
      expect(exchangeCalls(harness.fake).length).assertEqual(3);
    });

    it('prepare_pinCarriedInPath', 0, async () => {
      const harness: OutboundHarness = makeHarness('pin-stub');
      const pending: Promise<OutboundResult> = harness.client.start(makeSpec(2048), 's-11');
      const exchange: RecordedExchange = exchangeCalls(harness.fake)[0];
      expect(exchange.spec.requestText.indexOf('POST /api/localsend/v2/prepare-upload?pin=pin-stub')).assertEqual(0);
      harness.fake.emit(outcomeEvent(exchange.reqId, true, 204, ''));
      const result: OutboundResult = await pending;
      expect(result.success).assertTrue();
    });

    it('prepare_204_shortCircuitSuccess', 0, async () => {
      const harness: OutboundHarness = makeHarness(null);
      const pending: Promise<OutboundResult> = harness.client.start(makeSpec(2048), 's-12');
      settlePrepare(harness.fake, 204, '');
      await flush();
      const result: OutboundResult = await pending;
      expect(result.success).assertTrue();
      expect(harness.fake.callIndexOf('exchangeUpload')).assertEqual(-1);
      expect(harness.fake.callIndexOf('exchangeUploadChunked')).assertEqual(-1);
    });

    it('prepare_401_unauthorizedLane', 0, async () => {
      const harness: OutboundHarness = makeHarness(null);
      const pending: Promise<OutboundResult> = harness.client.start(makeSpec(2048), 's-13');
      settlePrepare(harness.fake, 401, '');
      const result: OutboundResult = await pending;
      expect(result.success).assertFalse();
      expect(result.failureCode).assertEqual('unauthorized');
    });

    it('upload_403_declinedLane', 0, async () => {
      const harness: OutboundHarness = makeHarness(null);
      harness.state.sourcePaths['f1'] = '/data/storage/sandbox/hello.bin';
      const pending: Promise<OutboundResult> = harness.client.start(makeSpec(2048), 's-14');
      settlePrepare(harness.fake, 200, GRANT_BODY);
      await flush();
      settleUpload(harness.fake, 'exchangeUpload', 403);
      const result: OutboundResult = await pending;
      expect(result.success).assertFalse();
      expect(result.failureCode).assertEqual('declined');
    });

    it('upload_timeout_timesOutLane', 0, async () => {
      const harness: OutboundHarness = makeHarness(null);
      harness.state.sourcePaths['f1'] = '/data/storage/sandbox/hello.bin';
      const pending: Promise<OutboundResult> = harness.client.start(makeSpec(2048), 's-15');
      settlePrepare(harness.fake, 200, GRANT_BODY);
      await flush();
      const upload: RecordedExchangeUpload | null = firstUploadCall(harness.fake);
      expect(upload !== null).assertTrue();
      if (upload !== null) {
        harness.fake.emit(outcomeEvent(upload.reqId, false, 0, '', 'response_timeout', '', false, true));
      }
      const result: OutboundResult = await pending;
      expect(result.success).assertFalse();
      expect(result.failureCode).assertEqual('timeout');
    });

    it('cancelInFlight_usesRemoteSessionId', 0, async () => {
      const harness: OutboundHarness = makeHarness(null);
      harness.state.sourcePaths['f1'] = '/data/storage/sandbox/hello.bin';
      harness.state.sizes['f1'] = 2048;
      const pending: Promise<OutboundResult> = harness.client.start(makeSpec(2048), 's-16');
      settlePrepare(harness.fake, 200, GRANT_BODY);
      await flush();
      const cancelPending: Promise<void> = harness.client.cancelInFlight('s-16');
      await flush();
      const exchanges: RecordedExchange[] = exchangeCalls(harness.fake);
      const cancelExchange: RecordedExchange = exchanges[exchanges.length - 1];
      expect(cancelExchange.spec.requestText.indexOf('POST /api/localsend/v2/cancel?sessionId=remote-1')).assertEqual(0);
      harness.fake.emit(outcomeEvent(cancelExchange.reqId, true, 204, ''));
      await cancelPending;
      settleUpload(harness.fake, 'exchangeUpload', 204);
      const result: OutboundResult = await pending;
      expect(result.success).assertTrue();
    });
  });
}
