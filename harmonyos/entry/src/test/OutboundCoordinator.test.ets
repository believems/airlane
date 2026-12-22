import { describe, it, expect } from '@ohos/hypium';
import { OutboundCoordinator, OutboundDeps, SessionPinSlot, PinPromptOutcome,
  historyEntriesFromOutbound } from '../main/ets/runtime/OutboundCoordinator';
import { OutboundExecutor, OutboundSpec, OutboundResult, CancelOutcome,
  SendBatchOutcomeKind } from '../main/ets/core/transfer/OutboundQueue';
import { FileMetadata, makeFileMetadata } from '../main/ets/core/transfer/ProtocolMessages';
import { PinPromptPolicy } from '../main/ets/core/session/RetrySpec';
import { TransferMachine, TransferSessionState, isTerminalSessionState } from '../main/ets/core/session/TransferMachine';
import { EventHub, EventKind, EngineEvent } from '../main/ets/core/session/EventHub';
import { PeerPinMemory, PinStore } from '../main/ets/core/security/PeerPinMemory';
import { HistoryEntryRecord } from '../main/ets/core/history/HistoryPrune';
import { BatchView } from '../main/ets/runtime/Snapshot';

interface PendingStart {
  sessionId: string;
  spec: OutboundSpec;
  pin: string | null;
  resolve: (result: OutboundResult) => void;
  settled: boolean;
}

/**
 * 受控 fake executor：start 返回挂起 Promise（手动 resolve 驱动终态），
 * 入窗即求值 loadPin 闭包记录本次出站 PIN（N2 临时面携带凭证）；
 * cancelInFlight 记录调用。
 */
class ControlledExecutor implements OutboundExecutor {
  starts: PendingStart[] = [];
  cancelCalls: string[] = [];
  private loadPin: (fingerprint: string) => string | null;

  constructor(loadPin: (fingerprint: string) => string | null) {
    this.loadPin = loadPin;
  }

