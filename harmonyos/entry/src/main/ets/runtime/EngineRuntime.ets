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
import { PeerRegistry, PeerRecord, normalizeKey } from '../core/discovery/PeerRegistry';
import { EventHub, EventKind, EngineEvent, HEARTBEAT_PERIOD_SECS } from '../core/session/EventHub';
import { OutboundExecutor, OutboundSpec, CancelOutcome } from '../core/transfer/OutboundQueue';
import { IncomingRequest, AuthorizationResult, AuthorizationDecision, SavedFileSummary } from '../policy/IncomingTransferHandler';
import { AccessGate } from '../core/security/AccessPolicy';
import { checkReceiverPin, PinCheckInputs } from '../core/security/ReceiverPinGate';
import { PeerPinMemory } from '../core/security/PeerPinMemory';
import { HistoryEntryRecord, pruneRecent, HISTORY_LIMIT_PER_DIRECTION } from '../core/history/HistoryPrune';
import { DeviceInfo, makeOwnDeviceInfo, registerResponseFromJson, TRANSFER_PORT } from '../core/discovery/DeviceInfo';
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
import { HistoryStore, SourcePathRewrite, GalleryStateUpdate } from '../store/HistoryStore';
import { PeerStore } from '../store/PeerStore';
import { SettingsStore, defaultSettings } from '../store/SettingsStore';
import { AssetPinStore } from '../store/AssetPinStore';
import { PeerNote } from '../store/StoreSchema';
import { AppSnapshot, PeerView, TransferView, BatchView, SettingsSnapshot, mergeSnapshot,
  staleSnapshot, transferViewFromMachine, resolvedAlias, PEER_ONLINE_TIMEOUT_MS } from './Snapshot';
import { ExchangeOutcome } from '../core/transfer/ExchangeOutcome';
import { WebShareControlFace } from '../netstack/WebShareServer';
import { RevealFace, RevealOutcome, RevealTarget } from '../netstack/RevealGateway';
import { PublicDirFace, PublicDirOutcome } from '../netstack/PublicDownloadGateway';
import { planSandboxMigration, SandboxMigrationPlan } from './SandboxMigration';
import { generateWebShareToken } from './WebShareLogic';
import { GallerySaveFace, GallerySaveOutcome, GallerySessionSnapshot, GallerySavePlanItem,
  planGallerySaves, galleryPermissionState, galleryPendingRetained, photoTypeOfMime,
  GalleryPhotoType } from './GallerySavePlan';
import { BatchCleanupState, CleanupIntent, initialCleanupState, withSinkSettled,
  withCleanupIntent, cleanupReady, GALLERY_CLEANUP_TIMEOUT_MS } from './GalleryCleanupGate';

/** 决策桥签名单源（服务器/装配/协调器三处共用，与 pendingDecision 前两参同形）。 */
export type DecisionResolver = (sessionId: string, request: IncomingRequest) => Promise<AuthorizationResult | null>;

/** Web 分享启停结果（ok 布尔主面/reason 失败原因透传，成功 reason 空串）。 */
export interface WebShareToggleOutcome {
  ok: boolean;
  reason: string;
}

/** 授权目录激活态同步查询（S03 落地目录行副行数据源；uri=停机坪存档 URI/active=探针结果，不进 AppSnapshot 零快照手术）。 */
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
  /** announce burst 设备件（可选+可 null 双兜底——存量 fake 构造零改动，消费 ?? null；null=重扫仅收尾重投影零连发）。 */
  announceBurst?: (() => Promise<void>) | null;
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
  /** 停机坪设备件（公共下载落地网关，可选+可 null 双兜底——存量 fake 构造零改动，消费 ?? null；null=停机坪不可用+沙箱兜底恒态）。 */
  publicDir?: PublicDirFace | null;
  /** 机库设备件（图库落地网关，可选+可 null 双兜底——存量 fake 构造零改动，消费 ?? null；null=图库自动保存不生效）。 */
  gallery?: GallerySaveFace | null;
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

/**
 * 重扫收尾短 grace（ms）：burst 完成后无发现事件时的等待窗——对端响应
 * 通常在连发窗口内到达，grace 兜住末发响应在途；超时即收尾（迟到发现经
 * 正常事件链呈现，不阻塞转圈上限）。
 */
