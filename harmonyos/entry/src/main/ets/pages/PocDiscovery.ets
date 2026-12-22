/**
 * PoC 自检台（组播发现 + TLS 双向握手 + 传输引擎 + Web 分享 +
 * 实况窗/长时任务/通知/服务卡片 + 剪贴板/截图验证面）。
 * 属开发验证面：文案不走产品 i18n 键表。
 */
import { common } from '@kit.AbilityKit';
import { deviceInfo } from '@kit.BasicServicesKit';
import { image } from '@kit.ImageKit';
import { PocLog } from '../poc/PocLog';
import { pocEncodeUtf8 } from '../poc/PocText';
import { DeviceInfo, TRANSFER_PORT, makeOwnDeviceInfo, deviceInfoToJson } from '../core/discovery/DeviceInfo';
import { PeerRecord, PeerRegistry } from '../core/discovery/PeerRegistry';
import { MulticastAnnouncer } from '../netstack/MulticastAnnouncer';
import { PocIdentity } from '../poc/identity/PocIdentity';
import { TlsOutboundClient, ExchangeOutcome } from '../netstack/TlsOutboundClient';
import { CryptoDigestSource } from '../netstack/CertDigest';
import { IdentityVault } from '../netstack/IdentityVault';
import { PocCertIssuer } from '../poc/identity/PocCertIssuer';
import { PocHttpCompareResult, pocRegisterViaHttpModule } from '../poc/tls/PocHttpCompare';
import { HttpServerSubset } from '../netstack/HttpServerSubset';
import { IncomingTransferHandler, IncomingRequest, AuthorizationResult, AuthorizationDecision,
  AcceptedFile, SavedFileSummary } from '../policy/IncomingTransferHandler';
import { generateToken } from '../core/transfer/ProtocolMessages';
import { PocPlainHttpServer, POC_WEB_SHARE_PORT } from '../poc/webshare/PocPlainHttpServer';
import { TransferMachine, TransferSessionState, TransferEventKind } from '../core/session/TransferMachine';
import { Staging, StagingResult } from '../core/transfer/Staging';
import { DeviceStagingEnv } from '../netstack/DeviceStagingEnv';
import { LiveViewTracker } from '../netstack/LiveViewTracker';
import { BackgroundTaskGuard } from '../netstack/BackgroundTaskGuard';
import { NotifyGateway } from '../netstack/NotifyGateway';
import { WANT_ROUTE_KEY } from '../ui/viewmodel/NavParams';
import PocFormAbility from '../poc/form/PocFormAbility';
import { PocClipboard, PocClipboardTextResult, PocClipboardImageResult } from '../poc/clipboard/PocClipboard';
import { isClipboardTextPayload, isClipboardImagePayload } from '../poc/clipboard/PocClipboardRules';
import { PocScreenshotWatcher, PocScreenshotHit } from '../poc/screenshot/PocScreenshotWatcher';
import { pocQrGenerate, pocQrRenderPixelMap, PocQrMatrix, PocQrRenderResult } from '../poc/qr/PocQr';
import { PocShareSender } from '../poc/share/PocShareSender';
import PocShareReceiver from '../poc/share/PocShareReceiver';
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
import { fileIo as fs } from '@kit.CoreFileKit';
import { EngineRuntime, EngineParts, EngineHooks, DecisionResolver } from '../runtime/EngineRuntime';
import { AppSnapshot } from '../runtime/Snapshot';
import { AppViewModel } from '../ui/AppModels';
import { AppDispatch } from '../ui/viewmodel/AppDispatch';
import { DeviceDetailNavParam, ComposeNavParam, BatchNavParam, DoneNavParam,
  NavIntent, receiveNavAction } from '../ui/viewmodel/NavParams';
