/**
 * 出站编排器（runtime 装配层）：队列事件引擎级重编号接线/出站进度驱动/
 * 401 记忆作废与单台 PIN 重试（历史单条：入史 defer 至 PIN 决议，重试成功
 * superseded 不入史；remember 通道含本次 PIN 临时面）/取消迟到失败映射
 * cancelled/批次三态视图（重试承接原批次槽位）/重试与 fileSources 数据源随 spec。
 * 零设备 API 直依——executor/EventHub/PIN 记忆/入史/PIN 弹窗全经 OutboundDeps
 * 注入，host 单测可验。
 *
 * 序号两层接线（Constraint 7）：OutboundQueue 队列级序号与 TransferMachine
 * 会话级序号均自产保留，本编排器把两者事件统一经 EventHub.emit 引擎级重编号，
 * UI/快照只认引擎级全局序号（队列级/会话级序号不透传）。
 *
 * PIN 安全（Constraint 3）：PIN 值只经 loadPin 闭包→出站 ?pin= 拼装；本次 PIN
 * 临时面（SessionPinSlot）为 runtime 私有内存构件，值不落日志/事件/UI 状态。
 */
import { OutboundQueue, OutboundExecutor, OutboundSpec, OutboundResult, CancelOutcome,
  OutboundSessionKind, SendBatchOutcomeKind, SendBatchSummaryInput, summarizeBatch } from '../core/transfer/OutboundQueue';
import { TransferMachine, TransferSessionState, TransferEventKind,
  isTerminalSessionState } from '../core/session/TransferMachine';
import { EventHub, EventKind } from '../core/session/EventHub';
import { PeerPinMemory } from '../core/security/PeerPinMemory';
import { PinPromptPolicy, isRetryableFailure } from '../core/session/RetrySpec';
import { FileMetadata, generateToken } from '../core/transfer/ProtocolMessages';
import { HistoryEntryRecord } from '../core/history/HistoryPrune';
import { BatchView } from './Snapshot';

/** PIN 弹窗提交结果：remember 通道承载「记住此设备的 PIN」勾选语义。 */
export interface PinPromptOutcome {
  pin: string;
  remember: boolean;
}

/**
 * 本次 PIN 临时通道构件：OutboundSpec 无 pin 字段，出站 PIN 唯一经 loadPin
 * 闭包取值。401 作废旧记忆且 remember:false 不写持久面时，本次 PIN 经此临时面
 * 随重试会话携带（loadPin 临时覆盖优先），否则重试取空 PIN 必再 401 弹窗循环。
 * hold=暂存本次 PIN（同指纹覆盖）；resolve=loadPin 取值口；release=重试会话
 * settle 终态后清除（PIN 不长驻内存）。值不落日志/事件/UI 状态，终点唯一为
 * 出站 ?pin= 拼装。
 */
export interface SessionPinSlot {
  hold(fingerprint: string, pin: string): void;
  resolve(fingerprint: string): string | null;
  release(fingerprint: string): void;
}

/**
 * 出站编排依赖注入面：EventHub 引擎事件总线/PIN 记忆/本次 PIN 临时面/入史编排
 * （引擎侧同步镜像+异步落库）/PIN 弹窗桥（null=用户取消）/时钟。
 */
export interface OutboundDeps {
  hub: EventHub;
  pinMemory: PeerPinMemory;
  sessionPin: SessionPinSlot;
  saveHistory: (entries: HistoryEntryRecord[]) => Promise<void>;
  pinPrompt: (targetAlias: string, targetFingerprint: string) => Promise<PinPromptOutcome | null>;
  clock: (() => number) | null;
}

interface OutboundSession {
  machine: TransferMachine;
  spec: OutboundSpec;
  fileSources: Record<string, string>;
  batchId: string;
  /** PIN 重试会话标记：再 401 终态收敛单次上限，新发送链默认 false。 */
  pinRetried: boolean;
}

