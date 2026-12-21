/**
 * 传输会话状态机（设计契约件，零 UI 零网络依赖）：
 * - 会话 9 态：awaiting_acceptance → queued → preparing → transferring →（paused 保留态）
 *   → 终态 {completed|failed|cancelled|declined}
 * - 文件级 5 态：queued / transferring / completed / failed / cancelled，
 *   会话终态收尾时逐文件归位（已终态文件保留原态，已完成文件保留 completed）
 * - 三不变量（违规抛错）：
 *   ① 终态必经 finishCompleted / finishFailed / finishCancelled / finishDeclined
 *      四个收尾入口，普通 transition() 进终态被拒；
 *   ② 进度单调不回退——会话与文件两级 max clamp，新值小于旧值保留旧值；
 *   ③ 终态后一切写入（进度 / 取消 / 文件登记 / 迁移）被拒
 * - 事件：onEvent(事件种类, 单调递增 sequence, payload) 直推；
 *   setFileProgress 100ms 节流发 progress 事件，传满 100% 立即发不节流；
 *   时钟可注入（单测用假时钟精确控制节流语义）
 * - payload 文法（冒号分段）：
 *   会话态 `session:<state>` · 文件态 `file:<fileId>:<state>`
 *   · 进度 `progress:<fileId>:<文件进度>:<会话进度>`（会话进度为文件均值）
 */
export enum TransferSessionState {
  AWAITING_ACCEPTANCE = 'awaiting_acceptance',
  QUEUED = 'queued',
  PREPARING = 'preparing',
  TRANSFERRING = 'transferring',
  PAUSED = 'paused',
  COMPLETED = 'completed',
  FAILED = 'failed',
  CANCELLED = 'cancelled',
  DECLINED = 'declined'
}

export enum TransferFileState {
  QUEUED = 'queued',
  TRANSFERRING = 'transferring',
  COMPLETED = 'completed',
  FAILED = 'failed',
  CANCELLED = 'cancelled'
}

export enum TransferEventKind {
  TRANSFER_CHANGED = 'transfer_changed',
  TRANSFER_PROGRESS = 'transfer_progress'
}

export const PROGRESS_THROTTLE_MS = 100;
export const PROGRESS_FULL = 100;

interface TransferFileEntry {
  fileId: string;
  fileName: string;
  state: TransferFileState;
  progress: number;
  progressEmitted: boolean;
  lastProgressEmitMs: number;
}

export function isTerminalSessionState(state: TransferSessionState): boolean {
  return state === TransferSessionState.COMPLETED || state === TransferSessionState.FAILED ||
    state === TransferSessionState.CANCELLED || state === TransferSessionState.DECLINED;
}

function isTerminalFileState(state: TransferFileState): boolean {
  return state === TransferFileState.COMPLETED || state === TransferFileState.FAILED ||
    state === TransferFileState.CANCELLED;
}

/**
 * 会话非终态合法迁移边：主线四段顺流 + transferring↔paused 双向。
 * 终态无出边（不变量③），自迁移非法。
 */
function sessionTransitionAllowed(from: TransferSessionState, to: TransferSessionState): boolean {
  switch (from) {
    case TransferSessionState.AWAITING_ACCEPTANCE:
      return to === TransferSessionState.QUEUED;
    case TransferSessionState.QUEUED:
      return to === TransferSessionState.PREPARING;
    case TransferSessionState.PREPARING:
      return to === TransferSessionState.TRANSFERRING;
    case TransferSessionState.TRANSFERRING:
      return to === TransferSessionState.PAUSED;
    case TransferSessionState.PAUSED:
      return to === TransferSessionState.TRANSFERRING;
    default:
      return false;
  }
}

/**
 * 传输状态机：单个会话一个实例。构造注入事件回调与时钟（null 走 Date.now）。
 */
export class TransferMachine {
  private sessionIdValue: string;
  private sessionStateValue: TransferSessionState = TransferSessionState.AWAITING_ACCEPTANCE;
  private sessionProgressValue: number = 0;
  private files: Map<string, TransferFileEntry> = new Map();
  private nextSequenceValue: number = 0;
  private onEvent: (kind: TransferEventKind, sequence: number, payload: string) => void;
  private clock: () => number;
  private enteredAwaitingAtMsValue: number;

