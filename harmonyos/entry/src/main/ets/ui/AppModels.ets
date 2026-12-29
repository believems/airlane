/**
 * @ObservedV2 根状态薄壳（B 稿 §5 MVI：事件→静默 refresh→快照投影）：仅持
 * @Trace 状态字段与转发方法——stale 判定与快照合并等判定逻辑全部落 runtime
 * 纯函数（Snapshot.ets 的 staleSnapshot/mergeSnapshot），判定语义 host 经纯
 * 函数钉死，不依赖装饰类 host import 可验性。
 *
 * OverlayState 状态机：kind=receiveConfirm/peerPin/confirm/rename/picker
 * 五类挂起态（各携 resolve 回调——决策结果唯一出口，值流不落状态文本）；
 * bubble/toast 为独立队列面（气泡单槽后来替换/Toast FIFO 逐条消隐）；
 * navIntent 为回链导航意图单槽（Want 回链/胶囊点击/系统分享回链经此入
 * Index 宿主消费；compose 路由携 ComposePreset 预置，消费侧 ?? null 兜底）。
 */
import { ConfigurationConstant } from '@kit.AbilityKit';
import { AppSnapshot, AppearanceSetting, staleSnapshot } from '../runtime/Snapshot';
import { IncomingRequest } from '../policy/IncomingTransferHandler';
import { PinPromptOutcome } from '../runtime/OutboundCoordinator';
import { NavIntent } from './viewmodel/NavParams';
import { TokenColorMode } from './theme/Token';

export { AppearanceSetting };

/** 三档→生效色彩模式解析纯函数（host 可验；systemDark 由装配侧注入）。 */
export function resolveEffectiveColorMode(appearance: AppearanceSetting, systemDark: boolean): TokenColorMode {
  if (appearance === 'light') {
    return 'light';
  }
  if (appearance === 'dark') {
    return 'dark';
  }
  return systemDark ? 'dark' : 'light';
}

/** 三档→系统枚举单源映射（AppHost 唯一消费：系统外观强制/恢复跟随）。 */
export function appearanceColorModeOf(appearance: AppearanceSetting): ConfigurationConstant.ColorMode {
  if (appearance === 'dark') {
    return ConfigurationConstant.ColorMode.COLOR_MODE_DARK;
  }
  if (appearance === 'light') {
    return ConfigurationConstant.ColorMode.COLOR_MODE_LIGHT;
  }
  return ConfigurationConstant.ColorMode.COLOR_MODE_NOT_SET;
}

/** 外观应用幂等 gate 判定（null 首调恒 true/同值 false/异值 true——档位不变零重调）。 */
export function shouldApplyAppearance(lastApplied: AppearanceSetting | null, appearance: AppearanceSetting): boolean {
  return lastApplied !== appearance;
}

/** 接收确认挂起态（A 稿 5.1：resolve true=接受/false=拒绝；返回=拒绝）。 */
export interface ReceiveConfirmOverlay {
  kind: 'receiveConfirm';
  request: IncomingRequest;
  resolve: (accepted: boolean) => void;
}

/**
 * 对端 PIN 挂起态（A 稿 5.2）：resolve {pin,remember}=提交/null=取消发送。
 * PIN 值仅经 resolve 回调流向出站编排（Constraint 3：值不入状态文本/日志）。
 */
export interface PeerPinOverlay {
  kind: 'peerPin';
  targetAlias: string;
  targetFingerprint: string;
  /** 错误行呈现态（同指纹 401 重试再弹由装配侧置位——shake+清空重焦随 Monitor）。 */
  errorVisible: boolean;
  resolve: (outcome: PinPromptOutcome | null) => void;
}

/** 通用确认挂起态（A 稿 5.3：danger=危险红钮；单钮模式=开源声明类告知）。 */
export interface ConfirmOverlay {
  kind: 'confirm';
  title: Resource;
  message: Resource;
  danger: boolean;
  singleButton: boolean;
  resolve: (confirmed: boolean) => void;
}

/** 改名挂起态（A 稿 5.4：scenario 双场景文案；resolve null=取消）。 */
export interface RenameOverlay {
  kind: 'rename';
  scenario: 'self' | 'peer';
  currentName: string;
  resolve: (newName: string | null) => void;
}

/** 设备选择器挂起态（A 稿 5.5：multi 仅在线多选/single 仅受信任单选）。 */
export interface PickerOverlay {
  kind: 'picker';
  mode: 'multi' | 'single';
  resolve: (fingerprints: string[] | null) => void;
}

/** 覆盖层挂起态载体（五类判别联合——宿主层按 kind 分发组件）。 */
export type OverlayState = ReceiveConfirmOverlay | PeerPinOverlay | ConfirmOverlay |
  RenameOverlay | PickerOverlay;