import { ReceiveSavedRef, basenameOf } from '../ui/viewmodel/ReceiveViewModel';
import { HomePage } from './HomePage';
import { HistoryPage } from './HistoryPage';
import { SettingsPage } from './SettingsPage';
import { PinSettingsPage } from './PinSettingsPage';
import { TrustManagePage } from './TrustManagePage';
import { DeviceDetailPage } from './DeviceDetailPage';
import { ComposePage } from './ComposePage';
import { BatchPage } from './BatchPage';
import { ReceiveProgressPage } from './ReceiveProgressPage';
import { DonePage } from './DonePage';
import { HistoryStore } from '../store/HistoryStore';
import { PeerStore } from '../store/PeerStore';
import { SettingsStore } from '../store/SettingsStore';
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
    failureReason: p.failureReason, fileCount: p.fileCount, saved: p.saved, retry: p.retry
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
              .backgroundColor('#33FFFFFF')
              .fontColor(Color.White)
              .onClick(() => {
                this.onAdvanceReceive();
              })
            Button('完成')
              .height(28)
              .fontSize(11)
              .backgroundColor('#33FFFFFF')
              .fontColor(Color.White)
              .onClick(() => {
                this.onCompleteReceive();
              })
            Button('失败')
              .height(28)
              .fontSize(11)
              .backgroundColor('#33FFFFFF')
              .fontColor(Color.White)
              .onClick(() => {
                this.onFailReceive();
              })
          }
          if (this.entry === 'home') {
            Button('回链S06')
              .height(28)
              .fontSize(11)
              .backgroundColor('#33FFFFFF')
              .fontColor(Color.White)
              .onClick(() => {
                this.onReceiveNav();
              })
          }
          Button('退出预览')
            .height(28)
            .fontSize(11)
            .backgroundColor('#33FFFFFF')
            .fontColor(Color.White)
            .onClick(() => {
              this.onExit();
            })
        }
        .width('100%')
        .padding(8)
        .backgroundColor('#CC191A1C')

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

