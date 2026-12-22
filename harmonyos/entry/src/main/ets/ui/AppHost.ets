/**
 * 产品总装（ui 装配层）：EngineRuntime 设备件真实工厂组装 + EngineHooks UI 实现 +
 * 通知/实况窗/长时任务/胶囊事件链接线。装配链内序：identity 就绪
 * （IdentityVault+PocCertIssuer，加载失败容错——网络件启动失败由引擎归 error 态）
 * →三库+AssetPinStore（asset 后端）+sessionPin 实例→TlsOutboundClient（loadPin
 * 临时覆盖优先→持久记忆（N2）/readFileChunk 按活跃会话查询数据源/onUploadProgress
 * 桥接出站协调器）→announcer/server（会话生命周期双钩+决策 sessionId 登记+
 * onCompleted 落盘摘要持有）→EngineRuntime.start（后台启动不阻塞首帧）。
 *
 * UI 决策桥：incomingDecide=ReceiveConfirmSheet 挂起（前台直弹/后台可操作通知，
 * 返回=拒绝由 Index onBackPress 桥）；60s UI 收尾兜底计时器消费
 * INCOMING_DECISION_TIMEOUT_SECS 单源（协议超时唯一源=服务器 awaitDecisionOutcome
 * race，本计时器仅 UI 收尾呈现：dismiss+Toast）；pinPrompt=PeerPinDialog 挂起
 * （remember 勾选通道，取消/遮罩=resolve null）。
 *
 * 拒收气泡触发链（Minor11）：reject:<fingerprint> 引擎事件（acceptsEvent 乱序丢弃）
 * →rejectBubbleEligible 每设备首现一次判定→首现气泡/复现降级 Toast。
 * 实况窗/长时任务/结果通知/常驻通知由快照事件链驱动（与 SbCapsule 同源）：
 * 首个会话入窗起 DATA_TRANSFER/全终态止；终态离开活跃表→noticeScenario 判定
 * 后台结果通知（前台页面本体呈现）。前后台桥由 EntryAbility 供给。
 * PIN 值全程不入日志/事件/UI 状态（Constraint 3）——临时面与持久面之外无落点。
 */
import { common } from '@kit.AbilityKit';
import { deviceInfo } from '@kit.BasicServicesKit';
import { hilog } from '@kit.PerformanceAnalysisKit';
import { relationalStore, preferences } from '@kit.ArkData';
import { fileIo as fs } from '@kit.CoreFileKit';
import { EngineRuntime, EngineParts, EngineHooks, DecisionResolver } from '../runtime/EngineRuntime';
import { AppSnapshot, TransferView } from '../runtime/Snapshot';
import { OutboundCoordinator, SessionPinSlot, PinPromptOutcome } from '../runtime/OutboundCoordinator';
import { ReceiveCoordinator, rejectBubbleEligible } from '../runtime/ReceiveCoordinator';
import { IncomingTransferHandler, IncomingRequest, AuthorizationResult,
  SavedFileSummary } from '../policy/IncomingTransferHandler';
import { OutboundExecutor, OutboundSpec, OutboundResult } from '../core/transfer/OutboundQueue';
import { PeerRegistry } from '../core/discovery/PeerRegistry';
import { EventHub, EngineEvent, acceptsEvent } from '../core/session/EventHub';
import { DeviceInfo, makeOwnDeviceInfo, deviceInfoToJson, TRANSFER_PORT } from '../core/discovery/DeviceInfo';
import { HistoryEntryRecord } from '../core/history/HistoryPrune';
import { INCOMING_DECISION_TIMEOUT_SECS } from '../core/session/RetrySpec';
import { IdentityVault } from '../netstack/IdentityVault';
import { PocCertIssuer } from '../poc/identity/PocCertIssuer';
import { MulticastAnnouncer } from '../netstack/MulticastAnnouncer';
import { HttpServerSubset } from '../netstack/HttpServerSubset';
import { TlsOutboundClient, ExchangeOutcome } from '../netstack/TlsOutboundClient';
import { CryptoDigestSource } from '../netstack/CertDigest';
import { NotifyGateway, noticeScenario } from '../netstack/NotifyGateway';
import { LiveViewTracker } from '../netstack/LiveViewTracker';
import { BackgroundTaskGuard } from '../netstack/BackgroundTaskGuard';
import { HistoryStore } from '../store/HistoryStore';
import { PeerStore } from '../store/PeerStore';
import { SettingsStore, defaultSettings } from '../store/SettingsStore';
import { AssetPinStore, assetPinBackend } from '../store/AssetPinStore';
import { CREATE_PEER_TABLE_SQL, CREATE_HISTORY_TABLE_SQL } from '../store/StoreSchema';
import { AppViewModel, ReceiveConfirmOverlay, PeerPinOverlay, RejectBubbleItem } from './AppModels';
import { NavIntent, WANT_ROUTE_KEY, ConfirmCandidate, matchConfirmCandidate } from './viewmodel/NavParams';
import { ReceiveSavedRef } from './viewmodel/ReceiveViewModel';
import { localeString, localeStringFormat } from './theme/LocaleText';

