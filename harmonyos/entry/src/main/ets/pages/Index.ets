import { common } from '@kit.AbilityKit';
import { window } from '@kit.ArkUI';
import { HomePage } from './HomePage';
import { HistoryPage } from './HistoryPage';
import { SettingsPage } from './SettingsPage';
import { ComposePage } from './ComposePage';
import { BatchPage } from './BatchPage';
import { ReceiveProgressPage } from './ReceiveProgressPage';
import { DonePage } from './DonePage';
import { DeviceDetailPage } from './DeviceDetailPage';
import { PinSettingsPage } from './PinSettingsPage';
import { TrustManagePage } from './TrustManagePage';
import { RulesPage } from './RulesPage';
import { WebSharePage } from './WebSharePage';
import { AppHost, ReceiveNavParam } from '../ui/AppHost';
import { AppViewModel, OverlayState } from '../ui/AppModels';
import { AppDispatch } from '../ui/viewmodel/AppDispatch';
import { NavIntent, ComposeNavParam, ComposePreset, ShareHandoff, DeviceDetailNavParam, BatchNavParam,
  DoneNavParam, receiveNavAction } from '../ui/viewmodel/NavParams';
import { ReceiveSavedRef } from '../ui/viewmodel/ReceiveViewModel';
import { ReceiveConfirmSheet } from '../ui/components/ReceiveConfirmSheet';
import { PeerPinDialog } from '../ui/components/PeerPinDialog';
import { ToastHost } from '../ui/components/ToastHost';
import { RejectBubble } from '../ui/components/RejectBubble';
import { InAppNoticeCard } from '../ui/components/InAppNoticeCard';
import { SbCapsule } from '../ui/components/SbCapsule';
import { FlowNavShell } from '../ui/components/FlowNavShell';
import { FloatNavBar } from '../ui/components/FloatNavBar';
import { tokenColor, BREAKPOINT_MD, BREAKPOINT_LG, COMPACT_HEIGHT, SIDE_BAR_WIDTH,
  FLOAT_BAR_MARGIN_H, FLOAT_BAR_MARGIN_B, FLOAT_BAR_HEIGHT, FLOAT_BAR_HEIGHT_COMPACT,
  MATERIAL_TAB_BAR } from '../ui/theme/Token';

/**
 * 主容器（产品路径宿主）：三页签 Tabs+Navigation 二级栈；AppHost 挂载
 * （真实 EngineRuntime 经 AppViewModel/AppDispatch 注入各屏，非预览注入）+
 * Overlay 宿主层（确认卡/PIN 对话框——AppHost 挂起恢复驱动）+ToastHost/
 * RejectBubble/SbCapsule 全局呈现。回链导航意图（Want 回链/胶囊点击/卡片点按）
 * 经 model.navIntent 消费。返回手势：确认卡=拒绝、PIN 对话框=取消（A 稿 5.1/5.2），
 * 其余交 Navigation 弹栈。PocDiscovery 为 router 独立页（开发验证面不迁 Navigation）。
 *
 * 沉浸式布局（单点避让）：EntryAbility 首帧 setWindowLayoutFullScreen
 * 铺全屏+系统栏透明底；根 Stack 单点 padding 避让状态栏/导航指示条 inset
 * （getWindowAvoidArea 真值+avoidAreaChange 订阅，复用断点源 win 句柄），
 * 背景铺全屏子组件自动让位；系统栏文字色单 owner 归 AppHost。
 *
 * 悬浮胶囊导航栏（廊桥 FloatNavBar）：sm/md 内建 bar 隐藏（barHeight 0）
 * +自定义胶囊覆盖层驱动 currentTab（index 直改切页）；插入位置 Navigation
 * 之后 overlayLayer 之前（全屏 scrim 对话框自然盖胶囊）。可见性状态机：
 * ①栈深>0 隐藏（NavPathStack.setInterception didShow 单 seam 更新栈深，
 * 全断点统一）②页级覆盖层活跃隐藏（model 分页槽求 OR）③lg 不悬浮
 * （TabBarStyle.SIDEBAR+sidebarBackgroundBlurStyle 玻璃）。md 全宽胶囊，
 * push 时右栏 STANDARD 渲染、胶囊隐藏免底栏遮挡。
 *
 * 一多断点三态（A 稿 §9，D4 甲）：断点源 window 窗口宽度→Token 阈值（官方
 * sm/md/lg 600/840 同值）直译三分支，零第二映射源。sm<600 单列+悬浮胶囊页签；
 * md 600-840 Navigation 分栏（S01 左设备列表+S08 右详情联动，push 转
 * 分栏详情替右栏；S02 左列表右筛选常驻；全宽胶囊跟随一级分栏）；lg≥840 侧边页签
 * （TabBarStyle.SIDEBAR 竖列导航）+全屏流（S04/S05/S06/S07）居中限宽 ≤600vp
 * （操作流单列不并排）。矮视口紧凑态：窗口高度<COMPACT_HEIGHT（手机
 * 横屏）强制 sm 单列全宽可滚——分栏在矮视口留半屏空栏且纵向裁切，紧凑态内容
 * 铺满全宽滚动呈现（胶囊紧凑 48vp）；高视口保持宽断点。断点切换仅属性变化
 * （Navigation/Tabs 结构不变），栈/页签 index/多选/Overlay 挂起态保持不丢不叠。
 */

