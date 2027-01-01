import { describe, it, expect } from '@ohos/hypium';
import { DeviceInfo, makeOwnDeviceInfo } from '../main/ets/core/discovery/DeviceInfo';
import { PeerRegistry } from '../main/ets/core/discovery/PeerRegistry';
import { PrepareUploadRequest, makeFileMetadata, prepareUploadRequestToJson } from '../main/ets/core/transfer/ProtocolMessages';
import { SavedFileSummary, IncomingTransferHandler, IncomingRequest, AcceptedFile,
  AuthorizationDecision, AuthorizationResult } from '../main/ets/policy/IncomingTransferHandler';
import { TransportRequestEvent, TransportUploadSettledEvent } from '../main/ets/netstack/TransportBridge';
import { FakeTransportBridge, RecordedRespondControl, RecordedRegisterSession } from '../main/ets/netstack/FakeTransportBridge';
import { TransportGlue } from '../main/ets/netstack/TransportGlue';

/**
 * TransportGlue 粘合层用例：request 事件→五端点路由（info/register 双向＋
 * 指纹闸/prepare 判序 400/403/401/fileName 门卫/cancel 幂等/404）、
 * uploadSettled 终态映射（completed 全文件收口/422 sha_mismatch/400 oversize/
 * 500 reason 族/终态一次性）、uploadProgress 转发、idle/decision 超时终态、
 * serverFatal 钩、请求日志 PIN 脱敏、底座起停透传。出站事件（outboundOutcome/
 * exchangeFlowCredit）归 NativeOutboundClient 自有监听面（NativeOutboundClient.test）。
 */

interface ProgressRecord {
  sessionId: string;
  fileId: string;
  percent: number;
}

interface CompletedRecord {
  sessionId: string;
  saved: SavedFileSummary[];
}

interface FailedRecord {
  sessionId: string;
  reason: string;
}

class RecordingHandler implements IncomingTransferHandler {
  authorizeRequests: IncomingRequest[] = [];
  authorizeResult: AuthorizationResult = { decision: AuthorizationDecision.REJECT, acceptedFiles: [] };
  authorizeCalls: number = 0;
  stagingRoot: string = '/staging';
  progressCalls: ProgressRecord[] = [];
  completedCalls: CompletedRecord[] = [];
  failedCalls: FailedRecord[] = [];
  cancelledCalls: string[] = [];

  authorize(request: IncomingRequest): AuthorizationResult {
    this.authorizeCalls += 1;
    this.authorizeRequests.push(request);
    return this.authorizeResult;
  }

  stagingPath(request: IncomingRequest, fileId: string): string {
    return this.stagingRoot;
  }

  onProgress(sessionId: string, fileId: string, progressPercent: number): void {
    this.progressCalls.push({ sessionId: sessionId, fileId: fileId, percent: progressPercent });
  }

  onCompleted(sessionId: string, saved: SavedFileSummary[]): void {
    this.completedCalls.push({ sessionId: sessionId, saved: saved });
  }

  onFailed(sessionId: string, reason: string): void {
    this.failedCalls.push({ sessionId: sessionId, reason: reason });
  }

  onCancelled(sessionId: string): void {
    this.cancelledCalls.push(sessionId);
  }
}

interface GlueHooks {
  established: string[];
  declined: string[];
  registeredPeers: string[];
  logs: string[];
  fatal: string[];
}

function makeHooks(): GlueHooks {
  return { established: [], declined: [], registeredPeers: [], logs: [], fatal: [] };
}

function makeGlue(bridge: FakeTransportBridge, handler: RecordingHandler, registry: PeerRegistry,
  pinGate: ((submittedPin: string | null) => boolean) | null,
  resolver: ((sessionId: string, request: IncomingRequest) => Promise<AuthorizationResult | null>) | null,
  hooks: GlueHooks): TransportGlue {
  return new TransportGlue({
    bridge: bridge,
    handler: handler,
    registry: registry,
    fingerprintHex: 'aa11bb22cc33dd44',
    deviceModel: 'HmosDev',
    ownInfoPayload: (fingerprint: string, model: string, announce: boolean): string =>
      `{"fingerprint":"${fingerprint}","model":"${model}"}`,
    log: (line: string): void => {
      hooks.logs.push(line);
    },
    pinGate: pinGate,
    decisionResolver: resolver,
    onSessionEstablished: (sessionId: string, request: IncomingRequest): void => {
      hooks.established.push(sessionId);
    },
    onDeclined: (request: IncomingRequest, reason: string): void => {
      hooks.declined.push(reason);
    },
    onRegisterReceived: (info: DeviceInfo, remoteAddress: string): void => {
      hooks.registeredPeers.push(info.fingerprint);
    },
    onServerFatal: (errorText: string): void => {
      hooks.fatal.push(errorText);
    }
  });
}

function requestEvent(reqId: number, method: string, path: string, bodyText: string): TransportRequestEvent {
  return {
    kind: 'request',
    reqId: reqId,
    method: method,
    path: path,
    submittedPin: '',
    bodyText: bodyText,
    bodyTextFile: '',
    bodyTruncated: false,
    remoteAddress: '192.168.1.9'
  };
}

function settledEvent(sessionId: string, fileId: string, outcome: 'completed' | 'oversize' | 'error',
  statusCode: number, reason: string): TransportUploadSettledEvent {
  return {
    kind: 'uploadSettled',
    sessionId: sessionId,
    fileId: fileId,
    outcome: outcome,
    statusCode: statusCode,
    reason: reason,
    finalPath: '/staging/file.bin',
    size: 100,
    sha256Hex: 'ee11',
    sha256Matched: false,
    renamed: false
  };
}

