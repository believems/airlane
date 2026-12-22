/**
 * 实况窗跟踪器（Live View Kit PROGRESS 模板生产形态，PocLiveView 语义转正）：
 * 单实例单 LiveView（固定 id），内部单调 sequence（start=1，update/finish 逐次
 * +1，错序系统拒）；update 再节流——引擎侧已有 100ms 进度节流，本层承袭 PoC
 * 定值 1s 频控窗（窗内中间进度吞掉，传满 100% 立即发），进度 max clamp 不回退。
 * 数据源=EngineRuntime 事件链（装配侧以快照投影驱动 startProgress/updateProgress/
 * finish，与 SbCapsule 同源）。点击回链携 WANT_ROUTE_KEY（receive→S06/session→S05）。
 * 创建必填字段（系统运行时校验，缺失抛 401）：ProgressLayout.nodeIcons（rawfile
 * 图标名，数组长度 [2,5]）、capsule.icon（rawfile 资源名）与 capsule.backgroundColor
 * （#ARGB，避开系统不推荐的黑/白/#FFF1F3F5）；update/finish 复用同一 view 对象
 * 沿用首帧图标/背景色。finish 置终态标题后 stop（keepTime 归档通知面板）。
 * 操作单飞闸：在途期间重复调用吞掉（频控语义，装配侧随快照自愈重试）。
 * 生产链路（前台服务合约/频控/进程存活/锁屏三位一体）挂真机，模拟器形态 PoC 已验。
 */
import { liveViewManager } from '@kit.LiveViewKit';
import { common, wantAgent, Want, WantAgent } from '@kit.AbilityKit';
import { BusinessError } from '@kit.BasicServicesKit';
import { WANT_ROUTE_KEY } from '../ui/viewmodel/NavParams';
import { localeString, localeStringFormat } from '../ui/theme/LocaleText';

export const LIVE_VIEW_ID = 9001;
export const LIVE_VIEW_EVENT = 'PROGRESS';
export const LIVE_VIEW_KEEP_TIME_S = 60;
export const LIVE_VIEW_UPDATE_INTERVAL_MS = 1000;
export const LIVE_VIEW_PROGRESS_FULL = 100;
const ENTRY_ABILITY = 'EntryAbility';
const CAPSULE_STATUS_SHOW = 1;
const CAPSULE_STATUS_END = -1;
const CAPSULE_BACKGROUND_COLOR = '#FF317AF7';
// nodeIcons 与 capsule.icon 为系统运行时必填（rawfile 资源名，起始图标兼作胶囊图标）
const NODE_ICON_START = 'poc-node-start.png';
const NODE_ICON_END = 'poc-node-end.png';

function clampProgress(progress: number): number {
  if (progress < 0) {
    return 0;
  }
  return progress > LIVE_VIEW_PROGRESS_FULL ? LIVE_VIEW_PROGRESS_FULL : progress;
}

export class LiveViewTracker {
  private context: common.UIAbilityContext;
  private log: (line: string) => void;
  private liveView: liveViewManager.LiveView | null = null;
  private sequenceValue: number = 0;
  private runningValue: boolean = false;
  private busy: boolean = false;
  private lastUpdateMs: number = -1;

  constructor(context: common.UIAbilityContext, log: (line: string) => void) {
    this.context = context;
    this.log = log;
  }

  isRunning(): boolean {
    return this.runningValue;
  }

  /**
   * 起进度实况窗：direction 映射标题（接收中/发送中），副题=对端·文件数；
   * 已启动/在途/系统实况窗开关关闭均静默跳过（装配侧随快照自愈）。
   */
  startProgress(direction: 'incoming' | 'outgoing', peerAlias: string, fileCount: number): void {
    if (this.runningValue || this.busy) {
      return;
    }
    const title: string = localeString(this.context, direction === 'incoming' ?
      $r('app.string.liveview_receiving') : $r('app.string.liveview_sending'));
    const subtitle: string = localeStringFormat(this.context, $r('app.string.liveview_peer_files'),
      peerAlias, fileCount);
    const route: string = direction === 'incoming' ? 'receive' : 'session';
    this.busy = true;
    this.startAsync(title, subtitle, route).catch((err: BusinessError): void => {
      this.log(`实况窗启动失败: ${err.message}`);
    }).then((): void => {
      this.busy = false;
    });
  }

