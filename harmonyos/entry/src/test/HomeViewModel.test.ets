import { describe, it, expect } from '@ohos/hypium';
import { AppSnapshot, PeerView, mergeSnapshot } from '../main/ets/runtime/Snapshot';
import { HomeViewModel, sortedPeerViews, manualPeerInputError,
  RefreshTimer, refreshSettle, REFRESH_MAX_MS } from '../main/ets/ui/viewmodel/HomeViewModel';
import { AppViewModel } from '../main/ets/ui/AppModels';
import { EngineRuntime, EngineParts, EngineHooks, DecisionResolver, ManualPeerOutcome } from '../main/ets/runtime/EngineRuntime';
import { EventHub } from '../main/ets/core/session/EventHub';
import { PeerRegistry } from '../main/ets/core/discovery/PeerRegistry';
import { HistoryStore } from '../main/ets/store/HistoryStore';
import { PeerStore } from '../main/ets/store/PeerStore';
import { SettingsStore, defaultSettings } from '../main/ets/store/SettingsStore';
import { AssetPinStore } from '../main/ets/store/AssetPinStore';
import { SessionPinSlot, PinPromptOutcome } from '../main/ets/runtime/OutboundCoordinator';
import { OutboundExecutor, OutboundSpec, OutboundResult } from '../main/ets/core/transfer/OutboundQueue';
import { IncomingRequest } from '../main/ets/policy/IncomingTransferHandler';

function peer(fingerprint: string, online: boolean, favorite: boolean): PeerView {
  const view: PeerView = {
    fingerprint: fingerprint,
    alias: fingerprint,
    noteAlias: null,
    deviceModel: 'Model',
    deviceType: 'mobile',
    address: '192.168.1.2',
    port: 53317,
    online: online,
    trusted: false,
    favorite: favorite,
    lastSeenMs: 0,
    manual: false
  };
  return view;
}

const FP64 = 'a1b2c3d4e5f60718293a4b5c6d7e8f90a1b2c3d4e5f60718293a4b5c6d7e8f90';

/** 假计时面：上限回调登记可观测，手动 fire 推竞态（不等待真实 2.5s）。 */
class FakeRefreshTimer implements RefreshTimer {
  scheduled: (() => void)[] = [];
  cancelledIds: number[] = [];
  private nextId: number = 1;

  schedule(callback: () => void, _ms: number): number {
    const id: number = this.nextId;
    this.nextId += 1;
    this.scheduled.push(callback);
    return id;
  }

  cancel(id: number): void {
    this.cancelledIds.push(id);
  }

  fireCap(): void {
    const callback: (() => void) | undefined = this.scheduled.shift();
    if (callback !== undefined) {
      callback();
    }
  }
}

/** 占位出站执行器（rescan 面单测零出站消费）。 */
class UnusedExecutor implements OutboundExecutor {
  async start(_spec: OutboundSpec, sessionId: string): Promise<OutboundResult> {
    const result: OutboundResult = { sessionId: sessionId, success: false, failureCode: 'unused' };
    return result;
  }

  async cancelInFlight(_sessionId: string): Promise<void> {
  }
}

/** 占位本次 PIN 临时面（rescan 面单测零 PIN 消费）。 */
class UnusedSessionPin implements SessionPinSlot {
  hold(_fingerprint: string, _pin: string): void {
  }

  resolve(_fingerprint: string): string | null {
    return null;
  }

  release(_fingerprint: string): void {
  }
}

/** 挂起动作 resolve 持有器（类字段承载——闭包内赋值可观测）。 */
class ActionHandle {
  resolve: (() => void) | null = null;
}

/** 最小 fake 件（rescan/getSnapshot 覆写消费，引擎不 start——零网络零心跳）。 */
function minimalParts(): EngineParts {
  const parts: EngineParts = {
    identity: { certPem: 'cert-pem', keyPem: 'key-pem', fingerprintHex: 'fp-own' },
    announcerStart: (): Promise<void> => Promise.resolve(),
    serverStart: (_resolver: DecisionResolver,
      _established: (sessionId: string, request: IncomingRequest) => void,
      _declined: (request: IncomingRequest, reason: string) => void): Promise<void> => Promise.resolve(),
    executor: new UnusedExecutor(),
    registry: new PeerRegistry(null, 'fp-own'),
    hub: new EventHub(null),
    history: new HistoryStore(null),
    notes: new PeerStore(null),
    settings: new SettingsStore(null),
    pinStore: new AssetPinStore(null),
    sessionPin: new UnusedSessionPin()
  };
  return parts;
}