/** 二级页分发上下文（全局 @Builder 消费——宿主单实例装载）。 */
interface ProductNavContext {
  model: AppViewModel;
  dispatch: AppDispatch | null;
  nav: NavPathStack;
  host: AppHost | null;
  breakpoint: string;
}

const productNavContext: ProductNavContext = {
  model: new AppViewModel(),
  dispatch: null,
  nav: new NavPathStack(),
  host: null,
  breakpoint: 'sm'
};

/** 路由参数纯数据复制（navDestination param 载体直传 V2 @Param 会致构造失败）。 */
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

/** 分享回链预置载荷复制（缺省 ?? null——设备行/群发/卡片速发无分享载荷）。 */
function composeShareOf(param: object): ShareHandoff | null {
  return (param as ComposeNavParam).share ?? null;
}

/** 批次参数（胶囊/实况窗回链无参=null——BatchPage 按快照重建会话种子）。 */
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

/** 二级页分发 builder（全局 @Builder——navDestination 注册形态要求）。
 * 全屏流（S04/S05/S06/S07）md/lg：STANDARD 右栏+内容列 ≤FLOW_MAX_WIDTH 居中
 * 卡片化（操作流不并排）；sm：透明全宽 STANDARD 直承（基线零变化）。 */
@Builder
function productPageMap(name: string, param: object) {
  if (name === 'DonePage') {
    NavDestination() {
      FlowNavShell({ model: productNavContext.model, fullBleed: productNavContext.breakpoint === 'sm' }) {
        DonePage({
          model: productNavContext.model,
          dispatch: productNavContext.dispatch,
          navStack: productNavContext.nav,
          param: doneParamOf(param)
        })
      }
    }
    .hideTitleBar(true)
  } else if (name === 'ComposePage') {
    NavDestination() {
      FlowNavShell({ model: productNavContext.model, fullBleed: productNavContext.breakpoint === 'sm' }) {
        ComposePage({
          model: productNavContext.model,
          dispatch: productNavContext.dispatch,
          navStack: productNavContext.nav,
          initialTargets: composeTargetsOf(param),
          initialShare: composeShareOf(param)
        })
      }
    }
    .hideTitleBar(true)
  } else if (name === 'BatchPage') {
    NavDestination() {
      FlowNavShell({ model: productNavContext.model, fullBleed: productNavContext.breakpoint === 'sm' }) {
        BatchPage({
          model: productNavContext.model,
          dispatch: productNavContext.dispatch,
          navStack: productNavContext.nav,
          param: batchParamOf(param)
        })
      }
    }
    .hideTitleBar(true)
  } else if (name === 'ReceiveProgressPage') {
    NavDestination() {
      FlowNavShell({ model: productNavContext.model, fullBleed: productNavContext.breakpoint === 'sm' }) {
        ReceiveProgressPage({
          model: productNavContext.model,
          dispatch: productNavContext.dispatch,
          navStack: productNavContext.nav,
          sessionId: receiveParamOf(param).sessionId,
          request: receiveParamOf(param).request,
          savedRef: receiveParamOf(param).savedRef
        })
      }
    }
    .hideTitleBar(true)
  } else if (name === 'PinSettingsPage') {
    NavDestination() {
      PinSettingsPage({
        model: productNavContext.model,
        dispatch: productNavContext.dispatch,
        navStack: productNavContext.nav
      })
    }
    .hideTitleBar(true)
  } else if (name === 'TrustManagePage') {
    NavDestination() {
      TrustManagePage({
        model: productNavContext.model,
        dispatch: productNavContext.dispatch,
        navStack: productNavContext.nav
      })
    }
    .hideTitleBar(true)
  } else if (name === 'DeviceDetailPage') {
    NavDestination() {
      DeviceDetailPage({
        model: productNavContext.model,
        dispatch: productNavContext.dispatch,
        navStack: productNavContext.nav,
        fingerprint: detailFingerprintOf(param),
        paneMode: productNavContext.breakpoint !== 'sm'
      })
    }
    .hideTitleBar(true)
  } else if (name === 'RulesPage') {
    NavDestination() {
      RulesPage({
        model: productNavContext.model,
        dispatch: productNavContext.dispatch,
        navStack: productNavContext.nav
      })
    }
    .hideTitleBar(true)
  } else if (name === 'WebSharePage') {
    NavDestination() {
      WebSharePage({
        model: productNavContext.model,
        dispatch: productNavContext.dispatch,
        navStack: productNavContext.nav
      })
    }
    .hideTitleBar(true)
  }
}