const LOG_DOMAIN = 0x0000;
const LOG_TAG = 'AirLane';
const STORE_NAME = 'airlane.db';
const SETTINGS_STORE_NAME = 'airlane-settings';

/** 接收确认挂起项（resolve 唯一出口；timerId=60s UI 收尾兜底计时器）。 */
interface PendingConfirm {
  request: IncomingRequest;
  sessionId: string;
  resolve: (accepted: boolean) => void;
  timerId: number;
}

/** 对端 PIN 挂起项（FIFO——单槽覆盖层排队呈现）。 */
interface PendingPin {
  targetAlias: string;
  targetFingerprint: string;
  resolve: (outcome: PinPromptOutcome | null) => void;
}

/** 活跃会话跟踪元数据（终态离开活跃表时结果通知/实况窗收尾的数据源）。 */
interface ActiveSessionInfo {
  direction: 'incoming' | 'outgoing';
  fingerprint: string;
  alias: string;
  fileCount: number;
  startMs: number;
}

/**
 * S06 路由参数（装配侧发起契约）：savedRef 为装配侧持有的同一实例持有器
 * （onCompleted 填充，S06 终态路由携入 S07 冲突重命名说明）。
 */
export interface ReceiveNavParam {
  sessionId: string;
  request: IncomingRequest | null;
  savedRef: ReceiveSavedRef;
}

/**
 * 本次 PIN 临时通道内存实现（runtime 私有内存面）：hold 同指纹覆盖/release 幂等；
 * 值不落日志/事件/UI 状态，终点唯一为出站 ?pin= 拼装（loadPin 临时覆盖优先）。
 */
class MemorySessionPin implements SessionPinSlot {
  private held: Map<string, string> = new Map();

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

/**
 * 出站执行器桥（OutboundExecutor 类实现）：委托 TlsOutboundClient，入窗/离窗
 * 登记活跃会话集（readFileChunk 按会话查询 fileSources 数据源的检索范围）。
 */
class OutboundExecutorBridge implements OutboundExecutor {
  private clientOf: () => TlsOutboundClient | null;
  private onEnter: (sessionId: string) => void;
  private onLeave: (sessionId: string) => void;

  constructor(clientOf: () => TlsOutboundClient | null, onEnter: (sessionId: string) => void,
    onLeave: (sessionId: string) => void) {
    this.clientOf = clientOf;
    this.onEnter = onEnter;
    this.onLeave = onLeave;
  }

  async start(spec: OutboundSpec, sessionId: string): Promise<OutboundResult> {
    this.onEnter(sessionId);
    try {
      const client: TlsOutboundClient | null = this.clientOf();
      if (client === null) {
        const unavailable: OutboundResult = { sessionId: sessionId, success: false, failureCode: 'connection_lost' };
        return unavailable;
      }
      return await client.start(spec, sessionId);
    } finally {
      this.onLeave(sessionId);
    }
  }

  cancelInFlight(sessionId: string): Promise<void> {
    const client: TlsOutboundClient | null = this.clientOf();
    return client !== null ? client.cancelInFlight(sessionId) : Promise.resolve();
  }
}

/**
 * 接收处理器桥（IncomingTransferHandler 类实现）：六方法委托接收协调器；
 * onCompleted 先行填充落盘摘要持有器（S07 冲突重命名说明数据源）再入史。
 */
class ReceiveHandlerBridge implements IncomingTransferHandler {
  private coordinator: ReceiveCoordinator;
  private fillSaved: (sessionId: string, saved: SavedFileSummary[]) => void;

  constructor(coordinator: ReceiveCoordinator, fillSaved: (sessionId: string, saved: SavedFileSummary[]) => void) {
    this.coordinator = coordinator;
    this.fillSaved = fillSaved;
  }

  authorize(request: IncomingRequest): AuthorizationResult {
    return this.coordinator.authorize(request);
  }

  stagingPath(request: IncomingRequest, fileId: string): string {
    return this.coordinator.stagingPath(request, fileId);
  }

  onProgress(sessionId: string, fileId: string, progressPercent: number): void {
    this.coordinator.onProgress(sessionId, fileId, progressPercent);
  }

  onCompleted(sessionId: string, saved: SavedFileSummary[]): void {
    this.fillSaved(sessionId, saved);
    this.coordinator.onCompleted(sessionId, saved);
  }

  onFailed(sessionId: string, reason: string): void {
    this.coordinator.onFailed(sessionId, reason);
  }

  onCancelled(sessionId: string): void {
    this.coordinator.onCancelled(sessionId);
  }
}

/** 出站数据源读块（fs 按偏移读；短读由 streamUploadBody 守卫）。 */
function readChunkFs(uri: string, offset: number, length: number): Promise<ArrayBuffer> {
  try {
    const file: fs.File = fs.openSync(uri, fs.OpenMode.READ_ONLY);
    const buffer: ArrayBuffer = new ArrayBuffer(length);
    const read: number = fs.readSync(file.fd, buffer, { offset: offset, length: length });
    fs.closeSync(file);
    return Promise.resolve(buffer.slice(0, read));
  } catch (err) {
    return Promise.reject(err as Error);
  }
}

export class AppHost {
  private static instance: AppHost | null = null;