function minimalHooks(): EngineHooks {
  const hooks: EngineHooks = {
    incomingDecide: (_request: IncomingRequest): Promise<boolean | null> => Promise.resolve(true),
    pinPrompt: (_targetAlias: string, _targetFingerprint: string): Promise<PinPromptOutcome | null> =>
      Promise.resolve(null)
  };
  return hooks;
}

/**
 * 假 dispatch（EngineRuntime 子类覆写异步动作面）：rescan/probePeer 挂起
 * Promise 手动 settle/fail 驱动收尾竞态；getSnapshot 钉序快照供收尾重建断言。
 */
class FakeDispatch extends EngineRuntime {
  rescanCalls: number = 0;
  snapshotSequence: number = 7;
  hangRescan: boolean = true;
  probeCalls: string[] = [];
  hangProbe: boolean = false;
  forgetCalls: string[] = [];
  private resolveRescan: (() => void) | null = null;
  private rejectRescan: ((err: Error) => void) | null = null;
  private resolveProbe: ((outcome: ManualPeerOutcome) => void) | null = null;

  constructor() {
    super(minimalParts(), minimalHooks(), null);
  }

  async rescan(): Promise<void> {
    this.rescanCalls += 1;
    if (!this.hangRescan) {
      return;
    }
    return new Promise<void>((resolve: () => void, reject: (err: Error) => void): void => {
      this.resolveRescan = resolve;
      this.rejectRescan = reject;
    });
  }

  async probePeer(address: string, port: number, fingerprint: string): Promise<ManualPeerOutcome> {
    this.probeCalls.push(`${address}:${port}:${fingerprint}`);
    if (!this.hangProbe) {
      const outcome: ManualPeerOutcome = { ok: true, errorText: '' };
      return outcome;
    }
    return new Promise<ManualPeerOutcome>((resolve: (outcome: ManualPeerOutcome) => void): void => {
      this.resolveProbe = resolve;
    });
  }

  getSnapshot(): AppSnapshot {
    return mergeSnapshot(this.snapshotSequence, [], [], null, [], defaultSettings(), '');
  }

  forgetPeer(fingerprint: string): void {
    this.forgetCalls.push(fingerprint);
  }

  settleRescan(): void {
    const resolve: (() => void) | null = this.resolveRescan;
    this.resolveRescan = null;
    if (resolve !== null) {
      resolve();
    }
  }

  failRescan(): void {
    const reject: ((err: Error) => void) | null = this.rejectRescan;
    this.rejectRescan = null;
    if (reject !== null) {
      reject(new Error('rescan failed'));
    }
  }

  settleProbe(): void {
    const resolve: ((outcome: ManualPeerOutcome) => void) | null = this.resolveProbe;
    this.resolveProbe = null;
    if (resolve !== null) {
      const outcome: ManualPeerOutcome = { ok: true, errorText: '' };
      resolve(outcome);
    }
  }
}