@Entry
@ComponentV2
struct Index {
  @Local currentTab: number = 0;
  @Local navStack: NavPathStack = new NavPathStack();
  @Local model: AppViewModel = new AppViewModel();
  @Local dispatch: AppDispatch | null = null;
  @Local host: AppHost | null = null;
  /** 一多断点现势（window 宽度→Token 阈值直译；sm 基线/md 分栏/lg 侧边页签）。 */
  @Local windowBreakpoint: string = 'sm';
  /** 矮视口现势（window 高度<COMPACT_HEIGHT：手机横屏紧凑单列）。 */
  @Local windowCompact: boolean = false;
  /** 二级栈深现势（setInterception didShow 单 seam 更新；>0 隐藏悬浮胶囊）。 */
  @Local navStackDepth: number = 0;
  /** 状态栏避让 inset（vp；TYPE_SYSTEM.topRect 真值+avoidAreaChange 订阅）。 */
  @Local statusBarInset: number = 0;
  /** 导航指示条避让 inset（vp；TYPE_NAVIGATION_INDICATOR.bottomRect 真值）。 */
  @Local navIndicatorInset: number = 0;
  private win: window.Window | null = null;

  /** 生效断点：自检台注入覆写优先（开发验证）→矮视口紧凑 sm→窗口宽断点。 */
  private effectiveBreakpoint(): string {
    const override: string = this.model.debugBreakpoint;
    if (override !== '') {
      return override;
    }
    return this.windowCompact ? 'sm' : this.windowBreakpoint;
  }

  aboutToAppear(): void {
    const host: AppHost | null = AppHost.current();
    this.host = host;
    if (host !== null) {
      this.model = host.model;
      this.dispatch = host.dispatch();
      host.onReady((): void => {
        this.dispatch = host.dispatch();
        productNavContext.dispatch = this.dispatch;
        const engine: AppDispatch | null = host.dispatch();
        if (engine !== null) {
          this.model.applySnapshot(engine.getSnapshot());
        }
      });
    }
    productNavContext.model = this.model;
    productNavContext.dispatch = this.dispatch;
    productNavContext.nav = this.navStack;
    productNavContext.host = this.host;
    // 栈深可见性单 seam：didShow 在 push/pop/replace/clear 落定后读栈深现势
    // （全断点统一——md Split 右栏 STANDARD 渲染同样消费，不用
    // onNavBarStateChange：其在 md Split 恒 true 不等价栈深语义）
    this.navStack.setInterception({
      didShow: (_from: NavDestinationContext | NavBar, _to: NavDestinationContext | NavBar,
        _operation: NavigationOperation, _isAnimated: boolean): void => {
        this.navStackDepth = this.navStack.size();
      }
    });
    this.initBreakpoint();
    // 冷启动回链先于宿主挂载到达时补消费（导航栈就绪后执行）
    if (this.model.navIntent !== null) {
      setTimeout((): void => {
        const intent: NavIntent | null = this.model.navIntent;
        if (intent !== null) {
          this.model.consumeNavigation();
          this.navigate(intent);
        }
      }, 0);
    }
  }

  aboutToDisappear(): void {
    const win: window.Window | null = this.win;
    if (win !== null) {
      win.off('windowSizeChange');
      win.off('avoidAreaChange');
      win.off('keyboardHeightChange');
    }
  }