  /** 进度更新：max clamp+1s 频控再节流（传满立即发）；未启动/在途吞掉。 */
  updateProgress(percent: number): void {
    const view: liveViewManager.LiveView | null = this.liveView;
    if (!this.runningValue || this.busy || view === null) {
      return;
    }
    const layout: liveViewManager.ProgressLayout =
      view.liveViewData.primary.layoutData as liveViewManager.ProgressLayout;
    const effective: number = Math.max(layout.progress, clampProgress(percent));
    const now: number = Date.now();
    const immediate: boolean = effective >= LIVE_VIEW_PROGRESS_FULL;
    const windowPassed: boolean = this.lastUpdateMs < 0 ||
      now - this.lastUpdateMs >= LIVE_VIEW_UPDATE_INTERVAL_MS;
    if (!immediate && !windowPassed) {
      return;
    }
    this.busy = true;
    this.sequenceValue += 1;
    view.sequence = this.sequenceValue;
    layout.progress = effective;
    const capsule: liveViewManager.ProgressCapsule =
      view.liveViewData.capsule as liveViewManager.ProgressCapsule;
    capsule.progress = effective;
    liveViewManager.updateLiveView(view).then((): void => {
      this.lastUpdateMs = Date.now();
    }).catch((err: BusinessError): void => {
      this.log(`实况窗更新失败: ${err.message}`);
    }).then((): void => {
      this.busy = false;
    });
  }

  /** 终态收尾：置终态标题（完成/失败）+胶囊 END→stop（keepTime 归档）。 */
  finish(kind: 'completed' | 'failed'): void {
    const view: liveViewManager.LiveView | null = this.liveView;
    if (!this.runningValue || this.busy || view === null) {
      return;
    }
    this.busy = true;
    this.runningValue = false;
    view.liveViewData.primary.title = localeString(this.context, kind === 'completed' ?
      $r('app.string.liveview_complete') : $r('app.string.liveview_failed'));
    this.sequenceValue += 1;
    view.sequence = this.sequenceValue;
    const capsule: liveViewManager.ProgressCapsule =
      view.liveViewData.capsule as liveViewManager.ProgressCapsule;
    capsule.status = CAPSULE_STATUS_END;
    liveViewManager.stopLiveView(view).catch((err: BusinessError): void => {
      this.log(`实况窗收尾失败: ${err.message}`);
    }).then((): void => {
      this.liveView = null;
      this.lastUpdateMs = -1;
      this.busy = false;
    });
  }

  private async startAsync(title: string, subtitle: string, route: string): Promise<void> {
    const enabled: boolean = await liveViewManager.isLiveViewEnabled();
    if (!enabled) {
      this.log('实况窗未启用（系统设置通知面实况窗开关）');
      return;
    }
    const agent: WantAgent = await this.makeClickAgent(route);
    const layout: liveViewManager.ProgressLayout = {
      layoutType: liveViewManager.LayoutType.LAYOUT_TYPE_PROGRESS,
      progress: 0,
      nodeIcons: [NODE_ICON_START, NODE_ICON_END]
    };
    const subtitleText: liveViewManager.RichText = { text: subtitle };
    const primary: liveViewManager.PrimaryData = {
      title: title,
      content: [subtitleText],
      keepTime: LIVE_VIEW_KEEP_TIME_S,
      clickAction: agent,
      layoutData: layout
    };
    const capsule: liveViewManager.ProgressCapsule = {
      type: liveViewManager.CapsuleType.CAPSULE_TYPE_PROGRESS,
      status: CAPSULE_STATUS_SHOW,
      icon: NODE_ICON_START,
      backgroundColor: CAPSULE_BACKGROUND_COLOR,
      max: LIVE_VIEW_PROGRESS_FULL,
      progress: 0,
      indeterminate: true
    };
    const data: liveViewManager.LiveViewData = { primary: primary, capsule: capsule };
    this.sequenceValue = 1;
    const view: liveViewManager.LiveView = {
      id: LIVE_VIEW_ID,
      event: LIVE_VIEW_EVENT,
      sequence: this.sequenceValue,
      isMute: true,
      liveViewData: data
    };
    await liveViewManager.startLiveView(view);
    this.liveView = view;
    this.runningValue = true;
    this.lastUpdateMs = Date.now();
    this.log(`实况窗已启动 seq=${this.sequenceValue} route=${route}`);
  }

  private async makeClickAgent(route: string): Promise<WantAgent> {
    const parameters: Record<string, Object> = {};
    parameters[WANT_ROUTE_KEY] = route;
    const want: Want = {
      bundleName: this.context.abilityInfo.bundleName,
      abilityName: ENTRY_ABILITY,
      parameters: parameters
    };
    const info: wantAgent.WantAgentInfo = {
      wants: [want],
      actionType: wantAgent.OperationType.START_ABILITY,
      requestCode: 0,
      actionFlags: [wantAgent.WantAgentFlags.UPDATE_PRESENT_FLAG]
    };
    return wantAgent.getWantAgent(info);
  }
}