  /** 进程内单例挂载（EntryAbility 组装，Index 经 current 消费）。 */
  static mount(host: AppHost): void {
    AppHost.instance = host;
  }

  static current(): AppHost | null {
    return AppHost.instance;
  }

  readonly model: AppViewModel = new AppViewModel();
  private context: common.UIAbilityContext;
  private engine: EngineRuntime | null = null;
  private identityVault: IdentityVault;
  private registry: PeerRegistry = new PeerRegistry(null, '');
  private hub: EventHub = new EventHub(null);
  private server: HttpServerSubset = new HttpServerSubset();
  private announcer: MulticastAnnouncer;
  private outbound: TlsOutboundClient | null = null;
  private pinStore: AssetPinStore;
  private sessionPin: MemorySessionPin = new MemorySessionPin();
  private notify: NotifyGateway;
  private liveView: LiveViewTracker;
  private bgGuard: BackgroundTaskGuard;
  private foregroundValue: boolean = true;
  private rejectSeen: Set<string> = new Set();
  private lastEventSequence: number = 0;
  private pendingConfirms: PendingConfirm[] = [];
  private pendingPins: PendingPin[] = [];
  private decisionSessions: Map<IncomingRequest, string> = new Map();
  private incomingRequests: Map<string, IncomingRequest> = new Map();
  private savedRefs: Map<string, ReceiveSavedRef> = new Map();
  private activeOutbound: Set<string> = new Set();
  private activeInfos: Map<string, ActiveSessionInfo> = new Map();
  private trackedSessionId: string = '';
  private prevActiveCount: number = 0;
  private prevOnlineCount: number = -1;
  private pinAttempts: Map<string, number> = new Map();
  private readyHandlers: (() => void)[] = [];
  private readyValue: boolean = false;
  private bootstrapped: boolean = false;
  private hubHandler: (event: EngineEvent) => void;

  constructor(context: common.UIAbilityContext) {
    this.context = context;
    this.identityVault = new IdentityVault(new PocCertIssuer(context));
    this.pinStore = new AssetPinStore(assetPinBackend());
    this.notify = new NotifyGateway(context, (line: string): void => {
      this.log(line);
    });
    this.liveView = new LiveViewTracker(context, (line: string): void => {
      this.log(line);
    });
    this.bgGuard = new BackgroundTaskGuard((line: string): void => {
      this.log(line);
    });
    this.announcer = new MulticastAnnouncer(
      (address: string, port: number, own: DeviceInfo): Promise<void> => {
        return this.registerToPeer(address, port, own);
      },
      (line: string): void => {
        this.log(line);
      });
    this.hubHandler = (event: EngineEvent): void => {
      if (!acceptsEvent(this.lastEventSequence, event)) {
        return;
      }
      this.lastEventSequence = event.sequence;
      if (event.payload.startsWith('reject:')) {
        this.handleRejectEvent(event.payload.substring('reject:'.length));
      }
    };
  }

  /** 引擎动作面（装配完成前 null——页面禁用态如实呈现）。 */
  dispatch(): EngineRuntime | null {
    return this.engine;
  }

  isReady(): boolean {
    return this.readyValue;
  }

  onReady(handler: () => void): void {
    if (this.readyValue) {
      handler();
      return;
    }
    this.readyHandlers.push(handler);
  }

  /** 前后台桥（EntryAbility 供给）：回前台恢复挂起覆盖层与实况窗启动。 */
  setForeground(foreground: boolean): void {
    this.foregroundValue = foreground;
    if (foreground) {
      this.pumpOverlay();
      const snapshot: AppSnapshot | null = this.model.snapshot;
      if (snapshot !== null) {
        this.driveLiveView(snapshot);
      }
    }
  }

  /**
   * Want 回链分发（通知/实况窗/卡片点击）：decision 参数=通知动作钮决策
   * （sessionId 精确优先匹配挂起确认卡，指纹仅回退——同设备并发多 Ask 不串）；
   * route 三值→导航意图 S05/S06/S02。
   */
  handleWantRoute(parameters: Record<string, Object> | undefined): void {
    if (parameters === undefined) {
      return;
    }
    const decision: string = this.stringParam(parameters, 'decision');
    if (decision === 'accept' || decision === 'reject') {
      const fingerprint: string = this.stringParam(parameters, 'fingerprint');
      const sessionId: string = this.stringParam(parameters, 'sessionId');
      const candidates: ConfirmCandidate[] = [];
      for (const entry of this.pendingConfirms) {
        const candidate: ConfirmCandidate = {
          sessionId: entry.sessionId,
          fingerprint: entry.request.sender.fingerprint
        };
        candidates.push(candidate);
      }
      const index: number = matchConfirmCandidate(candidates, sessionId, fingerprint);
      if (index >= 0) {
        this.settleConfirm(this.pendingConfirms[index], decision === 'accept', false);
      }
      return;
    }
    const route: string = this.stringParam(parameters, WANT_ROUTE_KEY);
    const sessionId: string = this.stringParam(parameters, 'sessionId');
    if (route === 'session' || route === 'receive' || route === 'history') {
      const intent: NavIntent = { route: route, sessionId: sessionId };
      this.model.requestNavigation(intent);
    }
  }

