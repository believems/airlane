/**
 * 会话重试与决策超时规格（B 稿 §3.6/§3.8）：入站 awaiting 60s 超时判定、
 * retryable 失败码矩阵（file_not_found 不可重试）、declined 原因单源、
 * PIN 弹窗策略（单台弹窗重试 / 群发 failFast）。
 */

export const INCOMING_DECISION_TIMEOUT_SECS = 60;

/**
 * 入站决策超时判定：awaiting_acceptance 停留 >= 60s 即超时
 * （超时=declined，原因 decision_timeout——B 稿 §3.8 移动端收紧钉值）。
 */
export function decisionTimedOut(enteredAwaitingAtMs: number, nowMs: number): boolean {
  return nowMs - enteredAwaitingAtMs >= INCOMING_DECISION_TIMEOUT_SECS * 1000;
}

export enum PinPromptPolicy {
  PROMPT = 'prompt',
  FAIL_FAST = 'fail_fast'
}

/**
 * retryable 失败码矩阵（B 稿 §3.6）：file_not_found（源文件已不存在）
 * 不可重试；其余（连接中断/超时/401 后补 PIN/5xx/指纹失配等）均可重试——
 * 重试=原 spec 重新入队为新会话，不复活终态会话。
 */
export function isRetryableFailure(failureCode: string): boolean {
  return failureCode !== 'file_not_found';
}

/**
 * declined 原因单源：超时路径 decision_timeout；非超时拒绝路径 declined
 * （macOS 母本 TransferCoordinator.finishDeclined 默认 code 同值）。
 */
export function retryFailureReason(declinedByTimeout: boolean): string {
  return declinedByTimeout ? 'decision_timeout' : 'declined';
}