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
import { AppHost, ReceiveNavParam } from '../ui/AppHost';
import { AppViewModel, OverlayState } from '../ui/AppModels';
import { AppDispatch } from '../ui/viewmodel/AppDispatch';
import { NavIntent, ComposeNavParam, DeviceDetailNavParam, BatchNavParam,
  DoneNavParam, receiveNavAction } from '../ui/viewmodel/NavParams';
import { ReceiveSavedRef } from '../ui/viewmodel/ReceiveViewModel';
import { ReceiveConfirmSheet } from '../ui/components/ReceiveConfirmSheet';
import { PeerPinDialog } from '../ui/components/PeerPinDialog';
import { ToastHost } from '../ui/components/ToastHost';
import { RejectBubble } from '../ui/components/RejectBubble';
import { SbCapsule } from '../ui/components/SbCapsule';

/**
 * 主容器（产品路径宿主）：底部三页签 Tabs+Navigation 二级栈；AppHost 挂载
 * （真实 EngineRuntime 经 AppViewModel/AppDispatch 注入各屏，非预览注入）+
 * Overlay 宿主层（确认卡/PIN 对话框——AppHost 挂起恢复驱动）+ToastHost/
 * RejectBubble/SbCapsule 全局呈现。页签切换清空二级栈回根屏；回链导航意图
 * （Want 回链/胶囊点击）经 model.navIntent 消费。返回手势：确认卡=拒绝、
 * PIN 对话框=取消（A 稿 5.1/5.2），其余交 Navigation 弹栈。
 * PocDiscovery 为 router 独立页（开发验证面不迁 Navigation）。
 */

/** 二级页分发上下文（全局 @Builder 消费——宿主单实例装载）。 */
interface ProductNavContext {
  model: AppViewModel;
  dispatch: AppDispatch | null;
  nav: NavPathStack;
  host: AppHost | null;
}

const productNavContext: ProductNavContext = {
  model: new AppViewModel(),
  dispatch: null,
  nav: new NavPathStack(),
  host: null
};

/** 路由参数纯数据复制（navDestination param 载体直传 V2 @Param 会致构造失败）。 */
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

/** 二级页分发 builder（全局 @Builder——navDestination 注册形态要求）。 */
@Builder
function productPageMap(name: string, param: object) {
  if (name === 'DonePage') {
    NavDestination() {
      DonePage({
        model: productNavContext.model,
        dispatch: productNavContext.dispatch,
        navStack: productNavContext.nav,
        param: doneParamOf(param)
      })
    }
    .hideTitleBar(true)
  } else if (name === 'ComposePage') {
    NavDestination() {
      ComposePage({
        model: productNavContext.model,
        dispatch: productNavContext.dispatch,
        navStack: productNavContext.nav,
        initialTargets: composeTargetsOf(param)
      })
    }
    .hideTitleBar(true)
  } else if (name === 'BatchPage') {
    NavDestination() {
      BatchPage({
        model: productNavContext.model,
        dispatch: productNavContext.dispatch,
        navStack: productNavContext.nav,
        param: batchParamOf(param)
      })
    }
    .hideTitleBar(true)
  } else if (name === 'ReceiveProgressPage') {
    NavDestination() {
      ReceiveProgressPage({
        model: productNavContext.model,
        dispatch: productNavContext.dispatch,
        navStack: productNavContext.nav,
        sessionId: receiveParamOf(param).sessionId,
        request: receiveParamOf(param).request,
        savedRef: receiveParamOf(param).savedRef
      })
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
        fingerprint: detailFingerprintOf(param)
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

  @Monitor('model.navIntent')
  onNavIntent(): void {
    const intent: NavIntent | null = this.model.navIntent;
    if (intent === null) {
      return;
    }
    this.model.consumeNavigation();
    this.navigate(intent);
  }

  /** 回链导航消费：history→页签切换；session→S05（无参快照重建）；receive→S06（栈顶已在则替换去重）。 */
  private navigate(intent: NavIntent): void {
    if (intent.route === 'history') {
      this.currentTab = 1;
      this.navStack.clear();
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
        .fontColor([this.currentTab === index ? '#0A59F7' : '#7D8798'])
      Text(label)
        .fontSize(10)
        .fontColor(this.currentTab === index ? '#0A59F7' : '#7D8798')
    }
    .width('100%')
    .height(48)
    .justifyContent(FlexAlign.Center)
  }

  /** Overlay 宿主层（判别联合按 kind 分发；resolve 唯一出口经 AppHost 落定）。 */
  @Builder
  overlayLayer(overlay: OverlayState) {
    if (overlay.kind === 'receiveConfirm') {
      ReceiveConfirmSheet({
        request: overlay.request,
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

  build() {
    Stack({ alignContent: Alignment.Top }) {
      Navigation(this.navStack) {
        Tabs({ barPosition: BarPosition.End, index: this.currentTab }) {
          TabContent() {
            HomePage({ model: this.model, dispatch: this.dispatch, navStack: this.navStack })
          }
          .tabBar(this.tabItem(0, $r('sys.symbol.house'), $r('app.string.tab_home')))

          TabContent() {
            HistoryPage({ model: this.model, dispatch: this.dispatch, navStack: this.navStack })
          }
          .tabBar(this.tabItem(1, $r('sys.symbol.clock'), $r('app.string.tab_history')))

          TabContent() {
            SettingsPage({ model: this.model, dispatch: this.dispatch, navStack: this.navStack })
          }
          .tabBar(this.tabItem(2, $r('sys.symbol.gearshape'), $r('app.string.tab_settings')))
        }
        .scrollable(false)
        .barHeight(48)
        .onChange((index: number) => {
          this.currentTab = index;
          this.navStack.clear();
        })
      }
      .mode(NavigationMode.Stack)
      .hideTitleBar(true)
      .navDestination(productPageMap)
      .width('100%')
      .height('100%')

      if (this.model.overlay !== null) {
        this.overlayLayer(this.model.overlay)
      }

      ToastHost({
        messages: this.model.toastQueue.slice(),
        onExpired: (): void => {
          this.model.dequeueToast();
        }
      })

      if (this.model.bubble !== null) {
        RejectBubble({
          peerAlias: this.model.bubble.peerAlias,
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

      SbCapsule({ model: this.model })
    }
    .width('100%')
    .height('100%')
  }
}