  /**
   * 断点源：window.getLastWindow→窗口宽度（px2vp）→Token 阈值直译 sm/md/lg
   * （官方 600/840 断点同值，零第二映射源）；高度→COMPACT_HEIGHT 矮视口紧凑态
   * （手机横屏单列全宽）；windowSizeChange 驱动断点切换，仅属性变化结构不变
   * （栈/页签/多选/Overlay 态保持）。同一 win 句柄承载沉浸式避让真值：
   * getWindowAvoidArea 初读+avoidAreaChange 订阅（旋转/折叠/刘海形态变化
   * 非一次性；layoutFullScreen 落定晚于初读时订阅补正）。
   */
  private initBreakpoint(): void {
    const context: common.UIAbilityContext = this.getUIContext().getHostContext() as common.UIAbilityContext;
    window.getLastWindow(context).then((win: window.Window): void => {
      this.win = win;
      const rect: window.Rect = win.getWindowProperties().windowRect;
      this.applyWindowSize(rect.width, rect.height);
      win.on('windowSizeChange', (size: window.Size): void => {
        this.applyWindowSize(size.width, size.height);
      });
      this.applyAvoidAreas(win);
      win.on('avoidAreaChange', (data: window.AvoidAreaOptions): void => {
        if (data.type === window.AvoidAreaType.TYPE_SYSTEM) {
          this.statusBarInset = px2vp(data.area.topRect.height);
        } else if (data.type === window.AvoidAreaType.TYPE_NAVIGATION_INDICATOR) {
          this.navIndicatorInset = px2vp(data.area.bottomRect.height);
        }
      });
      win.on('keyboardHeightChange', (height: number): void => {
        this.model.keyboardHeightVp = px2vp(height);
      });
    }).catch((): void => {
      // 窗口不可得保持 sm 基线（手机竖屏默认形态）
    });
  }

  /** 避让 inset 初读（px→vp；状态栏顶/导航指示条底，根 Stack 单点 padding 消费）。 */
  private applyAvoidAreas(win: window.Window): void {
    const system: window.AvoidArea = win.getWindowAvoidArea(window.AvoidAreaType.TYPE_SYSTEM);
    this.statusBarInset = px2vp(system.topRect.height);
    const indicator: window.AvoidArea =
      win.getWindowAvoidArea(window.AvoidAreaType.TYPE_NAVIGATION_INDICATOR);
    this.navIndicatorInset = px2vp(indicator.bottomRect.height);
  }

  /**
   * 悬浮胶囊可见性状态机（全断点统一）：lg 不悬浮（侧边页签承载）；
   * 栈深>0 隐藏（二级页在屏——md 右栏 STANDARD 底栏靠胶囊隐藏避遮挡）；
   * 页级覆盖层活跃隐藏（model 分页槽求 OR——覆盖层在 TabContent 内 z 序
   * 低于胶囊，不隐藏会浮于 scrim 之上遮挡交互）。
   */
  private floatBarVisible(): boolean {
    return this.effectiveBreakpoint() !== 'lg' && this.navStackDepth === 0 &&
      !this.model.pageOverlayActive();
  }

  /** TabContent 页底避让量（胶囊高+底边距；lg 无胶囊零避让；紧凑态 48vp）。 */
  private floatBarInset(): number {
    if (this.effectiveBreakpoint() === 'lg') {
      return 0;
    }
    const height: number = this.windowCompact ? FLOAT_BAR_HEIGHT_COMPACT : FLOAT_BAR_HEIGHT;
    return height + FLOAT_BAR_MARGIN_B;
  }

  /** 窗口尺寸→宽断点＋矮视口紧凑态（旋转/折叠/分屏窗口变化单源换算）。 */
  private applyWindowSize(widthPx: number, heightPx: number): void {
    const vp: number = px2vp(widthPx);
    this.windowBreakpoint = vp >= BREAKPOINT_LG ? 'lg' : (vp >= BREAKPOINT_MD ? 'md' : 'sm');
    this.windowCompact = px2vp(heightPx) < COMPACT_HEIGHT;
  }

  @Monitor('model.navIntent')
  onNavIntent(): void {
    const intent: NavIntent | null = this.model.navIntent;
    if (intent === null) {
      return;
    }
    this.model.consumeNavigation();
    this.navigate(intent);
  }