  /** S06 路由参数供给（Index 回链消费；savedRef 同一实例持有器）。 */
  receiveNavParam(sessionId: string): ReceiveNavParam {
    const request: IncomingRequest | undefined = this.incomingRequests.get(sessionId);
    const ref: ReceiveSavedRef | undefined = this.savedRefs.get(sessionId);
    const empty: ReceiveSavedRef = { items: [] };
    const param: ReceiveNavParam = {
      sessionId: sessionId,
      request: request !== undefined ? request : null,
      savedRef: ref !== undefined ? ref : empty
    };
    return param;
  }

  /** 确认卡对端信任徽章查询（registry 信任位）。 */
  isTrusted(fingerprint: string): boolean {
    return this.registry.isTrusted(fingerprint);
  }

  /** 引擎事件总线（自检台走查经真实事件链注入拒收事件等消费）。 */
  engineHub(): EventHub {
    return this.hub;
  }

  /**
   * 装配启动（后台执行不阻塞首帧）：identity 加载失败显式打点不静默重建——
   * vault 未加载态继续装配，网络件启动失败由引擎容错为 error 态（S01 空态+
   * 引擎错误行）；持久化开库失败回退内存形态（store 文档化兜底）。
   */
  async bootstrap(): Promise<void> {
    if (this.bootstrapped) {
      return;
    }
    this.bootstrapped = true;
    try {
      await this.identityVault.load(this.context);
    } catch (err) {
      this.log(`身份加载失败（asset 运行挂真机）: ${(err as Error).message}`);
    }
    // 注册表自滤需本机指纹：身份加载后以指纹重建（构造期空表无损失）
    this.registry = new PeerRegistry(null, this.identityVault.fingerprintHex);
    const rdb: relationalStore.RdbStore | null = await this.openStore();
    const prefs: preferences.Preferences | null = await this.openPreferences();
    const history: HistoryStore = new HistoryStore(rdb);
    const notes: PeerStore = new PeerStore(rdb);
    const settings: SettingsStore = new SettingsStore(prefs);
    this.outbound = new TlsOutboundClient(
      this.identityVault,
      new CryptoDigestSource(),
      (): DeviceInfo => makeOwnDeviceInfo(this.identityVault.fingerprintHex, deviceInfo.productModel,
        false, this.currentAlias(), TRANSFER_PORT),
      (fingerprint: string): string | null => {
        // N2 本次 PIN 临时覆盖优先→持久记忆（出站 PIN 取值唯一口）
        const temp: string | null = this.sessionPin.resolve(fingerprint);
        return temp !== null ? temp : this.pinStore.load(fingerprint);
      },
      (fileId: string, offset: number, length: number): Promise<ArrayBuffer> => {
        return this.readChunk(fileId, offset, length);
      },
      (line: string): void => {
        this.log(line);
      },
      (sessionId: string, fileId: string, percent: number): void => {
        const coordinator: OutboundCoordinator | null = this.engine !== null ?
          this.engine.outboundHandler() : null;
        if (coordinator !== null) {
          coordinator.onUploadProgress(sessionId, fileId, percent);
        }
      });
    const executor: OutboundExecutor = new OutboundExecutorBridge(
      (): TlsOutboundClient | null => this.outbound,
      (sessionId: string): void => {
        this.activeOutbound.add(sessionId);
      },
      (sessionId: string): void => {
        this.activeOutbound.delete(sessionId);
      });
    const parts: EngineParts = {
      identity: this.identityVault,
      announcerStart: (): Promise<void> => {
        return this.announcer.start(this.identityVault, this.registry, deviceInfo.productModel,
          (fingerprint: string, model: string, announce: boolean): string => {
            return deviceInfoToJson(makeOwnDeviceInfo(fingerprint, model, announce, this.currentAlias(), TRANSFER_PORT));
          });
      },
      serverStart: (resolver: DecisionResolver,
        established: (sessionId: string, request: IncomingRequest) => void,
        declined: (request: IncomingRequest, reason: string) => void): Promise<void> => {
        return this.startServer(resolver, established, declined);
      },
      executor: executor,
      registry: this.registry,
      hub: this.hub,
      history: history,
      notes: notes,
      settings: settings,
      pinStore: this.pinStore,
      sessionPin: this.sessionPin
    };
    const hooks: EngineHooks = {
      incomingDecide: (request: IncomingRequest): Promise<boolean | null> => {
        return this.decideIncoming(request);
      },
      pinPrompt: (targetAlias: string, targetFingerprint: string): Promise<PinPromptOutcome | null> => {
        return this.promptPin(targetAlias, targetFingerprint);
      }
    };
    const engine: EngineRuntime = new EngineRuntime(parts, hooks, null);
    this.engine = engine;
    engine.setStagingRoot(`${this.context.filesDir}/Download/AirLane`);
    engine.setRegisterProbe((address: string, port: number, own: DeviceInfo,
      expectedFingerprint: string): Promise<ExchangeOutcome> => {
      const client: TlsOutboundClient | null = this.outbound;
      if (client === null) {
        return Promise.reject(new Error('outbound_unavailable'));
      }
      return client.register(address, port, own, expectedFingerprint);
    });
    engine.onSnapshot((snapshot: AppSnapshot): void => {
      this.onSnapshot(snapshot);
    });
    // 会话终态退役联动清理：终态+入史后清对应请求原文/落盘摘要持有器条目。
    // S06/S07 页面持同一实例引用，摘表不影响已携入的冲突重命名说明数据。
    engine.onSessionRetired((sessionId: string): void => {
      this.incomingRequests.delete(sessionId);
      this.savedRefs.delete(sessionId);
    });
    this.hub.subscribe(this.hubHandler);
    await engine.start();
    this.model.applySnapshot(engine.getSnapshot());
    this.readyValue = true;
    this.notify.publishPersistent(this.onlineCountOf(engine.getSnapshot()));
    this.notify.ensurePermission().then((enabled: boolean): void => {
      if (enabled) {
        // 授权落定后常驻通知补发（授权前发布被系统拒的补偿）
        this.notify.publishPersistent(this.onlineCountOf(engine.getSnapshot()));
      }
    }).catch((err: Error): void => {
      this.log(`通知授权链异常: ${err.message}`);
    });
    const handlers: (() => void)[] = this.readyHandlers.slice();
    for (const handler of handlers) {
      handler();
    }
    this.log(`引擎就绪 status=${engine.status()} error=${engine.getSnapshot().runtimeError}`);
  }

