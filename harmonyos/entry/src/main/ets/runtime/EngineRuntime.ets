/**
 * 进程内单例总装配（runtime 装配编排层收口）：件全注入——设备侧 EntryAbility/
 * AppHost 组装真实件、host 组装 fake 件，零设备 API 直依。装配链内序：持久态
 * 装载（设置/备注/历史镜像/PIN 预载）→接收协调器（门卫档查询+信任合成）→
 * 出站协调器（executor/入史编排/PIN 弹窗桥/本次 PIN 临时面）→serverStart
 * 会话生命周期三钩注入（decisionResolver+onSessionEstablished+onDeclined，
 * C1 装配闭环）→announcerStart→hub 订阅事件驱动 refresh。
 *
 * history 内存镜像（I6/R5）：saveHistory 同步更新镜像+异步落库，终态摘活跃
 * 表在镜像更新之后——终态瞬间快照不出现「既不在活跃也无历史」空洞；活跃投影
 * 过滤终态机器（接收协调器终态留表容错，投影侧摘除）。
 *
 * refresh 编排（R1/Constraint 15）：hub 事件→脏标记微任务级合并→快照重建
 * （sequence=hub.lastSequence 引擎级单源）→staleSnapshot 守卫迟到丢弃→
 * onSnapshot 分发；peers online 判定消费 PEER_ONLINE_TIMEOUT_MS 单源；
 * heartbeat 10s 周期门进程存活契约。
 *
 * PIN 安全（Constraint 3）：pinGate 桥消费 AssetPinStore 统一内存缓存（不设
 * 第二缓存），PIN 值不入日志/事件/快照；动作面事件 payload 零 PIN 值。
 */
import { IdentitySource } from '../core/identity/IdentitySource';
import { PeerRegistry, PeerRecord } from '../core/discovery/PeerRegistry';
import { EventHub, EventKind, EngineEvent, HEARTBEAT_PERIOD_SECS } from '../core/session/EventHub';
import { OutboundExecutor, OutboundSpec, CancelOutcome } from '../core/transfer/OutboundQueue';
import { IncomingRequest, AuthorizationResult, AuthorizationDecision, SavedFileSummary } from '../policy/IncomingTransferHandler';
import { AccessGate } from '../core/security/AccessPolicy';
import { checkReceiverPin, PinCheckInputs } from '../core/security/ReceiverPinGate';
import { PeerPinMemory } from '../core/security/PeerPinMemory';
import { HistoryEntryRecord, pruneRecent, HISTORY_LIMIT_PER_DIRECTION } from '../core/history/HistoryPrune';
import { DeviceInfo, makeOwnDeviceInfo, deviceInfoFromJson, TRANSFER_PORT } from '../core/discovery/DeviceInfo';
import { fingerprintsMatch } from '../core/identity/Fingerprint';
import { TransferMachine, isTerminalSessionState } from '../core/session/TransferMachine';
import { isRetryableFailure, PinPromptPolicy } from '../core/session/RetrySpec';
import { FileMetadata, makeFileMetadata } from '../core/transfer/ProtocolMessages';
import { ReceiveCoordinator, ReceiveDeps } from './ReceiveCoordinator';
import { OutboundCoordinator, OutboundDeps, SessionPinSlot, PinPromptOutcome } from './OutboundCoordinator';
import { ClipboardFace, ClipboardTextImport, ClipboardImageImport, ClipboardSyncCoordinator } from './ClipboardSync';
import { ClipboardDedupGate } from './ClipboardGate';
import { screenshotSendTarget } from './ScreenshotRules';
import { ScreenshotHit, ScreenshotWatchFace } from '../netstack/ScreenshotWatcher';
import { HistoryStore } from '../store/HistoryStore';
import { PeerStore } from '../store/PeerStore';
import { SettingsStore, defaultSettings } from '../store/SettingsStore';
import { AssetPinStore } from '../store/AssetPinStore';
import { PeerNote } from '../store/StoreSchema';
import { AppSnapshot, PeerView, TransferView, BatchView, SettingsSnapshot, mergeSnapshot,
  staleSnapshot, transferViewFromMachine, resolvedAlias, PEER_ONLINE_TIMEOUT_MS } from './Snapshot';
import { ExchangeOutcome } from '../netstack/TlsOutboundClient';
import { WebShareControlFace } from '../netstack/WebShareServer';
import { RevealFace, RevealOutcome, RevealTarget } from '../netstack/RevealGateway';
import { DownloadDirFace } from '../netstack/DownloadDirGateway';
import { generateWebShareToken } from './WebShareLogic';

/** 决策桥签名单源（服务器/装配/协调器三处共用，与 pendingDecision 前两参同形）。 */
export type DecisionResolver = (sessionId: string, request: IncomingRequest) => Promise<AuthorizationResult | null>;

/** Web 分享启停结果（ok 布尔主面/reason 失败原因透传，成功 reason 空串）。 */
export interface WebShareToggleOutcome {
  ok: boolean;
  reason: string;
}

/** 授权目录选取结果（ok=选取且激活成功；uri=选取 URI，取消/不可用空串）。 */
export interface DownloadDirPickOutcome {
  ok: boolean;
  uri: string;
}

/** 授权目录激活态同步查询（S03 行右值数据源，不进 AppSnapshot 零快照手术）。 */
export interface DownloadDirState {
  uri: string;
  active: boolean;
}

/** 引擎状态：error 携 runtimeError（组播 bind 失败容错不崩，S01 空态+引擎错误行）。 */
export type RuntimeStatus = 'idle' | 'running' | 'error';

/**
 * 引擎件注入面：identity 就绪由装配侧先行装载；announcerStart/serverStart
 * 闭包承载设备侧真实启动（serverStart 三钩由本装配注入）；executor/registry/
 * hub/三库/pinStore/sessionPin 全注入（host fake 同形可观测）。
 */
export interface EngineParts {
  identity: IdentitySource;
  announcerStart: () => Promise<void>;
  serverStart: (decisionResolver: DecisionResolver,
    onSessionEstablished: (sessionId: string, request: IncomingRequest) => void,
    onDeclined: (request: IncomingRequest, reason: string) => void) => Promise<void>;
  executor: OutboundExecutor;
  registry: PeerRegistry;
  hub: EventHub;
  history: HistoryStore;
  notes: PeerStore;
  settings: SettingsStore;
  pinStore: AssetPinStore;
  sessionPin: SessionPinSlot;
  /** 剪贴板设备件（可选+可 null 双兜底——存量 fake 构造零改动，消费 ?? null；null=写回自动化不生效+导入 unavailable）。 */
  clipboard?: ClipboardFace | null;
  /** 截图监视设备件（可选+可 null 双兜底——存量 fake 构造零改动，消费 ?? null；null=监视启停不生效）。 */
  screenshot?: ScreenshotWatchFace | null;
  /** Web 分享控制件（可选+可 null 双兜底——存量 fake 构造零改动，消费 ?? null；null=启停 unavailable）。 */
  webShare?: WebShareControlFace | null;
  /** 揭示设备件（可选+可 null 双兜底——存量 fake 构造零改动，消费 ?? null；null=揭示 unavailable）。 */
  reveal?: RevealFace | null;
  /** 授权目录设备件（可选+可 null 双兜底——存量 fake 构造零改动，消费 ?? null；null=选取不可用+沙箱兜底）。 */
  downloadDir?: DownloadDirFace | null;
}

