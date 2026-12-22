import { describe, it, expect } from '@ohos/hypium';
import { EngineRuntime, EngineParts, EngineHooks, DecisionResolver, RuntimeStatus,
  ManualPeerOutcome } from '../main/ets/runtime/EngineRuntime';
import { AppSnapshot, BatchView, PeerView, mergeSnapshot, staleSnapshot } from '../main/ets/runtime/Snapshot';
import { ReceiveCoordinator } from '../main/ets/runtime/ReceiveCoordinator';
import { SessionPinSlot, PinPromptOutcome } from '../main/ets/runtime/OutboundCoordinator';
import { HistoryStore } from '../main/ets/store/HistoryStore';
import { PeerStore } from '../main/ets/store/PeerStore';
import { SettingsStore, defaultSettings } from '../main/ets/store/SettingsStore';
import { AssetPinStore } from '../main/ets/store/AssetPinStore';
import { PeerNote } from '../main/ets/store/StoreSchema';
import { EventHub, EventKind, EngineEvent } from '../main/ets/core/session/EventHub';
import { PeerRegistry } from '../main/ets/core/discovery/PeerRegistry';
import { DeviceInfo, makeOwnDeviceInfo, deviceInfoToJson } from '../main/ets/core/discovery/DeviceInfo';
import { IncomingRequest, AuthorizationResult, AuthorizationDecision,
  SavedFileSummary } from '../main/ets/policy/IncomingTransferHandler';
import { OutboundExecutor, OutboundSpec, OutboundResult, CancelOutcome,
  SendBatchOutcomeKind } from '../main/ets/core/transfer/OutboundQueue';
import { FileMetadata, makeFileMetadata } from '../main/ets/core/transfer/ProtocolMessages';
import { PinPromptPolicy } from '../main/ets/core/session/RetrySpec';
import { HistoryEntryRecord } from '../main/ets/core/history/HistoryPrune';
import { TransferMachine, TransferSessionState } from '../main/ets/core/session/TransferMachine';
import { AccessGate } from '../main/ets/core/security/AccessPolicy';
import { ExchangeOutcome } from '../main/ets/netstack/TlsOutboundClient';
import { SettingsSnapshot } from '../main/ets/runtime/Snapshot';

class FakeClock {
  nowMs: number = 0;
}

interface PendingStart {
  sessionId: string;
  resolve: (result: OutboundResult) => void;
}

/** 受控 fake executor：start 返回挂起 Promise（手动 resolve 驱动终态）。 */
class ControlledExecutor implements OutboundExecutor {
  starts: PendingStart[] = [];

  start(spec: OutboundSpec, sessionId: string): Promise<OutboundResult> {
    return new Promise<OutboundResult>((resolve: (result: OutboundResult) => void): void => {
      const pending: PendingStart = { sessionId: sessionId, resolve: resolve };
      this.starts.push(pending);
    });
  }

  async cancelInFlight(sessionId: string): Promise<void> {
  }

  settle(index: number, success: boolean, failureCode: string): void {
    const pending: PendingStart = this.starts[index];
    const result: OutboundResult = { sessionId: pending.sessionId, success: success, failureCode: failureCode };
    pending.resolve(result);
  }
}

/** 记录型 HistoryStore：deleteEntries 调用可观测（方向化清空凭证）。 */
class RecordingHistoryStore extends HistoryStore {
  deleteCalls: string[] = [];

  constructor() {
    super(null);
  }

  async deleteEntries(direction: 'incoming' | 'outgoing'): Promise<void> {
    this.deleteCalls.push(direction);
    await super.deleteEntries(direction);
  }
}

/** 记录型 AssetPinStore：delete 调用可观测（对端 PIN 清除凭证）。 */
class RecordingPinStore extends AssetPinStore {
  deleteCalls: string[] = [];

  constructor() {
    super(null);
  }

  delete(fingerprint: string): void {
    this.deleteCalls.push(fingerprint);
    super.delete(fingerprint);
  }
}

/** 本次 PIN 临时面 fake（内存 Map，hold 覆盖/release 清除）。 */
class FakeSessionPin implements SessionPinSlot {
  held: Map<string, string> = new Map();

  hold(fingerprint: string, pin: string): void {
    this.held.set(fingerprint, pin);
  }

  resolve(fingerprint: string): string | null {
    const value: string | undefined = this.held.get(fingerprint);
    return value === undefined ? null : value;
  }

  release(fingerprint: string): void {
    this.held.delete(fingerprint);
  }
}

/** fake serverStart 捕获面：会话生命周期双钩+拒绝入史钩可观测（C1 装配闭环凭证）。 */
class CapturedServer {
  resolver: DecisionResolver | null = null;
  established: ((sessionId: string, request: IncomingRequest) => void) | null = null;
  declined: ((request: IncomingRequest, reason: string) => void) | null = null;
}

class HookState {
  decideResult: boolean | null = true;
  decideCalls: number = 0;
  promptCalls: number = 0;
  resolvePrompt: ((outcome: PinPromptOutcome | null) => void) | null = null;
}

/** 全 fake 件装配夹具（announcerStart/serverStart 可注入失败）。 */
class EngineFixture {
  clock: FakeClock;
  hub: EventHub;
  registry: PeerRegistry;
  history: RecordingHistoryStore;
  notes: PeerStore;
  settings: SettingsStore;
  pinStore: RecordingPinStore;
  sessionPin: FakeSessionPin;
  executor: ControlledExecutor;
  server: CapturedServer;
  hooks: HookState;
  announcerFail: boolean = false;
  snapshots: AppSnapshot[] = [];
  runtime: EngineRuntime;

