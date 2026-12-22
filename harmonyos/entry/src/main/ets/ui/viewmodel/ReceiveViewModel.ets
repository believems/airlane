/**
 * S06/S07 接收与完成 ViewModel：incoming 投影消费（逐文件进度+总进度+实时速度）
 * +终态经历史镜像匹配（完成/失败→S07 路由）+冲突重命名说明判定（Minor5：
 * SavedFileSummary.finalPath basename≠fileName）。判定逻辑落本文件纯函数
 * （host 可验）；装饰类仅持 @Trace 投影状态。接收中无取消钮（入站取消走对端）。
 */
import { AppSnapshot, TransferView } from '../../runtime/Snapshot';
import { HistoryEntryRecord } from '../../core/history/HistoryPrune';
import { IncomingRequest, SavedFileSummary } from '../../policy/IncomingTransferHandler';
import { progressSpeedBps } from './BatchViewModel';

/** 冲突重命名对（原名→终名；Minor5 判定源 basename(finalPath)≠fileName）。 */
export interface RenamedPair {
  original: string;
  final: string;
}

/**
 * 落盘摘要持有器（装配侧 onCompleted 填充，S06 终态路由携入 S07）：接收流
 * emulator 不可达，预览经服务器回调边界注入真实协调器链时由预览宿主填充。
 */
export interface ReceiveSavedRef {
  items: SavedFileSummary[];
}

/** 路径 basename（兼容 '/' 与 '\\' 分隔）。 */
export function basenameOf(path: string): string {
  const normalized: string = path.replace(/\\/g, '/');
  const segments: string[] = normalized.split('/');
  return segments.length > 0 ? segments[segments.length - 1] : '';
}

/**
 * 冲突重命名说明判定单源（Minor5）：SavedFileSummary 五字段无 renamed、
 * StagingResult.renamed 不出 IncomingTransferHandler 传递面——以终名/原名对比
 * 呈现重命名事实（basename(finalPath)≠fileName 即重命名）。
 */
export function renamedPairsFromSaved(saved: SavedFileSummary[]): RenamedPair[] {
  const pairs: RenamedPair[] = [];
  for (const file of saved) {
    const finalName: string = basenameOf(file.finalPath);
    if (finalName !== file.fileName) {
      pairs.push({ original: file.fileName, final: finalName });
    }
  }
  return pairs;
}

/** 历史镜像按指纹+发起时刻取最新入站终态记录（S06 完成/失败路由判定源）。 */
export function incomingTerminalFromHistory(history: HistoryEntryRecord[], fingerprint: string,
  sinceMs: number): HistoryEntryRecord | null {
  let latest: HistoryEntryRecord | null = null;
  for (const record of history) {
    if (record.direction !== 'incoming' || record.peerFingerprint !== fingerprint ||
      record.finishedAtMs < sinceMs) {
      continue;
    }
    if (latest === null || record.finishedAtMs > latest.finishedAtMs) {
      latest = record;
    }
  }
  return latest;
}

/**
 * S06 接受-超时竞态死页兜底等待窗（UI 呈现兜底计时，非第二协议超时——协议
 * 决策超时单源在服务器 awaitDecisionOutcome race）。接受后瞬间服务器竞态超时
 * 403 时会话不建立，S06 无活跃投影无历史终态可匹配，等待窗届满即判过期回退。
 */
export const RECEIVE_INIT_WAIT_MS = 5000;

/**
 * S06 等待超时兜底判定（纯函数 host 可验）：init 后等待窗届满仍无活跃会话
 * 且无历史终态→过期态（路由 DonePage 失败「已超时自动拒绝」）。活跃会话出现
 * 或历史终态匹配即不判过期（兜底计时器取消语义，避免误路由）。
 */
export function receiveWaitExpired(startMs: number, nowMs: number, wasActive: boolean,
  terminalMatched: boolean): boolean {
  return !wasActive && !terminalMatched && nowMs - startMs >= RECEIVE_INIT_WAIT_MS;
}