/** UI 决策桥（半模态/对话框异步面；60s 决策超时唯一协议源在服务器 awaitDecisionOutcome）。 */
export interface EngineHooks {
  incomingDecide: (request: IncomingRequest) => Promise<boolean | null>;
  pinPrompt: (targetAlias: string, targetFingerprint: string) => Promise<PinPromptOutcome | null>;
}

/** 手动添加单播 register 探测结果（异步网络动作，I9 与同步动作面分类）。 */
export interface ManualPeerOutcome {
  ok: boolean;
  errorText: string;
}

/** HTTP 响应体提取（头体分隔单源，register 探测响应解析消费）。 */
function responseBodyOf(responseText: string): string {
  const headerEnd: number = responseText.indexOf('\r\n\r\n');
  return headerEnd >= 0 ? responseText.substring(headerEnd + 4) : '';
}

export class EngineRuntime {
  private parts: EngineParts;
  private hooks: EngineHooks;
  private clock: () => number;
  private statusValue: RuntimeStatus = 'idle';
  private runtimeError: string = '';
  private settingsValue: SettingsSnapshot = defaultSettings();
  private notesMirror: Map<string, PeerNote> = new Map();
  private historyMirror: HistoryEntryRecord[] = [];
  private incomingSessions: Map<string, IncomingRequest> = new Map();
  private outgoingSpecs: Map<string, OutboundSpec> = new Map();
  private receiveCoordinator: ReceiveCoordinator | null = null;
  private outboundCoordinator: OutboundCoordinator | null = null;
  private snapshotHandlers: ((snapshot: AppSnapshot) => void)[] = [];
  private retiredHandlers: ((sessionId: string) => void)[] = [];
  private lastDispatched: AppSnapshot | null = null;
  private refreshScheduled: boolean = false;
  private hubHandler: (event: EngineEvent) => void;
  private heartbeatTimer: number = -1;
  private stagingRootValue: string = 'Download/AirLane';
  /** 沙箱兜底根（start 时装配侧供给值快照——授权目录激活失败回退此根）。 */
  private sandboxRootValue: string = 'Download/AirLane';
  private downloadDirActiveValue: boolean = false;
  private registerProbe: ((address: string, port: number, own: DeviceInfo,
    expectedFingerprint: string) => Promise<ExchangeOutcome>) | null = null;
  private clipboardCoordinator: ClipboardSyncCoordinator | null = null;
  private clipboardGate: ClipboardDedupGate | null = null;
  private clipboardTextReader: ((path: string) => Promise<string>) | null = null;

  constructor(parts: EngineParts, hooks: EngineHooks, clock: (() => number) | null) {
    this.parts = parts;
    this.hooks = hooks;
    this.clock = clock !== null ? clock : (): number => Date.now();
    this.hubHandler = (event: EngineEvent): void => {
      this.scheduleRefresh();
    };
  }

  /**
   * 装配启动：持久态装载→协调器装配→网络件双钩启动→事件订阅+心跳周期。
   * 网络件失败容错为 error 态（不崩，快照仍可用）；重复 start 幂等。
   */
  async start(): Promise<void> {
    if (this.statusValue !== 'idle') {
      return;
    }
    // 沙箱兜底根快照（装配侧 setStagingRoot 先行供给；授权目录激活失败回退此根）
    this.sandboxRootValue = this.stagingRootValue;
    try {
      await this.loadPersistentState();
      this.assembleCoordinators();
      await this.startNetworkParts();
    } catch (err) {
      this.failStart((err as Error).message);
    }
    this.parts.hub.subscribe(this.hubHandler);
    this.heartbeatTimer = setInterval((): void => {
      this.heartbeatTick();
    }, HEARTBEAT_PERIOD_SECS * 1000);
    this.statusValue = this.runtimeError === '' ? 'running' : 'error';
  }

  /** 运行收尾：心跳周期清除+事件退订（进程存活契约）。 */
  stop(): void {
    if (this.heartbeatTimer >= 0) {
      clearInterval(this.heartbeatTimer);
      this.heartbeatTimer = -1;
    }
    this.parts.hub.unsubscribe(this.hubHandler);
    this.statusValue = 'idle';
  }

  status(): RuntimeStatus {
    return this.statusValue;
  }

  /**
   * 全量快照重建（UI 单请求数据面）：sequence=hub.lastSequence 引擎级单源；
   * 活跃投影过滤终态机器；history/settings 取内存镜像（同步真值面）。
   */
  getSnapshot(): AppSnapshot {
    return mergeSnapshot(this.parts.hub.lastSequence(), this.peerViews(), this.activeViews(),
      this.currentBatch(), this.historyMirror, this.settingsValue, this.runtimeError);
  }

  onSnapshot(handler: (snapshot: AppSnapshot) => void): void {
    this.snapshotHandlers.push(handler);
  }

  /**
   * 会话终态退役订阅（进程级内存清理一体化联动钩子）：活跃投影摘除终态会话时
   * 逐 sessionId 通知——接收协调器会话条目/出站规格索引/全终态批次同步清理，
   * 装配侧（AppHost）据此清 savedRefs/incomingRequests。通知在终态入史镜像
   * 同步之后（R5 无空洞）；重试会话活跃期不通知（投影承接不断档）。
   */
  onSessionRetired(handler: (sessionId: string) => void): void {
    this.retiredHandlers.push(handler);
  }

  /** 接收协调器暴露面（装配侧 serverStart 闭包注入 handler 参数消费）。 */
  receiveHandler(): ReceiveCoordinator | null {
    return this.receiveCoordinator;
  }

  /** 出站协调器暴露面（装配侧 onUploadProgress 桥与 readFileChunk 数据源查询消费）。 */
  outboundHandler(): OutboundCoordinator | null {
    return this.outboundCoordinator;
  }