  constructor(sessionId: string, onEvent: (kind: TransferEventKind, sequence: number, payload: string) => void,
    clock: (() => number) | null) {
    this.sessionIdValue = sessionId;
    this.onEvent = onEvent;
    this.clock = clock !== null ? clock : (): number => Date.now();
    // 机器自 awaiting_acceptance 起步，构造即入该态——决策超时以构造时刻起算
    this.enteredAwaitingAtMsValue = this.clock();
  }

  sessionId(): string {
    return this.sessionIdValue;
  }

  sessionState(): TransferSessionState {
    return this.sessionStateValue;
  }

  sessionProgress(): number {
    return this.sessionProgressValue;
  }

  lastSequence(): number {
    return this.nextSequenceValue;
  }

  /**
   * 入站决策超时起算时刻（构造即入 awaiting_acceptance）；
   * 超时判定消费 RetrySpec.decisionTimedOut。
   */
  enteredAwaitingAtMs(): number {
    return this.enteredAwaitingAtMsValue;
  }

  fileCount(): number {
    return this.files.size;
  }

  fileState(fileId: string): TransferFileState {
    const entry: TransferFileEntry | undefined = this.files.get(fileId);
    if (entry === undefined) {
      throw new Error(`未知文件: ${fileId}`);
    }
    return entry.state;
  }

  fileProgress(fileId: string): number {
    const entry: TransferFileEntry | undefined = this.files.get(fileId);
    if (entry === undefined) {
      throw new Error(`未知文件: ${fileId}`);
    }
    return entry.progress;
  }

  fileName(fileId: string): string {
    const entry: TransferFileEntry | undefined = this.files.get(fileId);
    if (entry === undefined) {
      throw new Error(`未知文件: ${fileId}`);
    }
    return entry.fileName;
  }

  /**
   * 登记文件：acceptance 前后均可（文件清单先于接受确认成立）；终态后被拒（不变量③）。
   */
  addFile(fileId: string, fileName: string): void {
    this.requireNotTerminal('addFile');
    if (this.files.has(fileId)) {
      throw new Error(`文件已登记: ${fileId}`);
    }
    const entry: TransferFileEntry = {
      fileId: fileId,
      fileName: fileName,
      state: TransferFileState.QUEUED,
      progress: 0,
      progressEmitted: false,
      lastProgressEmitMs: -1
    };
    this.files.set(fileId, entry);
    this.emit(TransferEventKind.TRANSFER_CHANGED, `file:${fileId}:queued`);
  }

  /**
   * 普通迁移：仅非终态目标（不变量①拒终态；终态源拒一切迁移，不变量③）。
   */
  transition(target: TransferSessionState): void {
    if (isTerminalSessionState(target)) {
      throw new Error(`不变量①违规：终态 ${target} 必经 finish* 收尾入口`);
    }
    this.requireNotTerminal('transition');
    if (target === this.sessionStateValue) {
      throw new Error(`非法自迁移: ${target}`);
    }
    if (!sessionTransitionAllowed(this.sessionStateValue, target)) {
      throw new Error(`非法迁移: ${this.sessionStateValue} → ${target}`);
    }
    this.sessionStateValue = target;
    this.emit(TransferEventKind.TRANSFER_CHANGED, `session:${target}`);
  }

