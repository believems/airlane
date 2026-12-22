/**
 * S02 历史页 ViewModel：方向/搜索/时间窗/类型 chips 过滤态持有与动作转发
 * （清空确认/出站失败重试）。过滤判定单源在 HistoryFilter 纯函数；记录集取
 * 快照 history 内存镜像（启动装载 queryRecent 全量+终态同步更新，每方向限额
 * 剪枝后视图），内存过滤不触库。判定逻辑落本文件纯函数（host 可验）；装饰类
 * 仅持 @Trace UI 状态，引擎依赖经方法入参注入。
 */
import { AppDispatch } from './AppDispatch';
import { HistoryFilter, matchesHistoryFilter } from './HistoryFilter';
import { HistoryEntryRecord } from '../../core/history/HistoryPrune';

/** 过滤后记录集（时间降序：最新在前；组合交集判定逐条消费单源函数）。 */
export function filterHistoryRecords(history: HistoryEntryRecord[], filter: HistoryFilter,
  nowMs: number): HistoryEntryRecord[] {
  const matched: HistoryEntryRecord[] = [];
  for (const record of history) {
    if (matchesHistoryFilter(record, filter, nowMs)) {
      matched.push(record);
    }
  }
  matched.sort((a: HistoryEntryRecord, b: HistoryEntryRecord): number => b.finishedAtMs - a.finishedAtMs);
  return matched;
}

/** 方向内记录数（空态分档源：无记录 vs 过滤无结果）。 */
export function directionRecordCount(history: HistoryEntryRecord[], direction: 'incoming' | 'outgoing'): number {
  let count: number = 0;
  for (const record of history) {
    if (record.direction === direction) {
      count += 1;
    }
  }
  return count;
}

function pad2(value: number): string {
  return value < 10 ? `0${value}` : `${value}`;
}

/** 记录时间标签：当日 HH:mm，跨日 M/D HH:mm（nowMs 注入判定当日）。 */
export function historyTimeLabel(finishedAtMs: number, nowMs: number): string {
  const date: Date = new Date(finishedAtMs);
  const now: Date = new Date(nowMs);
  const clock: string = `${pad2(date.getHours())}:${pad2(date.getMinutes())}`;
  if (date.getFullYear() === now.getFullYear() && date.getMonth() === now.getMonth() &&
    date.getDate() === now.getDate()) {
    return clock;
  }
  return `${date.getMonth() + 1}/${date.getDate()} ${clock}`;
}

/** 字节量标签（B/KB/MB/GB 十进位，与发送选择页同口径）。 */
export function formatHistoryBytes(bytes: number): string {
  if (bytes < 1024) {
    return `${bytes} B`;
  }
  if (bytes < 1024 * 1024) {
    return `${(bytes / 1024).toFixed(1)} KB`;
  }
  if (bytes < 1024 * 1024 * 1024) {
    return `${(bytes / (1024 * 1024)).toFixed(1)} MB`;
  }
  return `${(bytes / (1024 * 1024 * 1024)).toFixed(2)} GB`;
}

@ObservedV2
export class HistoryViewModel {
  @Trace direction: 'incoming' | 'outgoing' = 'incoming';
  @Trace query: string = '';
  @Trace timeWindow: 'all' | 'today' | 'week' = 'all';
  @Trace fileType: 'all' | 'image' | 'video' | 'document' | 'archive' | 'clipboard' = 'all';
  @Trace clearConfirmVisible: boolean = false;

  /** 当前四维过滤条件（判定单源入参）。 */
  filter(): HistoryFilter {
    const state: HistoryFilter = {
      direction: this.direction,
      query: this.query,
      timeWindow: this.timeWindow,
      fileType: this.fileType
    };
    return state;
  }

  /** 方向化清空（仅当前方向；镜像同步过滤+异步落库由引擎承担）。 */
  clearCurrent(dispatch: AppDispatch | null): void {
    this.clearConfirmVisible = false;
    if (dispatch !== null) {
      dispatch.clearHistory(this.direction);
    }
  }

  /**
   * 出站失败重试执行面（C1 修复钉面——单函数消费）：点击一次调
   * dispatch.retryFromHistory 恰一入队——内存 retrySpecs 命中走 retryOutbound
   * 既有语义/未命中重建 spec 入队，两路对 UI 透明返回新会话 id 供批次页路由
   * （PIN 需求由 401 流统一触发，D8）；null=不可达（peer 不在表/不可重试）Toast 拦截。
   * 使能查询（HistoryPage.retryEnabled 调 retrySessionForHistory 只读零副作用）
   * 与本执行面职责严格分离——禁两段式（取 id 后 retryOutbound 二跳）：重建路径
   * 返回的会话不在 retrySpecs 投影表面，二跳会 null 失灵，单函数即唯一消费形态。
   */
  retry(dispatch: AppDispatch | null, record: HistoryEntryRecord): string | null {
    if (dispatch === null) {
      return null;
    }
    return dispatch.retryFromHistory(record);
  }
}