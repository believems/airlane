import { liveViewManager } from '@kit.LiveViewKit';
import { common, wantAgent, Want, WantAgent } from '@kit.AbilityKit';
import { PocLog } from '../PocLog';

export const POC_LIVE_VIEW_ID = 9001;
export const POC_LIVE_VIEW_EVENT = 'PROGRESS';
export const POC_LIVE_VIEW_KEEP_TIME_S = 60;
export const POC_LIVE_VIEW_UPDATE_INTERVAL_MS = 1000;
export const POC_LIVE_VIEW_PROGRESS_FULL = 100;
const POC_ENTRY_ABILITY = 'EntryAbility';
const POC_CAPSULE_STATUS_SHOW = 1;
const POC_CAPSULE_STATUS_END = -1;
// 胶囊背景色（#ARGB）：取进度条系统默认蓝，避开不推荐的黑/白/#FFF1F3F5。
const POC_CAPSULE_BACKGROUND_COLOR = '#FF317AF7';
// PROGRESS 模板创建时 nodeIcons 与 capsule.icon 均为系统运行时必填
// （缺失抛 401 参数错）；字符串值为 resources/rawfile 内资源名，
// nodeIcons 数组长度 [2,5]，capsule.icon 长度 ≤255。起始图标兼作胶囊图标。
const POC_NODE_ICON_START = 'poc-node-start.png';
const POC_NODE_ICON_END = 'poc-node-end.png';

function pocClampProgress(progress: number): number {
  if (progress < 0) {
    return 0;
  }
  return progress > POC_LIVE_VIEW_PROGRESS_FULL ? POC_LIVE_VIEW_PROGRESS_FULL : progress;
}

/**
 * 实况窗封装（Live View Kit，LAYOUT_TYPE_PROGRESS 进度模板）：
 * - 单实例单 LiveView（固定 id），内部维护单调 sequence——start=1，
 *   update/stop 逐次 +1（错序系统抛 1003500011）；
 * - update 节流：距上次发送不足 1s 的中间进度吞掉只打点，
 *   传满 100% 立即发不节流；进度 max clamp 不回退；
 * - 标题/副题走 primary.title/content，进度走 ProgressLayout.progress
 *   与 ProgressCapsule（百分比形态）双通道；keepTime 为结束后通知面板归档秒数；
 * - 创建必填字段按 d.ts 核全：顶层 id/event/liveViewData、primary、
 *   layoutType/progress、capsule.type/status 为类型级必填；
 *   ProgressLayout.nodeIcons（rawfile 图标名，数组长度 [2,5]）、
 *   capsule.icon（rawfile 资源名 ≤255）与 capsule.backgroundColor（#ARGB）
 *   为系统运行时必填（d.ts 标 optional 但创建即校验，缺失抛 401）；
 *   update/stop 复用同一 view 对象沿用首帧图标/背景色；
 * - 点击回链 EntryAbility（wantAgent actionType/actionFlags 新字段形态）。
 */
export class PocLiveView {
  private context: common.UIAbilityContext;
  private liveView: liveViewManager.LiveView | null = null;
  private sequenceValue: number = 0;
  private runningValue: boolean = false;
  private lastUpdateMs: number = -1;

  constructor(context: common.UIAbilityContext) {
    this.context = context;
  }

  isRunning(): boolean {
    return this.runningValue;
  }

  lastSequence(): number {
    return this.sequenceValue;
  }

  async isEnabled(): Promise<boolean> {
    const enabled: boolean = await liveViewManager.isLiveViewEnabled();
    PocLog.append('liveview', `isLiveViewEnabled=${enabled}`);
    return enabled;
  }