  /**
   * 回链导航消费：home→S01 页签根（卡片/通知点按回页签）；history→S02 页签；
   * compose→S04 发送选择流（卡片速发/分享回链 preset 目标预置）；session→S05
   * （无参快照重建）；receive→S06（栈顶已在则替换去重）。
   */
  private navigate(intent: NavIntent): void {
    if (intent.route === 'home') {
      this.currentTab = 0;
      this.navStack.clear();
      return;
    }
    if (intent.route === 'history') {
      this.currentTab = 1;
      this.navStack.clear();
      return;
    }
    if (intent.route === 'compose') {
      const preset: ComposePreset | null = intent.compose ?? null;
      const targets: string[] = preset !== null ? preset.targets : [];
      const share: ShareHandoff | null = preset !== null ? preset.share : null;
      const param: ComposeNavParam = { targets: targets, share: share };
      this.navStack.pushPath({ name: 'ComposePage', param: param });
      return;
    }
    if (intent.route === 'session') {
      this.navStack.pushPath({ name: 'BatchPage' });
      return;
    }
    const host: AppHost | null = this.host;
    const empty: ReceiveSavedRef = { items: [] };
    const fallback: ReceiveNavParam = { sessionId: intent.sessionId, request: null, savedRef: empty };
    const param: ReceiveNavParam = host !== null ? host.receiveNavParam(intent.sessionId) : fallback;
    // 导航去重：栈顶已 S06→原位替换不叠 push（通知体已推 S06 再点接受不留僵尸页）
    if (receiveNavAction(this.navStack.getAllPathName()) === 'replace') {
      this.navStack.replacePath({ name: 'ReceiveProgressPage', param: param });
    } else {
      this.navStack.pushPath({ name: 'ReceiveProgressPage', param: param });
    }
  }

  /** 返回手势：确认卡=拒绝/PIN 对话框=取消发送（A 稿 5.1/5.2），其余交弹栈。 */
  onBackPress(): boolean {
    const overlay: OverlayState | null = this.model.overlay;
    if (overlay !== null && overlay.kind === 'receiveConfirm') {
      overlay.resolve(false);
      return true;
    }
    if (overlay !== null && overlay.kind === 'peerPin') {
      overlay.resolve(null);
      return true;
    }
    return false;
  }

  @Builder
  tabItem(index: number, icon: Resource, label: Resource) {
    Column({ space: 2 }) {
      SymbolGlyph(icon)
        .fontSize(24)
        .fontColor([this.currentTab === index ? tokenColor('brand', this.model.effectiveColorMode()) :
          tokenColor('textSecondary', this.model.effectiveColorMode())])
      Text(label)
        .fontSize(10)
        .fontColor(this.currentTab === index ? tokenColor('brand', this.model.effectiveColorMode()) :
          tokenColor('textSecondary', this.model.effectiveColorMode()))
    }
    .width('100%')
    .height(this.effectiveBreakpoint() === 'lg' ? 64 : 48)
    .justifyContent(FlexAlign.Center)
  }

  /** Overlay 宿主层（判别联合按 kind 分发；resolve 唯一出口经 AppHost 落定）。 */
  @Builder
  overlayLayer(overlay: OverlayState) {
    if (overlay.kind === 'receiveConfirm') {
      ReceiveConfirmSheet({
        request: overlay.request,
        mode: this.model.effectiveColorMode(),
        senderTrusted: this.host !== null ? this.host.isTrusted(overlay.request.sender.fingerprint) : false,
        onAccept: (): void => {
          overlay.resolve(true);
        },
        onReject: (): void => {
          overlay.resolve(false);
        }
      })
    } else if (overlay.kind === 'peerPin') {
      PeerPinDialog({
        targetAlias: overlay.targetAlias,
        mode: this.model.effectiveColorMode(),
        errorVisible: overlay.errorVisible,
        onSubmit: (pin: string, remember: boolean): void => {
          overlay.resolve({ pin: pin, remember: remember });
        },
        onCancel: (): void => {
          overlay.resolve(null);
        }
      })
    }
  }

  @Monitor('windowBreakpoint', 'windowCompact', 'model.debugBreakpoint')
  onBreakpointChange(): void {
    productNavContext.breakpoint = this.effectiveBreakpoint();
  }