export default function homeViewModelTest() {
  describe('homeViewModelTest', () => {
    it('sortedPeerViews_favoriteFirstOfflineBottom', 0, () => {
      const input: PeerView[] = [
        peer('online-rest-1', true, false),
        peer('online-fav', true, true),
        peer('offline-fav', false, true),
        peer('offline-rest', false, false),
        peer('online-rest-2', true, false)
      ];
      const sorted: PeerView[] = sortedPeerViews(input);
      expect(sorted.map((p: PeerView): string => p.fingerprint).join(','))
        .assertEqual('online-fav,online-rest-1,online-rest-2,offline-fav,offline-rest');
    });

    it('sortedPeerViews_stableWithinPartition', 0, () => {
      const input: PeerView[] = [
        peer('b', true, false),
        peer('a', true, false),
        peer('c', true, false)
      ];
      const sorted: PeerView[] = sortedPeerViews(input);
      expect(sorted.map((p: PeerView): string => p.fingerprint).join(',')).assertEqual('b,a,c');
    });

    it('manualPeerInputError_validTriple', 0, () => {
      expect(manualPeerInputError('192.168.1.21', '53317', FP64)).assertEqual('');
      expect(manualPeerInputError(' 10.0.0.1 ', ' 1 ', FP64.toUpperCase())).assertEqual('');
    });

    it('manualPeerInputError_addressBranch', 0, () => {
      expect(manualPeerInputError('999.1.1.1', '53317', FP64)).assertEqual('manual_err_address');
      expect(manualPeerInputError('abc', '53317', FP64)).assertEqual('manual_err_address');
      expect(manualPeerInputError('1.2.3', '53317', FP64)).assertEqual('manual_err_address');
      expect(manualPeerInputError('', '53317', FP64)).assertEqual('manual_err_address');
    });

    it('manualPeerInputError_portBranch', 0, () => {
      expect(manualPeerInputError('192.168.1.21', '0', FP64)).assertEqual('manual_err_port');
      expect(manualPeerInputError('192.168.1.21', '70000', FP64)).assertEqual('manual_err_port');
      expect(manualPeerInputError('192.168.1.21', 'abc', FP64)).assertEqual('manual_err_port');
      expect(manualPeerInputError('192.168.1.21', '65535', FP64)).assertEqual('');
    });

    it('manualPeerInputError_fingerprintBranch', 0, () => {
      expect(manualPeerInputError('192.168.1.21', '53317', FP64.substring(1))).assertEqual('manual_err_fingerprint');
      expect(manualPeerInputError('192.168.1.21', '53317', `${FP64}0`)).assertEqual('manual_err_fingerprint');
      expect(manualPeerInputError('192.168.1.21', '53317', 'zz')).assertEqual('manual_err_fingerprint');
      expect(manualPeerInputError('192.168.1.21', '53317', '')).assertEqual('manual_err_fingerprint');
    });

    it('refreshMaxMs_pinned', 0, () => {
      expect(REFRESH_MAX_MS).assertEqual(2500);
    });

    it('refresh_reentryIgnoredWhileInFlight', 0, async () => {
      const timer: FakeRefreshTimer = new FakeRefreshTimer();
      const vm: HomeViewModel = new HomeViewModel(timer);
      const dispatch: FakeDispatch = new FakeDispatch();
      const model: AppViewModel = new AppViewModel();
      const first: Promise<void> = vm.refresh(model, dispatch);
      expect(vm.refreshing).assertTrue();
      // 转圈在途再触发（下拉/空态/头部任一入口）重入忽略不叠发
      await vm.refresh(model, dispatch);
      expect(dispatch.rescanCalls).assertEqual(1);
      expect(vm.refreshing).assertTrue();
      dispatch.settleRescan();
      await first;
      expect(vm.refreshing).assertFalse();
      // 收尾快照重建（settled 抬序由引擎侧发，VM 只消费 getSnapshot）
      const applied: AppSnapshot | null = model.snapshot;
      expect(applied !== null).assertTrue();
      if (applied !== null) {
        expect(applied.sequence).assertEqual(7);
      }
      // 自然收尾撤销上限计时
      expect(timer.cancelledIds.length).assertEqual(1);
    });

    it('refresh_capSettlesWhileActionInFlight', 0, async () => {
      const timer: FakeRefreshTimer = new FakeRefreshTimer();
      const vm: HomeViewModel = new HomeViewModel(timer);
      const dispatch: FakeDispatch = new FakeDispatch();
      const model: AppViewModel = new AppViewModel();
      const first: Promise<void> = vm.refresh(model, dispatch);
      expect(vm.refreshing).assertTrue();
      // 上限先到收尾（动作仍挂起）——转圈不超 2.5s
      timer.fireCap();
      await first;
      expect(vm.refreshing).assertFalse();
      const applied: AppSnapshot | null = model.snapshot;
      expect(applied !== null).assertTrue();
      if (applied !== null) {
        expect(applied.sequence).assertEqual(7);
      }
      // 上限收尾后动作迟到完成不二次收尾不重投影（迟到发现经正常事件链）
      dispatch.snapshotSequence = 9;
      dispatch.settleRescan();
      await Promise.resolve();
      await Promise.resolve();
      const late: AppSnapshot | null = model.snapshot;
      if (late !== null) {
        expect(late.sequence).assertEqual(7);
      }
      expect(vm.refreshing).assertFalse();
    });

    it('refresh_actionRejectionStillSettles', 0, async () => {
      const timer: FakeRefreshTimer = new FakeRefreshTimer();
      const vm: HomeViewModel = new HomeViewModel(timer);
      const dispatch: FakeDispatch = new FakeDispatch();
      const model: AppViewModel = new AppViewModel();
      const first: Promise<void> = vm.refresh(model, dispatch);
      dispatch.failRescan();
      await first;
      // 动作异常亦收尾（转圈不卡死）
      expect(vm.refreshing).assertFalse();
    });

    it('refresh_nullDispatchFastPath', 0, async () => {
      const vm: HomeViewModel = new HomeViewModel(new FakeRefreshTimer());
      const model: AppViewModel = new AppViewModel();
      await vm.refresh(model, null);
      expect(vm.refreshing).assertFalse();
      expect(model.snapshot === null).assertTrue();
    });

    it('refreshSettle_actionFirstCancelsCap', 0, async () => {
      const timer: FakeRefreshTimer = new FakeRefreshTimer();
      await refreshSettle(Promise.resolve(), REFRESH_MAX_MS, timer);
      expect(timer.cancelledIds.length).assertEqual(1);
    });

    it('refreshSettle_capFirstNoDoubleSettle', 0, async () => {
      const timer: FakeRefreshTimer = new FakeRefreshTimer();
      const handle: ActionHandle = new ActionHandle();
      const action: Promise<void> = new Promise<void>((resolve: () => void): void => {
        handle.resolve = resolve;
      });
      const settle: Promise<void> = refreshSettle(action, REFRESH_MAX_MS, timer);
      timer.fireCap();
      await settle;
      const cancelsAfterCap: number = timer.cancelledIds.length;
      // 迟到动作完成不二次收尾（恰一次语义）
      const resolve: (() => void) | null = handle.resolve;
      if (resolve !== null) {
        resolve();
      }
      await Promise.resolve();
      await Promise.resolve();
      expect(timer.cancelledIds.length).assertEqual(cancelsAfterCap);
    });

    it('probePeer_reentryIgnoredWhileInFlight', 0, async () => {
      const vm: HomeViewModel = new HomeViewModel(new FakeRefreshTimer());
      const dispatch: FakeDispatch = new FakeDispatch();
      dispatch.hangProbe = true;
      const first: Promise<ManualPeerOutcome | null> = vm.probePeer(dispatch, '192.168.1.50', 53317, 'fp-x');
      expect(vm.probeBusy).assertTrue();
      // 单飞在途再触发（离线行连点）重入忽略不叠发
      const reentry: ManualPeerOutcome | null = await vm.probePeer(dispatch, '192.168.1.51', 53317, 'fp-y');
      expect(reentry === null).assertTrue();
      dispatch.settleProbe();
      const outcome: ManualPeerOutcome | null = await first;
      expect(outcome !== null).assertTrue();
      if (outcome !== null) {
        expect(outcome.ok).assertTrue();
      }
      expect(vm.probeBusy).assertFalse();
      expect(dispatch.probeCalls.join(',')).assertEqual('192.168.1.50:53317:fp-x');
    });

    it('probePeer_nullDispatchNoAction', 0, async () => {
      const vm: HomeViewModel = new HomeViewModel(new FakeRefreshTimer());
      const outcome: ManualPeerOutcome | null = await vm.probePeer(null, '192.168.1.50', 53317, 'fp-x');
      expect(outcome === null).assertTrue();
      expect(vm.probeBusy).assertFalse();
    });

    it('forgetPeer_forwardsToDispatch', 0, () => {
      const vm: HomeViewModel = new HomeViewModel(new FakeRefreshTimer());
      const dispatch: FakeDispatch = new FakeDispatch();
      vm.forgetPeer(dispatch, 'fp-x');
      expect(dispatch.forgetCalls.join(',')).assertEqual('fp-x');
      // dispatch 缺席零动作不炸
      vm.forgetPeer(null, 'fp-y');
      expect(dispatch.forgetCalls.length).assertEqual(1);
    });
  });
}
