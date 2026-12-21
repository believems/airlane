import { describe, it, expect } from '@ohos/hypium';
import { TransferMachine, TransferSessionState, TransferFileState, TransferEventKind,
  PROGRESS_THROTTLE_MS } from '../main/ets/core/session/TransferMachine';

interface RecordedEvent {
  kind: TransferEventKind;
  sequence: number;
  payload: string;
}

class FakeClock {
  nowMs: number = 0;
}

/**
 * 断言助手：执行必抛错的动作，返回抛出的错误消息（未抛错返回空串）。
 */
function expectThrow(action: () => void): string {
  try {
    action();
  } catch (err) {
    return (err as Error).message;
  }
  return '';
}

/**
 * 造一台已进入 transferring 态、登记单文件的机器（主线：addFile → queued →
 * preparing → transferring），事件与时钟全注入。
 */
function makeTransferringMachine(events: RecordedEvent[], clock: FakeClock): TransferMachine {
  const machine: TransferMachine = new TransferMachine('session-1',
    (kind: TransferEventKind, sequence: number, payload: string): void => {
      events.push({ kind: kind, sequence: sequence, payload: payload });
    }, (): number => clock.nowMs);
  machine.addFile('f1', 'a.txt');
  machine.transition(TransferSessionState.QUEUED);
  machine.transition(TransferSessionState.PREPARING);
  machine.transition(TransferSessionState.TRANSFERRING);
  return machine;
}

function countProgressEvents(events: RecordedEvent[]): number {
  let count: number = 0;
  for (const event of events) {
    if (event.kind === TransferEventKind.TRANSFER_PROGRESS) {
      count += 1;
    }
  }
  return count;
}

/**
 * TransferMachine 单测：三不变量（①终态必经收尾入口 / ②进度单调不回退 /
 * ③终态后写入被拒）+ 100ms 节流（注入假时钟精确控时）+ 序号单调 + 9 态主线。
 */
