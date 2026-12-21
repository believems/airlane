import { describe, it, expect } from '@ohos/hypium';
import { PocTransferMachine, PocTransferSessionState, PocTransferFileState, PocTransferEventKind,
  POC_PROGRESS_THROTTLE_MS } from '../main/ets/poc/transfer/PocTransferMachine';

interface PocRecordedEvent {
  kind: PocTransferEventKind;
  sequence: number;
  payload: string;
}

class PocFakeClock {
  nowMs: number = 0;
}

/**
 * 断言助手：执行必抛错的动作，返回抛出的错误消息（未抛错返回空串）。
 */
function pocExpectThrow(action: () => void): string {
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
function makeTransferringMachine(events: PocRecordedEvent[], clock: PocFakeClock): PocTransferMachine {
  const machine: PocTransferMachine = new PocTransferMachine('session-1',
    (kind: PocTransferEventKind, sequence: number, payload: string): void => {
      events.push({ kind: kind, sequence: sequence, payload: payload });
    }, (): number => clock.nowMs);
  machine.addFile('f1', 'a.txt');
  machine.transition(PocTransferSessionState.QUEUED);
  machine.transition(PocTransferSessionState.PREPARING);
  machine.transition(PocTransferSessionState.TRANSFERRING);
  return machine;
}

function countProgressEvents(events: PocRecordedEvent[]): number {
  let count: number = 0;
  for (const event of events) {
    if (event.kind === PocTransferEventKind.TRANSFER_PROGRESS) {
      count += 1;
    }
  }
  return count;
}

/**
 * PocTransferMachine 单测：三不变量（①终态必经收尾入口 / ②进度单调不回退 /
 * ③终态后写入被拒）+ 100ms 节流（注入假时钟精确控时）+ 序号单调 + 9 态主线。
 * 单测运行需设备侧，本文件保证编译过+断言全写，运行后置。
 */
export default function pocTransferMachineTest() {
  describe('PocTransferMachineTest', () => {
    it('invariant1_transitionToTerminalRejected', 0, () => {
      // 不变量①：普通 transition() 进任一终态被拒，四个终态逐一验证
      const events: PocRecordedEvent[] = [];
      const machine: PocTransferMachine = makeTransferringMachine(events, new PocFakeClock());
      const terminals: PocTransferSessionState[] = [
        PocTransferSessionState.COMPLETED,
        PocTransferSessionState.FAILED,
        PocTransferSessionState.CANCELLED,
        PocTransferSessionState.DECLINED
      ];
      for (const terminal of terminals) {
        const message: string = pocExpectThrow((): void => {
          machine.transition(terminal);
        });
        expect(message).assertContain('不变量①');
        expect(message).assertContain(terminal);
      }
      // 拒绝后状态机仍在 transferring，未被半途改写
      expect(machine.sessionState()).assertEqual(PocTransferSessionState.TRANSFERRING);
    });

    it('invariant1_finishEntriesReachTerminal', 0, () => {
      // 不变量①补正面：四个收尾入口均能合法抵达终态
      const declinedEvents: PocRecordedEvent[] = [];
      const declined: PocTransferMachine = makeTransferringMachine(declinedEvents, new PocFakeClock());
      // finishDeclined 仅自 awaiting_acceptance，另造新机验证
      const awaitingEvents: PocRecordedEvent[] = [];
      const awaiting: PocTransferMachine = new PocTransferMachine('session-2',
        (kind: PocTransferEventKind, sequence: number, payload: string): void => {
          awaitingEvents.push({ kind: kind, sequence: sequence, payload: payload });
        }, null);
      awaiting.finishDeclined();
      expect(awaiting.sessionState()).assertEqual(PocTransferSessionState.DECLINED);

      declined.finishFailed('io-error');
      expect(declined.sessionState()).assertEqual(PocTransferSessionState.FAILED);

      const cancelledEvents: PocRecordedEvent[] = [];
      const cancelled: PocTransferMachine = makeTransferringMachine(cancelledEvents, new PocFakeClock());
      cancelled.finishCancelled();
      expect(cancelled.sessionState()).assertEqual(PocTransferSessionState.CANCELLED);

      const completedEvents: PocRecordedEvent[] = [];
      const completed: PocTransferMachine = makeTransferringMachine(completedEvents, new PocFakeClock());
      completed.finishCompleted();
      expect(completed.sessionState()).assertEqual(PocTransferSessionState.COMPLETED);
    });

    it('invariant2_fileProgressClampedNotRegressed', 0, () => {
      // 不变量②文件级：进度回退被 max clamp，新值小于旧值保留旧值
      const events: PocRecordedEvent[] = [];
      const clock: PocFakeClock = new PocFakeClock();
      const machine: PocTransferMachine = makeTransferringMachine(events, clock);
      machine.setFileProgress('f1', 50);
      expect(machine.fileProgress('f1')).assertEqual(50);
      const progressCountBefore: number = countProgressEvents(events);
      clock.nowMs = POC_PROGRESS_THROTTLE_MS;
      machine.setFileProgress('f1', 30);
      // 回退值被拒收：进度保留 50，且不产生新进度事件（无新信息可报）
      expect(machine.fileProgress('f1')).assertEqual(50);
      expect(countProgressEvents(events)).assertEqual(progressCountBefore);
      // 越界输入同样夹取：>100 取 100、<0 取 0
      machine.setFileProgress('f1', 999);
      expect(machine.fileProgress('f1')).assertEqual(100);
      const freshEvents: PocRecordedEvent[] = [];
      const fresh: PocTransferMachine = makeTransferringMachine(freshEvents, new PocFakeClock());
      fresh.setFileProgress('f1', -5);
      expect(fresh.fileProgress('f1')).assertEqual(0);
    });

    it('invariant2_sessionProgressClampedWhenFileAdded', 0, () => {
      // 不变量②会话级：中途新增 0 进度文件拉低均值时，会话进度保留旧值不回退
      const events: PocRecordedEvent[] = [];
      const clock: PocFakeClock = new PocFakeClock();
      const machine: PocTransferMachine = makeTransferringMachine(events, clock);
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
      const events: PocRecordedEvent[] = [];
      const machine: PocTransferMachine = makeTransferringMachine(events, new PocFakeClock());
      machine.finishCompleted();
      const sequenceAfterFinish: number = machine.lastSequence();

      const progressMessage: string = pocExpectThrow((): void => {
        machine.setFileProgress('f1', 80);
      });
      expect(progressMessage).assertContain('不变量③');

      const cancelMessage: string = pocExpectThrow((): void => {
        machine.cancel();
      });
      expect(cancelMessage).assertContain('不变量③');

      const addFileMessage: string = pocExpectThrow((): void => {
        machine.addFile('f2', 'b.txt');
      });
      expect(addFileMessage).assertContain('不变量③');

      const transitionMessage: string = pocExpectThrow((): void => {
        machine.transition(PocTransferSessionState.PAUSED);
      });
      expect(transitionMessage).assertContain('不变量③');

      const finishAgainMessage: string = pocExpectThrow((): void => {
        machine.finishFailed('again');
      });
      expect(finishAgainMessage).assertContain('不变量③');

      // 全部被拒：不产生任何新事件，序号冻结
      expect(machine.lastSequence()).assertEqual(sequenceAfterFinish);
    });

    it('throttle_100ms_window_and_full_immediate', 0, () => {
      // 节流语义（注入假时钟）：首次必发；窗口未满静默；
      // 恰满 100ms 发；传满 100% 立即发不节流
      const events: PocRecordedEvent[] = [];
      const clock: PocFakeClock = new PocFakeClock();
      const machine: PocTransferMachine = makeTransferringMachine(events, clock);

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
      const lastEvent: PocRecordedEvent = events[events.length - 1];
      expect(lastEvent.kind).assertEqual(PocTransferEventKind.TRANSFER_PROGRESS);
      expect(lastEvent.payload).assertContain('progress:f1:100:100');
    });

    it('throttle_stateStillUpdatesWhenEventSwallowed', 0, () => {
      // 节流只吞事件不吞状态：被吞的 20 在下个窗口的事件里以累积值 30 出现
      const events: PocRecordedEvent[] = [];
      const clock: PocFakeClock = new PocFakeClock();
      const machine: PocTransferMachine = makeTransferringMachine(events, clock);
      clock.nowMs = 0;
      machine.setFileProgress('f1', 10);
      clock.nowMs = 50;
      machine.setFileProgress('f1', 20);
      expect(machine.fileProgress('f1')).assertEqual(20);
      clock.nowMs = 100;
      machine.setFileProgress('f1', 30);
      expect(countProgressEvents(events)).assertEqual(2);
      const lastEvent: PocRecordedEvent = events[events.length - 1];
      expect(lastEvent.payload).assertContain('progress:f1:30:30');
    });

    it('sequence_strictlyMonotonicAcrossKinds', 0, () => {
      // 序号单调：混流事件（changed+progress）序号严格递增且无空洞
      const events: PocRecordedEvent[] = [];
      const clock: PocFakeClock = new PocFakeClock();
      const machine: PocTransferMachine = makeTransferringMachine(events, clock);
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
      const events: PocRecordedEvent[] = [];
      const clock: PocFakeClock = new PocFakeClock();
      const machine: PocTransferMachine = makeTransferringMachine(events, clock);
      expect(machine.sessionState()).assertEqual(PocTransferSessionState.TRANSFERRING);
      machine.transition(PocTransferSessionState.PAUSED);
      expect(machine.sessionState()).assertEqual(PocTransferSessionState.PAUSED);
      // paused 为保留态：无进度写入
      const pausedMessage: string = pocExpectThrow((): void => {
        machine.setFileProgress('f1', 50);
      });
      expect(pausedMessage).assertContain('transferring');
      machine.transition(PocTransferSessionState.TRANSFERRING);
      expect(machine.sessionState()).assertEqual(PocTransferSessionState.TRANSFERRING);
      machine.finishCompleted();
      expect(machine.sessionState()).assertEqual(PocTransferSessionState.COMPLETED);
    });

    it('transition_illegalEdgesRejected', 0, () => {
      // 非法迁移边：跨段跳迁/自迁移/终态出边全拒
      const events: PocRecordedEvent[] = [];
      const machine: PocTransferMachine = new PocTransferMachine('session-3',
        (kind: PocTransferEventKind, sequence: number, payload: string): void => {
          events.push({ kind: kind, sequence: sequence, payload: payload });
        }, null);
      expect(machine.sessionState()).assertEqual(PocTransferSessionState.AWAITING_ACCEPTANCE);
      const skipMessage: string = pocExpectThrow((): void => {
        machine.transition(PocTransferSessionState.TRANSFERRING);
      });
      expect(skipMessage).assertContain('非法迁移');
      machine.transition(PocTransferSessionState.QUEUED);
      const selfMessage: string = pocExpectThrow((): void => {
        machine.transition(PocTransferSessionState.QUEUED);
      });
      expect(selfMessage).assertContain('非法自迁移');
      machine.transition(PocTransferSessionState.PREPARING);
      const backMessage: string = pocExpectThrow((): void => {
        machine.transition(PocTransferSessionState.QUEUED);
      });
      expect(backMessage).assertContain('非法迁移');
    });

    it('progressRequiresTransferringState', 0, () => {
      // 进度写入仅在 transferring 态：preparing 期拒收
      const events: PocRecordedEvent[] = [];
      const machine: PocTransferMachine = new PocTransferMachine('session-4',
        (kind: PocTransferEventKind, sequence: number, payload: string): void => {
          events.push({ kind: kind, sequence: sequence, payload: payload });
        }, null);
      machine.addFile('f1', 'a.txt');
      machine.transition(PocTransferSessionState.QUEUED);
      machine.transition(PocTransferSessionState.PREPARING);
      const message: string = pocExpectThrow((): void => {
        machine.setFileProgress('f1', 10);
      });
      expect(message).assertContain('transferring');
    });

    it('settle_completedFileRetainedOnCancel', 0, () => {
      // 会话终态收尾逐文件归位：已完成文件保留 completed，未完成文件归 cancelled
      const events: PocRecordedEvent[] = [];
      const clock: PocFakeClock = new PocFakeClock();
      const machine: PocTransferMachine = makeTransferringMachine(events, clock);
      machine.addFile('f2', 'b.txt');
      clock.nowMs = 0;
      machine.setFileProgress('f1', 100);
      machine.completeFile('f1');
      expect(machine.fileState('f1')).assertEqual(PocTransferFileState.COMPLETED);
      machine.cancel();
      expect(machine.sessionState()).assertEqual(PocTransferSessionState.CANCELLED);
      expect(machine.fileState('f1')).assertEqual(PocTransferFileState.COMPLETED);
      expect(machine.fileState('f2')).assertEqual(PocTransferFileState.CANCELLED);
    });

    it('settle_remainingFilesToCompletedAtFinish', 0, () => {
      // finishCompleted 归位：未终态文件逐个补满 completed+100%（满值立即发不节流）
      const events: PocRecordedEvent[] = [];
      const clock: PocFakeClock = new PocFakeClock();
      const machine: PocTransferMachine = makeTransferringMachine(events, clock);
      machine.addFile('f2', 'b.txt');
      clock.nowMs = 0;
      machine.setFileProgress('f1', 40);
      const progressCountBefore: number = countProgressEvents(events);
      machine.finishCompleted();
      expect(machine.fileState('f1')).assertEqual(PocTransferFileState.COMPLETED);
      expect(machine.fileState('f2')).assertEqual(PocTransferFileState.COMPLETED);
      expect(machine.fileProgress('f1')).assertEqual(100);
      expect(machine.fileProgress('f2')).assertEqual(100);
      expect(machine.sessionProgress()).assertEqual(100);
      // f1、f2 各补一条满值进度事件（立即发，不受节流窗约束）
      expect(countProgressEvents(events)).assertEqual(progressCountBefore + 2);
    });

    it('settle_failedFilesAndEventPayload', 0, () => {
      // finishFailed：未终态文件归 failed，会话事件尾携带原因
      const events: PocRecordedEvent[] = [];
      const machine: PocTransferMachine = makeTransferringMachine(events, new PocFakeClock());
      machine.finishFailed('disk-full');
      expect(machine.sessionState()).assertEqual(PocTransferSessionState.FAILED);
      expect(machine.fileState('f1')).assertEqual(PocTransferFileState.FAILED);
      const lastEvent: PocRecordedEvent = events[events.length - 1];
      expect(lastEvent.payload).assertContain('session:failed:disk-full');
    });

    it('decline_onlyFromAwaitingAcceptance', 0, () => {
      // finishDeclined 仅自 awaiting_acceptance：已接受后拒绝被拒
      const events: PocRecordedEvent[] = [];
      const machine: PocTransferMachine = makeTransferringMachine(events, new PocFakeClock());
      const message: string = pocExpectThrow((): void => {
        machine.finishDeclined();
      });
      expect(message).assertContain('awaiting_acceptance');
    });
  });
}
