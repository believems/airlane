/**
 * S05 批次传输 ViewModel：逐台状态投影（活跃 TransferView→进行态；终态经历史
 * 镜像按指纹+发起时刻匹配）+速度计算（进度差/时间窗纯函数）+取消分档/重试编排。
 * 判定逻辑落本文件纯函数（host 可验）；装饰类仅持 @Trace 行状态。返回不中断
 * 传输（后台流由引擎承担，状态栏胶囊归装配层）。
 */
import { AppDispatch } from './AppDispatch';
import { AppSnapshot, TransferView } from '../../runtime/Snapshot';
import { HistoryEntryRecord } from '../../core/history/HistoryPrune';
import { CancelOutcome, OutboundResult, SendBatchOutcomeKind, SendBatchSummaryInput,
  summarizeBatch } from '../../core/transfer/OutboundQueue';
import { BatchNavParam, BatchSessionSeed } from './NavParams';

/** 逐台批次行（会话锚+目标身份+投影状态+进度+失败原因+实时速度）。 */
export interface BatchRow {
  sessionId: string;
  fingerprint: string;
  alias: string;
  state: string;
  progress: number;
  failureReason: string;
  speedBps: number;
}

/** 批次汇总（四态 chip 数据源：进行 null/全成/全败/部分）。 */
export interface BatchSummary {
  outcome: SendBatchOutcomeKind | null;
  succeeded: number;
  total: number;
}

/**
 * 速度计算单源（进度差/时间窗）：(curr-prev)% × 总字节 / 时间窗秒数。
 * 时间窗<=0 或进度回退→0（不呈现负速度）。
 */
export function progressSpeedBps(prevPercent: number, prevMs: number, currPercent: number,
  currMs: number, totalBytes: number): number {
  const dtMs: number = currMs - prevMs;
  if (dtMs <= 0 || currPercent < prevPercent) {
    return 0;
  }
  const deltaBytes: number = (currPercent - prevPercent) / 100 * totalBytes;
  return deltaBytes / (dtMs / 1000);
}

/** 活跃传输视图→进行态分支：queued=排队；其余（preparing/transferring/paused）=发送中。 */
export function batchActiveState(viewState: string): string {
  return viewState === 'queued' ? 'queued' : 'sending';
}

/** 行集→三态汇总：存在非终态行→null（进行中）；全终态→summarizeBatch。 */
export function batchSummaryFromRows(rows: BatchRow[]): BatchSummary {
  let succeeded: number = 0;
  let allTerminal: boolean = true;
  const results: OutboundResult[] = [];
  for (const row of rows) {
    const terminal: boolean = row.state === 'completed' || row.state === 'failed' ||
      row.state === 'cancelled' || row.state === 'declined';
    if (!terminal) {
      allTerminal = false;
    }
    if (row.state === 'completed') {
      succeeded += 1;
    }
    const result: OutboundResult = { sessionId: row.sessionId, success: row.state === 'completed', failureCode: row.failureReason };
    results.push(result);
  }
  let outcome: SendBatchOutcomeKind | null = null;
  if (allTerminal && rows.length > 0) {
    const input: SendBatchSummaryInput = { results: results };
    outcome = summarizeBatch(input);
  }
  const summary: BatchSummary = { outcome: outcome, succeeded: succeeded, total: rows.length };
  return summary;
}

/** 历史镜像按指纹+发起时刻取最新终态记录（终态投影源；重试新会话终态晚于旧）。 */
export function latestTerminalRecord(history: HistoryEntryRecord[], fingerprint: string,
  sinceMs: number): HistoryEntryRecord | null {
  let latest: HistoryEntryRecord | null = null;
  for (const record of history) {
    if (record.direction !== 'outgoing' || record.peerFingerprint !== fingerprint ||
      record.finishedAtMs < sinceMs) {
      continue;
    }
    if (latest === null || record.finishedAtMs > latest.finishedAtMs) {
      latest = record;
    }
  }
  return latest;
}

interface SpeedSample {
  percent: number;
  ms: number;
}

@ObservedV2
export class BatchViewModel {
  @Trace rows: BatchRow[] = [];
  private totalBytes: number = 0;
  private startedAtMs: number = 0;
  private samples: Map<string, SpeedSample> = new Map();