  /**
   * 文件进度写入：仅 transferring 态有效；文件级 max clamp（不变量②）；
   * 进度事件 100ms 节流、传满 100% 立即发、首次必发。
   */
  setFileProgress(fileId: string, progressPercent: number): void {
    this.requireNotTerminal('setFileProgress');
    if (this.sessionStateValue !== TransferSessionState.TRANSFERRING) {
      throw new Error(`进度写入仅在 transferring 态（当前 ${this.sessionStateValue}）`);
    }
    const entry: TransferFileEntry = this.requireFile(fileId);
    if (isTerminalFileState(entry.state)) {
      throw new Error(`文件已终态，进度写入被拒: ${fileId}（${entry.state}）`);
    }
    if (entry.state === TransferFileState.QUEUED) {
      entry.state = TransferFileState.TRANSFERRING;
      this.emit(TransferEventKind.TRANSFER_CHANGED, `file:${fileId}:transferring`);
    }
    const requested: number = progressPercent < 0 ? 0 : (progressPercent > PROGRESS_FULL ? PROGRESS_FULL : progressPercent);
    const previous: number = entry.progress;
    const effective: number = Math.max(previous, requested);
    if (effective > previous) {
      entry.progress = effective;
      this.recomputeSessionProgress();
      const now: number = this.clock();
      const immediate: boolean = effective >= PROGRESS_FULL;
      const firstEmit: boolean = !entry.progressEmitted;
      const windowPassed: boolean = now - entry.lastProgressEmitMs >= PROGRESS_THROTTLE_MS;
      if (immediate || firstEmit || windowPassed) {
        entry.progressEmitted = true;
        entry.lastProgressEmitMs = now;
        this.emit(TransferEventKind.TRANSFER_PROGRESS,
          `progress:${fileId}:${effective}:${this.sessionProgressValue}`);
      }
    }
  }

  /**
   * 单文件完成：归 completed、进度补满 100（满值立即发不节流）。
   */
  completeFile(fileId: string): void {
    this.requireNotTerminal('completeFile');
    this.requireFileActivityAllowed();
    const entry: TransferFileEntry = this.requireFile(fileId);
    if (entry.state === TransferFileState.FAILED || entry.state === TransferFileState.CANCELLED) {
      throw new Error(`文件已终态（${entry.state}），不可完成: ${fileId}`);
    }
    entry.state = TransferFileState.COMPLETED;
    this.emit(TransferEventKind.TRANSFER_CHANGED, `file:${fileId}:completed`);
    if (entry.progress < PROGRESS_FULL) {
      entry.progress = PROGRESS_FULL;
      entry.progressEmitted = true;
      entry.lastProgressEmitMs = this.clock();
      this.recomputeSessionProgress();
      this.emit(TransferEventKind.TRANSFER_PROGRESS,
        `progress:${fileId}:${PROGRESS_FULL}:${this.sessionProgressValue}`);
    }
  }

  /**
   * 单文件失败：归 failed（prepare/upload 任一阶段可失败，进度保留现值）。
   */
  failFile(fileId: string): void {
    this.requireNotTerminal('failFile');
    this.requireFileActivityAllowed();
    const entry: TransferFileEntry = this.requireFile(fileId);
    if (isTerminalFileState(entry.state)) {
      throw new Error(`文件已终态（${entry.state}），不可失败: ${fileId}`);
    }
    entry.state = TransferFileState.FAILED;
    this.emit(TransferEventKind.TRANSFER_CHANGED, `file:${fileId}:failed`);
  }

  /**
   * 收尾入口（不变量①）：会话归 completed，未终态文件逐个归位 completed
   * （进度补满 100）；已 completed 文件保留，已 failed/cancelled 文件保留原终态。
   */
  finishCompleted(): void {
    if (isTerminalSessionState(this.sessionStateValue)) {
      throw new Error(`不变量③违规：终态后收尾被拒（${this.sessionStateValue}）`);
    }
    if (this.sessionStateValue !== TransferSessionState.TRANSFERRING) {
      throw new Error(`finishCompleted 仅可自 transferring 收尾（当前 ${this.sessionStateValue}）`);
    }
    this.settleFiles(TransferFileState.COMPLETED);
    this.sessionStateValue = TransferSessionState.COMPLETED;
    this.emit(TransferEventKind.TRANSFER_CHANGED, 'session:completed');
  }

  /**
   * 收尾入口（不变量①）：任意非终态可失败收尾，未终态文件归位 failed，原因入事件尾。
   */
  finishFailed(reason: string): void {
    if (isTerminalSessionState(this.sessionStateValue)) {
      throw new Error(`不变量③违规：终态后收尾被拒（${this.sessionStateValue}）`);
    }
    this.settleFiles(TransferFileState.FAILED);
    this.sessionStateValue = TransferSessionState.FAILED;
    this.emit(TransferEventKind.TRANSFER_CHANGED, `session:failed:${reason}`);
  }