  /**
   * 接收 PIN 门桥（server pinGate 同步契约）：消费 AssetPinStore 统一内存
   * 缓存（ownPin 写后即时生效，不设第二缓存）；未设置恒放行快路径，启用以
   * 缓存值同步比对（checkReceiverPin 三分支单源）。
   */
  pinGate(submittedPin: string | null): boolean {
    const stored: string | null = this.parts.pinStore.ownPin();
    const inputs: PinCheckInputs = {
      pinEnabled: stored !== null && stored !== '',
      storedPin: stored,
      submittedPin: submittedPin
    };
    return checkReceiverPin(inputs);
  }

  /** 心跳周期门驱动（10s 进程存活契约；假时钟可推验）。 */
  heartbeatTick(): void {
    this.parts.hub.heartbeatTick(this.clock());
  }

  /** 落盘根注入（装配侧供给沙箱绝对路径；默认相对根为 MVP 钉值目录）。 */
  setStagingRoot(root: string): void {
    this.stagingRootValue = root;
  }

  /** 落盘根现势查询（装配侧 Web 下载列表扫描等消费——授权目录切换后同步可见）。 */
  stagingRoot(): string {
    return this.stagingRootValue;
  }

  /** 手动添加 register 探测注入（设备侧=TlsOutboundClient.register，host fake）。 */
  setRegisterProbe(probe: (address: string, port: number, own: DeviceInfo,
    expectedFingerprint: string) => Promise<ExchangeOutcome>): void {
    this.registerProbe = probe;
  }

  /**
   * 剪贴板文本内容读取器注入（装配侧供给沙箱文件读取；runtime 零设备 API 直依）。
   * 未注入时文本写回容错跳过（written=false），接收链不受影响。
   */
  setClipboardTextReader(reader: (path: string) => Promise<string>): void {
    this.clipboardTextReader = reader;
  }

  /** 设置内存真值面只读查询（装配侧闭包读现势——截图排除规则等即时生效消费）。 */
  settings(): SettingsSnapshot {
    return this.settingsValue;
  }

  /**
   * 剪贴板抑制窗查询（装配侧 onUpdate 路由消费——M4 职责钉面：update 回调
   * 仅承载抑制记账，窗内吞自身写回迟到回调；外部更新零读取零动作 D1 甲）。
   * 3 秒回环去重单源在收向 Coordinator（duplicateOfRecentWrite），不在监听侧。
   */
  clipboardSuppressionActive(): boolean {
    const gate: ClipboardDedupGate | null = this.clipboardGate;
    return gate !== null && gate.suppressionActive(this.clock());
  }

  /**
   * 粘贴导入文本（S04 用户可见交互面，D1 甲——不做静默后台读）：透传设备件
   * readTextByUser；件 null→clipboard_unavailable。
   */
  async importClipboardText(): Promise<ClipboardTextImport> {
    const port: ClipboardFace | null = this.parts.clipboard ?? null;
    if (port === null) {
      const unavailable: ClipboardTextImport = { ok: false, text: '', byteLength: 0, rejectReason: 'clipboard_unavailable' };
      return unavailable;
    }
    return port.readTextByUser();
  }

  /**
   * 粘贴导入图片（用户可见交互面）：透传设备件 importImageToPngFile（PNG 落
   * 临时文件沙箱路径=发向出站数据源）；件 null→clipboard_unavailable。
   */
  async importClipboardImage(cacheDir: string): Promise<ClipboardImageImport> {
    const port: ClipboardFace | null = this.parts.clipboard ?? null;
    if (port === null) {
      const unavailable: ClipboardImageImport = {
        ok: false, path: '', size: 0, width: 0, height: 0, rejectReason: 'clipboard_unavailable'
      };
      return unavailable;
    }
    return port.importImageToPngFile(cacheDir);
  }

  /**
   * 截图自动发送（watcher hit 监听路由至此）：目标门判定（watch 开+目标
   * 指纹在表且 trusted 且 online，单源 screenshotSendTarget）→null 即 drop
   * 事件零出站；命中→单文件 spec（id='screenshot'，image/png，preview 不填）
   * +target 三元组钉值（I7，与重试重建分支同形：peerViews 对位项
   * address/port/resolvedAlias）+pinPromptPolicy=PROMPT+fileSources
   * {'screenshot': hit.uri}→既有出站链入队（E2 单档承袭）+autosent 事件。
   * 事件 payload 零内容零 PIN。
   */
  sendScreenshot(hit: ScreenshotHit): string | null {
    const target: PeerView | null = screenshotSendTarget(this.settingsValue, this.peerViews());
    if (target === null) {
      this.parts.hub.emit(EventKind.TRANSFER_CHANGED, 'screenshot:dropped:no_target');
      return null;
    }
    const files: FileMetadata[] = [makeFileMetadata('screenshot', hit.displayName, hit.size, 'image/png', null, null)];
    const spec: OutboundSpec = {
      targetFingerprint: target.fingerprint,
      targetAlias: resolvedAlias(target),
      targetAddress: target.address,
      targetPort: target.port,
      files: files,
      pinPromptPolicy: PinPromptPolicy.PROMPT
    };
    const fileSources: Record<string, string> = { 'screenshot': hit.uri };
    const sessionId: string = this.sendOutbound(spec, fileSources);
    if (sessionId === '') {
      return null;
    }
    this.parts.hub.emit(EventKind.TRANSFER_CHANGED, `screenshot:autosent:${sessionId}`);
    return sessionId;
  }

  /**
   * 命中排除规则的截图跳过入史（watcher skip 监听路由至此，A 稿 S10
   * 「记一笔活动（历史可见）」）：direction outgoing/terminalState cancelled/
   * reason 'screenshot_excluded'，fileName/size 取命中载荷，sourcePath=媒体库
   * URI（揭示数据源）；对端身份取目标设置现势（未选定则空）。入史编排单源
   * （镜像同步+history_changed+异步落库），零出站零会话。
   */
  recordScreenshotExcluded(hit: ScreenshotHit): void {
    const targetFingerprint: string = this.settingsValue.screenshotTarget ?? '';
    let peerAlias: string = '';
    for (const view of this.peerViews()) {
      if (view.fingerprint === targetFingerprint) {
        peerAlias = resolvedAlias(view);
        break;
      }
    }
    const record: HistoryEntryRecord = {
      direction: 'outgoing',
      peerFingerprint: targetFingerprint,
      peerAlias: peerAlias,
      fileName: hit.displayName,
      size: hit.size,
      finishedAtMs: this.clock(),
      terminalState: 'cancelled',
      reason: 'screenshot_excluded',
      sourcePath: hit.uri,
      fileType: 'image/png'
    };
    this.saveHistory([record]);
  }

