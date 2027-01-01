/**
 * PoC 自检台（组播发现 + TLS 双向握手 + 传输引擎 + Web 分享 +
 * 实况窗/长时任务/通知/服务卡片 + 剪贴板/截图验证面）。
 * 属开发验证面：文案不走产品 i18n 键表。
 */
import { common } from '@kit.AbilityKit';
import { deviceInfo } from '@kit.BasicServicesKit';
import { PocLog } from '../poc/PocLog';
import { pocEncodeUtf8 } from '../poc/PocText';
import { DeviceInfo, TRANSFER_PORT, makeOwnDeviceInfo, deviceInfoToJson } from '../core/discovery/DeviceInfo';
import { PeerRecord, PeerRegistry } from '../core/discovery/PeerRegistry';
import { MulticastAnnouncer } from '../netstack/MulticastAnnouncer';
import { PocIdentity } from '../poc/identity/PocIdentity';
import { CryptoDigestSource, fingerprintOfPem } from '../netstack/CertDigest';
import { ExchangeOutcome } from '../core/transfer/ExchangeOutcome';
import { IdentityVault } from '../netstack/IdentityVault';
import { ProductionCertIssuer } from '../netstack/ProductionCertIssuer';
import { CertSignerFFI } from '../netstack/CertSignerFFI';
import { TransportBridgeFFI } from '../netstack/TransportBridgeFFI';
import { TransportEvent, TransportErrnoMatrixEntry, TransportServerConfig } from '../netstack/TransportBridge';
import { PocHttpCompareResult, pocRegisterViaHttpModule } from '../poc/tls/PocHttpCompare';
import { NativeServerGlue } from '../netstack/NativeServerGlue';
import { NativeOutboundClient } from '../netstack/NativeOutboundClient';
import { IncomingTransferHandler, IncomingRequest, AuthorizationResult, AuthorizationDecision,
  AcceptedFile, SavedFileSummary } from '../policy/IncomingTransferHandler';
import { generateToken } from '../core/transfer/ProtocolMessages';
import { WebShareServer, WebShareDeps, WebShareSettleOutcome } from '../netstack/WebShareServer';
import { WEB_SHARE_PORT, WebShareFileView } from '../runtime/WebShareLogic';
import { bytesToHex } from '../core/identity/Fingerprint';
import { TransferMachine, TransferSessionState, TransferEventKind } from '../core/session/TransferMachine';
import { Staging, StagingResult } from '../core/transfer/Staging';
import { DeviceStagingEnv } from '../netstack/DeviceStagingEnv';
import { LiveViewTracker, deviceLiveViewTracker } from '../netstack/LiveViewTracker';
import { BackgroundTaskGuard } from '../netstack/BackgroundTaskGuard';
import { NotifyGateway } from '../netstack/NotifyGateway';
import { WANT_ROUTE_KEY, AIRLANE_SHARE_TEXT, AIRLANE_SHARE_URIS } from '../ui/viewmodel/NavParams';
import { http } from '@kit.NetworkKit';
import FormAbility from '../form/FormAbility';
import { formCardDataOf, FormCardData } from '../store/FormCardStore';
import { ServiceCard2x2 } from '../widget/pages/ServiceCard2x2';
import { ServiceCard2x4 } from '../widget/pages/ServiceCard2x4';
import { HistoryEntryRecord } from '../core/history/HistoryPrune';
import { ClipboardPort } from '../netstack/ClipboardPort';
import { ClipboardTextImport, ClipboardImageImport } from '../runtime/ClipboardSync';
import { isClipboardTextPayload, isClipboardImagePayload } from '../runtime/ClipboardRules';
import { addExcludeRule, removeExcludeRule } from '../runtime/ScreenshotRules';
import { ScreenshotWatcher, ScreenshotHit } from '../netstack/ScreenshotWatcher';
import { RevealFace, RevealOutcome, RevealTarget } from '../netstack/RevealGateway';
import { image } from '@kit.ImageKit';
import { qrMatrixOf, QrMatrix } from '../ui/viewmodel/QrMatrix';
import { ShareOutGateway } from '../netstack/ShareOutGateway';
import { PeerView } from '../runtime/Snapshot';
import { DeviceCard } from '../ui/components/DeviceCard';
import { TransferBadge } from '../ui/components/TransferBadge';
import { ProgressTrack } from '../ui/components/ProgressTrack';
import { makeFileMetadata, FileMetadata } from '../core/transfer/ProtocolMessages';
import { ReceiveConfirmSheet } from '../ui/components/ReceiveConfirmSheet';
import { PeerPinDialog } from '../ui/components/PeerPinDialog';
import { ConfirmDialog } from '../ui/components/ConfirmDialog';
import { RenameSheet } from '../ui/components/RenameSheet';
import { DevicePickerSheet } from '../ui/components/DevicePickerSheet';
import { ToastHost } from '../ui/components/ToastHost';
import { RejectBubble } from '../ui/components/RejectBubble';
import { SbCapsule } from '../ui/components/SbCapsule';
import { AppHost, ReceiveNavParam } from '../ui/AppHost';
import { fileIo as fs, fileUri } from '@kit.CoreFileKit';
import { EngineRuntime, EngineParts, EngineHooks, DecisionResolver } from '../runtime/EngineRuntime';
import { AppSnapshot, SettingsSnapshot, mergeSnapshot } from '../runtime/Snapshot';
import { AppViewModel } from '../ui/AppModels';
import { TokenColorMode, tokenColor } from '../ui/theme/Token';
import { AppDispatch } from '../ui/viewmodel/AppDispatch';
import { DeviceDetailNavParam, ComposeNavParam, BatchNavParam, DoneNavParam,
  DoneClipboardInfo, NavIntent, receiveNavAction } from '../ui/viewmodel/NavParams';
import { ReceiveSavedRef, basenameOf } from '../ui/viewmodel/ReceiveViewModel';
import { HomePage } from './HomePage';
import { HistoryPage } from './HistoryPage';
import { SettingsPage } from './SettingsPage';
import { PinSettingsPage } from './PinSettingsPage';
import { TrustManagePage } from './TrustManagePage';
import { DeviceDetailPage } from './DeviceDetailPage';
import { ComposePage } from './ComposePage';
import { ComposeClipboardSeed } from '../ui/viewmodel/ComposeViewModel';
import { RulesPage } from './RulesPage';
import { WebSharePage } from './WebSharePage';
import { BatchPage } from './BatchPage';
import { ReceiveProgressPage } from './ReceiveProgressPage';
import { DonePage } from './DonePage';
import { HistoryStore } from '../store/HistoryStore';
import { PeerStore } from '../store/PeerStore';
import { SettingsStore, defaultSettings } from '../store/SettingsStore';
import { AssetPinStore } from '../store/AssetPinStore';
import { EventHub, EventKind } from '../core/session/EventHub';
import { SessionPinSlot, PinPromptOutcome } from '../runtime/OutboundCoordinator';
import { AccessGate } from '../core/security/AccessPolicy';
import { OutboundSpec } from '../core/transfer/OutboundQueue';
import { PinPromptPolicy } from '../core/session/RetrySpec';

const POC_PAGE_LOG_LIMIT = 150;
// 自检台设备别名（makeOwnDeviceInfo 注入值）
const POC_ALIAS = 'AirLane-PoC';

/**
 * 自检台 Web 分享依赖桩：页面渲染与 53319 启停生命周期为自检项；无接收链——
 * authorize 恒 REJECT（门卫 OFF 档语义，上传 403 不入史），下载列表空（自检台
 * 不做 staging 扫描）。生产装配（门卫四档+会话登记+进度钩）归 AppHost。
 */
function pocWebShareDeps(): WebShareDeps {
  const deps: WebShareDeps = {
    settings: (): SettingsSnapshot => {
      return defaultSettings();
    },
    recentFiles: (): WebShareFileView[] => {
      return [];
    },
    authorize: (sessionId: string, request: IncomingRequest): Promise<AuthorizationResult | null> => {
      const rejected: AuthorizationResult = { decision: AuthorizationDecision.REJECT, acceptedFiles: [] };
      return Promise.resolve(rejected);
    },
    establish: (sessionId: string, request: IncomingRequest): void => {
    },
    progress: (sessionId: string, fileId: string, percent: number): void => {
    },
    declined: (request: IncomingRequest, reason: string): void => {
    },
    stagingPath: (request: IncomingRequest, fileId: string): string => {
      return '';
    },
    settle: (sessionId: string, outcome: WebShareSettleOutcome): void => {
    },
    onEvent: (payload: string): void => {
      PocLog.append('web-share', payload);
    },
    sha256Hex: async (bytes: Uint8Array): Promise<string> => {
      return bytesToHex(await new CryptoDigestSource().sha256(bytes));
    },
    clock: (): number => {
      return Date.now();
    },
    log: (line: string): void => {
      PocLog.append('web-share', line);
    }
  };
  return deps;
}

/**
 * 自检台接收处理器桩（full_access 全收形态）：authorize 逐文件发 token 全收，
 * stagingPath 落 cacheDir 接收目录，进度/完成/失败/取消打点入控制台。
 * 生产策略实现（门卫四档+信任链+确认卡）归阶段 3 UI 装配。
 */
class PocIncomingHandler implements IncomingTransferHandler {
  private stagingDir: string;

  constructor(stagingDir: string) {
    this.stagingDir = stagingDir;
  }

  authorize(request: IncomingRequest): AuthorizationResult {
    const accepted: AcceptedFile[] = [];
    for (const file of request.files) {
      const entry: AcceptedFile = { fileId: file.id, token: generateToken() };
      accepted.push(entry);
    }
    const result: AuthorizationResult = { decision: AuthorizationDecision.ACCEPT, acceptedFiles: accepted };
    PocLog.append('tls-server', `authorize 全收 ${accepted.length} 文件 from ${request.sender.alias}`);
    return result;
  }

  stagingPath(request: IncomingRequest, fileId: string): string {
    return this.stagingDir;
  }

  onProgress(sessionId: string, fileId: string, progressPercent: number): void {
    PocLog.append('tls-server', `progress ${sessionId} ${fileId} ${progressPercent}%`);
  }

  onCompleted(sessionId: string, saved: SavedFileSummary[]): void {
    PocLog.append('tls-server', `completed ${sessionId} ${saved.length} 文件`);
  }

  onFailed(sessionId: string, reason: string): void {
    PocLog.append('tls-server', `failed ${sessionId}: ${reason}`);
  }

  onCancelled(sessionId: string): void {
    PocLog.append('tls-server', `cancelled ${sessionId}`);
  }
}

/** 预览引擎本次 PIN 临时面（内存 Map，hold 覆盖/release 清除——与 host fake 同构）。 */
class PreviewSessionPin implements SessionPinSlot {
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

/** 预览揭示网关结果桩（开发验证面：结果经注入闭包读现势，S02 揭示 Toast 三态渲染）。 */
class PreviewRevealFace implements RevealFace {
  private outcomeOf: () => RevealOutcome;

  constructor(outcomeOf: () => RevealOutcome) {
    this.outcomeOf = outcomeOf;
  }