@Entry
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
  @State qrPixelMap: image.PixelMap | null = null;
  @State sharePendingCount: number = 0;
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
  @State previewEngineReady: boolean = false;
  @State previewReceiveRace: boolean = false;
  private previewModel: AppViewModel = new AppViewModel();
  private previewEngine: EngineRuntime | null = null;
  private previewDispatch: AppDispatch | null = null;
  private previewRegistry: PeerRegistry = new PeerRegistry(null, '');
  private previewRegistryNow: number = Date.now();
  private previewHub: EventHub = new EventHub(null);
  private previewOutbound: TlsOutboundClient | null = null;
  private previewPinStore: AssetPinStore | null = null;
  private previewEstablished: ((sessionId: string, request: IncomingRequest) => void) | null = null;
  private previewFileSources: Map<string, string> = new Map();
  private previewInjectMode: boolean = false;
  private previewSavedRef: ReceiveSavedRef = { items: [] };
  private previewReceiveSessionId: string = '';
  private previewReceiveProgress: number = 0;

  private identity: PocIdentity = new PocIdentity();
  private identityVault: IdentityVault | null = null;
  private registry: PeerRegistry = new PeerRegistry(null, '');
  private multicast: MulticastAnnouncer = new MulticastAnnouncer(
    (address: string, port: number, own: DeviceInfo): Promise<void> => {
      return this.registerToPeer(address, port, own);
    },
    (line: string): void => {
      PocLog.append('discovery', line);
    });
  private tlsServer: HttpServerSubset = new HttpServerSubset();
  private incomingHandler: PocIncomingHandler | null = null;
  private outbound: TlsOutboundClient = new TlsOutboundClient(
    this.identity,
    new CryptoDigestSource(),
    (): DeviceInfo => makeOwnDeviceInfo(this.identity.fingerprintHex, deviceInfo.productModel, false,
      POC_ALIAS, TRANSFER_PORT),
    (fingerprint: string): string | null => null,
    (fileId: string, offset: number, length: number): Promise<ArrayBuffer> => Promise.resolve(new ArrayBuffer(0)),
    (line: string): void => {
      PocLog.append('tls-client', line);
    },
    null);
  private webShareServer: PocPlainHttpServer = new PocPlainHttpServer();
  private bgTask: BackgroundTaskGuard = new BackgroundTaskGuard((line: string): void => {
    PocLog.append('bgtask', line);
  });
  private liveView: LiveViewTracker | null = null;
  private notify: NotifyGateway | null = null;
  private clipboard: PocClipboard = new PocClipboard();
  private screenshotWatcher: PocScreenshotWatcher | null = null;
  private shareSender: PocShareSender | null = null;

  aboutToAppear(): void {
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
    this.clipboard.stopWatching();
    const watcher: PocScreenshotWatcher | null = this.screenshotWatcher;
    if (watcher !== null && watcher.isRunning()) {
      watcher.stop();
    }
    const qrPixelMap: image.PixelMap | null = this.qrPixelMap;
    if (qrPixelMap !== null) {
      qrPixelMap.release().catch((err: Error) => {
        PocLog.append('page', `QR PixelMap 释放失败: ${(err as Error).message}`);
      });
    }
  }

  private async init(): Promise<void> {
    const context = this.getUIContext().getHostContext() as common.UIAbilityContext;
    this.incomingHandler = new PocIncomingHandler(`${context.cacheDir}/poc-incoming`);
    this.liveView = new LiveViewTracker(context, (line: string): void => {
      PocLog.append('liveview', line);
    });
    this.notify = new NotifyGateway(context, (line: string): void => {
      PocLog.append('notify', line);
    });
    this.shareSender = new PocShareSender(context);
    this.sharePendingCount = PocShareReceiver.pendingCount();
    this.screenshotWatcher = new PocScreenshotWatcher(context);
    this.screenshotWatcher.setHitListener((hit: PocScreenshotHit): void => {
      this.lastScreenshotHit = `${hit.displayName} (${hit.size}B)`;
    });
    this.clipboard.startWatching();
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
    // 身份保险库生产形态联调（D1 甲：CertIssuer 注入+预置证书签发入 asset；
    // asset 持久化运行挂真机，加载失败显式打点不静默）
    try {
      const vault: IdentityVault = new IdentityVault(new PocCertIssuer(context));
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

  private async pushFormDemoData(): Promise<void> {
    const pushed: number = await PocFormAbility.pushDemoDataToAll();
    PocLog.append('page', `服务卡片推送完成 ${pushed} 张`);
  }

  /**
   * 粘贴导入文本：用户触发读取 → 会话负载判定示范（clipboard.txt 命名约定）。
   */
  private async pasteImportText(): Promise<void> {
    const result: PocClipboardTextResult = await this.clipboard.readTextByUser();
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
   * 粘贴导入图片：用户触发读取 → 会话负载判定示范（clipboard.png 命名约定，
   * 像素字节数按 RGBA_8888 估算）。
   */
  private async pasteImportImage(): Promise<void> {
    const result: PocClipboardImageResult = await this.clipboard.readImageByUser();
    if (!result.ok) {
      PocLog.append('clipboard', `粘贴导入图片被拒: ${result.rejectReason}`);
      return;
    }
    const pixelBytes: number = result.width * result.height * 4;
    const verdict: boolean = isClipboardImagePayload('clipboard.png', 'image/png', pixelBytes);
    PocLog.append('clipboard',
      `负载判定 isClipboardImagePayload(clipboard.png, image/png, ${pixelBytes})=${verdict} ` +
      `尺寸=${result.width}x${result.height}`);
  }

  private async writeClipboardText(): Promise<void> {
    await this.clipboard.writeText(`AirLane PoC 剪贴板文本 ${new Date().toISOString()}`);
  }

  private async writeClipboardImage(): Promise<void> {
    await this.clipboard.writeDemoImage();
  }

  private startClipboardWatching(): void {
    this.clipboard.startWatching();
    this.clipboardWatching = this.clipboard.isWatching();
  }

  private stopClipboardWatching(): void {
    this.clipboard.stopWatching();
    this.clipboardWatching = false;
  }

  private async startScreenshotWatch(): Promise<void> {
    const watcher: PocScreenshotWatcher | null = this.screenshotWatcher;
    if (watcher === null) {
      PocLog.append('page', '截图模块未初始化');
      return;
    }
    await watcher.start();
    this.screenshotRunning = watcher.isRunning();
  }

  private stopScreenshotWatch(): void {
    const watcher: PocScreenshotWatcher | null = this.screenshotWatcher;
    if (watcher !== null && watcher.isRunning()) {
      watcher.stop();
    }
    this.screenshotRunning = false;
  }

  private addScreenshotExclude(): void {
    const watcher: PocScreenshotWatcher | null = this.screenshotWatcher;
    if (watcher === null) {
      PocLog.append('page', '截图模块未初始化');
      return;
    }
    watcher.addExcludePattern('Screenshot*');
    this.screenshotExcludeCount = watcher.excludePatternSnapshot().length;
  }

  private removeScreenshotExclude(): void {
    const watcher: PocScreenshotWatcher | null = this.screenshotWatcher;
    if (watcher === null) {
      PocLog.append('page', '截图模块未初始化');
      return;
    }
    watcher.removeExcludePattern('Screenshot*');
    this.screenshotExcludeCount = watcher.excludePatternSnapshot().length;
  }

  /**
   * 生成并展示 QR：http://<ip>:53319 形态 URL → 矩阵 → PixelMap。
   * 旧 PixelMap 落定后释放，避免像素内存累积。
   */
  private async generateQr(): Promise<void> {
    const ip: string = this.qrIp.trim();
    const url: string = `http://${ip}:${POC_WEB_SHARE_PORT}`;
    const matrix: PocQrMatrix = pocQrGenerate(url);
    const result: PocQrRenderResult = await pocQrRenderPixelMap(matrix);
    const old: image.PixelMap | null = this.qrPixelMap;
    this.qrPixelMap = result.pixelMap;
    this.qrUrl = url;
    this.qrInfo = `${result.side}x${result.side} · 模块 ${result.moduleCount}`;
    if (old !== null) {
      await old.release();
    }
  }

  private async shareTextToPanel(): Promise<void> {
    const sender: PocShareSender | null = this.shareSender;
    if (sender === null) {
      PocLog.append('page', '分享发起模块未初始化');
      return;
    }
    await sender.shareText(`AirLane PoC 分享文本 ${new Date().toISOString()}`);
  }

  private async shareFileToPanel(): Promise<void> {
    const sender: PocShareSender | null = this.shareSender;
    if (sender === null) {
      PocLog.append('page', '分享发起模块未初始化');
      return;
    }
    await sender.shareDemoFile();
  }

  private refreshSharePending(): void {
    this.sharePendingCount = PocShareReceiver.pendingCount();
    PocLog.append('page', `分享待发送列表 ${this.sharePendingCount} 条`);
  }

  private clearSharePending(): void {
    PocShareReceiver.clearPending();
    this.sharePendingCount = 0;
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
    this.webShareServer.stop();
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
    this.webShareServer.stop();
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
      this.logResult('TLSSocket GET /info', result);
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
      this.logResult('TLSSocket POST /register', result);
    } catch (err) {
      PocLog.append('page', `POST /register 异常: ${(err as Error).message}`);
    } finally {
      this.busy = false;
    }
  }

  /**
   * 组播 announce=true 对端的 register 回应（MulticastAnnouncer 注入回调）：
   * 按地址从设备表取对端指纹供出站比对，经 TLS 出站通道发 POST /register。
   */
  private async registerToPeer(address: string, port: number, own: DeviceInfo): Promise<void> {
    let expectedFp: string = '';
    for (const peer of this.registry.snapshot()) {
      if (peer.address === address) {
        expectedFp = peer.info.fingerprint;
        break;
      }
    }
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
    const outbound: TlsOutboundClient = new TlsOutboundClient(
      this.identity,
      new CryptoDigestSource(),
      (): DeviceInfo => makeOwnDeviceInfo(this.identity.fingerprintHex, deviceInfo.productModel, false,
        POC_ALIAS, TRANSFER_PORT),
      (fingerprint: string): string | null => {
        const temp: string | null = sessionPin.resolve(fingerprint);
        return temp !== null ? temp : pinStore.load(fingerprint);
      },
      (fileId: string, offset: number, length: number): Promise<ArrayBuffer> => {
        const uri: string | undefined = sources.get(fileId);
        if (uri === undefined) {
          return Promise.reject(new Error('file_not_found'));
        }
        return previewReadChunk(uri, offset, length);
      },
      (line: string): void => {
        PocLog.append('preview-engine', line);
      },
      null);
    this.previewOutbound = outbound;
    const announcer: MulticastAnnouncer = new MulticastAnnouncer(
      (address: string, port: number, own: DeviceInfo): Promise<void> => {
        return this.previewRegisterToPeer(address, port, own);
      },
      (line: string): void => {
        PocLog.append('preview-discovery', line);
      });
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
      sessionPin: sessionPin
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

  /** 预览组播 register 回应（按地址取对端指纹供 E2 自比）。 */
  private async previewRegisterToPeer(address: string, port: number, own: DeviceInfo): Promise<void> {
    const outbound: TlsOutboundClient | null = this.previewOutbound;
    if (outbound === null) {
      return;
    }
    let expectedFp: string = '';
    for (const peer of this.previewRegistry.snapshot()) {
      if (peer.address === address) {
        expectedFp = peer.info.fingerprint;
        break;
      }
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
          Button('TLSSocket GET /info')
            .enabled(!this.busy)
            .onClick(() => {
              this.runFetchInfo();
            })
          Button('TLSSocket POST /register')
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
        Text(`Web 分享 ${POC_WEB_SHARE_PORT}`).fontSize(14).fontWeight(FontWeight.Bold)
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
        Text(`明文 TCP 0.0.0.0:${POC_WEB_SHARE_PORT} · ` +
          `${this.webShareRunning ? '任意路径回 200 文本页' : '未启动'}`)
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
              this.runPocAction('服务卡片推送', (): Promise<void> => this.pushFormDemoData());
            })
        }
        Text('实况窗 1s 节流·100% 立即发 · 长时任务 DATA_TRANSFER · 卡片 2x2/2x4 桌面添加后推送')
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
        Text('经 AppHost 真实 UI 决策桥/引擎事件总线/dispatch 面注入 · 回产品页观察呈现 · PIN 值不入日志')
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
        Text('剪贴板前台会话级·抑制门 500ms·64MB 预检 · 截图启动前申请 READ_IMAGEVIDEO+媒体库根订阅+新鲜度窗 60s（粒度/延迟实测后置）')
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
        if (this.qrPixelMap !== null) {
          Image(this.qrPixelMap)
            .width(200)
            .height(200)
            .objectFit(ImageFit.Contain)
        }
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
        Row({ space: 8 }) {
          Button(`刷新待发送(${this.sharePendingCount})`)
            .onClick(() => {
              this.refreshSharePending();
            })
          Button('清空待发送')
            .onClick(() => {
              this.clearSharePending();
            })
        }
        Text('接收侧 ShareExtensionAbility 三载荷分流 · 发起侧隐式 Want sendData · ' +
          'QR @ohos/qr-code-generator(MIT)（面板呈现/富类型差异/真机回链实测后置）')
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
          Button('S03 设置页')
            .onClick(() => {
              this.openPreviewPage('settings');
            })
          Button('种子PIN记忆')
            .enabled(this.previewEngineReady)
            .onClick(() => {
              this.seedPeerPin();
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
          onExit: (): void => {
            this.previewPage = '';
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