  /**
   * 历史行揭示（S02 揭示钮消费）：sourcePath 空/件 null→'unavailable'；
   * 否则 face.reveal（RevealTarget=sourcePath+fileType，结果透传）。
   */
  async revealHistoryEntry(record: HistoryEntryRecord): Promise<RevealOutcome> {
    const path: string = record.sourcePath ?? '';
    const face: RevealFace | null = this.parts.reveal ?? null;
    if (path === '' || face === null) {
      return 'unavailable';
    }
    const target: RevealTarget = { path: path, fileType: record.fileType ?? '' };
    return face.reveal(target);
  }

  /**
   * 授权目录选取（D5 甲「授权目录为默认+沙箱兜底」）：face.pick 非空→
   * settings.downloadDirUri 持久+activate→成功 setStagingRoot(uri)+
   * config_changed；激活失败保持沙箱兜底+ok=false（URI 仍持久，S03 如实
   * 呈现未激活态）。取消/件 null→ok=false 空 URI。
   */
  async pickDownloadDir(): Promise<DownloadDirPickOutcome> {
    const face: DownloadDirFace | null = this.parts.downloadDir ?? null;
    if (face === null) {
      const unavailable: DownloadDirPickOutcome = { ok: false, uri: '' };
      return unavailable;
    }
    let picked: string | null = null;
    try {
      picked = await face.pick();
    } catch (err) {
      picked = null;
    }
    if (picked === null || picked === '') {
      const cancelled: DownloadDirPickOutcome = { ok: false, uri: '' };
      return cancelled;
    }
    this.settingsValue.downloadDirUri = picked;
    this.persistSettings();
    const active: boolean = await this.activateDownloadDir(face, picked);
    this.parts.hub.emit(EventKind.CONFIG_CHANGED, 'config:downloaddir');
    const outcome: DownloadDirPickOutcome = { ok: active, uri: picked };
    return outcome;
  }

  /**
   * 授权目录重激活（重启后 persistPermission 失效语义——A 稿 §10「重启后
   * 需激活」）：已存 URI 重激活成功 setStagingRoot/失败回退沙箱兜底。
   */
  async refreshDownloadDirActivation(): Promise<boolean> {
    const face: DownloadDirFace | null = this.parts.downloadDir ?? null;
    const uri: string = this.settingsValue.downloadDirUri ?? '';
    if (face === null || uri === '') {
      this.downloadDirActiveValue = false;
      return false;
    }
    return this.activateDownloadDir(face, uri);
  }

  /** 授权目录激活态同步查询（uri=设置现势/active=引擎内激活结果标志）。 */
  downloadDirState(): DownloadDirState {
    const state: DownloadDirState = {
      uri: this.settingsValue.downloadDirUri ?? '',
      active: this.downloadDirActiveValue
    };
    return state;
  }

  /**
   * 授权目录激活编排（选取/重激活/启动序共用单源）：成功→setStagingRoot+
   * 激活标志；失败/异常→回退沙箱兜底根+标志复位（不静默丢文件，引擎不 error）。
   */
  private async activateDownloadDir(face: DownloadDirFace, uri: string): Promise<boolean> {
    let active: boolean = false;
    try {
      active = await face.activate(uri);
    } catch (err) {
      active = false;
    }
    this.downloadDirActiveValue = active;
    if (active) {
      this.stagingRootValue = uri;
    } else {
      this.stagingRootValue = this.sandboxRootValue;
    }
    return active;
  }

  /**
   * Web 通道授权编排（C2 修复核心——门卫四档评估先行，与 TLS 通道同链路）：
   * ①coordinator.authorize（evaluateAccess 四档单源，与 TLS 同函数同语义）——
   * REJECT 直返（入史由 WebShareServer deps.declined 统一，服务器单点入史与
   * HttpServerSubset establishSession 同构）；ACCEPT/ACCEPT_PARTIAL 直返（零 UI 桥，
   * FULL_ACCESS 直放行）；②仅 AWAIT_DECISION→coordinator.pendingDecision（UI 决策桥
   * Ask 档）。编排不绕过 evaluateAccess、不无条件挂 UI 桥——OFF 档浏览器上传直
   * REJECT 403、TRUSTED_ONLY 未信任 Web 合成对端 REJECT 403（拒绝/白名单档不失效）。
   */
  async webAuthorize(sessionId: string, request: IncomingRequest): Promise<AuthorizationResult | null> {
    const coordinator: ReceiveCoordinator | null = this.receiveCoordinator;
    if (coordinator === null) {
      return null;
    }
    const authorization: AuthorizationResult = coordinator.authorize(request);
    if (authorization.decision !== AuthorizationDecision.AWAIT_DECISION) {
      return authorization;
    }
    return coordinator.pendingDecision(sessionId, request, this.hooks.incomingDecide);
  }

  /**
   * Web 分享启停（监听生命周期=开启期间）：开——settings.webShare=true 持久+
   * face.start()，口令关（token 空）自动生成 8 位令牌+emit config_changed；启动
   * 失败→设置回滚（webShare 与按需令牌同回滚）+reason 透传。关——face.stop()+
   * 持久+emit。件 null→unavailable。
   */
  async toggleWebShare(enabled: boolean): Promise<WebShareToggleOutcome> {
    const face: WebShareControlFace | null = this.parts.webShare ?? null;
    if (face === null) {
      const unavailable: WebShareToggleOutcome = { ok: false, reason: 'web_share_unavailable' };
      return unavailable;
    }
    if (!enabled) {
      try {
        await face.stop();
      } catch (err) {
        const failed: WebShareToggleOutcome = { ok: false, reason: (err as Error).message };
        return failed;
      }
      this.settingsValue.webShare = false;
      this.persistSettings();
      this.parts.hub.emit(EventKind.CONFIG_CHANGED, 'config:webshare');
      const stopped: WebShareToggleOutcome = { ok: true, reason: '' };
      return stopped;
    }
    const previousWebShare: boolean = this.settingsValue.webShare ?? false;
    const previousToken: string = this.settingsValue.webShareToken ?? '';
    this.settingsValue.webShare = true;
    if ((this.settingsValue.webShareToken ?? '') === '') {
      this.settingsValue.webShareToken = generateWebShareToken(Math.random);
    }
    this.persistSettings();
    try {
      await face.start();
    } catch (err) {
      // 启动失败设置回滚（内存真值面+持久面同回滚）
      this.settingsValue.webShare = previousWebShare;
      this.settingsValue.webShareToken = previousToken;
      this.persistSettings();
      this.parts.hub.emit(EventKind.CONFIG_CHANGED, 'config:webshare');
      const failed: WebShareToggleOutcome = { ok: false, reason: (err as Error).message };
      return failed;
    }
    this.parts.hub.emit(EventKind.CONFIG_CHANGED, 'config:webshare');
    const started: WebShareToggleOutcome = { ok: true, reason: '' };
    return started;
  }