  constructor() {
    this.clock = new FakeClock();
    this.hub = new EventHub((): number => this.clock.nowMs);
    this.registry = new PeerRegistry((): number => this.clock.nowMs, 'fp-own');
    this.history = new RecordingHistoryStore();
    this.notes = new PeerStore(null);
    this.settings = new SettingsStore(null);
    this.pinStore = new RecordingPinStore();
    this.sessionPin = new FakeSessionPin();
    this.executor = new ControlledExecutor();
    this.server = new CapturedServer();
    this.hooks = new HookState();
    const parts: EngineParts = {
      identity: { certPem: 'cert-pem', keyPem: 'key-pem', fingerprintHex: 'fp-own' },
      announcerStart: (): Promise<void> => {
        if (this.announcerFail) {
          return Promise.reject(new Error('multicast bind failed'));
        }
        return Promise.resolve();
      },
      serverStart: (resolver: DecisionResolver,
        established: (sessionId: string, request: IncomingRequest) => void,
        declined: (request: IncomingRequest, reason: string) => void): Promise<void> => {
        this.server.resolver = resolver;
        this.server.established = established;
        this.server.declined = declined;
        return Promise.resolve();
      },
      executor: this.executor,
      registry: this.registry,
      hub: this.hub,
      history: this.history,
      notes: this.notes,
      settings: this.settings,
      pinStore: this.pinStore,
      sessionPin: this.sessionPin
    };
    const hooks: EngineHooks = {
      incomingDecide: (request: IncomingRequest): Promise<boolean | null> => {
        this.hooks.decideCalls += 1;
        return Promise.resolve(this.hooks.decideResult);
      },
      pinPrompt: (targetAlias: string, targetFingerprint: string): Promise<PinPromptOutcome | null> => {
        this.hooks.promptCalls += 1;
        return new Promise<PinPromptOutcome | null>((resolve: (outcome: PinPromptOutcome | null) => void): void => {
          this.hooks.resolvePrompt = resolve;
        });
      }
    };
    this.runtime = new EngineRuntime(parts, hooks, (): number => this.clock.nowMs);
  }
}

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
    submittedPin: null
  };
  return request;
}

function savedTwo(): SavedFileSummary[] {
  const saved: SavedFileSummary[] = [
    { fileId: 'f1', fileName: 'a.txt', finalPath: '/dl/a.txt', size: 10, sha256Hex: 'aa' },
    { fileId: 'f2', fileName: 'b.txt', finalPath: '/dl/b.txt', size: 20, sha256Hex: 'bb' }
  ];
  return saved;
}

function makeSpec(targetFingerprint: string): OutboundSpec {
  const files: FileMetadata[] = [makeFileMetadata('f1', 'a.txt', 10, 'text/plain', null, null)];
  const spec: OutboundSpec = {
    targetFingerprint: targetFingerprint,
    targetAlias: 'TargetAlias',
    targetAddress: '192.168.1.4',
    targetPort: 53317,
    files: files,
    pinPromptPolicy: PinPromptPolicy.PROMPT
  };
  return spec;
}

function fileSources(): Record<string, string> {
  const sources: Record<string, string> = { 'f1': '/sandbox/a.txt' };
  return sources;
}

function requireResolver(server: CapturedServer): DecisionResolver {
  expect(server.resolver !== null).assertTrue();
  return server.resolver as DecisionResolver;
}

function requireEstablished(server: CapturedServer): (sessionId: string, request: IncomingRequest) => void {
  expect(server.established !== null).assertTrue();
  return server.established as (sessionId: string, request: IncomingRequest) => void;
}

function requireDeclined(server: CapturedServer): (request: IncomingRequest, reason: string) => void {
  expect(server.declined !== null).assertTrue();
  return server.declined as (request: IncomingRequest, reason: string) => void;
}

function requireHandler(runtime: EngineRuntime): ReceiveCoordinator {
  const handler: ReceiveCoordinator | null = runtime.receiveHandler();
  expect(handler !== null).assertTrue();
  return handler as ReceiveCoordinator;
}

function requireResult(result: AuthorizationResult | null): AuthorizationResult {
  expect(result !== null).assertTrue();
  return result as AuthorizationResult;
}

/** 让出微任务队列：refresh 合并窗/settle/异步落库落定。 */
async function flush(): Promise<void> {
  for (let i = 0; i < 8; i++) {
    await Promise.resolve();
  }
}

/**
 * 引擎总装配单测：全 fake 件注入——启动链/组播失败容错（emulator 锚）/
 * 会话生命周期双钩+拒绝入史钩装配闭环（C1）/事件驱动快照 refresh 序号守卫（R1）/
 * 终态瞬间快照无空洞（R5/I6）/拒绝与决策超时纯历史（declined 无活跃机器+
 * 每方向 500 剪枝）/PIN 统一缓存门/动作面编排/心跳周期门。
 * PIN 值一律占位串，不入断言文本。
 */