  /** 运行收尾：引擎停+长时任务释放+实况窗收尾+常驻通知撤销+挂起计时器清除。 */
  dispose(): void {
    const engine: EngineRuntime | null = this.engine;
    if (engine !== null) {
      engine.stop();
    }
    this.hub.unsubscribe(this.hubHandler);
    for (const entry of this.pendingConfirms) {
      if (entry.timerId >= 0) {
        clearTimeout(entry.timerId);
      }
    }
    this.pendingConfirms = [];
    this.pendingPins = [];
    if (this.liveView.isRunning()) {
      this.liveView.finish('completed');
    }
    this.bgGuard.end();
    this.notify.cancelPersistent();
  }

  /**
   * 服务器启动（会话生命周期三钩装配）：decisionResolver 桥登记 sessionId
   * （request 对象身份键——incomingDecide 同对象消费）；onSessionEstablished
   * 桥持有请求原文与落盘摘要持有器；onDeclined 直通引擎拒绝入史钩（declined/
   * decision_timeout 纯历史无会话）；handler 委托接收协调器六方法（onCompleted
   * 先行填充 savedRef 供 S07 冲突重命名说明）。
   */
  private async startServer(resolver: DecisionResolver,
    established: (sessionId: string, request: IncomingRequest) => void,
    declined: (request: IncomingRequest, reason: string) => void): Promise<void> {
    const engine: EngineRuntime | null = this.engine;
    if (engine === null) {
      throw new Error('engine_unavailable');
    }
    const coordinator: ReceiveCoordinator | null = engine.receiveHandler();
    if (coordinator === null) {
      throw new Error('receive_coordinator_unavailable');
    }
    const handler: IncomingTransferHandler = new ReceiveHandlerBridge(coordinator,
      (sessionId: string, saved: SavedFileSummary[]): void => {
        const ref: ReceiveSavedRef | undefined = this.savedRefs.get(sessionId);
        if (ref !== undefined) {
          for (const item of saved) {
            ref.items.push(item);
          }
        }
      });
    const bridgedResolver: DecisionResolver =
      (sessionId: string, request: IncomingRequest): Promise<AuthorizationResult | null> => {
        this.decisionSessions.set(request, sessionId);
        return resolver(sessionId, request);
      };
    const bridgedEstablished = (sessionId: string, request: IncomingRequest): void => {
      this.incomingRequests.set(sessionId, request);
      const ref: ReceiveSavedRef = { items: [] };
      this.savedRefs.set(sessionId, ref);
      established(sessionId, request);
    };
    await this.server.start(this.identityVault, handler, this.registry,
      (submittedPin: string | null): boolean => engine.pinGate(submittedPin),
      deviceInfo.productModel,
      (fingerprint: string, model: string, announce: boolean): string => {
        return deviceInfoToJson(makeOwnDeviceInfo(fingerprint, model, announce, this.currentAlias(), TRANSFER_PORT));
      },
      (line: string): void => {
        this.log(line);
      },
      bridgedResolver, bridgedEstablished, declined);
  }

  /** 组播 register 回应（按地址取对端指纹供 E2 自比；未知指纹空值=失配断连）。 */
  private async registerToPeer(address: string, port: number, own: DeviceInfo): Promise<void> {
    const client: TlsOutboundClient | null = this.outbound;
    if (client === null) {
      return;
    }
    let expectedFp: string = '';
    for (const peer of this.registry.snapshot()) {
      if (peer.address === address) {
        expectedFp = peer.info.fingerprint;
        break;
      }
    }
    const result: ExchangeOutcome = await client.register(address, port, own, expectedFp);
    if (!result.ok) {
      this.log(`回 register 失败 → ${address}:${port}: ${result.errorText}`);
    }
  }

