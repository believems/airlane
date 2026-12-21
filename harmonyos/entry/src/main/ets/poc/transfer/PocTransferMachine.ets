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
export enum PocTransferSessionState {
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

export enum PocTransferFileState {
  QUEUED = 'queued',
  TRANSFERRING = 'transferring',
  COMPLETED = 'completed',
  FAILED = 'failed',
  CANCELLED = 'cancelled'
}

export enum PocTransferEventKind {
  TRANSFER_CHANGED = 'transfer_changed',
  TRANSFER_PROGRESS = 'transfer_progress'
}

export const POC_PROGRESS_THROTTLE_MS = 100;
export const POC_PROGRESS_FULL = 100;

interface PocTransferFileEntry {
  fileId: string;
  fileName: string;
  state: PocTransferFileState;
  progress: number;
  progressEmitted: boolean;
  lastProgressEmitMs: number;
}

export function pocIsTerminalSessionState(state: PocTransferSessionState): boolean {
  return state === PocTransferSessionState.COMPLETED || state === PocTransferSessionState.FAILED ||
    state === PocTransferSessionState.CANCELLED || state === PocTransferSessionState.DECLINED;
}

function pocIsTerminalFileState(state: PocTransferFileState): boolean {
  return state === PocTransferFileState.COMPLETED || state === PocTransferFileState.FAILED ||
    state === PocTransferFileState.CANCELLED;
}

/**
 * 会话非终态合法迁移边：主线四段顺流 + transferring↔paused 双向。
 * 终态无出边（不变量③），自迁移非法。
 */
function pocSessionTransitionAllowed(from: PocTransferSessionState, to: PocTransferSessionState): boolean {
  switch (from) {
    case PocTransferSessionState.AWAITING_ACCEPTANCE:
      return to === PocTransferSessionState.QUEUED;
    case PocTransferSessionState.QUEUED:
      return to === PocTransferSessionState.PREPARING;
    case PocTransferSessionState.PREPARING:
      return to === PocTransferSessionState.TRANSFERRING;
    case PocTransferSessionState.TRANSFERRING:
      return to === PocTransferSessionState.PAUSED;
    case PocTransferSessionState.PAUSED:
      return to === PocTransferSessionState.TRANSFERRING;
    default:
      return false;
  }
}

/**
 * 传输状态机：单个会话一个实例。构造注入事件回调与时钟（null 走 Date.now）。
 */
export class PocTransferMachine {
  private sessionIdValue: string;
  private sessionStateValue: PocTransferSessionState = PocTransferSessionState.AWAITING_ACCEPTANCE;
  private sessionProgressValue: number = 0;
  private files: Map<string, PocTransferFileEntry> = new Map();
  private nextSequenceValue: number = 0;
  private onEvent: (kind: PocTransferEventKind, sequence: number, payload: string) => void;
  private clock: () => number;

  constructor(sessionId: string, onEvent: (kind: PocTransferEventKind, sequence: number, payload: string) => void,
    clock: (() => number) | null) {
    this.sessionIdValue = sessionId;
    this.onEvent = onEvent;
    this.clock = clock !== null ? clock : (): number => Date.now();
  }

  sessionId(): string {
    return this.sessionIdValue;
  }

  sessionState(): PocTransferSessionState {
    return this.sessionStateValue;
  }

  sessionProgress(): number {
    return this.sessionProgressValue;
  }

  lastSequence(): number {
    return this.nextSequenceValue;
  }

  fileCount(): number {
    return this.files.size;
  }

  fileState(fileId: string): PocTransferFileState {
    const entry: PocTransferFileEntry | undefined = this.files.get(fileId);
    if (entry === undefined) {
      throw new Error(`未知文件: ${fileId}`);
    }
    return entry.state;
  }

  fileProgress(fileId: string): number {
    const entry: PocTransferFileEntry | undefined = this.files.get(fileId);
    if (entry === undefined) {
      throw new Error(`未知文件: ${fileId}`);
    }
    return entry.progress;
  }

  fileName(fileId: string): string {
    const entry: PocTransferFileEntry | undefined = this.files.get(fileId);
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
    const entry: PocTransferFileEntry = {
      fileId: fileId,
      fileName: fileName,
      state: PocTransferFileState.QUEUED,
      progress: 0,
      progressEmitted: false,
      lastProgressEmitMs: -1
    };
    this.files.set(fileId, entry);
    this.emit(PocTransferEventKind.TRANSFER_CHANGED, `file:${fileId}:queued`);
  }

