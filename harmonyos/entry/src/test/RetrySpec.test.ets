import { describe, it, expect } from '@ohos/hypium';
import { INCOMING_DECISION_TIMEOUT_SECS, decisionTimedOut, isRetryableFailure,
  retryFailureReason, PinPromptPolicy } from '../main/ets/core/session/RetrySpec';

/**
 * RetrySpec 单测：入站 awaiting 60s 决策超时边界（59999/60000/60001）、
 * retryable 失败码矩阵（file_not_found 不可重试，其余可重试）、
 * declined 原因单源（超时=decision_timeout）与 PIN 弹窗策略枚举钉值。
 */
export default function retrySpecTest() {
  describe('RetrySpecTest', () => {
    it('decisionTimedOut_boundary', 0, () => {
      expect(INCOMING_DECISION_TIMEOUT_SECS).assertEqual(60);
      // 边界三点：59999ms 未超时、60000ms 恰超时（>= 判定）、60001ms 超时
      expect(decisionTimedOut(0, 59999)).assertFalse();
      expect(decisionTimedOut(0, 60000)).assertTrue();
      expect(decisionTimedOut(0, 60001)).assertTrue();
      // 非零起算点同口径（差值判定，与绝对时刻无关）
      expect(decisionTimedOut(1000, 60999)).assertFalse();
      expect(decisionTimedOut(1000, 61000)).assertTrue();
      // declined 原因单源：超时路径 decision_timeout，非超时路径 declined
      expect(retryFailureReason(true)).assertEqual('decision_timeout');
      expect(retryFailureReason(false)).assertEqual('declined');
    });

    it('isRetryableFailure_matrix', 0, () => {
      // file_not_found（源文件已不存在）不可重试；其余失败码均可重试
      expect(isRetryableFailure('file_not_found')).assertFalse();
      expect(isRetryableFailure('connection_lost')).assertTrue();
      expect(isRetryableFailure('timeout')).assertTrue();
      expect(isRetryableFailure('unauthorized')).assertTrue();
      expect(isRetryableFailure('server_error')).assertTrue();
      expect(isRetryableFailure('fingerprint_mismatch')).assertTrue();
      expect(isRetryableFailure('')).assertTrue();
      // PIN 弹窗策略枚举钉值（单台弹窗重试 / 群发 failFast）
      expect(PinPromptPolicy.PROMPT).assertEqual('prompt');
      expect(PinPromptPolicy.FAIL_FAST).assertEqual('fail_fast');
    });
  });
}