  reveal(_target: RevealTarget): Promise<RevealOutcome> {
    return Promise.resolve(this.outcomeOf());
  }
}

/** 预览出站数据源读块（fileId→URI 映射经装配闭包查询，fs 按偏移读）。 */
function previewReadChunk(uri: string, offset: number, length: number): Promise<ArrayBuffer> {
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

/** 预览出站源路径归一（fd 直读主档）：file:// URI 解析真实路径、直路径直用；
 * 不可读/不可归一返 null（→桥喂兜底档）。 */
function previewResolveSourcePath(uri: string): string | null {
  try {
    const path: string = uri.startsWith('file://') ? new fileUri.FileUri(uri).path : uri;
    if (path === '' || !fs.accessSync(path)) {
      return null;
    }
    return path;
  } catch (err) {
    return null;
  }
}

/** 预览宿主导航上下文（全局 navDestination builder 消费——宿主单实例实践）。 */
interface PreviewNavContext {
  model: AppViewModel;
  dispatch: AppDispatch | null;
  nav: NavPathStack;
}

const previewNavContext: PreviewNavContext = {
  model: new AppViewModel(),
  dispatch: null,
  nav: new NavPathStack()
};

/**
 * 路由参数纯数据复制（navDestination builder 的 param 载体直接传入 V2 @Param
 * 会致组件构造失败——逐字段复制为纯对象后消费）。
 */
function doneParamOf(param: object): DoneNavParam {
  const p: DoneNavParam = param as DoneNavParam;
  const copy: DoneNavParam = {
    direction: p.direction, outcome: p.outcome, peerAlias: p.peerAlias,
    failureReason: p.failureReason, fileCount: p.fileCount, saved: p.saved, retry: p.retry,
    clipboard: p.clipboard ?? null
  };
  return copy;
}

function composeTargetsOf(param: object): string[] {
  return (param as ComposeNavParam).targets.slice();
}

function batchParamOf(param: object): BatchNavParam | null {
  if (param === null || param === undefined) {
    return null;
  }
  const p: BatchNavParam = param as BatchNavParam;
  const copy: BatchNavParam = { sessions: p.sessions, totalBytes: p.totalBytes, startedAtMs: p.startedAtMs };
  return copy;
}

function detailFingerprintOf(param: object): string {
  return (param as DeviceDetailNavParam).fingerprint;
}

function receiveParamOf(param: object): ReceiveNavParam {
  const p: ReceiveNavParam = param as ReceiveNavParam;
  const copy: ReceiveNavParam = { sessionId: p.sessionId, request: p.request, savedRef: p.savedRef };
  return copy;
}

/**
 * 二级页分发 builder（全局 @Builder——navDestination 注册形态要求；上下文经
 * 模块级单实例载体供给，宿主 aboutToAppear 装载）。
 */
@Builder
function previewPageMap(name: string, param: object) {
  if (name === 'DonePage') {
    NavDestination() {
      DonePage({
        model: previewNavContext.model,
        dispatch: previewNavContext.dispatch,
        navStack: previewNavContext.nav,
        param: doneParamOf(param)
      })
    }
    .hideTitleBar(true)
  } else if (name === 'ComposePage') {
    NavDestination() {
      ComposePage({
        model: previewNavContext.model,
        dispatch: previewNavContext.dispatch,
        navStack: previewNavContext.nav,
        initialTargets: composeTargetsOf(param)
      })
    }
    .hideTitleBar(true)
  } else if (name === 'BatchPage') {
    NavDestination() {
      BatchPage({
        model: previewNavContext.model,
        dispatch: previewNavContext.dispatch,
        navStack: previewNavContext.nav,
        param: batchParamOf(param)
      })
    }
    .hideTitleBar(true)
  } else if (name === 'ReceiveProgressPage') {
    NavDestination() {
      ReceiveProgressPage({
        model: previewNavContext.model,
        dispatch: previewNavContext.dispatch,
        navStack: previewNavContext.nav,
        sessionId: receiveParamOf(param).sessionId,
        request: receiveParamOf(param).request,
        savedRef: receiveParamOf(param).savedRef
      })
    }
    .hideTitleBar(true)
  } else if (name === 'PinSettingsPage') {
    NavDestination() {
      PinSettingsPage({
        model: previewNavContext.model,
        dispatch: previewNavContext.dispatch,
        navStack: previewNavContext.nav
      })
    }
    .hideTitleBar(true)
  } else if (name === 'TrustManagePage') {
    NavDestination() {
      TrustManagePage({
        model: previewNavContext.model,
        dispatch: previewNavContext.dispatch,
        navStack: previewNavContext.nav
      })
    }
    .hideTitleBar(true)
  } else if (name === 'DeviceDetailPage') {
    NavDestination() {
      DeviceDetailPage({
        model: previewNavContext.model,
        dispatch: previewNavContext.dispatch,
        navStack: previewNavContext.nav,
        fingerprint: detailFingerprintOf(param)
      })
    }
    .hideTitleBar(true)
  }
}

/**
 * 产品屏预览宿主（开发验证面）：屏消费 AppViewModel+AppDispatch 与产品路径
 * 同接口；Navigation 二级栈+navDestination 分发+ToastHost 全局呈现。
 * 预览引擎=内存持久化+真实出站 TLS（emulator 连接失败属预期容错）+组播容错锚；
 * 接收流经服务器回调边界注入（真实协调器/状态机/快照投影链）。
 */
@ComponentV2
struct PagePreviewHost {
  @Require @Param model: AppViewModel;
  @Param dispatch: AppDispatch | null = null;
  @Param entry: string = 'home';
  @Param receiveSessionId: string = '';
  @Param receiveRequest: IncomingRequest | null = null;
  @Param savedRef: ReceiveSavedRef = { items: [] };
  /** S04 剪贴板导入态预览注入载荷（种子仅存自检台域）。 */
  @Param clipboardSeed: ComposeClipboardSeed | null = null;
  /** S07 剪贴板完成态预览注入载荷（种子仅存自检台域）。 */
  @Param doneParam: DoneNavParam | null = null;
  @Event onExit: () => void = () => {};
  @Event onAdvanceReceive: () => void = () => {};
  @Event onCompleteReceive: () => void = () => {};
  @Event onFailReceive: () => void = () => {};
  @Event onReceiveNav: () => void = () => {};
  @Local nav: NavPathStack = new NavPathStack();

  aboutToAppear(): void {
    previewNavContext.model = this.model;
    previewNavContext.dispatch = this.dispatch;
    previewNavContext.nav = this.nav;
  }

  /** 胶囊回链导航意图消费（与产品 Index 同机制：receive→S06/session→S05）。 */
  @Monitor('model.navIntent')
  onNavIntent(): void {
    const intent: NavIntent | null = this.model.navIntent;
    if (intent === null) {
      return;
    }
    this.model.consumeNavigation();
    if (intent.route === 'receive') {
      const param: ReceiveNavParam = {
        sessionId: this.receiveSessionId,
        request: this.receiveRequest,
        savedRef: this.savedRef
      };
      // 导航去重（与产品 Index 同判定）：栈顶已 S06→原位替换不叠 push
      if (receiveNavAction(this.nav.getAllPathName()) === 'replace') {
        this.nav.replacePath({ name: 'ReceiveProgressPage', param: param });
      } else {
        this.nav.pushPath({ name: 'ReceiveProgressPage', param: param });
      }
    } else if (intent.route === 'session') {
      this.nav.pushPath({ name: 'BatchPage' });
    }
  }

  build() {
    Stack({ alignContent: Alignment.Top }) {
      Column() {
        Row({ space: 8 }) {
          Text(`页面预览 · ${this.entry}`)
            .fontSize(12)
            .fontColor(Color.White)
            .layoutWeight(1)
          if (this.entry === 'receive') {
            Button('+20')
              .height(28)
              .fontSize(11)
              .backgroundColor(tokenColor('overlayButton', this.model.effectiveColorMode()))
              .fontColor(Color.White)
              .onClick(() => {
                this.onAdvanceReceive();
              })
            Button('完成')
              .height(28)
              .fontSize(11)
              .backgroundColor(tokenColor('overlayButton', this.model.effectiveColorMode()))
              .fontColor(Color.White)
              .onClick(() => {
                this.onCompleteReceive();
              })
            Button('失败')
              .height(28)
              .fontSize(11)
              .backgroundColor(tokenColor('overlayButton', this.model.effectiveColorMode()))
              .fontColor(Color.White)
              .onClick(() => {
                this.onFailReceive();
              })
          }
          if (this.entry === 'home') {
            Button('回链S06')
              .height(28)
              .fontSize(11)
              .backgroundColor(tokenColor('overlayButton', this.model.effectiveColorMode()))
              .fontColor(Color.White)
              .onClick(() => {
                this.onReceiveNav();
              })
          }
          Button('退出预览')
            .height(28)
            .fontSize(11)
            .backgroundColor(tokenColor('overlayButton', this.model.effectiveColorMode()))
            .fontColor(Color.White)
            .onClick(() => {
              this.onExit();
            })
        }
        .width('100%')
        .padding(8)
        .backgroundColor(tokenColor('overlayBackground', this.model.effectiveColorMode()))

        Navigation(this.nav) {
          if (this.entry === 'home') {
            HomePage({ model: this.model, dispatch: this.dispatch, navStack: this.nav })
          }
          if (this.entry === 'history') {
            HistoryPage({ model: this.model, dispatch: this.dispatch, navStack: this.nav })
          }
          if (this.entry === 'settings') {
            SettingsPage({ model: this.model, dispatch: this.dispatch, navStack: this.nav })
          }
          if (this.entry === 'compose') {
            ComposePage({
              model: this.model,
              dispatch: this.dispatch,
              navStack: this.nav,
              initialTargets: ['preview-mobile'],
              clipboardSeed: this.clipboardSeed
            })
          }
          if (this.entry === 'rules') {
            RulesPage({ model: this.model, dispatch: this.dispatch, navStack: this.nav })
          }
          if (this.entry === 'webshare') {
            WebSharePage({ model: this.model, dispatch: this.dispatch, navStack: this.nav })
          }
          if (this.entry === 'receive') {
            ReceiveProgressPage({
              model: this.model,
              dispatch: this.dispatch,
              navStack: this.nav,
              sessionId: this.receiveSessionId,
              request: this.receiveRequest,
              savedRef: this.savedRef
            })
          }
          if (this.entry === 'done' && this.doneParam !== null) {
            DonePage({
              model: this.model,
              dispatch: this.dispatch,
              navStack: this.nav,
              param: this.doneParam
            })
          }
        }
        .navDestination(previewPageMap)
        .hideTitleBar(true)
        .mode(NavigationMode.Stack)
        .width('100%')
        .layoutWeight(1)
      }
      .width('100%')
      .height('100%')

      ToastHost({
        messages: this.model.toastQueue.slice(),
        mode: this.model.effectiveColorMode(),
        onExpired: (): void => {
          this.model.dequeueToast();
        }
      })

      // 状态栏胶囊预览（接收流注入态验证面：数据源同预览引擎快照事件链）
      SbCapsule({ model: this.model })
    }
    .width('100%')
    .height('100%')
  }
}

/** 卡片预览注入存储（自检台域：卡片子件 @LocalStorageProp 绑定本页 @Entry 存储）。 */
let cardPreviewStorage = new LocalStorage();

@Entry(cardPreviewStorage)
@Component
struct PocDiscovery {
  @State logLines: string[] = [];
  @State peers: PeerRecord[] = [];
  @State running: boolean = false;
  @State announceCount: number = 0;
  @State serverRunning: boolean = false;
  @State identityFp: string = '';
  @State host: string = '';
  @State portText: string = '53317';
  @State busy: boolean = false;
  @State webShareRunning: boolean = false;
  @State liveViewRunning: boolean = false;
  @State bgTaskRunning: boolean = false;
  @State liveProgress: number = 0;
  @State clipboardWatching: boolean = false;
  @State screenshotRunning: boolean = false;
  @State screenshotExcludeCount: number = 0;
  @State lastScreenshotHit: string = '';
  @State qrIp: string = '192.168.1.100';
  @State qrUrl: string = '';
  @State qrInfo: string = '';
  private qrMatrix: QrMatrix | null = null;
  private qrCanvasReady: boolean = false;
  private qrSettings: RenderingContextSettings = new RenderingContextSettings(true);
  private qrContext: CanvasRenderingContext2D = new CanvasRenderingContext2D(this.qrSettings);
  @State previewProgress: number = 20;

  /** 组件预览种子（自检台域开发验证面：三类设备底座色+徽标组合+在线/离线）。 */
  private previewPeerMobile: PeerView = {
    fingerprint: 'preview-mobile', alias: 'Pixel 8', noteAlias: null, deviceModel: 'Pixel 8',
    deviceType: 'mobile', address: '192.168.1.21', port: 53317, online: true,
    trusted: true, favorite: true, lastSeenMs: 0, manual: false
  };
  private previewPeerDesktop: PeerView = {
    fingerprint: 'preview-desktop', alias: 'ARM Mac', noteAlias: null, deviceModel: 'MacBook Pro',
    deviceType: 'desktop', address: '192.168.1.22', port: 53317, online: true,
    trusted: false, favorite: false, lastSeenMs: 0, manual: false
  };
  private previewPeerTablet: PeerView = {
    fingerprint: 'preview-tablet', alias: 'MatePad', noteAlias: '书房平板', deviceModel: 'MatePad Pro',
    deviceType: 'tablet', address: '192.168.1.23', port: 53317, online: false,
    trusted: true, favorite: true, lastSeenMs: 0, manual: false
  };

  /** 覆盖层预览开关（''=无覆盖层；各 kind 对应组件族一件）。 */
  @State previewOverlay: string = '';
  @State previewToasts: string[] = [];
  @State previewBubbleAlias: string = '';

  /** 接收确认预览请求（8 文件含文本预览块——文件列表滚动验证面；零 PIN 值）。 */
  private previewRequest: IncomingRequest = {
    sender: {
      alias: 'Pixel 8', version: '2.2', deviceModel: 'Pixel 8', deviceType: 'mobile',
      fingerprint: 'preview-mobile', port: 53317, protocol: 'https', download: false, announce: false
    },
    remoteAddress: '192.168.1.21',
    files: [
      makeFileMetadata('pf1', 'photo.jpg', 2457600, 'image/jpeg', null, null),
      makeFileMetadata('pf2', 'report.pdf', 1048576, 'application/pdf', null, null),
      makeFileMetadata('pf3', 'notes.txt', 2048, 'text/plain', null, '会议纪要：周五前完成联调，收发双向各走一遍。'),
      makeFileMetadata('pf4', 'video.mp4', 104857600, 'video/mp4', null, null),
      makeFileMetadata('pf5', 'archive.zip', 5242880, 'application/zip', null, null),
      makeFileMetadata('pf6', 'music.mp3', 7340032, 'audio/mpeg', null, null),
      makeFileMetadata('pf7', 'sketch.png', 3145728, 'image/png', null, null),
      makeFileMetadata('pf8', 'data.csv', 40960, 'text/csv', null, null)
    ],
    submittedPin: null
  };

  /** 选择器预览设备集（在线/离线×信任/非信任组合——双模式过滤验证面）。 */
  private previewPickerPeers: PeerView[] = [
    this.previewPeerMobile,
    this.previewPeerDesktop,
    this.previewPeerTablet,
    {
      fingerprint: 'preview-offline-untrusted', alias: 'Old Phone', noteAlias: null, deviceModel: 'P30',
      deviceType: 'mobile', address: '192.168.1.24', port: 53317, online: false,
      trusted: false, favorite: false, lastSeenMs: 0, manual: false
    }
  ];

  /** 页面预览宿主态（开发验证面：previewPage 非空即全屏呈现 PagePreviewHost）。 */
  @State previewPage: string = '';
  /** S04 剪贴板导入态预览注入载荷（假导入态种子仅存自检台域）。 */
  @State previewClipboardSeed: ComposeClipboardSeed | null = null;
  /** S07 剪贴板完成态预览注入载荷（假写回态种子仅存自检台域）。 */
  @State previewDoneParam: DoneNavParam | null = null;
  /** 预览揭示网关结果桩（S02 揭示 Toast 三态验证面；跳转链本身挂真机 D6）。 */
  @State previewRevealOutcome: RevealOutcome = 'opened';
  @State previewEngineReady: boolean = false;
  @State previewReceiveRace: boolean = false;
  /** 页进入外观档快照（V1 @State——@Entry 为 V1 组件；页级 overlay 补传源，与 previewModel.systemDark 同源同写一次）。 */
  @State previewMode: TokenColorMode = 'light';
  private previewModel: AppViewModel = new AppViewModel();
  private previewEngine: EngineRuntime | null = null;
  private previewDispatch: AppDispatch | null = null;
  private previewRegistry: PeerRegistry = new PeerRegistry(null, '');
  private previewRegistryNow: number = Date.now();
  private previewHub: EventHub = new EventHub(null);
  private previewOutbound: NativeOutboundClient | null = null;
  private previewPinStore: AssetPinStore | null = null;
  private previewEstablished: ((sessionId: string, request: IncomingRequest) => void) | null = null;
  private previewFileSources: Map<string, string> = new Map();
  private previewInjectMode: boolean = false;
  private previewSavedRef: ReceiveSavedRef = { items: [] };
  private previewReceiveSessionId: string = '';
  private previewReceiveProgress: number = 0;

  private identity: PocIdentity = new PocIdentity();
  /** 传输底座桥进程级共享件（onEvent 扇出登记制：页面各消费方共享一份 FFI 实例）。 */
  private nativeTransportBridge: TransportBridgeFFI | null = null;
  private nativeTransportEvents: TransportEvent[] = [];
  private identityVault: IdentityVault | null = null;
  private registry: PeerRegistry = new PeerRegistry(null, '');
  private multicast: MulticastAnnouncer = new MulticastAnnouncer(
    (address: string, port: number, own: DeviceInfo, expectedFingerprint: string): Promise<void> => {
      return this.registerToPeer(address, port, own, expectedFingerprint);
    },
    (line: string): void => {
      PocLog.append('discovery', line);
    });
  private tlsServer: NativeServerGlue = new NativeServerGlue();
  private incomingHandler: PocIncomingHandler | null = null;
  // 出站诊断面（自检台 GET /info、POST /register 对照）：传输底座 exchange 直连
  private outbound: NativeOutboundClient = new NativeOutboundClient({
    bridge: this.nativeBridge(),
    identity: this.identity,
    ownInfo: (): DeviceInfo => makeOwnDeviceInfo(this.identity.fingerprintHex, deviceInfo.productModel,
      false, POC_ALIAS, TRANSFER_PORT),
    loadPin: (fingerprint: string): string | null => null,
    resolveSource: (fileId: string): string | null => null,
    readFileChunk: (fileId: string, offset: number, length: number): Promise<ArrayBuffer> =>
      Promise.reject(new Error('file_not_found')),
    log: (line: string): void => {
      PocLog.append('tls-client', line);
    },
    onUploadProgress: null
  });
  private webShareServer: WebShareServer = new WebShareServer(pocWebShareDeps());
  private bgTask: BackgroundTaskGuard = new BackgroundTaskGuard((line: string): void => {
    PocLog.append('bgtask', line);
  });
  private liveView: LiveViewTracker | null = null;
  private notify: NotifyGateway | null = null;
  private clipboard: ClipboardPort = new ClipboardPort((line: string): void => {
    PocLog.append('clipboard', line);
  });
  private screenshotWatcher: ScreenshotWatcher | null = null;
  /** 自检台排除规则表（watcher 设置闭包读现势——增删即时生效）。 */
  private screenshotExcludeRules: string[] = [];
  private shareSender: ShareOutGateway | null = null;

  aboutToAppear(): void {
    // 外观档页进入单点注入：previewModel.systemDark 与 previewMode 同源同写一次，
    // 嵌套产品屏 getter/SbCapsule 经 systemDark 通路取真实档（previewEngine 快照
    // 无 appearance 字段恒走 system 档）；V1 读一次快照，重进页刷新。
    // AppHost 空引用兜底 light（自检台独立运行形态）。
    const host: AppHost | null = AppHost.current();
    const mode: TokenColorMode = host !== null ? host.model.effectiveColorMode() : 'light';
    this.previewModel.systemDark = mode === 'dark';
    this.previewMode = mode;
    PocLog.setListener((line: string) => {
      this.logLines.push(line);
      if (this.logLines.length > POC_PAGE_LOG_LIMIT) {
        this.logLines.splice(0, this.logLines.length - POC_PAGE_LOG_LIMIT);
      }
      this.announceCount = this.multicast.getAnnounceCount();
      // 设备表刷新随日志打点（发现/register 入表均有打点行）
      this.peers = this.registry.snapshot();
    });
    this.logLines = PocLog.snapshot();
    this.peers = this.registry.snapshot();
    this.init();
  }

  aboutToDisappear(): void {
    PocLog.setListener(null);
    const previewEngine: EngineRuntime | null = this.previewEngine;
    if (previewEngine !== null) {
      previewEngine.stop();
      this.previewEngine = null;
      this.previewDispatch = null;
      this.previewEngineReady = false;
      this.previewModel.snapshot = null;
      this.previewPage = '';
    }
    this.clipboard.offUpdate();
    const watcher: ScreenshotWatcher | null = this.screenshotWatcher;
    if (watcher !== null && watcher.isRunning()) {
      watcher.stop();
    }
  }

  private async init(): Promise<void> {
    const context = this.getUIContext().getHostContext() as common.UIAbilityContext;
    this.incomingHandler = new PocIncomingHandler(`${context.cacheDir}/poc-incoming`);
    this.liveView = deviceLiveViewTracker(context, (line: string): void => {
      PocLog.append('liveview', line);
    });
    this.notify = new NotifyGateway(context, (line: string): void => {
      PocLog.append('notify', line);
    });
    this.shareSender = new ShareOutGateway(context, (line: string): void => {
      PocLog.append('share-tx', line);
    });
    this.screenshotWatcher = new ScreenshotWatcher(context, (): SettingsSnapshot => {
      const settings: SettingsSnapshot = defaultSettings();
      settings.screenshotRules = this.screenshotExcludeRules;
      return settings;
    }, null, (line: string): void => {
      PocLog.append('screenshot', line);
    });
    this.screenshotWatcher.setHitListener((hit: ScreenshotHit): void => {
      this.lastScreenshotHit = `${hit.displayName} (${hit.size}B)`;
    });
    this.screenshotWatcher.setSkipListener((hit: ScreenshotHit, pattern: string): void => {
      PocLog.append('screenshot', `命中排除规则 ${pattern}：${hit.displayName}（跳过）`);
    });
    this.clipboard.onUpdate((): void => {
      PocLog.append('clipboard', '外部剪贴板更新（前台粘贴导入可读取）');
    });
    this.clipboardWatching = this.clipboard.isWatching();
    try {
      await this.identity.load(context);
      this.identityFp = this.identity.fingerprintHex;
      // 注册表自滤需本机指纹：身份加载完成后以指纹重建（构造期空表无损失）
      this.registry = new PeerRegistry(null, this.identity.fingerprintHex);
      this.peers = this.registry.snapshot();
    } catch (err) {
      PocLog.append('page', `身份加载失败: ${(err as Error).message}`);
    }
    // 身份保险库诊断（与生产同 issuer——P11 甲：共 airlane-identity asset 槽位，
    // 运行时签发入 asset，夹具身份零回填；asset 持久化运行挂真机，
    // 加载失败显式打点不静默）
    try {
      const vault: IdentityVault = new IdentityVault(new ProductionCertIssuer(
        new CertSignerFFI(), (): string => POC_ALIAS, fingerprintOfPem));
      await vault.load(context);
      this.identityVault = vault;
      PocLog.append('identity', `身份保险库就绪 fp=${vault.fingerprintHex.slice(0, 16)}…`);
    } catch (err) {
      PocLog.append('identity', `身份保险库加载失败（asset 运行挂真机）: ${(err as Error).message}`);
    }
  }

  /**
   * 实况窗/后台/通知/卡片区块通用执行器：busy 闸 + 异常统一入控制台（各模块内部自打点）。
   */
  private async runPocAction(label: string, action: () => Promise<void>): Promise<void> {
    if (this.busy) {
      return;
    }
    this.busy = true;
    try {
      await action();
    } catch (err) {
      console.error(`poc-action ${label}失败: ${(err as Error).message}`);
      PocLog.append('page', `${label}失败: ${(err as Error).message}`);
    } finally {
      this.busy = false;
    }
  }

  private async startLiveViewAndBgTask(): Promise<void> {
    const context = this.getUIContext().getHostContext() as common.UIAbilityContext;
    const liveView: LiveViewTracker | null = this.liveView;
    if (liveView === null) {
      PocLog.append('page', '实况窗模块未初始化');
      return;
    }
    await this.bgTask.begin(context);
    this.bgTaskRunning = this.bgTask.isRunning();
    this.liveProgress = 0;
    // 转正件 fire-and-forget 形态：启动结果入日志，按钮态按已发起呈现
    liveView.startProgress('outgoing', 'ARM Mac', 1);
    this.liveViewRunning = true;
  }

  private async updateLiveViewProgress(): Promise<void> {
    const liveView: LiveViewTracker | null = this.liveView;
    if (liveView === null || !liveView.isRunning()) {
      PocLog.append('page', '实况窗未启动，进度更新被拒');
      return;
    }
    this.liveProgress = Math.min(this.liveProgress + 20, 100);
    liveView.updateProgress(this.liveProgress);
  }

  private async stopLiveViewAndBgTask(): Promise<void> {
    const liveView: LiveViewTracker | null = this.liveView;
    if (liveView !== null && liveView.isRunning()) {
      liveView.finish('completed');
    }
    this.liveViewRunning = false;
    await this.bgTask.end();
    this.bgTaskRunning = false;
    this.liveProgress = 0;
  }

  private async requestNotifyEnable(): Promise<void> {
    const notify: NotifyGateway | null = this.notify;
    if (notify === null) {
      PocLog.append('page', '通知模块未初始化');
      return;
    }
    const enabled: boolean = await notify.ensurePermission();
    PocLog.append('notify', `通知权限申请完成 enabled=${enabled}`);
  }

  private async publishOngoingNotify(): Promise<void> {
    const notify: NotifyGateway | null = this.notify;
    if (notify === null) {
      PocLog.append('page', '通知模块未初始化');
      return;
    }
    notify.publishPersistent(2);
  }

  private async publishDoneNotify(): Promise<void> {
    const notify: NotifyGateway | null = this.notify;
    if (notify === null) {
      PocLog.append('page', '通知模块未初始化');
      return;
    }
    const wantParams: Record<string, string> = {};
    wantParams[WANT_ROUTE_KEY] = 'history';
    notify.publishTransferResult('completed', 'demo.txt → ARM Mac · sha256 校验通过', wantParams);
  }

  private async cancelOngoingNotify(): Promise<void> {
    const notify: NotifyGateway | null = this.notify;
    if (notify === null) {
      PocLog.append('page', '通知模块未初始化');
      return;
    }
    notify.cancelPersistent();
  }

  /**
   * 产品总装走查（开发验证面）：经 AppHost 真实 UI 决策桥注入挂起态——
   * 确认卡 60s UI 收尾链/PIN 对话框值流/拒收事件链（真实引擎事件总线注入，
   * 与 authorize REJECT 同文法）。回产品页观察呈现；PIN 值不入日志。
   */
  private walkthroughConfirm(): void {
    const host: AppHost | null = AppHost.current();
    if (host === null) {
      PocLog.append('walkthrough', '产品总装未挂载');
      return;
    }
    host.decideIncoming(this.previewRequest).then((accepted: boolean | null): void => {
      PocLog.append('walkthrough', `确认卡落定 accepted=${accepted}`);
    });
    PocLog.append('walkthrough', '确认卡挂起（60s UI 收尾计时已起，回产品页观察）');
  }

  private walkthroughPin(): void {
    const host: AppHost | null = AppHost.current();
    if (host === null) {
      PocLog.append('walkthrough', '产品总装未挂载');
      return;
    }
    host.promptPin('ARM Mac', 'walkthrough-peer').then((outcome: PinPromptOutcome | null): void => {
      const remember: boolean = outcome !== null ? outcome.remember : false;
      PocLog.append('walkthrough', `PIN 对话框落定 submitted=${outcome !== null} remember=${remember}`);
    });
    PocLog.append('walkthrough', 'PIN 对话框挂起（回产品页观察掩码输入与勾选）');
  }

  private walkthroughReject(): void {
    const host: AppHost | null = AppHost.current();
    if (host === null) {
      PocLog.append('walkthrough', '产品总装未挂载');
      return;
    }
    const peers = host.dispatch() !== null ? host.dispatch()!.listPeers() : [];
    const fingerprint: string = peers.length > 0 ? peers[0].fingerprint : 'walkthrough-peer';
    host.engineHub().emit(EventKind.TRANSFER_CHANGED, `reject:${fingerprint}`);
    PocLog.append('walkthrough', `拒收事件注入 reject:${fingerprint}（回产品页观察气泡/二次 Toast）`);
  }

  /**
   * 出站会话注入（产品引擎真实 dispatch 面）：目标不可达→连接超时失败链，
   * 窗口期产品页状态栏胶囊呈现发送态（I12 传输事件注入态验证面）。
   */
  private walkthroughOutbound(): void {
    const host: AppHost | null = AppHost.current();
    if (host === null || host.dispatch() === null) {
      PocLog.append('walkthrough', '产品总装未挂载');
      return;
    }
    const spec: OutboundSpec = {
      targetFingerprint: 'walkthrough-peer',
      targetAlias: 'ARM Mac',
      targetAddress: '10.0.2.99',
      targetPort: 53317,
      files: [makeFileMetadata('wt-out-1', 'demo.txt', 1024, 'text/plain', null, null)],
      pinPromptPolicy: PinPromptPolicy.PROMPT
    };
    const sources: Record<string, string> = {};
    const sessionId: string = host.dispatch()!.sendOutbound(spec, sources);
    PocLog.append('walkthrough', `出站会话注入 ${sessionId}（回产品页观察胶囊发送态，约 8s 连接超时失败）`);
  }

  private async pushFormCardData(): Promise<void> {
    const host: AppHost | null = AppHost.current();
    const engine: AppDispatch | null = host !== null ? host.dispatch() : null;
    if (engine === null) {
      PocLog.append('page', '产品总装未挂载（卡片数据源=引擎快照）');
      return;
    }
    const pushed: number = await FormAbility.pushToAll(formCardDataOf(engine.getSnapshot()));
    PocLog.append('page', `服务卡片推送完成 ${pushed} 张（引擎快照数据）`);
  }

  /**
   * 卡片预览注入（自检台域开发验证面）：零数据态=空 LocalStorage 键（卡片空态
   * 呈现）；样例数据态=样例快照经 formCardDataOf 产品投影函数组装注入（样例种子
   * 仅存自检台域，产品卡片数据全来自引擎快照持久面）。渲染真实 ServiceCard 件。
   */
  private injectCardPreview(populated: boolean): void {
    let data: FormCardData;
    if (populated) {
      const thirdOnline: PeerView = {
        fingerprint: 'preview-third', alias: 'Windows PC', noteAlias: null, deviceModel: 'Surface',
        deviceType: 'desktop', address: '192.168.1.25', port: 53317, online: true,
        trusted: false, favorite: false, lastSeenMs: 0, manual: false
      };
      const peers: PeerView[] = [this.previewPeerMobile, this.previewPeerDesktop, thirdOnline,
        this.previewPeerTablet];
      const history: HistoryEntryRecord[] = [
        {
          direction: 'incoming', peerFingerprint: 'preview-mobile', peerAlias: 'Pixel 8',
          fileName: 'photo.jpg', size: 2457600, finishedAtMs: Date.now(),
          terminalState: 'completed', reason: ''
        },
        {
          direction: 'outgoing', peerFingerprint: 'preview-desktop', peerAlias: 'ARM Mac',
          fileName: 'report.pdf', size: 1048576, finishedAtMs: Date.now() - 60000,
          terminalState: 'failed', reason: 'connection_lost'
        }
      ];
      const snapshot: AppSnapshot = mergeSnapshot(1, peers, [], null, history, defaultSettings(), '');
      data = formCardDataOf(snapshot, (state: string): string =>
        state === 'completed' ? '成功' : (state === 'failed' ? '失败' : '已取消'));
    } else {
      data = formCardDataOf(mergeSnapshot(1, [], [], null, [], defaultSettings(), ''));
    }
    cardPreviewStorage.setOrCreate('onlineCount', data.onlineCount);
    cardPreviewStorage.setOrCreate('recent1', data.recent1);
    cardPreviewStorage.setOrCreate('device1', data.device1);
    cardPreviewStorage.setOrCreate('device2', data.device2);
    cardPreviewStorage.setOrCreate('device3', data.device3);
    cardPreviewStorage.setOrCreate('recent2', data.recent2);
    PocLog.append('form', `卡片预览注入${populated ? '样例数据' : '零数据'}态 online=${data.onlineCount}`);
  }

  /**
   * 一多断点注入（自检台域开发验证面）：覆写产品 Index 生效断点（emulator 手机
   * 固定 sm，注入 md/lg 走查分栏/侧边页签/限宽三态与往返切换态保持）；''=跟随窗口。
   */
  private injectBreakpoint(bp: string): void {
    const host: AppHost | null = AppHost.current();
    if (host === null) {
      PocLog.append('page', '产品总装未挂载（断点注入需 Index 宿主）');
      return;
    }
    host.model.debugBreakpoint = bp;
    PocLog.append('page', `断点注入 ${bp === '' ? '跟随窗口' : bp}（回产品页目验三态）`);
  }

  /**
   * 粘贴导入文本：用户触发读取 → 会话负载判定示范（clipboard.txt 命名约定）。
   */
  private async pasteImportText(): Promise<void> {
    const result: ClipboardTextImport = await this.clipboard.readTextByUser();
    if (!result.ok) {
      PocLog.append('clipboard', `粘贴导入文本被拒: ${result.rejectReason}`);
      return;
    }
    const verdict: boolean = isClipboardTextPayload('clipboard.txt', 'text/plain', result.byteLength);
    PocLog.append('clipboard',
      `负载判定 isClipboardTextPayload(clipboard.txt, text/plain, ${result.byteLength})=${verdict} ` +
      `预览=${result.text.slice(0, 60)}`);
  }

  /**
   * 粘贴导入图片：用户触发读取 → PNG 打包落盘（发向数据源形态）→
   * 会话负载判定示范（clipboard.png 命名约定，落盘字节数计）。
   */
  private async pasteImportImage(): Promise<void> {
    const context = this.getUIContext().getHostContext() as common.UIAbilityContext;
    const result: ClipboardImageImport =
      await this.clipboard.importImageToPngFile(`${context.cacheDir}/poc-clipboard`);
    if (!result.ok) {
      PocLog.append('clipboard', `粘贴导入图片被拒: ${result.rejectReason}`);
      return;
    }
    const verdict: boolean = isClipboardImagePayload('clipboard.png', 'image/png', result.size);
    PocLog.append('clipboard',
      `负载判定 isClipboardImagePayload(clipboard.png, image/png, ${result.size})=${verdict} ` +
      `尺寸=${result.width}x${result.height} 落盘=${result.path}`);
  }

  private async writeClipboardText(): Promise<void> {
    await this.clipboard.writeText(`AirLane PoC 剪贴板文本 ${new Date().toISOString()}`);
  }

  /**
   * 写图片到剪贴板：自检台演示件（64x64 纯色 PNG 落 cacheDir，自检台域
   * 演示数据）→ writeImageFile 真实写回面（fs 读 PNG→pixelMap→setData）。
   */
  private async writeClipboardImage(): Promise<void> {
    const context = this.getUIContext().getHostContext() as common.UIAbilityContext;
    const dir: string = `${context.cacheDir}/poc-clipboard`;
    if (!fs.accessSync(dir)) {
      fs.mkdirSync(dir, true);
    }
    const path: string = `${dir}/demo-write.png`;
    const side: number = 64;
    const buffer: ArrayBuffer = new ArrayBuffer(side * side * 4);
    const view: Uint8Array = new Uint8Array(buffer);
    for (let i = 0; i < view.length; i += 4) {
      view[i] = 0x33;
      view[i + 1] = 0x66;
      view[i + 2] = 0x99;
      view[i + 3] = 0xff;
    }
    const options: image.InitializationOptions = {
      size: { width: side, height: side },
      pixelFormat: image.PixelMapFormat.RGBA_8888,
      editable: true
    };
    const pixelMap: image.PixelMap = await image.createPixelMap(buffer, options);
    const packer: image.ImagePacker = image.createImagePacker();
    let packed: ArrayBuffer;
    try {
      const packOptions: image.PackingOption = { format: 'image/png', quality: 100 };
      packed = await packer.packing(pixelMap, packOptions);
    } finally {
      await packer.release();
      await pixelMap.release();
    }
    const file: fs.File = fs.openSync(path, fs.OpenMode.READ_WRITE | fs.OpenMode.CREATE | fs.OpenMode.TRUNC);
    fs.writeSync(file.fd, packed);
    fs.closeSync(file);
    await this.clipboard.writeImageFile(path);
  }

  private startClipboardWatching(): void {
    this.clipboard.onUpdate((): void => {
      PocLog.append('clipboard', '外部剪贴板更新（前台粘贴导入可读取）');
    });
    this.clipboardWatching = this.clipboard.isWatching();
  }

  private stopClipboardWatching(): void {
    this.clipboard.offUpdate();
    this.clipboardWatching = false;
  }

  private async startScreenshotWatch(): Promise<void> {
    const watcher: ScreenshotWatcher | null = this.screenshotWatcher;
    if (watcher === null) {
      PocLog.append('page', '截图模块未初始化');
      return;
    }
    await watcher.start();
    this.screenshotRunning = watcher.isRunning();
  }

  private stopScreenshotWatch(): void {
    const watcher: ScreenshotWatcher | null = this.screenshotWatcher;
    if (watcher !== null && watcher.isRunning()) {
      watcher.stop();
    }
    this.screenshotRunning = false;
  }

  private addScreenshotExclude(): void {
    this.screenshotExcludeRules = addExcludeRule(this.screenshotExcludeRules, 'Screenshot*');
    this.screenshotExcludeCount = this.screenshotExcludeRules.length;
    PocLog.append('screenshot', `排除规则已添加 Screenshot*（共 ${this.screenshotExcludeCount} 条）`);
  }

  private removeScreenshotExclude(): void {
    this.screenshotExcludeRules = removeExcludeRule(this.screenshotExcludeRules, 'Screenshot*');
    this.screenshotExcludeCount = this.screenshotExcludeRules.length;
    PocLog.append('screenshot', `排除规则已移除 Screenshot*（余 ${this.screenshotExcludeCount} 条）`);
  }

  /**
   * 生成并展示 QR：http://<ip>:53319 形态 URL → 裸矩阵 → Canvas 重绘
   * （白底黑块含静区，矩阵纯函数归 ui/viewmodel/QrMatrix）。
   */
  private async generateQr(): Promise<void> {
    const ip: string = this.qrIp.trim();
    const url: string = `http://${ip}:${WEB_SHARE_PORT}`;
    const matrix: QrMatrix = qrMatrixOf(url);
    this.qrMatrix = matrix;
    this.qrUrl = url;
    this.qrInfo = `200x200 · 模块 ${matrix.size}`;
    this.drawQr();
  }

  /** Canvas 重绘：200x200 画幅，静区 2 模块，暗块按模块比例放大填黑。 */
  private drawQr(): void {
    const matrix: QrMatrix | null = this.qrMatrix;
    if (matrix === null || !this.qrCanvasReady) {
      return;
    }
    const side: number = 200;
    const border: number = 2;
    const scale: number = side / (matrix.size + border * 2);
    const block: number = Math.ceil(scale);
    this.qrContext.fillStyle = '#ffffff';
    this.qrContext.fillRect(0, 0, side, side);
    this.qrContext.fillStyle = '#000000';
    for (let my = 0; my < matrix.size; my++) {
      for (let mx = 0; mx < matrix.size; mx++) {
        if (!matrix.modules[my][mx]) {
          continue;
        }
        this.qrContext.fillRect((mx + border) * scale, (my + border) * scale, block, block);
      }
    }
  }

  private async shareTextToPanel(): Promise<void> {
    const sender: ShareOutGateway | null = this.shareSender;
    if (sender === null) {
      PocLog.append('page', '分享发起模块未初始化');
      return;
    }
    await sender.shareText(`AirLane PoC 分享文本 ${new Date().toISOString()}`);
  }

  /**
   * 分享文件到系统面板：自检台演示件（cacheDir 落文本文件，自检台域
   * 演示数据）→ fileUri 真实 URI 入参 shareFiles（授读标志发起侧语义）。
   */
  private async shareFileToPanel(): Promise<void> {
    const sender: ShareOutGateway | null = this.shareSender;
    if (sender === null) {
      PocLog.append('page', '分享发起模块未初始化');
      return;
    }
    const context = this.getUIContext().getHostContext() as common.UIAbilityContext;
    const dir: string = `${context.cacheDir}/poc-share`;
    if (!fs.accessSync(dir)) {
      fs.mkdirSync(dir, true);
    }
    const name: string = `poc-share-${Date.now()}.txt`;
    const path: string = `${dir}/${name}`;
    const file: fs.File = fs.openSync(path,
      fs.OpenMode.READ_WRITE | fs.OpenMode.CREATE | fs.OpenMode.TRUNC);
    fs.writeSync(file.fd, 'AirLane PoC share file payload');
    fs.closeSync(file);
    const uri: string = fileUri.getUriFromPath(path);
    await sender.shareFiles([uri], 'text/plain');
  }

  private async startAll(): Promise<void> {
    if (this.busy) {
      return;
    }
    this.busy = true;
    try {
      if (!this.serverRunning) {
        const handler: PocIncomingHandler | null = this.incomingHandler;
        if (handler === null) {
          PocLog.append('page', '接收处理器未初始化');
        } else {
          await this.tlsServer.start(this.identity, handler, this.registry,
            (submittedPin: string | null): boolean => true,
            deviceInfo.productModel,
            (fingerprint: string, model: string, announce: boolean): string => {
              return deviceInfoToJson(makeOwnDeviceInfo(fingerprint, model, announce, POC_ALIAS, TRANSFER_PORT));
            },
            (line: string): void => {
              PocLog.append('tls-server', line);
            },
            null, null);
          this.serverRunning = this.tlsServer.isRunning();
        }
      }
      if (!this.running) {
        await this.multicast.start(this.identity, this.registry, deviceInfo.productModel,
          (fingerprint: string, model: string, announce: boolean): string => {
            return deviceInfoToJson(makeOwnDeviceInfo(fingerprint, model, announce, POC_ALIAS, TRANSFER_PORT));
          });
        this.running = this.multicast.isRunning();
      }
    } catch (err) {
      PocLog.append('page', `启动失败: ${(err as Error).message}`);
    } finally {
      this.busy = false;
    }
  }

  private stopAll(): void {
    this.multicast.stop();
    this.tlsServer.stop();
    this.webShareServer.stop().catch((err: Error): void => {
      PocLog.append('page', `Web 分享停止失败: ${err.message}`);
    });
    this.running = false;
    this.serverRunning = false;
    this.webShareRunning = false;
    this.announceCount = 0;
  }

  private async startWebShare(): Promise<void> {
    if (this.webShareRunning) {
      return;
    }
    try {
      await this.webShareServer.start();
      this.webShareRunning = this.webShareServer.isRunning();
    } catch (err) {
      PocLog.append('page', `Web 分享启动失败: ${(err as Error).message}`);
    }
  }

  private stopWebShare(): void {
    this.webShareServer.stop().catch((err: Error): void => {
      PocLog.append('page', `Web 分享停止失败: ${err.message}`);
    });
    this.webShareRunning = false;
  }

  /**
   * 状态机自检：9 态主线走查（事件流逐条入控制台），60% 写入落在
   * 100ms 节流窗内被吞、100% 满值立即发，终态后写入拒收示范。
   */
  private async runTransferMachineSelfCheck(): Promise<void> {
    if (this.busy) {
      return;
    }
    this.busy = true;
    try {
      const events: string[] = [];
      let progressEventCount: number = 0;
      const machine: TransferMachine = new TransferMachine('poc-selfcheck',
        (kind: TransferEventKind, sequence: number, payload: string): void => {
          events.push(`#${sequence} ${kind} ${payload}`);
          if (kind === TransferEventKind.TRANSFER_PROGRESS) {
            progressEventCount += 1;
          }
        }, null);
      machine.addFile('demo.txt', 'demo.txt');
      machine.transition(TransferSessionState.QUEUED);
      machine.transition(TransferSessionState.PREPARING);
      machine.transition(TransferSessionState.TRANSFERRING);
      machine.setFileProgress('demo.txt', 30);
      machine.setFileProgress('demo.txt', 60);
      machine.setFileProgress('demo.txt', 100);
      machine.completeFile('demo.txt');
      machine.finishCompleted();
      for (const line of events) {
        PocLog.append('transfer-sm', line);
      }
      let rejected: string = '';
      try {
        machine.setFileProgress('demo.txt', 50);
      } catch (err) {
        rejected = (err as Error).message;
      }
      PocLog.append('transfer-sm',
        `自检完成：终态 ${machine.sessionState()} 会话进度 ${machine.sessionProgress()} 共 ${events.length} 事件，` +
        `进度 3 写入→${progressEventCount} 事件（100ms 节流吞 ${3 - progressEventCount}）；终态后写入被拒：${rejected}`);
    } catch (err) {
      PocLog.append('transfer-sm', `自检异常: ${(err as Error).message}`);
    } finally {
      this.busy = false;
    }
  }

  /**
   * staging 自检：cacheDir 两件同名分片落盘——首件 finish 复算 sha256，
   * 次件以首件摘要为期望值（校验比对）且必然触发「stem (1).ext」冲突重命名。
   */
  private async runStagingSelfCheck(): Promise<void> {
    if (this.busy) {
      return;
    }
    this.busy = true;
    try {
      const context = this.getUIContext().getHostContext() as common.UIAbilityContext;
      const dir: string = `${context.cacheDir}/poc-staging-selfcheck`;
      const name: string = `selfcheck-${Date.now()}.txt`;
      const chunkHead: Uint8Array = pocEncodeUtf8('AirLane PoC staging ');
      const chunkTail: Uint8Array = pocEncodeUtf8('self-check payload');
      const env: DeviceStagingEnv = new DeviceStagingEnv();
      const first: Staging = new Staging(env);
      await first.openStaging(dir, name);
      await first.writeChunk(chunkHead);
      await first.writeChunk(chunkTail);
      const resultFirst: StagingResult = await first.finish(null);
      PocLog.append('staging',
        `首件 ${resultFirst.finalPath} renamed=${resultFirst.renamed} sha256=${resultFirst.sha256Hex.slice(0, 16)}…`);
      const second: Staging = new Staging(env);
      await second.openStaging(dir, name);
      await second.writeChunk(chunkHead);
      await second.writeChunk(chunkTail);
      const resultSecond: StagingResult = await second.finish(resultFirst.sha256Hex);
      PocLog.append('staging',
        `同名校验 ${resultSecond.finalPath} renamed=${resultSecond.renamed} ` +
        `sha256Matched=${resultSecond.sha256Matched}（期望 renamed=true / matched=true）`);
    } catch (err) {
      PocLog.append('staging', `自检异常: ${(err as Error).message}`);
    } finally {
      this.busy = false;
    }
  }

  private portValue(): number {
    const parsed: number = Number(this.portText);
    return Number.isFinite(parsed) && parsed > 0 && parsed < 65536 ? Math.floor(parsed) : TRANSFER_PORT;
  }

  /** 传输底座桥共享件取用（onEvent 扇出登记制——首次取用创建并登记自检事件监听）。 */
  private nativeBridge(): TransportBridgeFFI {
    if (this.nativeTransportBridge === null) {
      const bridge: TransportBridgeFFI = new TransportBridgeFFI();
      bridge.onEvent((event: TransportEvent): void => {
        this.nativeTransportEvents.push(event);
      });
      this.nativeTransportBridge = bridge;
    }
    return this.nativeTransportBridge;
  }

  /**
   * 传输底座（airlanetrans）载入自检：libairlanetrans.so import 载入、
   * onEvent 单 TSF 注册、setDebugLog(true) 往返一次收 log 事件（桩态即验
   * 载入与事件通路）。结果经 PocLog 与 hilog 双通道落痕。
   */
  private async runNativeTransportSelfCheck(): Promise<void> {
    const bridge: TransportBridgeFFI = this.nativeBridge();
    const baseline: number = this.nativeTransportEvents.length;
    bridge.setDebugLog(true);
    const deadline: number = Date.now() + 5000;
    while (this.nativeTransportEvents.length === baseline && Date.now() < deadline) {
      await new Promise<void>((resolve: () => void) => {
        setTimeout(resolve, 20);
      });
    }
    let logArrived: boolean = false;
    for (let i = baseline; i < this.nativeTransportEvents.length; i++) {
      const event: TransportEvent = this.nativeTransportEvents[i];
      if (event.kind === 'log') {
        logArrived = true;
        PocLog.append('trans', `log 事件: ${event.line}`);
      }
    }
    if (!logArrived) {
      console.error('airlanetrans-smoke fail: log 事件未到达（TSF 通路未通）');
      throw new Error('log 事件未到达（TSF 通路未通）');
    }
    console.info(`airlanetrans-smoke ok: log 事件往返（累计 ${this.nativeTransportEvents.length} 条）`);
    PocLog.append('trans', `native 桥载入自检通过（log 事件往返，累计 ${this.nativeTransportEvents.length} 条）`);
  }

  /**
   * 传输底座起停往返自检（五步停止序列设备面）：startServer（真监听）→
   * setDebugLog 往返→stopServer→二次 startServer（TSF 注册复用＋线程/表
   * 复位）→stopServer；全程 serverFatal 判零（含停止期 Accept 唤醒不判死）。
   * 证书取身份保险库现势（与生产同 issuer）。
   */
  private async runNativeServerLifecycleSelfCheck(): Promise<void> {
    const bridge: TransportBridgeFFI = this.nativeBridge();
    const vault: IdentityVault | null = this.identityVault;
    if (vault === null || vault.certPem === '' || vault.keyPem === '') {
      console.error('airlanetrans-lifecycle fail: 身份保险库未就绪（certPem/keyPem 缺席）');
      throw new Error('身份保险库未就绪（certPem/keyPem 缺席）');
    }
    const baseline: number = this.nativeTransportEvents.length;
    // 起停自检专用端口（避开发现+TLS 服务的 53317 占用——自检验证生命周期
    // 而非协议流量）
    const config: TransportServerConfig = {
      certPem: vault.certPem,
      keyPem: vault.keyPem,
      port: 45317
    };
    await bridge.startServer(config);
    bridge.setDebugLog(true);
    const deadline: number = Date.now() + 5000;
    while (this.nativeTransportEvents.length === baseline && Date.now() < deadline) {
      await new Promise<void>((resolve: () => void) => {
        setTimeout(resolve, 20);
      });
    }
    bridge.stopServer();
    await bridge.startServer(config);
    bridge.stopServer();
    let fatalCount: number = 0;
    let fatalText: string = '';
    for (let i = baseline; i < this.nativeTransportEvents.length; i++) {
      const event: TransportEvent = this.nativeTransportEvents[i];
      if (event.kind === 'serverFatal') {
        fatalCount += 1;
        fatalText = event.errorText;
      }
    }
    if (fatalCount > 0) {
      console.error(`airlanetrans-lifecycle fail: serverFatal ${fatalCount} 次（${fatalText}）`);
      throw new Error(`serverFatal ${fatalCount} 次: ${fatalText}`);
    }
    console.info('airlanetrans-lifecycle ok: 起停往返零 serverFatal');
    PocLog.append('trans', '起停往返自检通过（二次 startServer，serverFatal=0）');
  }

  /**
   * 传输底座 errno 分族矩阵自检（testRunner 设备载体）：ECONNREFUSED/
   * EPIPE/EACCES/EMFILE 各族经 NetSyscall 传播为 -errno 的设备面回归，任一
   * 条目不 ok 即自检失败（结果逐条 PocLog 落痕）。
   */
  private runNativeErrnoMatrixSelfCheck(): Promise<void> {
    const bridge: TransportBridgeFFI = this.nativeBridge();
    const entries: TransportErrnoMatrixEntry[] = bridge.testRunner();
    let failed: number = 0;
    for (const entry of entries) {
      if (!entry.ok) {
        failed += 1;
      }
      const line = `errno 矩阵 ${entry.name}: ${entry.ok ? 'ok' : `失败 ${entry.errorText}`}`;
      PocLog.append('trans', line);
      console.info(`airlanetrans-errno entry: ${entry.name} ok=${entry.ok} ${entry.errorText}`);
    }
    if (failed > 0) {
      console.error(`airlanetrans-errno fail: ${failed}/${entries.length} 条目不 ok`);
      throw new Error(`errno 分族矩阵 ${failed}/${entries.length} 条目不 ok`);
    }
    console.info(`airlanetrans-errno ok: ${entries.length} 条全绿`);
    PocLog.append('trans', `errno 分族矩阵自检通过（${entries.length} 条全绿）`);
    return Promise.resolve();
  }

  private selectedPeerFingerprint(): string {
    for (const peer of this.peers) {
      if (peer.address === this.host) {
        return peer.info.fingerprint;
      }
    }
    return '';
  }

  private logResult(label: string, result: ExchangeOutcome): void {
    PocLog.append('page',
      `${label} ${result.ok ? 'ok' : '失败'} fp=${result.fingerprintHex.slice(0, 8)}… matches=${result.fingerprintMatches}`);
    if (result.ok) {
      PocLog.append('page', `resp: ${result.responseText.slice(0, 200)}`);
    } else if (result.errorText !== '') {
      PocLog.append('page', `err: ${result.errorText}`);
    }
  }

  private async runFetchInfo(): Promise<void> {
    if (this.busy) {
      return;
    }
    this.busy = true;
    try {
      const result: ExchangeOutcome = await this.outbound.fetchInfo(this.host, this.portValue(),
        this.selectedPeerFingerprint());
      this.logResult('底座 GET /info', result);
    } catch (err) {
      PocLog.append('page', `GET /info 异常: ${(err as Error).message}`);
    } finally {
      this.busy = false;
    }
  }

  private async runRegister(): Promise<void> {
    if (this.busy) {
      return;
    }
    this.busy = true;
    try {
      const own: DeviceInfo = makeOwnDeviceInfo(this.identity.fingerprintHex, deviceInfo.productModel, false,
        POC_ALIAS, TRANSFER_PORT);
      const result: ExchangeOutcome = await this.outbound.register(this.host, this.portValue(), own,
        this.selectedPeerFingerprint());
      this.logResult('底座 POST /register', result);
    } catch (err) {
      PocLog.append('page', `POST /register 异常: ${(err as Error).message}`);
    } finally {
      this.busy = false;
    }
  }

  /**
   * 组播 announce=true 对端的 register 回应（MulticastAnnouncer 注入回调）：
   * 钉扎期望=announce 自述指纹直传（设备表地址反查同地址多记录命中陈旧指纹），
   * 经 TLS 出站通道发 POST /register。
   */
  private async registerToPeer(address: string, port: number, own: DeviceInfo,
    expectedFp: string): Promise<void> {
    const result: ExchangeOutcome = await this.outbound.register(address, port, own, expectedFp);
    if (!result.ok) {
      PocLog.append('discovery', `回 register 失败 → ${address}:${port}: ${result.errorText}`);
    }
  }

  private async runHttpCompare(): Promise<void> {
    if (this.busy) {
      return;
    }
    this.busy = true;
    try {
      const context = this.getUIContext().getHostContext() as common.UIAbilityContext;
      const own: DeviceInfo = makeOwnDeviceInfo(this.identity.fingerprintHex, deviceInfo.productModel, false,
        POC_ALIAS, TRANSFER_PORT);
      const result: PocHttpCompareResult = await pocRegisterViaHttpModule(context, this.host, this.portValue(),
        this.identity, own);
      if (result.ok) {
        PocLog.append('page', `http 模块对照 register ${result.statusCode}: ${result.responseText.slice(0, 200)}`);
      } else {
        PocLog.append('page', `http 模块对照 register 预期失败: ${result.errorText}`);
      }
    } catch (err) {
      PocLog.append('page', `http 模块对照异常: ${(err as Error).message}`);
    } finally {
      this.busy = false;
    }
  }

  /**
   * 预览引擎装配（开发验证面）：内存持久化三库+asset 空后端+真实出站 TLS
   * （loadPin=本次临时面优先→持久记忆）+真实组播（emulator addMembership
   * 缺陷→error 态容错锚）；serverStart 捕获会话生命周期钩子供接收流注入，
   * 不另起监听（避免与自检台服务器端口冲突）。
   */
  private async ensurePreviewEngine(): Promise<void> {
    if (this.previewEngine !== null) {
      return;
    }
    if (this.identity.fingerprintHex === '') {
      PocLog.append('preview', '身份未加载，预览引擎不可装配');
      return;
    }
    const context: common.UIAbilityContext = this.getUIContext().getHostContext() as common.UIAbilityContext;
    const registry: PeerRegistry = new PeerRegistry((): number => this.previewRegistryNow,
      this.identity.fingerprintHex);
    this.previewRegistry = registry;
    const hub: EventHub = new EventHub(null);
    this.previewHub = hub;
    const pinStore: AssetPinStore = new AssetPinStore(null);
    this.previewPinStore = pinStore;
    const sessionPin: PreviewSessionPin = new PreviewSessionPin();
    const sources: Map<string, string> = this.previewFileSources;
    const outbound: NativeOutboundClient = new NativeOutboundClient({
      bridge: this.nativeBridge(),
      identity: this.identity,
      ownInfo: (): DeviceInfo => makeOwnDeviceInfo(this.identity.fingerprintHex, deviceInfo.productModel,
        false, POC_ALIAS, TRANSFER_PORT),
      loadPin: (fingerprint: string): string | null => {
        const temp: string | null = sessionPin.resolve(fingerprint);
        return temp !== null ? temp : pinStore.load(fingerprint);
      },
      resolveSource: (fileId: string): string | null => {
        const uri: string | undefined = sources.get(fileId);
        if (uri === undefined) {
          return null;
        }
        return previewResolveSourcePath(uri);
      },
      readFileChunk: (fileId: string, offset: number, length: number): Promise<ArrayBuffer> => {
        const uri: string | undefined = sources.get(fileId);
        if (uri === undefined) {
          return Promise.reject(new Error('file_not_found'));
        }
        return previewReadChunk(uri, offset, length);
      },
      log: (line: string): void => {
        PocLog.append('preview-engine', line);
      },
      onUploadProgress: null
    });
    this.previewOutbound = outbound;
    const announcer: MulticastAnnouncer = new MulticastAnnouncer(
      (address: string, port: number, own: DeviceInfo, expectedFingerprint: string): Promise<void> => {
        return this.previewRegisterToPeer(address, port, own, expectedFingerprint);
      },
      (line: string): void => {
        PocLog.append('preview-discovery', line);
      });
    // 揭示网关结果桩（开发验证面：S02 揭示 Toast 三态渲染；真实跳转链挂真机 D6）
    const revealFace: RevealFace = new PreviewRevealFace((): RevealOutcome => this.previewRevealOutcome);
    const parts: EngineParts = {
      identity: this.identity,
      announcerStart: (): Promise<void> => {
        return announcer.start(this.identity, registry, deviceInfo.productModel,
          (fingerprint: string, model: string, announce: boolean): string => {
            return deviceInfoToJson(makeOwnDeviceInfo(fingerprint, model, announce, POC_ALIAS, TRANSFER_PORT));
          });
      },
      serverStart: (resolver: DecisionResolver,
        established: (sessionId: string, request: IncomingRequest) => void): Promise<void> => {
        this.previewEstablished = established;
        return Promise.resolve();
      },
      executor: outbound,
      registry: registry,
      hub: hub,
      history: new HistoryStore(null),
      notes: new PeerStore(null),
      settings: new SettingsStore(null),
      pinStore: pinStore,
      sessionPin: sessionPin,
      reveal: revealFace
    };
    const hooks: EngineHooks = {
      incomingDecide: (request: IncomingRequest): Promise<boolean | null> => {
        return Promise.resolve(true);
      },
      pinPrompt: (targetAlias: string, targetFingerprint: string): Promise<PinPromptOutcome | null> => {
        return Promise.resolve(null);
      }
    };
    const engine: EngineRuntime = new EngineRuntime(parts, hooks, null);
    engine.setStagingRoot(`${context.filesDir}/Download/AirLane`);
    engine.setRegisterProbe((address: string, port: number, own: DeviceInfo,
      expectedFingerprint: string): Promise<ExchangeOutcome> => {
      return outbound.register(address, port, own, expectedFingerprint);
    });
    engine.onSnapshot((snapshot: AppSnapshot): void => {
      if (!this.previewInjectMode) {
        this.previewModel.applySnapshot(snapshot);
      }
    });
    await engine.start();
    this.previewEngine = engine;
    this.previewDispatch = engine;
    this.previewModel.applySnapshot(engine.getSnapshot());
    this.previewEngineReady = true;
    PocLog.append('preview', `预览引擎就绪 status=${engine.status()} error=${engine.getSnapshot().runtimeError}`);
  }

  /** 预览组播 register 回应（钉扎期望=announce 自述指纹直传）。 */
  private async previewRegisterToPeer(address: string, port: number, own: DeviceInfo,
    expectedFp: string): Promise<void> {
    const outbound: NativeOutboundClient | null = this.previewOutbound;
    if (outbound === null) {
      return;
    }
    const result: ExchangeOutcome = await outbound.register(address, port, own, expectedFp);
    if (!result.ok) {
      PocLog.append('preview-discovery', `回 register 失败 → ${address}:${port}: ${result.errorText}`);
    }
  }

  /** 发现链预览注入：registry 边界注入三设备（在线收藏信任/在线/离线收藏）。 */
  private injectPreviewPeers(): void {
    const now: number = Date.now();
    this.previewRegistryNow = now;
    const mobile: DeviceInfo = {
      alias: 'Pixel 8', version: '2.2', deviceModel: 'Pixel 8', deviceType: 'mobile',
      fingerprint: 'preview-mobile', port: 53317, protocol: 'https', download: false, announce: false
    };
    this.previewRegistry.upsert(mobile, '192.168.1.21');
    this.previewRegistry.setTrusted('preview-mobile', true);
    this.previewRegistry.setFavorite('preview-mobile', true);
    const desktop: DeviceInfo = {
      alias: 'ARM Mac', version: '2.2', deviceModel: 'MacBook Pro', deviceType: 'desktop',
      fingerprint: 'preview-desktop', port: 53317, protocol: 'https', download: false, announce: false
    };
    this.previewRegistry.upsert(desktop, '192.168.1.22');
    const phone2: DeviceInfo = {
      alias: 'iPhone 15', version: '2.2', deviceModel: 'iPhone 15', deviceType: 'mobile',
      fingerprint: 'preview-phone2', port: 53317, protocol: 'https', download: false, announce: false
    };
    this.previewRegistry.upsert(phone2, '192.168.1.24');
    const tablet2: DeviceInfo = {
      alias: 'Galaxy Tab', version: '2.2', deviceModel: 'Galaxy Tab S9', deviceType: 'tablet',
      fingerprint: 'preview-tablet2', port: 53317, protocol: 'https', download: false, announce: false
    };
    this.previewRegistry.upsert(tablet2, '192.168.1.25');
    this.previewRegistryNow = now - 100000;
    const tablet: DeviceInfo = {
      alias: 'MatePad', version: '2.2', deviceModel: 'MatePad Pro', deviceType: 'tablet',
      fingerprint: 'preview-tablet', port: 53317, protocol: 'https', download: false, announce: false
    };
    this.previewRegistry.upsert(tablet, '192.168.1.23');
    this.previewRegistry.setFavorite('preview-tablet', true);
    this.previewRegistryNow = now;
    this.previewHub.emit(EventKind.PEERS_CHANGED, 'peer:preview:injected');
    PocLog.append('preview', '设备集注入完成（在线×2 收藏置顶/离线×1 沉底）');
  }

  private setPreviewGate(gate: AccessGate): void {
    const dispatch: AppDispatch | null = this.previewDispatch;
    if (dispatch !== null) {
      dispatch.setGate(gate);
      PocLog.append('preview', `门卫档切换 ${gate}`);
    }
  }

  private openPreviewPage(page: string): void {
    this.ensurePreviewEngine().then((): void => {
      this.previewPage = page;
    });
  }

  /**
   * 接收流预览注入（服务器回调边界）：onSessionEstablished 钩子驱动真实协调器
   * beginSession 机器登记→快照 incoming 投影。接收流 emulator 不可达
   * （TLSSocketServer connect 缺陷），此注入走真实状态机/快照链非 UI 假数据。
   */
  private injectReceiveSession(): void {
    const established: ((sessionId: string, request: IncomingRequest) => void) | null = this.previewEstablished;
    if (established === null) {
      PocLog.append('preview', '接收钩子未就绪（先开预览引擎）');
      return;
    }
    const sessionId: string = generateToken();
    this.previewReceiveSessionId = sessionId;
    this.previewReceiveProgress = 0;
    this.previewSavedRef.items = [];
    this.previewReceiveRace = false;
    established(sessionId, this.previewRequest);
    this.previewPage = 'receive';
    PocLog.append('preview', `接收会话注入 ${sessionId}`);
  }

  /**
   * 接受-超时竞态死页注入（开发验证面）：仅开 S06 不建立会话（request 置空，
   * 指纹空无活跃投影无历史终态可匹配）——等待窗届满兜底自动回退 DonePage 失败态。
   */
  private injectReceiveRace(): void {
    this.ensurePreviewEngine().then((): void => {
      this.previewReceiveSessionId = generateToken();
      this.previewReceiveProgress = 0;
      this.previewSavedRef.items = [];
      this.previewReceiveRace = true;
      this.previewPage = 'receive';
      PocLog.append('preview', `接收竞态死页注入 ${this.previewReceiveSessionId}（等待窗届满自动回退失败态）`);
    });
  }

  /**
   * 接收回链导航去重走查（开发验证面）：注入活跃接收会话（不切页）后经导航意图
   * 推 S06——连续触发栈顶已在则原位替换不叠 push（通知体已推 S06 再点接受同形）。
   */
  private walkthroughReceiveNav(): void {
    this.ensurePreviewEngine().then((): void => {
      const established: ((sessionId: string, request: IncomingRequest) => void) | null = this.previewEstablished;
      if (established === null) {
        PocLog.append('preview', '接收钩子未就绪（先开预览引擎）');
        return;
      }
      const sessionId: string = generateToken();
      this.previewReceiveSessionId = sessionId;
      this.previewReceiveProgress = 0;
      this.previewSavedRef.items = [];
      this.previewReceiveRace = false;
      established(sessionId, this.previewRequest);
      const intent: NavIntent = { route: 'receive', sessionId: sessionId };
      this.previewModel.requestNavigation(intent);
      PocLog.append('preview', `回链S06导航意图 ${sessionId}（栈顶已在则替换不叠 push）`);
    });
  }

  /** 接收进度推进：逐文件 onProgress（真实机器懒迁移+进度事件→快照刷新）。 */
  private advanceReceive(): void {
    const engine: EngineRuntime | null = this.previewEngine;
    if (engine === null) {
      return;
    }
    const handler = engine.receiveHandler();
    if (handler === null) {
      return;
    }
    this.previewReceiveProgress = Math.min(this.previewReceiveProgress + 20, 100);
    for (const file of this.previewRequest.files) {
      handler.onProgress(this.previewReceiveSessionId, file.id, this.previewReceiveProgress);
    }
  }

  /** 接收完成注入：saved 摘要（首文件冲突重命名终名）→onCompleted 入史→S07。 */
  private completeReceive(): void {
    const engine: EngineRuntime | null = this.previewEngine;
    if (engine === null) {
      return;
    }
    const handler = engine.receiveHandler();
    if (handler === null) {
      return;
    }
    const context: common.UIAbilityContext = this.getUIContext().getHostContext() as common.UIAbilityContext;
    const dir: string = `${context.filesDir}/Download/AirLane`;
    const saved: SavedFileSummary[] = [];
    for (let i = 0; i < this.previewRequest.files.length; i++) {
      const file: FileMetadata = this.previewRequest.files[i];
      const finalName: string = i === 0 ? file.fileName.replace('.jpg', ' (1).jpg') : file.fileName;
      saved.push({
        fileId: file.id,
        fileName: file.fileName,
        finalPath: `${dir}/${finalName}`,
        size: file.size,
        sha256Hex: ''
      });
    }
    this.previewSavedRef.items = saved;
    handler.onCompleted(this.previewReceiveSessionId, saved);
    PocLog.append('preview', `接收完成注入（首文件重命名 ${saved[0].fileName} → ${basenameOf(saved[0].finalPath)}）`);
  }

  /** 接收失败注入：onFailed reason 透传→S07 失败态。 */
  private failReceive(): void {
    const engine: EngineRuntime | null = this.previewEngine;
    if (engine === null) {
      return;
    }
    const handler = engine.receiveHandler();
    if (handler !== null) {
      handler.onFailed(this.previewReceiveSessionId, 'sha256_mismatch');
    }
  }

  /**
   * 历史种子（开发验证面）：接收三态+剪贴板形态记录经真实协调器入史链
   * （beginSession→终态回调→historyEntriesFromIncoming→镜像+落库）。
   * 产品历史页零种子——种子入口仅存于自检台域。
   */
  private seedHistory(): void {
    const engine: EngineRuntime | null = this.previewEngine;
    const established: ((sessionId: string, request: IncomingRequest) => void) | null = this.previewEstablished;
    if (engine === null || established === null) {
      PocLog.append('preview', '预览引擎未就绪，历史种子不可注入');
      return;
    }
    const handler = engine.receiveHandler();
    if (handler === null) {
      return;
    }
    const context: common.UIAbilityContext = this.getUIContext().getHostContext() as common.UIAbilityContext;
    const dir: string = `${context.filesDir}/Download/AirLane`;
    // 完成态：8 文件覆盖图片/文档/文本/视频/压缩包/未匹配扩展（mp3/csv）
    const completedId: string = generateToken();
    established(completedId, this.previewRequest);
    const saved: SavedFileSummary[] = [];
    for (const file of this.previewRequest.files) {
      saved.push({ fileId: file.id, fileName: file.fileName, finalPath: `${dir}/${file.fileName}`,
        size: file.size, sha256Hex: '' });
    }
    handler.onCompleted(completedId, saved);
    // 失败态：单文件 sha256_mismatch（原因展开行验证面）
    const failRequest: IncomingRequest = {
      sender: this.previewRequest.sender,
      remoteAddress: this.previewRequest.remoteAddress,
      files: [makeFileMetadata('seed-fail-1', 'broken.jpg', 4096, 'image/jpeg', null, null)],
      submittedPin: null
    };
    const failedId: string = generateToken();
    established(failedId, failRequest);
    handler.onFailed(failedId, 'sha256_mismatch');
    // 取消态：单文件
    const cancelRequest: IncomingRequest = {
      sender: this.previewRequest.sender,
      remoteAddress: this.previewRequest.remoteAddress,
      files: [makeFileMetadata('seed-cancel-1', 'draft.txt', 512, 'text/plain', null, null)],
      submittedPin: null
    };
    const cancelledId: string = generateToken();
    established(cancelledId, cancelRequest);
    handler.onCancelled(cancelledId);
    // 剪贴板形态：clipboard.txt 前缀命中类型 chip
    const clipRequest: IncomingRequest = {
      sender: this.previewRequest.sender,
      remoteAddress: this.previewRequest.remoteAddress,
      files: [makeFileMetadata('seed-clip-1', 'clipboard.txt', 128, 'text/plain', null, '剪贴板文本样例')],
      submittedPin: null
    };
    const clipId: string = generateToken();
    established(clipId, clipRequest);
    handler.onCompleted(clipId, [{ fileId: 'seed-clip-1', fileName: 'clipboard.txt',
      finalPath: `${dir}/clipboard.txt`, size: 128, sha256Hex: '' }]);
    // 拒绝态：单文件 declined 纯历史无会话（徽章「已拒绝」语义验证面）
    const declinedRequest: IncomingRequest = {
      sender: this.previewRequest.sender,
      remoteAddress: this.previewRequest.remoteAddress,
      files: [makeFileMetadata('seed-declined-1', 'rejected.jpg', 2048, 'image/jpeg', null, null)],
      submittedPin: null
    };
    handler.recordDeclined(declinedRequest, 'declined');
    PocLog.append('preview', '历史种子注入：接收完成×9/失败×1/取消×1/拒绝×1（含 clipboard.txt）');
  }

  /**
   * PIN 记忆种子（开发验证面）：对端记忆按指纹入缓存（值占位串，永不显示）+
   * config 事件驱动快照刷新（S03 右值/S09 记忆组/S08 已记住态验证面）。
   */
  private seedPeerPin(): void {
    const pinStore: AssetPinStore | null = this.previewPinStore;
    if (pinStore === null) {
      PocLog.append('preview', '预览引擎未就绪，PIN 记忆种子不可注入');
      return;
    }
    pinStore.save('preview-mobile', 'pin-stub');
    this.previewHub.emit(EventKind.CONFIG_CHANGED, 'config:peerpin:preview-mobile');
    PocLog.append('preview', 'PIN 记忆种子注入 preview-mobile（值不入日志）');
  }

  /**
   * Web 分享开态种子（开发验证面）：预览引擎设置 webShare=true+令牌测试桩
   * （S08 地址行/S11 四卡渲染验证面；预览引擎无 webShare 件，saveSettings
   * 启停联动 face null 跳过零监听副作用）。种子入口仅存自检台域。
   */
  private seedWebShare(): void {
    const dispatch: AppDispatch | null = this.previewDispatch;
    if (dispatch === null) {
      PocLog.append('preview', '预览引擎未就绪，Web 分享种子不可注入');
      return;
    }
    const base: SettingsSnapshot = dispatch.settings();
    const next: SettingsSnapshot = {
      gate: base.gate,
      notifyRequest: base.notifyRequest,
      notifyComplete: base.notifyComplete,
      notifyFail: base.notifyFail,
      alias: base.alias,
      language: base.language,
      clipboardTextSync: base.clipboardTextSync ?? true,
      clipboardImageSync: base.clipboardImageSync ?? true,
      clipboardTarget: base.clipboardTarget ?? '',
      screenshotWatch: base.screenshotWatch ?? false,
      screenshotTarget: base.screenshotTarget ?? '',
      screenshotRules: base.screenshotRules ?? [],
      webShare: true,
      webShareToken: 'abcd2345',
      publicDownloadUri: base.publicDownloadUri ?? ''
    };
    dispatch.saveSettings(next);
    PocLog.append('preview', 'Web 分享开态种子注入（令牌测试桩，值不入日志）');
  }

  /**
   * 停机坪存档 URI 种子（开发验证面）：预览引擎设置 publicDownloadUri 测试桩
   * （S03 落地目录行目录名+待激活副行渲染验证面；预览引擎无 publicDir 件，
   * 激活态如实呈现待前台激活）。真实 DOWNLOAD 模式静默取目录挂真机/模拟器
   * 实证。种子入口仅存自检台域。
   */
  private seedDownloadDir(): void {
    const dispatch: AppDispatch | null = this.previewDispatch;
    if (dispatch === null) {
      PocLog.append('preview', '预览引擎未就绪，授权目录种子不可注入');
      return;
    }
    const base: SettingsSnapshot = dispatch.settings();
    const next: SettingsSnapshot = {
      gate: base.gate,
      notifyRequest: base.notifyRequest,
      notifyComplete: base.notifyComplete,
      notifyFail: base.notifyFail,
      alias: base.alias,
      language: base.language,
      clipboardTextSync: base.clipboardTextSync ?? true,
      clipboardImageSync: base.clipboardImageSync ?? true,
      clipboardTarget: base.clipboardTarget ?? '',
      screenshotWatch: base.screenshotWatch ?? false,
      screenshotTarget: base.screenshotTarget ?? '',
      screenshotRules: base.screenshotRules ?? [],
      webShare: base.webShare ?? false,
      webShareToken: base.webShareToken ?? '',
      publicDownloadUri: 'file://docs/storage/Users/currentUser/Download/com.believems.hmos.airlane'
    };
    dispatch.saveSettings(next);
    PocLog.append('preview', '授权目录 URI 种子注入（测试桩，未激活态）');
  }

  /**
   * 截图排除活动记录种子（开发验证面）：经引擎 recordScreenshotExcluded 真实
   * 入史链（outgoing/cancelled/screenshot_excluded）——S02 灰徽章+副行「截图监视·
   * 命中排除规则」+重试钮 terminalState 门槛排除验证面。种子入口仅存自检台域。
   */
  private seedScreenshotExcluded(): void {
    const dispatch: AppDispatch | null = this.previewDispatch;
    if (dispatch === null) {
      PocLog.append('preview', '预览引擎未就绪，截图排除种子不可注入');
      return;
    }
    const hit: ScreenshotHit = {
      uri: 'file://media/Photo/123/IMG_123.png',
      displayName: 'Screenshot_20261222_120000.png',
      size: 245760
    };
    dispatch.recordScreenshotExcluded(hit);
    PocLog.append('preview', '截图排除活动记录种子注入（outgoing/cancelled/screenshot_excluded）');
  }

  /**
   * 出站失败种子（开发验证面）：真实出站到不可达端口→connection_lost 失败
   * 终态入史+可重试规格入表（历史页出站失败行重试钮可达性验证面）。
   */
  private seedOutboundFailure(): void {
    const dispatch: AppDispatch | null = this.previewDispatch;
    if (dispatch === null) {
      PocLog.append('preview', '预览引擎未就绪，出站失败种子不可注入');
      return;
    }
    const context: common.UIAbilityContext = this.getUIContext().getHostContext() as common.UIAbilityContext;
    const spec: OutboundSpec = {
      targetFingerprint: 'preview-desktop',
      targetAlias: 'ARM Mac',
      targetAddress: '127.0.0.1',
      targetPort: 9,
      files: [makeFileMetadata('seed-out-1', 'report.pdf', 2048, 'application/pdf', null, null)],
      pinPromptPolicy: PinPromptPolicy.FAIL_FAST
    };
    const sources: Record<string, string> = { 'seed-out-1': `${context.filesDir}/seed-out-1.pdf` };
    const sessionId: string = dispatch.sendOutbound(spec, sources);
    PocLog.append('preview', `出站失败种子入队 ${sessionId}（127.0.0.1:9 不可达→connection_lost）`);
  }

  /**
   * 剪贴板导入态预览注入（开发验证面）：假导入态种子仅存自检台域——文本样例
   * 直接构造导入结果；图片经 createPixelMapFromPixels→PNG 打包落 cacheDir
   * （预览卡 Image(path) 缩略数据源）。产品剪贴板面板零种子。
   */
  private injectClipboardPreview(kind: 'text' | 'image' | 'empty'): void {
    this.ensurePreviewEngine().then((): void => {
      if (kind === 'empty') {
        const seed: ComposeClipboardSeed = { text: null, image: null };
        this.previewClipboardSeed = seed;
        this.previewPage = 'compose';
        PocLog.append('preview', '剪贴板未导入态注入（摘要占位+发送禁用验证面）');
        return;
      }
      if (kind === 'text') {
        const text: string = '剪贴板文本预览样例——粘贴导入后呈现于预览卡，超长内容截断呈现。';
        const seed: ComposeClipboardSeed = {
          text: { ok: true, text: text, byteLength: pocEncodeUtf8(text).byteLength, rejectReason: '' },
          image: null
        };
        this.previewClipboardSeed = seed;
        this.previewPage = 'compose';
        PocLog.append('preview', '剪贴板文本导入态注入（预览卡+摘要第三形态+发送使能）');
        return;
      }
      const context = this.getUIContext().getHostContext() as common.UIAbilityContext;
      const width: number = 96;
      const height: number = 64;
      const pixels: ArrayBuffer = new ArrayBuffer(width * height * 4);
      const view: Uint8Array = new Uint8Array(pixels);
      for (let i = 0; i < width * height; i++) {
        view[i * 4] = 138;
        view[i * 4 + 1] = 99;
        view[i * 4 + 2] = 244;
        view[i * 4 + 3] = 255;
      }
      const options: image.InitializationOptions = {
        size: { width: width, height: height },
        pixelFormat: image.PixelMapFormat.RGBA_8888
      };
      const pixelMap: image.PixelMap = image.createPixelMapFromPixelsSync(pixels, options);
      const packer: image.ImagePacker = image.createImagePacker();
      const packing: image.PackingOption = { format: 'image/png', quality: 100 };
      packer.packing(pixelMap, packing).then((packed: ArrayBuffer): void => {
        const path: string = `${context.cacheDir}/preview-clipboard.png`;
        const file: fs.File = fs.openSync(path, fs.OpenMode.READ_WRITE | fs.OpenMode.CREATE | fs.OpenMode.TRUNC);
        fs.writeSync(file.fd, packed);
        fs.closeSync(file);
        const size: number = fs.statSync(path).size;
        const seed: ComposeClipboardSeed = {
          text: null,
          image: { ok: true, path: path, size: size, width: width, height: height, rejectReason: '' }
        };
        this.previewClipboardSeed = seed;
        this.previewPage = 'compose';
        PocLog.append('preview', `剪贴板图片导入态注入（PNG ${size} 字节落盘→预览卡缩略）`);
      }).catch((err: Error): void => {
        PocLog.append('preview', `剪贴板图片种子打包失败: ${err.message}`);
      }).then(async (): Promise<void> => {
        await packer.release();
        await pixelMap.release();
      });
    });
  }

  /**
   * S07 剪贴板完成态预览注入（开发验证面）：假写回态种子仅存自检台域——
   * DoneNavParam.clipboard 携 kind+预览（文本样例截断/图片空预览），收向完成态。
   * 产品 S07 零种子——写回完成态由 AppHost 真实写回事件簿记透传。
   */
  private injectDoneClipboard(kind: 'text' | 'image'): void {
    this.ensurePreviewEngine().then((): void => {
      const previewText: string = kind === 'text' ?
        '剪贴板文本预览样例——收向写回完成后呈现于完成态扩展块，超长内容截断呈现。' : '';
      const clipboard: DoneClipboardInfo = { kind: kind, previewText: previewText };
      const param: DoneNavParam = {
        direction: 'incoming',
        outcome: 'completed',
        peerAlias: 'Pixel 8',
        failureReason: '',
        fileCount: 1,
        saved: [],
        retry: null,
        clipboard: clipboard
      };
      this.previewDoneParam = param;
      this.previewPage = 'done';
      PocLog.append('preview', `剪贴板完成态注入（${kind} 紫徽章+蓝对勾+扩展块）`);
    });
  }

  /**
   * 剪贴板写回事件注入（产品引擎真实事件总线）：clipboard:written:text 经文法
   * 入 hub→AppHost hubHandler 前缀分发→前台应用内通知卡（回产品页观察 4.6s 消隐）。
   */
  private walkthroughClipboardWritten(): void {
    const host: AppHost | null = AppHost.current();
    if (host === null) {
      PocLog.append('walkthrough', '产品总装未挂载');
      return;
    }
    host.engineHub().emit(EventKind.TRANSFER_CHANGED, 'clipboard:written:text');
    PocLog.append('walkthrough', '剪贴板写回事件注入 clipboard:written:text（回产品页观察通知卡）');
  }

  /**
   * 剪贴板写回延迟注入（后台系统通知通道验证面）：4s 后 emit——点击后按 Home
   * 退后台，事件落定时 foregroundValue=false→AppHost 走 NotifyGateway 系统通知
   * （publishTransferResult 既有公开面）。仅自检台域验证用延迟。
   */
  private walkthroughClipboardWrittenDelayed(): void {
    const host: AppHost | null = AppHost.current();
    if (host === null) {
      PocLog.append('walkthrough', '产品总装未挂载');
      return;
    }
    setTimeout((): void => {
      host.engineHub().emit(EventKind.TRANSFER_CHANGED, 'clipboard:written:text');
      PocLog.append('walkthrough', '剪贴板写回延迟事件落定（后台态应走系统通知）');
    }, 4000);
    PocLog.append('walkthrough', '剪贴板写回延迟注入已起（4s 内按 Home 退后台验系统通知）');
  }

  /**
   * Web 访客上传事件注入（产品引擎真实事件总线）：web:visitor:<ip>:uploaded:1
   * 经文法入 hub→AppHost 前缀分发→前台 Web 请求通知卡（A 稿 5.7 文案例）。
   */
  private walkthroughWebVisitor(): void {
    const host: AppHost | null = AppHost.current();
    if (host === null) {
      PocLog.append('walkthrough', '产品总装未挂载');
      return;
    }
    host.engineHub().emit(EventKind.TRANSFER_CHANGED, 'web:visitor:192.168.1.50:uploaded:1');
    PocLog.append('walkthrough', 'Web 访客事件注入 web:visitor:192.168.1.50:uploaded:1（回产品页观察通知卡）');
  }

  /**
   * 分享回链 want 注入（文本分支）：经 AppHost.handleWantRoute 真实 want 路由
   * （载荷键与 ShareReceiveAbility 写入同源）→compose 预置→S04 文本面板预填，
   * 目标待选（回产品页观察预置呈现）。
   */
  private walkthroughShareText(): void {
    const host: AppHost | null = AppHost.current();
    if (host === null) {
      PocLog.append('walkthrough', '产品总装未挂载');
      return;
    }
    const parameters: Record<string, Object> = {};
    parameters[WANT_ROUTE_KEY] = 'compose';
    parameters[AIRLANE_SHARE_TEXT] = '系统分享回链文本样例——分享面板投递后预填于发送页文本面板，目标待选。';
    host.handleWantRoute(parameters);
    PocLog.append('walkthrough', '分享回链 want 注入（文本）→S04 文本面板预填（回产品页观察）');
  }

  /**
   * 分享回链 want 注入（文件分支）：cacheDir 落演示文件（自检台域演示数据）→
   * fileUri 转 URI 经 handleWantRoute→compose 预置→S04 文件面板 fs.stat 预选
   * （默认勾选，回产品页观察预置呈现）。
   */
  private walkthroughShareFile(): void {
    const host: AppHost | null = AppHost.current();
    if (host === null) {
      PocLog.append('walkthrough', '产品总装未挂载');
      return;
    }
    const context = this.getUIContext().getHostContext() as common.UIAbilityContext;
    const path: string = `${context.cacheDir}/share-handoff-demo.txt`;
    const file: fs.File = fs.openSync(path, fs.OpenMode.CREATE | fs.OpenMode.READ_WRITE | fs.OpenMode.TRUNC);
    fs.writeSync(file.fd, 'AirLane 分享回链文件载荷样例。');
    fs.closeSync(file);
    const uri: string = fileUri.getUriFromPath(path);
    const parameters: Record<string, Object> = {};
    parameters[WANT_ROUTE_KEY] = 'compose';
    parameters[AIRLANE_SHARE_URIS] = uri;
    host.handleWantRoute(parameters);
    PocLog.append('walkthrough', `分享回链 want 注入（文件 ${uri}）→S04 文件面板预选（回产品页观察）`);
  }

  /**
   * Web Ask 决策链 fake 上传流（C4 消费面走查）：经产品 53319 真实 HTTP 门卫链路——
   * 开启分享+Ask 档→prepare-web-upload（合成 Web 对端未信任→AWAIT_DECISION 确认卡
   * 挂起，回产品页接受）→接受后无 S06 导航（web- 前缀判别·停留当前页）→upload 定长
   * body 推进→204 入史+访客通知卡。令牌仅入请求体/URL 不入日志（脱敏纪律）。
   * 模拟器无真实浏览器对端，本注入态验路由行为（协议面结论挂真机）。
   */
  private async walkthroughWebAsk(): Promise<void> {
    if (this.busy) {
      return;
    }
    const host: AppHost | null = AppHost.current();
    if (host === null || host.dispatch() === null) {
      PocLog.append('walkthrough', '产品总装未挂载');
      return;
    }
    this.busy = true;
    const dispatch: AppDispatch = host.dispatch() as AppDispatch;
    try {
      if (!(dispatch.settings().webShare ?? false)) {
        const outcome = await dispatch.toggleWebShare(true);
        if (!outcome.ok) {
          PocLog.append('walkthrough', `Web 分享开启失败: ${outcome.reason}`);
          return;
        }
      }
      dispatch.setGate(AccessGate.ASK);
      const token: string = dispatch.settings().webShareToken ?? '';
      const content: string = 'AirLane Web 访客 fake 上传流演示载荷（经门卫四档链路）。';
      const bytes: Uint8Array = pocEncodeUtf8(content);
      const prepBody: string = JSON.stringify({ fileName: 'web-visitor-demo.txt', size: bytes.byteLength, pin: token });
      PocLog.append('walkthrough', 'Web Ask fake 上传流：prepare-web-upload 发出（Ask 档决策挂起，回产品页 60s 内接受确认卡）');
      const prep: http.HttpResponse = await this.webAskRequest(
        'http://127.0.0.1:53319/api/localsend/v2/prepare-web-upload', 'application/json', prepBody);
      if (prep.responseCode !== 200) {
        PocLog.append('walkthrough', `Web Ask prepare 拒绝/超时: ${prep.responseCode}（拒绝/超时入史）`);
        return;
      }
      const resp: Record<string, Object> = JSON.parse(prep.result as string) as Record<string, Object>;
      const sessionId: string = resp['sessionId'] as string;
      const fileId: string = resp['fileId'] as string;
      const uploadToken: string = resp['token'] as string;
      PocLog.append('walkthrough', 'Web Ask 确认接受（无 S06 导航·停留当前页）→upload 推进');
      const uploadUrl: string =
        `http://127.0.0.1:53319/api/localsend/v2/upload?sessionId=${sessionId}&fileId=${fileId}&token=${uploadToken}`;
      const up: http.HttpResponse = await this.webAskRequest(uploadUrl, 'application/octet-stream', bytes.buffer);
      PocLog.append('walkthrough', `Web Ask fake 上传流完成: prepare=200 upload=${up.responseCode}（204=入史+访客通知卡）`);
    } catch (err) {
      PocLog.append('walkthrough', `Web Ask fake 上传流异常: ${(err as Error).message}`);
    } finally {
      this.busy = false;
    }
  }

  /** Web Ask fake 上传流 HTTP 请求（定长 body，Content-Length 由 http 模块自动附；超时窗覆盖 60s 决策）。 */
  private async webAskRequest(url: string, contentType: string, body: string | ArrayBuffer): Promise<http.HttpResponse> {
    const requester: http.HttpRequest = http.createHttp();
    try {
      const header: Record<string, string> = { 'Content-Type': contentType };
      const options: http.HttpRequestOptions = {
        method: http.RequestMethod.POST,
        header: header,
        extraData: body,
        expectDataType: http.HttpDataType.STRING,
        connectTimeout: 65000,
        readTimeout: 65000
      };
      return await requester.request(url, options);
    } finally {
      requester.destroy();
    }
  }

  build() {
    Stack() {
      Scroll() {
      Column({ space: 12 }) {
        Column({ space: 4 }) {
          Text('PoC 自检台：发现 + TLS + 传输引擎 + Web 分享 + 实况窗/后台/通知/卡片 + 剪贴板/截图 + 系统分享/QR')
            .fontSize(18)
            .fontWeight(FontWeight.Bold)
          Text(`指纹 ${this.identityFp === '' ? '未加载' : this.identityFp}`)
            .fontSize(10)
            .fontFamily('monospace')
        }
        .width('100%')
        .alignItems(HorizontalAlign.Start)

        Row({ space: 8 }) {
          Button(this.running ? '发现+TLS 服务运行中' : '启动发现+TLS 服务')
            .enabled(!this.running && !this.busy)
            .onClick(() => {
              this.startAll();
            })
          Button('全部停止')
            .enabled(this.running || this.serverRunning)
            .onClick(() => {
              this.stopAll();
            })
        }

        Text(`announce 已发 ${this.announceCount} 次 · 对端 ${this.peers.length} 台`)
          .fontSize(12)
        Column({ space: 2 }) {
          ForEach(this.peers, (peer: PeerRecord) => {
            Text(`${peer.info.alias} · ${peer.info.fingerprint.slice(0, 8)}… · ${peer.address}:${peer.info.port}`)
              .fontSize(10)
              .fontFamily('monospace')
          }, (peer: PeerRecord) => peer.info.fingerprint)
        }
        .width('100%')
        .alignItems(HorizontalAlign.Start)

        Divider()
        Text('出站验证').fontSize(14).fontWeight(FontWeight.Bold)
        Row({ space: 8 }) {
          TextInput({ placeholder: '对端 IP', text: this.host })
            .onChange((value: string) => {
              this.host = value;
            })
            .layoutWeight(1)
          TextInput({ placeholder: '端口', text: this.portText })
            .onChange((value: string) => {
              this.portText = value;
            })
            .width(90)
        }
        Row({ space: 8 }) {
          Button('底座 GET /info')
            .enabled(!this.busy)
            .onClick(() => {
              this.runFetchInfo();
            })
          Button('底座 POST /register')
            .enabled(!this.busy)
            .onClick(() => {
              this.runRegister();
            })
        }
        Row({ space: 8 }) {
          Button('http 模块对照 register')
            .enabled(!this.busy)
            .onClick(() => {
              this.runHttpCompare();
            })
        }

        Divider()
        Text('传输引擎自检').fontSize(14).fontWeight(FontWeight.Bold)
        Row({ space: 8 }) {
          Button('状态机 9 态走查')
            .enabled(!this.busy)
            .onClick(() => {
              this.runTransferMachineSelfCheck();
            })
          Button('staging 落盘自检')
            .enabled(!this.busy)
            .onClick(() => {
              this.runStagingSelfCheck();
            })
        }
        Text('状态机：事件流+100ms 节流+序号 · staging：cacheDir 同名双件→sha256 复算+冲突重命名')
          .fontSize(12)

        Divider()
        Text('传输底座（native 桥）').fontSize(14).fontWeight(FontWeight.Bold)
        Flex({ wrap: FlexWrap.Wrap }) {
          Button('native 桥载入自检')
            .margin({ right: 8, bottom: 8 })
            .enabled(!this.busy)
            .onClick(() => {
              this.runPocAction('native 桥载入自检', (): Promise<void> => this.runNativeTransportSelfCheck());
            })
          Button('errno 分族矩阵自检')
            .margin({ right: 8, bottom: 8 })
            .enabled(!this.busy)
            .onClick(() => {
              this.runPocAction('errno 分族矩阵自检', (): Promise<void> => this.runNativeErrnoMatrixSelfCheck());
            })
          Button('起停往返自检')
            .margin({ bottom: 8 })
            .enabled(!this.busy)
            .onClick(() => {
              this.runPocAction('起停往返自检', (): Promise<void> => this.runNativeServerLifecycleSelfCheck());
            })
        }
        Text('libairlanetrans.so 载入 · onEvent 单 TSF 注册 · setDebugLog 往返收 log 事件 · errno 分族矩阵（ECONNREFUSED/EPIPE/EACCES/EMFILE）')
          .fontSize(12)

        Divider()
        Text(`Web 分享 ${WEB_SHARE_PORT}`).fontSize(14).fontWeight(FontWeight.Bold)
        Row({ space: 8 }) {
          Button(this.webShareRunning ? 'Web 分享运行中' : '启动 Web 分享')
            .enabled(!this.webShareRunning)
            .onClick(() => {
              this.startWebShare();
            })
          Button('停止 Web 分享')
            .enabled(this.webShareRunning)
            .onClick(() => {
              this.stopWebShare();
            })
        }
        Text(`明文 TCP 0.0.0.0:${WEB_SHARE_PORT} · ` +
          `${this.webShareRunning ? '分享页/上传/下载路由' : '未启动'}`)
          .fontSize(12)

        Divider()
        Text('实况窗 / 长时任务 / 通知 / 服务卡片').fontSize(14).fontWeight(FontWeight.Bold)
        Row({ space: 8 }) {
          Button('申请通知权限')
            .enabled(!this.busy)
            .onClick(() => {
              this.runPocAction('通知权限申请', (): Promise<void> => this.requestNotifyEnable());
            })
          Button('发常驻通知')
            .enabled(!this.busy)
            .onClick(() => {
              this.runPocAction('常驻通知发布', (): Promise<void> => this.publishOngoingNotify());
            })
        }
        Row({ space: 8 }) {
          Button('发完成通知')
            .enabled(!this.busy)
            .onClick(() => {
              this.runPocAction('完成通知发布', (): Promise<void> => this.publishDoneNotify());
            })
          Button('撤销常驻通知')
            .enabled(!this.busy)
            .onClick(() => {
              this.runPocAction('常驻通知撤销', (): Promise<void> => this.cancelOngoingNotify());
            })
        }
        Row({ space: 8 }) {
          Button('启动长时任务+实况窗')
            .enabled(!this.busy && !this.liveViewRunning)
            .onClick(() => {
              this.runPocAction('长时任务+实况窗启动', (): Promise<void> => this.startLiveViewAndBgTask());
            })
          Button(`更新实况窗进度(${this.liveProgress}%)`)
            .enabled(!this.busy && this.liveViewRunning)
            .onClick(() => {
              this.runPocAction('实况窗进度更新', (): Promise<void> => this.updateLiveViewProgress());
            })
        }
        Row({ space: 8 }) {
          Button('停止实况窗+长时任务')
            .enabled(!this.busy && (this.liveViewRunning || this.bgTaskRunning))
            .onClick(() => {
              this.runPocAction('实况窗+长时任务停止', (): Promise<void> => this.stopLiveViewAndBgTask());
            })
          Button('推送服务卡片数据')
            .enabled(!this.busy)
            .onClick(() => {
              this.runPocAction('服务卡片推送', (): Promise<void> => this.pushFormCardData());
            })
        }
        Text('实况窗 1s 节流·100% 立即发 · 长时任务 DATA_TRANSFER · 卡片 2x2/2x4 桌面添加后推送')
          .fontSize(12)

        Divider()
        Text('卡片预览（2×2 / 2×4 产品卡渲染验证面）').fontSize(14).fontWeight(FontWeight.Bold)
        Row({ space: 8 }) {
          Button('零数据态')
            .onClick(() => {
              this.injectCardPreview(false);
            })
          Button('样例数据态')
            .onClick(() => {
              this.injectCardPreview(true);
            })
        }
        Row({ space: 12 }) {
          Column() {
            ServiceCard2x2()
          }
          .width(160)
          .height(160)
          .borderRadius(16)
          .clip(true)
          Column() {
            ServiceCard2x4()
          }
          .width(340)
          .height(160)
          .borderRadius(16)
          .clip(true)
        }
        Text('卡片宿主模拟器不拉起（FormExtension 平台缺陷）——桌面添加与点按回链挂真机')
          .fontSize(12)

        Divider()
        Text('一多断点注入（回产品页目验 sm/md/lg 三态）').fontSize(14).fontWeight(FontWeight.Bold)
        Row({ space: 8 }) {
          Button('sm')
            .onClick(() => {
              this.injectBreakpoint('sm');
            })
          Button('md')
            .onClick(() => {
              this.injectBreakpoint('md');
            })
          Button('lg')
            .onClick(() => {
              this.injectBreakpoint('lg');
            })
          Button('跟随窗口')
            .onClick(() => {
              this.injectBreakpoint('');
            })
        }
        Text('md 分栏 S01/S08 联动+S02 筛选右栏 · lg 侧边页签+全屏流限宽 ≤600vp · 往返切换态保持')
          .fontSize(12)

        Divider()
        Text('产品总装走查').fontSize(14).fontWeight(FontWeight.Bold)
        Row({ space: 8 }) {
          Button('确认卡挂起(60s)')
            .enabled(!this.busy)
            .onClick(() => {
              this.walkthroughConfirm();
            })
          Button('PIN 对话框挂起')
            .enabled(!this.busy)
            .onClick(() => {
              this.walkthroughPin();
            })
        }
        Row({ space: 8 }) {
          Button('拒收事件注入')
            .enabled(!this.busy)
            .onClick(() => {
              this.walkthroughReject();
            })
          Button('出站会话注入')
            .enabled(!this.busy)
            .onClick(() => {
              this.walkthroughOutbound();
            })
        }
        Row({ space: 8 }) {
          Button('剪贴板写回事件注入')
            .enabled(!this.busy)
            .onClick(() => {
              this.walkthroughClipboardWritten();
            })
          Button('Web访客事件注入')
            .enabled(!this.busy)
            .onClick(() => {
              this.walkthroughWebVisitor();
            })
        }
        Row({ space: 8 }) {
          Button('剪贴板延迟注入(后台)')
            .enabled(!this.busy)
            .onClick(() => {
              this.walkthroughClipboardWrittenDelayed();
            })
        }
        Row({ space: 8 }) {
          Button('分享回链(文本)')
            .enabled(!this.busy)
            .onClick(() => {
              this.walkthroughShareText();
            })
          Button('分享回链(文件)')
            .enabled(!this.busy)
            .onClick(() => {
              this.walkthroughShareFile();
            })
        }
        Row({ space: 8 }) {
          Button('Web Ask fake上传流')
            .enabled(!this.busy)
            .onClick(() => {
              this.walkthroughWebAsk();
            })
        }
        Text('经 AppHost 真实 UI 决策桥/引擎事件总线/dispatch 面注入 · 回产品页观察呈现 · PIN 值不入日志')
          .fontSize(12)
        Text('分享回链经 handleWantRoute 真实 want 路由→S04 预置 · Web Ask 经产品 53319 真实 HTTP 门卫链路（接受后无 S06 导航·上传推进）')
          .fontSize(12)

        Divider()
        Text('剪贴板 / 截图').fontSize(14).fontWeight(FontWeight.Bold)
        Row({ space: 8 }) {
          Button('粘贴导入文本')
            .enabled(!this.busy)
            .onClick(() => {
              this.runPocAction('粘贴导入文本', (): Promise<void> => this.pasteImportText());
            })
          Button('粘贴导入图片')
            .enabled(!this.busy)
            .onClick(() => {
              this.runPocAction('粘贴导入图片', (): Promise<void> => this.pasteImportImage());
            })
        }
        Row({ space: 8 }) {
          Button('写文本到剪贴板')
            .enabled(!this.busy)
            .onClick(() => {
              this.runPocAction('写剪贴板文本', (): Promise<void> => this.writeClipboardText());
            })
          Button('写图片到剪贴板')
            .enabled(!this.busy)
            .onClick(() => {
              this.runPocAction('写剪贴板图片', (): Promise<void> => this.writeClipboardImage());
            })
        }
        Row({ space: 8 }) {
          Button(this.clipboardWatching ? '剪贴板监听运行中' : '挂剪贴板监听')
            .enabled(!this.clipboardWatching)
            .onClick(() => {
              this.startClipboardWatching();
            })
          Button('撤剪贴板监听')
            .enabled(this.clipboardWatching)
            .onClick(() => {
              this.stopClipboardWatching();
            })
        }
        Row({ space: 8 }) {
          Button(this.screenshotRunning ? '截图监视运行中' : '启动截图监视')
            .enabled(!this.busy && !this.screenshotRunning)
            .onClick(() => {
              this.runPocAction('截图监视启动', (): Promise<void> => this.startScreenshotWatch());
            })
          Button('停止截图监视')
            .enabled(this.screenshotRunning)
            .onClick(() => {
              this.stopScreenshotWatch();
            })
        }
        Row({ space: 8 }) {
          Button('添加排除规则(Screenshot*)')
            .onClick(() => {
              this.addScreenshotExclude();
            })
          Button('移除排除规则(Screenshot*)')
            .onClick(() => {
              this.removeScreenshotExclude();
            })
        }
        Text(`截图监视 ${this.screenshotRunning ? '运行中' : '未启动'} · 排除规则 ${this.screenshotExcludeCount} 条 · ` +
          `最近命中 ${this.lastScreenshotHit === '' ? '无' : this.lastScreenshotHit}`)
          .fontSize(12)
        Text('剪贴板读写·64MB 预检·抑制/去重门在 runtime 写回编排 · 截图启动前申请 READ_IMAGEVIDEO+媒体库根订阅+新鲜度窗 60s（粒度/延迟/后台挂真机实测）')
          .fontSize(12)

        Divider()
        Text('系统分享 / QR').fontSize(14).fontWeight(FontWeight.Bold)
        Row({ space: 8 }) {
          TextInput({ placeholder: '本机 LAN IP', text: this.qrIp })
            .onChange((value: string) => {
              this.qrIp = value;
            })
            .layoutWeight(1)
          Button('生成 QR')
            .enabled(!this.busy)
            .onClick(() => {
              this.runPocAction('QR 生成', (): Promise<void> => this.generateQr());
            })
        }
        Canvas(this.qrContext)
          .width(200)
          .height(200)
          .onReady((): void => {
            this.qrCanvasReady = true;
            this.drawQr();
          })
        Text(this.qrUrl === '' ? 'QR 未生成' : `${this.qrUrl} · ${this.qrInfo}`)
          .fontSize(12)
        Row({ space: 8 }) {
          Button('分享文本到系统面板')
            .enabled(!this.busy)
            .onClick(() => {
              this.runPocAction('分享文本', (): Promise<void> => this.shareTextToPanel());
            })
          Button('分享文件到系统面板')
            .enabled(!this.busy)
            .onClick(() => {
              this.runPocAction('分享文件', (): Promise<void> => this.shareFileToPanel());
            })
        }
        Text('接收侧 ShareExtensionAbility 三载荷分流+主应用回链（授读转发） · 发起侧隐式 Want sendData · ' +
          'QR @ohos/qr-code-generator(MIT)（面板呈现/富类型差异/回链授读链挂真机实证）')
          .fontSize(12)

        Divider()
        Text('组件预览（视觉 token + 基础组件）').fontSize(14).fontWeight(FontWeight.Bold)
        Text('DeviceCard 三态：mobile 蓝/desktop 紫/tablet 绿 + 收藏/信任/PIN 徽标组合 + 在线圆点')
          .fontSize(12)
        DeviceCard({
          peer: this.previewPeerMobile, pinRemembered: true,
          onTap: (): void => { PocLog.append('preview', 'mobile 卡整卡点击'); },
          onInfo: (): void => { PocLog.append('preview', 'mobile 信息钮点击'); }
        })
        DeviceCard({
          peer: this.previewPeerDesktop, pinRemembered: false,
          onTap: (): void => { PocLog.append('preview', 'desktop 卡整卡点击'); },
          onInfo: (): void => { PocLog.append('preview', 'desktop 信息钮点击'); }
        })
        DeviceCard({
          peer: this.previewPeerTablet, pinRemembered: true,
          onTap: (): void => { PocLog.append('preview', 'tablet 卡整卡点击（离线）'); },
          onInfo: (): void => { PocLog.append('preview', 'tablet 信息钮点击'); }
        })
        Text('TransferBadge 四态：成功绿/失败红/取消灰/拒绝灰').fontSize(12)
        Row({ space: 8 }) {
          TransferBadge({ state: 'completed' })
          TransferBadge({ state: 'failed' })
          TransferBadge({ state: 'cancelled' })
          TransferBadge({ state: 'declined' })
        }
        Text(`ProgressTrack 定值 ${this.previewProgress}%（400ms 最短动画）+ 不定态`).fontSize(12)
        ProgressTrack({ progress: this.previewProgress })
        Row({ space: 8 }) {
          Button('进度 +30')
            .onClick(() => {
              this.previewProgress = Math.min(this.previewProgress + 30, 100);
            })
          Button('重置 0')
            .onClick(() => {
              this.previewProgress = 0;
            })
        }
        ProgressTrack({ indeterminate: true })

        Text('覆盖层组件族（接收确认/PIN/通用确认/改名/选择器/Toast/拒收气泡）').fontSize(12)
        Row({ space: 8 }) {
          Button('接收确认卡')
            .onClick(() => {
              this.previewOverlay = 'receiveConfirm';
            })
          Button('PIN 对话框')
            .onClick(() => {
              this.previewOverlay = 'peerPin';
            })
          Button('PIN 错误行')
            .onClick(() => {
              this.previewOverlay = 'peerPinError';
            })
        }
        Row({ space: 8 }) {
          Button('通用确认(危险红)')
            .onClick(() => {
              this.previewOverlay = 'confirm';
            })
          Button('改名(本机)')
            .onClick(() => {
              this.previewOverlay = 'renameSelf';
            })
          Button('改名(对端)')
            .onClick(() => {
              this.previewOverlay = 'renamePeer';
            })
        }
        Row({ space: 8 }) {
          Button('选择器(multi)')
            .onClick(() => {
              this.previewOverlay = 'pickerMulti';
            })
          Button('选择器(single)')
            .onClick(() => {
              this.previewOverlay = 'pickerSingle';
            })
        }
        Row({ space: 8 }) {
          Button('选择器(multi 空态)')
            .onClick(() => {
              this.previewOverlay = 'pickerMultiEmpty';
            })
          Button('选择器(single 空态)')
            .onClick(() => {
              this.previewOverlay = 'pickerSingleEmpty';
            })
        }
        Row({ space: 8 }) {
          Button('Toast(2.3s)')
            .onClick(() => {
              this.previewToasts = [...this.previewToasts, `操作已完成 ${this.previewToasts.length + 1}`];
            })
          Button('拒收气泡(5.2s)')
            .onClick(() => {
              this.previewBubbleAlias = 'Pixel 8';
            })
        }

        Divider()
        Text('页面预览（产品屏 + 装配接线 · 开发验证面）').fontSize(14).fontWeight(FontWeight.Bold)
        Text('预览引擎：内存持久化 + 真实出站 TLS（emulator 连接失败属预期容错）+ 组播容错锚；' +
          '接收流经服务器回调边界注入；不可达进度态走快照注入').fontSize(12)
        Row({ space: 8 }) {
          Button('S01 设备首页')
            .onClick(() => {
              this.openPreviewPage('home');
            })
          Button('注入设备集')
            .enabled(this.previewEngineReady)
            .onClick(() => {
              this.injectPreviewPeers();
            })
        }
        Row({ space: 8 }) {
          Button('S02 历史页')
            .onClick(() => {
              this.openPreviewPage('history');
            })
          Button('种子历史')
            .enabled(this.previewEngineReady)
            .onClick(() => {
              this.seedHistory();
            })
          Button('种子出站失败')
            .enabled(this.previewEngineReady)
            .onClick(() => {
              this.seedOutboundFailure();
            })
        }
        Row({ space: 8 }) {
          Button('种子截图排除')
            .enabled(this.previewEngineReady)
            .onClick(() => {
              this.seedScreenshotExcluded();
            })
          Button(`揭示桩:${this.previewRevealOutcome}`)
            .enabled(this.previewEngineReady)
            .onClick(() => {
              this.previewRevealOutcome = this.previewRevealOutcome === 'opened' ?
                'fellBackToManager' : (this.previewRevealOutcome === 'fellBackToManager' ?
                  'unavailable' : 'opened');
              PocLog.append('preview', `揭示结果桩切换 ${this.previewRevealOutcome}`);
            })
        }
        Row({ space: 8 }) {
          Button('S03 设置页')
            .onClick(() => {
              this.openPreviewPage('settings');
            })
          Button('种子PIN记忆')
            .enabled(this.previewEngineReady)
            .onClick(() => {
              this.seedPeerPin();
            })
          Button('种子Web分享开')
            .enabled(this.previewEngineReady)
            .onClick(() => {
              this.seedWebShare();
            })
        }
        Row({ space: 8 }) {
          Button('种子授权目录')
            .enabled(this.previewEngineReady)
            .onClick(() => {
              this.seedDownloadDir();
            })
        }
        Row({ space: 8 }) {
          Button('S04 剪贴板文本态')
            .onClick(() => {
              this.injectClipboardPreview('text');
            })
          Button('S04 剪贴板图片态')
            .onClick(() => {
              this.injectClipboardPreview('image');
            })
        }
        Row({ space: 8 }) {
          Button('S07 剪贴板文本态')
            .onClick(() => {
              this.injectDoneClipboard('text');
            })
          Button('S07 剪贴板图片态')
            .onClick(() => {
              this.injectDoneClipboard('image');
            })
        }
        Row({ space: 8 }) {
          Button('S04 剪贴板未导入态')
            .onClick(() => {
              this.injectClipboardPreview('empty');
            })
          Button('S10 规则屏')
            .onClick(() => {
              this.openPreviewPage('rules');
            })
          Button('S11 Web 分享屏')
            .onClick(() => {
              this.openPreviewPage('webshare');
            })
        }
        Row({ space: 8 }) {
          Button('门卫:每次询问')
            .enabled(this.previewEngineReady)
            .onClick(() => {
              this.setPreviewGate(AccessGate.ASK);
            })
          Button('门卫:仅信任')
            .enabled(this.previewEngineReady)
            .onClick(() => {
              this.setPreviewGate(AccessGate.TRUSTED_ONLY);
            })
          Button('门卫:完全访问')
            .enabled(this.previewEngineReady)
            .onClick(() => {
              this.setPreviewGate(AccessGate.FULL_ACCESS);
            })
          Button('门卫:关闭')
            .enabled(this.previewEngineReady)
            .onClick(() => {
              this.setPreviewGate(AccessGate.OFF);
            })
        }
        Text('接收流注入（服务器回调边界→真实协调器/状态机/快照链；emulator 接收不可达承袭）').fontSize(12)
        Row({ space: 8 }) {
          Button('注入接收会话')
            .enabled(this.previewEngineReady)
            .onClick(() => {
              this.injectReceiveSession();
            })
          Button('进度+20')
            .enabled(this.previewEngineReady)
            .onClick(() => {
              this.advanceReceive();
            })
          Button('接收页')
            .enabled(this.previewEngineReady)
            .onClick(() => {
              this.openPreviewPage('receive');
            })
        }
        Row({ space: 8 }) {
          Button('完成(含重命名)')
            .enabled(this.previewEngineReady)
            .onClick(() => {
              this.completeReceive();
            })
          Button('失败注入')
            .enabled(this.previewEngineReady)
            .onClick(() => {
              this.failReceive();
            })
          Button('竞态死页注入')
            .enabled(this.previewEngineReady)
            .onClick(() => {
              this.injectReceiveRace();
            })
        }

        Divider()
        Text('日志控制台').fontSize(14).fontWeight(FontWeight.Bold)
        Column({ space: 2 }) {
          ForEach(this.logLines, (line: string) => {
            Text(line)
              .fontSize(10)
              .fontFamily('monospace')
          }, (line: string, index: number) => `${index}:${line.length}`)
        }
        .width('100%')
        .alignItems(HorizontalAlign.Start)
      }
      .width('100%')
      .padding(16)
      .alignItems(HorizontalAlign.Start)
    }
    .width('100%')
    .height('100%')
    .align(Alignment.TopStart)
    .scrollBar(BarState.Auto)

      if (this.previewOverlay === 'receiveConfirm') {
        ReceiveConfirmSheet({
          request: this.previewRequest, senderTrusted: true,
          mode: this.previewMode,
          onAccept: (): void => {
            PocLog.append('preview', '确认卡接受');
            this.previewOverlay = '';
          },
          onReject: (): void => {
            PocLog.append('preview', '确认卡拒绝');
            this.previewOverlay = '';
          }
        })
      }
      if (this.previewOverlay === 'peerPin' || this.previewOverlay === 'peerPinError') {
        PeerPinDialog({
          targetAlias: 'ARM Mac', errorVisible: this.previewOverlay === 'peerPinError',
          mode: this.previewMode,
          onSubmit: (pin: string, remember: boolean): void => {
            PocLog.append('preview', `PIN 提交 remember=${remember}（值不入日志）`);
            this.previewOverlay = '';
          },
          onCancel: (): void => {
            PocLog.append('preview', 'PIN 取消发送');
            this.previewOverlay = '';
          }
        })
      }
      if (this.previewOverlay === 'confirm') {
        ConfirmDialog({
          title: $r('app.string.confirm_untrust_title'), message: $r('app.string.confirm_untrust_message'), danger: true,
          mode: this.previewMode,
          onConfirm: (): void => {
            PocLog.append('preview', '通用确认确定');
            this.previewOverlay = '';
          },
          onCancel: (): void => {
            PocLog.append('preview', '通用确认取消');
            this.previewOverlay = '';
          }
        })
      }
      if (this.previewOverlay === 'renameSelf' || this.previewOverlay === 'renamePeer') {
        RenameSheet({
          scenario: this.previewOverlay === 'renameSelf' ? 'self' : 'peer',
          currentName: this.previewOverlay === 'renameSelf' ? 'AirLane-PoC' : '书房平板',
          mode: this.previewMode,
          onSave: (newName: string): void => {
            PocLog.append('preview', `改名保存 ${newName}`);
            this.previewOverlay = '';
          },
          onCancel: (): void => {
            PocLog.append('preview', '改名取消');
            this.previewOverlay = '';
          }
        })
      }
      if (this.previewOverlay === 'pickerMulti' || this.previewOverlay === 'pickerSingle' ||
        this.previewOverlay === 'pickerMultiEmpty' || this.previewOverlay === 'pickerSingleEmpty') {
        DevicePickerSheet({
          pickerMode: (this.previewOverlay === 'pickerMulti' || this.previewOverlay === 'pickerMultiEmpty') ? 'multi' : 'single',
          peers: (this.previewOverlay === 'pickerMultiEmpty' || this.previewOverlay === 'pickerSingleEmpty') ? [] : this.previewPickerPeers,
          pinnedFingerprints: ['preview-mobile'],
          mode: this.previewMode,
          onConfirm: (fingerprints: string[]): void => {
            PocLog.append('preview', `选择器确定 ${fingerprints.length} 台`);
            this.previewOverlay = '';
          },
          onCancel: (): void => {
            PocLog.append('preview', '选择器取消');
            this.previewOverlay = '';
          }
        })
      }
      if (this.previewBubbleAlias !== '') {
        RejectBubble({
          peerAlias: this.previewBubbleAlias,
          mode: this.previewMode,
          onTrust: (): void => {
            PocLog.append('preview', '气泡去信任动作');
            this.previewBubbleAlias = '';
          },
          onClosed: (): void => {
            PocLog.append('preview', '气泡消隐');
            this.previewBubbleAlias = '';
          }
        })
      }
      ToastHost({
        messages: this.previewToasts,
        mode: this.previewMode,
        onExpired: (): void => {
          this.previewToasts = this.previewToasts.slice(1);
        }
      })
      if (this.previewPage !== '') {
        PagePreviewHost({
          model: this.previewModel,
          dispatch: this.previewDispatch,
          entry: this.previewPage,
          receiveSessionId: this.previewReceiveSessionId,
          receiveRequest: this.previewReceiveRace ? null : this.previewRequest,
          savedRef: this.previewSavedRef,
          clipboardSeed: this.previewClipboardSeed,
          doneParam: this.previewDoneParam,
          onExit: (): void => {
            this.previewPage = '';
            this.previewClipboardSeed = null;
            this.previewDoneParam = null;
          },
          onAdvanceReceive: (): void => {
            this.advanceReceive();
          },
          onCompleteReceive: (): void => {
            this.completeReceive();
          },
          onFailReceive: (): void => {
            this.failReceive();
          },
          onReceiveNav: (): void => {
            this.walkthroughReceiveNav();
          }
        })
      }
    }
    .width('100%')
    .height('100%')
  }
}
