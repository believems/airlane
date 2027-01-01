/**
 * 产品总装（ui 装配层）：EngineRuntime 设备件真实工厂组装 + EngineHooks UI 实现 +
 * 通知/实况窗/长时任务/胶囊事件链接线。装配链内序：identity 就绪
 * （IdentityVault+ProductionCertIssuer——NDK OpenSSL 签发；加载失败容错——
 * 网络件启动失败由引擎归 error 态）
 * →三库+AssetPinStore（asset 后端）+sessionPin 实例→NativeOutboundClient（loadPin
 * 临时覆盖优先→持久记忆（N2）/readFileChunk 按活跃会话查询数据源/onUploadProgress
 * 桥接出站协调器——字节层归传输底座）→announcer/server（会话生命周期双钩+决策 sessionId 登记+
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
 * 应用内通知卡路由（I8 钉面）：hubHandler 唯一订阅器前缀分发 clipboard:written:/
 * web:visitor:——前台走 noticeQueue（InAppNoticeCard 单卡 4.6s 消隐），后台走
 * NotifyGateway 既有公开面系统通知（零新增通知入口）；剪贴板写回完成态按落盘
 * 路径簿记供 S07 透传（clipboardWritebackOfPath）。
 * 实况窗/长时任务/结果通知/常驻通知/服务卡片由快照事件链驱动（与 SbCapsule 同源）：
 * 首个会话入窗起 DATA_TRANSFER/全终态止；终态离开活跃表→noticeScenario 判定
 * 后台结果通知（前台页面本体呈现）；卡片 FormCardData 组装去重→持久+同进程推送，
 * 常驻通知在线数+最近摘要完整形态。前后台桥由 EntryAbility 供给。
 * PIN 值全程不入日志/事件/UI 状态（Constraint 3）——临时面与持久面之外无落点。
 *
 * 外观面（设备 API 边界）：系统深浅经 EntryAbility 注入 onSystemColorModeUpdate
 * （幂等赋值 systemDark）；applyAppearance 为外观档应用唯一入口——快照 appearance
 * 经 setColorMode 强制系统资源层（system 档 NOT_SET 恢复跟随+重读校准），
 * lastAppliedAppearance 幂等 gate 保证非档位快照刷新零重复调用；调用点仅
 * bootstrap/onSnapshot 两处（设置切换档经 config:settings→快照链同口覆盖）。
 * 沉浸式系统栏文字色单 owner＝AppHost：主窗口经 bindMainWindow 首帧装配注入，
 * effectiveColorMode 变化经 syncSystemBarAppearance 幂等驱动
 * setWindowSystemBarProperties（状态栏文字+导航指示条同取 textPrimary 双值）；
 * EntryAbility 只做首帧装配（layoutFullScreen+系统栏透明底）不持色彩决策。
 *
 * 发现 RX 事件 seam：组播 announce 入表成功（onDiscovered，仅
 * accepted=true）与 register 指纹闸过闸（onRegisterReceived，仅 info 非 null）
 * 两路经 hub.emit(PEERS_CHANGED) 抬 sequence——发现呈现不待 10s 心跳，
 * stale 守卫过闸收尾重投影可见；仅事件发射接线，零触 TLS/mTLS 互信逻辑。
 */
import { common, ConfigurationConstant } from '@kit.AbilityKit';
import { deviceInfo } from '@kit.BasicServicesKit';
import { window } from '@kit.ArkUI';
import { hilog } from '@kit.PerformanceAnalysisKit';
import { relationalStore, preferences } from '@kit.ArkData';
import { fileIo as fs, fileUri } from '@kit.CoreFileKit';
import { EngineRuntime, EngineParts, EngineHooks, DecisionResolver } from '../runtime/EngineRuntime';
import { AppSnapshot, TransferView, SettingsSnapshot } from '../runtime/Snapshot';
import { OutboundCoordinator, SessionPinSlot, PinPromptOutcome } from '../runtime/OutboundCoordinator';
import { ReceiveCoordinator, rejectBubbleEligible } from '../runtime/ReceiveCoordinator';
import { IncomingTransferHandler, IncomingRequest, AuthorizationResult,
  SavedFileSummary } from '../policy/IncomingTransferHandler';
import { OutboundExecutor, OutboundSpec, OutboundResult } from '../core/transfer/OutboundQueue';
import { ChunkReadFs, readChunkAt } from '../core/transfer/ChunkRead';
import { PeerRegistry } from '../core/discovery/PeerRegistry';
import { EventHub, EngineEvent, EventKind, acceptsEvent } from '../core/session/EventHub';
import { bytesToHex } from '../core/identity/Fingerprint';
import { WebShareFileView } from '../runtime/WebShareLogic';
import { WebShareServer, WebShareDeps, WebShareSettleOutcome } from '../netstack/WebShareServer';
import { clipboardWritebackPlan, ClipboardWritebackPlan } from '../runtime/ClipboardSync';
import { ClipboardPort } from '../netstack/ClipboardPort';
import { ScreenshotWatcher, ScreenshotHit } from '../netstack/ScreenshotWatcher';
import { RevealGateway } from '../netstack/RevealGateway';
import { PublicDownloadGateway } from '../netstack/PublicDownloadGateway';
import { GallerySaveGateway } from '../netstack/GallerySaveGateway';
import { decodeUtf8 } from '../core/Text';
import { DeviceInfo, makeOwnDeviceInfo, deviceInfoToJson, TRANSFER_PORT } from '../core/discovery/DeviceInfo';
import { HistoryEntryRecord } from '../core/history/HistoryPrune';
import { INCOMING_DECISION_TIMEOUT_SECS } from '../core/session/RetrySpec';
import { IdentityVault } from '../netstack/IdentityVault';
import { ProductionCertIssuer } from '../netstack/ProductionCertIssuer';
import { CertSignerFFI } from '../netstack/CertSignerFFI';
import { MulticastAnnouncer } from '../netstack/MulticastAnnouncer';
import { NativeServerGlue } from '../netstack/NativeServerGlue';
import { NativeOutboundClient } from '../netstack/NativeOutboundClient';
import { TransportBridgeFFI } from '../netstack/TransportBridgeFFI';
import { SETTINGS_STORE_NAME } from '../store/SettingsStore';
import { ExchangeOutcome } from '../core/transfer/ExchangeOutcome';
import { CryptoDigestSource, fingerprintOfPem } from '../netstack/CertDigest';
import { NotifyGateway, noticeScenario } from '../netstack/NotifyGateway';
import { LiveViewTracker, deviceLiveViewTracker } from '../netstack/LiveViewTracker';
import { BackgroundTaskGuard } from '../netstack/BackgroundTaskGuard';
import { HistoryStore } from '../store/HistoryStore';
import { PeerStore } from '../store/PeerStore';
import { SettingsStore, defaultSettings } from '../store/SettingsStore';
import { FormCardStore, FormCardData, formCardDataOf, FORM_CARD_STORE_NAME } from '../store/FormCardStore';
import FormAbility from '../form/FormAbility';
import { AssetPinStore, assetPinBackend } from '../store/AssetPinStore';
import { CREATE_PEER_TABLE_SQL, CREATE_HISTORY_TABLE_SQL } from '../store/StoreSchema';
import { AppViewModel, ReceiveConfirmOverlay, PeerPinOverlay, RejectBubbleItem, NoticeItem,
  AppearanceSetting, appearanceColorModeOf, shouldApplyAppearance } from './AppModels';