/** 失败终态会话的可重试规格（机器摘表后保留，重试消费后清除，进程重启表空）。 */
interface RetrySpecEntry {
  spec: OutboundSpec;
  fileSources: Record<string, string>;
  failureCode: string;
}

interface BatchGroup {
  sessionIds: string[];
  results: Map<string, OutboundResult>;
}

export class OutboundCoordinator {
  private deps: OutboundDeps;
  private clock: () => number;
  private queue: OutboundQueue;
  private sessions: Map<string, OutboundSession> = new Map();
  private retrySpecs: Map<string, RetrySpecEntry> = new Map();
  private pendingCancelSet: Set<string> = new Set();
  private batches: Map<string, BatchGroup> = new Map();
  private enrollObserver: ((sessionId: string, spec: OutboundSpec) => void) | null = null;

  constructor(executor: OutboundExecutor, deps: OutboundDeps) {
    this.deps = deps;
    this.clock = deps.clock !== null ? deps.clock : (): number => Date.now();
    // 队列事件→引擎级重编号接线（队列级序号丢弃不透传）
    this.queue = new OutboundQueue(executor, this.clock,
      (kind: TransferEventKind, sequence: number, payload: string): void => {
        this.onQueueEvent(payload);
      });
  }

  /**
   * 入队通知注入（装配侧活跃投影索引承接收编内部入队——401 自动重试新会话
   * 不经装配动作面，投影登记唯一经此通知；null=不通知）。
   */
  setEnrollObserver(observer: ((sessionId: string, spec: OutboundSpec) => void) | null): void {
    this.enrollObserver = observer;
  }

  /**
   * 单台出站：建出站机器（QUEUED+逐文件登记）入队，返回 sessionId。
   * fileSources=fileId→文件 URI/沙箱路径映射（出站 readFileChunk 数据源，
   * 随 spec 全程携带供重试）。单台亦登记为单会话批次（S05 批次页统一消费）。
   */
  enqueueOutbound(spec: OutboundSpec, fileSources: Record<string, string>): string {
    const batchId: string = generateToken();
    this.batches.set(batchId, { sessionIds: [], results: new Map() });
    return this.enroll(spec, fileSources, batchId);
  }

  /** 群发：逐台入队，同批共享 fileSources 映射+batchId 归组。 */
  enqueueBatch(specs: OutboundSpec[], fileSources: Record<string, string>): string[] {
    const batchId: string = generateToken();
    this.batches.set(batchId, { sessionIds: [], results: new Map() });
    const ids: string[] = [];
    for (const spec of specs) {
      ids.push(this.enroll(spec, fileSources, batchId));
    }
    return ids;
  }

  /**
   * 取消分档消费：queued=本地撤销（队列同步发 cancelled 事件收尾机器）；
   * inFlight=已发远端 cancel→登记 pendingCancelSet（迟到失败映射 cancelled），
   * 机器仅 TRANSFERRING 转 PAUSED 占位、其余非终态留原态待 settle
   * （PREPARING→PAUSED 非法迁移不预迁）。
   */
  cancelOutbound(sessionId: string): CancelOutcome {
    const outcome: CancelOutcome = this.queue.cancel(sessionId);
    if (outcome.sentRemoteCancel) {
      this.pendingCancelSet.add(sessionId);
      const session: OutboundSession | undefined = this.sessions.get(sessionId);
      if (session !== undefined &&
        session.machine.sessionState() === TransferSessionState.TRANSFERRING) {
        session.machine.transition(TransferSessionState.PAUSED);
      }
    }
    return outcome;
  }

  /**
   * 重试：原 spec+原 fileSources 重入队新会话（不复活终态）。消费 retrySpecs
   * 表项后清除；无可重试规格返回 null（file_not_found 不可重试不入表）。
   */
  retryOutbound(sessionId: string): string | null {
    const entry: RetrySpecEntry | undefined = this.retrySpecs.get(sessionId);
    if (entry === undefined) {
      return null;
    }
    this.retrySpecs.delete(sessionId);
    return this.enqueueOutbound(entry.spec, entry.fileSources);
  }