  /** 出站数据源查询：活跃会话 fileSources 按 fileId 检索（UUID 全局唯一）。 */
  private readChunk(fileId: string, offset: number, length: number): Promise<ArrayBuffer> {
    const coordinator: OutboundCoordinator | null = this.engine !== null ?
      this.engine.outboundHandler() : null;
    if (coordinator !== null) {
      for (const sessionId of this.activeOutbound) {
        const sources: Record<string, string> | null = coordinator.fileSourcesOf(sessionId);
        if (sources !== null) {
          const uri: string | undefined = sources[fileId];
          if (uri !== undefined) {
            return readChunkFs(uri, offset, length);
          }
        }
      }
    }
    return Promise.reject(new Error('file_not_found'));
  }

  /**
   * 接收决策挂起（EngineHooks.incomingDecide 实现，OverlayState 驱动）：前台
   * 直弹确认卡/后台可操作通知；60s UI 收尾兜底计时器消费协议常量单源（非第二
   * 协议超时源——服务器 race 为唯一协议超时，本计时器仅 dismiss+Toast 收尾呈现，
   * 双路径同归拒绝）。自检台走查经此真实 UI 桥注入挂起态。
   */
  decideIncoming(request: IncomingRequest): Promise<boolean | null> {
    return new Promise<boolean | null>((resolve: (value: boolean | null) => void): void => {
      const sessionId: string = this.decisionSessions.get(request) ?? '';
      const entry: PendingConfirm = { request: request, sessionId: sessionId, resolve: resolve, timerId: -1 };
      entry.timerId = setTimeout((): void => {
        this.settleConfirm(entry, false, true);
      }, INCOMING_DECISION_TIMEOUT_SECS * 1000);
      this.pendingConfirms.push(entry);
      if (this.foregroundValue) {
        this.pumpOverlay();
      } else {
        this.notify.publishIncomingRequest(request, sessionId);
      }
    });
  }

  /** 确认落定（幂等）：摘挂起项+清计时器+收通知+覆盖层收尾+接受→S06 导航意图。 */
  private settleConfirm(entry: PendingConfirm, accepted: boolean, timedOut: boolean): void {
    const index: number = this.pendingConfirms.indexOf(entry);
    if (index < 0) {
      return;
    }
    this.pendingConfirms.splice(index, 1);
    if (entry.timerId >= 0) {
      clearTimeout(entry.timerId);
    }
    this.decisionSessions.delete(entry.request);
    this.notify.cancelIncomingRequest();
    const overlay = this.model.overlay;
    if (overlay !== null && overlay.kind === 'receiveConfirm' && overlay.request === entry.request) {
      this.model.dismissOverlay();
    }
    if (timedOut) {
      this.model.enqueueToast(localeString(this.context, $r('app.string.notify_timeout')));
    } else if (!accepted) {
      this.model.enqueueToast(localeString(this.context, $r('app.string.receive_reject_toast')));
    }
    entry.resolve(accepted);
    if (accepted) {
      const intent: NavIntent = { route: 'receive', sessionId: entry.sessionId };
      this.model.requestNavigation(intent);
    }
    this.pumpOverlay();
  }

  /**
   * PIN 弹窗挂起（EngineHooks.pinPrompt 实现，FIFO 排队；同指纹重试再弹置
   * 错误行）。自检台走查经此真实 UI 桥注入挂起态（值仅经 resolve 流出）。
   */
  promptPin(targetAlias: string, targetFingerprint: string): Promise<PinPromptOutcome | null> {
    return new Promise<PinPromptOutcome | null>(
      (resolve: (value: PinPromptOutcome | null) => void): void => {
        const attempts: number = this.pinAttempts.get(targetFingerprint) ?? 0;
        this.pinAttempts.set(targetFingerprint, attempts + 1);
        const entry: PendingPin = {
          targetAlias: targetAlias,
          targetFingerprint: targetFingerprint,
          resolve: resolve
        };
        this.pendingPins.push(entry);
        this.pumpOverlay();
      });
  }

  /** PIN 落定：取消=放弃发送 Toast；提交值仅经 resolve 流向出站编排。 */
  private settlePin(entry: PendingPin, outcome: PinPromptOutcome | null): void {
    const index: number = this.pendingPins.indexOf(entry);
    if (index < 0) {
      return;
    }
    this.pendingPins.splice(index, 1);
    const overlay = this.model.overlay;
    if (overlay !== null && overlay.kind === 'peerPin' &&
      overlay.targetFingerprint === entry.targetFingerprint) {
      this.model.dismissOverlay();
    }
    if (outcome === null) {
      this.model.enqueueToast(localeString(this.context, $r('app.string.peer_pin_cancel_toast')));
    }
    entry.resolve(outcome);
    this.pumpOverlay();
  }