function prepareBody(fingerprint: string, fileId: string, fileName: string, sha256: string,
  size: number): string {
  const request: PrepareUploadRequest = {
    info: makeOwnDeviceInfo(fingerprint, 'PM', false, 'peer', 53317),
    files: [makeFileMetadata(fileId, fileName, size, 'application/octet-stream', sha256, null)]
  };
  return prepareUploadRequestToJson(request);
}

function twoFileBody(): string {
  const request: PrepareUploadRequest = {
    info: makeOwnDeviceInfo('ff998877', 'PM', false, 'peer', 53317),
    files: [
      makeFileMetadata('f1', 'a.txt', 10, 'text/plain', 'aa', null),
      makeFileMetadata('f2', 'b.bin', 20, 'application/octet-stream', 'bb', null)
    ]
  };
  return prepareUploadRequestToJson(request);
}

/** 已建立单文件会话的 glue 装配（settled 用例共用的前置态）。 */
interface RecordSetup {
  fake: FakeTransportBridge;
  handler: RecordingHandler;
  sessionId: string;
}

function establishedGlue(): RecordSetup {
  const fake: FakeTransportBridge = new FakeTransportBridge();
  const handler: RecordingHandler = new RecordingHandler();
  handler.authorizeResult = acceptResult(['f1']);
  makeGlue(fake, handler, new PeerRegistry(null, 'own'), null, null, makeHooks());
  fake.emit(requestEvent(40, 'POST', '/api/localsend/v2/prepare-upload',
    prepareBody('ff998877', 'f1', 'hello.txt', 'aa', 10)));
  const register: RecordedRegisterSession | null = findRegister(fake);
  const sessionId: string = register !== null ? register.sessionId : '';
  return { fake: fake, handler: handler, sessionId: sessionId };
}

function acceptResult(fileIds: string[]): AuthorizationResult {
  const accepted: AcceptedFile[] = [];
  for (const fileId of fileIds) {
    accepted.push({ fileId: fileId, token: `tok-${fileId}` });
  }
  return { decision: AuthorizationDecision.ACCEPT, acceptedFiles: accepted };
}

function findRespond(fake: FakeTransportBridge, reqId: number): RecordedRespondControl | null {
  for (const call of fake.calls) {
    if (call.method === 'respondControl' && call.reqId === reqId) {
      return call;
    }
  }
  return null;
}

function findRegister(fake: FakeTransportBridge): RecordedRegisterSession | null {
  for (const call of fake.calls) {
    if (call.method === 'registerSession') {
      return call;
    }
  }
  return null;
}

function flush(): Promise<void> {
  return new Promise<void>((resolve: () => void) => {
    setTimeout(resolve, 0);
  });
}