/** 拒收气泡呈现项（A 稿 5.6：对端别名+原因副题，动作「去信任」）。 */
export interface RejectBubbleItem {
  fingerprint: string;
  peerAlias: string;
}

/**
 * 应用内通知卡呈现项（A 稿 5.7：logo+标题资源键+副题串+动作路由）：
 * route null=无动作钮（纯告知）；非 null 动作钮点击经 requestNavigation 跳对应页。
 * payload 零 PIN 零内容（副题为摘要串，剪贴板/Web 请求场景）。
 */
export interface NoticeItem {
  title: Resource;
  body: string;
  route: NavIntent | null;
}

@ObservedV2
export class AppViewModel {
  @Trace snapshot: AppSnapshot | null = null;
  @Trace overlay: OverlayState | null = null;
  @Trace bubble: RejectBubbleItem | null = null;
  @Trace toastQueue: string[] = [];
  @Trace navIntent: NavIntent | null = null;
  @Trace noticeQueue: NoticeItem[] = [];
  /** 自检台断点注入面（开发验证：''=跟随窗口断点；sm/md/lg 覆写供 emulator 三态走查）。 */
  @Trace debugBreakpoint: string = '';
  /** 系统深浅现势（装配侧维护；缺省 false 浅色保锚）。 */
  @Trace systemDark: boolean = false;
  /** 软键盘高度现势（vp；Index 经 window keyboardHeightChange 订阅注入，
   *  多字段半模态底避让消费——整 sheet 顶起至键盘上方，缺省 0 无键盘）。 */
  @Trace keyboardHeightVp: number = 0;
  /**
   * 页级覆盖层活跃分页槽（S01/S02/S03 各页写自身复合值——页内任一覆盖层
   * 在屏即 true；悬浮胶囊可见性消费 pageOverlayActive 求 OR）。分页槽语义：
   * 两页覆盖层并存时先关者只清自身槽不误清他页（单布尔逐事件置清会致
   * 胶囊复现遮挡在屏覆盖层）。
   */
  @Trace homeOverlayActive: boolean = false;
  @Trace historyOverlayActive: boolean = false;
  @Trace settingsOverlayActive: boolean = false;

  /** 页级覆盖层活跃求 OR（各页复合值分页槽的聚合消费口，Index 单点读）。 */
  pageOverlayActive(): boolean {
    return this.homeOverlayActive || this.historyOverlayActive || this.settingsOverlayActive;
  }

  /** 快照静默替换（stale 守卫复用 runtime 纯函数：迟到快照丢弃不覆盖）。 */
  applySnapshot(snapshot: AppSnapshot): void {
    const applied: AppSnapshot | null = this.snapshot;
    if (applied !== null && staleSnapshot(applied, snapshot)) {
      return;
    }
    this.snapshot = snapshot;
  }

  /**
   * 生效色彩模式（快照 appearance 投影+系统深浅解析）：快照 null 或字段
   * 缺失兜底 system 档；方法内读 snapshot/systemDark 两 @Trace——依赖求值期
   * 建立（vm.settings 同构形态）。
   */
  effectiveColorMode(): TokenColorMode {
    const snapshot: AppSnapshot | null = this.snapshot;
    const appearance: AppearanceSetting = snapshot !== null ?
      (snapshot.settings.appearance ?? 'system') : 'system';
    return resolveEffectiveColorMode(appearance, this.systemDark);
  }

  showOverlay(overlay: OverlayState): void {
    this.overlay = overlay;
  }

  dismissOverlay(): void {
    this.overlay = null;
  }

  /** 气泡单槽：后来替换（同屏至多一条，5.2s 消隐由组件计时）。 */
  showBubble(item: RejectBubbleItem): void {
    this.bubble = item;
  }

  dismissBubble(): void {
    this.bubble = null;
  }

  /** Toast FIFO 队列：入队尾，队首由 ToastHost 呈现并 2.3s 后出队。 */
  enqueueToast(message: string): void {
    this.toastQueue.push(message);
  }

  dequeueToast(): void {
    this.toastQueue.shift();
  }

  /** 应用内通知卡 FIFO 队列：入队尾，队首由 InAppNoticeCard 单卡呈现 4.6s 后出队。 */
  enqueueNotice(item: NoticeItem): void {
    this.noticeQueue.push(item);
  }

  dequeueNotice(): void {
    this.noticeQueue.shift();
  }

  /** 回链导航意图入槽（后来替换——同屏至多一条待消费意图）。 */
  requestNavigation(intent: NavIntent): void {
    this.navIntent = intent;
  }

  consumeNavigation(): void {
    this.navIntent = null;
  }
}
