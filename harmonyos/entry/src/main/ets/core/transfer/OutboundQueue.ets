/**
 * 出站队列调度器（B 稿 §3.7）：K=3 并行窗（对齐 macOS 母本
 * OutboundTransferQueue 同值），超出台排队；执行完成驱动出队推进；
 * 失败隔离——单台失败（含群发 401 failFast）记失败不阻断其余台。
 * 取消分档（B 稿 §3.4）：queued=本地撤销零远端报文；inFlight=调
 * executor.cancelInFlight 发远端 /cancel，会话留窗待 executor 终态
 * （对端回终态为准）；未知/终态会话取消整体拒（不变量③）。
 * 竞态定序裁决（R4）：入窗判定先于 cancel 判定——cancel 先推进并行窗
 * 再判分档档位，queued→inFlight 临界二值互斥不双真。
 * OutboundSpec 兼 retry spec 形态（B 稿 §3.6：重试=原 spec 重新入队为
 * 新会话，不复活终态会话）。事件经 onEvent 注入（null 静默；队列级序号
 * 自产，引擎级 EventHub 重编号接线归阶段 3 UI 装配）。
 */
import { FileMetadata, generateToken } from './ProtocolMessages';
import { PinPromptPolicy } from '../session/RetrySpec';
import { TransferEventKind } from '../session/TransferMachine';

export const OUTBOUND_SESSION_LIMIT = 3;

export enum OutboundSessionKind {
  QUEUED = 'queued',
  IN_FLIGHT = 'in_flight'
}

/**
 * 出站会话完整载荷（兼 retry spec）：目标身份/地址/文件集/PIN 弹窗策略；
 * 群发多台=每台一份 spec 入队。
 */
export interface OutboundSpec {
  targetFingerprint: string;
  targetAlias: string;
  targetAddress: string;
  targetPort: number;
  files: FileMetadata[];
  pinPromptPolicy: PinPromptPolicy;
}

export interface OutboundResult {
  sessionId: string;
  success: boolean;
  failureCode: string;
}

/**
 * 协议交互抽象：设备侧由 netstack 出站 TLS 客户端承载，host 单测注入
 * 受控 fake。start 以结果对象表达成败（失败码入 failureCode）。
 */
export interface OutboundExecutor {
  start(spec: OutboundSpec, sessionId: string): Promise<OutboundResult>;
  cancelInFlight(sessionId: string): Promise<void>;
}

/**
 * 取消分档结果：queued 台 removedFromQueue=true+sentRemoteCancel=false
 * （零远端报文）；inFlight 台 removedFromQueue=false+sentRemoteCancel=true；
 * 未知/终态会话两 false 整体拒。
 */
export interface CancelOutcome {
  removedFromQueue: boolean;
  sentRemoteCancel: boolean;
}

export interface SendBatchSummaryInput {
  results: OutboundResult[];
}

export enum SendBatchOutcomeKind {
  ALL_SUCCEEDED,
  PARTIALLY_SUCCEEDED,
  ALL_FAILED
}

/** 群发三态汇总：全成/部分/全败——空输入=无会话即无成功，归全败。 */
export function summarizeBatch(input: SendBatchSummaryInput): SendBatchOutcomeKind {
  let succeeded: number = 0;
  for (const result of input.results) {
    if (result.success) {
      succeeded += 1;
    }
  }
  if (succeeded === 0) {
    return SendBatchOutcomeKind.ALL_FAILED;
  }
  if (succeeded === input.results.length) {
    return SendBatchOutcomeKind.ALL_SUCCEEDED;
  }
  return SendBatchOutcomeKind.PARTIALLY_SUCCEEDED;
}

interface OutboundEntry {
  spec: OutboundSpec;
  kind: OutboundSessionKind;
  // M9 入队时刻消费归阶段 3（排队时长统计/超时判定接线面）：当前仅记录无消费，
  // 阶段 3 接线消费或删——本批保留记录不修
  enqueuedAtMs: number;
  startedAtMs: number;
}

/**
 * 出站队列：Map 插入序=入队序（补位按先来先服务）；终态会话即摘表
 * （sessionKind 归 null，取消/完成写入整体拒——不变量③）。
 */
export class OutboundQueue {
  private executor: OutboundExecutor;
  private clock: () => number;
  private onEvent: ((kind: TransferEventKind, sequence: number, payload: string) => void) | null;
  private sessions: Map<string, OutboundEntry> = new Map();
  private nextSequenceValue: number = 0;

  constructor(executor: OutboundExecutor, clock: (() => number) | null,
    onEvent: ((kind: TransferEventKind, sequence: number, payload: string) => void) | null) {
    this.executor = executor;
    this.clock = clock !== null ? clock : (): number => Date.now();
    this.onEvent = onEvent;
  }