  /**
   * 收尾入口（不变量①）：任意非终态可取消收尾，未终态文件归位 cancelled。
   */
  finishCancelled(): void {
    if (isTerminalSessionState(this.sessionStateValue)) {
      throw new Error(`不变量③违规：终态后收尾被拒（${this.sessionStateValue}）`);
    }
    this.settleFiles(TransferFileState.CANCELLED);
    this.sessionStateValue = TransferSessionState.CANCELLED;
    this.emit(TransferEventKind.TRANSFER_CHANGED, 'session:cancelled');
  }

  /**
   * 收尾入口（不变量①）：仅 awaiting_acceptance 可拒绝收尾（接受确认前），
   * 未终态文件归位 cancelled；原因入事件尾（decision_timeout 为超时路径
   * 保留原因值，单源 RetrySpec.retryFailureReason）。
   */
  finishDeclined(reason: string): void {
    if (isTerminalSessionState(this.sessionStateValue)) {
      throw new Error(`不变量③违规：终态后收尾被拒（${this.sessionStateValue}）`);
    }
    if (this.sessionStateValue !== TransferSessionState.AWAITING_ACCEPTANCE) {
      throw new Error(`finishDeclined 仅可自 awaiting_acceptance 收尾（当前 ${this.sessionStateValue}）`);
    }
    this.settleFiles(TransferFileState.CANCELLED);
    this.sessionStateValue = TransferSessionState.DECLINED;
    this.emit(TransferEventKind.TRANSFER_CHANGED, `session:declined:${reason}`);
  }

  /**
   * 取消便捷入口：等价 finishCancelled，终态后被拒（不变量③）。
   */
  cancel(): void {
    this.requireNotTerminal('cancel');
    this.finishCancelled();
  }

  private requireNotTerminal(operation: string): void {
    if (isTerminalSessionState(this.sessionStateValue)) {
      throw new Error(`不变量③违规：终态后 ${operation} 被拒（${this.sessionStateValue}）`);
    }
  }

  /**
   * completeFile/failFile 的会话态门槛：接受确认之后（含 paused）才允许文件终态化。
   */
  private requireFileActivityAllowed(): void {
    if (this.sessionStateValue === TransferSessionState.AWAITING_ACCEPTANCE) {
      throw new Error(`文件终态化在 awaiting_acceptance 之前被拒（${this.sessionStateValue}）`);
    }
  }

  private requireFile(fileId: string): TransferFileEntry {
    const entry: TransferFileEntry | undefined = this.files.get(fileId);
    if (entry === undefined) {
      throw new Error(`未知文件: ${fileId}`);
    }
    return entry;
  }

  /**
   * 会话终态收尾时的逐文件归位：仅处理非终态文件；completed 归位补满进度，
   * failed/cancelled 归位保留现进度；已终态文件（含已完成保留 completed）不动。
   */
  private settleFiles(target: TransferFileState): void {
    const fileIds: string[] = Array.from(this.files.keys());
    for (const fileId of fileIds) {
      const entry: TransferFileEntry = this.requireFile(fileId);
      if (isTerminalFileState(entry.state)) {
        continue;
      }
      entry.state = target;
      this.emit(TransferEventKind.TRANSFER_CHANGED, `file:${fileId}:${target}`);
      if (target === TransferFileState.COMPLETED && entry.progress < PROGRESS_FULL) {
        entry.progress = PROGRESS_FULL;
        entry.progressEmitted = true;
        entry.lastProgressEmitMs = this.clock();
        this.recomputeSessionProgress();
        this.emit(TransferEventKind.TRANSFER_PROGRESS,
          `progress:${fileId}:${PROGRESS_FULL}:${this.sessionProgressValue}`);
      }
    }
  }

  /**
   * 会话进度 = 文件进度均值（无文件保持现值），会话级 max clamp 兜底
   * （不变量②：中途新增文件拉低均值时保留旧值）。
   */
  private recomputeSessionProgress(): void {
    if (this.files.size === 0) {
      return;
    }
    let sum: number = 0;
    this.files.forEach((entry: TransferFileEntry) => {
      sum += entry.progress;
    });
    const mean: number = sum / this.files.size;
    if (mean > this.sessionProgressValue) {
      this.sessionProgressValue = mean;
    }
  }

  private emit(kind: TransferEventKind, payload: string): void {
    this.nextSequenceValue += 1;
    this.onEvent(kind, this.nextSequenceValue, payload);
  }
}