export const RESCAN_SETTLE_GRACE_MS = 500;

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
  /** 沙箱兜底根（start 时装配侧供给值快照——停机坪激活失败回退此根）。 */
  private sandboxRootValue: string = 'Download/AirLane';
  /** 停机坪激活标志（stagingRoot=公共真实路径现势；探针失败/ensure 失败复位）。 */
  private publicDirActiveValue: boolean = false;
  /** 停机坪公共真实路径（''=未激活；徽章/迁移数据源）。 */
  private publicRootValue: string = '';
  /** 停机坪确保编排重入闸（前台桥/启动序并发防重复 ensure）。 */
  private publicEnsureInFlight: boolean = false;
  private registerProbe: ((address: string, port: number, own: DeviceInfo,
    expectedFingerprint: string) => Promise<ExchangeOutcome>) | null = null;
  private clipboardCoordinator: ClipboardSyncCoordinator | null = null;
  private clipboardGate: ClipboardDedupGate | null = null;
  private clipboardTextReader: ((path: string) => Promise<string>) | null = null;
  /** 后置清理 per-batch 计数闸簿（sessionId→双 sink 落定＋清理意向；域隔离）。 */
  private cleanupTally: Map<string, BatchCleanupState> = new Map();
  /** 计数闸超时兜底计时器（sessionId→timerId；超时按落定计）。 */
  private cleanupTimers: Map<string, number> = new Map();
  /** 前台标志（装配侧 setForeground 桥注入；懒申请仅前台触发）。 */
  private foregroundValue: boolean = false;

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
   * 运行期致命错误呈现（传输 acceptor 致命判死等）：runtimeError 追加＋
   * error 态＋事件驱动快照刷新（S01 空态+引擎错误行同呈现面，可走重启路径）。
   */
  markRuntimeError(message: string): void {
    this.failStart(message);
    this.statusValue = 'error';
    this.parts.hub.emit(EventKind.CONFIG_CHANGED, 'engine:fatal');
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

  /** 手动添加 register 探测注入（设备侧=传输底座出站 register，host fake）。 */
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

  /** 前后台标志注入（装配侧 setForeground 桥；图库懒申请仅前台触发，后台接收延后补存）。 */
  setForeground(foreground: boolean): void {
    this.foregroundValue = foreground;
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
   * 历史行揭示（S02 揭示钮消费，I4）：galleryUri 非空→优先相册定位（media URI）；
   * unavailable→回落 sourcePath 乙批三通道链（media URI 不走文件管理器——不可解析，
   * RevealGateway 媒体通道约束承载）。sourcePath 空/件 null→'unavailable'。
   * 附带自愈：unlink 成功＋sourcePath 改写持久失败场景，galleryUri 优先规则兜底可达。
   */
  async revealHistoryEntry(record: HistoryEntryRecord): Promise<RevealOutcome> {
    const face: RevealFace | null = this.parts.reveal ?? null;
    if (face === null) {
      return 'unavailable';
    }
    const galleryUri: string = record.galleryUri ?? '';
    const sourcePath: string = record.sourcePath ?? '';
    const fileType: string = record.fileType ?? '';
    if (galleryUri !== '') {
      const galleryTarget: RevealTarget = { path: galleryUri, fileType: fileType };
      const outcome: RevealOutcome = await face.reveal(galleryTarget);
      if (outcome !== 'unavailable') {
        return outcome;
      }
      // 相册通道不可用→回落 sourcePath（与 galleryUri 不同且非空才重走乙批链）
      if (sourcePath === '' || sourcePath === galleryUri) {
        return 'unavailable';
      }
    }
    if (sourcePath === '') {
      return 'unavailable';
    }
    const target: RevealTarget = { path: sourcePath, fileType: fileType };
    return face.reveal(target);
  }

  /**
   * 停机坪确保编排（stagingRoot 决策单源，前台桥/启动序共用）：未激活时
   * ensureDir——存档 URI 直用（零 picker 往返，后台可调），缺存档仅前台时机
   * （allowPicker=true）静默 save(DOWNLOAD) 取目录 URI；已激活时现势公共根
   * 直探（前台时机复检目录现势）。探针可写→stagingRoot=公共真实路径+存档
   * URI 持久；探针失败→清存档键自愈（下一前台重取，用户经文件管理器删除
   * 子目录等失效场景可恢复不留永久降级）+回退沙箱兜底根；`downloaddir:fallback`
   * 知会仅「公共→沙箱」状态跃迁沿发一次（防每启动重复 Toast）。激活成功后
   * 编排沙箱存量迁移（活跃会话门控）。重入闸防前台桥与启动序并发双
   * ensure。件 null→恒沙箱兜底零动作。
   */
  async ensurePublicDownload(allowPicker: boolean): Promise<void> {
    const face: PublicDirFace | null = this.parts.publicDir ?? null;
    if (face === null || this.publicEnsureInFlight) {
      return;
    }
    this.publicEnsureInFlight = true;
    try {
      const wasActive: boolean = this.publicDirActiveValue;
      const archived: string = this.settingsValue.publicDownloadUri ?? '';
      if (archived === '' && !allowPicker) {
        return;
      }
      let outcome: PublicDirOutcome = { ok: false, uri: '', path: '' };
      if (wasActive) {
        // 已激活：现势公共根直探（前台复检目录现势，失效走自愈）
        const current: PublicDirOutcome = { ok: true, uri: archived, path: this.publicRootValue };
        outcome = current;
      } else {
        try {
          outcome = await face.ensureDir(archived);
        } catch (err) {
          outcome = { ok: false, uri: '', path: '' };
        }
      }
      if (outcome.ok) {
        let writable: boolean = false;
        try {
          writable = await face.probeWritable(outcome.path);
        } catch (err) {
          writable = false;
        }
        if (writable) {
          this.settlePublicDirActive(outcome.path);
          if ((this.settingsValue.publicDownloadUri ?? '') !== outcome.uri) {
            this.settingsValue.publicDownloadUri = outcome.uri;
            this.persistSettings();
          }
        } else {
          // 探针失败自愈：清存档键→下一前台重走 ensureDir（重取目录）
          this.settlePublicDirSandbox(wasActive);
          this.settingsValue.publicDownloadUri = '';
          this.persistSettings();
        }
        this.parts.hub.emit(EventKind.CONFIG_CHANGED, 'config:downloaddir');
      }
      // ensure 取消/失败（前台约束下后台调用等）：保沙箱兜底零事件（非跃迁沿）
      if (this.publicDirActiveValue) {
        await this.migrateSandboxToPublic();
      }
    } finally {
      this.publicEnsureInFlight = false;
    }
  }

  /** 停机坪激活落定：stagingRoot 切公共真实路径+标志置位。 */
  private settlePublicDirActive(path: string): void {
    this.publicDirActiveValue = true;
    this.publicRootValue = path;
    this.stagingRootValue = path;
  }

  /** 停机坪回退沙箱落定：标志复位+根切回+跃迁沿 fallback 知会（公共→沙箱恰一次）。 */
  private settlePublicDirSandbox(wasActive: boolean): void {
    this.publicDirActiveValue = false;
    this.publicRootValue = '';
    this.stagingRootValue = this.sandboxRootValue;
    if (wasActive) {
      this.parts.hub.emit(EventKind.CONFIG_CHANGED, 'downloaddir:fallback');
    }
  }

  /** 停机坪公共真实路径查询（S07 徽章公共域前缀判定数据源；''=沙箱兜底态）。 */
  publicDownloadRoot(): string {
    return this.publicRootValue;
  }

  /** 授权目录激活态同步查询（uri=停机坪存档 URI 现势/active=引擎内探针结果标志）。 */
  downloadDirState(): DownloadDirState {
    const state: DownloadDirState = {
      uri: this.settingsValue.publicDownloadUri ?? '',
      active: this.publicDirActiveValue
    };
    return state;
  }

  /**
   * 沙箱存量一次性全量迁移编排（三防面）：活跃入站会话门控（在途延后至
   * 下一前台，防迁移删源打断 openStaging 半成品）→planSandboxMigration 纯函数
   * 计划（*.part 排除+冲突改名）→逐文件 copyThenUnlink（单失败不阻断批次留
   * 沙箱下轮重试，可重入直至清零）→成功项历史源路径改写（持久集+内存镜像
   * 同步，揭示面跨域不断链）。
   */
  private async migrateSandboxToPublic(): Promise<void> {
    const face: PublicDirFace | null = this.parts.publicDir ?? null;
    const publicRoot: string = this.publicRootValue;
    if (face === null || publicRoot === '') {
      return;
    }
    const plan: SandboxMigrationPlan = planSandboxMigration({
      sandboxNames: face.listNames(this.sandboxRootValue),
      publicNames: face.listNames(publicRoot),
      activeInboundSession: this.incomingSessions.size > 0
    });
    if (plan.deferred || plan.moves.length === 0) {
      return;
    }
    const rewrites: SourcePathRewrite[] = [];
    for (const move of plan.moves) {
      const from: string = `${this.sandboxRootValue}/${move.sourceName}`;
      const to: string = `${publicRoot}/${move.targetName}`;
      if (face.copyThenUnlink(from, to)) {
        const rewrite: SourcePathRewrite = { from: from, to: to };
        rewrites.push(rewrite);
      }
    }
    if (rewrites.length === 0) {
      return;
    }
    try {
      await this.parts.history.updateSourcePaths(rewrites);
    } catch (err) {
      // 持久集改写异常静默兜底（镜像真值面已改写）
    }
    for (const record of this.historyMirror) {
      const from: string = record.sourcePath ?? '';
      for (const rewrite of rewrites) {
        if (from === rewrite.from) {
          record.sourcePath = rewrite.to;
          break;
        }
      }
    }
    this.parts.hub.emit(EventKind.HISTORY_CHANGED, 'history:migrated');
  }

  /**
   * 图库落地 sink 编排（clipboardSink 同构 fire-and-forget）：快照图库开关开 ∧ 件在位
   * →格式门控＋权限活查询（未请求态 ∧ 前台→懒申请一次＋置持久标记）→planGallerySaves
   * 三分档：save 即存（成功回补 galleryUri＋清 pending＋gallery:saved 事件；快照副本开关
   * 关→登记清理意向）／pending 持久登记待存（携 keepCopy 快照）／skip 零动作。硬失败不
   * 入 pending（下载副本即终态，手动兜底可再存）。落定（含异常）报计数闸 gallery 域。
   * V-G3 实证后台 createAsset 可用→saveAllowed=granted（无需后台延后）。
   */
  private async handleGallerySink(request: IncomingRequest, saved: SavedFileSummary[],
    sessionId: string, snapshot: GallerySessionSnapshot | null): Promise<void> {
    try {
      const face: GallerySaveFace | null = this.parts.gallery ?? null;
      if (face === null || snapshot === null || !snapshot.autoSave) {
        return;
      }
      const supportedExts: string[] = await face.supportedFormats();
      let granted: boolean = await face.isGranted();
      // 先计划后权限（非媒体收向不弹权限框）：以未授态先出计划，仅计划含
      // save/pending（图库合格媒体在册）才走懒申请；授予后按现势态重出计划
      let plan: GallerySavePlanItem[] = planGallerySaves(saved, request.files, snapshot, granted, supportedExts);
      let hasGalleryItem: boolean = false;
      for (const item of plan) {
        if (item.kind === 'save' || item.kind === 'pending') {
          hasGalleryItem = true;
          break;
        }
      }
      if (hasGalleryItem && !granted) {
        const requested: boolean = this.settingsValue.galleryPermissionRequested ?? false;
        const state: string = galleryPermissionState(false, requested);
        if (state === 'not_requested' && this.foregroundValue) {
          granted = await face.ensurePermission();
          this.settingsValue.galleryPermissionRequested = true;
          this.persistSettings();
          plan = planGallerySaves(saved, request.files, snapshot, granted, supportedExts);
        }
      }
      for (const item of plan) {
        if (item.kind === 'save') {
          const outcome: GallerySaveOutcome = await face.saveToGallery(item.finalPath, item.fileName, item.photoType);
          if (outcome.ok) {
            await this.applyGallerySaved(item.finalPath, outcome.galleryUri);
            if (!item.keepCopy) {
              const intent: CleanupIntent = { finalPath: item.finalPath, galleryUri: outcome.galleryUri };
              this.registerCleanupIntent(sessionId, intent);
            }
          }
          // 硬失败：下载副本即终态，不入 pending（徽章如实显下载域，手动兜底可再存）
        } else if (item.kind === 'pending') {
          await this.applyGalleryPending(item.finalPath, item.keepCopy);
        }
      }
    } finally {
      this.reportSinkSettled(sessionId, 'gallery');
    }
  }

  /** 图库保存成功回补（持久＋镜像同步＋gallery:saved 事件驱动徽章响应式）。 */
  private async applyGallerySaved(sourcePath: string, galleryUri: string): Promise<void> {
    const updates: GalleryStateUpdate[] = [{ sourcePath: sourcePath, galleryUri: galleryUri, galleryPending: false }];
    try {
      await this.parts.history.updateGalleryStates(updates);
    } catch (err) {
      // 持久改写异常静默兜底（镜像真值面已改写）
    }
    for (const record of this.historyMirror) {
      if (record.direction === 'incoming' && (record.sourcePath ?? '') === sourcePath) {
        record.galleryUri = galleryUri;
        record.galleryPending = false;
      }
    }
    this.parts.hub.emit(EventKind.TRANSFER_CHANGED, 'gallery:saved');
  }

  /** 待存登记（持久＋镜像同步，携 keepCopy 快照——补存链唯一消费面，存量行结构上不入）。 */
  private async applyGalleryPending(sourcePath: string, keepCopy: boolean): Promise<void> {
    const updates: GalleryStateUpdate[] = [{ sourcePath: sourcePath, galleryPending: true, galleryKeepCopy: keepCopy }];
    try {
      await this.parts.history.updateGalleryStates(updates);
    } catch (err) {
      // 持久异常静默兜底（镜像真值面已更新）
    }
    for (const record of this.historyMirror) {
      if (record.direction === 'incoming' && (record.sourcePath ?? '') === sourcePath) {
        record.galleryPending = true;
        record.galleryKeepCopy = keepCopy;
      }
    }
    this.parts.hub.emit(EventKind.TRANSFER_CHANGED, 'gallery:pending');
  }

  /**
   * 计数闸落定报告（域隔离）：双落定 ∧ 有意向→执行清理；双落定 ∧ 零意向→清簿
   * （无清理意向零闸开销）；否则存簿待另一域。
   */
  private reportSinkSettled(sessionId: string, domain: 'clipboard' | 'gallery'): void {
    const current: BatchCleanupState = this.cleanupTally.get(sessionId) ?? initialCleanupState();
    const next: BatchCleanupState = withSinkSettled(current, domain);
    if (cleanupReady(next)) {
      this.cleanupTally.delete(sessionId);
      this.clearCleanupTimer(sessionId);
      this.executeCleanupIntents(next.intents).catch((): void => {
        // 清理异常静默兜底（副本残留如实）
      });
      return;
    }
    if (next.clipboardSettled && next.gallerySettled) {
      this.cleanupTally.delete(sessionId);
      this.clearCleanupTimer(sessionId);
      return;
    }
    this.cleanupTally.set(sessionId, next);
  }

  /** 清理意向登记＋超时兜底计时（超时按落定计为防御上限，如实打点）。 */
  private registerCleanupIntent(sessionId: string, intent: CleanupIntent): void {
    const current: BatchCleanupState = this.cleanupTally.get(sessionId) ?? initialCleanupState();
    const next: BatchCleanupState = withCleanupIntent(current, intent);
    this.cleanupTally.set(sessionId, next);
    if (!this.cleanupTimers.has(sessionId)) {
      const timerId: number = setTimeout((): void => {
        this.cleanupTimers.delete(sessionId);
        const cur: BatchCleanupState | undefined = this.cleanupTally.get(sessionId);
        if (cur === undefined) {
          return;
        }
        const settled: BatchCleanupState = withSinkSettled(cur, 'clipboard');
        if (cleanupReady(settled)) {
          this.cleanupTally.delete(sessionId);
          this.executeCleanupIntents(settled.intents).catch((): void => {
            // 清理异常静默兜底
          });
        } else {
          this.cleanupTally.set(sessionId, settled);
        }
      }, GALLERY_CLEANUP_TIMEOUT_MS);
      this.cleanupTimers.set(sessionId, timerId);
    }
  }

  /** 幂等清超时计时器。 */
  private clearCleanupTimer(sessionId: string): void {
    const timerId: number | undefined = this.cleanupTimers.get(sessionId);
    if (timerId !== undefined) {
      clearTimeout(timerId);
      this.cleanupTimers.delete(sessionId);
    }
  }

  /**
   * 后置清理执行（先存后删红线已由「图库成功才登记意向」承载）：逐意向 unlinkFile
   * 副本→成功项 sourcePath 改写 galleryUri（持久＋镜像，揭示链不断）；unlink 失败副本
   * 残留＋不改写（如实，不重试风暴）。改写持久失败镜像仍改写（乙批迁移先例，galleryUri
   * 优先揭示自愈兜底）。
   */
  private async executeCleanupIntents(intents: CleanupIntent[]): Promise<void> {
    const face: PublicDirFace | null = this.parts.publicDir ?? null;
    if (face === null || intents.length === 0) {
      return;
    }
    const rewrites: SourcePathRewrite[] = [];
    for (const intent of intents) {
      if (face.unlinkFile(intent.finalPath)) {
        const rewrite: SourcePathRewrite = { from: intent.finalPath, to: intent.galleryUri };
        rewrites.push(rewrite);
      }
    }
    if (rewrites.length === 0) {
      return;
    }
    try {
      await this.parts.history.updateSourcePaths(rewrites);
    } catch (err) {
      // 持久改写异常静默兜底（镜像真值面已改写）
    }
    for (const record of this.historyMirror) {
      const from: string = record.sourcePath ?? '';
      for (const rewrite of rewrites) {
        if (from === rewrite.from) {
          record.sourcePath = rewrite.to;
          break;
        }
      }
    }
    this.parts.hub.emit(EventKind.HISTORY_CHANGED, 'history:gallerycleaned');
  }

  /**
   * 前台待存清单补存（D5/I1）：图库开关现势关→懒清空不补存（显式关闭意图优先）；
   * 已授（活查询）→消费 pending 行（源路径取行现势 sourcePath，迁移改写自动跟随）→
   * 成功回补＋按携带 keepCopy 快照清理；权限类失败保留 pending（下一前台再试），硬错误
   * 清 pending 落定（手动兜底）。幂等：已存跳过/单失败不阻断批次。
   */
  async consumeGalleryPending(): Promise<void> {
    const face: GallerySaveFace | null = this.parts.gallery ?? null;
    if (face === null) {
      return;
    }
    if (!(this.settingsValue.galleryAutoSave ?? true)) {
      try {
        await this.parts.history.clearGalleryPending();
      } catch (err) {
        // 清空异常静默兜底
      }
      for (const record of this.historyMirror) {
        if (record.galleryPending === true) {
          record.galleryPending = false;
        }
      }
      return;
    }
    const granted: boolean = await face.isGranted();
    if (!granted) {
      return;
    }
    const pending: HistoryEntryRecord[] = await this.parts.history.queryGalleryPending();
    for (const record of pending) {
      const sourcePath: string = record.sourcePath ?? '';
      if (sourcePath === '' || (record.galleryUri ?? '') !== '') {
        continue;
      }
      const photoType: GalleryPhotoType = photoTypeOfMime(record.fileType ?? '') ?? 'image';
      const outcome: GallerySaveOutcome = await face.saveToGallery(sourcePath, record.fileName, photoType);
      if (outcome.ok) {
        await this.applyGallerySaved(sourcePath, outcome.galleryUri);
        if (record.galleryKeepCopy === false) {
          const intent: CleanupIntent = { finalPath: sourcePath, galleryUri: outcome.galleryUri };
          await this.executeCleanupIntents([intent]);
        }
      } else if (!galleryPendingRetained(outcome.permissionDenied)) {
        // 硬错误清 pending 落定（手动兜底可再存）；权限类保留下一前台再试
        const updates: GalleryStateUpdate[] = [{ sourcePath: sourcePath, galleryPending: false }];
        try {
          await this.parts.history.updateGalleryStates(updates);
        } catch (err) {
          // 静默兜底
        }
        for (const mirror of this.historyMirror) {
          if (mirror.direction === 'incoming' && (mirror.sourcePath ?? '') === sourcePath) {
            mirror.galleryPending = false;
          }
        }
      }
    }
  }

  /**
   * 历史行手动存图库（D1④ SaveButton 兜底，只增不删）：仅回补 galleryUri，不清下载
   * 副本（手动是用户事后显式单文件动作，不在 D3「收到时」开关语义域内；删用户副本为
   * 破坏性操作无确认不得做）。保存语境标记 save-button（SaveButton 安全组件短时授权
   * 令牌语境——网关建资走 createAssetWithShortTermPermission；常驻权限语境的自动/
   * 补存路径走普通 createAsset，语境错配即 401）。成功提示注「下载副本仍保留」。
   */
  async saveHistoryEntryToGallery(record: HistoryEntryRecord): Promise<GallerySaveOutcome> {
    const face: GallerySaveFace | null = this.parts.gallery ?? null;
    if (face === null) {
      const unavailable: GallerySaveOutcome = { ok: false, galleryUri: '', reason: 'gallery_unavailable', permissionDenied: false };
      return unavailable;
    }
    const sourcePath: string = record.sourcePath ?? '';
    const photoType: GalleryPhotoType = photoTypeOfMime(record.fileType ?? '') ?? 'image';
    const outcome: GallerySaveOutcome = await face.saveToGallery(sourcePath, record.fileName, photoType, 'save-button');
    if (outcome.ok) {
      await this.applyGallerySaved(sourcePath, outcome.galleryUri);
    }
    return outcome;
  }

  /**
   * Web 通道授权编排（C2 修复核心——门卫四档评估先行，与 TLS 通道同链路）：
   * ①coordinator.authorize（evaluateAccess 四档单源，与 TLS 同函数同语义）——
   * REJECT 直返（入史由 WebShareServer deps.declined 统一，服务器单点入史与
   * TLS 通道决策拒绝入史同构）；ACCEPT/ACCEPT_PARTIAL 直返（零 UI 桥，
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
    // 镜像键口径归一（与 PeerStore/AssetPinStore 归一口径对齐）：任意大小写
    // 指纹形态的写入/删除/投影查询互达
    this.notesMirror.set(normalizeKey(note.fingerprint), note);
    this.parts.notes.upsertNote(note).catch((): void => {
      // 落库异常静默兜底（镜像真值面已生效）
    });
    this.parts.hub.emit(EventKind.PEERS_CHANGED, `peer:${note.fingerprint}:note`);
  }

  removeManual(fingerprint: string): void {
    const key: string = normalizeKey(fingerprint);
    this.notesMirror.delete(key);
    this.parts.notes.removeNote(key).catch((): void => {
      // 落库异常静默兜底
    });
    this.parts.hub.emit(EventKind.PEERS_CHANGED, `peer:${fingerprint}:removed`);
  }

  /**
   * 彻底忘记设备（对齐 Win 移除链，PIN 记忆同清为有意超集）：registry 三清
   * （peer＋信任＋收藏内联记录删除）＋备注镜像/RDB 删除＋对端 PIN 缓存/asset
   * 双删→PEERS_CHANGED 驱动快照行消失。指纹键全链归一口径（对齐 registry.remove
   * 内部归一）：三清键同走 normalizeKey＋存储层（PeerStore/AssetPinStore）归一
   * 承接——任意大小写指纹形态调用三清全达；落库异常静默兜底。活跃会话不中断
   * （接收持 request 拷贝/出站持 spec，均不引用 registry 记录）；删除后历史重试
   * 因设备不在表自然失格（rebuildEligible 单源）。再次发现经组播 upsert 为
   * 未信任新设备。
   */
  forgetPeer(fingerprint: string): void {
    // 三清键统一走 normalizeKey（对齐 registry.remove 内部归一口径）：
    // 传归一化（小写）指纹时备注镜像/落库/PIN 缓存同步命中，三清全达
    const key: string = normalizeKey(fingerprint);
    this.parts.registry.remove(key);
    this.notesMirror.delete(key);
    this.parts.notes.removeNote(key).catch((): void => {
      // 落库异常静默兜底
    });
    this.parts.pinStore.delete(key);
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
    // PIN 缓存/asset 删除键同走归一口径（AssetPinStore 内部同归一双承接）
    this.parts.pinStore.delete(normalizeKey(fingerprint));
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
   * 单播 register 探测核心（手动添加/离线行重探/重扫补探测三消费面共用）：
   * D7 完整指纹 expectedFp 自比断连（E2 单档不破，探测链内失配即断开不发送）；
   * 成功→registry upsert 刷新 lastSeen（online 阈值投影复通）；备注镜像不动
   * （别名/manual 位由消费面定夺）。全错误归 outcome（不 reject）。
   */
  private async probeRegister(address: string, port: number, fingerprint: string): Promise<ManualPeerOutcome> {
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
    // register 响应 port 可选（LocalSend 省略，连接端口权威）——以本次连接 port 兜底
    const info: DeviceInfo | null = registerResponseFromJson(outcome.bodyText, port);
    if (info === null || !fingerprintsMatch(info.fingerprint, fingerprint)) {
      const invalid: ManualPeerOutcome = { ok: false, errorText: 'invalid_register_response' };
      return invalid;
    }
    this.parts.registry.upsert(info, address);
    const ok: ManualPeerOutcome = { ok: true, errorText: '' };
    return ok;
  }

  /**
   * 手动添加（异步网络动作，I9 单独归类）：单播探测核心＋manual note 入库
   * （地址端口连接参数随添加落库）；失败→错误呈现不入库。
   */
  async addManualPeer(address: string, port: number, fingerprint: string): Promise<ManualPeerOutcome> {
    const outcome: ManualPeerOutcome = await this.probeRegister(address, port, fingerprint);
    if (!outcome.ok) {
      return outcome;
    }
    const note: PeerNote = { fingerprint: fingerprint, noteAlias: null, manual: true, address: address, port: port };
    this.notesMirror.set(normalizeKey(fingerprint), note);
    this.parts.notes.upsertNote(note).catch((): void => {
      // 落库异常静默兜底（镜像真值面已生效）
    });
    this.parts.hub.emit(EventKind.PEERS_CHANGED, `peer:${fingerprint}:manual`);
    return outcome;
  }

  /**
   * 单点可达性重探（异步网络动作，I9 单独归类；S01 离线行点击实动作）：
   * 既有单播探测 seam 对已知地址端口指纹复探——成功 registry upsert 复通+
   * PEERS_CHANGED 事件（快照 refresh 呈现在线）；备注镜像不动（别名/manual
   * 位保留，与手动添加分档）。
   */
  async probePeer(address: string, port: number, fingerprint: string): Promise<ManualPeerOutcome> {
    const outcome: ManualPeerOutcome = await this.probeRegister(address, port, fingerprint);
    if (outcome.ok) {
      this.parts.hub.emit(EventKind.PEERS_CHANGED, `peer:${fingerprint}:probe`);
    }
    return outcome;
  }

  /**
   * 主动重扫（S01 下拉刷新/空态重扫/头部刷新三入口同源异步动作）：
   * announce burst（件可选 ?? null——null/未 running 时 no-op）→组播外补
   * 出向探测（已存离线对端逐个单播重探，fire-and-forget 不阻塞收尾）→
   * 发现事件或短 grace 收尾（事件源限 PEERS_CHANGED——传输进度密集事件不
   * 参与收尾判定，免转圈秒退；探测成功事件同源即时满足收尾）→收尾发
   * peer:rescan:settled 抬 sequence（R1：无事件窗（对端静默）与同序重建两
   * 分支的收尾重投影均过 stale 守卫，online 阈值重投影全分支成立不空转）。
   * settled 发射落引擎侧（parts.hub 所在），VM 零 hub 依赖；burst 期间到达
   * 的发现事件即时满足收尾条件不空等 grace。
   */
  async rescan(): Promise<void> {
    let peersChanged: boolean = false;
    let notifySettled: (() => void) | null = null;
    const listener: (event: EngineEvent) => void = (event: EngineEvent): void => {
      if (event.kind !== EventKind.PEERS_CHANGED) {
        return;
      }
      peersChanged = true;
      const notify: (() => void) | null = notifySettled;
      if (notify !== null) {
        notifySettled = null;
        notify();
      }
    };
    this.parts.hub.subscribe(listener);
    try {
      const burst: (() => Promise<void>) | null = this.parts.announceBurst ?? null;
      if (burst !== null) {
        await burst();
      }
      this.probeOfflinePeers();
      if (!peersChanged) {
        await new Promise<void>((resolve: () => void): void => {
          const timerId: number = setTimeout((): void => {
            notifySettled = null;
            resolve();
          }, RESCAN_SETTLE_GRACE_MS);
          notifySettled = (): void => {
            clearTimeout(timerId);
            resolve();
          };
        });
      }
    } finally {
      this.parts.hub.unsubscribe(listener);
      this.parts.hub.emit(EventKind.PEERS_CHANGED, 'peer:rescan:settled');
    }
  }

  /**
   * 组播外补出向探测（重扫语义扩）：已存离线对端组播无回声时单播不可达
   * 不可再探测（真实可用性缺口——离线设备只能等组播恢复），逐一对 registry
   * 离线记录（有地址端口）发既有 registerProbe seam 重探；成功 upsert 复通
   * +PEERS_CHANGED 事件（即时满足重扫收尾/驱动快照 refresh）。不等待：
   * 失败不阻塞收尾（grace/上限竞态既有）；备注镜像不动（别名/manual 位保留）。
   */
  private probeOfflinePeers(): void {
    const now: number = this.clock();
    const records: PeerRecord[] = this.parts.registry.snapshot();
    for (const record of records) {
      if (now - record.lastSeenMs <= PEER_ONLINE_TIMEOUT_MS || record.address === '' ||
        record.info.port <= 0 || record.info.port > 65535) {
        continue;
      }
      this.probePeer(record.address, record.info.port, record.info.fingerprint)
        .catch((): void => {
          // 探测异常容错（probePeer 全错误归 outcome，此处兜底不阻断重扫链）
        });
    }
  }

  /** 持久态装载：设置/备注镜像/手动对端回填/历史两方向镜像/PIN 预载（启动一次性）。 */
  private async loadPersistentState(): Promise<void> {
    this.settingsValue = await this.parts.settings.load();
    const notes: PeerNote[] = await this.parts.notes.queryNotes();
    for (const note of notes) {
      // 镜像键归一（存量原样键行同归一入镜像，投影/删除互达）
      this.notesMirror.set(normalizeKey(note.fingerprint), note);
    }
    this.seedManualPeers(notes);
    const incoming: HistoryEntryRecord[] = await this.parts.history.queryRecent('incoming', HISTORY_LIMIT_PER_DIRECTION);
    const outgoing: HistoryEntryRecord[] = await this.parts.history.queryRecent('outgoing', HISTORY_LIMIT_PER_DIRECTION);
    this.historyMirror = incoming.concat(outgoing);
    await this.parts.pinStore.preload();
  }

  /**
   * 手动添加对端的列表重建：注册表是进程内存表，重启后只剩备注落库份——启动时
   * 把 manual 备注以离线形态回填注册表（连接参数取备注落库值；名称＝备注别名，
   * 缺省「地址:端口」），随后由 rescan 的离线重探以对端实报信息刷新名称与在线态。
   * 在表记录不覆盖（重探已回填者保留实报信息）；manual 位仍由备注投影，忘记即删。
   */
  private seedManualPeers(notes: PeerNote[]): void {
    for (const note of notes) {
      if (!note.manual || note.address === '' || note.port <= 0) {
        continue;
      }
      const alias: string = note.noteAlias !== null && note.noteAlias !== '' ?
        note.noteAlias : `${note.address}:${note.port}`;
      const info: DeviceInfo = {
        alias: alias,
        version: '',
        deviceModel: '',
        deviceType: '',
        fingerprint: note.fingerprint,
        port: note.port,
        protocol: 'https',
        download: false,
        announce: false
      };
      this.parts.registry.seedOffline(info, note.address);
    }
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
      clipboardSink: (request: IncomingRequest, saved: SavedFileSummary[], sessionId: string): void => {
        // 入史编排后 fire-and-forget（R5）：写回完成事件经 TRANSFER_CHANGED 入 hub
        // 触发快照 refresh+应用内通知卡消费；异常吞不阻断接收链。落定（成功/失败/跳过）
        // 报计数闸（域隔离：剪贴板域逻辑不动，报告归引擎编排）。
        const coordinator: ClipboardSyncCoordinator | null = this.clipboardCoordinator;
        if (coordinator === null) {
          this.reportSinkSettled(sessionId, 'clipboard');
          return;
        }
        coordinator.handleIncoming(request, saved, this.settingsValue, (payload: string): void => {
          this.parts.hub.emit(EventKind.TRANSFER_CHANGED, payload);
        }).then((): void => {
          this.reportSinkSettled(sessionId, 'clipboard');
        }).catch((): void => {
          // 写回编排异常静默兜底（handleIncoming 内部已容错，双保险）
          this.reportSinkSettled(sessionId, 'clipboard');
        });
      },
      gallerySettings: (): GallerySessionSnapshot => {
        const snapshot: GallerySessionSnapshot = {
          autoSave: this.settingsValue.galleryAutoSave ?? true,
          keepDownloadCopy: this.settingsValue.galleryKeepDownloadCopy ?? true
        };
        return snapshot;
      },
      onSessionTerminal: (sessionId: string): void => {
        this.retireIncomingSession(sessionId);
      },
      gallerySink: (request: IncomingRequest, saved: SavedFileSummary[], sessionId: string,
        snapshot: GallerySessionSnapshot | null): void => {
        // clipboardSink 同构并列第二 sink（fire-and-forget 异常吞）；落定报计数闸
        this.handleGallerySink(request, saved, sessionId, snapshot).catch((): void => {
          // 图库编排异常静默兜底（handleGallerySink 内部已容错，双保险）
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
    // 停机坪启动序：存档 URI 非空直用（零 picker，探针后切落盘根；探针失败清键
    // 自愈），缺存档挂起待前台（allowPicker=false）——成功/失败均不置 error 态
    await this.ensurePublicDownload(false);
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
      // 备注镜像查询键归一（registry 记录指纹原样形态与归一镜像键互达）
      const note: PeerNote | undefined = this.notesMirror.get(normalizeKey(record.info.fingerprint));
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

  /**
   * 接收会话终态直发退役（onSessionTerminal 钩消费，退役脱离 refresh 驱动）：
   * 摘引擎会话索引+释放协调器终态条目+退役通知，与 activeViews 投影扫描同收尾
   * 语义（R5 时序锚已由调用方保证——入史镜像同步后即调）；未知会话幂等跳过，
   * 投影扫描迟到再遇恒空转。
   */
  private retireIncomingSession(sessionId: string): void {
    if (!this.incomingSessions.has(sessionId)) {
      return;
    }
    this.incomingSessions.delete(sessionId);
    const receiver: ReceiveCoordinator | null = this.receiveCoordinator;
    if (receiver !== null) {
      receiver.releaseSession(sessionId);
    }
    this.notifyRetired(sessionId);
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