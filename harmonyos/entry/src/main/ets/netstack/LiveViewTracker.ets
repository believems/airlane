/**
 * 实况窗跟踪器（Live View Kit PROGRESS 模板生产形态，PocLiveView 语义转正）：
 * 单实例单活跃 LiveView（id=base+代际递增，归档窗内不复用同 id），内部单调
 * sequence（进程内永续递增不重置，update/finish 逐次 +1——SDK 契约：同 id
 * 新版本号须大于系统记忆值，跨 start 重置即撞序）；update 再节流——引擎侧
 * 已有 100ms 进度节流，本层承袭 PoC 定值 1s 频控窗（窗内中间进度吞掉，传满
 * 100% 立即发），进度 max clamp 不回退。
 * 数据源=EngineRuntime 事件链（装配侧以快照投影驱动 startProgress/updateProgress/
 * finish，与 SbCapsule 同源）。点击回链携 WANT_ROUTE_KEY（receive→S06/session→S05）。
 * 创建必填字段（系统运行时校验，缺失抛 401）：ProgressLayout.nodeIcons（rawfile
 * 图标名，数组长度 [2,5]）、capsule.icon（rawfile 资源名）与 capsule.backgroundColor
 * （#ARGB，避开系统不推荐的黑/白/#FFF1F3F5）；update/finish 复用同一 view 对象
 * 沿用首帧图标/背景色。finish 置终态标题后 stop（keepTime 归档通知面板）。
 * 同 id 冲突消解（动态 id 代际/时锚重建）：stop 后 keepTime 归档窗内系统仍
 * 以同 id 在册（归档不可 stop 清除——1003500010 has-ended），复开实况窗撞
 * 1003500006「already exists」为死局，故 id 取代际递增（base+代际，旧归档
 * 卡自然过期互不干扰）；撞 006 即代际 +1 重试；撞 1003500011「sequence is
 * incorrect」（跨进程版本号记忆）→序号时锚重置（epoch 秒，int32 值域内）。
 * 权益未开通落闸：startLiveView 以 1003500005 拒绝（应用未获 Live View Kit
 * 实况窗权益——仅真机校验，进程内恒定）即进程内落闸，此后装配侧每次快照
 * 驱动在 startProgress 入口静默返回（零 kit 调用零日志），仅首报记一条日志；
 * 进程重启重新判定。其余启动失败不落闸，装配侧随快照自愈重试。
 * 操作单飞闸：在途期间重复调用吞掉（频控语义，装配侧随快照自愈重试）。
 * 编排件零 kit/资源直连：kit 调用面与文案亦经构造注入（设备装配见
 * deviceLiveViewTracker；LocalUnit 以假件驱动启动编排全链）。
 * 生产链路（前台服务合约/频控/进程存活/锁屏三位一体）挂真机，模拟器形态 PoC 已验。
 */
import { liveViewManager } from '@kit.LiveViewKit';
import { common, wantAgent, Want, WantAgent } from '@kit.AbilityKit';
import { BusinessError } from '@kit.BasicServicesKit';
import { WANT_ROUTE_KEY } from '../ui/viewmodel/NavParams';
import { localeString, localeStringFormat } from '../ui/theme/LocaleText';

export const LIVE_VIEW_ID_BASE = 9001;
export const LIVE_VIEW_EVENT = 'PROGRESS';
export const LIVE_VIEW_KEEP_TIME_S = 60;
export const LIVE_VIEW_UPDATE_INTERVAL_MS = 1000;
export const LIVE_VIEW_PROGRESS_FULL = 100;
/** startLiveView 同 id 在册错误码（SDK：keepTime 归档窗/残留实例占 id）。 */
export const LIVE_VIEW_ERROR_ALREADY_EXISTS = 1003500006;
/** start/update 版本号错误码（SDK：新序须大于系统记忆值）。 */
export const LIVE_VIEW_ERROR_SEQUENCE_INCORRECT = 1003500011;
/** startLiveView 权益未开通错误码（SDK：应用未获 Live View Kit 实况窗权益，仅真机校验）。 */
export const LIVE_VIEW_ERROR_RIGHT_NOT_ENABLED = 1003500005;
/** sequence 值域上界（SDK [0, 2147483647]），时锚重置 clamp 面。 */
export const LIVE_VIEW_SEQUENCE_MAX = 2147483647;
/** 启动恢复有界次数（bump 链长上界：单失败握手廉价，超出由装配侧快照自愈兜底）。 */
export const LIVE_VIEW_START_MAX_ATTEMPTS = 8;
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