  /** 入队即排：并行窗有空位立即 start，超出台排队；返回会话 id（UUID v4）。 */
  enqueue(spec: OutboundSpec): string {
    const sessionId: string = generateToken();
    const entry: OutboundEntry = {
      spec: spec,
      kind: OutboundSessionKind.QUEUED,
      enqueuedAtMs: this.clock(),
      startedAtMs: -1
    };
    this.sessions.set(sessionId, entry);
    this.emit(`outbound:${sessionId}:queued`);
    this.pump();
    return sessionId;
  }

  cancel(sessionId: string): CancelOutcome {
    // 竞态定序（R4）：入窗判定先于 cancel 判定——先推进并行窗再判档位，
    // 即将入窗的台不被误判为 queued 本地撤销
    this.pump();
    const entry: OutboundEntry | undefined = this.sessions.get(sessionId);
    if (entry === undefined) {
      const rejected: CancelOutcome = { removedFromQueue: false, sentRemoteCancel: false };
      return rejected;
    }
    if (entry.kind === OutboundSessionKind.QUEUED) {
      // queued=本地撤销，零远端报文；摘表后补位跳过该台
      this.sessions.delete(sessionId);
      this.emit(`outbound:${sessionId}:cancelled`);
      const outcome: CancelOutcome = { removedFromQueue: true, sentRemoteCancel: false };
      return outcome;
    }
    // inFlight=发远端 /cancel；会话留窗待 executor 终态（对端回终态为准）
    this.executor.cancelInFlight(sessionId).catch((): void => {
      // 远端 cancel 发送失败不改本地分档结果（executor 终态驱动收尾）
    });
    const outcome: CancelOutcome = { removedFromQueue: false, sentRemoteCancel: true };
    return outcome;
  }

  sessionKind(sessionId: string): OutboundSessionKind | null {
    const entry: OutboundEntry | undefined = this.sessions.get(sessionId);
    return entry === undefined ? null : entry.kind;
  }

  activeCount(): number {
    let count: number = 0;
    this.sessions.forEach((entry: OutboundEntry): void => {
      if (entry.kind === OutboundSessionKind.IN_FLIGHT) {
        count += 1;
      }
    });
    return count;
  }

  queuedCount(): number {
    let count: number = 0;
    this.sessions.forEach((entry: OutboundEntry): void => {
      if (entry.kind === OutboundSessionKind.QUEUED) {
        count += 1;
      }
    });
    return count;
  }

  /** 并行窗推进：空位按入队序补位，立即 start；完成回调驱动下一轮。 */
  private pump(): void {
    while (this.activeCount() < OUTBOUND_SESSION_LIMIT) {
      const nextId: string | null = this.firstQueuedId();
      if (nextId === null) {
        break;
      }
      const entry: OutboundEntry | undefined = this.sessions.get(nextId);
      if (entry === undefined) {
        break;
      }
      entry.kind = OutboundSessionKind.IN_FLIGHT;
      entry.startedAtMs = this.clock();
      this.emit(`outbound:${nextId}:in_flight`);
      const sessionId: string = nextId;
      this.executor.start(entry.spec, sessionId).then((result: OutboundResult): void => {
        this.settle(sessionId, result);
      }).catch((): void => {
        // executor 异常兜底归失败（失败隔离，不阻断队列推进）
        const result: OutboundResult = {
          sessionId: sessionId,
          success: false,
          failureCode: 'server_error'
        };
        this.settle(sessionId, result);
      });
    }
  }

  private firstQueuedId(): string | null {
    const ids: string[] = Array.from(this.sessions.keys());
    for (const id of ids) {
      const entry: OutboundEntry | undefined = this.sessions.get(id);
      if (entry !== undefined && entry.kind === OutboundSessionKind.QUEUED) {
        return id;
      }
    }
    return null;
  }

  /** 完成收尾：摘表出窗+事件+补位；已摘表（终态）会话的迟到结果被拒。 */
  private settle(sessionId: string, result: OutboundResult): void {
    const entry: OutboundEntry | undefined = this.sessions.get(sessionId);
    if (entry === undefined) {
      return;
    }
    this.sessions.delete(sessionId);
    this.emit(result.success ? `outbound:${sessionId}:completed` :
      `outbound:${sessionId}:failed:${result.failureCode}`);
    this.pump();
  }

  private emit(payload: string): void {
    const onEvent: ((kind: TransferEventKind, sequence: number, payload: string) => void) | null = this.onEvent;
    if (onEvent === null) {
      return;
    }
    this.nextSequenceValue += 1;
    onEvent(TransferEventKind.TRANSFER_CHANGED, this.nextSequenceValue, payload);
  }
}