  /**
   * 历史失败行重试可达性查询（S02 重试钮使能判定源）：历史记录无 sessionId，
   * 按对端指纹+文件名+失败码匹配可重试规格；null=无规格（进程重启表空/已消费/
   * file_not_found 不可重试不入表）。只读不消费——重试消费唯一经 retryOutbound。
   */
  retrySessionFor(targetFingerprint: string, fileName: string, failureCode: string): string | null {
    let found: string | null = null;
    this.retrySpecs.forEach((entry: RetrySpecEntry, sessionId: string): void => {
      if (found !== null || entry.spec.targetFingerprint !== targetFingerprint ||
        entry.failureCode !== failureCode) {
        return;
      }
      for (const file of entry.spec.files) {
        if (file.fileName === fileName) {
          found = sessionId;
          return;
        }
      }
    });
    return found;
  }

  /**
   * 出站进度驱动（TlsOutboundClient 第 7 参注入点）：机器懒迁移至 TRANSFERRING
   * +setFileProgress（进度事件经机器回调入引擎）。未知/已终态静默 no-op。
   */
  onUploadProgress(sessionId: string, fileId: string, percent: number): void {
    const session: OutboundSession | undefined = this.sessions.get(sessionId);
    if (session === undefined) {
      return;
    }
    const machine: TransferMachine = session.machine;
    if (isTerminalSessionState(machine.sessionState())) {
      return;
    }
    this.driveToTransferring(machine);
    machine.setFileProgress(fileId, percent);
  }

  /** 快照投影消费：会话机器查询（未知/已摘表会话 null）。 */
  machineOf(sessionId: string): TransferMachine | null {
    const session: OutboundSession | undefined = this.sessions.get(sessionId);
    return session === undefined ? null : session.machine;
  }

  /** 出站 readFileChunk 数据源查询（装配侧按会话取 fileId→路径映射）。 */
  fileSourcesOf(sessionId: string): Record<string, string> | null {
    const session: OutboundSession | undefined = this.sessions.get(sessionId);
    return session === undefined ? null : session.fileSources;
  }

  /** 批次登记表终态聚合：全终态才出 outcome（summarizeBatch 三态），否则 null。 */
  batchViews(): BatchView[] {
    const views: BatchView[] = [];
    this.batches.forEach((group: BatchGroup): void => {
      let succeeded: number = 0;
      group.results.forEach((result: OutboundResult): void => {
        if (result.success) {
          succeeded += 1;
        }
      });
      const total: number = group.sessionIds.length;
      let outcome: SendBatchOutcomeKind | null = null;
      if (group.results.size === total) {
        const input: SendBatchSummaryInput = { results: Array.from(group.results.values()) };
        outcome = summarizeBatch(input);
      }
      const view: BatchView = {
        sessionIdList: group.sessionIds,
        outcome: outcome,
        succeeded: succeeded,
        total: total
      };
      views.push(view);
    });
    return views;
  }

  /**
   * 全终态批次内存清理（引擎投影清理联动钩子消费）：results 覆盖全部 sessionIds
   * 的批次方可清——部分终态/活跃批次恒保留。最新批次恒保留（S05 批次页与胶囊/
   * 实况窗回链经 currentBatch 重建会话种子与三态结果，摘除即回链断档）；清理
   * 仅及更早的全终态批次，进程内存有界。PIN 重试承接与单次上限机制不触。
   */
  pruneTerminalBatches(): void {
    const batchIds: string[] = Array.from(this.batches.keys());
    if (batchIds.length === 0) {
      return;
    }
    const latestId: string = batchIds[batchIds.length - 1];
    const removable: string[] = [];
    this.batches.forEach((group: BatchGroup, batchId: string): void => {
      if (batchId === latestId) {
        return;
      }
      if (group.sessionIds.length > 0 && group.results.size === group.sessionIds.length) {
        removable.push(batchId);
      }
    });
    for (const batchId of removable) {
      this.batches.delete(batchId);
    }
  }

