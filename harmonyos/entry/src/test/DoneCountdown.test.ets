import { describe, it, expect } from '@ohos/hypium';
import { DoneNavParam } from '../main/ets/ui/viewmodel/NavParams';
import { DONE_COUNTDOWN_TICK_MS, doneCountdownEnabled, nextDoneCountdownSeconds,
  initialDoneCountdownState, reduceDoneCountdown, batchCountdownEnabled, armBatchCountdown,
  BatchArmingDecision, DoneCountdownState } from '../main/ets/ui/viewmodel/DoneCountdown';
import { SendBatchOutcomeKind } from '../main/ets/core/transfer/OutboundQueue';
import { DONE_COUNTDOWN_SECONDS } from '../main/ets/ui/theme/Token';

/**
 * S07 完成钮倒计时决策单测：准入（仅成功完成态，失败/null 不计）、剩余秒
 * 演进（递减＋防御钳 0）、常量钉死、状态机全转移（armed 免疫/首次 shown
 * 开计/交互与不可见取消/tick 归零 finish/cancelled 终态/idle 惰性）。
 * 定时器/观察者/触摸属 UI 集成面，归模拟器功能链实证。
 */
function doneParam(direction: 'incoming' | 'outgoing', outcome: 'completed' | 'failed'): DoneNavParam {
  return {
    direction: direction,
    outcome: outcome,
    peerAlias: 'Pixel 8',
    failureReason: '',
    fileCount: 1,
    saved: [],
    retry: null
  };
}

