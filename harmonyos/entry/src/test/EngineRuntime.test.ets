import { describe, it, expect } from '@ohos/hypium';
import { EngineRuntime, EngineParts, EngineHooks, DecisionResolver, RuntimeStatus,
  ManualPeerOutcome, WebShareToggleOutcome, DownloadDirPickOutcome, DownloadDirState } from '../main/ets/runtime/EngineRuntime';
import { WebShareControlFace } from '../main/ets/netstack/WebShareServer';
import { WEB_PIN_ALPHABET, WEB_TOKEN_LENGTH } from '../main/ets/runtime/WebShareLogic';
import { AppSnapshot, BatchView, PeerView, mergeSnapshot, staleSnapshot, resolvedAlias } from '../main/ets/runtime/Snapshot';
import { ReceiveCoordinator } from '../main/ets/runtime/ReceiveCoordinator';
import { OutboundCoordinator, SessionPinSlot, PinPromptOutcome } from '../main/ets/runtime/OutboundCoordinator';
import { HistoryStore } from '../main/ets/store/HistoryStore';
import { PeerStore } from '../main/ets/store/PeerStore';
import { SettingsStore, defaultSettings } from '../main/ets/store/SettingsStore';
import { AppViewModel } from '../main/ets/ui/AppModels';
import { SettingsViewModel } from '../main/ets/ui/viewmodel/SettingsViewModel';
import { AssetPinStore } from '../main/ets/store/AssetPinStore';
import { PeerNote } from '../main/ets/store/StoreSchema';
import { EventHub, EventKind, EngineEvent } from '../main/ets/core/session/EventHub';
import { PeerRegistry, PeerRecord } from '../main/ets/core/discovery/PeerRegistry';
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
import { ClipboardTextImport } from '../main/ets/runtime/ClipboardSync';
import { ScreenshotHit, ScreenshotWatchFace } from '../main/ets/netstack/ScreenshotWatcher';
import { RevealFace, RevealOutcome, RevealTarget } from '../main/ets/netstack/RevealGateway';
import { DownloadDirFace } from '../main/ets/netstack/DownloadDirGateway';

class FakeClock {
  nowMs: number = 0;
}

interface PendingStart {
  sessionId: string;
  resolve: (result: OutboundResult) => void;
}

/** 受控 fake executor：start 返回挂起 Promise（手动 resolve 驱动终态），spec 逐次记录。 */
class ControlledExecutor implements OutboundExecutor {
  starts: PendingStart[] = [];
  specs: OutboundSpec[] = [];