  /**
   * 入队装配：queue.enqueue 同步发 queued/in_flight 事件（此刻机器尚未登记，
   * 事件仅引擎级重编号外发）；返回后建机器+登记，并按队列当前档位补齐
   * PREPARING（入窗即 start 的台）。settle 为微任务，必在机器登记之后落定。
   * pinRetried=PIN 重试会话标记（唯一传 true 处为 awaitPinRetry；新发送链
   * 默认 false，用户主动重试/新群发重置链可再弹窗）。
   */
  private enroll(spec: OutboundSpec, fileSources: Record<string, string>, batchId: string,
    pinRetried: boolean = false): string {
    const sessionId: string = this.queue.enqueue(spec);
    const machine: TransferMachine = new TransferMachine(sessionId,
      (kind: TransferEventKind, sequence: number, payload: string): void => {
        this.deps.hub.emit(this.engineKind(kind), payload);
      }, this.clock);
    machine.transition(TransferSessionState.QUEUED);
    for (const file of spec.files) {
      machine.addFile(file.id, file.fileName);
    }
    const session: OutboundSession = {
      machine: machine,
      spec: spec,
      fileSources: fileSources,
      batchId: batchId,
      pinRetried: pinRetried
    };
    this.sessions.set(sessionId, session);
    if (this.queue.sessionKind(sessionId) === OutboundSessionKind.IN_FLIGHT) {
      machine.transition(TransferSessionState.PREPARING);
    }
    const group: BatchGroup | undefined = this.batches.get(batchId);
    if (group !== undefined) {
      group.sessionIds.push(sessionId);
    }
    if (this.enrollObserver !== null) {
      this.enrollObserver(sessionId, spec);
    }
    return sessionId;
  }

  /**
   * 队列事件编排：解析 outbound:<id>:<state>[:<code>]→机器迁移→引擎级重编号
   * 外发→settle 路径（M6 映射/401 处置/失败入史）。队列级序号丢弃不透传。
   */
  private onQueueEvent(payload: string): void {
    const segments: string[] = payload.split(':');
    if (segments.length < 3 || segments[0] !== 'outbound') {
      return;
    }
    const sessionId: string = segments[1];
    const state: string = segments[2];
    const failureCode: string = segments.length > 3 ? segments[3] : '';
    const session: OutboundSession | undefined = this.sessions.get(sessionId);
    if (state === 'in_flight' && session !== undefined &&
      session.machine.sessionState() === TransferSessionState.QUEUED) {
      session.machine.transition(TransferSessionState.PREPARING);
    }
    this.deps.hub.emit(EventKind.TRANSFER_CHANGED, payload);
    if (session === undefined || isTerminalSessionState(session.machine.sessionState())) {
      return;
    }
    if (state === 'cancelled') {
      this.settleCancelled(session, 'cancelled');
      return;
    }
    if (state === 'completed') {
      if (this.pendingCancelSet.has(sessionId)) {
        this.settleCancelled(session, 'cancelled');
      } else {
        this.settleCompleted(session);
      }
      return;
    }
    if (state === 'failed') {
      if (this.pendingCancelSet.has(sessionId)) {
        this.settleCancelled(session, 'cancelled');
      } else {
        this.settleFailed(session, failureCode);
      }
    }
  }

  /** 完成收尾：driveToTransferring+finishCompleted+逐文件入史。 */
  private settleCompleted(session: OutboundSession): void {
    const machine: TransferMachine = session.machine;
    this.driveToTransferring(machine);
    machine.finishCompleted();
    const entries: HistoryEntryRecord[] = historyEntriesFromOutbound(session.spec, session.spec.files,
      'completed', '', this.clock(), session.fileSources);
    this.finishAndRemove(session, entries, this.resultFor(machine.sessionId(), true, ''));
  }