  start(spec: OutboundSpec, sessionId: string): Promise<OutboundResult> {
    const pin: string | null = this.loadPin(spec.targetFingerprint);
    return new Promise<OutboundResult>((resolve: (result: OutboundResult) => void): void => {
      const pending: PendingStart = {
        sessionId: sessionId,
        spec: spec,
        pin: pin,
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

  pinAt(index: number): string | null {
    return this.starts[index].pin;
  }
}

/** 记录型 PinStore：save/delete 调用可观测（invalidate/savePin 凭证）。 */
class RecordingPinStore implements PinStore {
  values: Map<string, string> = new Map();
  saveCalls: string[] = [];
  deleteCalls: string[] = [];

  load(fingerprint: string): string | null {
    const value: string | undefined = this.values.get(fingerprint);
    return value === undefined ? null : value;
  }

  save(fingerprint: string, pin: string): void {
    this.values.set(fingerprint, pin);
    this.saveCalls.push(fingerprint);
  }

  delete(fingerprint: string): void {
    this.values.delete(fingerprint);
    this.deleteCalls.push(fingerprint);
  }

  listFingerprints(): string[] {
    return Array.from(this.values.keys());
  }
}

/** 本次 PIN 临时面 fake（内存 Map，hold 覆盖/release 清除）。 */
class FakeSessionPin implements SessionPinSlot {
  held: Map<string, string> = new Map();

  hold(fingerprint: string, pin: string): void {
    this.held.set(fingerprint, pin);
  }

  resolve(fingerprint: string): string | null {
    const value: string | undefined = this.held.get(fingerprint);
    return value === undefined ? null : value;
  }

  release(fingerprint: string): void {
    this.held.delete(fingerprint);
  }
}

class FakeClock {
  nowMs: number = 0;
}

class DepsState {
  clock: FakeClock = new FakeClock();
  hub: EventHub = new EventHub((): number => this.clock.nowMs);
  pinStore: RecordingPinStore = new RecordingPinStore();
  pinMemory: PeerPinMemory = new PeerPinMemory(this.pinStore);
  sessionPin: FakeSessionPin = new FakeSessionPin();
  events: EngineEvent[] = [];
  historyMirror: HistoryEntryRecord[] = [];
  promptCalls: number = 0;
  promptAlias: string = '';
  promptFingerprint: string = '';
  resolvePrompt: ((outcome: PinPromptOutcome | null) => void) | null = null;
}

function makeCoordinator(executor: OutboundExecutor, state: DepsState): OutboundCoordinator {
  state.hub.subscribe((event: EngineEvent): void => {
    state.events.push(event);
  });
  const deps: OutboundDeps = {
    hub: state.hub,
    pinMemory: state.pinMemory,
    sessionPin: state.sessionPin,
    saveHistory: (entries: HistoryEntryRecord[]): Promise<void> => {
      // 镜像同步更新（R5：先镜像后摘表）
      for (const entry of entries) {
        state.historyMirror.push(entry);
      }
      return Promise.resolve();
    },
    pinPrompt: (targetAlias: string, targetFingerprint: string): Promise<PinPromptOutcome | null> => {
      state.promptCalls += 1;
      state.promptAlias = targetAlias;
      state.promptFingerprint = targetFingerprint;
      return new Promise<PinPromptOutcome | null>((resolve: (outcome: PinPromptOutcome | null) => void): void => {
        state.resolvePrompt = resolve;
      });
    },
    clock: (): number => state.clock.nowMs
  };
  return new OutboundCoordinator(executor, deps);
}

function specFor(fingerprint: string, policy: PinPromptPolicy): OutboundSpec {
  const file: FileMetadata = makeFileMetadata('f1', 'demo.txt', 10, 'text/plain', null, null);
  const spec: OutboundSpec = {
    targetFingerprint: fingerprint,
    targetAlias: `alias-${fingerprint}`,
    targetAddress: '192.168.1.10',
    targetPort: 53317,
    files: [file],
    pinPromptPolicy: policy
  };
  return spec;
}

function sourcesFor(): Record<string, string> {
  const sources: Record<string, string> = { 'f1': '/sandbox/demo.txt' };
  return sources;
}

/** 让出微任务队列：settle/prompt.then/pump 推进落定。 */
async function flush(): Promise<void> {
  for (let i = 0; i < 8; i++) {
    await Promise.resolve();
  }
}

function requireMachine(coordinator: OutboundCoordinator, sessionId: string): TransferMachine {
  const machine: TransferMachine | null = coordinator.machineOf(sessionId);
  expect(machine !== null).assertTrue();
  return machine as TransferMachine;
}

function resolvePrompt(state: DepsState, outcome: PinPromptOutcome | null): void {
  const resolve: ((outcome: PinPromptOutcome | null) => void) | null = state.resolvePrompt;
  expect(resolve !== null).assertTrue();
  (resolve as (outcome: PinPromptOutcome | null) => void)(outcome);
}

/**
 * 出站编排器单测：队列事件引擎级重编号（Constraint7）/M6 取消迟到失败映射
 * cancelled/queued 取消收尾/401 记忆作废与单台 PIN 重试（remember 双通道含
 * 本次 PIN 临时面 N2）/群发 failFast/进度驱动/批次三态/重试原 spec+fileSources/
 * PIN 零外露（R4）。
 */
export default function outboundCoordinatorTest() {
  describe('OutboundCoordinatorTest', () => {
    it('queueEventReNumbered_byHub', 0, async () => {
      const state: DepsState = new DepsState();
      const executor: ControlledExecutor = new ControlledExecutor((): string | null => null);
      const coordinator: OutboundCoordinator = makeCoordinator(executor, state);
      const idA: string = coordinator.enqueueOutbound(specFor('fp-a', PinPromptPolicy.FAIL_FAST), sourcesFor());
      // heartbeat 与业务事件共流（引擎级全局序号）
      state.clock.nowMs += 10000;
      state.hub.heartbeatTick(state.clock.nowMs);
      executor.settle(0, false, 'connection_lost');
      await flush();
      // 全局序号严格单调递增（跨会话/与 heartbeat 共流）
      let last: number = 0;
      let sawOutbound: boolean = false;
      let sawHeartbeat: boolean = false;
      for (const event of state.events) {
        expect(event.sequence > last).assertTrue();
        last = event.sequence;
        if (event.payload.startsWith('outbound:')) {
          sawOutbound = true;
          // payload 保留 outbound:<id>:<state> 文法
          const segments: string[] = event.payload.split(':');
          expect(segments[0]).assertEqual('outbound');
          expect(segments[1]).assertEqual(idA);
        }
        if (event.kind === EventKind.HEARTBEAT) {
          sawHeartbeat = true;
        }
      }
      expect(sawOutbound).assertTrue();
      expect(sawHeartbeat).assertTrue();
      // 引擎级序号≠队列级内部序号：heartbeat 之后的出站事件序号已跨过 heartbeat
      expect(last > state.events.length - 1).assertTrue();
    });

    it('inFlightCancelLateFailureMappedCancelled', 0, async () => {
      const state: DepsState = new DepsState();
      const executor: ControlledExecutor = new ControlledExecutor((): string | null => null);
      const coordinator: OutboundCoordinator = makeCoordinator(executor, state);
      const sessionId: string = coordinator.enqueueOutbound(specFor('fp-m6', PinPromptPolicy.FAIL_FAST), sourcesFor());
      const machine: TransferMachine = requireMachine(coordinator, sessionId);
      coordinator.onUploadProgress(sessionId, 'f1', 20);
      expect(machine.sessionState()).assertEqual(TransferSessionState.TRANSFERRING);
      const outcome: CancelOutcome = coordinator.cancelOutbound(sessionId);
      expect(outcome.sentRemoteCancel).assertTrue();
      // 仅 TRANSFERRING 转 PAUSED 占位
      expect(machine.sessionState()).assertEqual(TransferSessionState.PAUSED);
      // 迟到失败结果映射 cancelled（非 failed），失败码不外露
      executor.settle(0, false, 'connection_lost');
      await flush();
      expect(machine.sessionState()).assertEqual(TransferSessionState.CANCELLED);
      expect(coordinator.machineOf(sessionId)).assertNull();
      let cancelledRecorded: boolean = false;
      for (const record of state.historyMirror) {
        if (record.terminalState === 'cancelled') {
          cancelledRecorded = true;
          expect(record.reason).assertEqual('cancelled');
        }
        expect(record.terminalState === 'failed').assertFalse();
      }
      expect(cancelledRecorded).assertTrue();
    });

    it('queuedCancelFinishesMachineCancelled', 0, async () => {
      const state: DepsState = new DepsState();
      const executor: ControlledExecutor = new ControlledExecutor((): string | null => null);
      const coordinator: OutboundCoordinator = makeCoordinator(executor, state);
      const ids: string[] = [];
      for (let i = 0; i < 4; i++) {
        ids.push(coordinator.enqueueOutbound(specFor(`fp-q${i}`, PinPromptPolicy.FAIL_FAST), sourcesFor()));
      }
      const queuedMachine: TransferMachine = requireMachine(coordinator, ids[3]);
      const outcome: CancelOutcome = coordinator.cancelOutbound(ids[3]);
      expect(outcome.removedFromQueue).assertTrue();
      expect(outcome.sentRemoteCancel).assertFalse();
      // queued 取消收尾分支：机器 finishCancelled 终态+摘表
      expect(queuedMachine.sessionState()).assertEqual(TransferSessionState.CANCELLED);
      expect(coordinator.machineOf(ids[3])).assertNull();
      let cancelledRecorded: boolean = false;
      for (const record of state.historyMirror) {
        if (record.peerFingerprint === 'fp-q3' && record.terminalState === 'cancelled') {
          cancelledRecorded = true;
        }
      }
      expect(cancelledRecorded).assertTrue();
    });

    it('unauthorized_singlePromptRetriesWithNewSession', 0, async () => {
      const state: DepsState = new DepsState();
      const executor: ControlledExecutor = new ControlledExecutor((): string | null => null);
      const coordinator: OutboundCoordinator = makeCoordinator(executor, state);
      const spec: OutboundSpec = specFor('fp-401', PinPromptPolicy.PROMPT);
      const firstId: string = coordinator.enqueueOutbound(spec, sourcesFor());
      executor.settle(0, false, 'unauthorized');
      await flush();
      // invalidate 被调（删旧记忆）
      expect(state.pinStore.deleteCalls.includes('fp-401')).assertTrue();
      expect(state.promptCalls).assertEqual(1);
      expect(state.promptFingerprint).assertEqual('fp-401');
      // remember:true→savePin 持久记忆
      const outcome: PinPromptOutcome = { pin: 'pin-stub', remember: true };
      resolvePrompt(state, outcome);
      await flush();
      expect(state.pinStore.saveCalls.includes('fp-401')).assertTrue();
      // 新会话入队（第 2 次 start）且 sessionId 不同
      expect(executor.starts.length).assertEqual(2);
      expect(executor.starts[1].sessionId !== firstId).assertTrue();
    });

    it('pinPromptRememberFalse_skipsSaveStillRequeues', 0, async () => {
      const state: DepsState = new DepsState();
      // fake loadPin=临时覆盖优先→PinStore 持久面（与 AppHost 装配同构）
      const loadPin = (fingerprint: string): string | null => {
        const temporary: string | null = state.sessionPin.resolve(fingerprint);
        return temporary !== null ? temporary : state.pinMemory.loadPin(fingerprint);
      };
      const executor: ControlledExecutor = new ControlledExecutor(loadPin);
      const coordinator: OutboundCoordinator = makeCoordinator(executor, state);
      const spec: OutboundSpec = specFor('fp-tmp', PinPromptPolicy.PROMPT);
      coordinator.enqueueOutbound(spec, sourcesFor());
      // 首次出站无 PIN
      expect(executor.pinAt(0)).assertNull();
      executor.settle(0, false, 'unauthorized');
      await flush();
      const outcome: PinPromptOutcome = { pin: 'pin-stub', remember: false };
      resolvePrompt(state, outcome);
      await flush();
      // remember:false→savePin 未调+仍重入队
      expect(state.pinStore.saveCalls.length).assertEqual(0);
      expect(executor.starts.length).assertEqual(2);
      // 重试会话取到本次 PIN（临时面携带——N2 断链点）
      expect(executor.pinAt(1)).assertEqual('pin-stub');
      // 重试会话 settle 终态后临时面释放
      executor.settle(1, true, '');
      await flush();
      expect(state.sessionPin.resolve('fp-tmp')).assertNull();
    });

    it('unauthorized_batchFailFastNoPrompt', 0, async () => {
      const state: DepsState = new DepsState();
      const executor: ControlledExecutor = new ControlledExecutor((): string | null => null);
      const coordinator: OutboundCoordinator = makeCoordinator(executor, state);
      coordinator.enqueueOutbound(specFor('fp-ff', PinPromptPolicy.FAIL_FAST), sourcesFor());
      executor.settle(0, false, 'unauthorized');
      await flush();
      // FAIL_FAST：不弹窗、不重入队、该台入史 failed('unauthorized')
      expect(state.promptCalls).assertEqual(0);
      expect(executor.starts.length).assertEqual(1);
      let failedRecorded: boolean = false;
      for (const record of state.historyMirror) {
        if (record.peerFingerprint === 'fp-ff' && record.terminalState === 'failed' &&
          record.reason === 'unauthorized') {
          failedRecorded = true;
        }
      }
      expect(failedRecorded).assertTrue();
    });

    it('pinPromptCancelled_recordsFailure', 0, async () => {
      const state: DepsState = new DepsState();
      const executor: ControlledExecutor = new ControlledExecutor((): string | null => null);
      const coordinator: OutboundCoordinator = makeCoordinator(executor, state);
      coordinator.enqueueOutbound(specFor('fp-null', PinPromptPolicy.PROMPT), sourcesFor());
      executor.settle(0, false, 'unauthorized');
      await flush();
      expect(state.promptCalls).assertEqual(1);
      resolvePrompt(state, null);
      await flush();
      // 取消=不入队、入史 failed
      expect(executor.starts.length).assertEqual(1);
      let failedRecorded: boolean = false;
      for (const record of state.historyMirror) {
        if (record.peerFingerprint === 'fp-null' && record.terminalState === 'failed') {
          failedRecorded = true;
        }
      }
      expect(failedRecorded).assertTrue();
      expect(state.historyMirror.length).assertEqual(1);
    });

    it('unauthorized_promptRetrySuccess_singleHistoryEntry', 0, async () => {
      const state: DepsState = new DepsState();
      const executor: ControlledExecutor = new ControlledExecutor((): string | null => null);
      const coordinator: OutboundCoordinator = makeCoordinator(executor, state);
      const spec: OutboundSpec = specFor('fp-single', PinPromptPolicy.PROMPT);
      const firstId: string = coordinator.enqueueOutbound(spec, sourcesFor());
      const firstMachine: TransferMachine = requireMachine(coordinator, firstId);
      executor.settle(0, false, 'unauthorized');
      await flush();
      // 入史 defer 至 PIN 决议：弹窗挂起期间零历史
      expect(state.historyMirror.length).assertEqual(0);
      const outcome: PinPromptOutcome = { pin: 'pin-stub', remember: true };
      resolvePrompt(state, outcome);
      await flush();
      // 重试承接：新会话入队；原会话 superseded 终态（必经 finish 收尾入口）摘表不入史
      expect(executor.starts.length).assertEqual(2);
      const retryId: string = executor.starts[1].sessionId;
      expect(firstMachine.sessionState()).assertEqual(TransferSessionState.CANCELLED);
      expect(coordinator.machineOf(firstId)).assertNull();
      expect(coordinator.retryOutbound(firstId)).assertNull();
      // 批次槽位承接：total 不变，sessionIdList 指重试会话，未终态不聚合
      let views: BatchView[] = coordinator.batchViews();
      expect(views.length).assertEqual(1);
      expect(views[0].total).assertEqual(1);
      expect(views[0].sessionIdList.length).assertEqual(1);
      expect(views[0].sessionIdList[0]).assertEqual(retryId);
      expect(views[0].outcome).assertNull();
      executor.settle(1, true, '');
      await flush();
      // 单条历史：该传输恰一条 completed，零 failed 条目
      expect(state.historyMirror.length).assertEqual(1);
      expect(state.historyMirror[0].peerFingerprint).assertEqual('fp-single');
      expect(state.historyMirror[0].terminalState).assertEqual('completed');
      views = coordinator.batchViews();
      expect(views[0].outcome).assertEqual(SendBatchOutcomeKind.ALL_SUCCEEDED);
      expect(views[0].succeeded).assertEqual(1);
    });

    it('unauthorized_promptCancelled_singleFailedEntry', 0, async () => {
      const state: DepsState = new DepsState();
      const executor: ControlledExecutor = new ControlledExecutor((): string | null => null);
      const coordinator: OutboundCoordinator = makeCoordinator(executor, state);
      const firstId: string = coordinator.enqueueOutbound(specFor('fp-cancel', PinPromptPolicy.PROMPT), sourcesFor());
      executor.settle(0, false, 'unauthorized');
      await flush();
      // 决议前零历史（入史 defer）
      expect(state.historyMirror.length).assertEqual(0);
      resolvePrompt(state, null);
      await flush();
      // 取消：不重试，单条 failed('unauthorized') 入史
      expect(executor.starts.length).assertEqual(1);
      expect(state.historyMirror.length).assertEqual(1);
      expect(state.historyMirror[0].peerFingerprint).assertEqual('fp-cancel');
      expect(state.historyMirror[0].terminalState).assertEqual('failed');
      expect(state.historyMirror[0].reason).assertEqual('unauthorized');
      expect(coordinator.machineOf(firstId)).assertNull();
      // 批次全败聚合（槽位留原会话）
      const views: BatchView[] = coordinator.batchViews();
      expect(views[0].outcome).assertEqual(SendBatchOutcomeKind.ALL_FAILED);
      expect(views[0].sessionIdList[0]).assertEqual(firstId);
      // 取消后手动重试仍可达（可重试规格入表）
      expect(coordinator.retryOutbound(firstId) !== null).assertTrue();
    });

    it('unauthorized_promptPending_activeNoHole', 0, async () => {
      const state: DepsState = new DepsState();
      const executor: ControlledExecutor = new ControlledExecutor((): string | null => null);
      const coordinator: OutboundCoordinator = makeCoordinator(executor, state);
      const sessionId: string = coordinator.enqueueOutbound(specFor('fp-pend', PinPromptPolicy.PROMPT), sourcesFor());
      const machine: TransferMachine = requireMachine(coordinator, sessionId);
      executor.settle(0, false, 'unauthorized');
      await flush();
      // 弹窗挂起期间：原会话仍在活跃表，机器非终态（留 PREPARING 不预迁非法边），
      // 零历史——R5 无「既不在活跃也无历史」空洞
      expect(state.promptCalls).assertEqual(1);
      const active: TransferMachine | null = coordinator.machineOf(sessionId);
      expect(active !== null).assertTrue();
      expect((active as TransferMachine).sessionState()).assertEqual(TransferSessionState.PREPARING);
      expect(isTerminalSessionState(machine.sessionState())).assertFalse();
      expect(state.historyMirror.length).assertEqual(0);
      // 批次未聚合（结果槽位空待决议）
      const views: BatchView[] = coordinator.batchViews();
      expect(views[0].outcome).assertNull();
      expect(views[0].total).assertEqual(1);
    });

    it('unauthorized_promptRetryThen401_terminalSingleFailed_noSecondPrompt', 0, async () => {
      const state: DepsState = new DepsState();
      const executor: ControlledExecutor = new ControlledExecutor((): string | null => null);
      const coordinator: OutboundCoordinator = makeCoordinator(executor, state);
      const spec: OutboundSpec = specFor('fp-rej', PinPromptPolicy.PROMPT);
      const firstId: string = coordinator.enqueueOutbound(spec, sourcesFor());
      const firstMachine: TransferMachine = requireMachine(coordinator, firstId);
      executor.settle(0, false, 'unauthorized');
      await flush();
      expect(state.promptCalls).assertEqual(1);
      const outcome: PinPromptOutcome = { pin: 'pin-stub', remember: true };
      resolvePrompt(state, outcome);
      await flush();
      expect(executor.starts.length).assertEqual(2);
      const retryId: string = executor.starts[1].sessionId;
      const retryMachine: TransferMachine = requireMachine(coordinator, retryId);
      // 重试会话再 401：单次上限收敛终态，不再弹第二次窗
      executor.settle(1, false, 'unauthorized');
      await flush();
      expect(state.promptCalls).assertEqual(1);
      expect(executor.starts.length).assertEqual(2);
      expect(retryMachine.sessionState()).assertEqual(TransferSessionState.FAILED);
      expect(coordinator.machineOf(retryId)).assertNull();
      // 原会话 superseded 不入史：单条 failed 历史由重试终态承载
      expect(firstMachine.sessionState()).assertEqual(TransferSessionState.CANCELLED);
      expect(coordinator.machineOf(firstId)).assertNull();
      expect(state.historyMirror.length).assertEqual(1);
      expect(state.historyMirror[0].peerFingerprint).assertEqual('fp-rej');
      expect(state.historyMirror[0].terminalState).assertEqual('failed');
      expect(state.historyMirror[0].reason).assertEqual('unauthorized');
      // 批次槽位由重试会话承接，全败聚合
      const views: BatchView[] = coordinator.batchViews();
      expect(views[0].outcome).assertEqual(SendBatchOutcomeKind.ALL_FAILED);
      expect(views[0].total).assertEqual(1);
      expect(views[0].sessionIdList[0]).assertEqual(retryId);
    });

    it('unauthorized_promptRetryThen401_rememberFalse_terminalReleasesSessionPin', 0, async () => {
      const state: DepsState = new DepsState();
      const loadPin = (fingerprint: string): string | null => {
        const temporary: string | null = state.sessionPin.resolve(fingerprint);
        return temporary !== null ? temporary : state.pinMemory.loadPin(fingerprint);
      };
      const executor: ControlledExecutor = new ControlledExecutor(loadPin);
      const coordinator: OutboundCoordinator = makeCoordinator(executor, state);
      coordinator.enqueueOutbound(specFor('fp-rel', PinPromptPolicy.PROMPT), sourcesFor());
      executor.settle(0, false, 'unauthorized');
      await flush();
      const outcome: PinPromptOutcome = { pin: 'pin-stub', remember: false };
      resolvePrompt(state, outcome);
      await flush();
      expect(executor.pinAt(1)).assertEqual('pin-stub');
      executor.settle(1, false, 'unauthorized');
      await flush();
      // 再 401 终态：不弹第二次窗+临时面释放（N2）+单条 failed 历史
      expect(state.promptCalls).assertEqual(1);
      expect(state.sessionPin.resolve('fp-rel')).assertNull();
      expect(state.pinStore.saveCalls.length).assertEqual(0);
      expect(state.historyMirror.length).assertEqual(1);
      expect(state.historyMirror[0].terminalState).assertEqual('failed');
      expect(state.historyMirror[0].reason).assertEqual('unauthorized');
    });

    it('retryOutbound_afterPinRejected_freshChainPromptsAgain', 0, async () => {
      const state: DepsState = new DepsState();
      const executor: ControlledExecutor = new ControlledExecutor((): string | null => null);
      const coordinator: OutboundCoordinator = makeCoordinator(executor, state);
      coordinator.enqueueOutbound(specFor('fp-fresh', PinPromptPolicy.PROMPT), sourcesFor());
      executor.settle(0, false, 'unauthorized');
      await flush();
      const outcome: PinPromptOutcome = { pin: 'pin-stub', remember: true };
      resolvePrompt(state, outcome);
      await flush();
      const retryId: string = executor.starts[1].sessionId;
      executor.settle(1, false, 'unauthorized');
      await flush();
      expect(state.promptCalls).assertEqual(1);
      // unauthorized 可重试规格入表：用户重试=新发送链（pinRetried 重置）
      const newId: string | null = coordinator.retryOutbound(retryId);
      expect(newId !== null).assertTrue();
      const freshId: string = newId as string;
      expect(freshId !== retryId).assertTrue();
      expect(executor.starts.length).assertEqual(3);
      executor.settle(2, false, 'unauthorized');
      await flush();
      // 新链再 401 重新弹窗（调用计数递增）
      expect(state.promptCalls).assertEqual(2);
      const outcome2: PinPromptOutcome = { pin: 'pin-stub', remember: true };
      resolvePrompt(state, outcome2);
      await flush();
      expect(executor.starts.length).assertEqual(4);
      executor.settle(3, true, '');
      await flush();
      expect(state.promptCalls).assertEqual(2);
      // 每条发送链单条历史：前链 failed + 新链 completed
      expect(state.historyMirror.length).assertEqual(2);
      expect(state.historyMirror[0].terminalState).assertEqual('failed');
      expect(state.historyMirror[1].terminalState).assertEqual('completed');
    });

    it('unauthorized_promptRetry_multiPeerBatchAggregates', 0, async () => {
      const state: DepsState = new DepsState();
      const executor: ControlledExecutor = new ControlledExecutor((): string | null => null);
      const coordinator: OutboundCoordinator = makeCoordinator(executor, state);
      const specs: OutboundSpec[] = [
        specFor('fp-mr', PinPromptPolicy.PROMPT),
        specFor('fp-ms', PinPromptPolicy.FAIL_FAST)
      ];
      const ids: string[] = coordinator.enqueueBatch(specs, sourcesFor());
      executor.settle(0, false, 'unauthorized');
      executor.settle(1, true, '');
      await flush();
      // 一台 401 挂起+一台完成：批次不聚合（total 2，结果 1）
      let views: BatchView[] = coordinator.batchViews();
      expect(views[0].total).assertEqual(2);
      expect(views[0].outcome).assertNull();
      const outcome: PinPromptOutcome = { pin: 'pin-stub', remember: true };
      resolvePrompt(state, outcome);
      await flush();
      const retryId: string = executor.starts[2].sessionId;
      executor.settle(2, true, '');
      await flush();
      // 槽位承接保三态正确：全成 total 2，sessionIdList 含重试会话不含原失败会话
      views = coordinator.batchViews();
      expect(views[0].outcome).assertEqual(SendBatchOutcomeKind.ALL_SUCCEEDED);
      expect(views[0].succeeded).assertEqual(2);
      expect(views[0].total).assertEqual(2);
      expect(views[0].sessionIdList.includes(retryId)).assertTrue();
      expect(views[0].sessionIdList.includes(ids[0])).assertFalse();
      expect(views[0].sessionIdList.includes(ids[1])).assertTrue();
      // 历史两条均 completed（每台单条），零 failed
      expect(state.historyMirror.length).assertEqual(2);
      let failedCount: number = 0;
      for (const record of state.historyMirror) {
        if (record.terminalState === 'failed') {
          failedCount += 1;
        }
      }
      expect(failedCount).assertEqual(0);
    });

    it('progressDrivesMachine', 0, async () => {
      const state: DepsState = new DepsState();
      const executor: ControlledExecutor = new ControlledExecutor((): string | null => null);
      const coordinator: OutboundCoordinator = makeCoordinator(executor, state);
      const sessionId: string = coordinator.enqueueOutbound(specFor('fp-prog', PinPromptPolicy.FAIL_FAST), sourcesFor());
      const machine: TransferMachine = requireMachine(coordinator, sessionId);
      coordinator.onUploadProgress(sessionId, 'f1', 10);
      expect(machine.sessionState()).assertEqual(TransferSessionState.TRANSFERRING);
      expect(machine.fileProgress('f1')).assertEqual(10);
      state.clock.nowMs += 150;
      coordinator.onUploadProgress(sessionId, 'f1', 50);
      expect(machine.fileProgress('f1')).assertEqual(50);
      state.clock.nowMs += 150;
      coordinator.onUploadProgress(sessionId, 'f1', 90);
      expect(machine.fileProgress('f1')).assertEqual(90);
      // hub 收 TRANSFER_PROGRESS（引擎级重编号）
      let progressEvents: number = 0;
      for (const event of state.events) {
        if (event.kind === EventKind.TRANSFER_PROGRESS) {
          progressEvents += 1;
        }
      }
      expect(progressEvents >= 3).assertTrue();
    });

    it('batchThreeKinds', 0, async () => {
      // 全成
      const okState: DepsState = new DepsState();
      const okExecutor: ControlledExecutor = new ControlledExecutor((): string | null => null);
      const okCoordinator: OutboundCoordinator = makeCoordinator(okExecutor, okState);
      const okSpecs: OutboundSpec[] = [
        specFor('fp-ok0', PinPromptPolicy.FAIL_FAST),
        specFor('fp-ok1', PinPromptPolicy.FAIL_FAST),
        specFor('fp-ok2', PinPromptPolicy.FAIL_FAST)
      ];
      okCoordinator.enqueueBatch(okSpecs, sourcesFor());
      okExecutor.settle(0, true, '');
      okExecutor.settle(1, true, '');
      okExecutor.settle(2, true, '');
      await flush();
      const okViews: BatchView[] = okCoordinator.batchViews();
      expect(okViews.length).assertEqual(1);
      expect(okViews[0].outcome).assertEqual(SendBatchOutcomeKind.ALL_SUCCEEDED);
      expect(okViews[0].succeeded).assertEqual(3);
      expect(okViews[0].total).assertEqual(3);
      // 部分
      const partState: DepsState = new DepsState();
      const partExecutor: ControlledExecutor = new ControlledExecutor((): string | null => null);
      const partCoordinator: OutboundCoordinator = makeCoordinator(partExecutor, partState);
      const partSpecs: OutboundSpec[] = [
        specFor('fp-p0', PinPromptPolicy.FAIL_FAST),
        specFor('fp-p1', PinPromptPolicy.FAIL_FAST),
        specFor('fp-p2', PinPromptPolicy.FAIL_FAST)
      ];
      partCoordinator.enqueueBatch(partSpecs, sourcesFor());
      partExecutor.settle(0, true, '');
      partExecutor.settle(1, true, '');
      partExecutor.settle(2, false, 'connection_lost');
      await flush();
      const partViews: BatchView[] = partCoordinator.batchViews();
      expect(partViews[0].outcome).assertEqual(SendBatchOutcomeKind.PARTIALLY_SUCCEEDED);
      expect(partViews[0].succeeded).assertEqual(2);
      // 全败
      const badState: DepsState = new DepsState();
      const badExecutor: ControlledExecutor = new ControlledExecutor((): string | null => null);
      const badCoordinator: OutboundCoordinator = makeCoordinator(badExecutor, badState);
      const badSpecs: OutboundSpec[] = [
        specFor('fp-b0', PinPromptPolicy.FAIL_FAST),
        specFor('fp-b1', PinPromptPolicy.FAIL_FAST),
        specFor('fp-b2', PinPromptPolicy.FAIL_FAST)
      ];
      badCoordinator.enqueueBatch(badSpecs, sourcesFor());
      badExecutor.settle(0, false, 'connection_lost');
      badExecutor.settle(1, false, 'timeout');
      badExecutor.settle(2, false, 'server_error');
      await flush();
      const badViews: BatchView[] = badCoordinator.batchViews();
      expect(badViews[0].outcome).assertEqual(SendBatchOutcomeKind.ALL_FAILED);
      expect(badViews[0].succeeded).assertEqual(0);
    });

    it('retryReenqueuesOriginalSpec', 0, async () => {
      const state: DepsState = new DepsState();
      const executor: ControlledExecutor = new ControlledExecutor((): string | null => null);
      const coordinator: OutboundCoordinator = makeCoordinator(executor, state);
      const spec: OutboundSpec = specFor('fp-retry', PinPromptPolicy.FAIL_FAST);
      const sources: Record<string, string> = sourcesFor();
      const firstId: string = coordinator.enqueueOutbound(spec, sources);
      executor.settle(0, false, 'connection_lost');
      await flush();
      const newId: string | null = coordinator.retryOutbound(firstId);
      expect(newId !== null).assertTrue();
      const retryId: string = newId as string;
      expect(retryId !== firstId).assertTrue();
      expect(executor.starts.length).assertEqual(2);
      // executor 收到等值 spec
      const retrySpec: OutboundSpec = executor.starts[1].spec;
      expect(retrySpec.targetFingerprint).assertEqual(spec.targetFingerprint);
      expect(retrySpec.targetAlias).assertEqual(spec.targetAlias);
      expect(retrySpec.targetAddress).assertEqual(spec.targetAddress);
      expect(retrySpec.targetPort).assertEqual(spec.targetPort);
      expect(retrySpec.pinPromptPolicy).assertEqual(spec.pinPromptPolicy);
      expect(retrySpec.files.length).assertEqual(spec.files.length);
      expect(retrySpec.files[0].id).assertEqual(spec.files[0].id);
      // fileSources 数据源随 spec（逐键比对）
      const retrySources: Record<string, string> | null = coordinator.fileSourcesOf(retryId);
      expect(retrySources !== null).assertTrue();
      const carried: Record<string, string> = retrySources as Record<string, string>;
      const keys: string[] = Object.keys(sources);
      expect(Object.keys(carried).length).assertEqual(keys.length);
      for (const key of keys) {
        expect(carried[key]).assertEqual(sources[key]);
      }
      // 重试消费后清除（再次重试返回 null）
      expect(coordinator.retryOutbound(firstId)).assertNull();
    });

    it('pinNeverInEventOrHistory', 0, async () => {
      const state: DepsState = new DepsState();
      const loadPin = (fingerprint: string): string | null => {
        const temporary: string | null = state.sessionPin.resolve(fingerprint);
        return temporary !== null ? temporary : state.pinMemory.loadPin(fingerprint);
      };
      const executor: ControlledExecutor = new ControlledExecutor(loadPin);
      const coordinator: OutboundCoordinator = makeCoordinator(executor, state);
      coordinator.enqueueOutbound(specFor('fp-sec', PinPromptPolicy.PROMPT), sourcesFor());
      executor.settle(0, false, 'unauthorized');
      await flush();
      const outcome: PinPromptOutcome = { pin: 'pin-stub', remember: false };
      resolvePrompt(state, outcome);
      await flush();
      executor.settle(1, true, '');
      await flush();
      // 事件 payload 与历史 reason 全程不含 PIN 值
      for (const event of state.events) {
        expect(event.payload.includes('pin-stub')).assertFalse();
      }
      for (const record of state.historyMirror) {
        expect(record.reason.includes('pin-stub')).assertFalse();
      }
    });

    it('historyEntriesFromOutbound_mapsEachFile', 0, () => {
      const spec: OutboundSpec = specFor('fp-hist', PinPromptPolicy.FAIL_FAST);
      const files: FileMetadata[] = [
        makeFileMetadata('f1', 'a.txt', 10, 'text/plain', null, null),
        makeFileMetadata('f2', 'b.txt', 20, 'text/plain', null, null)
      ];
      const records: HistoryEntryRecord[] = historyEntriesFromOutbound(spec, files, 'completed', '', 12345);
      expect(records.length).assertEqual(2);
      expect(records[0].direction).assertEqual('outgoing');
      expect(records[0].peerFingerprint).assertEqual('fp-hist');
      expect(records[0].peerAlias).assertEqual(spec.targetAlias);
      expect(records[0].fileName).assertEqual('a.txt');
      expect(records[0].size).assertEqual(10);
      expect(records[0].finishedAtMs).assertEqual(12345);
      expect(records[0].terminalState).assertEqual('completed');
      expect(records[1].fileName).assertEqual('b.txt');
    });

    it('historyEntriesFromOutbound_fileSourcesParam', 0, async () => {
      const spec: OutboundSpec = specFor('fp-hist', PinPromptPolicy.FAIL_FAST);
      const files: FileMetadata[] = [
        makeFileMetadata('f1', 'a.txt', 10, 'text/plain', null, null),
        makeFileMetadata('f2', 'b.txt', 20, 'text/plain', null, null)
      ];
      const sources: Record<string, string> = { 'f1': '/sandbox/a.txt' };
      const records: HistoryEntryRecord[] = historyEntriesFromOutbound(spec, files,
        'failed', 'connection_lost', 12345, sources);
      // fileSources 参：源路径按 fileId 映射入史，缺键 ''，fileType 透传
      expect(records[0].sourcePath).assertEqual('/sandbox/a.txt');
      expect(records[0].fileType).assertEqual('text/plain');
      expect(records[1].sourcePath).assertEqual('');
      expect(records[0].terminalState).assertEqual('failed');
      expect(records[0].reason).assertEqual('connection_lost');
      // 调用点锚：失败终态入史经会话 fileSources（settle 路径同源）
      const state: DepsState = new DepsState();
      const executor: ControlledExecutor = new ControlledExecutor((): string | null => null);
      const coordinator: OutboundCoordinator = makeCoordinator(executor, state);
      coordinator.enqueueOutbound(specFor('fp-src', PinPromptPolicy.FAIL_FAST), sourcesFor());
      executor.settle(0, false, 'connection_lost');
      await flush();
      expect(state.historyMirror.length).assertEqual(1);
      expect(state.historyMirror[0].sourcePath).assertEqual('/sandbox/demo.txt');
      expect(state.historyMirror[0].fileType).assertEqual('text/plain');
    });

    it('batchGroup_cleanedWhenAllTerminal', 0, async () => {
      const state: DepsState = new DepsState();
      const executor: ControlledExecutor = new ControlledExecutor((): string | null => null);
      const coordinator: OutboundCoordinator = makeCoordinator(executor, state);
      // 批 A 单台全终态；批 B 两台部分终态；批 C 最新活跃（并发上限 3，C 于 A 离窗后入窗）
      const idsA: string[] = coordinator.enqueueBatch([specFor('fp-a', PinPromptPolicy.FAIL_FAST)], sourcesFor());
      const idsB: string[] = coordinator.enqueueBatch(
        [specFor('fp-b0', PinPromptPolicy.FAIL_FAST), specFor('fp-b1', PinPromptPolicy.FAIL_FAST)], sourcesFor());
      const idC: string = coordinator.enqueueOutbound(specFor('fp-c', PinPromptPolicy.FAIL_FAST), sourcesFor());
      executor.settle(0, true, '');
      executor.settle(1, true, '');
      await flush();
      expect(coordinator.batchViews().length).assertEqual(3);
      coordinator.pruneTerminalBatches();
      const views: BatchView[] = coordinator.batchViews();
      // A 全终态非最新→清；B 部分终态→不清；C 最新→保留（回链/结果呈现不断档）
      expect(views.length).assertEqual(2);
      expect(views[0].total).assertEqual(2);
      expect(views[0].outcome).assertNull();
      expect(views[0].sessionIdList.includes(idsB[0])).assertTrue();
      expect(views[1].total).assertEqual(1);
      expect(views[1].sessionIdList[0]).assertEqual(idC);
      let containsA: boolean = false;
      for (const view of views) {
        if (view.sessionIdList.includes(idsA[0])) {
          containsA = true;
        }
      }
      expect(containsA).assertFalse();
      // B 补齐终态→全终态；新批 D 入表后 B 非最新→清，最新批保留
      executor.settle(2, true, '');
      await flush();
      coordinator.enqueueOutbound(specFor('fp-d', PinPromptPolicy.FAIL_FAST), sourcesFor());
      coordinator.pruneTerminalBatches();
      const after: BatchView[] = coordinator.batchViews();
      let containsB: boolean = false;
      for (const view of after) {
        if (view.sessionIdList.includes(idsB[0])) {
          containsB = true;
        }
      }
      expect(containsB).assertFalse();
    });
  });
}