export default function doneCountdownTest() {
  describe('DoneCountdownTest', () => {
    it('enabled_completedDirections', 0, () => {
      expect(doneCountdownEnabled(doneParam('incoming', 'completed'))).assertTrue();
      expect(doneCountdownEnabled(doneParam('outgoing', 'completed'))).assertTrue();
    });

    it('enabled_failedExcluded', 0, () => {
      // 失败态不计倒计时（重试入口保留的准入门）
      expect(doneCountdownEnabled(doneParam('incoming', 'failed'))).assertFalse();
      expect(doneCountdownEnabled(doneParam('outgoing', 'failed'))).assertFalse();
    });

    it('enabled_nullParam', 0, () => {
      expect(doneCountdownEnabled(null)).assertFalse();
    });

    it('enabled_clipboardVariant', 0, () => {
      // 剪贴板完成态＝completed＋写回载荷在位（计入倒计时）
      const param: DoneNavParam = doneParam('incoming', 'completed');
      param.clipboard = { kind: 'text', previewText: '样例文本' };
      expect(doneCountdownEnabled(param)).assertTrue();
    });

    it('tick_decrement', 0, () => {
      expect(nextDoneCountdownSeconds(10)).assertEqual(9);
      expect(nextDoneCountdownSeconds(2)).assertEqual(1);
      expect(nextDoneCountdownSeconds(1)).assertEqual(0);
    });

    it('tick_clampDefensive', 0, () => {
      expect(nextDoneCountdownSeconds(0)).assertEqual(0);
      expect(nextDoneCountdownSeconds(-1)).assertEqual(0);
    });

    it('constants_pinned', 0, () => {
      expect(DONE_COUNTDOWN_SECONDS).assertEqual(10);
      expect(DONE_COUNTDOWN_TICK_MS).assertEqual(1000);
    });

    it('reducer_armedShownStarts', 0, () => {
      const armed: DoneCountdownState = initialDoneCountdownState(true);
      const d = reduceDoneCountdown(armed, 'shown');
      expect(d.state.phase).assertEqual('counting');
      expect(d.state.seconds).assertEqual(10);
      expect(d.startTimer).assertTrue();
      expect(d.stopTimer).assertFalse();
      expect(d.finish).assertFalse();
    });

    it('reducer_armedHiddenImmune', 0, () => {
      // 转场/未显示不取消：armed 对 hidden/tick 免疫（创建即被盖顶场景推迟开计）
      const armed: DoneCountdownState = initialDoneCountdownState(true);
      const hidden = reduceDoneCountdown(armed, 'hidden');
      expect(hidden.state.phase).assertEqual('armed');
      expect(hidden.startTimer).assertFalse();
      expect(hidden.stopTimer).assertFalse();
      expect(hidden.finish).assertFalse();
      const tick = reduceDoneCountdown(armed, 'tick');
      expect(tick.state.phase).assertEqual('armed');
      expect(tick.startTimer).assertFalse();
      expect(tick.stopTimer).assertFalse();
      expect(tick.finish).assertFalse();
    });

    it('reducer_armedTouchCancels', 0, () => {
      // 开计前交互即终态，后续 shown 不开计
      const armed: DoneCountdownState = initialDoneCountdownState(true);
      const touch = reduceDoneCountdown(armed, 'touch');
      expect(touch.state.phase).assertEqual('cancelled');
      expect(touch.stopTimer).assertTrue();
      expect(touch.finish).assertFalse();
      const overlay = reduceDoneCountdown(armed, 'overlay');
      expect(overlay.state.phase).assertEqual('cancelled');
      expect(overlay.stopTimer).assertTrue();
      const after = reduceDoneCountdown(touch.state, 'shown');
      expect(after.state.phase).assertEqual('cancelled');
      expect(after.startTimer).assertFalse();
    });

    it('reducer_countingHiddenCancels', 0, () => {
      // 退后台/被盖顶取消，不触发导航
      const counting: DoneCountdownState = { phase: 'counting', seconds: 7 };
      const d = reduceDoneCountdown(counting, 'hidden');
      expect(d.state.phase).assertEqual('cancelled');
      expect(d.stopTimer).assertTrue();
      expect(d.finish).assertFalse();
    });

    it('reducer_countingTouchOverlayCancels', 0, () => {
      const counting: DoneCountdownState = { phase: 'counting', seconds: 7 };
      const touch = reduceDoneCountdown(counting, 'touch');
      expect(touch.state.phase).assertEqual('cancelled');
      expect(touch.stopTimer).assertTrue();
      expect(touch.finish).assertFalse();
      const overlay = reduceDoneCountdown(counting, 'overlay');
      expect(overlay.state.phase).assertEqual('cancelled');
      expect(overlay.stopTimer).assertTrue();
      expect(overlay.finish).assertFalse();
    });

    it('reducer_tickDecrement', 0, () => {
      const ten: DoneCountdownState = { phase: 'counting', seconds: 10 };
      const d1 = reduceDoneCountdown(ten, 'tick');
      expect(d1.state.phase).assertEqual('counting');
      expect(d1.state.seconds).assertEqual(9);
      expect(d1.startTimer).assertFalse();
      expect(d1.stopTimer).assertFalse();
      expect(d1.finish).assertFalse();
      const two: DoneCountdownState = { phase: 'counting', seconds: 2 };
      const d2 = reduceDoneCountdown(two, 'tick');
      expect(d2.state.phase).assertEqual('counting');
      expect(d2.state.seconds).assertEqual(1);
    });

    it('reducer_tickZeroFinishes', 0, () => {
      // 归零触发判定：stopTimer＋finish 同帧发出（0s 文案不上屏）
      const one: DoneCountdownState = { phase: 'counting', seconds: 1 };
      const d = reduceDoneCountdown(one, 'tick');
      expect(d.state.phase).assertEqual('cancelled');
      expect(d.state.seconds).assertEqual(0);
      expect(d.stopTimer).assertTrue();
      expect(d.finish).assertTrue();
    });

    it('reducer_cancelledTerminal', 0, () => {
      // 终态无恢复边：任何事件惰性无旗标
      const cancelled: DoneCountdownState = { phase: 'cancelled', seconds: 0 };
      const events: ('shown' | 'tick' | 'hidden' | 'touch')[] = ['shown', 'tick', 'hidden', 'touch'];
      for (let i = 0; i < events.length; i++) {
        const d = reduceDoneCountdown(cancelled, events[i]);
        expect(d.state.phase).assertEqual('cancelled');
        expect(d.startTimer).assertFalse();
        expect(d.stopTimer).assertFalse();
        expect(d.finish).assertFalse();
      }
    });

    it('reducer_idleInert', 0, () => {
      // 失败态永不计；初始态准入二分
      const idle: DoneCountdownState = initialDoneCountdownState(false);
      expect(idle.phase).assertEqual('idle');
      expect(initialDoneCountdownState(true).phase).assertEqual('armed');
      const events: ('shown' | 'touch' | 'tick')[] = ['shown', 'touch', 'tick'];
      for (let i = 0; i < events.length; i++) {
        const d = reduceDoneCountdown(idle, events[i]);
        expect(d.state.phase).assertEqual('idle');
        expect(d.startTimer).assertFalse();
        expect(d.stopTimer).assertFalse();
        expect(d.finish).assertFalse();
      }
    });

    it('batchEnabled_onlyAllSucceeded', 0, () => {
      // S05 准入：仅全成终态（部分成功/全败保留重试与查看结果斟酌时间，进行中不计）
      expect(batchCountdownEnabled(SendBatchOutcomeKind.ALL_SUCCEEDED)).assertTrue();
      expect(batchCountdownEnabled(SendBatchOutcomeKind.PARTIALLY_SUCCEEDED)).assertFalse();
      expect(batchCountdownEnabled(SendBatchOutcomeKind.ALL_FAILED)).assertFalse();
      expect(batchCountdownEnabled(null)).assertFalse();
    });

    it('arm_visibleImmediateShownStarts', 0, () => {
      // 已在屏页面经快照到达全成终态：arming＋可见立即派 shown 开计
      const idle: DoneCountdownState = initialDoneCountdownState(false);
      const d: BatchArmingDecision = armBatchCountdown(false, SendBatchOutcomeKind.ALL_SUCCEEDED, true, idle);
      expect(d.armed).assertTrue();
      expect(d.state.phase).assertEqual('armed');
      expect(d.dispatchShown).assertTrue();
      const started = reduceDoneCountdown(d.state, 'shown');
      expect(started.state.phase).assertEqual('counting');
      expect(started.state.seconds).assertEqual(DONE_COUNTDOWN_SECONDS);
      expect(started.startTimer).assertTrue();
    });

    it('arm_hiddenWaitsOnShown', 0, () => {
      // 不可见（被盖顶/转场）留 armed 候 ON_SHOWN，不立即开计
      const idle: DoneCountdownState = initialDoneCountdownState(false);
      const d: BatchArmingDecision = armBatchCountdown(false, SendBatchOutcomeKind.ALL_SUCCEEDED, false, idle);
      expect(d.armed).assertTrue();
      expect(d.state.phase).assertEqual('armed');
      expect(d.dispatchShown).assertFalse();
      // 后续 ON_SHOWN 到达开计
      const started = reduceDoneCountdown(d.state, 'shown');
      expect(started.state.phase).assertEqual('counting');
      expect(started.startTimer).assertTrue();
    });

    it('arm_partialFailedInProgressNotArmed', 0, () => {
      const idle: DoneCountdownState = initialDoneCountdownState(false);
      const outcomes: (SendBatchOutcomeKind | null)[] =
        [SendBatchOutcomeKind.PARTIALLY_SUCCEEDED, SendBatchOutcomeKind.ALL_FAILED, null];
      for (let i = 0; i < outcomes.length; i++) {
        const d: BatchArmingDecision = armBatchCountdown(false, outcomes[i], true, idle);
        expect(d.armed).assertFalse();
        expect(d.state.phase).assertEqual('idle');
        expect(d.dispatchShown).assertFalse();
      }
    });

    it('arm_reentryIdempotentKeepsCounting', 0, () => {
      // 已 armed 快照刷新幂等：计数中状态保持不重置不重复派 shown
      const counting: DoneCountdownState = { phase: 'counting', seconds: 7 };
      const d: BatchArmingDecision = armBatchCountdown(true, SendBatchOutcomeKind.ALL_SUCCEEDED, true, counting);
      expect(d.armed).assertTrue();
      expect(d.state.phase).assertEqual('counting');
      expect(d.state.seconds).assertEqual(7);
      expect(d.dispatchShown).assertFalse();
    });

    it('arm_reentryTerminalOnArrival', 0, () => {
      // 重入入场即终态（胶囊/实况窗回链 initFromSnapshot）：idle 现态亦 arming
      const idle: DoneCountdownState = initialDoneCountdownState(false);
      const d: BatchArmingDecision = armBatchCountdown(false, SendBatchOutcomeKind.ALL_SUCCEEDED, false, idle);
      expect(d.armed).assertTrue();
      expect(d.state.phase).assertEqual('armed');
      // 入场 ON_SHOWN 开计→归零 finish（清栈回 S01 旗标）
      let state: DoneCountdownState = reduceDoneCountdown(d.state, 'shown').state;
      let finish: boolean = false;
      for (let i = 0; i < DONE_COUNTDOWN_SECONDS; i++) {
        const tick = reduceDoneCountdown(state, 'tick');
        state = tick.state;
        finish = tick.finish;
      }
      expect(finish).assertTrue();
      expect(state.phase).assertEqual('cancelled');
    });

    it('arm_cancelSeamsNoRevival', 0, () => {
      // 取消 seam 即终态，后续 shown 不恢复：armed 态 touch/overlay 取消
      // （hidden 免疫——转场/未显示不取消）；counting 态 hidden/touch/overlay 全取消
      const armed: DoneCountdownState = armBatchCountdown(false, SendBatchOutcomeKind.ALL_SUCCEEDED, false,
        initialDoneCountdownState(false)).state;
      const armedCancels: ('touch' | 'overlay')[] = ['touch', 'overlay'];
      for (let i = 0; i < armedCancels.length; i++) {
        const cancelled = reduceDoneCountdown(armed, armedCancels[i]);
        expect(cancelled.state.phase).assertEqual('cancelled');
        expect(cancelled.stopTimer).assertTrue();
        expect(cancelled.finish).assertFalse();
        const after = reduceDoneCountdown(cancelled.state, 'shown');
        expect(after.state.phase).assertEqual('cancelled');
        expect(after.startTimer).assertFalse();
      }
      const counting: DoneCountdownState = reduceDoneCountdown(armed, 'shown').state;
      const countingCancels: ('touch' | 'hidden' | 'overlay')[] = ['touch', 'hidden', 'overlay'];
      for (let i = 0; i < countingCancels.length; i++) {
        const cancelled = reduceDoneCountdown(counting, countingCancels[i]);
        expect(cancelled.state.phase).assertEqual('cancelled');
        expect(cancelled.stopTimer).assertTrue();
        expect(cancelled.finish).assertFalse();
        const after = reduceDoneCountdown(cancelled.state, 'shown');
        expect(after.state.phase).assertEqual('cancelled');
        expect(after.startTimer).assertFalse();
      }
    });
  });
}