  /** 覆盖层泵：单槽空闲即呈现队首（确认优先于 PIN；仅前台呈现）。 */
  private pumpOverlay(): void {
    if (!this.foregroundValue || this.model.overlay !== null) {
      return;
    }
    if (this.pendingConfirms.length > 0) {
      const entry: PendingConfirm = this.pendingConfirms[0];
      const overlay: ReceiveConfirmOverlay = {
        kind: 'receiveConfirm',
        request: entry.request,
        resolve: (accepted: boolean): void => {
          this.settleConfirm(entry, accepted, false);
        }
      };
      this.model.showOverlay(overlay);
      return;
    }
    if (this.pendingPins.length > 0) {
      const entry: PendingPin = this.pendingPins[0];
      const attempts: number = this.pinAttempts.get(entry.targetFingerprint) ?? 0;
      const overlay: PeerPinOverlay = {
        kind: 'peerPin',
        targetAlias: entry.targetAlias,
        targetFingerprint: entry.targetFingerprint,
        errorVisible: attempts > 1,
        resolve: (outcome: PinPromptOutcome | null): void => {
          this.settlePin(entry, outcome);
        }
      };
      this.model.showOverlay(overlay);
    }
  }

  /** 拒收事件消费：首现气泡（登记 seen）/同指纹复现降级 Toast（A 稿 5.6）。 */
  private handleRejectEvent(fingerprint: string): void {
    let alias: string = fingerprint;
    for (const peer of this.registry.snapshot()) {
      if (peer.info.fingerprint === fingerprint) {
        alias = peer.info.alias;
        break;
      }
    }
    if (rejectBubbleEligible(this.rejectSeen, fingerprint)) {
      this.rejectSeen.add(fingerprint);
      const item: RejectBubbleItem = { fingerprint: fingerprint, peerAlias: alias };
      this.model.showBubble(item);
    } else {
      this.model.enqueueToast(localeStringFormat(this.context, $r('app.string.reject_bubble_subtitle'), alias));
    }
  }

  /** 快照事件链消费：UI 投影+实况窗/长时任务/结果通知/常驻通知同源驱动。 */
  private onSnapshot(snapshot: AppSnapshot): void {
    this.model.applySnapshot(snapshot);
    this.driveLiveView(snapshot);
    this.driveBackgroundGuard(snapshot);
    this.driveResultNotices(snapshot);
    this.drivePersistent(snapshot);
    this.resetPinAttempts(snapshot);
  }

  /**
   * 实况窗驱动（与 SbCapsule 同源活跃投影首会话）：跟踪会话切换即收尾旧窗；
   * 前台才创建（Live View Kit 服务合约硬约束），更新随进程存活；全终态收尾
   * 按历史镜像终态判定（在途吞掉时保留跟踪随下一快照自愈重试）。
   */
  private driveLiveView(snapshot: AppSnapshot): void {
    const active: TransferView[] = snapshot.activeTransfers;
    if (active.length > 0) {
      let view: TransferView | null = null;
      for (const candidate of active) {
        if (candidate.sessionId === this.trackedSessionId) {
          view = candidate;
          break;
        }
      }
      if (view === null) {
        view = active[0];
      }
      if (view.sessionId !== this.trackedSessionId) {
        if (this.liveView.isRunning()) {
          this.liveView.finish('completed');
        }
        this.trackedSessionId = view.sessionId;
      }
      if (this.foregroundValue && !this.liveView.isRunning()) {
        this.liveView.startProgress(view.direction, view.peerAlias, view.fileCount);
      }
      if (this.liveView.isRunning()) {
        this.liveView.updateProgress(view.sessionProgress);
      }
      return;
    }
    if (this.trackedSessionId !== '') {
      const info: ActiveSessionInfo | undefined = this.activeInfos.get(this.trackedSessionId);
      const kind: 'completed' | 'failed' = info !== undefined ?
        this.terminalKindOf(snapshot, info) : 'failed';
      this.liveView.finish(kind);
      if (!this.liveView.isRunning()) {
        this.trackedSessionId = '';
      }
    }
  }

  /** 长时任务起停挂接传输事件：首个会话入窗起/全终态止（守卫自身幂等）。 */
  private driveBackgroundGuard(snapshot: AppSnapshot): void {
    const count: number = snapshot.activeTransfers.length;
    if (count > 0 && this.prevActiveCount === 0) {
      this.bgGuard.begin(this.context);
    } else if (count === 0 && this.prevActiveCount > 0) {
      this.bgGuard.end();
    }
    this.prevActiveCount = count;
  }