  /**
   * Web 令牌重生成（旧链接失效）：token 重生成+持久+config_changed；口令关态
   * （token 空）调用产出非空令牌即口令门生效（先开后生成）。返回新令牌。
   */
  regenerateWebShareToken(): string {
    const token: string = generateWebShareToken(Math.random);
    this.settingsValue.webShareToken = token;
    this.persistSettings();
    this.parts.hub.emit(EventKind.CONFIG_CHANGED, 'config:webshare');
    return token;
  }

  /** 单台出站：fileId→数据源映射随 spec 全程携带（I5），登记投影规格索引。 */
  sendOutbound(spec: OutboundSpec, fileSources: Record<string, string>): string {
    const coordinator: OutboundCoordinator | null = this.outboundCoordinator;
    if (coordinator === null) {
      return '';
    }
    const sessionId: string = coordinator.enqueueOutbound(spec, fileSources);
    this.outgoingSpecs.set(sessionId, spec);
    return sessionId;
  }

  /** 群发：逐台入队同批归组，共享 fileSources 映射。 */
  sendBatch(specs: OutboundSpec[], fileSources: Record<string, string>): string[] {
    const coordinator: OutboundCoordinator | null = this.outboundCoordinator;
    if (coordinator === null) {
      return [];
    }
    const ids: string[] = coordinator.enqueueBatch(specs, fileSources);
    for (let i = 0; i < ids.length; i++) {
      this.outgoingSpecs.set(ids[i], specs[i]);
    }
    return ids;
  }

  cancelOutbound(sessionId: string): CancelOutcome {
    const coordinator: OutboundCoordinator | null = this.outboundCoordinator;
    if (coordinator === null) {
      const rejected: CancelOutcome = { removedFromQueue: false, sentRemoteCancel: false };
      return rejected;
    }
    return coordinator.cancelOutbound(sessionId);
  }

  /** 重试：新会话继承原 spec 投影索引（原 spec+fileSources 由协调器重入队）。 */
  retryOutbound(sessionId: string): string | null {
    const coordinator: OutboundCoordinator | null = this.outboundCoordinator;
    if (coordinator === null) {
      return null;
    }
    const newId: string | null = coordinator.retryOutbound(sessionId);
    if (newId !== null) {
      const spec: OutboundSpec | undefined = this.outgoingSpecs.get(sessionId);
      if (spec !== undefined) {
        this.outgoingSpecs.set(newId, spec);
      }
    }
    return newId;
  }

  /**
   * 历史失败行重试钮使能判定（S02 渲染期属性函数高频消费）——只读资格判定，
   * 零副作用铁律（C1）：函数体零入队零建会话零事件零落库，渲染期调 N 次与
   * 调 0 次引擎状态全同。内存 retrySpecs 命中返回该 sessionId；未命中时重建
   * 资格全过（出站失败+失败码可重试+源路径在位+设备在表）返回 '' 占位（空串=
   * 重建路径可达，重建 sessionId 由执行面 retryFromHistory 生成，消费面仅判
   * 非 null）；任一不过→null（重试钮禁用如实呈现）。执行面职责永不并入本函数。
   */
  retrySessionForHistory(record: HistoryEntryRecord): string | null {
    if (record.direction !== 'outgoing' || record.terminalState !== 'failed' ||
      !isRetryableFailure(record.reason)) {
      return null;
    }
    const coordinator: OutboundCoordinator | null = this.outboundCoordinator;
    if (coordinator === null) {
      return null;
    }
    const sessionId: string | null =
      coordinator.retrySessionFor(record.peerFingerprint, record.fileName, record.reason);
    if (sessionId !== null) {
      return sessionId;
    }
    return this.rebuildEligible(record) ? '' : null;
  }

  /**
   * 历史失败行重试执行面（用户点击触发，一次恰一入队，C1 与使能面职责分离）：
   * 内存 retrySpecs 命中→retryOutbound 既有语义（原 spec 重入队新会话+投影
   * 索引继承）；未命中且重建资格全过→registry.get 取设备现势重建单文件 spec
   * （在表即建，不要求 online——lastSeenMs 不参与判定，瞬时离线可恢复；
   * target 三元组=设备表 address/info.port/resolvedAlias(peerViews 对位项)，
   * pinPromptPolicy=PROMPT）+fileSources={'retry': sourcePath}→入队返新
   * sessionId（D7 甲：重启后重试钮可用）；peer 不在表/资格不过→null。
   */
  retryFromHistory(record: HistoryEntryRecord): string | null {
    if (record.direction !== 'outgoing' || record.terminalState !== 'failed' ||
      !isRetryableFailure(record.reason)) {
      return null;
    }
    const coordinator: OutboundCoordinator | null = this.outboundCoordinator;
    if (coordinator === null) {
      return null;
    }
    const sessionId: string | null =
      coordinator.retrySessionFor(record.peerFingerprint, record.fileName, record.reason);
    if (sessionId !== null) {
      return this.retryOutbound(sessionId);
    }
    if (!this.rebuildEligible(record)) {
      return null;
    }
    const peer: PeerRecord | null = this.parts.registry.get(record.peerFingerprint);
    if (peer === null) {
      return null;
    }
    const fileType: string = record.fileType ?? '';
    const files: FileMetadata[] = [makeFileMetadata('retry', record.fileName, record.size,
      fileType !== '' ? fileType : 'application/octet-stream', null, null)];
    let targetAlias: string = peer.info.alias;
    for (const view of this.peerViews()) {
      if (fingerprintsMatch(view.fingerprint, record.peerFingerprint)) {
        targetAlias = resolvedAlias(view);
        break;
      }
    }
    const spec: OutboundSpec = {
      targetFingerprint: record.peerFingerprint,
      targetAlias: targetAlias,
      targetAddress: peer.address,
      targetPort: peer.info.port,
      files: files,
      pinPromptPolicy: PinPromptPolicy.PROMPT
    };
    const fileSources: Record<string, string> = { 'retry': record.sourcePath ?? '' };
    return coordinator.enqueueOutbound(spec, fileSources);
  }

  /**
   * 重建资格判定（只读，使能面与执行面共用单源）：源路径在位（''=不可得
   * 不可重建）+设备在表（registry.get 现势公开面，online/lastSeenMs 不参与）。
   */
  private rebuildEligible(record: HistoryEntryRecord): boolean {
    return (record.sourcePath ?? '') !== '' && this.parts.registry.get(record.peerFingerprint) !== null;
  }

  setGate(gate: AccessGate): void {
    this.settingsValue.gate = gate;
    this.persistSettings();
    this.parts.hub.emit(EventKind.CONFIG_CHANGED, 'config:gate');
  }

  setTrusted(fingerprint: string, trusted: boolean): void {
    this.parts.registry.setTrusted(fingerprint, trusted);
    this.parts.hub.emit(EventKind.PEERS_CHANGED, `peer:${fingerprint}:trusted`);
  }

