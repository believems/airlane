import { describe, it, expect } from '@ohos/hypium';
import { CancelOutcome, OutboundExecutor, OutboundQueue, OutboundResult, OutboundSessionKind,
  OutboundSpec, OUTBOUND_SESSION_LIMIT, SendBatchOutcomeKind, SendBatchSummaryInput,
  summarizeBatch } from '../main/ets/core/transfer/OutboundQueue';
import { FileMetadata, makeFileMetadata } from '../main/ets/core/transfer/ProtocolMessages';
import { PinPromptPolicy } from '../main/ets/core/session/RetrySpec';
import { TransferEventKind } from '../main/ets/core/session/TransferMachine';

interface PendingStart {
  sessionId: string;
  spec: OutboundSpec;
  resolve: (result: OutboundResult) => void;
  settled: boolean;
}

/**
 * 受控 fake executor：start 返回挂起 Promise（测试手动 resolve 驱动完成），
 * cancelInFlight 记录调用——queued 取消零远端报文的 host 等价锚。
 */
class ControlledExecutor implements OutboundExecutor {
  starts: PendingStart[] = [];
  cancelCalls: string[] = [];

  start(spec: OutboundSpec, sessionId: string): Promise<OutboundResult> {
    return new Promise<OutboundResult>((resolve: (result: OutboundResult) => void): void => {
      const pending: PendingStart = {
        sessionId: sessionId,
        spec: spec,
        resolve: resolve,
        settled: false
      };
      this.starts.push(pending);
    });
  }

  async cancelInFlight(sessionId: string): Promise<void> {
    this.cancelCalls.push(sessionId);
  }

  settle(index: number, success: boolean, failureCode: string): void {
    const pending: PendingStart = this.starts[index];
    pending.settled = true;
    const result: OutboundResult = {
      sessionId: pending.sessionId,
      success: success,
      failureCode: failureCode
    };
    pending.resolve(result);
  }

  startCalledFor(sessionId: string): boolean {
    for (const pending of this.starts) {
      if (pending.sessionId === sessionId) {
        return true;
      }
    }
    return false;
  }
}

function specFor(fingerprint: string): OutboundSpec {
  const file: FileMetadata = makeFileMetadata('f1', 'demo.txt', 10, 'file', null, null);
  const spec: OutboundSpec = {
    targetFingerprint: fingerprint,
    targetAlias: `alias-${fingerprint}`,
    targetAddress: '192.168.1.10',
    targetPort: 53317,
    files: [file],
    pinPromptPolicy: PinPromptPolicy.FAIL_FAST
  };
  return spec;
}

/** 让出微任务队列：settle 的 .then 回调与 pump 推进落定。 */
async function flush(): Promise<void> {
  await Promise.resolve();
  await Promise.resolve();
  await Promise.resolve();
}

/**
 * OutboundQueue 单测：K=3 并行窗、取消分档（queued 零远端报文/inFlight
 * 远端 cancel）、queued→inFlight 竞态二值互斥（R4）、401 失败隔离、
 * 三态汇总（空输入=全败）、未知/终态会话取消整体拒。
 */
