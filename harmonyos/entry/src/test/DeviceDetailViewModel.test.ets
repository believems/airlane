import { describe, it, expect } from '@ohos/hypium';
import { PeerView } from '../main/ets/runtime/Snapshot';
import { PeerNote } from '../main/ets/store/StoreSchema';
import { pinMemoryState, peerNoteForRename, DeviceDetailViewModel } from '../main/ets/ui/viewmodel/DeviceDetailViewModel';
import { EngineRuntime, EngineParts, EngineHooks, DecisionResolver } from '../main/ets/runtime/EngineRuntime';
import { EventHub } from '../main/ets/core/session/EventHub';
import { PeerRegistry } from '../main/ets/core/discovery/PeerRegistry';
import { HistoryStore } from '../main/ets/store/HistoryStore';
import { PeerStore } from '../main/ets/store/PeerStore';
import { SettingsStore } from '../main/ets/store/SettingsStore';
import { AssetPinStore } from '../main/ets/store/AssetPinStore';
import { SessionPinSlot, PinPromptOutcome } from '../main/ets/runtime/OutboundCoordinator';
import { OutboundExecutor, OutboundSpec, OutboundResult } from '../main/ets/core/transfer/OutboundQueue';
import { IncomingRequest } from '../main/ets/policy/IncomingTransferHandler';

function peer(fingerprint: string, manual: boolean): PeerView {
  const view: PeerView = {
    fingerprint: fingerprint,
    alias: 'PeerAlias',
    noteAlias: null,
    deviceModel: 'Model',
    deviceType: 'mobile',
    address: '192.168.1.2',
    port: 53317,
    online: true,
    trusted: false,
    favorite: false,
    lastSeenMs: 0,
    manual: manual
  };
  return view;
}

/** 占位出站执行器（忘记转发面单测零出站消费）。 */
class UnusedExecutor implements OutboundExecutor {
  async start(_spec: OutboundSpec, sessionId: string): Promise<OutboundResult> {
    const result: OutboundResult = { sessionId: sessionId, success: false, failureCode: 'unused' };
    return result;
  }

  async cancelInFlight(_sessionId: string): Promise<void> {
  }
}

/** 占位本次 PIN 临时面（忘记转发面单测零 PIN 消费）。 */
class UnusedSessionPin implements SessionPinSlot {
  hold(_fingerprint: string, _pin: string): void {
  }

  resolve(_fingerprint: string): string | null {
    return null;
  }

  release(_fingerprint: string): void {
  }
}

/** 假 dispatch（EngineRuntime 子类覆写 forgetPeer 记录转发）。 */
class ForgetDispatch extends EngineRuntime {
  forgetCalls: string[] = [];

  constructor() {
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
    const hooks: EngineHooks = {
      incomingDecide: (_request: IncomingRequest): Promise<boolean | null> => Promise.resolve(true),
      pinPrompt: (_targetAlias: string, _targetFingerprint: string): Promise<PinPromptOutcome | null> =>
        Promise.resolve(null)
    };
    super(parts, hooks, null);
  }

  forgetPeer(fingerprint: string): void {
    this.forgetCalls.push(fingerprint);
  }
}

export default function deviceDetailViewModelTest() {
  describe('deviceDetailViewModelTest', () => {
    it('pinMemoryState_twoStateD8', 0, () => {
      // 已记住：指纹在记忆全集
      expect(pinMemoryState(['fp-a', 'fp-b'], 'fp-a')).assertEqual('remembered');
      // 未知：指纹不在全集（含空集）
      expect(pinMemoryState(['fp-a', 'fp-b'], 'fp-c')).assertEqual('unknown');
      expect(pinMemoryState([], 'fp-a')).assertEqual('unknown');
    });

    it('peerNoteForRename_clearAndManualPreserve', 0, () => {
      // 改名：noteAlias 落新值，manual/address/port 承袭
      const manualPeer: PeerView = peer('fp-m', true);
      const renamed: PeerNote = peerNoteForRename(manualPeer, '  MyNote  ');
      expect(renamed.fingerprint).assertEqual('fp-m');
      expect(renamed.noteAlias).assertEqual('MyNote');
      expect(renamed.manual).assertTrue();
      expect(renamed.address).assertEqual('192.168.1.2');
      expect(renamed.port).assertEqual(53317);
      // 留空（含纯空白）=清除恢复对端别名（noteAlias=null）
      const cleared: PeerNote = peerNoteForRename(manualPeer, '   ');
      expect(cleared.noteAlias).assertNull();
      expect(cleared.manual).assertTrue();
      // 非手动设备改名不引入 manual 位
      const discovered: PeerNote = peerNoteForRename(peer('fp-d', false), 'Note');
      expect(discovered.manual).assertFalse();
      expect(discovered.noteAlias).assertEqual('Note');
    });

    it('forgetPeer_confirmGateAndForward', 0, () => {
      const vm: DeviceDetailViewModel = new DeviceDetailViewModel();
      const dispatch: ForgetDispatch = new ForgetDispatch();
      // 危险确认挂起→确认转发＋关闭
      vm.requestForget();
      expect(vm.forgetConfirmVisible).assertTrue();
      vm.forgetPeer(dispatch, 'fp-a');
      expect(vm.forgetConfirmVisible).assertFalse();
      expect(dispatch.forgetCalls.join(',')).assertEqual('fp-a');
      // 取消不转发
      vm.requestForget();
      vm.cancelForget();
      expect(vm.forgetConfirmVisible).assertFalse();
      expect(dispatch.forgetCalls.length).assertEqual(1);
      // dispatch 缺席零动作不炸（确认态仍关闭）
      vm.requestForget();
      vm.forgetPeer(null, 'fp-b');
      expect(vm.forgetConfirmVisible).assertFalse();
      expect(dispatch.forgetCalls.length).assertEqual(1);
    });
  });
}
