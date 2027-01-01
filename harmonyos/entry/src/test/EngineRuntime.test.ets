import { describe, it, expect } from '@ohos/hypium';
import { EngineRuntime, EngineParts, EngineHooks, DecisionResolver, RuntimeStatus,
  ManualPeerOutcome, WebShareToggleOutcome, DownloadDirState } from '../main/ets/runtime/EngineRuntime';
import { WebShareControlFace } from '../main/ets/netstack/WebShareServer';
import { WEB_PIN_ALPHABET, WEB_TOKEN_LENGTH } from '../main/ets/runtime/WebShareLogic';
import { AppSnapshot, BatchView, PeerView, mergeSnapshot, staleSnapshot, resolvedAlias,
  PEER_ONLINE_TIMEOUT_MS } from '../main/ets/runtime/Snapshot';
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
import { ExchangeOutcome } from '../main/ets/core/transfer/ExchangeOutcome';
import { SettingsSnapshot } from '../main/ets/runtime/Snapshot';
import { ClipboardTextImport } from '../main/ets/runtime/ClipboardSync';
import { ScreenshotHit, ScreenshotWatchFace } from '../main/ets/netstack/ScreenshotWatcher';
import { RevealFace, RevealOutcome, RevealTarget } from '../main/ets/netstack/RevealGateway';
import { PublicDirFace, PublicDirOutcome } from '../main/ets/netstack/PublicDownloadGateway';
import { GallerySaveFace, GallerySaveOutcome, GalleryPhotoType, GallerySaveContext } from '../main/ets/runtime/GallerySavePlan';

class FakeClock {
  nowMs: number = 0;
}

/** 受控 fake 机库件：授权/保存/格式可观测可配置（host 钉编排流，设备壳真机/模拟器）。 */
class FakeGalleryFace implements GallerySaveFace {
  granted: boolean = true;
  /** 懒申请结果覆写（null=回落 granted 态）：钉「申请授予→重出计划即存」流。 */
  ensureResult: boolean | null = null;
  ensureCalls: number = 0;
  saveCalls: string[] = [];
  /** 逐次保存语境（缺省归 persistent-permission）：钉 SaveButton/自动两路语境接线。 */
  saveContexts: string[] = [];
  saveOk: boolean = true;
  savePermissionDenied: boolean = false;
  formats: string[] = [];

  async ensurePermission(): Promise<boolean> {
    this.ensureCalls += 1;
    if (this.ensureResult !== null) {
      return this.ensureResult;
    }
    return this.granted;
  }

  async isGranted(): Promise<boolean> {
    return this.granted;
  }

  async saveToGallery(sourcePath: string, fileName: string, photoType: GalleryPhotoType,
    context?: GallerySaveContext): Promise<GallerySaveOutcome> {
    this.saveCalls.push(sourcePath);
    this.saveContexts.push(context ?? 'persistent-permission');
    if (this.saveOk) {
      const ok: GallerySaveOutcome = { ok: true, galleryUri: `file://media/Photo/1/${fileName}`, reason: '', permissionDenied: false };
      return ok;
    }
    const failed: GallerySaveOutcome = { ok: false, galleryUri: '', reason: 'fake_save_failed', permissionDenied: this.savePermissionDenied };
    return failed;
  }

  async supportedFormats(): Promise<string[]> {
    return this.formats;
  }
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