export default function outboundQueueTest() {
  describe('OutboundQueueTest', () => {
    it('parallelWindowLimit_three', 0, async () => {
      expect(OUTBOUND_SESSION_LIMIT).assertEqual(3);
      const executor: ControlledExecutor = new ControlledExecutor();
      const queue: OutboundQueue = new OutboundQueue(executor, null, null);
      const ids: string[] = [];
      for (let i = 0; i < 5; i++) {
        ids.push(queue.enqueue(specFor(`fp-${i}`)));
      }
      // 并行窗≤3：前 3 台立即 start，后 2 台排队
      expect(queue.activeCount()).assertEqual(3);
      expect(queue.queuedCount()).assertEqual(2);
      expect(executor.starts.length).assertEqual(3);
      expect(queue.sessionKind(ids[0])).assertEqual(OutboundSessionKind.IN_FLIGHT);
      expect(queue.sessionKind(ids[3])).assertEqual(OutboundSessionKind.QUEUED);
      // 完成驱动出队：resolve 1 台→下一台自动入窗
      executor.settle(0, true, '');
      await flush();
      expect(queue.activeCount()).assertEqual(3);
      expect(queue.queuedCount()).assertEqual(1);
      expect(executor.starts.length).assertEqual(4);
      expect(queue.sessionKind(ids[0])).assertNull();
      expect(queue.sessionKind(ids[3])).assertEqual(OutboundSessionKind.IN_FLIGHT);
    });

    it('cancelQueued_noRemoteTraffic', 0, async () => {
      const executor: ControlledExecutor = new ControlledExecutor();
      const queue: OutboundQueue = new OutboundQueue(executor, null, null);
      const ids: string[] = [];
      for (let i = 0; i < 4; i++) {
        ids.push(queue.enqueue(specFor(`fp-${i}`)));
      }
      // queued 台取消=本地撤销：零远端报文（cancelInFlight 调用数=0）
      const outcome: CancelOutcome = queue.cancel(ids[3]);
      expect(outcome.removedFromQueue).assertTrue();
      expect(outcome.sentRemoteCancel).assertFalse();
      expect(executor.cancelCalls.length).assertEqual(0);
      expect(queue.queuedCount()).assertEqual(0);
      expect(queue.sessionKind(ids[3])).assertNull();
      // 空位释放后被撤销台永不成会话（补位跳过已撤销台）
      executor.settle(0, true, '');
      await flush();
      expect(executor.starts.length).assertEqual(3);
      expect(executor.startCalledFor(ids[3])).assertFalse();
    });

    it('cancelInFlight_sendsRemoteCancel', 0, async () => {
      const executor: ControlledExecutor = new ControlledExecutor();
      const queue: OutboundQueue = new OutboundQueue(executor, null, null);
      const ids: string[] = [];
      for (let i = 0; i < 2; i++) {
        ids.push(queue.enqueue(specFor(`fp-${i}`)));
      }
      // inFlight 台取消=远端 cancel 恰一次（sessionId 参数正确）
      const outcome: CancelOutcome = queue.cancel(ids[0]);
      expect(outcome.removedFromQueue).assertFalse();
      expect(outcome.sentRemoteCancel).assertTrue();
      expect(executor.cancelCalls.length).assertEqual(1);
      expect(executor.cancelCalls[0]).assertEqual(ids[0]);
      // 会话留窗待 executor 终态（对端回终态为准）
      expect(queue.sessionKind(ids[0])).assertEqual(OutboundSessionKind.IN_FLIGHT);
      executor.settle(0, false, 'cancelled');
      await flush();
      expect(queue.sessionKind(ids[0])).assertNull();
      // 终态后再取消整体拒（不变量③），不再发远端报文
      const again: CancelOutcome = queue.cancel(ids[0]);
      expect(again.removedFromQueue).assertFalse();
      expect(again.sentRemoteCancel).assertFalse();
      expect(executor.cancelCalls.length).assertEqual(1);
    });

    it('queuedToInFlightRace_atomic', 0, async () => {
      // 竞态一：resolve 制造空位与 cancel 同 tick（settle 微任务未落定）——
      // 目标仍在排队位→本地撤销零报文，二值互斥不双真
      const executorA: ControlledExecutor = new ControlledExecutor();
      const queueA: OutboundQueue = new OutboundQueue(executorA, null, null);
      const idsA: string[] = [];
      for (let i = 0; i < 4; i++) {
        idsA.push(queueA.enqueue(specFor(`fp-a${i}`)));
      }
      executorA.settle(0, true, '');
      const outcomeA: CancelOutcome = queueA.cancel(idsA[3]);
      expect(outcomeA.removedFromQueue !== outcomeA.sentRemoteCancel).assertTrue();
      expect(outcomeA.removedFromQueue).assertTrue();
      expect(outcomeA.sentRemoteCancel).assertFalse();
      expect(executorA.cancelCalls.length).assertEqual(0);
      await flush();
      expect(queueA.sessionKind(idsA[3])).assertNull();
      expect(executorA.startCalledFor(idsA[3])).assertFalse();
      // 竞态二：空位已落定补位（入窗判定先于 cancel 判定）——目标已成
      // inFlight→走远端 cancel，同样二值互斥
      const executorB: ControlledExecutor = new ControlledExecutor();
      const queueB: OutboundQueue = new OutboundQueue(executorB, null, null);
      const idsB: string[] = [];
      for (let i = 0; i < 4; i++) {
        idsB.push(queueB.enqueue(specFor(`fp-b${i}`)));
      }
      executorB.settle(0, true, '');
      await flush();
      expect(queueB.sessionKind(idsB[3])).assertEqual(OutboundSessionKind.IN_FLIGHT);
      const outcomeB: CancelOutcome = queueB.cancel(idsB[3]);
      expect(outcomeB.removedFromQueue !== outcomeB.sentRemoteCancel).assertTrue();
      expect(outcomeB.removedFromQueue).assertFalse();
      expect(outcomeB.sentRemoteCancel).assertTrue();
      expect(executorB.cancelCalls.length).assertEqual(1);
      expect(executorB.cancelCalls[0]).assertEqual(idsB[3]);
    });

    it('failureIsolation_401FailFast', 0, async () => {
      const executor: ControlledExecutor = new ControlledExecutor();
      const queue: OutboundQueue = new OutboundQueue(executor, null, null);
      const ids: string[] = [];
      for (let i = 0; i < 4; i++) {
        ids.push(queue.enqueue(specFor(`fp-${i}`)));
      }
      // 一台 401 failFast 记失败：不阻断其余台
      executor.settle(0, false, 'unauthorized');
      await flush();
      expect(queue.sessionKind(ids[0])).assertNull();
      expect(queue.sessionKind(ids[1])).assertEqual(OutboundSessionKind.IN_FLIGHT);
      expect(queue.sessionKind(ids[2])).assertEqual(OutboundSessionKind.IN_FLIGHT);
      // 失败台出窗后第 4 台补位
      expect(queue.sessionKind(ids[3])).assertEqual(OutboundSessionKind.IN_FLIGHT);
      expect(queue.activeCount()).assertEqual(3);
      expect(queue.queuedCount()).assertEqual(0);
      expect(executor.starts.length).assertEqual(4);
      // 其余 2 台 start 仍挂起（未被失败波及）
      expect(executor.starts[1].settled).assertFalse();
      expect(executor.starts[2].settled).assertFalse();
    });

    it('summarizeBatch_threeKinds', 0, () => {
      const ok: OutboundResult = { sessionId: 's-ok', success: true, failureCode: '' };
      const bad: OutboundResult = { sessionId: 's-bad', success: false, failureCode: 'unauthorized' };
      const allOk: SendBatchSummaryInput = { results: [ok, ok] };
      const partial: SendBatchSummaryInput = { results: [ok, bad] };
      const allBad: SendBatchSummaryInput = { results: [bad, bad] };
      const empty: SendBatchSummaryInput = { results: [] };
      expect(summarizeBatch(allOk)).assertEqual(SendBatchOutcomeKind.ALL_SUCCEEDED);
      expect(summarizeBatch(partial)).assertEqual(SendBatchOutcomeKind.PARTIALLY_SUCCEEDED);
      expect(summarizeBatch(allBad)).assertEqual(SendBatchOutcomeKind.ALL_FAILED);
      // 空输入=无会话即无成功
      expect(summarizeBatch(empty)).assertEqual(SendBatchOutcomeKind.ALL_FAILED);
    });

    it('unknownSession_cancelRejected', 0, () => {
      const executor: ControlledExecutor = new ControlledExecutor();
      const queue: OutboundQueue = new OutboundQueue(executor, null, null);
      const outcome: CancelOutcome = queue.cancel('no-such');
      expect(outcome.removedFromQueue).assertFalse();
      expect(outcome.sentRemoteCancel).assertFalse();
      expect(executor.cancelCalls.length).assertEqual(0);
      expect(queue.sessionKind('no-such')).assertNull();
    });

    it('eventStream_sequenceMonotonic', 0, async () => {
      const executor: ControlledExecutor = new ControlledExecutor();
      const sequences: number[] = [];
      const payloads: string[] = [];
      const queue: OutboundQueue = new OutboundQueue(executor, null,
        (kind: TransferEventKind, sequence: number, payload: string): void => {
          expect(kind).assertEqual(TransferEventKind.TRANSFER_CHANGED);
          sequences.push(sequence);
          payloads.push(payload);
        });
      const id: string = queue.enqueue(specFor('fp-ev'));
      executor.settle(0, false, 'unauthorized');
      await flush();
      // 队列级序号单调递增（引擎级重编号归阶段 3 EventHub 接线）
      expect(sequences.length).assertEqual(3);
      for (let i = 0; i < sequences.length; i++) {
        expect(sequences[i]).assertEqual(i + 1);
      }
      expect(payloads[0]).assertEqual(`outbound:${id}:queued`);
      expect(payloads[1]).assertEqual(`outbound:${id}:in_flight`);
      expect(payloads[2]).assertEqual(`outbound:${id}:failed:unauthorized`);
    });
  });
}