  /**
   * 失败收尾：401 先作废记忆（两策略同序），PROMPT 策略首发 401 入史 defer
   * 至 PIN 决议（弹窗挂起期间原会话保持非终态活跃，R5 无空洞）；单次重试
   * 上限对齐 macOS 母本——重试会话（pinRetried）再 401 直接终态不再弹窗；
   * 其余失败码与非 PROMPT 策略 401 走 finishFailed+入史+可重试规格入表。
   */
  private settleFailed(session: OutboundSession, failureCode: string): void {
    if (failureCode === 'unauthorized') {
      this.deps.pinMemory.invalidateOnUnauthorized(session.spec.targetFingerprint);
      if (session.spec.pinPromptPolicy === PinPromptPolicy.PROMPT && !session.pinRetried) {
        this.awaitPinRetry(session);
        return;
      }
    }
    this.finishFailedWithHistory(session, failureCode);
  }

  /** 失败终态收尾：finishFailed+入史+可重试规格入表（非 defer 路径共用）。 */
  private finishFailedWithHistory(session: OutboundSession, failureCode: string): void {
    const machine: TransferMachine = session.machine;
    machine.finishFailed(failureCode);
    const entries: HistoryEntryRecord[] = historyEntriesFromOutbound(session.spec, session.spec.files,
      'failed', failureCode, this.clock(), session.fileSources);
    this.finishAndRemove(session, entries, this.resultFor(machine.sessionId(), false, failureCode));
    if (isRetryableFailure(failureCode)) {
      const entry: RetrySpecEntry = { spec: session.spec, fileSources: session.fileSources, failureCode: failureCode };
      this.retrySpecs.set(machine.sessionId(), entry);
    }
  }

  /** 取消收尾（queued 取消/M6 迟到失败映射）：finishCancelled+入史 cancelled。 */
  private settleCancelled(session: OutboundSession, reason: string): void {
    const machine: TransferMachine = session.machine;
    machine.finishCancelled();
    const entries: HistoryEntryRecord[] = historyEntriesFromOutbound(session.spec, session.spec.files,
      'cancelled', reason, this.clock(), session.fileSources);
    this.finishAndRemove(session, entries, this.resultFor(machine.sessionId(), false, 'cancelled'));
  }

  /**
   * 401 PROMPT 重试（历史单条对齐）：原尝试终态入史 defer 至 PIN 决议——
   * 弹窗挂起期间机器保持非终态、sessions 表保留（活跃投影不断档，R5 无空洞）。
   * 非 null→remember 双通道（true=savePin 持久记忆／false=本次 PIN 临时面）→
   * 重试新会话入原批次承接活跃与批次槽位，随后原会话 superseded 收尾不入史
   * （单条历史由重试会话终态承载）；null/桥异常→原会话 finishFailed+单条
   * failed 入史。重试=新会话不复活终态（Constraint 8）。单次重试上限对齐
   * macOS 母本：重试会话携 pinRetried 标记，再 401 终态收敛不再弹窗——
   * 用户重新发起新发送/重试才重置链再走弹窗流。
   */
  private awaitPinRetry(session: OutboundSession): void {
    const spec: OutboundSpec = session.spec;
    const sessionId: string = session.machine.sessionId();
    const fileSources: Record<string, string> = session.fileSources;
    this.deps.pinPrompt(spec.targetAlias, spec.targetFingerprint)
      .then((outcome: PinPromptOutcome | null): void => {
        if (!this.sessions.has(sessionId)) {
          return;
        }
        if (outcome === null) {
          this.finishFailedWithHistory(session, 'unauthorized');
          return;
        }
        if (outcome.remember) {
          this.deps.pinMemory.savePin(spec.targetFingerprint, outcome.pin);
        } else {
          this.deps.sessionPin.hold(spec.targetFingerprint, outcome.pin);
        }
        // 重试先承接：新会话入原批次（活跃投影经入队通知承接）后才摘原会话——转移级无空洞
        this.enroll(spec, fileSources, session.batchId, true);
        const group: BatchGroup | undefined = this.batches.get(session.batchId);
        if (group !== undefined) {
          const slot: number = group.sessionIds.indexOf(sessionId);
          if (slot >= 0) {
            group.sessionIds.splice(slot, 1);
          }
        }
        this.settleSuperseded(session);
      })
      .catch((): void => {
        // 弹窗桥异常按失败单条收尾（入史已 defer，不可留会话挂起无历史）
        if (this.sessions.has(sessionId)) {
          this.finishFailedWithHistory(session, 'unauthorized');
        }
      });
  }

