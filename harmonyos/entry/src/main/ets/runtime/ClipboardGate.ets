/**
 * 剪贴板抑制门与双向去重窗（B 稿 §8.4，注入时钟 host 可测）：
 * 写回开始即记两窗——自身写回 update 回调抑制窗（now+500ms，兜住写入
 * 完成后迟到的系统回调）与内容键去重窗（now+3000ms，防同内容回环二次
 * 写回）。内容键=文本本体或图片 sha256Hex 摘要（图片以摘要为键免读文件）；
 * 键值仅驻内存簿记，零日志零事件外溢。同键二次写回覆盖两窗起点。
 */

export const CLIPBOARD_SUPPRESS_WINDOW_MS = 500;
export const CLIPBOARD_DEDUP_WINDOW_MS = 3000;

export class ClipboardDedupGate {
  private clock: () => number;
  private suppressUntilMs: number = 0;
  private contentKeyUntilMs: Map<string, number> = new Map();

  constructor(clock: (() => number) | null) {
    this.clock = clock !== null ? clock : (): number => Date.now();
  }

  /** 写回开始即记：抑制窗至 now+500ms，内容键窗至 now+3000ms（同键覆盖）。 */
  recordWrite(contentKey: string, nowMs: number): void {
    const now: number = this.timeOf(nowMs);
    this.suppressUntilMs = now + CLIPBOARD_SUPPRESS_WINDOW_MS;
    this.contentKeyUntilMs.set(contentKey, now + CLIPBOARD_DEDUP_WINDOW_MS);
  }

  /** 抑制窗查询：窗内（now<suppressUntil）true——写回触发的迟到回调吞掉。 */
  suppressionActive(nowMs: number): boolean {
    return this.timeOf(nowMs) < this.suppressUntilMs;
  }

  /** 内容键判重：同键窗内 true（跳过二次写回）；异键/窗过期即 false 放行。 */
  duplicateOfRecentWrite(contentKey: string, nowMs: number): boolean {
    const untilMs: number | undefined = this.contentKeyUntilMs.get(contentKey);
    return untilMs !== undefined && this.timeOf(nowMs) < untilMs;
  }

  /** 时刻取值：调用方显式传入（编排侧取引擎时钟）；非有限值回落注入时钟。 */
  private timeOf(nowMs: number): number {
    return Number.isFinite(nowMs) ? nowMs : this.clock();
  }
}