/**
 * startLiveView 同 id 在册判定（host 可验纯函数）：SDK 错误码 1003500006 单源，
 * message 文案兜底（错误码缺席时按系统文案识别同一失败）。
 */
export function isLiveViewAlreadyExists(code: number | undefined, message: string): boolean {
  if (code === LIVE_VIEW_ERROR_ALREADY_EXISTS) {
    return true;
  }
  return message.includes('The liveView already exists');
}

/**
 * 版本号回退判定（host 可验纯函数）：SDK 错误码 1003500011 单源，message
 * 文案兜底（同 id 跨进程残留：前进程版本记忆＞本进程新 start 序）。
 */
export function isLiveViewSequenceIncorrect(code: number | undefined, message: string): boolean {
  if (code === LIVE_VIEW_ERROR_SEQUENCE_INCORRECT) {
    return true;
  }
  return message.includes('sequence is incorrect');
}

/**
 * 实况窗权益未开通判定（host 可验纯函数）：SDK 错误码 1003500005 单源，
 * message 文案兜底（错误码缺席时按系统文案识别同一失败）。
 */
export function isLiveViewRightNotEnabled(code: number | undefined, message: string): boolean {
  if (code === LIVE_VIEW_ERROR_RIGHT_NOT_ENABLED) {
    return true;
  }
  return message.includes('The right of liveView is not enabled');
}

/**
 * 启动恢复决策（host 可验纯函数，恢复面单源）：none=原样上抛；
 * bump_id=同 id 在册（keepTime 归档窗占 id，归档不可 stop 清除——代际递增
 * 换新 id 重试）；reanchor_sequence=版本号低于系统记忆（时锚重建）；
 * latch_right_denied=实况窗权益未开通（进程内恒定——落闸后不再启动）。同 id
 * 在册换 id 后仍可能撞版本号回退，调用方有界循环逐恢复面消化。
 */
export type LiveViewStartRecovery =
  'none' | 'bump_id' | 'reanchor_sequence' | 'latch_right_denied';

export function startRecoveryPlan(code: number | undefined, message: string): LiveViewStartRecovery {
  if (isLiveViewAlreadyExists(code, message)) {
    return 'bump_id';
  }
  if (isLiveViewSequenceIncorrect(code, message)) {
    return 'reanchor_sequence';
  }
  if (isLiveViewRightNotEnabled(code, message)) {
    return 'latch_right_denied';
  }
  return 'none';
}

/**
 * 时锚序号（host 可验纯函数）：epoch 秒锚定（int32 值域内，远大于任何
 * 历史小序号），跨进程残留恢复面用——重置后单调续走。
 */
export function sequenceAnchorAt(nowMs: number): number {
  const anchor: number = Math.floor(nowMs / 1000);
  if (anchor > LIVE_VIEW_SEQUENCE_MAX) {
    return LIVE_VIEW_SEQUENCE_MAX;
  }
  return anchor;
}

/**
 * Live View Kit 调用面（跟踪器唯一 kit 出口）：设备件直绑 liveViewManager/
 * wantAgent；LocalUnit 以假件驱动启动编排（单飞/有界恢复/权益落闸）。
 */
export interface LiveViewKitFace {
  isEnabled(): Promise<boolean>;

  start(view: liveViewManager.LiveView): Promise<liveViewManager.LiveViewResult>;

  update(view: liveViewManager.LiveView): Promise<liveViewManager.LiveViewResult>;

  stop(view: liveViewManager.LiveView): Promise<liveViewManager.LiveViewResult>;