export default function engineRuntimeTest() {
  describe('EngineRuntimeTest', () => {
    it('startFullChain_running', 0, async () => {
      const fixture: EngineFixture = new EngineFixture();
      await fixture.runtime.start();
      const status: RuntimeStatus = fixture.runtime.status();
      expect(status).assertEqual('running');
      const snapshot: AppSnapshot = fixture.runtime.getSnapshot();
      expect(snapshot.runtimeError).assertEqual('');
      expect(snapshot.settings.gate).assertEqual(AccessGate.ASK);
      expect(snapshot.peers.length).assertEqual(0);
      expect(snapshot.sequence).assertEqual(fixture.hub.lastSequence());
      fixture.runtime.stop();
    });

    it('announcerFailure_toleratedAsErrorState', 0, async () => {
      const fixture: EngineFixture = new EngineFixture();
      fixture.announcerFail = true;
      await fixture.runtime.start();
      // start 失败不崩：error 态携 runtimeError，快照仍可用（S01 空态+引擎错误行）
      expect(fixture.runtime.status()).assertEqual('error');
      const snapshot: AppSnapshot = fixture.runtime.getSnapshot();
      expect(snapshot.runtimeError.length > 0).assertTrue();
      expect(snapshot.peers.length).assertEqual(0);
      expect(snapshot.settings.gate).assertEqual(AccessGate.ASK);
      fixture.runtime.stop();
    });

    it('incomingDecisionFlow_endToEnd', 0, async () => {
      const fixture: EngineFixture = new EngineFixture();
      await fixture.runtime.start();
      const resolver: DecisionResolver = requireResolver(fixture.server);
      const request: IncomingRequest = makeRequest();
      // decide true→ACCEPT 全文件 token（token 数=文件数）
      fixture.hooks.decideResult = true;
      const accepted: AuthorizationResult = requireResult(await resolver('s-1', request));
      expect(accepted.decision).assertEqual(AuthorizationDecision.ACCEPT);
      expect(accepted.acceptedFiles.length).assertEqual(2);
      expect(fixture.hooks.decideCalls).assertEqual(1);
      // decide false→REJECT 空集
      fixture.hooks.decideResult = false;
      const rejected: AuthorizationResult = requireResult(await resolver('s-2', request));
      expect(rejected.decision).assertEqual(AuthorizationDecision.REJECT);
      expect(rejected.acceptedFiles.length).assertEqual(0);
      // decide null→null（declined 语义，超时单源在服务器侧）
      fixture.hooks.decideResult = null;
      expect(await resolver('s-3', request)).assertNull();
      fixture.runtime.stop();
    });

    it('sessionEstablishedHook_registersIncomingMachine', 0, async () => {
      const fixture: EngineFixture = new EngineFixture();
      await fixture.runtime.start();
      const established: (sessionId: string, request: IncomingRequest) => void = requireEstablished(fixture.server);
      const request: IncomingRequest = makeRequest();
      established('s-in', request);
      // C1 装配闭环：服务器会话建立→coordinator.beginSession 机器登记
      const handler: ReceiveCoordinator = requireHandler(fixture.runtime);
      const machine: TransferMachine | null = handler.machineOf('s-in');
      expect(machine !== null).assertTrue();
      const registered: TransferMachine = machine as TransferMachine;
      expect(registered.sessionState()).assertEqual(TransferSessionState.QUEUED);
      expect(registered.fileCount()).assertEqual(2);
      // 快照活跃投影含该会话（fileIds 取 request.files）
      const snapshot: AppSnapshot = fixture.runtime.getSnapshot();
      expect(snapshot.activeTransfers.length).assertEqual(1);
      expect(snapshot.activeTransfers[0].sessionId).assertEqual('s-in');
      expect(snapshot.activeTransfers[0].direction).assertEqual('incoming');
      expect(snapshot.activeTransfers[0].fileCount).assertEqual(2);
      expect(snapshot.activeTransfers[0].files.length).assertEqual(2);
      fixture.runtime.stop();
    });

    it('snapshotRefresh_guardedBySequence', 0, async () => {
      const fixture: EngineFixture = new EngineFixture();
      await fixture.runtime.start();
      fixture.runtime.onSnapshot((snapshot: AppSnapshot): void => {
        fixture.snapshots.push(snapshot);
      });
      // 两事件（各自微任务窗）→恰两次新快照，sequence 递增
      fixture.hub.emit(EventKind.TRANSFER_CHANGED, 'test:one');
      await flush();
      fixture.hub.emit(EventKind.TRANSFER_CHANGED, 'test:two');
      await flush();
      expect(fixture.snapshots.length).assertEqual(2);
      expect(fixture.snapshots[1].sequence > fixture.snapshots[0].sequence).assertTrue();
      // 同 tick 双事件微任务级合并→恰一次 refresh
      fixture.hub.emit(EventKind.TRANSFER_CHANGED, 'test:three');
      fixture.hub.emit(EventKind.TRANSFER_CHANGED, 'test:four');
      await flush();
      expect(fixture.snapshots.length).assertEqual(3);
      expect(fixture.snapshots[2].sequence).assertEqual(fixture.hub.lastSequence());
      // 乱序旧快照 stale 丢弃判定（R1 纯函数单源，UI 薄壳复用同判定）
      const applied: AppSnapshot = fixture.snapshots[2];
      const older: AppSnapshot = mergeSnapshot(applied.sequence - 1, [], [], null, [], defaultSettings(), '');
      expect(staleSnapshot(applied, older)).assertTrue();
      expect(staleSnapshot(applied, applied)).assertTrue();
      expect(staleSnapshot(older, applied)).assertFalse();
      fixture.runtime.stop();
    });

    it('terminalSnapshotHasNoHole', 0, async () => {
      const fixture: EngineFixture = new EngineFixture();
      await fixture.runtime.start();
      const established: (sessionId: string, request: IncomingRequest) => void = requireEstablished(fixture.server);
      established('s-term', makeRequest());
      // 终态前：活跃投影含该会话
      let snapshot: AppSnapshot = fixture.runtime.getSnapshot();
      expect(snapshot.activeTransfers.length).assertEqual(1);
      const handler: ReceiveCoordinator = requireHandler(fixture.runtime);
      handler.onCompleted('s-term', savedTwo());
      // 终态瞬间（R5/I6）：镜像同步更新先于摘表——快照含历史记录，无
      // 「既不在活跃也无历史」空洞；终态机器自活跃投影过滤
      snapshot = fixture.runtime.getSnapshot();
      expect(snapshot.history.length).assertEqual(2);
      expect(snapshot.history[0].terminalState).assertEqual('completed');
      expect(snapshot.history[0].direction).assertEqual('incoming');
      expect(snapshot.activeTransfers.length).assertEqual(0);
      // 异步落库落定（镜像真值面+持久面一致）
      await flush();
      expect((await fixture.history.queryRecent('incoming', 10)).length).assertEqual(2);
      fixture.runtime.stop();
    });

    it('declinedHook_gateReject_historyNoActiveMachineNoR5Hole', 0, async () => {
      const fixture: EngineFixture = new EngineFixture();
      await fixture.runtime.start();
      const declined: (request: IncomingRequest, reason: string) => void = requireDeclined(fixture.server);
      const events: string[] = [];
      fixture.hub.subscribe((event: EngineEvent): void => {
        events.push(event.payload);
      });
      // 门卫拒：off 档恒拒 + N1 拒收事件独立入 hub（拒收气泡触发链保持）
      fixture.runtime.setGate(AccessGate.OFF);
      const handler: ReceiveCoordinator = requireHandler(fixture.runtime);
      const request: IncomingRequest = makeRequest();
      request.submittedPin = 'pin-stub';
      const auth: AuthorizationResult = handler.authorize(request);
      expect(auth.decision).assertEqual(AuthorizationDecision.REJECT);
      let rejectSeen: boolean = false;
      for (const payload of events) {
        if (payload === 'reject:fp-sender') {
          rejectSeen = true;
        }
      }
      expect(rejectSeen).assertTrue();
      // 服务器 declined 出口通知→镜像同步入史（不等微任务即时可读，R5 无空洞）
      declined(request, 'declined');
      const snapshot: AppSnapshot = fixture.runtime.getSnapshot();
      expect(snapshot.history.length).assertEqual(2);
      expect(snapshot.history[0].direction).assertEqual('incoming');
      expect(snapshot.history[0].terminalState).assertEqual('declined');
      expect(snapshot.history[0].reason).assertEqual('declined');
      expect(snapshot.history[0].peerFingerprint).assertEqual('fp-sender');
      expect(snapshot.history[1].fileName).assertEqual('b.txt');
      // 纯历史无活跃机器：活跃投影零条（不建会话不登记机器）
      expect(snapshot.activeTransfers.length).assertEqual(0);
      // PIN 零外露：历史 reason 不含 PIN 值
      for (const record of snapshot.history) {
        expect(record.reason.indexOf('pin-stub')).assertEqual(-1);
      }
      // 异步落库落定（镜像真值面+持久面一致）
      await flush();
      expect((await fixture.history.queryRecent('incoming', 10)).length).assertEqual(2);
      fixture.runtime.stop();
    });

    it('declinedHook_decisionTimeout_recordsHistory', 0, async () => {
      const fixture: EngineFixture = new EngineFixture();
      await fixture.runtime.start();
      const declined: (request: IncomingRequest, reason: string) => void = requireDeclined(fixture.server);
      // 决策超时：reason=decision_timeout 终态 declined（B 稿 §3.8 入史）
      declined(makeRequest(), 'decision_timeout');
      const snapshot: AppSnapshot = fixture.runtime.getSnapshot();
      expect(snapshot.history.length).assertEqual(2);
      expect(snapshot.history[0].terminalState).assertEqual('declined');
      expect(snapshot.history[0].reason).assertEqual('decision_timeout');
      expect(snapshot.history[1].reason).assertEqual('decision_timeout');
      expect(snapshot.activeTransfers.length).assertEqual(0);
      await flush();
      expect((await fixture.history.queryRecent('incoming', 10)).length).assertEqual(2);
      fixture.runtime.stop();
    });

    it('declinedHistory_prunedPerDirection', 0, async () => {
      const fixture: EngineFixture = new EngineFixture();
      await fixture.runtime.start();
      const declined: (request: IncomingRequest, reason: string) => void = requireDeclined(fixture.server);
      // 单文件请求 501 次拒绝入史→镜像每方向 500 剪枝（与完成/失败同编排）
      const single: IncomingRequest = {
        sender: makeOwnDeviceInfo('fp-sender', 'SenderModel', false, 'SenderAlias', 53317),
        remoteAddress: '192.168.1.2',
        files: [makeFileMetadata('f1', 'a.txt', 10, 'text/plain', null, null)],
        submittedPin: null
      };
      for (let i = 0; i < 501; i++) {
        declined(single, 'declined');
      }
      const snapshot: AppSnapshot = fixture.runtime.getSnapshot();
      expect(snapshot.history.length).assertEqual(500);
      expect(snapshot.activeTransfers.length).assertEqual(0);
      fixture.runtime.stop();
    });

    it('pinGateSyncCache', 0, async () => {
      const fixture: EngineFixture = new EngineFixture();
      await fixture.runtime.start();
      // 未设置本机 PIN→恒放行（pinEnabled=false 快路径）
      expect(fixture.runtime.pinGate(null)).assertTrue();
      expect(fixture.runtime.pinGate('pin-stub')).assertTrue();
      // storeOwnPin 后缓存即时生效（统一缓存架构，无第二缓存）
      await fixture.pinStore.storeOwnPin('pin-stub');
      expect(fixture.runtime.pinGate('other-stub')).assertFalse();
      expect(fixture.runtime.pinGate('pin-stub')).assertTrue();
      expect(fixture.runtime.pinGate(null)).assertFalse();
      // deleteOwnPin 后回到放行
      await fixture.pinStore.deleteOwnPin();
      expect(fixture.runtime.pinGate(null)).assertTrue();
      fixture.runtime.stop();
    });

    it('dispatchSetTrusted_flowsToCoordinator', 0, async () => {
      const fixture: EngineFixture = new EngineFixture();
      await fixture.runtime.start();
      const peer: DeviceInfo = makeOwnDeviceInfo('fp-sender', 'SenderModel', false, 'SenderAlias', 53317);
      fixture.registry.upsert(peer, '192.168.1.2');
      const handler: ReceiveCoordinator = requireHandler(fixture.runtime);
      const request: IncomingRequest = makeRequest();
      // ask 档未信任→AWAIT_DECISION
      const before: AuthorizationResult = handler.authorize(request);
      expect(before.decision).assertEqual(AuthorizationDecision.AWAIT_DECISION);
      // setTrusted→信任查询合成放行（四档矩阵抽查一档）
      fixture.runtime.setTrusted('fp-sender', true);
      const after: AuthorizationResult = handler.authorize(request);
      expect(after.decision).assertEqual(AuthorizationDecision.ACCEPT);
      expect(after.acceptedFiles.length).assertEqual(2);
      fixture.runtime.stop();
    });

    it('dispatchActions_surfaceComplete', 0, async () => {
      const fixture: EngineFixture = new EngineFixture();
      await fixture.runtime.start();
      // clearHistory→HistoryStore.deleteEntries 被调（方向化）
      fixture.runtime.clearHistory('incoming');
      expect(fixture.history.deleteCalls).assertContain('incoming');
      // deletePeerPin→pinStore.delete 被调
      fixture.runtime.deletePeerPin('fp-x');
      expect(fixture.pinStore.deleteCalls).assertContain('fp-x');
      // addManualPeer：fake register 探测 ok 态（D7 完整指纹 expectedFp 自比）
      const manualPeer: DeviceInfo = makeOwnDeviceInfo('fp-manual', 'ManualModel', false, 'ManualPeer', 53317);
      const okOutcome: ExchangeOutcome = {
        ok: true,
        fingerprintHex: 'fp-manual',
        fingerprintMatches: true,
        statusCode: 200,
        responseText: `HTTP/1.1 200 OK\r\nContent-Type: application/json\r\n\r\n${deviceInfoToJson(manualPeer)}`,
        errorText: '',
        timedOut: false
      };
      let probedFingerprint: string = '';
      let presentedOwn: string = '';
      fixture.runtime.setRegisterProbe((address: string, port: number, own: DeviceInfo,
        expectedFingerprint: string): Promise<ExchangeOutcome> => {
        probedFingerprint = expectedFingerprint;
        presentedOwn = own.fingerprint;
        return Promise.resolve(okOutcome);
      });
      const ok: ManualPeerOutcome = await fixture.runtime.addManualPeer('192.168.1.8', 53317, 'fp-manual');
      expect(ok.ok).assertTrue();
      expect(ok.errorText).assertEqual('');
      expect(probedFingerprint).assertEqual('fp-manual');
      expect(presentedOwn).assertEqual('fp-own');
      // 探测成功→registry upsert+manual note 入库（快照 manual 位呈现）
      const peers: PeerView[] = fixture.runtime.listPeers();
      let manualView: PeerView | null = null;
      for (const view of peers) {
        if (view.fingerprint === 'fp-manual') {
          manualView = view;
        }
      }
      expect(manualView !== null).assertTrue();
      expect((manualView as PeerView).manual).assertTrue();
      await flush();
      const notes: PeerNote[] = await fixture.notes.queryNotes();
      expect(notes.length).assertEqual(1);
      expect(notes[0].manual).assertTrue();
      expect(notes[0].address).assertEqual('192.168.1.8');
      // err 态：探测失败不入库
      const errOutcome: ExchangeOutcome = {
        ok: false,
        fingerprintHex: '',
        fingerprintMatches: false,
        statusCode: 0,
        responseText: '',
        errorText: 'connect_timeout',
        timedOut: true
      };
      fixture.runtime.setRegisterProbe((address: string, port: number, own: DeviceInfo,
        expectedFingerprint: string): Promise<ExchangeOutcome> => {
        return Promise.resolve(errOutcome);
      });
      const err: ManualPeerOutcome = await fixture.runtime.addManualPeer('192.168.1.9', 53317, 'fp-err');
      expect(err.ok).assertFalse();
      expect(err.errorText).assertEqual('connect_timeout');
      let errPresent: boolean = false;
      for (const view of fixture.runtime.listPeers()) {
        if (view.fingerprint === 'fp-err') {
          errPresent = true;
        }
      }
      expect(errPresent).assertFalse();
      fixture.runtime.stop();
    });

    it('retrySessionForHistory_reachability', 0, async () => {
      const fixture: EngineFixture = new EngineFixture();
      await fixture.runtime.start();
      const sessionId: string = fixture.runtime.sendOutbound(makeSpec('fp-target'), fileSources());
      await flush();
      // 可重试失败终态→规格入表，历史失败行查询命中该会话
      fixture.executor.settle(0, false, 'connection_lost');
      await flush();
      let failed: HistoryEntryRecord | null = null;
      for (const record of fixture.runtime.getSnapshot().history) {
        if (record.terminalState === 'failed') {
          failed = record;
        }
      }
      expect(failed !== null).assertTrue();
      const failedRecord: HistoryEntryRecord = failed as HistoryEntryRecord;
      expect(fixture.runtime.retrySessionForHistory(failedRecord)).assertEqual(sessionId);
      // 入站记录不参与出站重试匹配
      const incomingRecord: HistoryEntryRecord = {
        direction: 'incoming', peerFingerprint: 'fp-target', peerAlias: 'TargetAlias',
        fileName: 'a.txt', size: 10, finishedAtMs: 0, terminalState: 'failed', reason: 'connection_lost'
      };
      expect(fixture.runtime.retrySessionForHistory(incomingRecord)).assertEqual(null);
      // 重试消费后规格清除→查询 null（重试钮禁用如实呈现）
      const newId: string | null = fixture.runtime.retryOutbound(sessionId);
      expect(newId !== null).assertTrue();
      expect(fixture.runtime.retrySessionForHistory(failedRecord)).assertEqual(null);
      await flush();
      // 重试会话以 file_not_found 失败→不可重试不入表，查询 null
      fixture.executor.settle(1, false, 'file_not_found');
      await flush();
      let notFound: HistoryEntryRecord | null = null;
      for (const record of fixture.runtime.getSnapshot().history) {
        if (record.reason === 'file_not_found') {
          notFound = record;
        }
      }
      expect(notFound !== null).assertTrue();
      expect(fixture.runtime.retrySessionForHistory(notFound as HistoryEntryRecord)).assertEqual(null);
      fixture.runtime.stop();
    });

    it('heartbeatDrivesPeriodicRefresh', 0, async () => {
      const fixture: EngineFixture = new EngineFixture();
      await fixture.runtime.start();
      let heartbeats: number = 0;
      fixture.hub.subscribe((event: EngineEvent): void => {
        if (event.kind === EventKind.HEARTBEAT) {
          heartbeats += 1;
        }
      });
      // 假时钟推 10s+1000ms→恰一次 HEARTBEAT 序号入流
      fixture.clock.nowMs = 11000;
      fixture.runtime.heartbeatTick();
      expect(heartbeats).assertEqual(1);
      // 周期门内再 tick 不重发
      fixture.runtime.heartbeatTick();
      expect(heartbeats).assertEqual(1);
      // 下一周期再发
      fixture.clock.nowMs = 21000;
      fixture.runtime.heartbeatTick();
      expect(heartbeats).assertEqual(2);
      fixture.runtime.stop();
    });

    it('dispatchOutbound_settleRecordsHistory', 0, async () => {
      const fixture: EngineFixture = new EngineFixture();
      await fixture.runtime.start();
      const sessionId: string = fixture.runtime.sendOutbound(makeSpec('fp-target'), fileSources());
      expect(sessionId.length > 0).assertTrue();
      // 活跃投影+批次视图（单台亦单会话批次）
      let snapshot: AppSnapshot = fixture.runtime.getSnapshot();
      expect(snapshot.activeTransfers.length).assertEqual(1);
      expect(snapshot.activeTransfers[0].direction).assertEqual('outgoing');
      expect(snapshot.activeTransfers[0].peerFingerprint).assertEqual('fp-target');
      expect(snapshot.batch !== null).assertTrue();
      expect((snapshot.batch as BatchView).total).assertEqual(1);
      // 终态落定：入史先行后摘表（出站 R5 同型）+批次三态聚合
      fixture.executor.settle(0, true, '');
      await flush();
      snapshot = fixture.runtime.getSnapshot();
      expect(snapshot.activeTransfers.length).assertEqual(0);
      expect(snapshot.history.length).assertEqual(1);
      expect(snapshot.history[0].direction).assertEqual('outgoing');
      expect(snapshot.history[0].terminalState).assertEqual('completed');
      expect((snapshot.batch as BatchView).outcome).assertEqual(SendBatchOutcomeKind.ALL_SUCCEEDED);
      // 未知会话取消整体拒；完成会话无可重试规格
      const rejected: CancelOutcome = fixture.runtime.cancelOutbound('unknown');
      expect(rejected.removedFromQueue).assertFalse();
      expect(rejected.sentRemoteCancel).assertFalse();
      expect(fixture.runtime.retryOutbound(sessionId)).assertNull();
      fixture.runtime.stop();
    });

    it('unauthorizedAutoRetry_projectionHandoffSingleHistory', 0, async () => {
      const fixture: EngineFixture = new EngineFixture();
      await fixture.runtime.start();
      const firstId: string = fixture.runtime.sendOutbound(makeSpec('fp-401'), fileSources());
      fixture.executor.settle(0, false, 'unauthorized');
      await flush();
      // 弹窗挂起期间：原会话仍在活跃投影（R5 无空洞），零历史，批次未聚合
      let snapshot: AppSnapshot = fixture.runtime.getSnapshot();
      expect(snapshot.activeTransfers.length).assertEqual(1);
      expect(snapshot.activeTransfers[0].sessionId).assertEqual(firstId);
      expect(snapshot.history.length).assertEqual(0);
      expect(fixture.hooks.promptCalls).assertEqual(1);
      expect((snapshot.batch as BatchView).outcome).assertNull();
      // 提交（remember:false）→重试会话承接活跃投影后才摘原会话（转移级无空洞）
      const resolve: ((outcome: PinPromptOutcome | null) => void) | null = fixture.hooks.resolvePrompt;
      expect(resolve !== null).assertTrue();
      const outcome: PinPromptOutcome = { pin: 'pin-stub', remember: false };
      (resolve as (outcome: PinPromptOutcome | null) => void)(outcome);
      await flush();
      snapshot = fixture.runtime.getSnapshot();
      expect(snapshot.activeTransfers.length).assertEqual(1);
      const retryId: string = snapshot.activeTransfers[0].sessionId;
      expect(retryId !== firstId).assertTrue();
      expect(snapshot.activeTransfers[0].peerFingerprint).assertEqual('fp-401');
      expect(snapshot.history.length).assertEqual(0);
      // 重试成功→单条 completed 历史+批次全成（槽位承接 total 不变）
      fixture.executor.settle(1, true, '');
      await flush();
      snapshot = fixture.runtime.getSnapshot();
      expect(snapshot.activeTransfers.length).assertEqual(0);
      expect(snapshot.history.length).assertEqual(1);
      expect(snapshot.history[0].terminalState).assertEqual('completed');
      expect((snapshot.batch as BatchView).outcome).assertEqual(SendBatchOutcomeKind.ALL_SUCCEEDED);
      expect((snapshot.batch as BatchView).total).assertEqual(1);
      expect((snapshot.batch as BatchView).succeeded).assertEqual(1);
      fixture.runtime.stop();
    });

    it('dispatchSettingsAndNotes_surface', 0, async () => {
      const fixture: EngineFixture = new EngineFixture();
      await fixture.runtime.start();
      const peer: DeviceInfo = makeOwnDeviceInfo('fp-sender', 'SenderModel', false, 'SenderAlias', 53317);
      fixture.registry.upsert(peer, '192.168.1.2');
      // setGate→门卫档快照联动+授权流生效（off 恒拒）
      fixture.runtime.setGate(AccessGate.OFF);
      expect(fixture.runtime.getSnapshot().settings.gate).assertEqual(AccessGate.OFF);
      const handler: ReceiveCoordinator = requireHandler(fixture.runtime);
      expect(handler.authorize(makeRequest()).decision).assertEqual(AuthorizationDecision.REJECT);
      // saveSettings→全量快照替换
      const custom: SettingsSnapshot = {
        gate: AccessGate.ASK,
        notifyRequest: false,
        notifyComplete: true,
        notifyFail: false,
        alias: '自定义别名',
        language: 'en_US'
      };
      fixture.runtime.saveSettings(custom);
      const snapshot: AppSnapshot = fixture.runtime.getSnapshot();
      expect(snapshot.settings.alias).assertEqual('自定义别名');
      expect(snapshot.settings.notifyRequest).assertFalse();
      expect(snapshot.settings.language).assertEqual('en_US');
      // setFavorite/upsertNote→设备视图位联动
      fixture.runtime.setFavorite('fp-sender', true);
      const note: PeerNote = { fingerprint: 'fp-sender', noteAlias: '备注名', manual: false, address: '', port: 0 };
      fixture.runtime.upsertNote(note);
      let view: PeerView | null = null;
      for (const candidate of fixture.runtime.listPeers()) {
        if (candidate.fingerprint === 'fp-sender') {
          view = candidate;
        }
      }
      expect(view !== null).assertTrue();
      expect((view as PeerView).favorite).assertTrue();
      expect((view as PeerView).noteAlias).assertEqual('备注名');
      // removeManual→备注清除
      fixture.runtime.removeManual('fp-sender');
      let cleared: PeerView | null = null;
      for (const candidate of fixture.runtime.listPeers()) {
        if (candidate.fingerprint === 'fp-sender') {
          cleared = candidate;
        }
      }
      expect(cleared !== null).assertTrue();
      expect((cleared as PeerView).noteAlias).assertNull();
      // saveOwnPin/deleteOwnPin→统一缓存门即时联动（值不入事件/快照）
      fixture.runtime.saveOwnPin('pin-stub');
      expect(fixture.runtime.pinGate('other-stub')).assertFalse();
      fixture.runtime.deleteOwnPin();
      expect(fixture.runtime.pinGate(null)).assertTrue();
      // sendBatch→逐台入队同批归组
      const ids: string[] = fixture.runtime.sendBatch([makeSpec('fp-a'), makeSpec('fp-b')], fileSources());
      expect(ids.length).assertEqual(2);
      const batchSnapshot: AppSnapshot = fixture.runtime.getSnapshot();
      expect((batchSnapshot.batch as BatchView).total).assertEqual(2);
      expect(batchSnapshot.activeTransfers.length).assertEqual(2);
      fixture.runtime.stop();
    });

    it('terminalSession_cleanedFromCoordinator', 0, async () => {
      const fixture: EngineFixture = new EngineFixture();
      await fixture.runtime.start();
      const established: (sessionId: string, request: IncomingRequest) => void = requireEstablished(fixture.server);
      established('s-clean', makeRequest());
      const handler: ReceiveCoordinator = requireHandler(fixture.runtime);
      expect(handler.machineOf('s-clean') !== null).assertTrue();
      handler.onCompleted('s-clean', savedTwo());
      // 终态+入史（镜像同步）→快照投影清理联动释放会话条目（R5：历史先行无空洞）
      const snapshot: AppSnapshot = fixture.runtime.getSnapshot();
      expect(snapshot.history.length).assertEqual(2);
      expect(snapshot.history[0].terminalState).assertEqual('completed');
      expect(snapshot.activeTransfers.length).assertEqual(0);
      expect(handler.machineOf('s-clean')).assertNull();
      fixture.runtime.stop();
    });

    it('lateCallbackAfterCleanup_stillNoOp', 0, async () => {
      const fixture: EngineFixture = new EngineFixture();
      await fixture.runtime.start();
      const established: (sessionId: string, request: IncomingRequest) => void = requireEstablished(fixture.server);
      established('s-late', makeRequest());
      const handler: ReceiveCoordinator = requireHandler(fixture.runtime);
      handler.onCompleted('s-late', savedTwo());
      fixture.runtime.getSnapshot();
      const historyCount: number = fixture.runtime.getSnapshot().history.length;
      const sequence: number = fixture.hub.lastSequence();
      // C2：清理后迟到回调走未知会话路径静默 no-op——零新增入史/零新增事件
      handler.onProgress('s-late', 'f1', 90);
      handler.onCompleted('s-late', savedTwo());
      handler.onFailed('s-late', 'again');
      handler.onCancelled('s-late');
      expect(handler.machineOf('s-late')).assertNull();
      expect(fixture.runtime.getSnapshot().history.length).assertEqual(historyCount);
      expect(fixture.hub.lastSequence()).assertEqual(sequence);
      fixture.runtime.stop();
    });

    it('outgoingSpecs_cleanedAfterTerminal', 0, async () => {
      const fixture: EngineFixture = new EngineFixture();
      await fixture.runtime.start();
      const retired: string[] = [];
      fixture.runtime.onSessionRetired((sessionId: string): void => {
        retired.push(sessionId);
      });
      const sessionId: string = fixture.runtime.sendOutbound(makeSpec('fp-out'), fileSources());
      fixture.executor.settle(0, true, '');
      await flush();
      // 终态+入史→出站规格索引清理，退役通知恰含该会话（活跃投影已摘）
      const snapshot: AppSnapshot = fixture.runtime.getSnapshot();
      expect(snapshot.history.length).assertEqual(1);
      expect(snapshot.history[0].terminalState).assertEqual('completed');
      expect(snapshot.activeTransfers.length).assertEqual(0);
      expect(retired.includes(sessionId)).assertTrue();
      fixture.runtime.stop();
    });

    it('retrySession_activeNotCleaned', 0, async () => {
      const fixture: EngineFixture = new EngineFixture();
      await fixture.runtime.start();
      const retired: string[] = [];
      fixture.runtime.onSessionRetired((sessionId: string): void => {
        retired.push(sessionId);
      });
      const firstId: string = fixture.runtime.sendOutbound(makeSpec('fp-keep'), fileSources());
      fixture.executor.settle(0, false, 'unauthorized');
      await flush();
      // PIN 弹窗挂起：原会话非终态→不清理不退役（活跃投影不断档，R5 无空洞）
      let snapshot: AppSnapshot = fixture.runtime.getSnapshot();
      expect(snapshot.activeTransfers.length).assertEqual(1);
      expect(snapshot.activeTransfers[0].sessionId).assertEqual(firstId);
      expect(retired.includes(firstId)).assertFalse();
      expect(snapshot.history.length).assertEqual(0);
      // 提交→重试会话承接活跃投影，原会话 superseded 终态→退役；重试活跃期不清
      const resolve: ((outcome: PinPromptOutcome | null) => void) | null = fixture.hooks.resolvePrompt;
      expect(resolve !== null).assertTrue();
      const outcome: PinPromptOutcome = { pin: 'pin-stub', remember: false };
      (resolve as (outcome: PinPromptOutcome | null) => void)(outcome);
      await flush();
      snapshot = fixture.runtime.getSnapshot();
      expect(snapshot.activeTransfers.length).assertEqual(1);
      const retryId: string = snapshot.activeTransfers[0].sessionId;
      expect(retryId !== firstId).assertTrue();
      expect(retired.includes(firstId)).assertTrue();
      expect(retired.includes(retryId)).assertFalse();
      fixture.runtime.stop();
    });

    it('savedRefs_cleanedAfterTerminal', 0, async () => {
      const fixture: EngineFixture = new EngineFixture();
      await fixture.runtime.start();
      // 模拟装配侧 savedRefs/incomingRequests：退役通知驱动终态条目清理
      const savedRefs: Map<string, string> = new Map();
      const incomingRequests: Map<string, string> = new Map();
      fixture.runtime.onSessionRetired((sessionId: string): void => {
        savedRefs.delete(sessionId);
        incomingRequests.delete(sessionId);
      });
      const established: (sessionId: string, request: IncomingRequest) => void = requireEstablished(fixture.server);
      established('s-ref', makeRequest());
      savedRefs.set('s-ref', 'ref');
      incomingRequests.set('s-ref', 'request');
      const handler: ReceiveCoordinator = requireHandler(fixture.runtime);
      handler.onCompleted('s-ref', savedTwo());
      fixture.runtime.getSnapshot();
      expect(savedRefs.has('s-ref')).assertFalse();
      expect(incomingRequests.has('s-ref')).assertFalse();
      fixture.runtime.stop();
    });
  });
}