  /**
   * 结果通知驱动：会话离开活跃表=终态（history 镜像先行更新，R5 无空洞）→
   * noticeScenario 判定（前台 suppress 页面本体呈现）→通知开关分档→发布
   * （点击回链 S02 历史）。活跃会话元数据随快照登记供终态文案。
   */
  private driveResultNotices(snapshot: AppSnapshot): void {
    const currentIds: Set<string> = new Set();
    for (const view of snapshot.activeTransfers) {
      currentIds.add(view.sessionId);
      if (!this.activeInfos.has(view.sessionId)) {
        const info: ActiveSessionInfo = {
          direction: view.direction,
          fingerprint: view.peerFingerprint,
          alias: view.peerAlias,
          fileCount: view.fileCount,
          startMs: Date.now()
        };
        this.activeInfos.set(view.sessionId, info);
      }
    }
    const departed: string[] = [];
    this.activeInfos.forEach((info: ActiveSessionInfo, sessionId: string): void => {
      if (!currentIds.has(sessionId)) {
        departed.push(sessionId);
      }
    });
    for (const sessionId of departed) {
      const info: ActiveSessionInfo | undefined = this.activeInfos.get(sessionId);
      this.activeInfos.delete(sessionId);
      if (info === undefined) {
        continue;
      }
      const record: HistoryEntryRecord | null = this.terminalRecordOf(snapshot, info);
      if (record === null) {
        continue;
      }
      const scenario = noticeScenario(record.terminalState, this.foregroundValue);
      if (scenario === 'suppress') {
        continue;
      }
      const allowed: boolean = scenario === 'completed' ?
        snapshot.settings.notifyComplete : snapshot.settings.notifyFail;
      if (!allowed) {
        continue;
      }
      const summary: string = localeStringFormat(this.context, $r('app.string.notify_result_summary'),
        info.alias, info.fileCount);
      const wantParams: Record<string, string> = {};
      wantParams[WANT_ROUTE_KEY] = 'history';
      this.notify.publishTransferResult(scenario, summary, wantParams);
    }
  }

  /** 常驻通知驱动：在线数变化即原地更新（固定 id 重复 publish）。 */
  private drivePersistent(snapshot: AppSnapshot): void {
    const onlineCount: number = this.onlineCountOf(snapshot);
    if (onlineCount !== this.prevOnlineCount) {
      this.prevOnlineCount = onlineCount;
      this.notify.publishPersistent(onlineCount);
    }
  }

  /** 出站完成终态即清 PIN 重试计数（错误行呈现态复位）。 */
  private resetPinAttempts(snapshot: AppSnapshot): void {
    for (const record of snapshot.history) {
      if (record.direction === 'outgoing' && record.terminalState === 'completed') {
        this.pinAttempts.delete(record.peerFingerprint);
      }
    }
  }

  /** 历史镜像终态记录匹配（方向+指纹+发起时刻窗，最新一条）。 */
  private terminalRecordOf(snapshot: AppSnapshot, info: ActiveSessionInfo): HistoryEntryRecord | null {
    let latest: HistoryEntryRecord | null = null;
    for (const record of snapshot.history) {
      if (record.direction !== info.direction || record.peerFingerprint !== info.fingerprint ||
        record.finishedAtMs < info.startMs) {
        continue;
      }
      if (latest === null || record.finishedAtMs > latest.finishedAtMs) {
        latest = record;
      }
    }
    return latest;
  }

  private terminalKindOf(snapshot: AppSnapshot, info: ActiveSessionInfo): 'completed' | 'failed' {
    const record: HistoryEntryRecord | null = this.terminalRecordOf(snapshot, info);
    return record !== null && record.terminalState === 'completed' ? 'completed' : 'failed';
  }

  private onlineCountOf(snapshot: AppSnapshot): number {
    let count: number = 0;
    for (const peer of snapshot.peers) {
      if (peer.online) {
        count += 1;
      }
    }
    return count;
  }

  /** 本机别名（announce/register 载荷注入；引擎就绪前默认档回退名）。 */
  private currentAlias(): string {
    const engine: EngineRuntime | null = this.engine;
    if (engine !== null) {
      const alias: string = engine.getSnapshot().settings.alias;
      if (alias !== '') {
        return alias;
      }
    }
    return defaultSettings().alias;
  }

  private stringParam(parameters: Record<string, Object>, key: string): string {
    const value: Object | undefined = parameters[key];
    return typeof value === 'string' ? value as string : '';
  }

  /** RDB 开库+建表（StoreSchema DDL 单源）；失败回退内存形态（文档化兜底）。 */
  private async openStore(): Promise<relationalStore.RdbStore | null> {
    try {
      const config: relationalStore.StoreConfig = {
        name: STORE_NAME,
        securityLevel: relationalStore.SecurityLevel.S1
      };
      const rdb: relationalStore.RdbStore = await relationalStore.getRdbStore(this.context, config);
      await rdb.executeSql(CREATE_PEER_TABLE_SQL);
      await rdb.executeSql(CREATE_HISTORY_TABLE_SQL);
      return rdb;
    } catch (err) {
      this.log(`历史/设备库开库失败（内存形态兜底）: ${(err as Error).message}`);
      return null;
    }
  }

  private async openPreferences(): Promise<preferences.Preferences | null> {
    try {
      return await preferences.getPreferences(this.context, SETTINGS_STORE_NAME);
    } catch (err) {
      this.log(`设置库打开失败（内存形态兜底）: ${(err as Error).message}`);
      return null;
    }
  }

  private log(line: string): void {
    hilog.info(LOG_DOMAIN, LOG_TAG, '%{public}s', line);
  }
}