export default function transferMachineTest() {
  describe('TransferMachineTest', () => {
    it('invariant1_transitionToTerminalRejected', 0, () => {
      // 不变量①：普通 transition() 进任一终态被拒，四个终态逐一验证
      const events: RecordedEvent[] = [];
      const machine: TransferMachine = makeTransferringMachine(events, new FakeClock());
      const terminals: TransferSessionState[] = [
        TransferSessionState.COMPLETED,
        TransferSessionState.FAILED,
        TransferSessionState.CANCELLED,
        TransferSessionState.DECLINED
      ];
      for (const terminal of terminals) {
        const message: string = expectThrow((): void => {
          machine.transition(terminal);
        });
        expect(message).assertContain('不变量①');
        expect(message).assertContain(terminal);
      }
      // 拒绝后状态机仍在 transferring，未被半途改写
      expect(machine.sessionState()).assertEqual(TransferSessionState.TRANSFERRING);
    });

    it('invariant1_finishEntriesReachTerminal', 0, () => {
      // 不变量①补正面：四个收尾入口均能合法抵达终态
      const declinedEvents: RecordedEvent[] = [];
      const declined: TransferMachine = makeTransferringMachine(declinedEvents, new FakeClock());
      // finishDeclined 仅自 awaiting_acceptance，另造新机验证
      const awaitingEvents: RecordedEvent[] = [];
      const awaiting: TransferMachine = new TransferMachine('session-2',
        (kind: TransferEventKind, sequence: number, payload: string): void => {
          awaitingEvents.push({ kind: kind, sequence: sequence, payload: payload });
        }, null);
      awaiting.finishDeclined('declined');
      expect(awaiting.sessionState()).assertEqual(TransferSessionState.DECLINED);

      declined.finishFailed('io-error');
      expect(declined.sessionState()).assertEqual(TransferSessionState.FAILED);

      const cancelledEvents: RecordedEvent[] = [];
      const cancelled: TransferMachine = makeTransferringMachine(cancelledEvents, new FakeClock());
      cancelled.finishCancelled();
      expect(cancelled.sessionState()).assertEqual(TransferSessionState.CANCELLED);

      const completedEvents: RecordedEvent[] = [];
      const completed: TransferMachine = makeTransferringMachine(completedEvents, new FakeClock());
      completed.finishCompleted();
      expect(completed.sessionState()).assertEqual(TransferSessionState.COMPLETED);
    });

    it('invariant2_fileProgressClampedNotRegressed', 0, () => {
      // 不变量②文件级：进度回退被 max clamp，新值小于旧值保留旧值
      const events: RecordedEvent[] = [];
      const clock: FakeClock = new FakeClock();
      const machine: TransferMachine = makeTransferringMachine(events, clock);
      machine.setFileProgress('f1', 50);
      expect(machine.fileProgress('f1')).assertEqual(50);
      const progressCountBefore: number = countProgressEvents(events);
      clock.nowMs = PROGRESS_THROTTLE_MS;
      machine.setFileProgress('f1', 30);
      // 回退值被拒收：进度保留 50，且不产生新进度事件（无新信息可报）
      expect(machine.fileProgress('f1')).assertEqual(50);
      expect(countProgressEvents(events)).assertEqual(progressCountBefore);
      // 越界输入同样夹取：>100 取 100、<0 取 0
      machine.setFileProgress('f1', 999);
      expect(machine.fileProgress('f1')).assertEqual(100);
      const freshEvents: RecordedEvent[] = [];
      const fresh: TransferMachine = makeTransferringMachine(freshEvents, new FakeClock());
      fresh.setFileProgress('f1', -5);
      expect(fresh.fileProgress('f1')).assertEqual(0);
    });

    it('invariant2_sessionProgressClampedWhenFileAdded', 0, () => {
      // 不变量②会话级：中途新增 0 进度文件拉低均值时，会话进度保留旧值不回退
      const events: RecordedEvent[] = [];
      const clock: FakeClock = new FakeClock();
      const machine: TransferMachine = makeTransferringMachine(events, clock);
      machine.setFileProgress('f1', 50);
      expect(machine.sessionProgress()).assertEqual(50);
      machine.addFile('f2', 'b.txt');
      // 均值本应为 (50+0)/2=25，max clamp 后保留 50
      expect(machine.sessionProgress()).assertEqual(50);
      machine.setFileProgress('f2', 50);
      // f1=50、f2=50 → 均值 50，会话进度维持 50
      expect(machine.sessionProgress()).assertEqual(50);
      machine.finishCompleted();
      // 收尾后全员 100，会话进度满格
      expect(machine.sessionProgress()).assertEqual(100);
    });

    it('invariant3_writesRejectedAfterTerminal', 0, () => {
      // 不变量③：终态后一切写入被拒——进度/取消/文件登记/迁移逐一验证
      const events: RecordedEvent[] = [];
      const machine: TransferMachine = makeTransferringMachine(events, new FakeClock());
      machine.finishCompleted();
      const sequenceAfterFinish: number = machine.lastSequence();

      const progressMessage: string = expectThrow((): void => {
        machine.setFileProgress('f1', 80);
      });
      expect(progressMessage).assertContain('不变量③');

      const cancelMessage: string = expectThrow((): void => {
        machine.cancel();
      });
      expect(cancelMessage).assertContain('不变量③');

      const addFileMessage: string = expectThrow((): void => {
        machine.addFile('f2', 'b.txt');
      });
      expect(addFileMessage).assertContain('不变量③');

      const transitionMessage: string = expectThrow((): void => {
        machine.transition(TransferSessionState.PAUSED);
      });
      expect(transitionMessage).assertContain('不变量③');

      const finishAgainMessage: string = expectThrow((): void => {
        machine.finishFailed('again');
      });
      expect(finishAgainMessage).assertContain('不变量③');

      // 全部被拒：不产生任何新事件，序号冻结
      expect(machine.lastSequence()).assertEqual(sequenceAfterFinish);
    });

    it('throttle_100ms_window_and_full_immediate', 0, () => {
      // 节流语义（注入假时钟）：首次必发；窗口未满静默；
      // 恰满 100ms 发；传满 100% 立即发不节流
      const events: RecordedEvent[] = [];
      const clock: FakeClock = new FakeClock();
      const machine: TransferMachine = makeTransferringMachine(events, clock);

      clock.nowMs = 0;
      machine.setFileProgress('f1', 10);
      expect(countProgressEvents(events)).assertEqual(1);

      clock.nowMs = 50;
      machine.setFileProgress('f1', 20);
      expect(countProgressEvents(events)).assertEqual(1);

      clock.nowMs = 99;
      machine.setFileProgress('f1', 30);
      expect(countProgressEvents(events)).assertEqual(1);

      clock.nowMs = 100;
      machine.setFileProgress('f1', 40);
      expect(countProgressEvents(events)).assertEqual(2);

      clock.nowMs = 105;
      machine.setFileProgress('f1', 99);
      expect(countProgressEvents(events)).assertEqual(2);

      clock.nowMs = 106;
      machine.setFileProgress('f1', 100);
      expect(countProgressEvents(events)).assertEqual(3);
      // 满值事件内容核验：文件 100、会话 100
      const lastEvent: RecordedEvent = events[events.length - 1];
      expect(lastEvent.kind).assertEqual(TransferEventKind.TRANSFER_PROGRESS);
      expect(lastEvent.payload).assertContain('progress:f1:100:100');
    });

    it('throttle_stateStillUpdatesWhenEventSwallowed', 0, () => {
      // 节流只吞事件不吞状态：被吞的 20 在下个窗口的事件里以累积值 30 出现
      const events: RecordedEvent[] = [];
      const clock: FakeClock = new FakeClock();
      const machine: TransferMachine = makeTransferringMachine(events, clock);
      clock.nowMs = 0;
      machine.setFileProgress('f1', 10);
      clock.nowMs = 50;
      machine.setFileProgress('f1', 20);
      expect(machine.fileProgress('f1')).assertEqual(20);
      clock.nowMs = 100;
      machine.setFileProgress('f1', 30);
      expect(countProgressEvents(events)).assertEqual(2);
      const lastEvent: RecordedEvent = events[events.length - 1];
      expect(lastEvent.payload).assertContain('progress:f1:30:30');
    });

    it('sequence_strictlyMonotonicAcrossKinds', 0, () => {
      // 序号单调：混流事件（changed+progress）序号严格递增且无空洞
      const events: RecordedEvent[] = [];
      const clock: FakeClock = new FakeClock();
      const machine: TransferMachine = makeTransferringMachine(events, clock);
      clock.nowMs = 0;
      machine.setFileProgress('f1', 10);
      clock.nowMs = 100;
      machine.setFileProgress('f1', 40);
      clock.nowMs = 200;
      machine.setFileProgress('f1', 100);
      machine.completeFile('f1');
      machine.finishCompleted();
      expect(events.length).assertLarger(0);
      for (let i = 1; i < events.length; i++) {
        expect(events[i].sequence).assertLarger(events[i - 1].sequence);
      }
      for (let i = 0; i < events.length; i++) {
        expect(events[i].sequence).assertEqual(i + 1);
      }
      expect(machine.lastSequence()).assertEqual(events.length);
    });

    it('lifecycle_fullWalkWithPauseResume', 0, () => {
      // 9 态主线走查：awaiting→queued→preparing→transferring→paused→transferring→completed
      const events: RecordedEvent[] = [];
      const clock: FakeClock = new FakeClock();
      const machine: TransferMachine = makeTransferringMachine(events, clock);
      expect(machine.sessionState()).assertEqual(TransferSessionState.TRANSFERRING);
      machine.transition(TransferSessionState.PAUSED);
      expect(machine.sessionState()).assertEqual(TransferSessionState.PAUSED);
      // paused 为保留态：无进度写入
      const pausedMessage: string = expectThrow((): void => {
        machine.setFileProgress('f1', 50);
      });
      expect(pausedMessage).assertContain('transferring');
      machine.transition(TransferSessionState.TRANSFERRING);
      expect(machine.sessionState()).assertEqual(TransferSessionState.TRANSFERRING);
      machine.finishCompleted();
      expect(machine.sessionState()).assertEqual(TransferSessionState.COMPLETED);
    });

    it('transition_illegalEdgesRejected', 0, () => {
      // 非法迁移边：跨段跳迁/自迁移/终态出边全拒
      const events: RecordedEvent[] = [];
      const machine: TransferMachine = new TransferMachine('session-3',
        (kind: TransferEventKind, sequence: number, payload: string): void => {
          events.push({ kind: kind, sequence: sequence, payload: payload });
        }, null);
      expect(machine.sessionState()).assertEqual(TransferSessionState.AWAITING_ACCEPTANCE);
      const skipMessage: string = expectThrow((): void => {
        machine.transition(TransferSessionState.TRANSFERRING);
      });
      expect(skipMessage).assertContain('非法迁移');
      machine.transition(TransferSessionState.QUEUED);
      const selfMessage: string = expectThrow((): void => {
        machine.transition(TransferSessionState.QUEUED);
      });
      expect(selfMessage).assertContain('非法自迁移');
      machine.transition(TransferSessionState.PREPARING);
      const backMessage: string = expectThrow((): void => {
        machine.transition(TransferSessionState.QUEUED);
      });
      expect(backMessage).assertContain('非法迁移');
    });

    it('progressRequiresTransferringState', 0, () => {
      // 进度写入仅在 transferring 态：preparing 期拒收
      const events: RecordedEvent[] = [];
      const machine: TransferMachine = new TransferMachine('session-4',
        (kind: TransferEventKind, sequence: number, payload: string): void => {
          events.push({ kind: kind, sequence: sequence, payload: payload });
        }, null);
      machine.addFile('f1', 'a.txt');
      machine.transition(TransferSessionState.QUEUED);
      machine.transition(TransferSessionState.PREPARING);
      const message: string = expectThrow((): void => {
        machine.setFileProgress('f1', 10);
      });
      expect(message).assertContain('transferring');
    });

    it('settle_completedFileRetainedOnCancel', 0, () => {
      // 会话终态收尾逐文件归位：已完成文件保留 completed，未完成文件归 cancelled
      const events: RecordedEvent[] = [];
      const clock: FakeClock = new FakeClock();
      const machine: TransferMachine = makeTransferringMachine(events, clock);
      machine.addFile('f2', 'b.txt');
      clock.nowMs = 0;
      machine.setFileProgress('f1', 100);
      machine.completeFile('f1');
      expect(machine.fileState('f1')).assertEqual(TransferFileState.COMPLETED);
      machine.cancel();
      expect(machine.sessionState()).assertEqual(TransferSessionState.CANCELLED);
      expect(machine.fileState('f1')).assertEqual(TransferFileState.COMPLETED);
      expect(machine.fileState('f2')).assertEqual(TransferFileState.CANCELLED);
    });

    it('settle_remainingFilesToCompletedAtFinish', 0, () => {
      // finishCompleted 归位：未终态文件逐个补满 completed+100%（满值立即发不节流）
      const events: RecordedEvent[] = [];
      const clock: FakeClock = new FakeClock();
      const machine: TransferMachine = makeTransferringMachine(events, clock);
      machine.addFile('f2', 'b.txt');
      clock.nowMs = 0;
      machine.setFileProgress('f1', 40);
      const progressCountBefore: number = countProgressEvents(events);
      machine.finishCompleted();
      expect(machine.fileState('f1')).assertEqual(TransferFileState.COMPLETED);
      expect(machine.fileState('f2')).assertEqual(TransferFileState.COMPLETED);
      expect(machine.fileProgress('f1')).assertEqual(100);
      expect(machine.fileProgress('f2')).assertEqual(100);
      expect(machine.sessionProgress()).assertEqual(100);
      // f1、f2 各补一条满值进度事件（立即发，不受节流窗约束）
      expect(countProgressEvents(events)).assertEqual(progressCountBefore + 2);
    });

    it('settle_failedFilesAndEventPayload', 0, () => {
      // finishFailed：未终态文件归 failed，会话事件尾携带原因
      const events: RecordedEvent[] = [];
      const machine: TransferMachine = makeTransferringMachine(events, new FakeClock());
      machine.finishFailed('disk-full');
      expect(machine.sessionState()).assertEqual(TransferSessionState.FAILED);
      expect(machine.fileState('f1')).assertEqual(TransferFileState.FAILED);
      const lastEvent: RecordedEvent = events[events.length - 1];
      expect(lastEvent.payload).assertContain('session:failed:disk-full');
    });

    it('decline_onlyFromAwaitingAcceptance', 0, () => {
      // finishDeclined 仅自 awaiting_acceptance：已接受后拒绝被拒
      const events: RecordedEvent[] = [];
      const machine: TransferMachine = makeTransferringMachine(events, new FakeClock());
      const message: string = expectThrow((): void => {
        machine.finishDeclined('declined');
      });
      expect(message).assertContain('awaiting_acceptance');
    });

    it('finishDeclined_withReason', 0, () => {
      // 决策超时路径：awaiting_acceptance 态 finishDeclined('decision_timeout')
      // → DECLINED，原因入事件尾，未终态文件归位 cancelled
      const events: RecordedEvent[] = [];
      const clock: FakeClock = new FakeClock();
      const machine: TransferMachine = new TransferMachine('session-5',
        (kind: TransferEventKind, sequence: number, payload: string): void => {
          events.push({ kind: kind, sequence: sequence, payload: payload });
        }, (): number => clock.nowMs);
      machine.addFile('f1', 'a.txt');
      machine.finishDeclined('decision_timeout');
      expect(machine.sessionState()).assertEqual(TransferSessionState.DECLINED);
      expect(machine.fileState('f1')).assertEqual(TransferFileState.CANCELLED);
      const lastEvent: RecordedEvent = events[events.length - 1];
      expect(lastEvent.payload).assertContain('session:declined:decision_timeout');
    });

    it('finishDeclined_terminalRejected', 0, () => {
      // 不变量③：终态后再调 finishDeclined 被拒，序号冻结
      const events: RecordedEvent[] = [];
      const machine: TransferMachine = new TransferMachine('session-6',
        (kind: TransferEventKind, sequence: number, payload: string): void => {
          events.push({ kind: kind, sequence: sequence, payload: payload });
        }, null);
      machine.finishDeclined('declined');
      const sequenceAfterFinish: number = machine.lastSequence();
      const message: string = expectThrow((): void => {
        machine.finishDeclined('again');
      });
      expect(message).assertContain('不变量③');
      expect(machine.lastSequence()).assertEqual(sequenceAfterFinish);
    });

    it('enteredAwaitingAtMs_reflectsConstruction', 0, () => {
      // 机器构造即入 awaiting_acceptance：时间戳=构造时刻注入时钟值，
      // 不随后续迁移改变（超时判定以该时刻起算）
      const events: RecordedEvent[] = [];
      const clock: FakeClock = new FakeClock();
      clock.nowMs = 12345;
      const machine: TransferMachine = new TransferMachine('session-7',
        (kind: TransferEventKind, sequence: number, payload: string): void => {
          events.push({ kind: kind, sequence: sequence, payload: payload });
        }, (): number => clock.nowMs);
      expect(machine.enteredAwaitingAtMs()).assertEqual(12345);
      clock.nowMs = 99999;
      machine.transition(TransferSessionState.QUEUED);
      expect(machine.enteredAwaitingAtMs()).assertEqual(12345);
    });
  });
}