import { NavIntent, WANT_ROUTE_KEY, AIRLANE_SHARE_TEXT, AIRLANE_SHARE_URIS, AIRLANE_CARD_TARGET,
  ConfirmCandidate, ComposePreset, ShareHandoff, matchConfirmCandidate, DoneClipboardInfo } from './viewmodel/NavParams';
import { ReceiveSavedRef } from './viewmodel/ReceiveViewModel';
import { localeString, localeStringFormat } from './theme/LocaleText';
import { tokenColor } from './theme/Token';

const LOG_DOMAIN = 0x0000;
const LOG_TAG = 'AirLane';
const STORE_NAME = 'airlane.db';
// Web 分享页下载列表上限（P2：stagingRoot 现势 mtime 降序前 20）
const WEB_DOWNLOAD_LIST_LIMIT = 20;
// 剪贴板完成态文本预览截断长度（字符）与读取字节上限（限长读避免大文件阻塞）
const CLIPBOARD_PREVIEW_LIMIT = 200;
const CLIPBOARD_PREVIEW_READ_BYTES = 4096;
// 剪贴板完成态按落盘终路径簿记上限（终态退役后仍供 S07 重读，有界防增长）
const CLIPBOARD_DONE_LIMIT = 32;

/** 剪贴板写回待决项（onCompleted 入史前同步登记 plan，写回事件按 kind FIFO 匹配落盘路径）。 */
interface PendingClipboardWriteback {
  kind: 'text' | 'image';
  path: string;
}

/** 接收确认挂起项（resolve 唯一出口；timerId=60s UI 收尾兜底计时器）。 */
interface PendingConfirm {
  request: IncomingRequest;
  sessionId: string;
  resolve: (accepted: boolean) => void;
  timerId: number;
}

/** 对端 PIN 挂起项（FIFO——单槽覆盖层排队呈现；timerId=60s 自清兜底计时器）。 */
interface PendingPin {
  targetAlias: string;
  targetFingerprint: string;
  resolve: (outcome: PinPromptOutcome | null) => void;
  timerId: number;
}

/** PIN 弹窗挂起超时（pendingConfirm 60s 先例同值）：超时 resolve(null) 放弃发送。 */
const PENDING_PIN_TIMEOUT_MS = 60000;

/** Web 分享下载列表扫描中间项（name/size/mtime，mtime 降序排序用）。 */
interface WebShareScanEntry {
  name: string;
  size: number;
  mtime: number;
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
 * 出站执行器桥（OutboundExecutor 类实现）：委托出站客户端
 * （NativeOutboundClient），入窗/离窗
 * 登记活跃会话集（读源与路径归一按会话查询 fileSources 数据源的检索范围）。
 */
class OutboundExecutorBridge implements OutboundExecutor {
  private executorOf: () => OutboundExecutor | null;
  private onEnter: (sessionId: string) => void;
  private onLeave: (sessionId: string) => void;

  constructor(executorOf: () => OutboundExecutor | null, onEnter: (sessionId: string) => void,
    onLeave: (sessionId: string) => void) {
    this.executorOf = executorOf;
    this.onEnter = onEnter;
    this.onLeave = onLeave;
  }

  async start(spec: OutboundSpec, sessionId: string): Promise<OutboundResult> {
    this.onEnter(sessionId);
    try {
      const executor: OutboundExecutor | null = this.executorOf();
      if (executor === null) {
        const unavailable: OutboundResult = { sessionId: sessionId, success: false, failureCode: 'connection_lost' };
        return unavailable;
      }
      return await executor.start(spec, sessionId);
    } finally {
      this.onLeave(sessionId);
    }
  }