  /** 备注存储可由调用方注入（跨运行时共用＝模拟重启后备注落库份仍在）。 */
  constructor(notes: PeerStore | null = null) {
    this.clock = new FakeClock();
    this.hub = new EventHub((): number => this.clock.nowMs);
    this.registry = new PeerRegistry((): number => this.clock.nowMs, 'fp-own');
    this.history = new RecordingHistoryStore();
    this.notes = notes !== null ? notes : new PeerStore(null);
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

/**
 * fake 停机坪网关：ensureDir（存档直用/静默取目录）/probeWritable 结果可注入，
 * 调用逐次记录；迁移算子（listNames/copyThenUnlink/unlinkFile）以注入名单与
 * 调用簿记承载——引擎编排流 host 钉死。
 */
class FakePublicDirFace implements PublicDirFace {
  pickUri: string = 'file://docs/storage/Users/currentUser/Download/com.believems.hmos.airlane';
  ensureOk: boolean = true;
  ensureThrows: boolean = false;
  ensureCalls: string[] = [];
  writableResult: boolean = true;
  writableThrows: boolean = false;
  probeCalls: string[] = [];
  sandboxNames: string[] = [];
  publicNames: string[] = [];
  copied: string[] = [];
  copyFailFrom: string = '';
  unlinked: string[] = [];

  async ensureDir(archivedUri: string): Promise<PublicDirOutcome> {
    this.ensureCalls.push(archivedUri);
    if (this.ensureThrows) {
      throw new Error('ensure_io_failed');
    }
    if (!this.ensureOk || (archivedUri === '' && this.pickUri === '')) {
      const fail: PublicDirOutcome = { ok: false, uri: '', path: '' };
      return fail;
    }
    const uri: string = archivedUri !== '' ? archivedUri : this.pickUri;
    const ok: PublicDirOutcome = { ok: true, uri: uri, path: '/storage/dl-pkg' };
    return ok;
  }

  async probeWritable(path: string): Promise<boolean> {
    this.probeCalls.push(path);
    if (this.writableThrows) {
      throw new Error('probe_io_failed');
    }
    return this.writableResult;
  }

  resolvePath(uri: string): string {
    return '/storage/dl-pkg';
  }

  listNames(dir: string): string[] {
    return dir === '/storage/dl-pkg' ? this.publicNames : this.sandboxNames;
  }

  copyThenUnlink(sourcePath: string, targetPath: string): boolean {
    if (sourcePath === this.copyFailFrom) {
      return false;
    }
    this.copied.push(`${sourcePath}->${targetPath}`);
    return true;
  }

  unlinkFile(path: string): boolean {
    this.unlinked.push(path);
    return true;
  }
}

/**
 * 揭示/停机坪件装配夹具：独立于存量 EngineFixture（存量 fake 构造零改动——
 * Constraint 16），parts 含 reveal/publicDir 两件；其余件与存量夹具同形。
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
  dir: FakePublicDirFace;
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
    this.dir = new FakePublicDirFace();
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
      publicDir: this.dir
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

/**
 * 图库编排夹具：GatewayFixture 同形＋gallery 件（独立夹具保存量 GatewayFixture 零改动）。
 * 默认双落（galleryAutoSave/galleryKeepDownloadCopy 开），授予态。
 */
class GalleryFixture {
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
  dir: FakePublicDirFace;
  gallery: FakeGalleryFace;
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
    this.dir = new FakePublicDirFace();
    this.gallery = new FakeGalleryFace();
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
      publicDir: this.dir,
      gallery: this.gallery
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

/** 媒体收向请求（单图片文件，图库编排消费）。 */
function makeMediaRequest(): IncomingRequest {
  const sender: DeviceInfo = makeOwnDeviceInfo('fp-sender', 'SenderModel', false, 'SenderAlias', 53317);
  const files: FileMetadata[] = [makeFileMetadata('f1', 'a.png', 10, 'image/png', null, null)];
  const request: IncomingRequest = {
    sender: sender, remoteAddress: '192.168.1.2', files: files, submittedPin: null
  };
  return request;
}

function mediaSaved(): SavedFileSummary[] {
  const saved: SavedFileSummary[] = [
    { fileId: 'f1', fileName: 'a.png', finalPath: '/storage/dl-pkg/a.png', size: 10, sha256Hex: 'aa' }
  ];
  return saved;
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

/** 受控 burst fake：挂起/落定可驱动，调用计数可观测（重扫连发凭证）。 */
class ControlledBurst {
  calls: number = 0;
  hang: boolean = false;
  private resolvePending: (() => void) | null = null;

  run(): Promise<void> {
    this.calls += 1;
    if (!this.hang) {
      return Promise.resolve();
    }
    return new Promise<void>((resolve: () => void): void => {
      this.resolvePending = resolve;
    });
  }

  settle(): void {
    const resolve: (() => void) | null = this.resolvePending;
    this.resolvePending = null;
    if (resolve !== null) {
      resolve();
    }
  }
}

/**
 * 重扫装配夹具：announceBurst 可选件注入（withBurst=false 验 ?? null 兜底），
 * hub 事件全量记录（settled 抬序凭证）；引擎不 start 亦可验 rescan 动作面；
 * registry 暴露（离线记录种子播种——补出向探测断言面）。
 */
class RescanFixture {
  clock: FakeClock;
  hub: EventHub;
  burst: ControlledBurst;
  registry: PeerRegistry;
  events: EngineEvent[] = [];
  runtime: EngineRuntime;

  constructor(withBurst: boolean = true) {
    this.clock = new FakeClock();
    this.hub = new EventHub((): number => this.clock.nowMs);
    this.burst = new ControlledBurst();
    this.registry = new PeerRegistry((): number => this.clock.nowMs, 'fp-own');
    const parts: EngineParts = {
      identity: { certPem: 'cert-pem', keyPem: 'key-pem', fingerprintHex: 'fp-own' },
      announcerStart: (): Promise<void> => Promise.resolve(),
      serverStart: (_resolver: DecisionResolver,
        _established: (sessionId: string, request: IncomingRequest) => void,
        _declined: (request: IncomingRequest, reason: string) => void): Promise<void> => Promise.resolve(),
      executor: new ControlledExecutor(),
      registry: this.registry,
      hub: this.hub,
      history: new RecordingHistoryStore(),
      notes: new PeerStore(null),
      settings: new SettingsStore(null),
      pinStore: new RecordingPinStore(),
      sessionPin: new FakeSessionPin()
    };
    if (withBurst) {
      parts.announceBurst = (): Promise<void> => this.burst.run();
    }
    const hooks: EngineHooks = {
      incomingDecide: (_request: IncomingRequest): Promise<boolean | null> => Promise.resolve(true),
      pinPrompt: (_targetAlias: string, _targetFingerprint: string): Promise<PinPromptOutcome | null> =>
        Promise.resolve(null)
    };
    this.runtime = new EngineRuntime(parts, hooks, (): number => this.clock.nowMs);
    this.hub.subscribe((event: EngineEvent): void => {
      this.events.push(event);
    });
  }

  lastEvent(): EngineEvent {
    return this.events[this.events.length - 1];
  }
}

/**
 * 引擎总装配单测：全 fake 件注入——启动链/组播失败容错（emulator 锚）/
 * 会话生命周期双钩+拒绝入史钩装配闭环（C1）/事件驱动快照 refresh 序号守卫（R1）/
 * 终态瞬间快照无空洞（R5/I6）/拒绝与决策超时纯历史（declined 无活跃机器+
 * 每方向 500 剪枝）/PIN 统一缓存门/动作面编排/心跳周期门/主动重扫收尾抬序。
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
      expect(settings.publicDownloadUri).assertEqual('');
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

    it('markRuntimeError_presentsEngineErrorStateAndRefreshes', 0, async () => {
      const fixture: EngineFixture = new EngineFixture();
      await fixture.runtime.start();
      expect(fixture.runtime.status()).assertEqual('running');
      fixture.runtime.onSnapshot((snapshot: AppSnapshot): void => {
        fixture.snapshots.push(snapshot);
      });
      // 运行期致命错误（acceptor 致命判死注入面）：error 态＋runtimeError 呈现
      // ＋快照刷新分发（S01 引擎错误行同呈现面）
      fixture.runtime.markRuntimeError('acceptor 致命判死: errno 9');
      await flush();
      expect(fixture.runtime.status()).assertEqual('error');
      const snapshot: AppSnapshot = fixture.runtime.getSnapshot();
      expect(snapshot.runtimeError.indexOf('acceptor 致命判死: errno 9') >= 0).assertTrue();
      expect(fixture.snapshots.length >= 1).assertTrue();
      if (fixture.snapshots.length >= 1) {
        expect(fixture.snapshots[fixture.snapshots.length - 1].runtimeError.length > 0).assertTrue();
      }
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
        bodyText: deviceInfoToJson(manualPeer),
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
      // register 响应省略 port（Win/LocalSend 形态）→连接端口兜底成功入库，
      // 不误判 invalid_register_response（port 可选回归守卫）
      const noPortBody: string = '{"alias":"Admin","version":"2.2","deviceModel":"YOGA14",' +
        '"deviceType":"desktop","fingerprint":"fp-noport","download":false}';
      const noPortOutcome: ExchangeOutcome = {
        ok: true,
        fingerprintHex: 'fp-noport',
        fingerprintMatches: true,
        statusCode: 200,
        responseText: `HTTP/1.1 200 OK\r\nTransfer-Encoding: chunked\r\n\r\n${noPortBody}`,
        bodyText: noPortBody,
        errorText: '',
        timedOut: false
      };
      fixture.runtime.setRegisterProbe((address: string, port: number, own: DeviceInfo,
        expectedFingerprint: string): Promise<ExchangeOutcome> => {
        return Promise.resolve(noPortOutcome);
      });
      const noPort: ManualPeerOutcome = await fixture.runtime.addManualPeer('10.0.2.2', 53318, 'fp-noport');
      expect(noPort.ok).assertTrue();
      expect(noPort.errorText).assertEqual('');
      let noPortView: PeerView | null = null;
      for (const view of fixture.runtime.listPeers()) {
        if (view.fingerprint === 'fp-noport') {
          noPortView = view;
        }
      }
      expect(noPortView !== null).assertTrue();
      await flush();
      const noPortNotes: PeerNote[] = await fixture.notes.queryNotes();
      let noPortNote: PeerNote | null = null;
      for (const note of noPortNotes) {
        if (note.fingerprint === 'fp-noport') {
          noPortNote = note;
        }
      }
      expect(noPortNote !== null).assertTrue();
      expect((noPortNote as PeerNote).port).assertEqual(53318);
      // err 态：探测失败不入库
      const errOutcome: ExchangeOutcome = {
        ok: false,
        fingerprintHex: '',
        fingerprintMatches: false,
        statusCode: 0,
        responseText: '',
        bodyText: '',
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

    it('manualPeer_restartSeedsOffline_thenProbeRefreshes_thenForgetRemoves', 0, async () => {
      const okBody: (fingerprint: string, alias: string) => string = (fingerprint: string, alias: string): string => {
        return deviceInfoToJson(makeOwnDeviceInfo(fingerprint, 'ManualModel', false, alias, 53317));
      };
      const okOutcome: (fingerprint: string, alias: string) => ExchangeOutcome =
        (fingerprint: string, alias: string): ExchangeOutcome => {
          const body: string = okBody(fingerprint, alias);
          const outcome: ExchangeOutcome = {
            ok: true, fingerprintHex: fingerprint, fingerprintMatches: true, statusCode: 200,
            responseText: `HTTP/1.1 200 OK\r\nContent-Type: application/json\r\n\r\n${body}`,
            bodyText: body, errorText: '', timedOut: false
          };
          return outcome;
        };
      const errOutcome: ExchangeOutcome = {
        ok: false, fingerprintHex: '', fingerprintMatches: false, statusCode: 0,
        responseText: '', bodyText: '', errorText: 'connect_timeout', timedOut: true
      };
      const findPeer: (fixture: EngineFixture, fingerprint: string) => PeerView | null =
        (fixture: EngineFixture, fingerprint: string): PeerView | null => {
          for (const view of fixture.runtime.listPeers()) {
            if (view.fingerprint === fingerprint) {
              return view;
            }
          }
          return null;
        };
      // 首次运行：手动添加成功→manual 备注落库（注册表只在内存）
      const first: EngineFixture = new EngineFixture();
      await first.runtime.start();
      first.runtime.setRegisterProbe((address: string, port: number, own: DeviceInfo,
        expectedFingerprint: string): Promise<ExchangeOutcome> => {
        return Promise.resolve(okOutcome(expectedFingerprint, 'ManualPeer'));
      });
      expect((await first.runtime.addManualPeer('192.168.1.8', 53317, 'fp-manual')).ok).assertTrue();
      // 带备注名的手动对端（仅备注落库份）
      const aliased: PeerNote = { fingerprint: 'fp-aliased', noteAlias: 'MacBook', manual: true, address: '10.0.0.9', port: 53317 };
      await first.notes.upsertNote(aliased);
      await flush();
      first.runtime.stop();
      // 重启：新运行时共用备注存储；重探不可达→离线在表，名称缺省「地址:端口」或备注名，manual 保留
      const restarted: EngineFixture = new EngineFixture(first.notes);
      restarted.runtime.setRegisterProbe((address: string, port: number, own: DeviceInfo,
        expectedFingerprint: string): Promise<ExchangeOutcome> => {
        return Promise.resolve(errOutcome);
      });
      await restarted.runtime.start();
      await restarted.runtime.rescan();
      await flush();
      const seeded: PeerView | null = findPeer(restarted, 'fp-manual');
      expect(seeded !== null).assertTrue();
      expect((seeded as PeerView).online).assertFalse();
      expect((seeded as PeerView).manual).assertTrue();
      expect((seeded as PeerView).alias).assertEqual('192.168.1.8:53317');
      expect((seeded as PeerView).address).assertEqual('192.168.1.8');
      expect((seeded as PeerView).port).assertEqual(53317);
      const seededAliased: PeerView | null = findPeer(restarted, 'fp-aliased');
      expect(seededAliased !== null).assertTrue();
      expect((seededAliased as PeerView).alias).assertEqual('MacBook');
      expect((seededAliased as PeerView).online).assertFalse();
      // 重探成功→名称换为对端实报、在线；manual 位保留
      restarted.runtime.setRegisterProbe((address: string, port: number, own: DeviceInfo,
        expectedFingerprint: string): Promise<ExchangeOutcome> => {
        return Promise.resolve(expectedFingerprint === 'fp-aliased' ? okOutcome('fp-aliased', 'AliasedPeer') : errOutcome);
      });
      await restarted.runtime.rescan();
      await flush();
      const refreshed: PeerView | null = findPeer(restarted, 'fp-aliased');
      expect(refreshed !== null).assertTrue();
      expect((refreshed as PeerView).alias).assertEqual('AliasedPeer');
      expect((refreshed as PeerView).online).assertTrue();
      expect((refreshed as PeerView).manual).assertTrue();
      // 忘记→列表与备注同删；再次重启不再回填
      restarted.runtime.forgetPeer('fp-aliased');
      await flush();
      expect(findPeer(restarted, 'fp-aliased')).assertNull();
      restarted.runtime.stop();
      const third: EngineFixture = new EngineFixture(first.notes);
      await third.runtime.start();
      expect(findPeer(third, 'fp-aliased')).assertNull();
      expect(findPeer(third, 'fp-manual') !== null).assertTrue();
      third.runtime.stop();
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

    it('forgetPeer_tripleClearAndEvent', 0, async () => {
      const fixture: EngineFixture = new EngineFixture();
      await fixture.runtime.start();
      const events: EngineEvent[] = [];
      fixture.hub.subscribe((event: EngineEvent): void => {
        events.push(event);
      });
      const peer: DeviceInfo = makeOwnDeviceInfo('fp-sender', 'SenderModel', false, 'SenderAlias', 53317);
      fixture.registry.upsert(peer, '192.168.1.2');
      fixture.runtime.setTrusted('fp-sender', true);
      fixture.runtime.setFavorite('fp-sender', true);
      const note: PeerNote = { fingerprint: 'fp-sender', noteAlias: '备注名', manual: true, address: '192.168.1.2', port: 53317 };
      fixture.runtime.upsertNote(note);
      fixture.pinStore.save('fp-sender', 'pin-stub');
      await flush();
      const seqBefore: number = fixture.hub.lastSequence();
      fixture.runtime.forgetPeer('fp-sender');
      // registry 三清（peer＋信任＋收藏内联记录删除）
      expect(fixture.registry.get('fp-sender')).assertNull();
      expect(fixture.registry.isTrusted('fp-sender')).assertFalse();
      expect(fixture.runtime.listPeers().length).assertEqual(0);
      // PIN 缓存同步清＋delete 调用可观测（值不暴露）
      expect(fixture.runtime.listPinnedFingerprints().length).assertEqual(0);
      expect(fixture.pinStore.deleteCalls.indexOf('fp-sender') >= 0).assertTrue();
      // PEERS_CHANGED 事件＋序号抬升（快照刷新驱动）
      const removed: EngineEvent[] = events.filter((e: EngineEvent): boolean =>
        e.kind === EventKind.PEERS_CHANGED && e.payload === 'peer:fp-sender:removed');
      expect(removed.length).assertEqual(1);
      expect(fixture.hub.lastSequence() > seqBefore).assertTrue();
      await flush();
      // RDB 备注删除（内存形态 queryNotes 凭证）＋快照设备面空
      const notes: PeerNote[] = await fixture.notes.queryNotes();
      expect(notes.length).assertEqual(0);
      expect(fixture.runtime.getSnapshot().peers.length).assertEqual(0);
      fixture.runtime.stop();
    });

    it('forgetPeer_mixedCaseKeyConvention', 0, async () => {
      const fixture: EngineFixture = new EngineFixture();
      await fixture.runtime.start();
      // 指纹键口径统一（对齐 registry 归一）：备注/对端 PIN 键控面（镜像/RDB/
      // asset 缓存）写入与删除同走 normalizeKey——任意大小写形态调用三清全达
      const peer: DeviceInfo = makeOwnDeviceInfo('FP-Mixed', 'SenderModel', false, 'SenderAlias', 53317);
      fixture.registry.upsert(peer, '192.168.1.2');
      const note: PeerNote = { fingerprint: 'FP-Mixed', noteAlias: '备注', manual: false, address: '', port: 0 };
      fixture.runtime.upsertNote(note);
      fixture.pinStore.save('FP-Mixed', 'pin-stub');
      await flush();
      // 小写（归一化形态）调用：三清全达
      fixture.runtime.forgetPeer('fp-mixed');
      expect(fixture.registry.get('FP-Mixed')).assertNull();
      let notes: PeerNote[] = await fixture.notes.queryNotes();
      expect(notes.length).assertEqual(0);
      expect(fixture.runtime.listPinnedFingerprints().length).assertEqual(0);
      // 原样（非归一形态）键调用：同样三清全达（口径与调用形态无关）
      fixture.runtime.upsertNote(note);
      fixture.pinStore.save('FP-Mixed', 'pin-stub');
      await flush();
      fixture.runtime.forgetPeer('FP-Mixed');
      notes = await fixture.notes.queryNotes();
      expect(notes.length).assertEqual(0);
      expect(fixture.runtime.listPinnedFingerprints().length).assertEqual(0);
      fixture.runtime.stop();
    });

    it('forgetPeer_activeSessionUninterrupted', 0, async () => {
      const fixture: EngineFixture = new EngineFixture();
      await fixture.runtime.start();
      const peer: DeviceInfo = makeOwnDeviceInfo('fp-sender', 'SenderModel', false, 'SenderAlias', 53317);
      fixture.registry.upsert(peer, '192.168.1.2');
      const established: (sessionId: string, request: IncomingRequest) => void = requireEstablished(fixture.server);
      established('s-live', makeRequest());
      const handler: ReceiveCoordinator = requireHandler(fixture.runtime);
      // 忘记不中断活跃会话（接收持 request 拷贝，不引用 registry 记录）
      fixture.runtime.forgetPeer('fp-sender');
      handler.onProgress('s-live', 'f1', 50);
      handler.onCompleted('s-live', savedTwo());
      const snapshot: AppSnapshot = fixture.runtime.getSnapshot();
      expect(snapshot.history.length).assertEqual(2);
      expect(snapshot.history[0].terminalState).assertEqual('completed');
      expect(snapshot.peers.length).assertEqual(0);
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

    it('incomingTerminalFailsDirectRetireWithoutSnapshotSweep', 0, async () => {
      // 退役脱离 refresh 驱动：onFailed 终态直发退役（onSessionTerminal 钩）——
      // 不调 getSnapshot 退役通知亦达、协调器条目即释、failed 终态+原因入史
      // （connection_lost 收尾链落点）
      const fixture: EngineFixture = new EngineFixture();
      await fixture.runtime.start();
      const retired: string[] = [];
      fixture.runtime.onSessionRetired((sessionId: string): void => {
        retired.push(sessionId);
      });
      const established: (sessionId: string, request: IncomingRequest) => void = requireEstablished(fixture.server);
      established('s-direct', makeRequest());
      const handler: ReceiveCoordinator = requireHandler(fixture.runtime);
      handler.onFailed('s-direct', 'connection_lost');
      expect(retired.includes('s-direct')).assertTrue();
      expect(handler.machineOf('s-direct')).assertNull();
      const recent: HistoryEntryRecord[] = await fixture.history.queryRecent('incoming', 10);
      expect(recent[0].terminalState).assertEqual('failed');
      expect(recent[0].reason).assertEqual('connection_lost');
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

    it('ensureForegroundPickerActivatesAndPersists', 0, async () => {
      const fixture: GatewayFixture = new GatewayFixture();
      await fixture.runtime.start();
      const events: string[] = [];
      fixture.hub.subscribe((event: EngineEvent): void => {
        events.push(event.payload);
      });
      const uri: string = 'file://docs/storage/Users/currentUser/Download/com.believems.hmos.airlane';
      // 前台时机（allowPicker=true）缺存档→静默 save(DOWNLOAD) 取目录→探针可写→
      // stagingRoot 切公共真实路径+存档持久（receiveDeps 查询面可见）
      await fixture.runtime.ensurePublicDownload(true);
      expect(fixture.dir.ensureCalls.length).assertEqual(1);
      expect(fixture.dir.ensureCalls[0]).assertEqual('');
      expect(fixture.dir.probeCalls.length).assertEqual(1);
      expect(fixture.dir.probeCalls[0]).assertEqual('/storage/dl-pkg');
      const handler: ReceiveCoordinator = requireHandler(fixture.runtime);
      expect(handler.stagingPath(makeRequest(), 'f1')).assertEqual('/storage/dl-pkg');
      const state: DownloadDirState = fixture.runtime.downloadDirState();
      expect(state.uri).assertEqual(uri);
      expect(state.active).assertTrue();
      expect(fixture.runtime.publicDownloadRoot()).assertEqual('/storage/dl-pkg');
      expect(events).assertContain('config:downloaddir');
      await flush();
      expect((await fixture.settings.load()).publicDownloadUri).assertEqual(uri);
      fixture.runtime.stop();
    });

    it('ensureArchivedUriSkipsPicker', 0, async () => {
      const fixture: GatewayFixture = new GatewayFixture();
      const uri: string = 'file://docs/storage/Users/currentUser/Download/com.believems.hmos.airlane';
      const persisted: SettingsSnapshot = defaultSettings();
      persisted.publicDownloadUri = uri;
      await fixture.settings.save(persisted);
      await fixture.runtime.start();
      // 启动序：存档 URI 直用（零 picker 往返——ensureDir 收存档 URI）→探针→切根
      expect(fixture.dir.ensureCalls.length).assertEqual(1);
      expect(fixture.dir.ensureCalls[0]).assertEqual(uri);
      const handler: ReceiveCoordinator = requireHandler(fixture.runtime);
      expect(handler.stagingPath(makeRequest(), 'f1')).assertEqual('/storage/dl-pkg');
      expect(fixture.runtime.downloadDirState().active).assertTrue();
      expect(fixture.runtime.status()).assertEqual('running');
      fixture.runtime.stop();
    });

    it('ensureStartupWithoutArchiveSuspendsForForeground', 0, async () => {
      const fixture: GatewayFixture = new GatewayFixture();
      await fixture.runtime.start();
      // 启动序缺存档（allowPicker=false）→挂起待前台：零 ensureDir 调用，沙箱兜底
      expect(fixture.dir.ensureCalls.length).assertEqual(0);
      const handler: ReceiveCoordinator = requireHandler(fixture.runtime);
      expect(handler.stagingPath(makeRequest(), 'f1')).assertEqual('Download/AirLane');
      expect(fixture.runtime.downloadDirState().active).assertFalse();
      expect(fixture.runtime.status()).assertEqual('running');
      fixture.runtime.stop();
    });

    it('ensureProbeUnwritableClearsKeySelfHeals', 0, async () => {
      const fixture: GatewayFixture = new GatewayFixture();
      await fixture.runtime.start();
      const events: string[] = [];
      fixture.hub.subscribe((event: EngineEvent): void => {
        events.push(event.payload);
      });
      fixture.dir.writableResult = false;
      await fixture.runtime.ensurePublicDownload(true);
      // 探针不可写→沙箱兜底+清存档键自愈（下一前台重取不留永久降级）
      const handler: ReceiveCoordinator = requireHandler(fixture.runtime);
      expect(handler.stagingPath(makeRequest(), 'f1')).assertEqual('Download/AirLane');
      expect(fixture.runtime.downloadDirState().active).assertFalse();
      expect(fixture.runtime.publicDownloadRoot()).assertEqual('');
      // 非跃迁沿（沙箱→沙箱）：零 fallback 事件
      let firstRoundFallbacks: number = 0;
      for (const payload of events) {
        if (payload === 'downloaddir:fallback') {
          firstRoundFallbacks += 1;
        }
      }
      expect(firstRoundFallbacks).assertEqual(0);
      expect(events).assertContain('config:downloaddir');
      await flush();
      expect((await fixture.settings.load()).publicDownloadUri).assertEqual('');
      fixture.runtime.stop();
    });

    it('ensureFallbackEventEmitsOncePerTransitionEdge', 0, async () => {
      const fixture: GatewayFixture = new GatewayFixture();
      await fixture.runtime.start();
      const events: string[] = [];
      fixture.hub.subscribe((event: EngineEvent): void => {
        events.push(event.payload);
      });
      // 首前台激活成功（公共态）
      await fixture.runtime.ensurePublicDownload(true);
      expect(fixture.runtime.downloadDirState().active).assertTrue();
      // 目录失效（公共→沙箱跃迁沿）：fallback 知会恰一次+清键
      fixture.dir.writableResult = false;
      await fixture.runtime.ensurePublicDownload(true);
      let fallbackCount: number = 0;
      for (const payload of events) {
        if (payload === 'downloaddir:fallback') {
          fallbackCount += 1;
        }
      }
      expect(fallbackCount).assertEqual(1);
      await flush();
      expect((await fixture.settings.load()).publicDownloadUri).assertEqual('');
      // 同失败态再 ensure（沙箱→沙箱）：不再重复发 fallback（跃迁沿单发）
      fixture.dir.ensureOk = false;
      await fixture.runtime.ensurePublicDownload(true);
      fallbackCount = 0;
      for (const payload of events) {
        if (payload === 'downloaddir:fallback') {
          fallbackCount += 1;
        }
      }
      expect(fallbackCount).assertEqual(1);
      expect(fixture.runtime.status()).assertEqual('running');
      fixture.runtime.stop();
    });

    it('ensureThrowsStaysSandboxSilently', 0, async () => {
      const fixture: GatewayFixture = new GatewayFixture();
      await fixture.runtime.start();
      fixture.dir.ensureThrows = true;
      await fixture.runtime.ensurePublicDownload(true);
      // ensure 异常容错：沙箱兜底（不炸引擎不置 error）+存档键不动
      const handler: ReceiveCoordinator = requireHandler(fixture.runtime);
      expect(handler.stagingPath(makeRequest(), 'f1')).assertEqual('Download/AirLane');
      expect(fixture.runtime.status()).assertEqual('running');
      expect(fixture.runtime.getSnapshot().runtimeError).assertEqual('');
      fixture.runtime.stop();
    });

    it('ensurePartNullKeepsSandboxPermanently', 0, async () => {
      // 件 null（?? null 双兜底）：ensure 零动作，沙箱兜底恒态
      const fixture: EngineFixture = new EngineFixture();
      await fixture.runtime.start();
      await fixture.runtime.ensurePublicDownload(true);
      const handler: ReceiveCoordinator = requireHandler(fixture.runtime);
      expect(handler.stagingPath(makeRequest(), 'f1')).assertEqual('Download/AirLane');
      expect(fixture.runtime.downloadDirState().active).assertFalse();
      fixture.runtime.stop();
    });

    it('ensureMigratesSandboxToPublicWithHistoryRewrite', 0, async () => {
      const fixture: GatewayFixture = new GatewayFixture();
      // 沙箱存量三件：两件终态文件+一件 .part 在途半成品（I1 输入排除面）
      fixture.dir.sandboxNames = ['a.txt', 'b.pdf', 'c.txt.part'];
      fixture.dir.publicNames = [];
      // 迁移前入史：sourcePath=沙箱绝对路径（HistoryRecorder 入史口径；start 装载
      // 持久态镜像读回同源）
      const r1: HistoryEntryRecord = {
        direction: 'incoming', peerFingerprint: 'fp-sender', peerAlias: 'SenderAlias',
        fileName: 'a.txt', size: 10, finishedAtMs: 1000, terminalState: 'completed',
        reason: '', sourcePath: 'Download/AirLane/a.txt'
      };
      const r2: HistoryEntryRecord = {
        direction: 'incoming', peerFingerprint: 'fp-sender', peerAlias: 'SenderAlias',
        fileName: 'b.pdf', size: 10, finishedAtMs: 1001, terminalState: 'completed',
        reason: '', sourcePath: 'Download/AirLane/b.pdf'
      };
      const r3: HistoryEntryRecord = {
        direction: 'incoming', peerFingerprint: 'fp-sender', peerAlias: 'SenderAlias',
        fileName: 'c.txt', size: 10, finishedAtMs: 1002, terminalState: 'completed',
        reason: '', sourcePath: 'Download/AirLane/c.txt.part'
      };
      await fixture.history.insertEntries([r1, r2, r3]);
      await fixture.runtime.start();
      const events: string[] = [];
      fixture.hub.subscribe((event: EngineEvent): void => {
        events.push(event.payload);
      });
      await fixture.runtime.ensurePublicDownload(true);
      // 激活成功即编排迁移：*.part 排除、逐文件 copyThenUnlink、历史源路径改写
      expect(fixture.dir.copied.length).assertEqual(2);
      expect(fixture.dir.copied).assertContain('Download/AirLane/a.txt->/storage/dl-pkg/a.txt');
      expect(fixture.dir.copied).assertContain('Download/AirLane/b.pdf->/storage/dl-pkg/b.pdf');
      const eventsJoined: string = events.join('|');
      expect(eventsJoined.includes('history:migrated')).assertTrue();
      // 内存镜像同步改写（S02 历史行数据源 getSnapshot 直读断言）
      const mirror: HistoryEntryRecord[] = fixture.runtime.getSnapshot().history;
      for (const record of mirror) {
        if (record.fileName === 'a.txt') {
          expect(record.sourcePath).assertEqual('/storage/dl-pkg/a.txt');
        }
        if (record.fileName === 'c.txt') {
          expect(record.sourcePath).assertEqual('Download/AirLane/c.txt.part');
        }
      }
      const recent: HistoryEntryRecord[] = await fixture.history.queryRecent('incoming', 10);
      let migratedCount: number = 0;
      for (const record of recent) {
        if (record.fileName === 'a.txt') {
          expect(record.sourcePath).assertEqual('/storage/dl-pkg/a.txt');
          migratedCount += 1;
        }
        if (record.fileName === 'b.pdf') {
          expect(record.sourcePath).assertEqual('/storage/dl-pkg/b.pdf');
          migratedCount += 1;
        }
        if (record.fileName === 'c.txt') {
          expect(record.sourcePath).assertEqual('Download/AirLane/c.txt.part');
          migratedCount += 1;
        }
      }
      expect(migratedCount).assertEqual(3);
      fixture.runtime.stop();
    });

    it('ensureMigrationDeferredWhileInboundSessionActive', 0, async () => {
      const fixture: GatewayFixture = new GatewayFixture();
      fixture.dir.sandboxNames = ['a.txt'];
      fixture.dir.publicNames = [];
      await fixture.runtime.start();
      // 登记活跃入站会话（established 钩直驱 incomingSessions 表）
      const established: ((sessionId: string, request: IncomingRequest) => void) | null =
        fixture.server.established;
      if (established !== null) {
        established('session-mig', makeRequest());
      }
      await fixture.runtime.ensurePublicDownload(true);
      // I1 门控：活跃会话在途延后迁移（零 copy 调用，激活本身照常）
      expect(fixture.dir.copied.length).assertEqual(0);
      expect(fixture.runtime.publicDownloadRoot()).assertEqual('/storage/dl-pkg');
      fixture.runtime.stop();
    });

    it('ensureMigrationConflictRenameAgainstPublicNames', 0, async () => {
      const fixture: GatewayFixture = new GatewayFixture();
      fixture.dir.sandboxNames = ['r.txt'];
      fixture.dir.publicNames = ['r.txt'];
      await fixture.runtime.start();
      await fixture.runtime.ensurePublicDownload(true);
      // 公共已有同名：冲突改名「stem (N).ext」串行递增（makeConflictFreeName 单源）
      expect(fixture.dir.copied.length).assertEqual(1);
      expect(fixture.dir.copied[0]).assertEqual('Download/AirLane/r.txt->/storage/dl-pkg/r (1).txt');
      fixture.runtime.stop();
    });

    it('ensureMigrationSingleFailureNonBlocking', 0, async () => {
      const fixture: GatewayFixture = new GatewayFixture();
      fixture.dir.sandboxNames = ['ok.txt', 'bad.txt'];
      fixture.dir.publicNames = [];
      fixture.dir.copyFailFrom = 'Download/AirLane/bad.txt';
      const badRecord: HistoryEntryRecord = {
        direction: 'incoming', peerFingerprint: 'fp-sender', peerAlias: 'SenderAlias',
        fileName: 'bad.txt', size: 10, finishedAtMs: 1000, terminalState: 'completed',
        reason: '', sourcePath: 'Download/AirLane/bad.txt'
      };
      await fixture.history.insertEntries([badRecord]);
      await fixture.runtime.start();
      await fixture.runtime.ensurePublicDownload(true);
      // 单文件失败不阻断批次：ok.txt 照迁；失败项留沙箱（历史源路径不改写）
      expect(fixture.dir.copied.length).assertEqual(1);
      expect(fixture.dir.copied[0]).assertEqual('Download/AirLane/ok.txt->/storage/dl-pkg/ok.txt');
      const recent: HistoryEntryRecord[] = await fixture.history.queryRecent('incoming', 10);
      expect(recent.length).assertEqual(1);
      expect(recent[0].sourcePath).assertEqual('Download/AirLane/bad.txt');
      fixture.runtime.stop();
    });

    it('ensureMigrationNoopOnEmptySandbox', 0, async () => {
      const fixture: GatewayFixture = new GatewayFixture();
      fixture.dir.sandboxNames = [];
      fixture.dir.publicNames = [];
      await fixture.runtime.start();
      await fixture.runtime.ensurePublicDownload(true);
      // 空沙箱零动作（幂等重入直至清零）
      expect(fixture.dir.copied.length).assertEqual(0);
      fixture.runtime.stop();
    });
  });

  describe('EngineRescanTest', () => {
    it('rescan_settledBumpsSequenceAfterGrace', 0, async () => {
      const fixture: RescanFixture = new RescanFixture();
      const before: number = fixture.hub.lastSequence();
      // 无发现事件窗（对端静默）：burst 后短 grace 收尾（真实 500ms 窗）
      await fixture.runtime.rescan();
      expect(fixture.burst.calls).assertEqual(1);
      const last: EngineEvent = fixture.lastEvent();
      expect(last.kind).assertEqual(EventKind.PEERS_CHANGED);
      expect(last.payload).assertEqual('peer:rescan:settled');
      expect(last.sequence > before).assertTrue();
      // 抬序后快照重建过 stale 守卫（sequence=hub 单源）
      expect(fixture.runtime.getSnapshot().sequence).assertEqual(fixture.hub.lastSequence());
    });

    it('rescan_burstNullStillSettles', 0, async () => {
      // announceBurst 件缺席（?? null 兜底）：零连发仍收尾抬序
      const fixture: RescanFixture = new RescanFixture(false);
      const pending: Promise<void> = fixture.runtime.rescan();
      fixture.hub.emit(EventKind.PEERS_CHANGED, 'peer:fp-x:discovered');
      await pending;
      expect(fixture.burst.calls).assertEqual(0);
      expect(fixture.lastEvent().payload).assertEqual('peer:rescan:settled');
    });

    it('rescan_discoveryDuringBurstSettles', 0, async () => {
      const fixture: RescanFixture = new RescanFixture();
      fixture.burst.hang = true;
      const pending: Promise<void> = fixture.runtime.rescan();
      // burst 期间发现事件到达即满足收尾条件（不空等 grace）
      fixture.hub.emit(EventKind.PEERS_CHANGED, 'peer:fp-x:discovered');
      fixture.burst.settle();
      await pending;
      expect(fixture.burst.calls).assertEqual(1);
      expect(fixture.lastEvent().payload).assertEqual('peer:rescan:settled');
    });

    it('rescan_transferProgressDoesNotShortCircuit', 0, async () => {
      const fixture: RescanFixture = new RescanFixture();
      fixture.burst.hang = true;
      const startMs: number = Date.now();
      const pending: Promise<void> = fixture.runtime.rescan();
      // 传输进度密集事件不参与收尾判定（事件源限 PEERS_CHANGED）
      fixture.hub.emit(EventKind.TRANSFER_PROGRESS, 'progress:s1:f1:50');
      fixture.burst.settle();
      await pending;
      // 仅进度事件时走 grace 窗（500ms 下限断言钉住不秒退）
      expect(Date.now() - startMs >= 400).assertTrue();
      expect(fixture.lastEvent().payload).assertEqual('peer:rescan:settled');
    });

    it('rescan_settledDrivesSnapshotRefresh', 0, async () => {
      const fixture: RescanFixture = new RescanFixture();
      await fixture.runtime.start();
      const snapshots: AppSnapshot[] = [];
      fixture.runtime.onSnapshot((snapshot: AppSnapshot): void => {
        snapshots.push(snapshot);
      });
      const pending: Promise<void> = fixture.runtime.rescan();
      fixture.hub.emit(EventKind.PEERS_CHANGED, 'peer:fp-x:discovered');
      await pending;
      // 微任务级合并 refresh 落定（settled 抬序→快照分发过 stale 守卫）
      await Promise.resolve();
      await Promise.resolve();
      expect(snapshots.length > 0).assertTrue();
      const last: AppSnapshot = snapshots[snapshots.length - 1];
      expect(last.sequence).assertEqual(fixture.hub.lastSequence());
      fixture.runtime.stop();
    });

    it('rescan_probesOnlyOfflinePeers', 0, async () => {
      const fixture: RescanFixture = new RescanFixture();
      // 已存记录两枚：离线（upsert 后时钟前推过 online 阈值）与在线
      fixture.registry.upsert(makeOwnDeviceInfo('fp-off', 'Box', false, 'OfflinePeer', 53317), '192.168.1.50');
      fixture.clock.nowMs += PEER_ONLINE_TIMEOUT_MS + 1;
      fixture.registry.upsert(makeOwnDeviceInfo('fp-on', 'Book', false, 'OnlinePeer', 53317), '192.168.1.51');
      let probeCalls: string[] = [];
      fixture.runtime.setRegisterProbe((address: string, port: number, own: DeviceInfo,
        expectedFingerprint: string): Promise<ExchangeOutcome> => {
        probeCalls.push(`${address}:${port}:${expectedFingerprint}`);
        const errOutcome: ExchangeOutcome = {
          ok: false, fingerprintHex: '', fingerprintMatches: false, statusCode: 0,
          responseText: '', bodyText: '', errorText: 'connect_timeout', timedOut: true
        };
        return Promise.resolve(errOutcome);
      });
      await fixture.runtime.rescan();
      // 组播外补出向探测：仅离线记录被单播重探（在线记录零探测），地址端口指纹对位
      expect(probeCalls.length).assertEqual(1);
      expect(probeCalls[0]).assertEqual('192.168.1.50:53317:fp-off');
      expect(fixture.lastEvent().payload).assertEqual('peer:rescan:settled');
    });

    it('rescan_probeSuccessRevivesOfflinePeer', 0, async () => {
      const fixture: RescanFixture = new RescanFixture();
      fixture.registry.upsert(makeOwnDeviceInfo('fp-off', 'Box', false, 'OfflinePeer', 53317), '192.168.1.50');
      fixture.clock.nowMs += PEER_ONLINE_TIMEOUT_MS + 1;
      fixture.runtime.setRegisterProbe((address: string, port: number, own: DeviceInfo,
        expectedFingerprint: string): Promise<ExchangeOutcome> => {
        const okPeer: DeviceInfo = makeOwnDeviceInfo('fp-off', 'Box', false, 'OfflinePeer', 53317);
        const okOutcome: ExchangeOutcome = {
          ok: true, fingerprintHex: 'fp-off', fingerprintMatches: true, statusCode: 200,
          responseText: `HTTP/1.1 200 OK\r\nContent-Type: application/json\r\n\r\n${deviceInfoToJson(okPeer)}`,
          bodyText: deviceInfoToJson(okPeer), errorText: '', timedOut: false
        };
        return Promise.resolve(okOutcome);
      });
      await fixture.runtime.rescan();
      // 探测成功→registry upsert 刷新 lastSeen 复通+PEERS_CHANGED 事件（先于 settled）
      const views: PeerView[] = fixture.runtime.listPeers();
      expect(views.length).assertEqual(1);
      expect(views[0].online).assertTrue();
      let probeEmitted: boolean = false;
      for (const event of fixture.events) {
        if (event.payload === 'peer:fp-off:probe') {
          probeEmitted = true;
        }
      }
      expect(probeEmitted).assertTrue();
      // 备注镜像不动（重探与手动添加分档：零 manual note 入库）
      await flush();
      expect(views[0].manual).assertFalse();
    });

    it('probePeer_reachesSinglePeerPreservingNote', 0, async () => {
      const fixture: RescanFixture = new RescanFixture();
      fixture.registry.upsert(makeOwnDeviceInfo('fp-off', 'Box', false, 'OfflinePeer', 53317), '192.168.1.50');
      fixture.clock.nowMs += PEER_ONLINE_TIMEOUT_MS + 1;
      // 既有备注（别名+非 manual 位）先行入镜像——重探不得触碰
      fixture.runtime.upsertNote({ fingerprint: 'fp-off', noteAlias: '自定义名', manual: false,
        address: '192.168.1.50', port: 53317 });
      let probedAddress: string = '';
      fixture.runtime.setRegisterProbe((address: string, port: number, own: DeviceInfo,
        expectedFingerprint: string): Promise<ExchangeOutcome> => {
        probedAddress = address;
        const okPeer: DeviceInfo = makeOwnDeviceInfo('fp-off', 'Box', false, 'OfflinePeer', 53317);
        const okOutcome: ExchangeOutcome = {
          ok: true, fingerprintHex: 'fp-off', fingerprintMatches: true, statusCode: 200,
          responseText: `HTTP/1.1 200 OK\r\nContent-Type: application/json\r\n\r\n${deviceInfoToJson(okPeer)}`,
          bodyText: deviceInfoToJson(okPeer), errorText: '', timedOut: false
        };
        return Promise.resolve(okOutcome);
      });
      const outcome: ManualPeerOutcome = await fixture.runtime.probePeer('192.168.1.50', 53317, 'fp-off');
      expect(outcome.ok).assertTrue();
      expect(probedAddress).assertEqual('192.168.1.50');
      const views: PeerView[] = fixture.runtime.listPeers();
      expect(views.length).assertEqual(1);
      expect(views[0].online).assertTrue();
      expect(views[0].noteAlias).assertEqual('自定义名');
      expect(views[0].manual).assertFalse();
    });

    it('probePeer_failureKeepsRegistryUntouched', 0, async () => {
      const fixture: RescanFixture = new RescanFixture();
      fixture.registry.upsert(makeOwnDeviceInfo('fp-off', 'Box', false, 'OfflinePeer', 53317), '192.168.1.50');
      fixture.clock.nowMs += PEER_ONLINE_TIMEOUT_MS + 1;
      const seenBefore: number = fixture.runtime.listPeers()[0].lastSeenMs;
      fixture.runtime.setRegisterProbe((_address: string, _port: number, _own: DeviceInfo,
        _expectedFingerprint: string): Promise<ExchangeOutcome> => {
        return Promise.reject(new Error('outbound_unavailable'));
      });
      const outcome: ManualPeerOutcome = await fixture.runtime.probePeer('192.168.1.50', 53317, 'fp-off');
      // 异常归 outcome（不 reject）：错误文本透传，registry 原样（lastSeen 不动）
      expect(outcome.ok).assertFalse();
      expect(outcome.errorText).assertEqual('outbound_unavailable');
      expect(fixture.runtime.listPeers()[0].lastSeenMs).assertEqual(seenBefore);
      expect(fixture.events.length).assertEqual(0);
    });

    it('probePeer_probeUnavailableReportsReason', 0, async () => {
      const fixture: RescanFixture = new RescanFixture();
      // 探测件未注入（registerProbe 缺席）：unavailable 归 outcome 不入 registry
      const outcome: ManualPeerOutcome = await fixture.runtime.probePeer('192.168.1.50', 53317, 'fp-x');
      expect(outcome.ok).assertFalse();
      expect(outcome.errorText).assertEqual('register_probe_unavailable');
      expect(fixture.runtime.listPeers().length).assertEqual(0);
    });

    it('gallerySink_grantedSaveBackfillsUriNoCleanup', 0, async () => {
      const fixture: GalleryFixture = new GalleryFixture();
      await fixture.runtime.start();
      fixture.runtime.setForeground(true);
      const events: string[] = [];
      fixture.hub.subscribe((event: EngineEvent): void => {
        events.push(event.payload);
      });
      const established = requireEstablished(fixture.server);
      established('s-g1', makeMediaRequest());
      const handler: ReceiveCoordinator = requireHandler(fixture.runtime);
      handler.onCompleted('s-g1', mediaSaved());
      await flush();
      // 已授→即存，galleryUri 回补＋gallery:saved 事件；默认双落不清副本
      expect(fixture.gallery.saveCalls.length).assertEqual(1);
      expect(fixture.gallery.saveCalls[0]).assertEqual('/storage/dl-pkg/a.png');
      expect(events).assertContain('gallery:saved');
      expect(fixture.dir.unlinked.length).assertEqual(0);
      const recent: HistoryEntryRecord[] = await fixture.history.queryRecent('incoming', 10);
      expect(recent[0].galleryUri).assertEqual('file://media/Photo/1/a.png');
      expect(recent[0].galleryPending).assertFalse();
      expect(recent[0].sourcePath).assertEqual('/storage/dl-pkg/a.png');
      fixture.runtime.stop();
    });

    it('gallerySink_keepCopyOffCleansAfterBothSettled', 0, async () => {
      const fixture: GalleryFixture = new GalleryFixture();
      await fixture.runtime.start();
      fixture.runtime.setForeground(true);
      const off: SettingsSnapshot = defaultSettings();
      off.galleryKeepDownloadCopy = false;
      fixture.runtime.saveSettings(off);
      const events: string[] = [];
      fixture.hub.subscribe((event: EngineEvent): void => {
        events.push(event.payload);
      });
      const established = requireEstablished(fixture.server);
      established('s-g2', makeMediaRequest());
      const handler: ReceiveCoordinator = requireHandler(fixture.runtime);
      handler.onCompleted('s-g2', mediaSaved());
      await flush();
      // 关态：图库成功→双 sink 落定→unlink 副本＋sourcePath 改写 galleryUri
      expect(fixture.gallery.saveCalls.length).assertEqual(1);
      expect(fixture.dir.unlinked).assertContain('/storage/dl-pkg/a.png');
      expect(events).assertContain('history:gallerycleaned');
      const recent: HistoryEntryRecord[] = await fixture.history.queryRecent('incoming', 10);
      expect(recent[0].sourcePath).assertEqual('file://media/Photo/1/a.png');
      expect(recent[0].galleryUri).assertEqual('file://media/Photo/1/a.png');
      fixture.runtime.stop();
    });

    it('gallerySink_notGrantedForegroundLazyRequestThenPending', 0, async () => {
      const fixture: GalleryFixture = new GalleryFixture();
      fixture.gallery.granted = false;
      await fixture.runtime.start();
      fixture.runtime.setForeground(true);
      const established = requireEstablished(fixture.server);
      established('s-g3', makeMediaRequest());
      const handler: ReceiveCoordinator = requireHandler(fixture.runtime);
      handler.onCompleted('s-g3', mediaSaved());
      await flush();
      // 未请求态 ∧ 前台→懒申请一次（fake 拒）→pending 登记携快照＋置请求标记
      expect(fixture.gallery.ensureCalls).assertEqual(1);
      expect(fixture.gallery.saveCalls.length).assertEqual(0);
      const recent: HistoryEntryRecord[] = await fixture.history.queryRecent('incoming', 10);
      expect(recent[0].galleryPending).assertTrue();
      expect(recent[0].galleryKeepCopy).assertTrue();
      expect((await fixture.settings.load()).galleryPermissionRequested).assertTrue();
      fixture.runtime.stop();
    });

    it('gallerySink_nonMediaNoPermissionDialog', 0, async () => {
      // 先计划后权限：非媒体收向（plan 全 skip）不懒申请——未授未请求态 ∧ 前台
      // 也不弹权限框（收任意文件即弹的旧形态封口）
      const fixture: GalleryFixture = new GalleryFixture();
      fixture.gallery.granted = false;
      await fixture.runtime.start();
      fixture.runtime.setForeground(true);
      const established = requireEstablished(fixture.server);
      established('s-g6', makeRequest());
      const handler: ReceiveCoordinator = requireHandler(fixture.runtime);
      handler.onCompleted('s-g6', savedTwo());
      await flush();
      expect(fixture.gallery.ensureCalls).assertEqual(0);
      expect(fixture.gallery.saveCalls.length).assertEqual(0);
      expect((await fixture.settings.load()).galleryPermissionRequested).assertFalse();
      fixture.runtime.stop();
    });

    it('gallerySink_grantOnLazyRequestReplansToSave', 0, async () => {
      // 先计划后权限：未授媒体收向懒申请获授→按现势态重出计划即存（save），
      // 不落 pending
      const fixture: GalleryFixture = new GalleryFixture();
      fixture.gallery.granted = false;
      fixture.gallery.ensureResult = true;
      await fixture.runtime.start();
      fixture.runtime.setForeground(true);
      const established = requireEstablished(fixture.server);
      established('s-g7', makeMediaRequest());
      const handler: ReceiveCoordinator = requireHandler(fixture.runtime);
      handler.onCompleted('s-g7', mediaSaved());
      await flush();
      expect(fixture.gallery.ensureCalls).assertEqual(1);
      expect(fixture.gallery.saveCalls.length).assertEqual(1);
      expect(fixture.gallery.saveCalls[0]).assertEqual('/storage/dl-pkg/a.png');
      const recent: HistoryEntryRecord[] = await fixture.history.queryRecent('incoming', 10);
      expect(recent[0].galleryPending).assertFalse();
      expect(recent[0].galleryUri).assertEqual('file://media/Photo/1/a.png');
      fixture.runtime.stop();
    });

    it('gallerySink_deniedNoReRequestPending', 0, async () => {
      const fixture: GalleryFixture = new GalleryFixture();
      fixture.gallery.granted = false;
      await fixture.runtime.start();
      fixture.runtime.setForeground(true);
      const denied: SettingsSnapshot = defaultSettings();
      denied.galleryPermissionRequested = true;
      fixture.runtime.saveSettings(denied);
      const established = requireEstablished(fixture.server);
      established('s-g4', makeMediaRequest());
      const handler: ReceiveCoordinator = requireHandler(fixture.runtime);
      handler.onCompleted('s-g4', mediaSaved());
      await flush();
      // 已拒态→不重弹（ensureCalls=0）→pending
      expect(fixture.gallery.ensureCalls).assertEqual(0);
      const recent: HistoryEntryRecord[] = await fixture.history.queryRecent('incoming', 10);
      expect(recent[0].galleryPending).assertTrue();
      fixture.runtime.stop();
    });

    it('gallerySink_autoSaveOffNoAction', 0, async () => {
      const fixture: GalleryFixture = new GalleryFixture();
      await fixture.runtime.start();
      fixture.runtime.setForeground(true);
      const off: SettingsSnapshot = defaultSettings();
      off.galleryAutoSave = false;
      fixture.runtime.saveSettings(off);
      const established = requireEstablished(fixture.server);
      established('s-g5', makeMediaRequest());
      const handler: ReceiveCoordinator = requireHandler(fixture.runtime);
      handler.onCompleted('s-g5', mediaSaved());
      await flush();
      expect(fixture.gallery.saveCalls.length).assertEqual(0);
      const recent: HistoryEntryRecord[] = await fixture.history.queryRecent('incoming', 10);
      expect(recent[0].galleryPending ?? false).assertFalse();
      expect(recent[0].galleryUri ?? '').assertEqual('');
      fixture.runtime.stop();
    });

    it('consumeGalleryPending_savesAndCleansBySnapshot', 0, async () => {
      const fixture: GalleryFixture = new GalleryFixture();
      await fixture.runtime.start();
      // 先登记 pending（关态快照 keepCopy=false）：未授前台懒申请拒→pending
      fixture.gallery.granted = false;
      fixture.runtime.setForeground(true);
      const off: SettingsSnapshot = defaultSettings();
      off.galleryKeepDownloadCopy = false;
      fixture.runtime.saveSettings(off);
      let established = requireEstablished(fixture.server);
      established('s-g6', makeMediaRequest());
      let handler: ReceiveCoordinator = requireHandler(fixture.runtime);
      handler.onCompleted('s-g6', mediaSaved());
      await flush();
      expect((await fixture.history.queryGalleryPending()).length).assertEqual(1);
      // 授予后前台补存→按携带快照（keepCopy=false）清理
      fixture.gallery.granted = true;
      await fixture.runtime.consumeGalleryPending();
      await flush();
      expect(fixture.gallery.saveCalls.length).assertEqual(1);
      expect(fixture.dir.unlinked).assertContain('/storage/dl-pkg/a.png');
      expect((await fixture.history.queryGalleryPending()).length).assertEqual(0);
      const recent: HistoryEntryRecord[] = await fixture.history.queryRecent('incoming', 10);
      expect(recent[0].galleryUri).assertEqual('file://media/Photo/1/a.png');
      fixture.runtime.stop();
    });

    it('consumeGalleryPending_switchOffClearsPending', 0, async () => {
      const fixture: GalleryFixture = new GalleryFixture();
      fixture.gallery.granted = false;
      await fixture.runtime.start();
      fixture.runtime.setForeground(true);
      const established = requireEstablished(fixture.server);
      established('s-g7', makeMediaRequest());
      const handler: ReceiveCoordinator = requireHandler(fixture.runtime);
      handler.onCompleted('s-g7', mediaSaved());
      await flush();
      expect((await fixture.history.queryGalleryPending()).length).assertEqual(1);
      // 图库开关现势关→懒清空不补存
      const off: SettingsSnapshot = defaultSettings();
      off.galleryAutoSave = false;
      fixture.runtime.saveSettings(off);
      fixture.gallery.granted = true;
      await fixture.runtime.consumeGalleryPending();
      expect((await fixture.history.queryGalleryPending()).length).assertEqual(0);
      expect(fixture.gallery.saveCalls.length).assertEqual(0);
      fixture.runtime.stop();
    });

    it('consumeGalleryPending_hardErrorClearsPermissionKeeps', 0, async () => {
      const fixture: GalleryFixture = new GalleryFixture();
      fixture.gallery.granted = false;
      await fixture.runtime.start();
      fixture.runtime.setForeground(true);
      const established = requireEstablished(fixture.server);
      established('s-g8', makeMediaRequest());
      const handler: ReceiveCoordinator = requireHandler(fixture.runtime);
      handler.onCompleted('s-g8', mediaSaved());
      await flush();
      expect((await fixture.history.queryGalleryPending()).length).assertEqual(1);
      // 硬错误（permissionDenied=false）→清 pending 落定
      fixture.gallery.granted = true;
      fixture.gallery.saveOk = false;
      fixture.gallery.savePermissionDenied = false;
      await fixture.runtime.consumeGalleryPending();
      expect((await fixture.history.queryGalleryPending()).length).assertEqual(0);
      fixture.runtime.stop();
    });

    it('saveHistoryEntryToGallery_manualOnlyAddsNoCleanup', 0, async () => {
      const fixture: GalleryFixture = new GalleryFixture();
      await fixture.runtime.start();
      const off: SettingsSnapshot = defaultSettings();
      off.galleryKeepDownloadCopy = false;
      fixture.runtime.saveSettings(off);
      const record: HistoryEntryRecord = {
        direction: 'incoming', peerFingerprint: 'fp-sender', peerAlias: 'SenderAlias',
        fileName: 'a.png', size: 10, finishedAtMs: 1000, terminalState: 'completed', reason: '',
        sourcePath: '/storage/dl-pkg/a.png', fileType: 'image/png', fileId: 'f1'
      };
      await fixture.history.insertEntries([record]);
      const outcome: GallerySaveOutcome = await fixture.runtime.saveHistoryEntryToGallery(record);
      await flush();
      expect(outcome.ok).assertTrue();
      // 手动只增不删：回补 galleryUri，不清副本（即便 keepCopy 关）
      expect(fixture.dir.unlinked.length).assertEqual(0);
      const recent: HistoryEntryRecord[] = await fixture.history.queryRecent('incoming', 10);
      expect(recent[0].galleryUri).assertEqual('file://media/Photo/1/a.png');
      expect(recent[0].sourcePath).assertEqual('/storage/dl-pkg/a.png');
      fixture.runtime.stop();
    });

    it('saveHistoryEntryToGallery_saveButtonContextToFace', 0, async () => {
      // SaveButton 语境接线：手动保存携 save-button（安全组件短时授权令牌语境）
      // 入网关——网关据此走 createAssetWithShortTermPermission（语境错配即 401 根因）
      const fixture: GalleryFixture = new GalleryFixture();
      await fixture.runtime.start();
      const record: HistoryEntryRecord = {
        direction: 'incoming', peerFingerprint: 'fp-sender', peerAlias: 'SenderAlias',
        fileName: 'a.png', size: 10, finishedAtMs: 1000, terminalState: 'completed', reason: '',
        sourcePath: '/storage/dl-pkg/a.png', fileType: 'image/png', fileId: 'f1'
      };
      await fixture.history.insertEntries([record]);
      await fixture.runtime.saveHistoryEntryToGallery(record);
      await flush();
      expect(fixture.gallery.saveContexts.length).assertEqual(1);
      expect(fixture.gallery.saveContexts[0]).assertEqual('save-button');
      fixture.runtime.stop();
    });

    it('saveHistoryEntryToGallery_failureFallbackOutcomePropagated', 0, async () => {
      // 失败回落：网关失败 ok=false＋reason 透传出引擎，不回补 galleryUri（手动
      // 兜底可重试，UI 呈失败 Toast）
      const fixture: GalleryFixture = new GalleryFixture();
      await fixture.runtime.start();
      fixture.gallery.saveOk = false;
      const record: HistoryEntryRecord = {
        direction: 'incoming', peerFingerprint: 'fp-sender', peerAlias: 'SenderAlias',
        fileName: 'a.png', size: 10, finishedAtMs: 1000, terminalState: 'completed', reason: '',
        sourcePath: '/storage/dl-pkg/a.png', fileType: 'image/png', fileId: 'f1'
      };
      await fixture.history.insertEntries([record]);
      const outcome: GallerySaveOutcome = await fixture.runtime.saveHistoryEntryToGallery(record);
      await flush();
      expect(outcome.ok).assertFalse();
      expect(outcome.reason).assertEqual('fake_save_failed');
      expect(fixture.gallery.saveContexts[0]).assertEqual('save-button');
      const recent: HistoryEntryRecord[] = await fixture.history.queryRecent('incoming', 10);
      expect(recent[0].galleryUri ?? '').assertEqual('');
      fixture.runtime.stop();
    });

    it('gallerySink_autoSavePersistentContextDefault', 0, async () => {
      // 自动保存语境不动钉：接收完成即存缺省 persistent-permission（常驻
      // WRITE_IMAGEVIDEO 权限语境走普通 createAsset，SaveButton 语境分立零扰动）
      const fixture: GalleryFixture = new GalleryFixture();
      await fixture.runtime.start();
      fixture.runtime.setForeground(true);
      const established: (sessionId: string, request: IncomingRequest) => void = requireEstablished(fixture.server);
      established('s-ctx', makeMediaRequest());
      const handler: ReceiveCoordinator = requireHandler(fixture.runtime);
      handler.onCompleted('s-ctx', mediaSaved());
      await flush();
      expect(fixture.gallery.saveContexts.length).assertEqual(1);
      expect(fixture.gallery.saveContexts[0]).assertEqual('persistent-permission');
      fixture.runtime.stop();
    });

    it('revealHistoryEntry_galleryUriPriorityAndFallback', 0, async () => {
      const fixture: GalleryFixture = new GalleryFixture();
      await fixture.runtime.start();
      const record: HistoryEntryRecord = {
        direction: 'incoming', peerFingerprint: 'fp-sender', peerAlias: 'SenderAlias',
        fileName: 'a.png', size: 10, finishedAtMs: 1000, terminalState: 'completed', reason: '',
        sourcePath: '/storage/dl-pkg/a.png', fileType: 'image/png',
        galleryUri: 'file://media/Photo/1/a.png'
      };
      // galleryUri 优先相册定位
      const opened: RevealOutcome = await fixture.runtime.revealHistoryEntry(record);
      expect(opened).assertEqual('opened');
      expect(fixture.reveal.targets[0].path).assertEqual('file://media/Photo/1/a.png');
      // 相册通道 unavailable→回落 sourcePath 乙批链（二次揭示先重试相册 targets[1]，再回落 targets[2]）
      fixture.reveal.outcome = 'unavailable';
      const fallback: RevealOutcome = await fixture.runtime.revealHistoryEntry(record);
      expect(fixture.reveal.targets[2].path).assertEqual('/storage/dl-pkg/a.png');
      expect(fallback).assertEqual('unavailable');
      fixture.runtime.stop();
    });
  });
}