  /** 导航参数初始化（S04 发送登记会话种子+总字节+发起时刻）。 */
  init(param: BatchNavParam): void {
    this.totalBytes = param.totalBytes;
    this.startedAtMs = param.startedAtMs;
    this.samples.clear();
    this.rows = param.sessions.map((seed: BatchSessionSeed): BatchRow => {
      const row: BatchRow = {
        sessionId: seed.sessionId,
        fingerprint: seed.fingerprint,
        alias: seed.alias,
        state: 'queued',
        progress: 0,
        failureReason: '',
        speedBps: 0
      };
      return row;
    });
  }

  /**
   * 快照投影刷新：活跃会话→进行态+进度+速度采样；会话摘表→历史镜像终态匹配
   * （R5 无空洞：入史先行后摘表，快照要么活跃要么含历史）。
   */
  refresh(snapshot: AppSnapshot): void {
    const now: number = Date.now();
    this.rows = this.rows.map((row: BatchRow): BatchRow => {
      let active: TransferView | null = null;
      for (const view of snapshot.activeTransfers) {
        if (view.direction === 'outgoing' && view.sessionId === row.sessionId) {
          active = view;
          break;
        }
      }
      if (active !== null) {
        const view: TransferView = active;
        const prev: SpeedSample | undefined = this.samples.get(row.sessionId);
        let speed: number = 0;
        if (prev !== undefined) {
          speed = progressSpeedBps(prev.percent, prev.ms, view.sessionProgress, now, this.totalBytes);
        }
        this.samples.set(row.sessionId, { percent: view.sessionProgress, ms: now });
        const next: BatchRow = {
          sessionId: row.sessionId,
          fingerprint: row.fingerprint,
          alias: row.alias,
          state: batchActiveState(view.state),
          progress: view.sessionProgress,
          failureReason: '',
          speedBps: speed
        };
        return next;
      }
      const record: HistoryEntryRecord | null = latestTerminalRecord(snapshot.history, row.fingerprint, this.startedAtMs);
      if (record !== null) {
        const next: BatchRow = {
          sessionId: row.sessionId,
          fingerprint: row.fingerprint,
          alias: row.alias,
          state: record.terminalState,
          progress: record.terminalState === 'completed' ? 100 : row.progress,
          failureReason: record.reason,
          speedBps: 0
        };
        return next;
      }
      return row;
    });
  }

  /** 逐台取消（分档结果由页面回显 Toast：本地撤销/已发取消请求）。 */
  cancel(dispatch: AppDispatch, sessionId: string): CancelOutcome {
    return dispatch.cancelOutbound(sessionId);
  }

  /** 失败重试：新会话承接原行槽位（重置进行态），返回新会话 id（null=无规格）。 */
  retry(dispatch: AppDispatch, sessionId: string): string | null {
    const newId: string | null = dispatch.retryOutbound(sessionId);
    if (newId === null) {
      return null;
    }
    this.samples.delete(sessionId);
    this.rows = this.rows.map((row: BatchRow): BatchRow => {
      if (row.sessionId !== sessionId) {
        return row;
      }
      const next: BatchRow = {
        sessionId: newId,
        fingerprint: row.fingerprint,
        alias: row.alias,
        state: 'queued',
        progress: 0,
        failureReason: '',
        speedBps: 0
      };
      return next;
    });
    return newId;
  }

  /** 全部取消：逐台非终态行执行分档取消（结果集供页面回显）。 */
  cancelAll(dispatch: AppDispatch): CancelOutcome[] {
    const outcomes: CancelOutcome[] = [];
    for (const row of this.rows) {
      if (row.state === 'queued' || row.state === 'sending') {
        outcomes.push(dispatch.cancelOutbound(row.sessionId));
      }
    }
    return outcomes;
  }

  allTerminal(): boolean {
    for (const row of this.rows) {
      if (row.state === 'queued' || row.state === 'sending') {
        return false;
      }
    }
    return this.rows.length > 0;
  }

  summary(): BatchSummary {
    return batchSummaryFromRows(this.rows);
  }
}
