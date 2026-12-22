/**
 * @ObservedV2 根状态薄壳（B 稿 §5 MVI：事件→静默 refresh→快照投影）：仅持
 * @Trace 状态字段与转发方法——stale 判定与快照合并等判定逻辑全部落 runtime
 * 纯函数（Snapshot.ets 的 staleSnapshot/mergeSnapshot），判定语义 host 经纯
 * 函数钉死，不依赖装饰类 host import 可验性。
 *
 * OverlayState 状态机：kind=receiveConfirm/peerPin/confirm/rename/picker
 * 五类挂起态（各携 resolve 回调——决策结果唯一出口，值流不落状态文本）；
 * bubble/toast 为独立队列面（气泡单槽后来替换/Toast FIFO 逐条消隐）；
 * navIntent 为回链导航意图单槽（Want 回链/胶囊点击经此入 Index 宿主消费）。
 */
import { AppSnapshot, staleSnapshot } from '../runtime/Snapshot';
import { IncomingRequest } from '../policy/IncomingTransferHandler';
import { PinPromptOutcome } from '../runtime/OutboundCoordinator';
import { NavIntent } from './viewmodel/NavParams';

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

@ObservedV2
export class AppViewModel {
  @Trace snapshot: AppSnapshot | null = null;
  @Trace overlay: OverlayState | null = null;
  @Trace bubble: RejectBubbleItem | null = null;
  @Trace toastQueue: string[] = [];
  @Trace navIntent: NavIntent | null = null;

  /** 快照静默替换（stale 守卫复用 runtime 纯函数：迟到快照丢弃不覆盖）。 */
  applySnapshot(snapshot: AppSnapshot): void {
    const applied: AppSnapshot | null = this.snapshot;
    if (applied !== null && staleSnapshot(applied, snapshot)) {
      return;
    }
    this.snapshot = snapshot;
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

  /** 回链导航意图入槽（后来替换——同屏至多一条待消费意图）。 */
  requestNavigation(intent: NavIntent): void {
    this.navIntent = intent;
  }

  consumeNavigation(): void {
    this.navIntent = null;
  }
}