  setFavorite(fingerprint: string, favorite: boolean): void {
    this.parts.registry.setFavorite(fingerprint, favorite);
    this.parts.hub.emit(EventKind.PEERS_CHANGED, `peer:${fingerprint}:favorite`);
  }

  /** 备注持久：镜像同步更新+异步落库（快照 noteAlias/manual 位即时联动）。 */
  upsertNote(note: PeerNote): void {
    this.notesMirror.set(note.fingerprint, note);
    this.parts.notes.upsertNote(note).catch((): void => {
      // 落库异常静默兜底（镜像真值面已生效）
    });
    this.parts.hub.emit(EventKind.PEERS_CHANGED, `peer:${note.fingerprint}:note`);
  }

  removeManual(fingerprint: string): void {
    this.notesMirror.delete(fingerprint);
    this.parts.notes.removeNote(fingerprint).catch((): void => {
      // 落库异常静默兜底
    });
    this.parts.hub.emit(EventKind.PEERS_CHANGED, `peer:${fingerprint}:removed`);
  }

  saveSettings(snapshot: SettingsSnapshot): void {
    const previousWebShare: boolean = this.settingsValue.webShare ?? false;
    const previousScreenshotWatch: boolean = this.settingsValue.screenshotWatch ?? false;
    this.settingsValue = snapshot;
    this.persistSettings();
    this.parts.hub.emit(EventKind.CONFIG_CHANGED, 'config:settings');
    // webShare 值变化→同步 start/stop face（监听生命周期=开启期间；同值零差量不动）
    const nextWebShare: boolean = snapshot.webShare ?? false;
    if (nextWebShare !== previousWebShare) {
      const face: WebShareControlFace | null = this.parts.webShare ?? null;
      if (face !== null) {
        const action: Promise<void> = nextWebShare ? face.start() : face.stop();
        action.catch((): void => {
          // 启停失败静默兜底（设置真值面已生效，与 persistSettings 同形）
        });
      }
    }
    // screenshotWatch 值变化→同步 start/stop face（同值零差量不动；
    // 排除规则表变化经 watcher 设置闭包读现势即时生效，无需重启订阅）
    const nextScreenshotWatch: boolean = snapshot.screenshotWatch ?? false;
    if (nextScreenshotWatch !== previousScreenshotWatch) {
      const face: ScreenshotWatchFace | null = this.parts.screenshot ?? null;
      if (face !== null) {
        if (nextScreenshotWatch) {
          face.start().catch((): void => {
            // 启动失败静默兜底（设置真值面已生效，与 persistSettings 同形）
          });
        } else {
          face.stop();
        }
      }
    }
  }

  /** 本机 PIN 写：统一缓存即时刷新（storeOwnPin 同步段更新缓存），值不入事件。 */
  saveOwnPin(pin: string): void {
    this.parts.pinStore.storeOwnPin(pin).catch((): void => {
      // 落库异常静默兜底（缓存真值面已生效）
    });
    this.parts.hub.emit(EventKind.CONFIG_CHANGED, 'config:ownpin');
  }

  deleteOwnPin(): void {
    this.parts.pinStore.deleteOwnPin().catch((): void => {
      // 落库异常静默兜底
    });
    this.parts.hub.emit(EventKind.CONFIG_CHANGED, 'config:ownpin');
  }

  /** 方向化清空：镜像同步过滤+异步落库删除（仅当前方向）。 */
  clearHistory(direction: 'incoming' | 'outgoing'): void {
    this.historyMirror = this.historyMirror.filter(
      (record: HistoryEntryRecord): boolean => record.direction !== direction);
    this.parts.history.deleteEntries(direction).catch((): void => {
      // 落库异常静默兜底
    });
    this.parts.hub.emit(EventKind.HISTORY_CHANGED, `history:cleared:${direction}`);
  }

  deletePeerPin(fingerprint: string): void {
    this.parts.pinStore.delete(fingerprint);
    this.parts.hub.emit(EventKind.CONFIG_CHANGED, `config:peerpin:${fingerprint}`);
  }

  /** 已记住 PIN 的对端指纹全集（S03 信任行右值/S09 记忆组/S08 已记住态判定源；值不暴露）。 */
  listPinnedFingerprints(): string[] {
    return this.parts.pinStore.listFingerprints();
  }

  listPeers(): PeerView[] {
    return this.peerViews();
  }

  /**
   * 手动添加（异步网络动作，I9 单独归类）：单播 register 探测——D7 完整指纹
   * expectedFp 自比断连（E2 单档不破，探测链内失配即断开不发送）；成功→
   * registry upsert+manual note 入库；失败→错误呈现不入库。
   */
  async addManualPeer(address: string, port: number, fingerprint: string): Promise<ManualPeerOutcome> {
    const probe: ((address: string, port: number, own: DeviceInfo,
      expectedFingerprint: string) => Promise<ExchangeOutcome>) | null = this.registerProbe;
    if (probe === null) {
      const unavailable: ManualPeerOutcome = { ok: false, errorText: 'register_probe_unavailable' };
      return unavailable;
    }
    const own: DeviceInfo = makeOwnDeviceInfo(this.parts.identity.fingerprintHex, '', false,
      this.settingsValue.alias, TRANSFER_PORT);
    let outcome: ExchangeOutcome;
    try {
      outcome = await probe(address, port, own, fingerprint);
    } catch (err) {
      const failed: ManualPeerOutcome = { ok: false, errorText: (err as Error).message };
      return failed;
    }
    if (!outcome.ok || outcome.statusCode !== 200 || !outcome.fingerprintMatches) {
      const reason: string = outcome.errorText !== '' ? outcome.errorText : `HTTP ${outcome.statusCode}`;
      const failed: ManualPeerOutcome = { ok: false, errorText: reason };
      return failed;
    }
    const info: DeviceInfo | null = deviceInfoFromJson(responseBodyOf(outcome.responseText));
    if (info === null || !fingerprintsMatch(info.fingerprint, fingerprint)) {
      const invalid: ManualPeerOutcome = { ok: false, errorText: 'invalid_register_response' };
      return invalid;
    }
    this.parts.registry.upsert(info, address);
    const note: PeerNote = { fingerprint: fingerprint, noteAlias: null, manual: true, address: address, port: port };
    this.notesMirror.set(fingerprint, note);
    this.parts.notes.upsertNote(note).catch((): void => {
      // 落库异常静默兜底（镜像真值面已生效）
    });
    this.parts.hub.emit(EventKind.PEERS_CHANGED, `peer:${fingerprint}:manual`);
    const ok: ManualPeerOutcome = { ok: true, errorText: '' };
    return ok;
  }