/** 请求文件总字节（速度计算/总量行数据源）。 */
export function requestTotalBytes(request: IncomingRequest | null): number {
  if (request === null) {
    return 0;
  }
  let total: number = 0;
  for (const file of request.files) {
    total += file.size;
  }
  return total;
}

interface SpeedSample {
  percent: number;
  ms: number;
}

@ObservedV2
export class ReceiveViewModel {
  @Trace view: TransferView | null = null;
  @Trace terminal: HistoryEntryRecord | null = null;
  @Trace speedBps: number = 0;
  @Trace expired: boolean = false;
  private sessionId: string = '';
  private fingerprint: string = '';
  private startMs: number = 0;
  private totalBytes: number = 0;
  private sample: SpeedSample | null = null;
  private wasActive: boolean = false;
  private waitTimer: number = -1;

  init(sessionId: string, request: IncomingRequest | null): void {
    this.sessionId = sessionId;
    this.fingerprint = request !== null ? request.sender.fingerprint : '';
    this.startMs = Date.now();
    this.totalBytes = requestTotalBytes(request);
    this.view = null;
    this.terminal = null;
    this.speedBps = 0;
    this.sample = null;
    this.wasActive = false;
    this.expired = false;
    // 接受-超时竞态死页兜底计时：等待窗届满仍无活跃无终态→过期回退（可取消）
    this.cancelWaitTimer();
    this.waitTimer = setTimeout((): void => {
      this.onWaitTimer();
    }, RECEIVE_INIT_WAIT_MS);
  }

  /** 组件销毁清理兜底计时器（防泄漏，呼应进程级内存清理）。 */
  dispose(): void {
    this.cancelWaitTimer();
  }

  private cancelWaitTimer(): void {
    if (this.waitTimer >= 0) {
      clearTimeout(this.waitTimer);
      this.waitTimer = -1;
    }
  }

  private onWaitTimer(): void {
    this.waitTimer = -1;
    if (receiveWaitExpired(this.startMs, Date.now(), this.wasActive, this.terminal !== null)) {
      this.expired = true;
    }
  }

  /**
   * 快照投影刷新：活跃 incoming 会话→进度+速度采样；会话摘表且曾活跃→历史
   * 镜像终态匹配（R5 无空洞）。sessionId 空取首个 incoming（胶囊回链兜底）。
   */
  refresh(snapshot: AppSnapshot): void {
    const now: number = Date.now();
    let active: TransferView | null = null;
    for (const view of snapshot.activeTransfers) {
      if (view.direction !== 'incoming') {
        continue;
      }
      if (this.sessionId === '' || view.sessionId === this.sessionId) {
        active = view;
        break;
      }
    }
    if (active !== null) {
      const view: TransferView = active;
      this.wasActive = true;
      this.cancelWaitTimer();
      if (this.fingerprint === '') {
        this.fingerprint = view.peerFingerprint;
      }
      let speed: number = 0;
      if (this.sample !== null) {
        speed = progressSpeedBps(this.sample.percent, this.sample.ms, view.sessionProgress, now, this.totalBytes);
      }
      this.sample = { percent: view.sessionProgress, ms: now };
      this.speedBps = speed;
      this.view = view;
      return;
    }
    if (this.wasActive && this.terminal === null && this.fingerprint !== '') {
      this.terminal = incomingTerminalFromHistory(snapshot.history, this.fingerprint, this.startMs);
      this.speedBps = 0;
      if (this.terminal !== null) {
        this.cancelWaitTimer();
      }
    }
    // 等待超时兜底：无活跃无终态且等待窗届满→过期态（组件路由 DonePage 失败态）
    if (receiveWaitExpired(this.startMs, now, this.wasActive, this.terminal !== null)) {
      this.cancelWaitTimer();
      this.expired = true;
    }
  }
}