  start(spec: OutboundSpec, sessionId: string): Promise<OutboundResult> {
    this.specs.push(spec);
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

/** fake Web 分享控制件：start/stop 调用计数可观测，startFails 注入启动失败。 */
class FakeWebShareFace implements WebShareControlFace {
  startCalls: number = 0;
  stopCalls: number = 0;
  startFails: boolean = false;
  private running: boolean = false;

  async start(): Promise<void> {
    this.startCalls += 1;
    if (this.startFails) {
      throw new Error('web listen failed');
    }
    this.running = true;
  }

  async stop(): Promise<void> {
    this.stopCalls += 1;
    this.running = false;
  }

  isRunning(): boolean {
    return this.running;
  }
}

/**
 * Web 分享件装配夹具：独立于存量 EngineFixture（存量 fake 构造零改动——
 * Constraint 16），parts 含 webShare 件；其余件与存量夹具同形。
 */
class WebShareFixture {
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
  face: FakeWebShareFace;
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
    this.face = new FakeWebShareFace();
    const parts: EngineParts = {
      identity: { certPem: 'cert-pem', keyPem: 'key-pem', fingerprintHex: 'fp-own' },
      announcerStart: (): Promise<void> => {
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
      sessionPin: this.sessionPin,
      webShare: this.face
    };
    const hooks: EngineHooks = {
      incomingDecide: (request: IncomingRequest): Promise<boolean | null> => {
        this.hooks.decideCalls += 1;
        return Promise.resolve(this.hooks.decideResult);
      },
      pinPrompt: (targetAlias: string, targetFingerprint: string): Promise<PinPromptOutcome | null> => {
        this.hooks.promptCalls += 1;
        return Promise.resolve(null);
      }
    };
    this.runtime = new EngineRuntime(parts, hooks, (): number => this.clock.nowMs);
  }
}

/** fake 截图监视件：start/stop 调用计数可观测，hit/skip 监听持有可注入。 */
class FakeScreenshotFace implements ScreenshotWatchFace {
  startCalls: number = 0;
  stopCalls: number = 0;
  hitListener: ((hit: ScreenshotHit) => void) | null = null;
  skipListener: ((hit: ScreenshotHit, pattern: string) => void) | null = null;
  private running: boolean = false;

  async start(): Promise<void> {
    this.startCalls += 1;
    this.running = true;
  }

  stop(): void {
    this.stopCalls += 1;
    this.running = false;
  }

  isRunning(): boolean {
    return this.running;
  }

  setHitListener(listener: ((hit: ScreenshotHit) => void) | null): void {
    this.hitListener = listener;
  }

  setSkipListener(listener: ((hit: ScreenshotHit, pattern: string) => void) | null): void {
    this.skipListener = listener;
  }
}

/**
 * 截图件装配夹具：独立于存量 EngineFixture（存量 fake 构造零改动——
 * Constraint 16），parts 含 screenshot 件；其余件与存量夹具同形。
 */
class ScreenshotFixture {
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
  face: FakeScreenshotFace;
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
    this.face = new FakeScreenshotFace();
    const parts: EngineParts = {
      identity: { certPem: 'cert-pem', keyPem: 'key-pem', fingerprintHex: 'fp-own' },
      announcerStart: (): Promise<void> => {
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
      sessionPin: this.sessionPin,
      screenshot: this.face
    };
    const hooks: EngineHooks = {
      incomingDecide: (request: IncomingRequest): Promise<boolean | null> => {
        this.hooks.decideCalls += 1;
        return Promise.resolve(this.hooks.decideResult);
      },
      pinPrompt: (targetAlias: string, targetFingerprint: string): Promise<PinPromptOutcome | null> => {
        this.hooks.promptCalls += 1;
        return Promise.resolve(null);
      }
    };
    this.runtime = new EngineRuntime(parts, hooks, (): number => this.clock.nowMs);
  }
}

/** fake 揭示网关：reveal 目标逐次记录，结果可注入（透传凭证）。 */
class FakeRevealFace implements RevealFace {
  targets: RevealTarget[] = [];
  outcome: RevealOutcome = 'opened';

  async reveal(target: RevealTarget): Promise<RevealOutcome> {
    this.targets.push(target);
    return this.outcome;
  }
}

/** fake 授权目录网关：pick 结果/activate 结果可注入，activate 调用 uri 逐次记录。 */
class FakeDownloadDirFace implements DownloadDirFace {
  pickResult: string | null = null;
  activateResult: boolean = true;
  activateThrows: boolean = false;
  activateCalls: string[] = [];

  async pick(): Promise<string | null> {
    return this.pickResult;
  }

  async activate(uri: string): Promise<boolean> {
    this.activateCalls.push(uri);
    if (this.activateThrows) {
      throw new Error('persist_permission_failed');
    }
    return this.activateResult;
  }
}

/**
 * 揭示/授权目录件装配夹具：独立于存量 EngineFixture（存量 fake 构造零改动——
 * Constraint 16），parts 含 reveal/downloadDir 两件；其余件与存量夹具同形。
 */
class GatewayFixture {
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
  reveal: FakeRevealFace;
  dir: FakeDownloadDirFace;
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
    this.reveal = new FakeRevealFace();
    this.dir = new FakeDownloadDirFace();
    const parts: EngineParts = {
      identity: { certPem: 'cert-pem', keyPem: 'key-pem', fingerprintHex: 'fp-own' },
      announcerStart: (): Promise<void> => {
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
      sessionPin: this.sessionPin,
      reveal: this.reveal,
      downloadDir: this.dir
    };
    const hooks: EngineHooks = {
      incomingDecide: (request: IncomingRequest): Promise<boolean | null> => {
        this.hooks.decideCalls += 1;
        return Promise.resolve(this.hooks.decideResult);
      },
      pinPrompt: (targetAlias: string, targetFingerprint: string): Promise<PinPromptOutcome | null> => {
        this.hooks.promptCalls += 1;
        return Promise.resolve(null);
      }
    };
    this.runtime = new EngineRuntime(parts, hooks, (): number => this.clock.nowMs);
  }
}

/** 收向完成历史行构造（揭示消费 sourcePath/fileType 载体）。 */
function revealableRecord(sourcePath: string): HistoryEntryRecord {
  const record: HistoryEntryRecord = {
    direction: 'incoming',
    peerFingerprint: 'fp-sender',
    peerAlias: 'SenderAlias',
    fileName: 'a.txt',
    size: 10,
    finishedAtMs: 1000,
    terminalState: 'completed',
    reason: '',
    sourcePath: sourcePath,
    fileType: 'text/plain'
  };
  return record;
}

/** 截图命中载荷构造（媒体库 URI 形态）。 */
function makeScreenshotHit(): ScreenshotHit {
  const hit: ScreenshotHit = { uri: 'file://media/Photo/7/IMG_0007', displayName: 'Screenshot_2026.png', size: 4096 };
  return hit;
}

/** 截图自动发送目标现势注入：在表+受信任+在线+watch 开+目标指纹选定。 */
function armScreenshotTarget(fixture: ScreenshotFixture): void {
  const peer: DeviceInfo = makeOwnDeviceInfo('fp-target', 'TargetModel', false, 'TargetAlias', 53317);
  fixture.registry.upsert(peer, '192.168.1.4');
  fixture.runtime.setTrusted('fp-target', true);
  const settings: SettingsSnapshot = defaultSettings();
  settings.screenshotWatch = true;
  settings.screenshotTarget = 'fp-target';
  fixture.runtime.saveSettings(settings);
}

/** Web 合成对端请求（B 稿钉值身份：alias 'Web browser'/deviceType 'web'/port 0/protocol 'http'）。 */
function makeWebRequest(): IncomingRequest {
  const sender: DeviceInfo = {
    alias: 'Web browser',
    version: '2.2',
    deviceModel: 'TestAgent/1.0',
    deviceType: 'web',
    fingerprint: 'fp-web-sender',
    port: 0,
    protocol: 'http',
    download: false,
    announce: false
  };
  const files: FileMetadata[] = [
    makeFileMetadata('wf1', 'a.txt', 10, 'application/octet-stream', null, null),
    makeFileMetadata('wf2', 'b.txt', 20, 'application/octet-stream', null, null)
  ];
  const request: IncomingRequest = {
    sender: sender,
    remoteAddress: '192.168.1.50',
    files: files,
    submittedPin: null
  };
  return request;
}

/** 令牌字符集断言（只比对长度/字符集，不回显值本体——Constraint 3）。 */
function tokenCharsetValid(token: string): boolean {
  if (token.length !== WEB_TOKEN_LENGTH) {
    return false;
  }
  for (let i = 0; i < token.length; i++) {
    if (WEB_PIN_ALPHABET.indexOf(token.charAt(i)) < 0) {
      return false;
    }
  }
  return true;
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

/** 出站失败历史行构造（重试资格五要素参数化，反例逐项破坏用）。 */
function failureRecordOf(direction: 'incoming' | 'outgoing', terminalState: string, reason: string,
  sourcePath: string, fingerprint: string): HistoryEntryRecord {
  const record: HistoryEntryRecord = {
    direction: direction,
    peerFingerprint: fingerprint,
    peerAlias: 'TargetAlias',
    fileName: 'a.txt',
    size: 10,
    finishedAtMs: 1000,
    terminalState: terminalState,
    reason: reason,
    sourcePath: sourcePath,
    fileType: 'text/plain'
  };
  return record;
}

/** 重建资格全过的出站失败行（内存规格表空态消费）。 */
function retryableRecord(fingerprint: string): HistoryEntryRecord {
  return failureRecordOf('outgoing', 'failed', 'connection_lost', '/sandbox/a.txt', fingerprint);
}

/** 设备表现势注入（重试重建 target 三元组的 fake 现势源）。 */
function enrollTargetPeer(fixture: EngineFixture): void {
  const peer: DeviceInfo = makeOwnDeviceInfo('fp-target', 'TargetModel', false, 'TargetAlias', 53317);
  fixture.registry.upsert(peer, '192.168.1.4');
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

    it('settingsSnapshot_phase4DefaultsPresent', 0, async () => {
      // fake parts 构造面零回退：既有夹具不动，生产面（defaultSettings→load→快照）
      // 产出九新字段完整默认档（Constraint 16 生产构造面不留 undefined）
      const fixture: EngineFixture = new EngineFixture();
      await fixture.runtime.start();
      const settings: SettingsSnapshot = fixture.runtime.getSnapshot().settings;
      expect(settings.clipboardTextSync).assertTrue();
      expect(settings.clipboardImageSync).assertTrue();
      expect(settings.clipboardTarget).assertEqual('');
      expect(settings.screenshotWatch).assertFalse();
      expect(settings.screenshotTarget).assertEqual('');
      expect((settings.screenshotRules ?? []).length).assertEqual(0);
      expect(settings.webShare).assertFalse();
      expect(settings.webShareToken).assertEqual('');
      expect(settings.downloadDirUri).assertEqual('');
      fixture.runtime.stop();
    });

    it('setAppearance_persistsFullSnapshot', 0, async () => {
      // 外观档持久全量基底：跨域非默认值预置后切档，其余域值不冲掉
      const fixture: EngineFixture = new EngineFixture();
      await fixture.runtime.start();
      const base: SettingsSnapshot = defaultSettings();
      base.alias = '自定义别名';
      base.screenshotWatch = true;
      base.webShareToken = 'abcd2345';
      fixture.runtime.saveSettings(base);
      await flush();
      const model: AppViewModel = new AppViewModel();
      model.applySnapshot(fixture.runtime.getSnapshot());
      const vm: SettingsViewModel = new SettingsViewModel();
      vm.setAppearance(model, fixture.runtime, 'dark');
      await flush();
      const settings: SettingsSnapshot = fixture.runtime.getSnapshot().settings;
      expect(settings.appearance).assertEqual('dark');
      expect(settings.alias).assertEqual('自定义别名');
      expect(settings.screenshotWatch).assertTrue();
      expect(settings.webShareToken).assertEqual('abcd2345');
      expect(settings.gate).assertEqual(AccessGate.ASK);
      expect(settings.language).assertEqual('zh_CN');
      // 持久面同值（preferences 内存形态 save→load 往返）
      expect((await fixture.settings.load()).appearance).assertEqual('dark');
      fixture.runtime.stop();
    });

    it('setAppearance_engineNullNoop', 0, () => {
      // dispatch null 早退不炸（设置动作空引擎兜底，setLanguage 同构）
      const model: AppViewModel = new AppViewModel();
      const vm: SettingsViewModel = new SettingsViewModel();
      vm.setAppearance(model, null, 'dark');
      expect(model.snapshot).assertNull();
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

    it('retrySessionForHistory_zeroSideEffects', 0, async () => {
      const fixture: EngineFixture = new EngineFixture();
      await fixture.runtime.start();
      enrollTargetPeer(fixture);
      const record: HistoryEntryRecord = retryableRecord('fp-target');
      const events: EngineEvent[] = [];
      fixture.hub.subscribe((event: EngineEvent): void => {
        events.push(event);
      });
      const sequenceBefore: number = fixture.hub.lastSequence();
      const historyBefore: number = fixture.runtime.getSnapshot().history.length;
      // C1 使能查询零副作用：渲染期高频消费连调 3 次，引擎状态与调 0 次全同
      expect(fixture.runtime.retrySessionForHistory(record)).assertEqual('');
      expect(fixture.runtime.retrySessionForHistory(record)).assertEqual('');
      expect(fixture.runtime.retrySessionForHistory(record)).assertEqual('');
      // 零入队零建会话（executor.start 恒未被调）
      expect(fixture.executor.starts.length).assertEqual(0);
      expect(fixture.executor.specs.length).assertEqual(0);
      // 零事件（序号不动）+零落库（历史镜像不动）
      expect(events.length).assertEqual(0);
      expect(fixture.hub.lastSequence()).assertEqual(sequenceBefore);
      expect(fixture.runtime.getSnapshot().history.length).assertEqual(historyBefore);
      // retrySpecs 表不变（仍空——使能查询不建规格不入表）
      const coordinator: OutboundCoordinator | null = fixture.runtime.outboundHandler();
      expect(coordinator !== null).assertTrue();
      expect((coordinator as OutboundCoordinator).retrySessionFor('fp-target', 'a.txt', 'connection_lost')).assertNull();
      fixture.runtime.stop();
    });

    it('retrySessionForHistory_rebuildEligibleReturnsPlaceholder', 0, async () => {
      const fixture: EngineFixture = new EngineFixture();
      await fixture.runtime.start();
      enrollTargetPeer(fixture);
      // 内存未命中+重建资格全过→'' 占位（非 null；重建 sessionId 由执行面生成）
      const result: string | null = fixture.runtime.retrySessionForHistory(retryableRecord('fp-target'));
      expect(result !== null).assertTrue();
      expect(result).assertEqual('');
      fixture.runtime.stop();
    });

    it('retrySessionForHistory_notEligibleReturnsNull', 0, async () => {
      const fixture: EngineFixture = new EngineFixture();
      await fixture.runtime.start();
      enrollTargetPeer(fixture);
      // 五反例：incoming/非 failed/file_not_found/sourcePath 空/peer 不在表
      expect(fixture.runtime.retrySessionForHistory(
        failureRecordOf('incoming', 'failed', 'connection_lost', '/sandbox/a.txt', 'fp-target'))).assertNull();
      expect(fixture.runtime.retrySessionForHistory(
        failureRecordOf('outgoing', 'completed', '', '/sandbox/a.txt', 'fp-target'))).assertNull();
      expect(fixture.runtime.retrySessionForHistory(
        failureRecordOf('outgoing', 'failed', 'file_not_found', '/sandbox/a.txt', 'fp-target'))).assertNull();
      expect(fixture.runtime.retrySessionForHistory(
        failureRecordOf('outgoing', 'failed', 'connection_lost', '', 'fp-target'))).assertNull();
      expect(fixture.runtime.retrySessionForHistory(
        failureRecordOf('outgoing', 'failed', 'connection_lost', '/sandbox/a.txt', 'fp-ghost'))).assertNull();
      fixture.runtime.stop();
    });

    it('retryFromHistory_rebuildsSpecViaRegistry', 0, async () => {
      const fixture: EngineFixture = new EngineFixture();
      await fixture.runtime.start();
      enrollTargetPeer(fixture);
      const note: PeerNote = { fingerprint: 'fp-target', noteAlias: '备注名', manual: false, address: '', port: 0 };
      fixture.runtime.upsertNote(note);
      // 无内存 retrySpecs（重启后形态）+registry get 在表→重建入队返新 sessionId
      const newId: string | null = fixture.runtime.retryFromHistory(retryableRecord('fp-target'));
      expect(newId !== null).assertTrue();
      const sessionId: string = newId as string;
      expect(sessionId.length > 0).assertTrue();
      expect(fixture.executor.starts.length).assertEqual(1);
      const spec: OutboundSpec = fixture.executor.specs[0];
      // 单文件 spec 等值（fileName/size/fileType 透传历史行）
      expect(spec.files.length).assertEqual(1);
      expect(spec.files[0].id).assertEqual('retry');
      expect(spec.files[0].fileName).assertEqual('a.txt');
      expect(spec.files[0].size).assertEqual(10);
      expect(spec.files[0].fileType).assertEqual('text/plain');
      expect(spec.targetFingerprint).assertEqual('fp-target');
      expect(spec.pinPromptPolicy).assertEqual(PinPromptPolicy.PROMPT);
      // target 三元组钉值（I7）：与 registry/notes 注入现势全等
      const peerRecord: PeerRecord | null = fixture.registry.get('fp-target');
      expect(peerRecord !== null).assertTrue();
      expect(spec.targetAddress).assertEqual((peerRecord as PeerRecord).address);
      expect(spec.targetPort).assertEqual((peerRecord as PeerRecord).info.port);
      let view: PeerView | null = null;
      for (const candidate of fixture.runtime.listPeers()) {
        if (candidate.fingerprint === 'fp-target') {
          view = candidate;
        }
      }
      expect(view !== null).assertTrue();
      expect(spec.targetAlias).assertEqual(resolvedAlias(view as PeerView));
      expect(spec.targetAlias).assertEqual('备注名');
      // fileSources 源路径等值（历史 sourcePath→retry 键）
      const coordinator: OutboundCoordinator | null = fixture.runtime.outboundHandler();
      expect(coordinator !== null).assertTrue();
      const sources: Record<string, string> | null = (coordinator as OutboundCoordinator).fileSourcesOf(sessionId);
      expect(sources !== null).assertTrue();
      expect((sources as Record<string, string>)['retry']).assertEqual('/sandbox/a.txt');
      // 活跃投影承接（入队通知登记规格索引）
      const snapshot: AppSnapshot = fixture.runtime.getSnapshot();
      expect(snapshot.activeTransfers.length).assertEqual(1);
      expect(snapshot.activeTransfers[0].sessionId).assertEqual(sessionId);
      fixture.runtime.stop();
    });

    it('retryFromHistory_inMemorySpecPrefersRetryOutbound', 0, async () => {
      const fixture: EngineFixture = new EngineFixture();
      await fixture.runtime.start();
      const sessionId: string = fixture.runtime.sendOutbound(makeSpec('fp-target'), fileSources());
      fixture.executor.settle(0, false, 'connection_lost');
      await flush();
      let failed: HistoryEntryRecord | null = null;
      for (const record of fixture.runtime.getSnapshot().history) {
        if (record.terminalState === 'failed') {
          failed = record;
        }
      }
      expect(failed !== null).assertTrue();
      // 内存表命中→走 retryOutbound 既有语义（不重建：原 spec 对象重入队）
      const newId: string | null = fixture.runtime.retryFromHistory(failed as HistoryEntryRecord);
      expect(newId !== null).assertTrue();
      expect((newId as string) !== sessionId).assertTrue();
      expect(fixture.executor.starts.length).assertEqual(2);
      expect(fixture.executor.specs[1] === fixture.executor.specs[0]).assertTrue();
      // 投影索引继承（引擎 retryOutbound 登记新会话规格）
      const snapshot: AppSnapshot = fixture.runtime.getSnapshot();
      expect(snapshot.activeTransfers.length).assertEqual(1);
      expect(snapshot.activeTransfers[0].sessionId).assertEqual(newId as string);
      const coordinator: OutboundCoordinator | null = fixture.runtime.outboundHandler();
      expect(coordinator !== null).assertTrue();
      const sources: Record<string, string> | null = (coordinator as OutboundCoordinator).fileSourcesOf(newId as string);
      expect(sources !== null).assertTrue();
      expect((sources as Record<string, string>)['f1']).assertEqual('/sandbox/a.txt');
      fixture.runtime.stop();
    });

    it('retryFromHistory_singleClickExactlyOneEnqueue', 0, async () => {
      const fixture: EngineFixture = new EngineFixture();
      await fixture.runtime.start();
      enrollTargetPeer(fixture);
      const record: HistoryEntryRecord = retryableRecord('fp-target');
      // 重建路径点击一次→enqueueOutbound 恰一次（计数=1，非 0 非 2）
      const firstId: string | null = fixture.runtime.retryFromHistory(record);
      expect(firstId !== null).assertTrue();
      expect(fixture.executor.starts.length).assertEqual(1);
      // 重建会话可重试失败→retrySpecs 已有新会话
      fixture.executor.settle(0, false, 'connection_lost');
      await flush();
      // 同 record 第二次点击→走内存命中不重复重建（原 spec 对象重入队）
      const secondId: string | null = fixture.runtime.retryFromHistory(record);
      expect(secondId !== null).assertTrue();
      expect((secondId as string) !== (firstId as string)).assertTrue();
      expect(fixture.executor.starts.length).assertEqual(2);
      expect(fixture.executor.specs[1] === fixture.executor.specs[0]).assertTrue();
      fixture.runtime.stop();
    });

    it('retryFromHistory_peerMissingReturnsNull', 0, async () => {
      const fixture: EngineFixture = new EngineFixture();
      await fixture.runtime.start();
      // registry get→null（设备不在表）→返回 null 零入队
      expect(fixture.runtime.retryFromHistory(retryableRecord('fp-target'))).assertNull();
      expect(fixture.executor.starts.length).assertEqual(0);
      fixture.runtime.stop();
    });

    it('retryFromHistory_notEligibleRejected', 0, async () => {
      const fixture: EngineFixture = new EngineFixture();
      await fixture.runtime.start();
      enrollTargetPeer(fixture);
      // 使能五反例同口径→null 零入队
      expect(fixture.runtime.retryFromHistory(
        failureRecordOf('incoming', 'failed', 'connection_lost', '/sandbox/a.txt', 'fp-target'))).assertNull();
      expect(fixture.runtime.retryFromHistory(
        failureRecordOf('outgoing', 'completed', '', '/sandbox/a.txt', 'fp-target'))).assertNull();
      expect(fixture.runtime.retryFromHistory(
        failureRecordOf('outgoing', 'failed', 'file_not_found', '/sandbox/a.txt', 'fp-target'))).assertNull();
      expect(fixture.runtime.retryFromHistory(
        failureRecordOf('outgoing', 'failed', 'connection_lost', '', 'fp-target'))).assertNull();
      expect(fixture.runtime.retryFromHistory(
        failureRecordOf('outgoing', 'failed', 'connection_lost', '/sandbox/a.txt', 'fp-ghost'))).assertNull();
      expect(fixture.executor.starts.length).assertEqual(0);
      fixture.runtime.stop();
    });

    it('retryFromHistory_unknownFileTypeFallsBack', 0, async () => {
      const fixture: EngineFixture = new EngineFixture();
      await fixture.runtime.start();
      enrollTargetPeer(fixture);
      // fileType ''→application/octet-stream 兜底
      const emptyType: HistoryEntryRecord = retryableRecord('fp-target');
      emptyType.fileType = '';
      const firstId: string | null = fixture.runtime.retryFromHistory(emptyType);
      expect(firstId !== null).assertTrue();
      expect(fixture.executor.specs[0].files[0].fileType).assertEqual('application/octet-stream');
      // fileType 缺省（旧记录 undefined）同兜底
      const legacy: HistoryEntryRecord = {
        direction: 'outgoing', peerFingerprint: 'fp-target', peerAlias: 'TargetAlias',
        fileName: 'a.txt', size: 10, finishedAtMs: 1000, terminalState: 'failed',
        reason: 'connection_lost', sourcePath: '/sandbox/a.txt'
      };
      const secondId: string | null = fixture.runtime.retryFromHistory(legacy);
      expect(secondId !== null).assertTrue();
      expect(fixture.executor.specs[1].files[0].fileType).assertEqual('application/octet-stream');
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

    it('clipboardAbsent_receiveChainUnchanged', 0, async () => {
      // Constraint 16 引擎级凭证：clipboard 件缺省（存量 fake 构造零改动）——
      // 写回自动化不生效，接收链终态入史/摘表语义与旧完全一致
      const fixture: EngineFixture = new EngineFixture();
      await fixture.runtime.start();
      const events: string[] = [];
      fixture.hub.subscribe((event: EngineEvent): void => {
        events.push(event.payload);
      });
      const established: (sessionId: string, request: IncomingRequest) => void = requireEstablished(fixture.server);
      established('s-clip', makeRequest());
      const handler: ReceiveCoordinator = requireHandler(fixture.runtime);
      handler.onCompleted('s-clip', savedTwo());
      await flush();
      const snapshot: AppSnapshot = fixture.runtime.getSnapshot();
      expect(snapshot.history.length).assertEqual(2);
      expect(snapshot.history[0].terminalState).assertEqual('completed');
      expect(snapshot.activeTransfers.length).assertEqual(0);
      // 零剪贴板事件（件 null 写回容错跳过）
      let clipboardEvent: boolean = false;
      for (const payload of events) {
        if (payload.startsWith('clipboard:')) {
          clipboardEvent = true;
        }
      }
      expect(clipboardEvent).assertFalse();
      // 粘贴导入动作件 null→clipboard_unavailable
      const text: ClipboardTextImport = await fixture.runtime.importClipboardText();
      expect(text.ok).assertFalse();
      expect(text.rejectReason).assertEqual('clipboard_unavailable');
      fixture.runtime.stop();
    });

    it('toggleWebShare_startStopFlow', 0, async () => {
      const fixture: WebShareFixture = new WebShareFixture();
      await fixture.runtime.start();
      const events: EngineEvent[] = [];
      fixture.hub.subscribe((event: EngineEvent): void => {
        events.push(event);
      });
      // 开：face.start 被调+settings.webShare=true+持久面写入+config_changed
      const on: WebShareToggleOutcome = await fixture.runtime.toggleWebShare(true);
      expect(on.ok).assertTrue();
      expect(on.reason).assertEqual('');
      expect(fixture.face.startCalls).assertEqual(1);
      expect(fixture.face.isRunning()).assertTrue();
      expect(fixture.runtime.getSnapshot().settings.webShare).assertTrue();
      let configSeen: boolean = false;
      for (const event of events) {
        if (event.kind === EventKind.CONFIG_CHANGED && event.payload === 'config:webshare') {
          configSeen = true;
        }
      }
      expect(configSeen).assertTrue();
      await flush();
      expect((await fixture.settings.load()).webShare).assertTrue();
      // 关：face.stop 被调+false 持久
      const off: WebShareToggleOutcome = await fixture.runtime.toggleWebShare(false);
      expect(off.ok).assertTrue();
      expect(fixture.face.stopCalls).assertEqual(1);
      expect(fixture.face.isRunning()).assertFalse();
      expect(fixture.runtime.getSnapshot().settings.webShare).assertFalse();
      await flush();
      expect((await fixture.settings.load()).webShare).assertFalse();
      fixture.runtime.stop();
    });

    it('toggleWebShare_startFailureRollsBack', 0, async () => {
      const fixture: WebShareFixture = new WebShareFixture();
      await fixture.runtime.start();
      fixture.face.startFails = true;
      const result: WebShareToggleOutcome = await fixture.runtime.toggleWebShare(true);
      // 启动失败：ok=false+reason 透传+设置回滚（webShare 与按需令牌同回滚）
      expect(result.ok).assertFalse();
      expect(result.reason.length > 0).assertTrue();
      expect(fixture.runtime.getSnapshot().settings.webShare).assertFalse();
      expect(fixture.runtime.getSnapshot().settings.webShareToken).assertEqual('');
      expect(fixture.face.isRunning()).assertFalse();
      await flush();
      expect((await fixture.settings.load()).webShare).assertFalse();
      fixture.runtime.stop();
    });

    it('toggleWebShare_enablesPinTokenOnDemand', 0, async () => {
      const fixture: WebShareFixture = new WebShareFixture();
      await fixture.runtime.start();
      expect(fixture.runtime.getSnapshot().settings.webShareToken).assertEqual('');
      await fixture.runtime.toggleWebShare(true);
      // 令牌空时开→自动生成 8 位无歧义令牌（只断言长度/字符集/等值，不回显值）
      const token: string = fixture.runtime.getSnapshot().settings.webShareToken ?? '';
      expect(tokenCharsetValid(token)).assertTrue();
      await flush();
      expect((await fixture.settings.load()).webShareToken).assertEqual(token);
      fixture.runtime.stop();
    });

    it('regenerateToken_invalidatesOld', 0, async () => {
      const fixture: WebShareFixture = new WebShareFixture();
      await fixture.runtime.start();
      await fixture.runtime.toggleWebShare(true);
      const old: string = fixture.runtime.getSnapshot().settings.webShareToken ?? '';
      const events: EngineEvent[] = [];
      fixture.hub.subscribe((event: EngineEvent): void => {
        events.push(event);
      });
      const fresh: string = fixture.runtime.regenerateWebShareToken();
      // 旧链接失效：新≠旧+长度字符集合规+持久+config_changed
      expect(fresh !== old).assertTrue();
      expect(tokenCharsetValid(fresh)).assertTrue();
      expect(fixture.runtime.getSnapshot().settings.webShareToken).assertEqual(fresh);
      let configSeen: boolean = false;
      for (const event of events) {
        if (event.kind === EventKind.CONFIG_CHANGED && event.payload === 'config:webshare') {
          configSeen = true;
        }
      }
      expect(configSeen).assertTrue();
      await flush();
      expect((await fixture.settings.load()).webShareToken).assertEqual(fresh);
      fixture.runtime.stop();
      // 口令关态（token 空）调用先开后生成：产出非空 8 位令牌即口令门生效
      const offFixture: WebShareFixture = new WebShareFixture();
      await offFixture.runtime.start();
      expect(offFixture.runtime.getSnapshot().settings.webShareToken).assertEqual('');
      const fromOff: string = offFixture.runtime.regenerateWebShareToken();
      expect(tokenCharsetValid(fromOff)).assertTrue();
      expect(offFixture.runtime.getSnapshot().settings.webShareToken).assertEqual(fromOff);
      offFixture.runtime.stop();
    });

    it('saveSettings_webShareDeltaDrivesFace', 0, async () => {
      const fixture: WebShareFixture = new WebShareFixture();
      await fixture.runtime.start();
      await fixture.runtime.toggleWebShare(true);
      expect(fixture.face.startCalls).assertEqual(1);
      const current: SettingsSnapshot = fixture.runtime.getSnapshot().settings;
      // true→false 差量→face.stop 被调
      const offSettings: SettingsSnapshot = {
        gate: current.gate,
        notifyRequest: current.notifyRequest,
        notifyComplete: current.notifyComplete,
        notifyFail: current.notifyFail,
        alias: current.alias,
        language: current.language,
        webShare: false,
        webShareToken: current.webShareToken ?? ''
      };
      fixture.runtime.saveSettings(offSettings);
      expect(fixture.face.stopCalls).assertEqual(1);
      // 同值再存零差量→face 零额外调用
      fixture.runtime.saveSettings(offSettings);
      expect(fixture.face.stopCalls).assertEqual(1);
      expect(fixture.face.startCalls).assertEqual(1);
      // false→true 差量→face.start 被调
      const onSettings: SettingsSnapshot = {
        gate: current.gate,
        notifyRequest: current.notifyRequest,
        notifyComplete: current.notifyComplete,
        notifyFail: current.notifyFail,
        alias: current.alias,
        language: current.language,
        webShare: true,
        webShareToken: current.webShareToken ?? ''
      };
      fixture.runtime.saveSettings(onSettings);
      expect(fixture.face.startCalls).assertEqual(2);
      fixture.runtime.stop();
    });

    it('webSharePersistedOn_bootStartsFace', 0, async () => {
      // 启停持久语义：重启装载 webShare=true→装配启动期 face.start（监听生命周期=开启期间）
      const fixture: WebShareFixture = new WebShareFixture();
      const persisted: SettingsSnapshot = defaultSettings();
      persisted.webShare = true;
      await fixture.settings.save(persisted);
      await fixture.runtime.start();
      expect(fixture.face.startCalls).assertEqual(1);
      expect(fixture.face.isRunning()).assertTrue();
      expect(fixture.runtime.getSnapshot().settings.webShare).assertTrue();
      fixture.runtime.stop();
    });

    it('webAuthorize_offGateRejectsNoUiBridge', 0, async () => {
      const fixture: WebShareFixture = new WebShareFixture();
      await fixture.runtime.start();
      fixture.runtime.setGate(AccessGate.OFF);
      // C2：OFF 档恒拒——四档评估先行直返 REJECT，UI 决策桥零调用
      const result: AuthorizationResult = requireResult(await fixture.runtime.webAuthorize('web-off', makeWebRequest()));
      expect(result.decision).assertEqual(AuthorizationDecision.REJECT);
      expect(result.acceptedFiles.length).assertEqual(0);
      expect(fixture.hooks.decideCalls).assertEqual(0);
      fixture.runtime.stop();
    });

    it('webAuthorize_trustedOnlyUntrustedRejects', 0, async () => {
      const fixture: WebShareFixture = new WebShareFixture();
      await fixture.runtime.start();
      fixture.runtime.setGate(AccessGate.TRUSTED_ONLY);
      // C2：白名单档未信任 Web 合成对端→REJECT+零 UI 桥（白名单档不失效）
      const result: AuthorizationResult = requireResult(await fixture.runtime.webAuthorize('web-trusted', makeWebRequest()));
      expect(result.decision).assertEqual(AuthorizationDecision.REJECT);
      expect(result.acceptedFiles.length).assertEqual(0);
      expect(fixture.hooks.decideCalls).assertEqual(0);
      fixture.runtime.stop();
    });

    it('webAuthorize_fullAccessAllowsDirectly', 0, async () => {
      const fixture: WebShareFixture = new WebShareFixture();
      await fixture.runtime.start();
      fixture.runtime.setGate(AccessGate.FULL_ACCESS);
      // C2：直放行零 UI 桥——ACCEPT+acceptedFiles 全量逐文件 token
      const request: IncomingRequest = makeWebRequest();
      const result: AuthorizationResult = requireResult(await fixture.runtime.webAuthorize('web-full', request));
      expect(result.decision).assertEqual(AuthorizationDecision.ACCEPT);
      expect(result.acceptedFiles.length).assertEqual(request.files.length);
      for (const file of result.acceptedFiles) {
        expect(file.token.length > 0).assertTrue();
      }
      expect(fixture.hooks.decideCalls).assertEqual(0);
      fixture.runtime.stop();
    });

    it('webAuthorize_askGateRoutesUiBridge', 0, async () => {
      const fixture: WebShareFixture = new WebShareFixture();
      await fixture.runtime.start();
      fixture.runtime.setGate(AccessGate.ASK);
      fixture.hooks.decideResult = true;
      // C2：仅 AWAIT_DECISION 挂 UI 决策桥——incomingDecide 恰一次+decide true→ACCEPT
      const result: AuthorizationResult = requireResult(await fixture.runtime.webAuthorize('web-ask', makeWebRequest()));
      expect(result.decision).assertEqual(AuthorizationDecision.ACCEPT);
      expect(result.acceptedFiles.length).assertEqual(2);
      expect(fixture.hooks.decideCalls).assertEqual(1);
      fixture.runtime.stop();
    });

    it('webAuthorize_askUserRejectReturnsReject', 0, async () => {
      const fixture: WebShareFixture = new WebShareFixture();
      await fixture.runtime.start();
      fixture.runtime.setGate(AccessGate.ASK);
      fixture.hooks.decideResult = false;
      // 用户拒绝透传：REJECT 空集（入史由服务器 deps.declined 统一）
      const result: AuthorizationResult = requireResult(await fixture.runtime.webAuthorize('web-reject', makeWebRequest()));
      expect(result.decision).assertEqual(AuthorizationDecision.REJECT);
      expect(result.acceptedFiles.length).assertEqual(0);
      expect(fixture.hooks.decideCalls).assertEqual(1);
      fixture.runtime.stop();
    });

    it('webSession_lifecycleThroughEngineHooks', 0, async () => {
      // C3：web- 前缀会话与 TLS 通道共用登记/进度/收尾链（id 前缀隔离互不串）
      const fixture: WebShareFixture = new WebShareFixture();
      await fixture.runtime.start();
      const established: (sessionId: string, request: IncomingRequest) => void = requireEstablished(fixture.server);
      established('web-life', makeWebRequest());
      const handler: ReceiveCoordinator = requireHandler(fixture.runtime);
      const machine: TransferMachine | null = handler.machineOf('web-life');
      expect(machine !== null).assertTrue();
      expect((machine as TransferMachine).sessionState()).assertEqual(TransferSessionState.QUEUED);
      handler.onProgress('web-life', 'wf1', 50);
      expect((machine as TransferMachine).sessionState()).assertEqual(TransferSessionState.TRANSFERRING);
      // 未登记会话 settle 恒 no-op（零入史零事件）
      const historyBefore: number = fixture.runtime.getSnapshot().history.length;
      const sequenceBefore: number = fixture.hub.lastSequence();
      handler.onCompleted('web-ghost', savedTwo());
      expect(fixture.runtime.getSnapshot().history.length).assertEqual(historyBefore);
      expect(fixture.hub.lastSequence()).assertEqual(sequenceBefore);
      // onProgress(100) 先行再 settle completed（settleUpload 时序同构）
      handler.onProgress('web-life', 'wf1', 100);
      const saved: SavedFileSummary[] = [
        { fileId: 'wf1', fileName: 'a.txt', finalPath: '/dl/a.txt', size: 10, sha256Hex: 'aa' },
        { fileId: 'wf2', fileName: 'b.txt', finalPath: '/dl/b.txt', size: 20, sha256Hex: 'bb' }
      ];
      handler.onCompleted('web-life', saved);
      const snapshot: AppSnapshot = fixture.runtime.getSnapshot();
      expect(snapshot.history.length).assertEqual(2);
      expect(snapshot.history[0].terminalState).assertEqual('completed');
      expect(snapshot.history[0].direction).assertEqual('incoming');
      expect(snapshot.activeTransfers.length).assertEqual(0);
      fixture.runtime.stop();
    });

    it('sendScreenshot_targetMissingDrops', 0, async () => {
      const fixture: ScreenshotFixture = new ScreenshotFixture();
      await fixture.runtime.start();
      const events: string[] = [];
      fixture.hub.subscribe((event: EngineEvent): void => {
        events.push(event.payload);
      });
      const hit: ScreenshotHit = makeScreenshotHit();
      // 默认档 watch 关→目标 null：零出站（executor.start 未被调）+drop 事件入流
      expect(fixture.runtime.sendScreenshot(hit)).assertNull();
      expect(fixture.executor.starts.length).assertEqual(0);
      expect(events).assertContain('screenshot:dropped:no_target');
      // F3 目标三缺一：watch 开+目标选定但对端未受信任→drop
      const peer: DeviceInfo = makeOwnDeviceInfo('fp-target', 'TargetModel', false, 'TargetAlias', 53317);
      fixture.registry.upsert(peer, '192.168.1.4');
      const settings: SettingsSnapshot = defaultSettings();
      settings.screenshotWatch = true;
      settings.screenshotTarget = 'fp-target';
      fixture.runtime.saveSettings(settings);
      expect(fixture.runtime.sendScreenshot(hit)).assertNull();
      // 受信任但离线（lastSeen 超在线阈值）→drop
      fixture.runtime.setTrusted('fp-target', true);
      fixture.clock.nowMs = 90001;
      expect(fixture.runtime.sendScreenshot(hit)).assertNull();
      expect(fixture.executor.starts.length).assertEqual(0);
      expect(fixture.executor.specs.length).assertEqual(0);
      fixture.runtime.stop();
    });

    it('sendScreenshot_enqueuesSingleFileSpec', 0, async () => {
      const fixture: ScreenshotFixture = new ScreenshotFixture();
      await fixture.runtime.start();
      armScreenshotTarget(fixture);
      const note: PeerNote = { fingerprint: 'fp-target', noteAlias: '备注名', manual: false, address: '', port: 0 };
      fixture.runtime.upsertNote(note);
      const events: string[] = [];
      fixture.hub.subscribe((event: EngineEvent): void => {
        events.push(event.payload);
      });
      const hit: ScreenshotHit = makeScreenshotHit();
      const sessionId: string | null = fixture.runtime.sendScreenshot(hit);
      expect(sessionId !== null).assertTrue();
      expect(fixture.executor.starts.length).assertEqual(1);
      const spec: OutboundSpec = fixture.executor.specs[0];
      // 单文件 spec 等值（id='screenshot'/displayName/size/'image/png'/preview 不填）
      expect(spec.files.length).assertEqual(1);
      expect(spec.files[0].id).assertEqual('screenshot');
      expect(spec.files[0].fileName).assertEqual(hit.displayName);
      expect(spec.files[0].size).assertEqual(hit.size);
      expect(spec.files[0].fileType).assertEqual('image/png');
      expect(spec.files[0].preview).assertNull();
      expect(spec.targetFingerprint).assertEqual('fp-target');
      expect(spec.pinPromptPolicy).assertEqual(PinPromptPolicy.PROMPT);
      // target 三元组钉值（I7，与重试重建分支同形）：peerViews 对位项现势全等
      let view: PeerView | null = null;
      for (const candidate of fixture.runtime.listPeers()) {
        if (candidate.fingerprint === 'fp-target') {
          view = candidate;
        }
      }
      expect(view !== null).assertTrue();
      expect(spec.targetAddress).assertEqual((view as PeerView).address);
      expect(spec.targetPort).assertEqual((view as PeerView).port);
      expect(spec.targetAlias).assertEqual(resolvedAlias(view as PeerView));
      expect(spec.targetAlias).assertEqual('备注名');
      // fileSources 含 hit.uri（screenshot 键——出站 readFileChunk 数据源）
      const coordinator: OutboundCoordinator | null = fixture.runtime.outboundHandler();
      expect(coordinator !== null).assertTrue();
      const sources: Record<string, string> | null =
        (coordinator as OutboundCoordinator).fileSourcesOf(sessionId as string);
      expect(sources !== null).assertTrue();
      expect((sources as Record<string, string>)['screenshot']).assertEqual(hit.uri);
      // autosent 事件携 sessionId（payload 零内容零 PIN）
      expect(events).assertContain(`screenshot:autosent:${sessionId as string}`);
      fixture.runtime.stop();
    });

    it('screenshotWatchToggle_drivesFace', 0, async () => {
      const fixture: ScreenshotFixture = new ScreenshotFixture();
      await fixture.runtime.start();
      expect(fixture.face.startCalls).assertEqual(0);
      // 开：saveSettings watch 差量→face.start
      const on: SettingsSnapshot = defaultSettings();
      on.screenshotWatch = true;
      fixture.runtime.saveSettings(on);
      expect(fixture.face.startCalls).assertEqual(1);
      expect(fixture.face.isRunning()).assertTrue();
      // 同值再存零差量→零额外调用
      fixture.runtime.saveSettings(on);
      expect(fixture.face.startCalls).assertEqual(1);
      // 关：差量→face.stop
      const off: SettingsSnapshot = defaultSettings();
      off.screenshotWatch = false;
      fixture.runtime.saveSettings(off);
      expect(fixture.face.stopCalls).assertEqual(1);
      expect(fixture.face.isRunning()).assertFalse();
      fixture.runtime.stop();
    });

    it('screenshotWatchPersistedOn_bootStartsFace', 0, async () => {
      // 启停持久语义：重启装载 screenshotWatch=true→装配启动期 face.start
      const fixture: ScreenshotFixture = new ScreenshotFixture();
      const persisted: SettingsSnapshot = defaultSettings();
      persisted.screenshotWatch = true;
      await fixture.settings.save(persisted);
      await fixture.runtime.start();
      expect(fixture.face.startCalls).assertEqual(1);
      expect(fixture.face.isRunning()).assertTrue();
      fixture.runtime.stop();
    });

    it('recordScreenshotExcluded_writesActivity', 0, async () => {
      const fixture: ScreenshotFixture = new ScreenshotFixture();
      await fixture.runtime.start();
      const events: string[] = [];
      fixture.hub.subscribe((event: EngineEvent): void => {
        events.push(event.payload);
      });
      const hit: ScreenshotHit = makeScreenshotHit();
      fixture.runtime.recordScreenshotExcluded(hit);
      // A 稿 S10「记一笔活动」：outgoing/cancelled/screenshot_excluded/fileName/size
      const snapshot: AppSnapshot = fixture.runtime.getSnapshot();
      expect(snapshot.history.length).assertEqual(1);
      const record: HistoryEntryRecord = snapshot.history[0];
      expect(record.direction).assertEqual('outgoing');
      expect(record.terminalState).assertEqual('cancelled');
      expect(record.reason).assertEqual('screenshot_excluded');
      expect(record.fileName).assertEqual(hit.displayName);
      expect(record.size).assertEqual(hit.size);
      expect(record.sourcePath).assertEqual(hit.uri);
      expect(events).assertContain('history:appended');
      // 零出站（排除跳过不建会话）
      expect(fixture.executor.starts.length).assertEqual(0);
      // 异步落库落定（镜像真值面+持久面一致）
      await flush();
      expect((await fixture.history.queryRecent('outgoing', 10)).length).assertEqual(1);
      fixture.runtime.stop();
    });

    it('revealDelegatesByRecord', 0, async () => {
      const fixture: GatewayFixture = new GatewayFixture();
      await fixture.runtime.start();
      const record: HistoryEntryRecord = revealableRecord('/dl/a.txt');
      // sourcePath 非空→face.reveal 收 RevealTarget 等值+返回透传
      const opened: RevealOutcome = await fixture.runtime.revealHistoryEntry(record);
      expect(opened).assertEqual('opened');
      expect(fixture.reveal.targets.length).assertEqual(1);
      expect(fixture.reveal.targets[0].path).assertEqual('/dl/a.txt');
      expect(fixture.reveal.targets[0].fileType).assertEqual('text/plain');
      fixture.reveal.outcome = 'fellBackToManager';
      expect(await fixture.runtime.revealHistoryEntry(record)).assertEqual('fellBackToManager');
      fixture.reveal.outcome = 'unavailable';
      expect(await fixture.runtime.revealHistoryEntry(record)).assertEqual('unavailable');
      // sourcePath 空→unavailable 零 face 调用
      const empty: HistoryEntryRecord = revealableRecord('');
      expect(await fixture.runtime.revealHistoryEntry(empty)).assertEqual('unavailable');
      // sourcePath 缺省（旧记录 undefined）同口径
      const legacy: HistoryEntryRecord = {
        direction: 'incoming', peerFingerprint: 'fp-sender', peerAlias: 'SenderAlias',
        fileName: 'a.txt', size: 10, finishedAtMs: 1000, terminalState: 'completed', reason: ''
      };
      expect(await fixture.runtime.revealHistoryEntry(legacy)).assertEqual('unavailable');
      expect(fixture.reveal.targets.length).assertEqual(3);
      fixture.runtime.stop();
      // 件 null（存量夹具无 reveal 件）→unavailable
      const plain: EngineFixture = new EngineFixture();
      await plain.runtime.start();
      expect(await plain.runtime.revealHistoryEntry(record)).assertEqual('unavailable');
      plain.runtime.stop();
    });

    it('pickDownloadDir_persistsAndActivates', 0, async () => {
      const fixture: GatewayFixture = new GatewayFixture();
      await fixture.runtime.start();
      const events: string[] = [];
      fixture.hub.subscribe((event: EngineEvent): void => {
        events.push(event.payload);
      });
      const uri: string = 'file://docs/storage/Users/currentUser/Download';
      fixture.dir.pickResult = uri;
      fixture.dir.activateResult = true;
      const outcome: DownloadDirPickOutcome = await fixture.runtime.pickDownloadDir();
      expect(outcome.ok).assertTrue();
      expect(outcome.uri).assertEqual(uri);
      // activate 收选取 URI+settings 持久+stagingRoot 切换（receiveDeps 查询面可见）
      expect(fixture.dir.activateCalls.length).assertEqual(1);
      expect(fixture.dir.activateCalls[0]).assertEqual(uri);
      expect(fixture.runtime.getSnapshot().settings.downloadDirUri).assertEqual(uri);
      const handler: ReceiveCoordinator = requireHandler(fixture.runtime);
      expect(handler.stagingPath(makeRequest(), 'f1')).assertEqual(uri);
      // S03 行右值数据源（同步查询，不进快照）
      const state: DownloadDirState = fixture.runtime.downloadDirState();
      expect(state.uri).assertEqual(uri);
      expect(state.active).assertTrue();
      expect(events).assertContain('config:downloaddir');
      await flush();
      expect((await fixture.settings.load()).downloadDirUri).assertEqual(uri);
      fixture.runtime.stop();
    });

    it('pickDownloadDir_activationFailKeepsSandbox', 0, async () => {
      const fixture: GatewayFixture = new GatewayFixture();
      await fixture.runtime.start();
      const uri: string = 'file://docs/storage/Users/currentUser/Download';
      fixture.dir.pickResult = uri;
      fixture.dir.activateResult = false;
      const outcome: DownloadDirPickOutcome = await fixture.runtime.pickDownloadDir();
      // D5 甲：激活失败保持沙箱兜底+ok=false（URI 仍持久——S03 如实呈现未激活态）
      expect(outcome.ok).assertFalse();
      expect(outcome.uri).assertEqual(uri);
      const handler: ReceiveCoordinator = requireHandler(fixture.runtime);
      expect(handler.stagingPath(makeRequest(), 'f1')).assertEqual('Download/AirLane');
      const state: DownloadDirState = fixture.runtime.downloadDirState();
      expect(state.uri).assertEqual(uri);
      expect(state.active).assertFalse();
      await flush();
      expect((await fixture.settings.load()).downloadDirUri).assertEqual(uri);
      // 用户取消选取（pick null）→ok=false 空 URI，零 activate 调用
      fixture.dir.pickResult = null;
      const cancelled: DownloadDirPickOutcome = await fixture.runtime.pickDownloadDir();
      expect(cancelled.ok).assertFalse();
      expect(cancelled.uri).assertEqual('');
      expect(fixture.dir.activateCalls.length).assertEqual(1);
      fixture.runtime.stop();
    });

    it('startActivatesPersistedDir', 0, async () => {
      const fixture: GatewayFixture = new GatewayFixture();
      const uri: string = 'file://docs/storage/Users/currentUser/Download';
      const persisted: SettingsSnapshot = defaultSettings();
      persisted.downloadDirUri = uri;
      await fixture.settings.save(persisted);
      fixture.dir.activateResult = true;
      await fixture.runtime.start();
      // 启动序重激活：已存 URI→activate→成功 setStagingRoot
      expect(fixture.dir.activateCalls.length).assertEqual(1);
      expect(fixture.dir.activateCalls[0]).assertEqual(uri);
      const handler: ReceiveCoordinator = requireHandler(fixture.runtime);
      expect(handler.stagingPath(makeRequest(), 'f1')).assertEqual(uri);
      expect(fixture.runtime.downloadDirState().active).assertTrue();
      expect(fixture.runtime.status()).assertEqual('running');
      fixture.runtime.stop();
    });

    it('startActivationFailureFallsBackSandbox', 0, async () => {
      const fixture: GatewayFixture = new GatewayFixture();
      const uri: string = 'file://docs/storage/Users/currentUser/Download';
      const persisted: SettingsSnapshot = defaultSettings();
      persisted.downloadDirUri = uri;
      await fixture.settings.save(persisted);
      fixture.dir.activateResult = false;
      await fixture.runtime.start();
      // 重启后 persistPermission 失效：沙箱兜底不静默丢文件+引擎不 error 态
      const handler: ReceiveCoordinator = requireHandler(fixture.runtime);
      expect(handler.stagingPath(makeRequest(), 'f1')).assertEqual('Download/AirLane');
      expect(fixture.runtime.downloadDirState().active).assertFalse();
      expect(fixture.runtime.status()).assertEqual('running');
      expect(fixture.runtime.getSnapshot().runtimeError).assertEqual('');
      fixture.runtime.stop();
    });

    it('refreshDownloadDirActivation_reactivatesPersisted', 0, async () => {
      const fixture: GatewayFixture = new GatewayFixture();
      await fixture.runtime.start();
      const uri: string = 'file://docs/storage/Users/currentUser/Download';
      const settings: SettingsSnapshot = defaultSettings();
      settings.downloadDirUri = uri;
      fixture.runtime.saveSettings(settings);
      // 重激活成功→stagingRoot 切换+返回 true
      fixture.dir.activateResult = true;
      expect(await fixture.runtime.refreshDownloadDirActivation()).assertTrue();
      const handler: ReceiveCoordinator = requireHandler(fixture.runtime);
      expect(handler.stagingPath(makeRequest(), 'f1')).assertEqual(uri);
      // 再激活失败→回退沙箱兜底+返回 false（激活态如实复位）
      fixture.dir.activateResult = false;
      expect(await fixture.runtime.refreshDownloadDirActivation()).assertFalse();
      expect(handler.stagingPath(makeRequest(), 'f1')).assertEqual('Download/AirLane');
      expect(fixture.runtime.downloadDirState().active).assertFalse();
      // activate 异常同口径容错（不炸引擎）
      fixture.dir.activateThrows = true;
      expect(await fixture.runtime.refreshDownloadDirActivation()).assertFalse();
      expect(fixture.runtime.status()).assertEqual('running');
      fixture.runtime.stop();
    });
  });
}