export default function transportGlueTest() {
  describe('transportGlueTest', () => {

    // ── 五端点路由 ──────────────────────────────────────────────

    it('infoGet_responds200OwnPayload', 0, () => {
      const fake: FakeTransportBridge = new FakeTransportBridge();
      const handler: RecordingHandler = new RecordingHandler();
      const registry: PeerRegistry = new PeerRegistry(null, 'own');
      const hooks: GlueHooks = makeHooks();
      makeGlue(fake, handler, registry, null, null, hooks);
      fake.emit(requestEvent(1, 'GET', '/api/localsend/v2/info', ''));
      const respond: RecordedRespondControl | null = findRespond(fake, 1);
      expect(respond !== null).assertTrue();
      if (respond !== null) {
        expect(respond.statusCode).assertEqual(200);
        expect(respond.contentType).assertEqual('application/json');
        expect(respond.body.indexOf('aa11bb22cc33dd44') >= 0).assertTrue();
      }
    });

    it('infoWrongMethod_404', 0, () => {
      const fake: FakeTransportBridge = new FakeTransportBridge();
      makeGlue(fake, new RecordingHandler(), new PeerRegistry(null, 'own'), null, null, makeHooks());
      fake.emit(requestEvent(1, 'POST', '/api/localsend/v2/info', '{}'));
      const respond: RecordedRespondControl | null = findRespond(fake, 1);
      if (respond !== null) {
        expect(respond.statusCode).assertEqual(404);
      }
      expect(respond !== null).assertTrue();
    });

    it('unknownPath_404', 0, () => {
      const fake: FakeTransportBridge = new FakeTransportBridge();
      makeGlue(fake, new RecordingHandler(), new PeerRegistry(null, 'own'), null, null, makeHooks());
      fake.emit(requestEvent(2, 'GET', '/api/other', ''));
      const respond: RecordedRespondControl | null = findRespond(fake, 2);
      expect(respond !== null).assertTrue();
      if (respond !== null) {
        expect(respond.statusCode).assertEqual(404);
      }
    });

    it('registerValid_upsertsAndResponds200', 0, () => {
      const fake: FakeTransportBridge = new FakeTransportBridge();
      const registry: PeerRegistry = new PeerRegistry(null, 'own');
      const hooks: GlueHooks = makeHooks();
      makeGlue(fake, new RecordingHandler(), registry, null, null, hooks);
      const record: Record<string, Object> = {};
      record['alias'] = 'Alice';
      record['fingerprint'] = 'ff998877';
      record['port'] = 53317;
      const body: string = JSON.stringify(record);
      fake.emit(requestEvent(3, 'POST', '/api/localsend/v2/register', body));
      expect(hooks.registeredPeers.length).assertEqual(1);
      expect(hooks.registeredPeers[0]).assertEqual('ff998877');
      const respond: RecordedRespondControl | null = findRespond(fake, 3);
      expect(respond !== null).assertTrue();
      if (respond !== null) {
        expect(respond.statusCode).assertEqual(200);
        expect(respond.contentType).assertEqual('application/json');
      }
    });

    it('registerEmptyFingerprint_403FailClosed', 0, () => {
      const fake: FakeTransportBridge = new FakeTransportBridge();
      const hooks: GlueHooks = makeHooks();
      makeGlue(fake, new RecordingHandler(), new PeerRegistry(null, 'own'), null, null, hooks);
      const record: Record<string, Object> = {};
      record['alias'] = 'Alice';
      record['fingerprint'] = '';
      record['port'] = 53317;
      const body: string = JSON.stringify(record);
      fake.emit(requestEvent(4, 'POST', '/api/localsend/v2/register', body));
      expect(hooks.registeredPeers.length).assertEqual(0);
      const respond: RecordedRespondControl | null = findRespond(fake, 4);
      expect(respond !== null).assertTrue();
      if (respond !== null) {
        expect(respond.statusCode).assertEqual(403);
      }
    });

    it('registerInvalidJson_400', 0, () => {
      const fake: FakeTransportBridge = new FakeTransportBridge();
      makeGlue(fake, new RecordingHandler(), new PeerRegistry(null, 'own'), null, null, makeHooks());
      fake.emit(requestEvent(5, 'POST', '/api/localsend/v2/register', 'not-json'));
      const respond: RecordedRespondControl | null = findRespond(fake, 5);
      expect(respond !== null).assertTrue();
      if (respond !== null) {
        expect(respond.statusCode).assertEqual(400);
        expect(respond.contentType).assertEqual('text/plain; charset=utf-8');
      }
    });

    it('registerGateLogNamesAlias', 0, () => {
      const fake: FakeTransportBridge = new FakeTransportBridge();
      const hooks: GlueHooks = makeHooks();
      makeGlue(fake, new RecordingHandler(), new PeerRegistry(null, 'own'), null, null, hooks);
      const record: Record<string, Object> = {};
      record['alias'] = 'Alice';
      record['fingerprint'] = ' ';
      record['port'] = 53317;
      const body: string = JSON.stringify(record);
      fake.emit(requestEvent(6, 'POST', '/api/localsend/v2/register', body));
      const gateLine: string | undefined = hooks.logs.find((line: string): boolean =>
        line.indexOf('register 指纹闸拒 Alice') >= 0);
      expect(gateLine !== undefined).assertTrue();
    });

    // ── prepare-upload 判序矩阵 ─────────────────────────────────

    it('prepareImmediateAccept_registersSessionAndResponds200', 0, () => {
      const fake: FakeTransportBridge = new FakeTransportBridge();
      const handler: RecordingHandler = new RecordingHandler();
      handler.authorizeResult = acceptResult(['f1']);
      const hooks: GlueHooks = makeHooks();
      makeGlue(fake, handler, new PeerRegistry(null, 'own'), null, null, hooks);
      fake.emit(requestEvent(7, 'POST', '/api/localsend/v2/prepare-upload',
        prepareBody('ff998877', 'f1', 'hello.txt', 'aa', 10)));
      const register: RecordedRegisterSession | null = findRegister(fake);
      expect(register !== null).assertTrue();
      if (register !== null) {
        expect(register.files.length).assertEqual(1);
        expect(register.files[0].fileId).assertEqual('f1');
        expect(register.files[0].fileName).assertEqual('hello.txt');
        expect(register.files[0].sha256).assertEqual('aa');
        expect(register.files[0].size).assertEqual(10);
        expect(register.files[0].token).assertEqual('tok-f1');
        expect(register.stagingDir).assertEqual('/staging');
      }
      expect(hooks.established.length).assertEqual(1);
      const respond: RecordedRespondControl | null = findRespond(fake, 7);
      expect(respond !== null).assertTrue();
      if (respond !== null) {
        expect(respond.statusCode).assertEqual(200);
        expect(respond.contentType).assertEqual('application/json');
        expect(respond.body.indexOf('tok-f1') >= 0).assertTrue();
      }
    });

    it('prepareEmptyFingerprint_403BeforeAuthorize', 0, () => {
      const fake: FakeTransportBridge = new FakeTransportBridge();
      const handler: RecordingHandler = new RecordingHandler();
      makeGlue(fake, handler, new PeerRegistry(null, 'own'), null, null, makeHooks());
      fake.emit(requestEvent(8, 'POST', '/api/localsend/v2/prepare-upload',
        prepareBody('', 'f1', 'hello.txt', 'aa', 10)));
      expect(handler.authorizeCalls).assertEqual(0);
      const respond: RecordedRespondControl | null = findRespond(fake, 8);
      expect(respond !== null).assertTrue();
      if (respond !== null) {
        expect(respond.statusCode).assertEqual(403);
      }
    });

    it('prepareWrongPin_401', 0, () => {
      const fake: FakeTransportBridge = new FakeTransportBridge();
      const handler: RecordingHandler = new RecordingHandler();
      makeGlue(fake, handler, new PeerRegistry(null, 'own'),
        (submittedPin: string | null): boolean => false, null, makeHooks());
      fake.emit(requestEvent(9, 'POST', '/api/localsend/v2/prepare-upload?pin=4321',
        prepareBody('ff998877', 'f1', 'hello.txt', 'aa', 10)));
      const respond: RecordedRespondControl | null = findRespond(fake, 9);
      expect(respond !== null).assertTrue();
      if (respond !== null) {
        expect(respond.statusCode).assertEqual(401);
      }
    });

    it('prepareFingerprintGatePrecedesPinGate', 0, () => {
      const fake: FakeTransportBridge = new FakeTransportBridge();
      makeGlue(fake, new RecordingHandler(), new PeerRegistry(null, 'own'),
        (submittedPin: string | null): boolean => false, null, makeHooks());
      fake.emit(requestEvent(10, 'POST', '/api/localsend/v2/prepare-upload?pin=4321',
        prepareBody('', 'f1', 'hello.txt', 'aa', 10)));
      const respond: RecordedRespondControl | null = findRespond(fake, 10);
      expect(respond !== null).assertTrue();
      if (respond !== null) {
        expect(respond.statusCode).assertEqual(403);
      }
    });

    it('prepareParseFail_400', 0, () => {
      const fake: FakeTransportBridge = new FakeTransportBridge();
      const handler: RecordingHandler = new RecordingHandler();
      makeGlue(fake, handler, new PeerRegistry(null, 'own'), null, null, makeHooks());
      fake.emit(requestEvent(11, 'POST', '/api/localsend/v2/prepare-upload', 'broken'));
      expect(handler.authorizeCalls).assertEqual(0);
      const respond: RecordedRespondControl | null = findRespond(fake, 11);
      expect(respond !== null).assertTrue();
      if (respond !== null) {
        expect(respond.statusCode).assertEqual(400);
      }
    });

    it('prepareReject_403DeclinedHistory', 0, () => {
      const fake: FakeTransportBridge = new FakeTransportBridge();
      const handler: RecordingHandler = new RecordingHandler();
      handler.authorizeResult = { decision: AuthorizationDecision.REJECT, acceptedFiles: [] };
      const hooks: GlueHooks = makeHooks();
      makeGlue(fake, handler, new PeerRegistry(null, 'own'), null, null, hooks);
      fake.emit(requestEvent(12, 'POST', '/api/localsend/v2/prepare-upload',
        prepareBody('ff998877', 'f1', 'hello.txt', 'aa', 10)));
      expect(hooks.declined.length).assertEqual(1);
      expect(hooks.declined[0]).assertEqual('declined');
      expect(findRegister(fake) === null).assertTrue();
      const respond: RecordedRespondControl | null = findRespond(fake, 12);
      expect(respond !== null).assertTrue();
      if (respond !== null) {
        expect(respond.statusCode).assertEqual(403);
      }
    });

    it('prepareEmptyAcceptedSet_403NoDecline', 0, () => {
      const fake: FakeTransportBridge = new FakeTransportBridge();
      const handler: RecordingHandler = new RecordingHandler();
      handler.authorizeResult = { decision: AuthorizationDecision.ACCEPT, acceptedFiles: [] };
      const hooks: GlueHooks = makeHooks();
      makeGlue(fake, handler, new PeerRegistry(null, 'own'), null, null, hooks);
      fake.emit(requestEvent(13, 'POST', '/api/localsend/v2/prepare-upload',
        prepareBody('ff998877', 'f1', 'hello.txt', 'aa', 10)));
      expect(hooks.declined.length).assertEqual(0);
      const respond: RecordedRespondControl | null = findRespond(fake, 13);
      expect(respond !== null).assertTrue();
      if (respond !== null) {
        expect(respond.statusCode).assertEqual(403);
      }
    });

    it('prepareFileNameGuard_400NoRegisterNoSession', 0, () => {
      const fake: FakeTransportBridge = new FakeTransportBridge();
      const handler: RecordingHandler = new RecordingHandler();
      handler.authorizeResult = acceptResult(['f1']);
      const hooks: GlueHooks = makeHooks();
      makeGlue(fake, handler, new PeerRegistry(null, 'own'), null, null, hooks);
      fake.emit(requestEvent(14, 'POST', '/api/localsend/v2/prepare-upload',
        prepareBody('ff998877', 'f1', '../evil.txt', 'aa', 10)));
      expect(findRegister(fake) === null).assertTrue();
      expect(hooks.established.length).assertEqual(0);
      const respond: RecordedRespondControl | null = findRespond(fake, 14);
      expect(respond !== null).assertTrue();
      if (respond !== null) {
        expect(respond.statusCode).assertEqual(400);
      }
    });

    it('prepareFileNameGuard_dotNameRejected', 0, () => {
      const fake: FakeTransportBridge = new FakeTransportBridge();
      const handler: RecordingHandler = new RecordingHandler();
      handler.authorizeResult = acceptResult(['f1']);
      makeGlue(fake, handler, new PeerRegistry(null, 'own'), null, null, makeHooks());
      fake.emit(requestEvent(15, 'POST', '/api/localsend/v2/prepare-upload',
        prepareBody('ff998877', 'f1', '..', 'aa', 10)));
      const respond: RecordedRespondControl | null = findRespond(fake, 15);
      expect(respond !== null).assertTrue();
      if (respond !== null) {
        expect(respond.statusCode).assertEqual(400);
      }
    });

    it('preparePinAbsent_passesNullToGate', 0, () => {
      const fake: FakeTransportBridge = new FakeTransportBridge();
      const handler: RecordingHandler = new RecordingHandler();
      handler.authorizeResult = acceptResult(['f1']);
      let seenPin: string | null = 'unset';
      makeGlue(fake, handler, new PeerRegistry(null, 'own'),
        (submittedPin: string | null): boolean => {
          seenPin = submittedPin;
          return true;
        }, null, makeHooks());
      fake.emit(requestEvent(16, 'POST', '/api/localsend/v2/prepare-upload',
        prepareBody('ff998877', 'f1', 'hello.txt', 'aa', 10)));
      expect(seenPin === null).assertTrue();
    });

    it('preparePinValue_passedToGate', 0, () => {
      const fake: FakeTransportBridge = new FakeTransportBridge();
      const handler: RecordingHandler = new RecordingHandler();
      handler.authorizeResult = acceptResult(['f1']);
      let seenPin: string | null = null;
      makeGlue(fake, handler, new PeerRegistry(null, 'own'),
        (submittedPin: string | null): boolean => {
          seenPin = submittedPin;
          return true;
        }, null, makeHooks());
      const event: TransportRequestEvent = requestEvent(17, 'POST',
        '/api/localsend/v2/prepare-upload?pin=4321',
        prepareBody('ff998877', 'f1', 'hello.txt', 'aa', 10));
      event.submittedPin = '4321';
      fake.emit(event);
      expect(seenPin).assertEqual('4321');
    });

    it('prepareAuthorizeReceivesRequestFields', 0, () => {
      const fake: FakeTransportBridge = new FakeTransportBridge();
      const handler: RecordingHandler = new RecordingHandler();
      handler.authorizeResult = acceptResult(['f1']);
      makeGlue(fake, handler, new PeerRegistry(null, 'own'), null, null, makeHooks());
      fake.emit(requestEvent(18, 'POST', '/api/localsend/v2/prepare-upload',
        prepareBody('ff998877', 'f1', 'hello.txt', 'aa', 10)));
      expect(handler.authorizeCalls).assertEqual(1);
      expect(handler.authorizeRequests.length).assertEqual(1);
      const request: IncomingRequest = handler.authorizeRequests[0];
      expect(request.sender.fingerprint).assertEqual('ff998877');
      expect(request.remoteAddress).assertEqual('192.168.1.9');
      expect(request.files.length).assertEqual(1);
      expect(request.files[0].fileName).assertEqual('hello.txt');
    });

    it('prepareMultiFile_registerJoinsMetadataAndTokens', 0, () => {
      const fake: FakeTransportBridge = new FakeTransportBridge();
      const handler: RecordingHandler = new RecordingHandler();
      handler.authorizeResult = acceptResult(['f1', 'f2']);
      makeGlue(fake, handler, new PeerRegistry(null, 'own'), null, null, makeHooks());
      const body: string = twoFileBody();
      fake.emit(requestEvent(19, 'POST', '/api/localsend/v2/prepare-upload', body));
      const register: RecordedRegisterSession | null = findRegister(fake);
      expect(register !== null).assertTrue();
      if (register !== null) {
        expect(register.files.length).assertEqual(2);
        expect(register.files[0].fileId).assertEqual('f1');
        expect(register.files[0].fileName).assertEqual('a.txt');
        expect(register.files[0].token).assertEqual('tok-f1');
        expect(register.files[1].fileId).assertEqual('f2');
        expect(register.files[1].fileName).assertEqual('b.bin');
        expect(register.files[1].sha256).assertEqual('bb');
        expect(register.files[1].token).assertEqual('tok-f2');
      }
    });

    it('prepareRegistryUpserted', 0, () => {
      const fake: FakeTransportBridge = new FakeTransportBridge();
      const handler: RecordingHandler = new RecordingHandler();
      handler.authorizeResult = acceptResult(['f1']);
      const registry: PeerRegistry = new PeerRegistry(null, 'own');
      makeGlue(fake, handler, registry, null, null, makeHooks());
      fake.emit(requestEvent(20, 'POST', '/api/localsend/v2/prepare-upload',
        prepareBody('ff998877', 'f1', 'hello.txt', 'aa', 10)));
      expect(registry.size()).assertEqual(1);
    });

    // ── AWAIT 决策流 ────────────────────────────────────────────

    it('prepareAwaitResolver_acceptEstablishesSession', 0, async () => {
      const fake: FakeTransportBridge = new FakeTransportBridge();
      const handler: RecordingHandler = new RecordingHandler();
      handler.authorizeResult = { decision: AuthorizationDecision.AWAIT_DECISION, acceptedFiles: [] };
      const accept: AuthorizationResult = acceptResult(['f1']);
      const hooks: GlueHooks = makeHooks();
      makeGlue(fake, handler, new PeerRegistry(null, 'own'), null,
        (sessionId: string, request: IncomingRequest): Promise<AuthorizationResult | null> =>
          Promise.resolve(accept), hooks);
      fake.emit(requestEvent(21, 'POST', '/api/localsend/v2/prepare-upload',
        prepareBody('ff998877', 'f1', 'hello.txt', 'aa', 10)));
      await flush();
      await flush();
      expect(hooks.established.length).assertEqual(1);
      const respond: RecordedRespondControl | null = findRespond(fake, 21);
      expect(respond !== null).assertTrue();
      if (respond !== null) {
        expect(respond.statusCode).assertEqual(200);
      }
    });

    it('prepareResolverNullOutcome_403Declined', 0, async () => {
      const fake: FakeTransportBridge = new FakeTransportBridge();
      const handler: RecordingHandler = new RecordingHandler();
      handler.authorizeResult = { decision: AuthorizationDecision.AWAIT_DECISION, acceptedFiles: [] };
      const hooks: GlueHooks = makeHooks();
      makeGlue(fake, handler, new PeerRegistry(null, 'own'), null,
        (sessionId: string, request: IncomingRequest): Promise<AuthorizationResult | null> =>
          Promise.resolve(null), hooks);
      fake.emit(requestEvent(22, 'POST', '/api/localsend/v2/prepare-upload',
        prepareBody('ff998877', 'f1', 'hello.txt', 'aa', 10)));
      await flush();
      await flush();
      expect(hooks.declined.length).assertEqual(1);
      expect(hooks.declined[0]).assertEqual('decision_timeout');
      const respond: RecordedRespondControl | null = findRespond(fake, 22);
      expect(respond !== null).assertTrue();
      if (respond !== null) {
        expect(respond.statusCode).assertEqual(403);
      }
    });

    it('decisionTimeoutEvent_declinesPendingRequest', 0, async () => {
      const fake: FakeTransportBridge = new FakeTransportBridge();
      const handler: RecordingHandler = new RecordingHandler();
      handler.authorizeResult = { decision: AuthorizationDecision.AWAIT_DECISION, acceptedFiles: [] };
      const hooks: GlueHooks = makeHooks();
      makeGlue(fake, handler, new PeerRegistry(null, 'own'), null, null, hooks);
      fake.emit(requestEvent(23, 'POST', '/api/localsend/v2/prepare-upload',
        prepareBody('ff998877', 'f1', 'hello.txt', 'aa', 10)));
      await flush();
      expect(hooks.declined.length).assertEqual(0);
      fake.emit({ kind: 'decisionTimeout', sessionId: '', reqId: 23 });
      expect(hooks.declined.length).assertEqual(1);
      expect(hooks.declined[0]).assertEqual('decision_timeout');
    });

    it('lateResolverAfterDecisionTimeout_ignored', 0, async () => {
      const fake: FakeTransportBridge = new FakeTransportBridge();
      const handler: RecordingHandler = new RecordingHandler();
      handler.authorizeResult = { decision: AuthorizationDecision.AWAIT_DECISION, acceptedFiles: [] };
      const hooks: GlueHooks = makeHooks();
      let lateResolve: (outcome: AuthorizationResult | null) => void =
        (outcome: AuthorizationResult | null): void => {};
      makeGlue(fake, handler, new PeerRegistry(null, 'own'), null,
        (sessionId: string, request: IncomingRequest): Promise<AuthorizationResult | null> =>
          new Promise<AuthorizationResult | null>((resolve: (outcome: AuthorizationResult | null) => void) => {
            lateResolve = resolve;
          }), hooks);
      fake.emit(requestEvent(24, 'POST', '/api/localsend/v2/prepare-upload',
        prepareBody('ff998877', 'f1', 'hello.txt', 'aa', 10)));
      await flush();
      fake.emit({ kind: 'decisionTimeout', sessionId: '', reqId: 24 });
      expect(hooks.declined.length).assertEqual(1);
      lateResolve(acceptResult(['f1']));
      await flush();
      await flush();
      expect(hooks.established.length).assertEqual(0);
      expect(findRespond(fake, 24) === null).assertTrue();
    });

    it('decisionTimeoutUnknownReqId_noop', 0, () => {
      const fake: FakeTransportBridge = new FakeTransportBridge();
      const hooks: GlueHooks = makeHooks();
      makeGlue(fake, new RecordingHandler(), new PeerRegistry(null, 'own'), null, null, hooks);
      fake.emit({ kind: 'decisionTimeout', sessionId: '', reqId: 99 });
      expect(hooks.declined.length).assertEqual(0);
    });

    // ── cancel 端点 ─────────────────────────────────────────────

    it('cancelKnownSession_cancelsBridgeAndHandler', 0, () => {
      const fake: FakeTransportBridge = new FakeTransportBridge();
      const handler: RecordingHandler = new RecordingHandler();
      handler.authorizeResult = acceptResult(['f1']);
      makeGlue(fake, handler, new PeerRegistry(null, 'own'), null, null, makeHooks());
      fake.emit(requestEvent(32, 'POST', '/api/localsend/v2/prepare-upload',
        prepareBody('ff998877', 'f1', 'hello.txt', 'aa', 10)));
      const register: RecordedRegisterSession | null = findRegister(fake);
      expect(register !== null).assertTrue();
      if (register !== null) {
        fake.emit(requestEvent(33, 'POST', `/api/localsend/v2/cancel?sessionId=${register.sessionId}`, ''));
        let cancelSeen: boolean = false;
        for (const call of fake.calls) {
          if (call.method === 'cancelSession') {
            cancelSeen = true;
          }
        }
        expect(cancelSeen).assertTrue();
        expect(handler.cancelledCalls.length).assertEqual(1);
        expect(handler.cancelledCalls[0]).assertEqual(register.sessionId);
        const respond: RecordedRespondControl | null = findRespond(fake, 33);
        expect(respond !== null).assertTrue();
        if (respond !== null) {
          expect(respond.statusCode).assertEqual(204);
        }
      }
    });

    it('cancelAbsentSession_idempotent204NoNotify', 0, () => {
      const fake: FakeTransportBridge = new FakeTransportBridge();
      const handler: RecordingHandler = new RecordingHandler();
      makeGlue(fake, handler, new PeerRegistry(null, 'own'), null, null, makeHooks());
      fake.emit(requestEvent(34, 'POST', '/api/localsend/v2/cancel?sessionId=ghost', ''));
      let cancelSeen: boolean = false;
      for (const call of fake.calls) {
        if (call.method === 'cancelSession') {
          cancelSeen = true;
        }
      }
      expect(cancelSeen).assertFalse();
      expect(handler.cancelledCalls.length).assertEqual(0);
      const respond: RecordedRespondControl | null = findRespond(fake, 34);
      expect(respond !== null).assertTrue();
      if (respond !== null) {
        expect(respond.statusCode).assertEqual(204);
      }
    });

    // ── uploadProgress 转发 ─────────────────────────────────────

    it('uploadProgress_forwardedToHandler', 0, () => {
      const fake: FakeTransportBridge = new FakeTransportBridge();
      const handler: RecordingHandler = new RecordingHandler();
      makeGlue(fake, handler, new PeerRegistry(null, 'own'), null, null, makeHooks());
      fake.emit({ kind: 'uploadProgress', sessionId: 's1', fileId: 'f1', percent: 55 });
      expect(handler.progressCalls.length).assertEqual(1);
      expect(handler.progressCalls[0].percent).assertEqual(55);
      expect(handler.progressCalls[0].fileId).assertEqual('f1');
    });

    // ── uploadSettled 终态映射 ──────────────────────────────────

    it('settledCompleted_onProgress100AndOnCompleted', 0, () => {
      const setup: RecordSetup = establishedGlue();
      const event: TransportUploadSettledEvent = settledEvent(setup.sessionId, 'f1', 'completed', 204, '');
      event.sha256Matched = true;
      setup.fake.emit(event);
      expect(setup.handler.progressCalls.length).assertEqual(1);
      expect(setup.handler.progressCalls[0].percent).assertEqual(100);
      expect(setup.handler.completedCalls.length).assertEqual(1);
      expect(setup.handler.completedCalls[0].saved.length).assertEqual(1);
      const saved: SavedFileSummary = setup.handler.completedCalls[0].saved[0];
      expect(saved.fileId).assertEqual('f1');
      expect(saved.fileName).assertEqual('hello.txt');
      expect(saved.finalPath).assertEqual('/staging/file.bin');
      expect(saved.size).assertEqual(100);
      expect(saved.sha256Hex).assertEqual('ee11');
      expect(setup.handler.failedCalls.length).assertEqual(0);
    });

    it('settledCompletedShaMismatch_onFailed', 0, () => {
      const setup: RecordSetup = establishedGlue();
      setup.fake.emit(settledEvent(setup.sessionId, 'f1', 'completed', 422, 'sha256_mismatch'));
      expect(setup.handler.failedCalls.length).assertEqual(1);
      expect(setup.handler.failedCalls[0].reason).assertEqual('sha256_mismatch');
      expect(setup.handler.completedCalls.length).assertEqual(0);
    });

    it('settledOversize_onFailedUploadOversize', 0, () => {
      const setup: RecordSetup = establishedGlue();
      setup.fake.emit(settledEvent(setup.sessionId, 'f1', 'oversize', 400, 'upload_oversize'));
      expect(setup.handler.failedCalls.length).assertEqual(1);
      expect(setup.handler.failedCalls[0].reason).assertEqual('upload_oversize');
    });

    it('settledErrorStalled_reasonCarried', 0, () => {
      const setup: RecordSetup = establishedGlue();
      setup.fake.emit(settledEvent(setup.sessionId, 'f1', 'error', 500, 'upload_stalled'));
      expect(setup.handler.failedCalls.length).assertEqual(1);
      expect(setup.handler.failedCalls[0].reason).assertEqual('upload_stalled');
    });

    it('settledErrorConnectionLost_reasonCarried', 0, () => {
      const setup: RecordSetup = establishedGlue();
      setup.fake.emit(settledEvent(setup.sessionId, 'f1', 'error', 500, 'connection_lost'));
      expect(setup.handler.failedCalls[0].reason).assertEqual('connection_lost');
    });

    it('settledErrorSettleError_reasonCarried', 0, () => {
      const setup: RecordSetup = establishedGlue();
      setup.fake.emit(settledEvent(setup.sessionId, 'f1', 'error', 500, 'settle_error'));
      expect(setup.handler.failedCalls[0].reason).assertEqual('settle_error');
    });

    it('settledLateAfterTerminal_noop', 0, () => {
      const setup: RecordSetup = establishedGlue();
      setup.fake.emit(settledEvent(setup.sessionId, 'f1', 'error', 500, 'connection_lost'));
      expect(setup.handler.failedCalls.length).assertEqual(1);
      setup.fake.emit(settledEvent(setup.sessionId, 'f1', 'error', 500, 'connection_lost'));
      expect(setup.handler.failedCalls.length).assertEqual(1);
    });

    it('settledUnknownSession_noop', 0, () => {
      const setup: RecordSetup = establishedGlue();
      setup.fake.emit(settledEvent('ghost', 'f1', 'error', 500, 'connection_lost'));
      expect(setup.handler.failedCalls.length).assertEqual(0);
    });

    it('settledSecondFileCompletesSession', 0, () => {
      const fake: FakeTransportBridge = new FakeTransportBridge();
      const handler: RecordingHandler = new RecordingHandler();
      handler.authorizeResult = acceptResult(['f1', 'f2']);
      makeGlue(fake, handler, new PeerRegistry(null, 'own'), null, null, makeHooks());
      fake.emit(requestEvent(41, 'POST', '/api/localsend/v2/prepare-upload', twoFileBody()));
      const register: RecordedRegisterSession | null = findRegister(fake);
      expect(register !== null).assertTrue();
      if (register !== null) {
        const first: TransportUploadSettledEvent =
          settledEvent(register.sessionId, 'f1', 'completed', 204, '');
        first.sha256Matched = true;
        fake.emit(first);
        // 单文件收口：不触发 onCompleted（第二文件未齐）
        expect(handler.completedCalls.length).assertEqual(0);
        expect(handler.progressCalls.length).assertEqual(1);
        const second: TransportUploadSettledEvent =
          settledEvent(register.sessionId, 'f2', 'completed', 204, '');
        second.sha256Matched = true;
        fake.emit(second);
        expect(handler.completedCalls.length).assertEqual(1);
        expect(handler.completedCalls[0].saved.length).assertEqual(2);
        expect(handler.completedCalls[0].saved[0].fileName).assertEqual('a.txt');
        expect(handler.completedCalls[0].saved[1].fileName).assertEqual('b.bin');
      }
    });

    // ── 空闲回收 ────────────────────────────────────────────────

    it('sessionIdleTimeout_onFailedAndRemoved', 0, () => {
      const setup: RecordSetup = establishedGlue();
      setup.fake.emit({ kind: 'sessionIdleTimeout', sessionId: setup.sessionId });
      expect(setup.handler.failedCalls.length).assertEqual(1);
      expect(setup.handler.failedCalls[0].reason).assertEqual('session_idle_timeout');
      // 摘表后迟到终态 no-op
      setup.fake.emit(settledEvent(setup.sessionId, 'f1', 'error', 500, 'connection_lost'));
      expect(setup.handler.failedCalls.length).assertEqual(1);
    });

    // ── 钩与杂项 ────────────────────────────────────────────────

    it('serverFatal_loggedAndHooked', 0, () => {
      const fake: FakeTransportBridge = new FakeTransportBridge();
      const hooks: GlueHooks = makeHooks();
      makeGlue(fake, new RecordingHandler(), new PeerRegistry(null, 'own'), null, null, hooks);
      fake.emit({ kind: 'serverFatal', errorText: 'acceptor 致命判死: errno 9' });
      expect(hooks.fatal.length).assertEqual(1);
      expect(hooks.fatal[0]).assertEqual('acceptor 致命判死: errno 9');
      const logged: string | undefined = hooks.logs.find((line: string): boolean =>
        line.indexOf('serverFatal') >= 0);
      expect(logged !== undefined).assertTrue();
    });

    it('logEvent_forwardedToLogHook', 0, () => {
      const fake: FakeTransportBridge = new FakeTransportBridge();
      const hooks: GlueHooks = makeHooks();
      makeGlue(fake, new RecordingHandler(), new PeerRegistry(null, 'own'), null, null, hooks);
      fake.emit({ kind: 'log', line: '底座日志行' });
      expect(hooks.logs.length).assertEqual(1);
      expect(hooks.logs[0]).assertEqual('底座日志行');
    });

    it('requestLogLine_pinRedacted', 0, () => {
      const fake: FakeTransportBridge = new FakeTransportBridge();
      const handler: RecordingHandler = new RecordingHandler();
      handler.authorizeResult = acceptResult(['f1']);
      const hooks: GlueHooks = makeHooks();
      makeGlue(fake, handler, new PeerRegistry(null, 'own'),
        (submittedPin: string | null): boolean => true, null, hooks);
      const event: TransportRequestEvent = requestEvent(50, 'POST',
        '/api/localsend/v2/prepare-upload?pin=secretpin',
        prepareBody('ff998877', 'f1', 'hello.txt', 'aa', 10));
      event.submittedPin = 'secretpin';
      fake.emit(event);
      const logLine: string | undefined = hooks.logs.find((line: string): boolean =>
        line.indexOf('conn#50') >= 0);
      expect(logLine !== undefined).assertTrue();
      if (logLine !== undefined) {
        expect(logLine.indexOf('secretpin') < 0).assertTrue();
        expect(logLine.indexOf('pin=***') >= 0).assertTrue();
      }
    });

    it('requestLogLine_carriesMethodAndPath', 0, () => {
      const fake: FakeTransportBridge = new FakeTransportBridge();
      const hooks: GlueHooks = makeHooks();
      makeGlue(fake, new RecordingHandler(), new PeerRegistry(null, 'own'), null, null, hooks);
      fake.emit(requestEvent(51, 'GET', '/api/localsend/v2/info', ''));
      const logLine: string | undefined = hooks.logs.find((line: string): boolean =>
        line.indexOf('conn#51 GET /api/localsend/v2/info') >= 0);
      expect(logLine !== undefined).assertTrue();
    });

    it('startServer_passesThroughToBridge', 0, async () => {
      const fake: FakeTransportBridge = new FakeTransportBridge();
      const glue: TransportGlue = makeGlue(fake, new RecordingHandler(), new PeerRegistry(null, 'own'),
        null, null, makeHooks());
      await glue.startServer({ certPem: 'CERT', keyPem: 'KEY', port: 53317 });
      expect(fake.callIndexOf('startServer') !== -1).assertTrue();
    });

    it('stopServer_passesThroughAndClearsState', 0, async () => {
      const fake: FakeTransportBridge = new FakeTransportBridge();
      const handler: RecordingHandler = new RecordingHandler();
      handler.authorizeResult = acceptResult(['f1']);
      const glue: TransportGlue = makeGlue(fake, handler, new PeerRegistry(null, 'own'),
        null, null, makeHooks());
      fake.emit(requestEvent(52, 'POST', '/api/localsend/v2/prepare-upload',
        prepareBody('ff998877', 'f1', 'hello.txt', 'aa', 10)));
      const register: RecordedRegisterSession | null = findRegister(fake);
      expect(register !== null).assertTrue();
      glue.stopServer();
      expect(fake.callIndexOf('stopServer') !== -1).assertTrue();
      // 停止后终态映射零动作（glue 侧会话已清）
      if (register !== null) {
        fake.emit(settledEvent(register.sessionId, 'f1', 'error', 500, 'connection_lost'));
        expect(handler.failedCalls.length).assertEqual(0);
      }
    });
  });
}
