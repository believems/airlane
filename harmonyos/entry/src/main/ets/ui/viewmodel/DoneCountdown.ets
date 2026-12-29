/**
 * S07 完成钮倒计时决策单源（纯函数，host 可验）：准入仅成功完成态
 * （收/发/剪贴板完成共用 completed 判定）；状态机 armed 待首次显示开计、
 * counting 逐秒递减归零 finish、用户主动交互（touch/overlay）与不可见
 * （hidden）即取消、cancelled 终态无恢复边、idle 恒惰性。组件只持状态＋
 * 定时器/导航副作用，决策全量委托本文件（彩蛋 nextVersionTapCount 先例同构）。
 * S05 发送批次复用同一 reducer：准入仅全成终态（batchCountdownEnabled），
 * arming seam 决策落 armBatchCountdown（已在屏页面经快照到达终态无新 ON_SHOWN）。
 */
import { DoneNavParam } from './NavParams';
import { SendBatchOutcomeKind } from '../../core/transfer/OutboundQueue';
import { DONE_COUNTDOWN_SECONDS } from '../theme/Token';

/** 倒计时节拍（ms）：每 tick 剩余秒减 1。 */
export const DONE_COUNTDOWN_TICK_MS: number = 1000;

/** 倒计时准入：仅成功完成态（收/发/剪贴板完成共用 completed 判定）。 */
export function doneCountdownEnabled(param: DoneNavParam | null): boolean {
  return param !== null && param.outcome === 'completed';
}

/** 剩余秒演进：递减 1，0/负输入钳 0（防御，调用方值域 {0..10}）。 */
export function nextDoneCountdownSeconds(prev: number): number {
  return prev > 0 ? prev - 1 : 0;
}

/** 状态相位：idle 未准入 / armed 待首次显示 / counting 计数中 / cancelled 终态。 */
export type DoneCountdownPhase = 'idle' | 'armed' | 'counting' | 'cancelled';
/** 驱动事件：shown/hidden 来自导航观察者，touch/overlay 来自交互面。 */
export type DoneCountdownEvent = 'shown' | 'hidden' | 'touch' | 'overlay' | 'tick';

export interface DoneCountdownState {
  phase: DoneCountdownPhase;
  seconds: number;
}

/** 转移决策：次态＋副作用旗标（组件按旗标执行定时器/导航，决策本身零副作用）。 */
export interface DoneCountdownDecision {
  state: DoneCountdownState;
  startTimer: boolean;
  stopTimer: boolean;
  finish: boolean;
}

/** 初始态：准入成立 armed（待首次显示开计），否则 idle（永不计）。 */
export function initialDoneCountdownState(enabled: boolean): DoneCountdownState {
  return { phase: enabled ? 'armed' : 'idle', seconds: 0 };
}

/** S05 发送批次倒计时准入：仅全成终态（部分成功/全败/进行中保留斟酌时间不计）。 */
export function batchCountdownEnabled(outcome: SendBatchOutcomeKind | null): boolean {
  return outcome === SendBatchOutcomeKind.ALL_SUCCEEDED;
}

/** S05 arming 决策结果：armed 旗标＋次态＋是否立即派 shown 开计。 */
export interface BatchArmingDecision {
  armed: boolean;
  state: DoneCountdownState;
  dispatchShown: boolean;
}

/**
 * S05 arming seam 决策（纯函数）：BatchPage 是已在屏页面经快照更新到达终态，
 * 无新 ON_SHOWN——终态全成转移重置 armed 初始态；当前可见立即派 shown 开计，
 * 不可见留 armed 候 ON_SHOWN（胶囊/实况窗重入入场即终态同覆盖）；已 armed
 * 幂等（快照刷新不重复 arming）；非全成保持现态。
 */
export function armBatchCountdown(alreadyArmed: boolean, outcome: SendBatchOutcomeKind | null,
  pageShown: boolean, current: DoneCountdownState): BatchArmingDecision {
  if (!batchCountdownEnabled(outcome) || alreadyArmed) {
    const keep: BatchArmingDecision = { armed: alreadyArmed, state: current, dispatchShown: false };
    return keep;
  }
  const armed: BatchArmingDecision = {
    armed: true,
    state: initialDoneCountdownState(true),
    dispatchShown: pageShown
  };
  return armed;
}

/**
 * 状态机转移（纯函数）：armed 对 hidden 免疫（转场/未显示不取消）、首次
 * shown 开计；counting 态 hidden/touch/overlay 取消、tick 递减、归零 finish；
 * cancelled 终态无恢复边；idle 恒惰性。
 */
export function reduceDoneCountdown(state: DoneCountdownState,
  event: DoneCountdownEvent): DoneCountdownDecision {
  const keep: DoneCountdownDecision =
    { state: state, startTimer: false, stopTimer: false, finish: false };
  if (state.phase === 'idle' || state.phase === 'cancelled') {
    return keep;
  }
  if (state.phase === 'armed') {
    if (event === 'shown') {
      return { state: { phase: 'counting', seconds: DONE_COUNTDOWN_SECONDS },
        startTimer: true, stopTimer: false, finish: false };
    }
    if (event === 'touch' || event === 'overlay') {
      return { state: { phase: 'cancelled', seconds: 0 },
        startTimer: false, stopTimer: true, finish: false };
    }
    return keep; // hidden/tick：未显示/未开计，免疫
  }
  // counting
  if (event === 'tick') {
    const next: number = nextDoneCountdownSeconds(state.seconds);
    if (next === 0) {
      return { state: { phase: 'cancelled', seconds: 0 },
        startTimer: false, stopTimer: true, finish: true };
    }
    return { state: { phase: 'counting', seconds: next },
      startTimer: false, stopTimer: false, finish: false };
  }
  if (event === 'hidden' || event === 'touch' || event === 'overlay') {
    return { state: { phase: 'cancelled', seconds: 0 },
      startTimer: false, stopTimer: true, finish: false };
  }
  return keep; // shown：防御 no-op
}