  /**
   * superseded 收尾（重试承接后原尝试本地放弃）：终态必经 finishCancelled
   * 收尾入口（不变量①），不入史——单条历史由重试会话终态承载；批次槽位已
   * 移交重试会话（结果由重试终态登记）；本次 PIN 归重试会话使用，临时面
   * 不在此释放（重试 settle 终态释放）。
   */
  private settleSuperseded(session: OutboundSession): void {
    const machine: TransferMachine = session.machine;
    machine.finishCancelled();
    const sessionId: string = machine.sessionId();
    this.sessions.delete(sessionId);
    this.pendingCancelSet.delete(sessionId);
  }

  /**
   * 终态收尾时序（R5）：先经 saveHistory 同步更新历史镜像，再摘活跃机器表——
   * 终态瞬间快照不出现「既不在活跃也无历史」空洞。批次结果登记+临时面释放
   * （幂等无值 no-op，终态路径无条件调用）。
   */
  private finishAndRemove(session: OutboundSession, entries: HistoryEntryRecord[],
    result: OutboundResult): void {
    const sessionId: string = session.machine.sessionId();
    this.deps.saveHistory(entries).catch((): void => {
      // 落库异常静默兜底（镜像同步更新由 saveHistory 实现承担）
    });
    this.sessions.delete(sessionId);
    const group: BatchGroup | undefined = this.batches.get(session.batchId);
    if (group !== undefined) {
      group.results.set(sessionId, result);
    }
    this.pendingCancelSet.delete(sessionId);
    this.deps.sessionPin.release(session.spec.targetFingerprint);
  }

  /** 顺流驱动至 TRANSFERRING：逐段合法边迁移，已在 TRANSFERRING 直用。 */
  private driveToTransferring(machine: TransferMachine): void {
    if (machine.sessionState() === TransferSessionState.QUEUED) {
      machine.transition(TransferSessionState.PREPARING);
    }
    if (machine.sessionState() === TransferSessionState.PREPARING) {
      machine.transition(TransferSessionState.TRANSFERRING);
    }
    if (machine.sessionState() === TransferSessionState.PAUSED) {
      machine.transition(TransferSessionState.TRANSFERRING);
    }
  }

  private engineKind(kind: TransferEventKind): EventKind {
    return kind === TransferEventKind.TRANSFER_PROGRESS ?
      EventKind.TRANSFER_PROGRESS : EventKind.TRANSFER_CHANGED;
  }

  private resultFor(sessionId: string, success: boolean, failureCode: string): OutboundResult {
    const result: OutboundResult = { sessionId: sessionId, success: success, failureCode: failureCode };
    return result;
  }
}

/**
 * 出站终态→历史记录映射纯函数：每文件一条 outgoing 记录，对端身份取 spec
 * 目标指纹/别名；源路径=fileSources[fileId]（缺映射键 ''），fileType 透传
 * FileMetadata——发向失败记录重试规格经设备表重建的持久化输入（D7 甲）。
 * 与接收侧 historyEntriesFromIncoming 同构分置。
 */
export function historyEntriesFromOutbound(spec: OutboundSpec, files: FileMetadata[],
  terminalState: string, reason: string, finishedAtMs: number,
  fileSources: Record<string, string> = {}): HistoryEntryRecord[] {
  const records: HistoryEntryRecord[] = [];
  for (const file of files) {
    const record: HistoryEntryRecord = {
      direction: 'outgoing',
      peerFingerprint: spec.targetFingerprint,
      peerAlias: spec.targetAlias,
      fileName: file.fileName,
      size: file.size,
      finishedAtMs: finishedAtMs,
      terminalState: terminalState,
      reason: reason,
      sourcePath: fileSources[file.id] ?? '',
      fileType: file.fileType
    };
    records.push(record);
  }
  return records;
}