  /**
   * 普通迁移：仅非终态目标（不变量①拒终态；终态源拒一切迁移，不变量③）。
   */
  transition(target: PocTransferSessionState): void {
    if (pocIsTerminalSessionState(target)) {
      throw new Error(`不变量①违规：终态 ${target} 必经 finish* 收尾入口`);
    }
    this.requireNotTerminal('transition');
    if (target === this.sessionStateValue) {
      throw new Error(`非法自迁移: ${target}`);
    }
    if (!pocSessionTransitionAllowed(this.sessionStateValue, target)) {
      throw new Error(`非法迁移: ${this.sessionStateValue} → ${target}`);
    }
    this.sessionStateValue = target;
    this.emit(PocTransferEventKind.TRANSFER_CHANGED, `session:${target}`);
  }

  /**
   * 文件进度写入：仅 transferring 态有效；文件级 max clamp（不变量②）；
   * 进度事件 100ms 节流、传满 100% 立即发、首次必发。
   */
  setFileProgress(fileId: string, progressPercent: number): void {
    this.requireNotTerminal('setFileProgress');
    if (this.sessionStateValue !== PocTransferSessionState.TRANSFERRING) {
      throw new Error(`进度写入仅在 transferring 态（当前 ${this.sessionStateValue}）`);
    }
    const entry: PocTransferFileEntry = this.requireFile(fileId);
    if (pocIsTerminalFileState(entry.state)) {
      throw new Error(`文件已终态，进度写入被拒: ${fileId}（${entry.state}）`);
    }
    if (entry.state === PocTransferFileState.QUEUED) {
      entry.state = PocTransferFileState.TRANSFERRING;
      this.emit(PocTransferEventKind.TRANSFER_CHANGED, `file:${fileId}:transferring`);
    }
    const requested: number = progressPercent < 0 ? 0 : (progressPercent > POC_PROGRESS_FULL ? POC_PROGRESS_FULL : progressPercent);
    const previous: number = entry.progress;
    const effective: number = Math.max(previous, requested);
    if (effective > previous) {
      entry.progress = effective;
      this.recomputeSessionProgress();
      const now: number = this.clock();
      const immediate: boolean = effective >= POC_PROGRESS_FULL;
      const firstEmit: boolean = !entry.progressEmitted;
      const windowPassed: boolean = now - entry.lastProgressEmitMs >= POC_PROGRESS_THROTTLE_MS;
      if (immediate || firstEmit || windowPassed) {
        entry.progressEmitted = true;
        entry.lastProgressEmitMs = now;
        this.emit(PocTransferEventKind.TRANSFER_PROGRESS,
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
    const entry: PocTransferFileEntry = this.requireFile(fileId);
    if (entry.state === PocTransferFileState.FAILED || entry.state === PocTransferFileState.CANCELLED) {
      throw new Error(`文件已终态（${entry.state}），不可完成: ${fileId}`);
    }
    entry.state = PocTransferFileState.COMPLETED;
    this.emit(PocTransferEventKind.TRANSFER_CHANGED, `file:${fileId}:completed`);
    if (entry.progress < POC_PROGRESS_FULL) {
      entry.progress = POC_PROGRESS_FULL;
      entry.progressEmitted = true;
      entry.lastProgressEmitMs = this.clock();
      this.recomputeSessionProgress();
      this.emit(PocTransferEventKind.TRANSFER_PROGRESS,
        `progress:${fileId}:${POC_PROGRESS_FULL}:${this.sessionProgressValue}`);
    }
  }

  /**
   * 单文件失败：归 failed（prepare/upload 任一阶段可失败，进度保留现值）。
   */
  failFile(fileId: string): void {
    this.requireNotTerminal('failFile');
    this.requireFileActivityAllowed();
    const entry: PocTransferFileEntry = this.requireFile(fileId);
    if (pocIsTerminalFileState(entry.state)) {
      throw new Error(`文件已终态（${entry.state}），不可失败: ${fileId}`);
    }
    entry.state = PocTransferFileState.FAILED;
    this.emit(PocTransferEventKind.TRANSFER_CHANGED, `file:${fileId}:failed`);
  }

  /**
   * 收尾入口（不变量①）：会话归 completed，未终态文件逐个归位 completed
   * （进度补满 100）；已 completed 文件保留，已 failed/cancelled 文件保留原终态。
   */
  finishCompleted(): void {
    if (pocIsTerminalSessionState(this.sessionStateValue)) {
      throw new Error(`不变量③违规：终态后收尾被拒（${this.sessionStateValue}）`);
    }
    if (this.sessionStateValue !== PocTransferSessionState.TRANSFERRING) {
      throw new Error(`finishCompleted 仅可自 transferring 收尾（当前 ${this.sessionStateValue}）`);
    }
    this.settleFiles(PocTransferFileState.COMPLETED);
    this.sessionStateValue = PocTransferSessionState.COMPLETED;
    this.emit(PocTransferEventKind.TRANSFER_CHANGED, 'session:completed');
  }

  /**
   * 收尾入口（不变量①）：任意非终态可失败收尾，未终态文件归位 failed，原因入事件尾。
   */
  finishFailed(reason: string): void {
    if (pocIsTerminalSessionState(this.sessionStateValue)) {
      throw new Error(`不变量③违规：终态后收尾被拒（${this.sessionStateValue}）`);
    }
    this.settleFiles(PocTransferFileState.FAILED);
    this.sessionStateValue = PocTransferSessionState.FAILED;
    this.emit(PocTransferEventKind.TRANSFER_CHANGED, `session:failed:${reason}`);
  }

  /**
   * 收尾入口（不变量①）：任意非终态可取消收尾，未终态文件归位 cancelled。
   */
  finishCancelled(): void {
    if (pocIsTerminalSessionState(this.sessionStateValue)) {
      throw new Error(`不变量③违规：终态后收尾被拒（${this.sessionStateValue}）`);
    }
    this.settleFiles(PocTransferFileState.CANCELLED);
    this.sessionStateValue = PocTransferSessionState.CANCELLED;
    this.emit(PocTransferEventKind.TRANSFER_CHANGED, 'session:cancelled');
  }

  /**
   * 收尾入口（不变量①）：仅 awaiting_acceptance 可拒绝收尾（接受确认前），
   * 未终态文件归位 cancelled。
   */
  finishDeclined(): void {
    if (pocIsTerminalSessionState(this.sessionStateValue)) {
      throw new Error(`不变量③违规：终态后收尾被拒（${this.sessionStateValue}）`);
    }
    if (this.sessionStateValue !== PocTransferSessionState.AWAITING_ACCEPTANCE) {
      throw new Error(`finishDeclined 仅可自 awaiting_acceptance 收尾（当前 ${this.sessionStateValue}）`);
    }
    this.settleFiles(PocTransferFileState.CANCELLED);
    this.sessionStateValue = PocTransferSessionState.DECLINED;
    this.emit(PocTransferEventKind.TRANSFER_CHANGED, 'session:declined');
  }

  /**
   * 取消便捷入口：等价 finishCancelled，终态后被拒（不变量③）。
   */
  cancel(): void {
    this.requireNotTerminal('cancel');
    this.finishCancelled();
  }

  private requireNotTerminal(operation: string): void {
    if (pocIsTerminalSessionState(this.sessionStateValue)) {
      throw new Error(`不变量③违规：终态后 ${operation} 被拒（${this.sessionStateValue}）`);
    }
  }

  /**
   * completeFile/failFile 的会话态门槛：接受确认之后（含 paused）才允许文件终态化。
   */
  private requireFileActivityAllowed(): void {
    if (this.sessionStateValue === PocTransferSessionState.AWAITING_ACCEPTANCE) {
      throw new Error(`文件终态化在 awaiting_acceptance 之前被拒（${this.sessionStateValue}）`);
    }
  }

  private requireFile(fileId: string): PocTransferFileEntry {
    const entry: PocTransferFileEntry | undefined = this.files.get(fileId);
    if (entry === undefined) {
      throw new Error(`未知文件: ${fileId}`);
    }
    return entry;
  }

  /**
   * 会话终态收尾时的逐文件归位：仅处理非终态文件；completed 归位补满进度，
   * failed/cancelled 归位保留现进度；已终态文件（含已完成保留 completed）不动。
   */
  private settleFiles(target: PocTransferFileState): void {
    const fileIds: string[] = Array.from(this.files.keys());
    for (const fileId of fileIds) {
      const entry: PocTransferFileEntry = this.requireFile(fileId);
      if (pocIsTerminalFileState(entry.state)) {
        continue;
      }
      entry.state = target;
      this.emit(PocTransferEventKind.TRANSFER_CHANGED, `file:${fileId}:${target}`);
      if (target === PocTransferFileState.COMPLETED && entry.progress < POC_PROGRESS_FULL) {
        entry.progress = POC_PROGRESS_FULL;
        entry.progressEmitted = true;
        entry.lastProgressEmitMs = this.clock();
        this.recomputeSessionProgress();
        this.emit(PocTransferEventKind.TRANSFER_PROGRESS,
          `progress:${fileId}:${POC_PROGRESS_FULL}:${this.sessionProgressValue}`);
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
    this.files.forEach((entry: PocTransferFileEntry) => {
      sum += entry.progress;
    });
    const mean: number = sum / this.files.size;
    if (mean > this.sessionProgressValue) {
      this.sessionProgressValue = mean;
    }
  }

  private emit(kind: PocTransferEventKind, payload: string): void {
    this.nextSequenceValue += 1;
    this.onEvent(kind, this.nextSequenceValue, payload);
  }
}