  async start(title: string, subtitle: string, progress: number): Promise<void> {
    if (this.runningValue) {
      throw new Error('实况窗已启动，不可重复 start');
    }
    const enabled: boolean = await this.isEnabled();
    if (!enabled) {
      throw new Error('实况窗未启用（系统设置通知面实况窗开关）');
    }
    const agent: WantAgent = await this.makeClickAgent();
    const initial: number = pocClampProgress(progress);
    const layout: liveViewManager.ProgressLayout = {
      layoutType: liveViewManager.LayoutType.LAYOUT_TYPE_PROGRESS,
      progress: initial,
      nodeIcons: [POC_NODE_ICON_START, POC_NODE_ICON_END]
    };
    const subtitleText: liveViewManager.RichText = { text: subtitle };
    const primary: liveViewManager.PrimaryData = {
      title: title,
      content: [subtitleText],
      keepTime: POC_LIVE_VIEW_KEEP_TIME_S,
      clickAction: agent,
      layoutData: layout
    };
    const capsule: liveViewManager.ProgressCapsule = {
      type: liveViewManager.CapsuleType.CAPSULE_TYPE_PROGRESS,
      status: POC_CAPSULE_STATUS_SHOW,
      // 胶囊图标系统运行时必填（d.ts 标 optional，创建即校验，缺失抛 401
      // 「capsule.icon must be string | image.PixelMap」）；取 rawfile 资源名，
      // 长度 ≤255。update/stop 复用同一 view 对象，系统沿用首帧图标。
      icon: POC_NODE_ICON_START,
      // 胶囊背景色同为系统运行时必填（缺失抛 401「capsule.backgroundColor
      // must be string」）；#ARGB 8 位 hex，避开系统不推荐的黑/白/#FFF1F3F5。
      backgroundColor: POC_CAPSULE_BACKGROUND_COLOR,
      max: POC_LIVE_VIEW_PROGRESS_FULL,
      progress: initial,
      indeterminate: true
    };
    const data: liveViewManager.LiveViewData = { primary: primary, capsule: capsule };
    this.sequenceValue = 1;
    const view: liveViewManager.LiveView = {
      id: POC_LIVE_VIEW_ID,
      event: POC_LIVE_VIEW_EVENT,
      sequence: this.sequenceValue,
      isMute: true,
      liveViewData: data
    };
    const result: liveViewManager.LiveViewResult = await liveViewManager.startLiveView(view);
    this.liveView = view;
    this.runningValue = true;
    this.lastUpdateMs = Date.now();
    PocLog.append('liveview',
      `start seq=${this.sequenceValue} progress=${initial} resultCode=${result.resultCode}`);
  }

  async update(progress: number): Promise<void> {
    const view: liveViewManager.LiveView = this.requireRunning('update');
    const requested: number = pocClampProgress(progress);
    const layout: liveViewManager.ProgressLayout =
      view.liveViewData.primary.layoutData as liveViewManager.ProgressLayout;
    const effective: number = Math.max(layout.progress, requested);
    const now: number = Date.now();
    const immediate: boolean = effective >= POC_LIVE_VIEW_PROGRESS_FULL;
    const windowPassed: boolean = this.lastUpdateMs < 0 ||
      now - this.lastUpdateMs >= POC_LIVE_VIEW_UPDATE_INTERVAL_MS;
    if (!immediate && !windowPassed) {
      PocLog.append('liveview',
        `update 节流吞 progress=${effective}（距上次 ${now - this.lastUpdateMs}ms < ${POC_LIVE_VIEW_UPDATE_INTERVAL_MS}ms）`);
      return;
    }
    this.sequenceValue += 1;
    view.sequence = this.sequenceValue;
    layout.progress = effective;
    const capsule: liveViewManager.ProgressCapsule =
      view.liveViewData.capsule as liveViewManager.ProgressCapsule;
    capsule.progress = effective;
    const result: liveViewManager.LiveViewResult = await liveViewManager.updateLiveView(view);
    this.lastUpdateMs = Date.now();
    PocLog.append('liveview',
      `update seq=${this.sequenceValue} progress=${effective} resultCode=${result.resultCode}`);
  }

  async stop(): Promise<void> {
    const view: liveViewManager.LiveView = this.requireRunning('stop');
    this.sequenceValue += 1;
    view.sequence = this.sequenceValue;
    const capsule: liveViewManager.ProgressCapsule =
      view.liveViewData.capsule as liveViewManager.ProgressCapsule;
    capsule.status = POC_CAPSULE_STATUS_END;
    const result: liveViewManager.LiveViewResult = await liveViewManager.stopLiveView(view);
    this.runningValue = false;
    this.liveView = null;
    this.lastUpdateMs = -1;
    PocLog.append('liveview',
      `stop seq=${this.sequenceValue} resultCode=${result.resultCode}（keepTime=${POC_LIVE_VIEW_KEEP_TIME_S}s 归档）`);
  }

  private requireRunning(operation: string): liveViewManager.LiveView {
    const view: liveViewManager.LiveView | null = this.liveView;
    if (!this.runningValue || view === null) {
      throw new Error(`实况窗未启动，${operation} 被拒`);
    }
    return view;
  }

  private async makeClickAgent(): Promise<WantAgent> {
    const want: Want = {
      bundleName: this.context.abilityInfo.bundleName,
      abilityName: POC_ENTRY_ABILITY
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