  /** 持久态装载：设置/备注镜像/历史两方向镜像/PIN 预载（启动一次性）。 */
  private async loadPersistentState(): Promise<void> {
    this.settingsValue = await this.parts.settings.load();
    const notes: PeerNote[] = await this.parts.notes.queryNotes();
    for (const note of notes) {
      this.notesMirror.set(note.fingerprint, note);
    }
    const incoming: HistoryEntryRecord[] = await this.parts.history.queryRecent('incoming', HISTORY_LIMIT_PER_DIRECTION);
    const outgoing: HistoryEntryRecord[] = await this.parts.history.queryRecent('outgoing', HISTORY_LIMIT_PER_DIRECTION);
    this.historyMirror = incoming.concat(outgoing);
    await this.parts.pinStore.preload();
  }

  /** 协调器装配：门卫档查询+信任合成/入史编排/PIN 弹窗桥直通/临时面共享/剪贴板写回钩。 */
  private assembleCoordinators(): void {
    // 剪贴板写回编排：设备件可选注入（null=写回自动化不生效），抑制/去重门
    // 注入引擎时钟；文本内容读取经装配侧注入面（runtime 零设备 API 直依）
    const clipboardPort: ClipboardFace | null = this.parts.clipboard ?? null;
    const clipboardGate: ClipboardDedupGate = new ClipboardDedupGate(this.clock);
    this.clipboardGate = clipboardGate;
    this.clipboardCoordinator = new ClipboardSyncCoordinator(clipboardPort, clipboardGate,
      (path: string): Promise<string> => this.readClipboardText(path));
    const receiveDeps: ReceiveDeps = {
      gate: (): AccessGate => this.settingsValue.gate,
      stagingRoot: (): string => this.stagingRootValue,
      saveHistory: (entries: HistoryEntryRecord[]): Promise<void> => this.saveHistory(entries),
      onEngineEvent: (payload: string): void => {
        // 机器事件文法进度前缀单源映射引擎事件种（会话级序号不透传）
        const kind: EventKind = payload.startsWith('progress:') ?
          EventKind.TRANSFER_PROGRESS : EventKind.TRANSFER_CHANGED;
        this.parts.hub.emit(kind, payload);
      },
      clipboardSink: (request: IncomingRequest, saved: SavedFileSummary[]): void => {
        // 入史编排后 fire-and-forget（R5）：写回完成事件经 TRANSFER_CHANGED 入 hub
        // 触发快照 refresh+应用内通知卡消费；异常吞不阻断接收链
        const coordinator: ClipboardSyncCoordinator | null = this.clipboardCoordinator;
        if (coordinator === null) {
          return;
        }
        coordinator.handleIncoming(request, saved, this.settingsValue, (payload: string): void => {
          this.parts.hub.emit(EventKind.TRANSFER_CHANGED, payload);
        }).catch((): void => {
          // 写回编排异常静默兜底（handleIncoming 内部已容错，双保险）
        });
      }
    };
    this.receiveCoordinator = new ReceiveCoordinator(receiveDeps, this.clock);
    this.receiveCoordinator.setTrustedLookup((fingerprint: string): boolean =>
      this.parts.registry.isTrusted(fingerprint));
    const outboundDeps: OutboundDeps = {
      hub: this.parts.hub,
      pinMemory: new PeerPinMemory(this.parts.pinStore),
      sessionPin: this.parts.sessionPin,
      saveHistory: (entries: HistoryEntryRecord[]): Promise<void> => this.saveHistory(entries),
      pinPrompt: this.hooks.pinPrompt,
      clock: this.clock
    };
    this.outboundCoordinator = new OutboundCoordinator(this.parts.executor, outboundDeps);
    // 活跃投影索引承接收编内部入队（401 自动重试新会话不经装配动作面）
    this.outboundCoordinator.setEnrollObserver((sessionId: string, spec: OutboundSpec): void => {
      this.outgoingSpecs.set(sessionId, spec);
    });
  }

  /**
   * 网络件启动（C1 装配闭环）：serverStart 三钩注入——decisionResolver 桥接
   * pendingDecision（UI 决策桥直通），onSessionEstablished 桥接 beginSession
   * （机器登记唯一入口，引擎侧会话索引同步登记供活跃投影），onDeclined 桥接
   * recordDeclined（拒绝/决策超时纯历史，镜像同步入史无活跃机器）。失败容错不崩。
   */
  private async startNetworkParts(): Promise<void> {
    const resolver: DecisionResolver = (sessionId: string, request: IncomingRequest): Promise<AuthorizationResult | null> => {
      const coordinator: ReceiveCoordinator | null = this.receiveCoordinator;
      if (coordinator === null) {
        return Promise.resolve(null);
      }
      return coordinator.pendingDecision(sessionId, request, this.hooks.incomingDecide);
    };
    const established: (sessionId: string, request: IncomingRequest) => void =
      (sessionId: string, request: IncomingRequest): void => {
        this.incomingSessions.set(sessionId, request);
        const coordinator: ReceiveCoordinator | null = this.receiveCoordinator;
        if (coordinator !== null) {
          coordinator.beginSession(sessionId, request);
        }
      };
    const declined: (request: IncomingRequest, reason: string) => void =
      (request: IncomingRequest, reason: string): void => {
        const coordinator: ReceiveCoordinator | null = this.receiveCoordinator;
        if (coordinator !== null) {
          coordinator.recordDeclined(request, reason);
        }
      };
    try {
      await this.parts.serverStart(resolver, established, declined);
    } catch (err) {
      this.failStart((err as Error).message);
    }
    try {
      await this.parts.announcerStart();
    } catch (err) {
      this.failStart((err as Error).message);
    }
    // Web 分享启停持久语义：重启装载 webShare=true→装配启动期起监听（开启期间）
    const webFace: WebShareControlFace | null = this.parts.webShare ?? null;
    if (webFace !== null && (this.settingsValue.webShare ?? false)) {
      try {
        await webFace.start();
      } catch (err) {
        this.failStart((err as Error).message);
      }
    }
    // 截图监视启停持久语义：重启装载 screenshotWatch=true→装配启动期起订阅
    // （未授权不注册由设备件内部如实打点，start 正常落定不置 error）
    const shotFace: ScreenshotWatchFace | null = this.parts.screenshot ?? null;
    if (shotFace !== null && (this.settingsValue.screenshotWatch ?? false)) {
      try {
        await shotFace.start();
      } catch (err) {
        this.failStart((err as Error).message);
      }
    }
    // 授权目录启动激活：已存 URI 重激活（重启后失效语义）——成功切落盘根，
    // 失败留沙箱兜底（引擎不 error 态，S03 行如实呈现激活态）
    const dirFace: DownloadDirFace | null = this.parts.downloadDir ?? null;
    const persistedUri: string = this.settingsValue.downloadDirUri ?? '';
    if (dirFace !== null && persistedUri !== '') {
      await this.activateDownloadDir(dirFace, persistedUri);
    }
  }