  clickAgent(route: string): Promise<WantAgent>;
}

/** 实况窗文案面（标题/副题/终态标题；设备件经应用资源随应用偏好语言解析）。 */
export interface LiveViewTextFace {
  progressTitle(direction: 'incoming' | 'outgoing'): string;

  progressSubtitle(peerAlias: string, fileCount: number): string;

  finishTitle(kind: 'completed' | 'failed'): string;
}

/** kit 设备件：直绑 Live View Kit 与 WantAgent（回链 EntryAbility 携路由参数）。 */
class LiveViewKitDevice implements LiveViewKitFace {
  private context: common.UIAbilityContext;

  constructor(context: common.UIAbilityContext) {
    this.context = context;
  }

  isEnabled(): Promise<boolean> {
    return liveViewManager.isLiveViewEnabled();
  }

  start(view: liveViewManager.LiveView): Promise<liveViewManager.LiveViewResult> {
    return liveViewManager.startLiveView(view);
  }

  update(view: liveViewManager.LiveView): Promise<liveViewManager.LiveViewResult> {
    return liveViewManager.updateLiveView(view);
  }

  stop(view: liveViewManager.LiveView): Promise<liveViewManager.LiveViewResult> {
    return liveViewManager.stopLiveView(view);
  }

  async clickAgent(route: string): Promise<WantAgent> {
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

/** 文案设备件：应用资源解析（localeString 随应用偏好语言，与 $r 渲染同口径）。 */
class LiveViewResourceText implements LiveViewTextFace {
  private context: common.UIAbilityContext;

  constructor(context: common.UIAbilityContext) {
    this.context = context;
  }

  progressTitle(direction: 'incoming' | 'outgoing'): string {
    return localeString(this.context, direction === 'incoming' ?
      $r('app.string.liveview_receiving') : $r('app.string.liveview_sending'));
  }

  progressSubtitle(peerAlias: string, fileCount: number): string {
    return localeStringFormat(this.context, $r('app.string.liveview_peer_files'), peerAlias, fileCount);
  }

  finishTitle(kind: 'completed' | 'failed'): string {
    return localeString(this.context, kind === 'completed' ?
      $r('app.string.liveview_complete') : $r('app.string.liveview_failed'));
  }
}

export class LiveViewTracker {
  private kit: LiveViewKitFace;
  private texts: LiveViewTextFace;
  private log: (line: string) => void;
  private liveView: liveViewManager.LiveView | null = null;
  private sequenceValue: number = 0;
  private idGeneration: number = 0;
  private runningValue: boolean = false;
  private busy: boolean = false;
  private lastUpdateMs: number = -1;
  /** 权益未开通落闸态（进程内恒定：startLiveView 以 1003500005 拒绝过启动）。 */
  private rightDeniedValue: boolean = false;

  constructor(kit: LiveViewKitFace, texts: LiveViewTextFace, log: (line: string) => void) {
    this.kit = kit;
    this.texts = texts;
    this.log = log;
  }

  isRunning(): boolean {
    return this.runningValue;
  }

  /**
   * 起进度实况窗：direction 映射标题（接收中/发送中），副题=对端·文件数；
   * 已启动/在途/权益未开通落闸/系统实况窗开关关闭均静默跳过（装配侧随快照
   * 自愈重试；落闸态进程内零 kit 调用零日志）。
   */
  startProgress(direction: 'incoming' | 'outgoing', peerAlias: string, fileCount: number): void {
    if (this.runningValue || this.busy || this.rightDeniedValue) {
      return;
    }
    const title: string = this.texts.progressTitle(direction);
    const subtitle: string = this.texts.progressSubtitle(peerAlias, fileCount);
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
    this.kit.update(view).then((): void => {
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
    view.liveViewData.primary.title = this.texts.finishTitle(kind);
    this.sequenceValue += 1;
    view.sequence = this.sequenceValue;
    const capsule: liveViewManager.ProgressCapsule =
      view.liveViewData.capsule as liveViewManager.ProgressCapsule;
    capsule.status = CAPSULE_STATUS_END;
    this.kit.stop(view).catch((err: BusinessError): void => {
      this.log(`实况窗收尾失败: ${err.message}`);
    }).then((): void => {
      this.liveView = null;
      this.lastUpdateMs = -1;
      this.busy = false;
    });
  }

  private async startAsync(title: string, subtitle: string, route: string): Promise<void> {
    const enabled: boolean = await this.kit.isEnabled();
    if (!enabled) {
      this.log('实况窗未启用（系统设置通知面实况窗开关）');
      return;
    }
    const agent: WantAgent = await this.kit.clickAgent(route);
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
    // 进程内永续单调（不重置）：SDK 同 id 新版本号须大于系统记忆值，跨 start
    // 重置即撞 1003500011（前次实况窗 stop 后 keepTime 归档窗内记忆仍在）
    this.sequenceValue += 1;
    const view: liveViewManager.LiveView = {
      id: LIVE_VIEW_ID_BASE + this.idGeneration,
      event: LIVE_VIEW_EVENT,
      sequence: this.sequenceValue,
      isMute: true,
      liveViewData: data
    };
    const started: boolean = await this.startLiveViewResilient(view);
    if (!started) {
      return;
    }
    this.liveView = view;
    this.runningValue = true;
    this.lastUpdateMs = Date.now();
    this.log(`实况窗已启动 id=${view.id} seq=${this.sequenceValue} route=${route}`);
  }

  /**
   * 启动恢复面（有界循环逐恢复面消化）：同 id 在册（keepTime 归档窗占 id/
   * 杀进程残留实例占 id——归档不可 stop 清除）→id 代际递增换新 id 重试
   * （旧归档卡自然过期）；版本号低于系统记忆（跨进程残留）→时锚重建（序
   * 号 epoch 秒锚定后单调续走）。界 8：单次 bump 仅一次廉价失败握手，杀进程
   * 残留累积至数个 id 时仍能一次起窗收敛；超出界由装配侧随快照自愈重试兜底。
   * 权益未开通（1003500005：应用未获 Live View Kit 实况窗权益，进程内恒定）
   * →落闸返 false：进程内不再启动，仅首报记一条日志。其余错误原样上抛
   * （既有失败呈现不掩盖，装配侧随快照重试）。
   */
  private async startLiveViewResilient(view: liveViewManager.LiveView): Promise<boolean> {
    for (let attempt: number = 0; attempt < LIVE_VIEW_START_MAX_ATTEMPTS; attempt += 1) {
      try {
        await this.kit.start(view);
        return true;
      } catch (err) {
        const businessError: BusinessError = err as BusinessError;
        const plan: LiveViewStartRecovery =
          startRecoveryPlan(businessError.code, businessError.message ?? '');
        if (plan === 'bump_id') {
          this.idGeneration += 1;
          view.id = LIVE_VIEW_ID_BASE + this.idGeneration;
          this.log(`实况窗同 id 在册（keepTime 归档窗），代际递增 id=${view.id}`);
        } else if (plan === 'reanchor_sequence') {
          this.sequenceValue = sequenceAnchorAt(Date.now());
          view.sequence = this.sequenceValue;
          this.log(`实况窗版本号低于系统记忆（跨进程残留），时锚重建 seq=${this.sequenceValue}`);
        } else if (plan === 'latch_right_denied') {
          this.rightDeniedValue = true;
          this.log(`实况窗权益未开通（应用未获 Live View Kit 实况窗权益），进程内不再启动实况窗: ` +
            `${businessError.message ?? ''}`);
          return false;
        } else {
          throw new Error(businessError.message ?? 'liveview_start_failed');
        }
      }
    }
    throw new Error('liveview_start_retries_exhausted');
  }
}

/** 设备装配：kit 设备件＋应用资源文案件（装配侧消费；LocalUnit 以假件直构）。 */
export function deviceLiveViewTracker(context: common.UIAbilityContext,
  log: (line: string) => void): LiveViewTracker {
  return new LiveViewTracker(new LiveViewKitDevice(context), new LiveViewResourceText(context), log);
}