  build() {
    Stack({ alignContent: Alignment.Top }) {
      Navigation(this.navStack) {
        Tabs({ barPosition: BarPosition.End, index: this.currentTab }) {
          TabContent() {
            HomePage({
              model: this.model, dispatch: this.dispatch, navStack: this.navStack,
              splitMode: this.effectiveBreakpoint() !== 'sm',
              floatBarInset: this.floatBarInset()
            })
          }
          .tabBar(this.tabItem(0, $r('sys.symbol.house'), $r('app.string.tab_home')))

          TabContent() {
            HistoryPage({
              model: this.model, dispatch: this.dispatch, navStack: this.navStack,
              splitFilters: this.effectiveBreakpoint() !== 'sm',
              floatBarInset: this.floatBarInset()
            })
          }
          .tabBar(this.tabItem(1, $r('sys.symbol.clock'), $r('app.string.tab_history')))

          TabContent() {
            SettingsPage({
              model: this.model, dispatch: this.dispatch, navStack: this.navStack,
              floatBarInset: this.floatBarInset()
            })
          }
          .tabBar(this.tabItem(2, $r('sys.symbol.gearshape'), $r('app.string.tab_settings')))
        }
        .scrollable(false)
        // 内建 bar 隐藏限非 lg（胶囊覆盖层承载页签）；lg 侧边页签保留，
        // 高度与 tabItem lg 档 64vp 对齐，玻璃材质随系统模糊档
        .barHeight(this.effectiveBreakpoint() === 'lg' ? 64 : 0)
        .barWidth(this.effectiveBreakpoint() === 'lg' ? SIDE_BAR_WIDTH : '100%')
        .barStyle(this.effectiveBreakpoint() === 'lg' ? TabBarStyle.SIDEBAR : TabBarStyle.BOTTOM)
        .sidebarBackgroundBlurStyle(MATERIAL_TAB_BAR)
        .onChange((index: number) => {
          this.currentTab = index;
          this.navStack.clear();
        })
      }
      .mode(this.effectiveBreakpoint() === 'sm' ? NavigationMode.Stack : NavigationMode.Split)
      .navBarWidth(this.effectiveBreakpoint() === 'lg' ? '60%' : '50%')
      .hideTitleBar(true)
      .navDestination(productPageMap)
      .width('100%')
      .height('100%')

      // 悬浮胶囊（廊桥）：Navigation 之后 overlayLayer 之前——全屏 scrim
      // 对话框自然盖胶囊；底边距 12vp 由根 padding 避让承接指示条不双计；
      // 包裹层透明命中（空区触摸穿透至 Navigation，胶囊本体响应点击）
      if (this.floatBarVisible()) {
        Column() {
          FloatNavBar({
            currentTab: this.currentTab,
            mode: this.model.effectiveColorMode(),
            compact: this.windowCompact,
            onTabChange: (index: number): void => {
              this.currentTab = index;
              this.navStack.clear();
            }
          })
        }
        .width('100%')
        .height('100%')
        .padding({ left: FLOAT_BAR_MARGIN_H, right: FLOAT_BAR_MARGIN_H, bottom: FLOAT_BAR_MARGIN_B })
        .justifyContent(FlexAlign.End)
        .hitTestBehavior(HitTestMode.Transparent)
      }

      if (this.model.overlay !== null) {
        this.overlayLayer(this.model.overlay)
      }

      ToastHost({
        messages: this.model.toastQueue.slice(),
        mode: this.model.effectiveColorMode(),
        onExpired: (): void => {
          this.model.dequeueToast();
        }
      })

      if (this.model.bubble !== null) {
        RejectBubble({
          peerAlias: this.model.bubble.peerAlias,
          mode: this.model.effectiveColorMode(),
          onTrust: (): void => {
            const fingerprint: string = this.model.bubble !== null ? this.model.bubble.fingerprint : '';
            this.model.dismissBubble();
            if (fingerprint !== '') {
              const param: DeviceDetailNavParam = { fingerprint: fingerprint };
              this.navStack.pushPath({ name: 'DeviceDetailPage', param: param });
            }
          },
          onClosed: (): void => {
            this.model.dismissBubble();
          }
        })
      }

      InAppNoticeCard({
        notices: this.model.noticeQueue.slice(),
        mode: this.model.effectiveColorMode(),
        onExpired: (): void => {
          this.model.dequeueNotice();
        },
        onAction: (route: NavIntent): void => {
          this.model.dequeueNotice();
          this.model.requestNavigation(route);
        }
      })

      SbCapsule({ model: this.model })
    }
    .width('100%')
    .height('100%')
    // 沉浸式单点避让：根 padding 承状态栏/导航指示条 inset，子组件自动
    // 让位（逐页 plumbing 面收敛）；背景铺全屏（padding 区同色无白边）
    .padding({ top: this.statusBarInset, bottom: this.navIndicatorInset })
    .backgroundColor(tokenColor('pageBackground', this.model.effectiveColorMode()))
  }
}