  cancelInFlight(sessionId: string): Promise<void> {
    const executor: OutboundExecutor | null = this.executorOf();
    return executor !== null ? executor.cancelInFlight(sessionId) : Promise.resolve();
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

/**
 * 沙箱文本预览同步读取（剪贴板完成态文本预览源；限长读避免大文件阻塞 UI）：
 * 同步段完成——写回事件处理内即填预览，先于快照 refresh，DonePage 重读无竞态。
 * UTF-8 解码单源 core/Text；异常回退空串（预览缺失不阻断完成态呈现）。
 */
function readTextPreviewSync(path: string, limitBytes: number): string {
  try {
    const file: fs.File = fs.openSync(path, fs.OpenMode.READ_ONLY);
    try {
      const stat: fs.Stat = fs.statSync(path);
      const length: number = Math.min(stat.size, limitBytes);
      const buffer: ArrayBuffer = new ArrayBuffer(length);
      fs.readSync(file.fd, buffer);
      return decodeUtf8(new Uint8Array(buffer));
    } finally {
      fs.closeSync(file);
    }
  } catch (err) {
    return '';
  }
}

/** 沙箱文本文件读取（剪贴板文本写回内容源；UTF-8 解码单源 core/Text）。 */
function readTextFileFs(path: string): Promise<string> {
  try {
    const file: fs.File = fs.openSync(path, fs.OpenMode.READ_ONLY);
    let buffer: ArrayBuffer;
    try {
      const stat: fs.Stat = fs.statSync(path);
      buffer = new ArrayBuffer(stat.size);
      fs.readSync(file.fd, buffer);
    } finally {
      fs.closeSync(file);
    }
    return Promise.resolve(decodeUtf8(new Uint8Array(buffer)));
  } catch (err) {
    return Promise.reject(err as Error);
  }
}

/** 出站数据源读块文件面（fileIo 实现；编排单源 core/transfer/ChunkRead）。 */
class FileIoChunkReadFs implements ChunkReadFs {
  openRead(path: string): number {
    return fs.openSync(path, fs.OpenMode.READ_ONLY).fd;
  }

  readAt(handle: number, buffer: ArrayBuffer, offset: number, length: number): number {
    return fs.readSync(handle, buffer, { offset: offset, length: length });
  }

  close(handle: number): void {
    fs.closeSync(handle);
  }
}

const chunkReadFs: ChunkReadFs = new FileIoChunkReadFs();

/** 出站数据源读块（fs 按偏移读；短读守卫归 ChunkRead.readChunkAt）。 */
function readChunkFs(uri: string, offset: number, length: number): Promise<ArrayBuffer> {
  try {
    return Promise.resolve(readChunkAt(chunkReadFs, uri, offset, length));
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
  private nativeServer: NativeServerGlue = new NativeServerGlue();
  private webShare: WebShareServer | null = null;
  private clipboardPort: ClipboardPort | null = null;
  private screenshotWatcher: ScreenshotWatcher | null = null;
  private revealGateway: RevealGateway | null = null;
  private publicDownloadGateway: PublicDownloadGateway | null = null;
  private gallerySaveGateway: GallerySaveGateway | null = null;
  private stagingRoot: string = '';
  private sessionEstablished: ((sessionId: string, request: IncomingRequest) => void) | null = null;
  private announcer: MulticastAnnouncer;
  private nativeOutbound: NativeOutboundClient | null = null;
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
  private pendingClipboard: PendingClipboardWriteback[] = [];
  private clipboardDoneByPath: Map<string, DoneClipboardInfo> = new Map();
  private activeOutbound: Set<string> = new Set();
  private activeInfos: Map<string, ActiveSessionInfo> = new Map();
  private trackedSessionId: string = '';
  private prevActiveCount: number = 0;
  private prevOnlineCount: number = -1;
  private prevRecentSummary: string = '';
  private formCardStore: FormCardStore | null = null;
  private lastFormCard: FormCardData | null = null;
  private pinAttempts: Map<string, number> = new Map();
  private readyHandlers: (() => void)[] = [];
  private readyValue: boolean = false;
  private bootstrapped: boolean = false;
  private hubHandler: (event: EngineEvent) => void;
  /** 主窗口句柄（EntryAbility 首帧装配注入——系统栏文字色单 owner 驱动面）。 */
  private mainWindow: window.Window | null = null;
  /** 上次已应用系统栏文字色（幂等记忆值：色值不变零 setWindowSystemBarProperties 重调）。 */
  private lastSystemBarContent: string = '';

  constructor(context: common.UIAbilityContext) {
    this.context = context;
    this.identityVault = new IdentityVault(new ProductionCertIssuer(
      new CertSignerFFI(),
      (): string => this.currentAlias(),      // P10：CN=首签发时设备别名
      fingerprintOfPem));                     // CertDigest 设备指纹单源
    this.pinStore = new AssetPinStore(assetPinBackend());
    this.notify = new NotifyGateway(context, (line: string): void => {
      this.log(line);
    });
    this.liveView = deviceLiveViewTracker(context, (line: string): void => {
      this.log(line);
    });
    this.bgGuard = new BackgroundTaskGuard((line: string): void => {
      this.log(line);
    });
    this.announcer = new MulticastAnnouncer(
      (address: string, port: number, own: DeviceInfo, expectedFingerprint: string): Promise<void> => {
        return this.registerToPeer(address, port, own, expectedFingerprint);
      },
      (line: string): void => {
        this.log(line);
      },
      (peer: DeviceInfo, address: string): void => {
        // 发现 RX 事件 seam（仅 accepted=true 到达——loopback 自滤在上游闸）：
        // 抬 sequence 驱动快照 refresh，发现呈现不待 10s 心跳
        this.hub.emit(EventKind.PEERS_CHANGED, `peer:${peer.fingerprint}:discovered`);
      });
    // I8 钉面：引擎事件分发唯一订阅器（零第二订阅源）——序号消费沿 acceptsEvent
    // 既有闸（引擎级序号单源不破），前缀分发 reject:/clipboard:written:/web:visitor:。
    this.hubHandler = (event: EngineEvent): void => {
      if (!acceptsEvent(this.lastEventSequence, event)) {
        return;
      }
      this.lastEventSequence = event.sequence;
      const payload: string = event.payload;
      if (payload.startsWith('reject:')) {
        this.handleRejectEvent(payload.substring('reject:'.length));
      } else if (payload.startsWith('clipboard:written:')) {
        this.handleClipboardWritten(payload.substring('clipboard:written:'.length));
      } else if (payload.startsWith('web:visitor:')) {
        this.handleWebVisitorUploaded(payload);
      } else if (payload === 'downloaddir:fallback') {
        this.model.enqueueToast(localeString(this.context, $r('app.string.downloaddir_fallback_toast')));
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

  /** 前后台桥（EntryAbility 供给）：回前台恢复挂起覆盖层与实况窗启动＋停机坪确保编排（存档 URI 非空直用/缺存档前台静默取目录+沙箱存量迁移，容错异步不阻塞桥）。 */
  setForeground(foreground: boolean): void {
    this.foregroundValue = foreground;
    const engine: EngineRuntime | null = this.engine;
    if (engine !== null) {
      engine.setForeground(foreground);
    }
    if (foreground) {
      this.pumpOverlay();
      const snapshot: AppSnapshot | null = this.model.snapshot;
      if (snapshot !== null) {
        this.driveLiveView(snapshot);
      }
      if (engine !== null) {
        // 停机坪确保编排（沙箱存量迁移）落定后串接待存清单补存（迁移先行，
        // 补存源路径取行现势 sourcePath 自动跟随迁移改写）；ensure 异常亦补存（自愈）
        engine.ensurePublicDownload(true).catch((): void => {
          // 停机坪编排异常容错（沙箱兜底在编排内承载，不置引擎 error）
        }).then((): void => {
          engine.consumeGalleryPending().catch((): void => {
            // 补存编排异常容错（pending 保留下一前台再试）
          });
        });
      }
    }
  }

  /** 停机坪公共真实路径查询透传（S07 落地徽章公共域判定数据源；引擎未就绪 ''=沙箱域）。 */
  publicDownloadRoot(): string {
    const engine: EngineRuntime | null = this.engine;
    return engine !== null ? engine.publicDownloadRoot() : '';
  }

  /** 上次已应用外观档（幂等 gate 记忆值：档位不变零 setColorMode 重调）。 */
  private lastAppliedAppearance: AppearanceSetting | null = null;

  /** 系统深浅更新（EntryAbility 启动注入/onConfigurationUpdate 转发；原值直传幂等，
   *  非 DARK 值含 undefined/NOT_SET 一律按浅色——默认浅色语义）。 */
  onSystemColorModeUpdate(colorMode: ConfigurationConstant.ColorMode | undefined): void {
    this.calibrateSystemDark(colorMode === ConfigurationConstant.ColorMode.COLOR_MODE_DARK);
    this.applyAppearance();
    this.syncSystemBarAppearance();
  }

  /**
   * 主窗口绑定（EntryAbility 首帧装配注入）：沉浸式布局下系统栏文字色
   * 单 owner 归 AppHost——effectiveColorMode（appearance 档+systemDark）
   * 变化经此驱动面同步，EntryAbility 只做首帧装配不持色彩决策。
   */
  bindMainWindow(win: window.Window): void {
    this.mainWindow = win;
    this.syncSystemBarAppearance();
  }

  /**
   * 系统栏文字色同步（幂等：色值不变零重调）：状态栏文字与导航指示条
   * 同取 textPrimary 双值（浅色深字/深色浅字），沉浸透明底下对比度随
   * 应用生效色彩模式；窗口未绑定 no-op（首帧装配前调用安全）。
   */
  private syncSystemBarAppearance(): void {
    const win: window.Window | null = this.mainWindow;
    if (win === null) {
      return;
    }
    const content: string = tokenColor('textPrimary', this.model.effectiveColorMode());
    if (content === this.lastSystemBarContent) {
      return;
    }
    this.lastSystemBarContent = content;
    const properties: window.SystemBarProperties = {
      statusBarContentColor: content,
      navigationBarContentColor: content
    };
    win.setWindowSystemBarProperties(properties).catch((err: Error): void => {
      this.log(`系统栏文字色设置失败: ${err.message}`);
    });
  }

  /** systemDark 校准（仅赋值零回调——applyAppearance 的 system 档复用，结构上无递归）。 */
  private calibrateSystemDark(dark: boolean): void {
    if (this.model.systemDark !== dark) {
      this.model.systemDark = dark;
    }
  }

  /**
   * 外观档应用唯一入口（幂等）：Token 层经快照 appearance→effectiveColorMode
   * 自动生效；系统资源层经 setColorMode 强制（system 档恢复跟随+订阅）。
   */
  applyAppearance(): void {
    const snapshot: AppSnapshot | null = this.model.snapshot;
    const appearance: AppearanceSetting = snapshot !== null ?
      (snapshot.settings.appearance ?? 'system') : 'system';
    if (!shouldApplyAppearance(this.lastAppliedAppearance, appearance)) {
      return;
    }
    this.lastAppliedAppearance = appearance;
    const mode: ConfigurationConstant.ColorMode = appearanceColorModeOf(appearance);
    this.context.getApplicationContext().setColorMode(mode);
    if (appearance === 'system') {
      // 恢复跟随后主动校准 systemDark（固定档期间订阅被系统阻断，值可能陈旧）
      this.calibrateSystemDark(this.context.config.colorMode ===
        ConfigurationConstant.ColorMode.COLOR_MODE_DARK);
    }
  }

  /**
   * Want 回链分发（通知/实况窗/卡片点击/系统分享回链）：decision 参数=通知
   * 动作钮决策（sessionId 精确优先匹配挂起确认卡，指纹仅回退——同设备并发
   * 多 Ask 不串）；route session/receive/history/home→导航意图 S05/S06/S02/S01
   * 页签根；compose→S04 发送选择流预置（卡片速发 airlaneCardTarget 单目标/
   * 分享载荷键与 ShareReceiveAbility 写入同源）。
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
    // 自检台断点注入回链（开发验证：bp 参数覆写 Index 生效断点，emulator 三态走查）
    if (route === 'breakpoint') {
      this.model.debugBreakpoint = this.stringParam(parameters, 'bp');
      return;
    }
    if (route === 'compose') {
      // 卡片速发（airlaneCardTarget 目标指纹）优先：单目标预置 share=null；
      // 否则系统分享回链载荷预置（targets 空，share 文本/URI）
      const cardTarget: string = this.stringParam(parameters, AIRLANE_CARD_TARGET);
      let preset: ComposePreset;
      if (cardTarget !== '') {
        preset = { targets: [cardTarget], share: null };
      } else {
        const share: ShareHandoff = {
          text: this.stringParam(parameters, AIRLANE_SHARE_TEXT),
          uris: this.stringArrayParam(parameters, AIRLANE_SHARE_URIS)
        };
        preset = { targets: [], share: share };
      }
      const intent: NavIntent = { route: 'compose', sessionId: '', compose: preset };
      this.model.requestNavigation(intent);
      return;
    }
    if (route === 'session' || route === 'receive' || route === 'history' || route === 'home') {
      const intent: NavIntent = { route: route, sessionId: sessionId };
      this.model.requestNavigation(intent);
    }
  }

  /** want.parameters 字符串数组项提取（非数组/非串项过滤——分享 URI 列表消费）。 */
  private stringArrayParam(parameters: Record<string, Object>, key: string): string[] {
    const value: Object | undefined = parameters[key];
    const uris: string[] = [];
    if (Array.isArray(value)) {
      const items: Object[] = value as Object[];
      for (const item of items) {
        if (typeof item === 'string') {
          uris.push(item as string);
        }
      }
    } else if (typeof value === 'string') {
      uris.push(value as string);
    }
    return uris;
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
    this.formCardStore = new FormCardStore(await this.openFormCardPreferences());
    // 出站客户端（传输底座 exchange 三档：fd 直读主档＋桥喂兜底），编排层零感知
    this.nativeOutbound = new NativeOutboundClient({
      bridge: new TransportBridgeFFI(),
      identity: this.identityVault,
      ownInfo: (): DeviceInfo => makeOwnDeviceInfo(this.identityVault.fingerprintHex,
        deviceInfo.productModel, false, this.currentAlias(), TRANSFER_PORT),
      loadPin: (fingerprint: string): string | null => {
        // N2 本次 PIN 临时覆盖优先→持久记忆（出站 PIN 取值唯一口）
        const temp: string | null = this.sessionPin.resolve(fingerprint);
        return temp !== null ? temp : this.pinStore.load(fingerprint);
      },
      resolveSource: (fileId: string): string | null => this.resolveSourcePath(fileId),
      readFileChunk: (fileId: string, offset: number, length: number): Promise<ArrayBuffer> => {
        return this.readChunk(fileId, offset, length);
      },
      log: (line: string): void => {
        this.log(line);
      },
      onUploadProgress: (sessionId: string, fileId: string, percent: number): void => {
        const coordinator: OutboundCoordinator | null = this.engine !== null ?
          this.engine.outboundHandler() : null;
        if (coordinator !== null) {
          coordinator.onUploadProgress(sessionId, fileId, percent);
        }
      }
    });
    const executor: OutboundExecutor = new OutboundExecutorBridge(
      (): OutboundExecutor | null => this.nativeOutbound,
      (sessionId: string): void => {
        this.activeOutbound.add(sessionId);
      },
      (sessionId: string): void => {
        this.activeOutbound.delete(sessionId);
      });
    this.webShare = new WebShareServer(this.makeWebShareDeps());
    this.clipboardPort = new ClipboardPort((line: string): void => {
      this.log(line);
    });
    // 截图监视设置闭包读引擎现势（排除规则表变化即时生效，无需重启订阅）
    this.screenshotWatcher = new ScreenshotWatcher(this.context,
      (): SettingsSnapshot => {
        const engine: EngineRuntime | null = this.engine;
        return engine !== null ? engine.settings() : defaultSettings();
      },
      null,
      (line: string): void => {
        this.log(line);
      });
    this.revealGateway = new RevealGateway(this.context, (line: string): void => {
      this.log(line);
    });
    this.publicDownloadGateway = new PublicDownloadGateway(this.context, (line: string): void => {
      this.log(line);
    });
    this.gallerySaveGateway = new GallerySaveGateway(this.context, (line: string): void => {
      this.log(line);
    });
    const parts: EngineParts = {
      identity: this.identityVault,
      announcerStart: (): Promise<void> => {
        return this.announcer.start(this.identityVault, this.registry, deviceInfo.productModel,
          (fingerprint: string, model: string, announce: boolean): string => {
            return deviceInfoToJson(makeOwnDeviceInfo(fingerprint, model, announce, this.currentAlias(), TRANSFER_PORT));
          });
      },
      announceBurst: (): Promise<void> => {
        return this.announcer.announceBurst();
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
      sessionPin: this.sessionPin,
      clipboard: this.clipboardPort,
      screenshot: this.screenshotWatcher,
      webShare: this.webShare,
      reveal: this.revealGateway,
      publicDir: this.publicDownloadGateway,
      gallery: this.gallerySaveGateway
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
    this.stagingRoot = `${this.context.filesDir}/Download/AirLane`;
    engine.setStagingRoot(this.stagingRoot);
    engine.setRegisterProbe((address: string, port: number, own: DeviceInfo,
      expectedFingerprint: string): Promise<ExchangeOutcome> => {
      return this.registerViaOutbound(address, port, own, expectedFingerprint);
    });
    // 剪贴板文本内容读取源注入（收向写回编排消费；沙箱落盘文件 UTF-8 读取）
    engine.setClipboardTextReader((path: string): Promise<string> => {
      return readTextFileFs(path);
    });
    // 截图 hit→自动发送链 / skip→排除入史链（引擎动作面单源编排）
    this.screenshotWatcher.setHitListener((hit: ScreenshotHit): void => {
      const current: EngineRuntime | null = this.engine;
      if (current !== null) {
        current.sendScreenshot(hit);
      }
    });
    this.screenshotWatcher.setSkipListener((hit: ScreenshotHit, pattern: string): void => {
      this.log(`截图命中排除规则 ${pattern}: ${hit.displayName}`);
      const current: EngineRuntime | null = this.engine;
      if (current !== null) {
        current.recordScreenshotExcluded(hit);
      }
    });
    // onUpdate 仅承载抑制记账（M4 职责钉面）：抑制窗内吞自身写回迟到回调；
    // 外部更新零读取零动作（D1 甲——读取仅经用户可见粘贴导入交互）
    this.clipboardPort.onUpdate((): void => {
      const current: EngineRuntime | null = this.engine;
      if (current !== null && current.clipboardSuppressionActive()) {
        this.log('剪贴板 update 回调命中抑制门（自身写回，吞掉）');
        return;
      }
      this.log('外部剪贴板更新（粘贴导入可读取）');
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
    // 停机坪启动补 ensure（冷启动 onForeground 先于装配就绪时前台桥扑空——
    // 装配尾部补跑一次前台口径编排：缺存档静默取目录+沙箱存量迁移；已激活
    // 幂等复探零重入）
    engine.ensurePublicDownload(true).catch((): void => {
      // 编排异常容错（沙箱兜底在编排内承载）
    });
    const bootSnapshot: AppSnapshot = engine.getSnapshot();
    this.model.applySnapshot(bootSnapshot);
    this.applyAppearance();
    this.syncSystemBarAppearance();
    this.readyValue = true;
    this.driveFormCard(bootSnapshot);
    this.notify.publishPersistent(this.onlineCountOf(bootSnapshot), this.recentSummaryOf());
    this.notify.ensurePermission().then((enabled: boolean): void => {
      if (enabled) {
        // 授权落定后常驻通知补发（授权前发布被系统拒的补偿）
        this.notify.publishPersistent(this.onlineCountOf(engine.getSnapshot()), this.recentSummaryOf());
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

  /** 运行收尾：引擎停+传输底座停止（native 路）+长时任务释放+实况窗收尾+常驻通知撤销+挂起计时器清除。 */
  dispose(): void {
    this.mainWindow = null;
    const engine: EngineRuntime | null = this.engine;
    if (engine !== null) {
      engine.stop();
    }
    this.nativeServer.stop();
    const webShare: WebShareServer | null = this.webShare;
    if (webShare !== null && webShare.isRunning()) {
      webShare.stop().catch((err: Error): void => {
        this.log(`Web 分享停止失败: ${err.message}`);
      });
    }
    const watcher: ScreenshotWatcher | null = this.screenshotWatcher;
    if (watcher !== null && watcher.isRunning()) {
      watcher.stop();
    }
    const clipboard: ClipboardPort | null = this.clipboardPort;
    if (clipboard !== null) {
      clipboard.offUpdate();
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
    // 会话登记钩持有（Web establish 桥与 TLS 通道同登记点消费）
    this.sessionEstablished = established;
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
        // 剪贴板写回待决登记（入史前同步算 plan——写回事件按 kind 匹配落盘路径，
        // 供 S07 完成态透传；判定单源 clipboardWritebackPlan 与收向编排同函数）
        const request: IncomingRequest | undefined = this.incomingRequests.get(sessionId);
        const engine: EngineRuntime | null = this.engine;
        if (request !== undefined && engine !== null) {
          const plan: ClipboardWritebackPlan | null =
            clipboardWritebackPlan(request, saved, engine.settings());
          if (plan !== null) {
            const pending: PendingClipboardWriteback = { kind: plan.kind, path: plan.path };
            this.pendingClipboard.push(pending);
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
      // TLS 接受→S06 导航意图（登记后发出——接受沿早发与 establish 续延竞态，
      // S06 捕获空持有器致 S07 徽章/重命名说明失据；本钩仅 TLS 通道可达，
      // Web 通道 establish 走 sessionEstablished 直钩不经此）
      const intent: NavIntent = { route: 'receive', sessionId: sessionId };
      this.model.requestNavigation(intent);
    };
    const ownPayload: (fingerprint: string, model: string, announce: boolean) => string =
      (fingerprint: string, model: string, announce: boolean): string => {
        return deviceInfoToJson(makeOwnDeviceInfo(fingerprint, model, announce, this.currentAlias(), TRANSFER_PORT));
      };
    const onRegisterReceived: (info: DeviceInfo, remoteAddress: string) => void =
      (info: DeviceInfo, _remoteAddress: string): void => {
        // register RX 事件 seam（仅指纹闸过闸+upsert 同点到达——闸拒/解析拒
        // 不发射）：抬 sequence 驱动快照 refresh；零触 TLS/mTLS 互信逻辑
        this.hub.emit(EventKind.PEERS_CHANGED, `peer:${info.fingerprint}:register`);
      };
    await this.nativeServer.start(this.identityVault, handler, this.registry,
      (submittedPin: string | null): boolean => engine.pinGate(submittedPin),
      deviceInfo.productModel, ownPayload,
      (line: string): void => {
        this.log(line);
      },
      bridgedResolver, bridgedEstablished, declined, onRegisterReceived,
      (errorText: string): void => {
        // acceptor 致命判死进引擎 error 态（S01 引擎错误行呈现，可走重启路径
        // ——不只进日志）
        engine.markRuntimeError(`传输服务异常停止：${errorText}`);
      });
  }

  /**
   * Web 分享依赖注入面（C2-C4 桥装配）：authorize 两步闭包——decisionSessions
   * 自登记（C4，后台通知按钮 matchConfirmCandidate 匹配 Web 会话）+engine.webAuthorize
   * （C2 门卫四档评估先行），与 TLS bridgedResolver 同形态同位置；establish/progress/
   * declined 三钩接 beginSession/onProgress/recordDeclined（C3）；settle 按 kind 分流
   * onCompleted/onFailed；onEvent 经 hub TRANSFER_CHANGED（web:visitor 文法）。
   */
  private makeWebShareDeps(): WebShareDeps {
    const deps: WebShareDeps = {
      settings: (): SettingsSnapshot => {
        const engine: EngineRuntime | null = this.engine;
        return engine !== null ? engine.getSnapshot().settings : defaultSettings();
      },
      recentFiles: (): WebShareFileView[] => {
        return this.scanWebShareFiles();
      },
      authorize: (sessionId: string, request: IncomingRequest): Promise<AuthorizationResult | null> => {
        this.decisionSessions.set(request, sessionId);
        const engine: EngineRuntime | null = this.engine;
        if (engine === null) {
          return Promise.resolve(null);
        }
        return engine.webAuthorize(sessionId, request);
      },
      establish: (sessionId: string, request: IncomingRequest): void => {
        // 引擎会话登记钩（incomingSessions 索引+coordinator.beginSession——与 TLS 通道同登记点）
        const hook: ((sessionId: string, request: IncomingRequest) => void) | null = this.sessionEstablished;
        if (hook !== null) {
          hook(sessionId, request);
          return;
        }
        const coordinator: ReceiveCoordinator | null = this.receiveCoordinatorOf();
        if (coordinator !== null) {
          coordinator.beginSession(sessionId, request);
        }
      },
      progress: (sessionId: string, fileId: string, percent: number): void => {
        const coordinator: ReceiveCoordinator | null = this.receiveCoordinatorOf();
        if (coordinator !== null) {
          coordinator.onProgress(sessionId, fileId, percent);
        }
      },
      declined: (request: IncomingRequest, reason: string): void => {
        const coordinator: ReceiveCoordinator | null = this.receiveCoordinatorOf();
        if (coordinator !== null) {
          coordinator.recordDeclined(request, reason);
        }
      },
      stagingPath: (request: IncomingRequest, fileId: string): string => {
        const coordinator: ReceiveCoordinator | null = this.receiveCoordinatorOf();
        return coordinator !== null ? coordinator.stagingPath(request, fileId) : this.currentStagingRoot();
      },
      settle: (sessionId: string, outcome: WebShareSettleOutcome): void => {
        const coordinator: ReceiveCoordinator | null = this.receiveCoordinatorOf();
        if (coordinator === null) {
          return;
        }
        if (outcome.kind === 'completed') {
          coordinator.onCompleted(sessionId, outcome.saved);
        } else {
          coordinator.onFailed(sessionId, outcome.reason);
        }
      },
      onEvent: (payload: string): void => {
        this.hub.emit(EventKind.TRANSFER_CHANGED, payload);
      },
      sha256Hex: async (bytes: Uint8Array): Promise<string> => {
        return bytesToHex(await new CryptoDigestSource().sha256(bytes));
      },
      clock: (): number => {
        return Date.now();
      },
      log: (line: string): void => {
        this.log(line);
      }
    };
    return deps;
  }

  /** 接收协调器现势查询（引擎就绪前 null——Web 桥容错跳过）。 */
  private receiveCoordinatorOf(): ReceiveCoordinator | null {
    const engine: EngineRuntime | null = this.engine;
    return engine !== null ? engine.receiveHandler() : null;
  }

  /** 落盘根现势（引擎就绪后读引擎——授权目录激活切换同步可见；就绪前装配供给沙箱根）。 */
  private currentStagingRoot(): string {
    const engine: EngineRuntime | null = this.engine;
    return engine !== null ? engine.stagingRoot() : this.stagingRoot;
  }

  /**
   * Web 分享页下载列表数据源（P2）：stagingRoot 现势扫描 mtime 降序前 20 文件
   * （.part 在途残件与目录排除）；扫描异常容错空列表（页面诚实呈现）。
   */
  private scanWebShareFiles(): WebShareFileView[] {
    const views: WebShareFileView[] = [];
    try {
      const root: string = this.currentStagingRoot();
      const names: string[] = fs.listFileSync(root);
      const entries: WebShareScanEntry[] = [];
      for (const name of names) {
        if (name.endsWith('.part')) {
          continue;
        }
        const path: string = `${root}/${name}`;
        const stat: fs.Stat = fs.statSync(path);
        if (stat.isDirectory()) {
          continue;
        }
        const entry: WebShareScanEntry = { name: name, size: stat.size, mtime: stat.mtime };
        entries.push(entry);
      }
      entries.sort((a: WebShareScanEntry, b: WebShareScanEntry): number => b.mtime - a.mtime);
      const top: WebShareScanEntry[] = entries.slice(0, WEB_DOWNLOAD_LIST_LIMIT);
      for (const entry of top) {
        const view: WebShareFileView = { fileId: entry.name, fileName: entry.name, size: entry.size };
        views.push(view);
      }
    } catch (err) {
      this.log(`Web 分享下载列表扫描失败: ${(err as Error).message}`);
    }
    return views;
  }

  /** 组播 register 回应（钉扎期望=announce 自述指纹直传；空值=失配断连 fail-closed）。 */
  private async registerToPeer(address: string, port: number, own: DeviceInfo,
    expectedFp: string): Promise<void> {
    let result: ExchangeOutcome;
    try {
      result = await this.registerViaOutbound(address, port, own, expectedFp);
    } catch (err) {
      // 出站客户端未装配（bootstrap 前）静默容错——同存量 null 客户端语义
      return;
    }
    if (!result.ok) {
      this.log(`回 register 失败 → ${address}:${port}: ${result.errorText}`);
    }
  }

  /** 出站 register 分派（传输底座 exchange 通用方法）。 */
  private async registerViaOutbound(address: string, port: number, own: DeviceInfo,
    expectedFp: string): Promise<ExchangeOutcome> {
    const nativeClient: NativeOutboundClient | null = this.nativeOutbound;
    if (nativeClient === null) {
      return Promise.reject(new Error('outbound_unavailable'));
    }
    return await nativeClient.register(address, port, own, expectedFp);
  }

  /** 出站数据源查询：活跃会话 fileSources 按 fileId 检索（UUID 全局唯一）。 */
  private lookupSourceUri(fileId: string): string | null {
    const coordinator: OutboundCoordinator | null = this.engine !== null ?
      this.engine.outboundHandler() : null;
    if (coordinator !== null) {
      for (const sessionId of this.activeOutbound) {
        const sources: Record<string, string> | null = coordinator.fileSourcesOf(sessionId);
        if (sources !== null) {
          const uri: string | undefined = sources[fileId];
          if (uri !== undefined) {
            return uri;
          }
        }
      }
    }
    return null;
  }

  /**
   * 出站源路径归一（fd 直读主档 BD6）：file:// URI 经 fileUri.FileUri(uri).path
   * 解析真实路径（停机坪网关先例）、沙箱/系统路径直用；可读性探针失败或不可
   * 归一返 null（→桥喂兜底档——媒体库 URI 形态走 ArkTS 读源）。
   */
  private resolveSourcePath(fileId: string): string | null {
    const uri: string | null = this.lookupSourceUri(fileId);
    if (uri === null) {
      return null;
    }
    try {
      const path: string = uri.startsWith('file://') ? new fileUri.FileUri(uri).path : uri;
      if (path === '' || !fs.accessSync(path)) {
        return null;
      }
      return path;
    } catch (err) {
      this.log(`出站源路径归一失败 ${fileId}: ${(err as Error).message}`);
      return null;
    }
  }

  /** 出站数据源读块（桥喂兜底档数据源）。 */
  private readChunk(fileId: string, offset: number, length: number): Promise<ArrayBuffer> {
    const uri: string | null = this.lookupSourceUri(fileId);
    if (uri !== null) {
      return readChunkFs(uri, offset, length);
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
    // C4：Web 确认接受只推进上传（会话数据在 Web 会话簿，接收进度页无对应数据源）
    // ——web 通道 establish 不经 bridgedEstablished，天然零导航；TLS 通道的接收页
    // 导航意图改由 bridgedEstablished 在 savedRefs 登记后发出（恰序：先登记后导航，
    // S06 捕获的落盘摘要持有器必为真值面——接受沿早发会与 establish 续延竞态拿到
    // 空持有器，S07 落盘徽章/冲突重命名说明失据）
    this.pumpOverlay();
  }

  /**
   * PIN 弹窗挂起（EngineHooks.pinPrompt 实现，FIFO 排队；同指纹重试再弹置
   * 错误行）。60s 自清兜底计时器对齐 pendingConfirm 先例（超时 resolve null=
   * 放弃发送，出站编排既有 null 分档承接）。自检台走查经此真实 UI 桥注入
   * 挂起态（值仅经 resolve 流出）。
   */
  promptPin(targetAlias: string, targetFingerprint: string): Promise<PinPromptOutcome | null> {
    return new Promise<PinPromptOutcome | null>(
      (resolve: (value: PinPromptOutcome | null) => void): void => {
        const attempts: number = this.pinAttempts.get(targetFingerprint) ?? 0;
        this.pinAttempts.set(targetFingerprint, attempts + 1);
        const entry: PendingPin = {
          targetAlias: targetAlias,
          targetFingerprint: targetFingerprint,
          resolve: resolve,
          timerId: -1
        };
        entry.timerId = setTimeout((): void => {
          this.settlePin(entry, null, true);
        }, PENDING_PIN_TIMEOUT_MS);
        this.pendingPins.push(entry);
        this.pumpOverlay();
      });
  }

  /** PIN 落定（幂等）：摘挂起项+清计时器+覆盖层收尾+resolve。取消=放弃发送 Toast；超时=超时 Toast。 */
  private settlePin(entry: PendingPin, outcome: PinPromptOutcome | null, timedOut: boolean = false): void {
    const index: number = this.pendingPins.indexOf(entry);
    if (index < 0) {
      return;
    }
    this.pendingPins.splice(index, 1);
    if (entry.timerId >= 0) {
      clearTimeout(entry.timerId);
    }
    const overlay = this.model.overlay;
    if (overlay !== null && overlay.kind === 'peerPin' &&
      overlay.targetFingerprint === entry.targetFingerprint) {
      this.model.dismissOverlay();
    }
    if (timedOut) {
      this.model.enqueueToast(localeString(this.context, $r('app.string.notify_timeout')));
    } else if (outcome === null) {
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

  /**
   * 剪贴板写回完成事件消费（clipboard:written:text|image）：①按 kind FIFO 匹配
   * 待决 plan 落盘路径→记完成态簿记（文本同步限长读预览，先于快照 refresh 无竞态）；
   * ②前台→应用内通知卡（noticeQueue），后台→系统通知（NotifyGateway 既有公开面
   * publishTransferResult 复用，零新增通知入口；notifyComplete 开关分档）。
   * 事件 payload 零内容零键值，副题为类型摘要串（零 PIN 零内容）。
   */
  private handleClipboardWritten(kind: string): void {
    if (kind !== 'text' && kind !== 'image') {
      return;
    }
    let matchedPath: string = '';
    for (const pending of this.pendingClipboard) {
      if (pending.kind === kind) {
        matchedPath = pending.path;
        break;
      }
    }
    if (matchedPath !== '') {
      const index: number = this.pendingClipboard.findIndex(
        (p: PendingClipboardWriteback): boolean => p.path === matchedPath);
      if (index >= 0) {
        this.pendingClipboard.splice(index, 1);
      }
      let previewText: string = '';
      if (kind === 'text') {
        const content: string = readTextPreviewSync(matchedPath, CLIPBOARD_PREVIEW_READ_BYTES);
        previewText = content.length > CLIPBOARD_PREVIEW_LIMIT ?
          `${content.slice(0, CLIPBOARD_PREVIEW_LIMIT)}…` : content;
      }
      const info: DoneClipboardInfo = { kind: kind, previewText: previewText };
      this.clipboardDoneByPath.set(matchedPath, info);
      this.boundClipboardDone();
    }
    const kindLabel: Resource = kind === 'text' ?
      $r('app.string.clipboard_kind_text') : $r('app.string.clipboard_kind_image');
    const body: string = `${localeString(this.context, $r('app.string.clipboard_badge_written'))} · ` +
      localeString(this.context, kindLabel);
    if (this.foregroundValue) {
      const route: NavIntent = { route: 'history', sessionId: '' };
      const item: NoticeItem = { title: $r('app.string.notify_clipboard_title'), body: body, route: route };
      this.model.enqueueNotice(item);
    } else {
      const snapshot: AppSnapshot | null = this.model.snapshot;
      const allowed: boolean = snapshot !== null ? snapshot.settings.notifyComplete : true;
      if (allowed) {
        const wantParams: Record<string, string> = {};
        wantParams[WANT_ROUTE_KEY] = 'history';
        this.notify.publishTransferResult('completed', body, wantParams);
      }
    }
  }

  /**
   * Web 访客上传完成事件消费（web:visitor:<ip>:uploaded:<n>）：前台→应用内通知卡
   * （「Web 分享请求 · 访客 <ip> 上传了 <n> 个文件（经门卫裁决）」A 稿 5.7），
   * 后台→系统通知（publishTransferResult 既有公开面复用，notifyRequest 开关分档）。
   * 令牌本体不入事件，副题零 PIN 零内容。
   */
  private handleWebVisitorUploaded(payload: string): void {
    const segments: string[] = payload.split(':');
    // 文法 web:visitor:<ip>:uploaded:<n>——段数不足/计数非数不呈现
    if (segments.length < 5) {
      return;
    }
    const ip: string = segments[2];
    const count: number = Number.parseInt(segments[4], 10);
    if (ip === '' || Number.isNaN(count)) {
      return;
    }
    const body: string = localeStringFormat(this.context, $r('app.string.notify_web_request_format'), ip, count);
    if (this.foregroundValue) {
      const route: NavIntent = { route: 'history', sessionId: '' };
      const item: NoticeItem = { title: $r('app.string.notify_web_request_title'), body: body, route: route };
      this.model.enqueueNotice(item);
    } else {
      const snapshot: AppSnapshot | null = this.model.snapshot;
      const allowed: boolean = snapshot !== null ? snapshot.settings.notifyRequest : true;
      if (allowed) {
        const wantParams: Record<string, string> = {};
        wantParams[WANT_ROUTE_KEY] = 'history';
        this.notify.publishTransferResult('completed', body, wantParams);
      }
    }
  }

  /**
   * 剪贴板完成态按落盘终路径查询（S07 透传消费）：收向终态构造与 DonePage 快照
   * 重读共用单源（写回异步完成晚于终态路由时，DonePage 经快照变化重读补呈）。
   * 未写回/无记录→null（文件态绿徽章不变）。
   */
  clipboardWritebackOfPath(path: string): DoneClipboardInfo | null {
    if (path === '') {
      return null;
    }
    const info: DoneClipboardInfo | undefined = this.clipboardDoneByPath.get(path);
    return info !== undefined ? info : null;
  }

  /** 完成态簿记有界（插入序最旧先摘，防长跑增长；终态退役后仍供 S07 重读）。 */
  private boundClipboardDone(): void {
    while (this.clipboardDoneByPath.size > CLIPBOARD_DONE_LIMIT) {
      let oldest: string = '';
      this.clipboardDoneByPath.forEach((_info: DoneClipboardInfo, key: string): void => {
        if (oldest === '') {
          oldest = key;
        }
      });
      if (oldest === '') {
        break;
      }
      this.clipboardDoneByPath.delete(oldest);
    }
  }

  /** 快照事件链消费：UI 投影+实况窗/长时任务/结果通知/常驻通知同源驱动。 */
  private onSnapshot(snapshot: AppSnapshot): void {
    this.model.applySnapshot(snapshot);
    this.applyAppearance();
    this.syncSystemBarAppearance();
    this.driveLiveView(snapshot);
    this.driveBackgroundGuard(snapshot);
    this.driveResultNotices(snapshot);
    this.driveFormCard(snapshot);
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

  /** 常驻通知驱动：在线数或最近摘要变化即原地更新（固定 id 重复 publish）。 */
  private drivePersistent(snapshot: AppSnapshot): void {
    const onlineCount: number = this.onlineCountOf(snapshot);
    const recentSummary: string = this.recentSummaryOf();
    if (onlineCount !== this.prevOnlineCount || recentSummary !== this.prevRecentSummary) {
      this.prevOnlineCount = onlineCount;
      this.prevRecentSummary = recentSummary;
      this.notify.publishPersistent(onlineCount, recentSummary);
    }
  }

  /**
   * 服务卡片驱动：快照→FormCardData 组装（formCardDataOf，终态标签随应用偏好
   * 语言）→去重（与上次序列化全等比较，不变不写不推）→FormCardStore.save 持久
   * +同进程 FormAbility.pushToAll 推送（跨进程登记簿空表退化 30 分钟基频，
   * onAddForm 读持久面新值，P4 定档）。
   */
  private driveFormCard(snapshot: AppSnapshot): void {
    const data: FormCardData = formCardDataOf(snapshot, (state: string): string => this.terminalLabel(state));
    const previous: FormCardData | null = this.lastFormCard;
    if (previous !== null && JSON.stringify(previous) === JSON.stringify(data)) {
      return;
    }
    this.lastFormCard = data;
    const store: FormCardStore | null = this.formCardStore;
    if (store !== null) {
      store.save(data).catch((err: Error): void => {
        this.log(`卡片数据持久化失败: ${err.message}`);
      });
    }
    FormAbility.pushToAll(data).then((pushed: number): void => {
      if (pushed > 0) {
        this.log(`服务卡片同进程推送 ${pushed} 张`);
      }
    }).catch((err: Error): void => {
      this.log(`服务卡片推送失败: ${err.message}`);
    });
  }

  /** 终态标签（卡片摘要/常驻通知最近摘要共用，随应用偏好语言；未知态原样）。 */
  private terminalLabel(state: string): string {
    if (state === 'completed') {
      return localeString(this.context, $r('app.string.badge_completed'));
    }
    if (state === 'failed') {
      return localeString(this.context, $r('app.string.badge_failed'));
    }
    if (state === 'cancelled') {
      return localeString(this.context, $r('app.string.badge_cancelled'));
    }
    return state;
  }

  /** 常驻通知最近传输摘要（最新一条，与卡片 recent1 同源）。 */
  private recentSummaryOf(): string {
    return this.lastFormCard !== null ? this.lastFormCard.recent1 : '';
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

  /** 卡片数据库打开（跨进程持久面；失败回退内存形态——卡片读零值空态）。 */
  private async openFormCardPreferences(): Promise<preferences.Preferences | null> {
    try {
      return await preferences.getPreferences(this.context, FORM_CARD_STORE_NAME);
    } catch (err) {
      this.log(`卡片库打开失败（内存形态兜底）: ${(err as Error).message}`);
      return null;
    }
  }

  private log(line: string): void {
    hilog.info(LOG_DOMAIN, LOG_TAG, '%{public}s', line);
  }
}