  /**
   * 入史编排单源（注入两协调器）：同步更新镜像+剪枝→history_changed 事件→
   * 异步落库。终态摘活跃表在镜像更新之后（R5：终态瞬间快照无空洞）。
   */
  private saveHistory(entries: HistoryEntryRecord[]): Promise<void> {
    for (const entry of entries) {
      this.historyMirror.push(entry);
    }
    this.historyMirror = pruneRecent(this.historyMirror, HISTORY_LIMIT_PER_DIRECTION);
    this.parts.hub.emit(EventKind.HISTORY_CHANGED, 'history:appended');
    return this.parts.history.insertEntries(entries).catch((): void => {
      // 落库异常静默兜底（镜像真值面已更新）
    });
  }

  /** 设备投影：registry 快照+备注镜像合成，online 阈值单源判定。 */
  private peerViews(): PeerView[] {
    const now: number = this.clock();
    const views: PeerView[] = [];
    const records: PeerRecord[] = this.parts.registry.snapshot();
    for (const record of records) {
      const note: PeerNote | undefined = this.notesMirror.get(record.info.fingerprint);
      const view: PeerView = {
        fingerprint: record.info.fingerprint,
        alias: record.info.alias,
        noteAlias: note !== undefined ? note.noteAlias : null,
        deviceModel: record.info.deviceModel,
        deviceType: record.info.deviceType,
        address: record.address,
        port: record.info.port,
        online: now - record.lastSeenMs <= PEER_ONLINE_TIMEOUT_MS,
        trusted: record.trusted,
        favorite: record.favorite,
        lastSeenMs: record.lastSeenMs,
        manual: note !== undefined ? note.manual : false
      };
      views.push(view);
    }
    return views;
  }

  /**
   * 活跃传输投影：接收侧引擎会话索引（request 原文供 fileIds/对端身份）+
   * 出站侧规格索引；终态机器过滤，接收终态会话摘索引（镜像已先行同步更新）。
   * 进程级内存清理一体化联动钩子：摘索引同时释放接收协调器终态会话条目、出站
   * 规格索引与全终态批次，并逐 sessionId 退役通知装配侧（savedRefs/incomingRequests）
   * ——清理在终态入史镜像同步之后（R5 无空洞），重试会话活跃期不清（投影承接不断档）。
   */
  private activeViews(): TransferView[] {
    const views: TransferView[] = [];
    const retired: string[] = [];
    const receiver: ReceiveCoordinator | null = this.receiveCoordinator;
    if (receiver !== null) {
      const terminal: string[] = [];
      this.incomingSessions.forEach((request: IncomingRequest, sessionId: string): void => {
        const machine: TransferMachine | null = receiver.machineOf(sessionId);
        if (machine === null || isTerminalSessionState(machine.sessionState())) {
          terminal.push(sessionId);
          return;
        }
        const fileIds: string[] = [];
        for (const file of request.files) {
          fileIds.push(file.id);
        }
        views.push(transferViewFromMachine(sessionId, 'incoming', request.sender.alias,
          request.sender.fingerprint, fileIds, machine));
      });
      for (const sessionId of terminal) {
        this.incomingSessions.delete(sessionId);
        receiver.releaseSession(sessionId);
        retired.push(sessionId);
      }
    }
    const sender: OutboundCoordinator | null = this.outboundCoordinator;
    if (sender !== null) {
      const terminalOut: string[] = [];
      this.outgoingSpecs.forEach((spec: OutboundSpec, sessionId: string): void => {
        const machine: TransferMachine | null = sender.machineOf(sessionId);
        if (machine === null || isTerminalSessionState(machine.sessionState())) {
          terminalOut.push(sessionId);
          return;
        }
        const fileIds: string[] = [];
        for (const file of spec.files) {
          fileIds.push(file.id);
        }
        views.push(transferViewFromMachine(sessionId, 'outgoing', spec.targetAlias,
          spec.targetFingerprint, fileIds, machine));
      });
      for (const sessionId of terminalOut) {
        this.outgoingSpecs.delete(sessionId);
        retired.push(sessionId);
      }
      sender.pruneTerminalBatches();
    }
    for (const sessionId of retired) {
      this.notifyRetired(sessionId);
    }
    return views;
  }

  /** 退役通知分发（订阅者快照切片遍历，回调异常不炸投影路径）。 */
  private notifyRetired(sessionId: string): void {
    const handlers: ((sessionId: string) => void)[] = this.retiredHandlers.slice();
    for (const handler of handlers) {
      handler(sessionId);
    }
  }

  /** 最新批次视图（最近入队批；无批 null）。 */
  private currentBatch(): BatchView | null {
    const coordinator: OutboundCoordinator | null = this.outboundCoordinator;
    if (coordinator === null) {
      return null;
    }
    const views: BatchView[] = coordinator.batchViews();
    return views.length > 0 ? views[views.length - 1] : null;
  }

  /** 脏标记微任务级合并：同 tick 多事件恰一次 refresh。 */
  private scheduleRefresh(): void {
    if (this.refreshScheduled) {
      return;
    }
    this.refreshScheduled = true;
    Promise.resolve().then((): void => {
      this.refreshScheduled = false;
      this.refresh();
    });
  }

  /** refresh 收尾（R1）：staleSnapshot 守卫迟到丢弃，新快照分发订阅者。 */
  private refresh(): void {
    const snapshot: AppSnapshot = this.getSnapshot();
    const applied: AppSnapshot | null = this.lastDispatched;
    if (applied !== null && staleSnapshot(applied, snapshot)) {
      return;
    }
    this.lastDispatched = snapshot;
    const handlers: ((snapshot: AppSnapshot) => void)[] = this.snapshotHandlers.slice();
    for (const handler of handlers) {
      handler(snapshot);
    }
  }

  private failStart(message: string): void {
    this.runtimeError = this.runtimeError === '' ? message : `${this.runtimeError}; ${message}`;
  }

  private persistSettings(): void {
    this.parts.settings.save(this.settingsValue).catch((): void => {
      // 落库异常静默兜底（内存真值面已生效）
    });
  }

  /** 剪贴板文本内容读取（注入面消费；未注入拒绝→写回编排容错跳过）。 */
  private readClipboardText(path: string): Promise<string> {
    const reader: ((path: string) => Promise<string>) | null = this.clipboardTextReader;
    if (reader === null) {
      return Promise.reject(new Error('clipboard_text_reader_unavailable'));
    }
    return reader(path);
  }
}