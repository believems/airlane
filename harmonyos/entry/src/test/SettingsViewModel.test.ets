import { describe, it, expect } from '@ohos/hypium';
import { PeerView, SettingsSnapshot, mergeSnapshot } from '../main/ets/runtime/Snapshot';
import { AppViewModel } from '../main/ets/ui/AppModels';
import { EngineRuntime, EngineParts, EngineHooks, DecisionResolver } from '../main/ets/runtime/EngineRuntime';
import { SessionPinSlot, PinPromptOutcome } from '../main/ets/runtime/OutboundCoordinator';
import { OutboundExecutor, OutboundSpec, OutboundResult } from '../main/ets/core/transfer/OutboundQueue';
import { EventHub } from '../main/ets/core/session/EventHub';
import { PeerRegistry } from '../main/ets/core/discovery/PeerRegistry';
import { HistoryStore } from '../main/ets/store/HistoryStore';
import { PeerStore } from '../main/ets/store/PeerStore';
import { SettingsStore, defaultSettings } from '../main/ets/store/SettingsStore';
import { AssetPinStore } from '../main/ets/store/AssetPinStore';
import { IncomingRequest } from '../main/ets/policy/IncomingTransferHandler';
import { SettingsViewModel, pinInputError, trustedPeerViews, nextVersionTapCount, pickerClearOffered,
  targetDeviceNameOf, VERSION_TAP_WINDOW_MS, VERSION_TAP_TRIGGER } from '../main/ets/ui/viewmodel/SettingsViewModel';
import { HistoryEntryRecord } from '../main/ets/core/history/HistoryPrune';

function peer(fingerprint: string, trusted: boolean): PeerView {
  const view: PeerView = {
    fingerprint: fingerprint,
    alias: fingerprint,
    noteAlias: null,
    deviceModel: 'Model',
    deviceType: 'mobile',
    address: '192.168.1.2',
    port: 53317,
    online: true,
    trusted: trusted,
    favorite: false,
    lastSeenMs: 0,
    manual: false
  };
  return view;
}

/** 占位出站执行器（设置面单测零出站消费）。 */
class UnusedExecutor implements OutboundExecutor {
  async start(_spec: OutboundSpec, sessionId: string): Promise<OutboundResult> {
    const result: OutboundResult = { sessionId: sessionId, success: false, failureCode: 'unused' };
    return result;
  }

  async cancelInFlight(_sessionId: string): Promise<void> {
  }
}

/** 占位本次 PIN 临时面（设置面单测零 PIN 消费）。 */
class UnusedSessionPin implements SessionPinSlot {
  hold(_fingerprint: string, _pin: string): void {
  }

  resolve(_fingerprint: string): string | null {
    return null;
  }

  release(_fingerprint: string): void {
  }
}

/** 最小引擎件（引擎不 start——零网络零心跳，仅满足构造签名）。 */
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
 * 间谍 dispatch：saveSettings 只记录收到的设置快照（不持久不发事件）——
 * 设置写入的回读断言源；调用次数以 saveCalls 为准。
 */
class SpyDispatch extends EngineRuntime {
  saved: SettingsSnapshot = defaultSettings();
  saveCalls: number = 0;

  constructor() {
    super(minimalParts(), minimalHooks(), null);
  }

  saveSettings(snapshot: SettingsSnapshot): void {
    this.saved = snapshot;
    this.saveCalls += 1;
  }
}

/** 目标清除用例的写前设置档：剪贴板目标 fp-a（文本同步关）/截图目标 fp-b/别名非默认。 */
function targetedSettings(): SettingsSnapshot {
  const settings: SettingsSnapshot = defaultSettings();
  settings.clipboardTarget = 'fp-a';
  settings.clipboardTextSync = false;
  settings.screenshotTarget = 'fp-b';
  settings.alias = '本机别名';
  return settings;
}

/** 历史终态记录（目标名称回溯解析用例：指纹/别名/完成时刻可指定）。 */
function historyRecord(fingerprint: string, alias: string, finishedAtMs: number): HistoryEntryRecord {
  const record: HistoryEntryRecord = {
    direction: 'incoming',
    peerFingerprint: fingerprint,
    peerAlias: alias,
    fileName: 'f.txt',
    size: 1,
    finishedAtMs: finishedAtMs,
    terminalState: 'completed',
    reason: ''
  };
  return record;
}

export default function settingsViewModelTest() {
  describe('settingsViewModelTest', () => {
    it('pinInputError_lengthAndMatchMatrix', 0, () => {
      // 合法：4 位与 16 位边界+两次一致
      expect(pinInputError('1234', '1234')).assertEqual('');
      expect(pinInputError('1234567890123456', '1234567890123456')).assertEqual('');
      // 长度不符：3 位/17 位/非数字
      expect(pinInputError('123', '123')).assertEqual('pin_err_length');
      expect(pinInputError('12345678901234567', '12345678901234567')).assertEqual('pin_err_length');
      expect(pinInputError('abcd', 'abcd')).assertEqual('pin_err_length');
      expect(pinInputError('12a4', '12a4')).assertEqual('pin_err_length');
      // 两次不一致
      expect(pinInputError('1234', '1235')).assertEqual('pin_err_mismatch');
      expect(pinInputError('1234', '')).assertEqual('pin_err_mismatch');
      // 空保存提示走关闭钮
      expect(pinInputError('', '')).assertEqual('pin_err_empty');
    });

    it('trustedPeerViews_filtersTrustedOnly', 0, () => {
      const input: PeerView[] = [
        peer('fp-a', true),
        peer('fp-b', false),
        peer('fp-c', true)
      ];
      const trusted: PeerView[] = trustedPeerViews(input);
      expect(trusted.map((p: PeerView): string => p.fingerprint).join(',')).assertEqual('fp-a,fp-c');
      expect(trustedPeerViews([]).length).assertEqual(0);
    });

    it('nextVersionTapCount_firstAndClearedToStart', 0, () => {
      // 首点/清零态：prevCount=0 任意 elapsed 一律返 1（本轮第 1 次）
      expect(nextVersionTapCount(0, 0)).assertEqual(1);
      expect(nextVersionTapCount(0, 999999)).assertEqual(1);
    });

    it('nextVersionTapCount_windowChainIncrements', 0, () => {
      // 窗口内递增链
      expect(nextVersionTapCount(1, 100)).assertEqual(2);
      expect(nextVersionTapCount(2, 500)).assertEqual(3);
      expect(nextVersionTapCount(3, 500)).assertEqual(4);
    });

    it('nextVersionTapCount_triggerShape', 0, () => {
      // 触发形态：prevCount=4 且窗口内返 5（调用方清零并进台）
      expect(nextVersionTapCount(4, 500)).assertEqual(5);
      expect(nextVersionTapCount(4, 1000)).assertEqual(5);
    });

    it('nextVersionTapCount_expiredResetsToFirst', 0, () => {
      // 超窗重置：elapsed>窗口本轮作废，从 1 重计（行为表全行覆盖）
      expect(nextVersionTapCount(1, 1001)).assertEqual(1);
      expect(nextVersionTapCount(2, 1001)).assertEqual(1);
      expect(nextVersionTapCount(3, 1001)).assertEqual(1);
      expect(nextVersionTapCount(4, 1001)).assertEqual(1);
    });

    it('nextVersionTapCount_windowBoundaryInclusive', 0, () => {
      // 边界含等号：elapsed 恰等窗口仍算同轮（≤ 语义钉死）
      expect(nextVersionTapCount(2, 1000)).assertEqual(3);
    });

    it('nextVersionTapCount_defensiveInputsClamp', 0, () => {
      // 防御输入：值域外 prevCount 一律归 1
      expect(nextVersionTapCount(-1, 0)).assertEqual(1);
      expect(nextVersionTapCount(5, 0)).assertEqual(1);
      expect(nextVersionTapCount(99, 100)).assertEqual(1);
    });

    it('versionTapConstants_pinned', 0, () => {
      // 常量钉值：窗口 1000ms、触发 5 次
      expect(VERSION_TAP_WINDOW_MS).assertEqual(1000);
      expect(VERSION_TAP_TRIGGER).assertEqual(5);
    });

    it('pickerClearOffered_onlyWhenTargetSet', 0, () => {
      // 清除入口显示条件：未选择（''）无物可清不提供；已设目标指纹才提供
      expect(pickerClearOffered('')).assertFalse();
      expect(pickerClearOffered('fp-a')).assertTrue();
    });

    it('setClipboardTarget_clearWritesEmptyAndKeepsOtherFields', 0, () => {
      // 已设剪贴板目标→清除：写入目标为空、其余域持久值原样、面板挂起态关闭
      const model: AppViewModel = new AppViewModel();
      model.applySnapshot(mergeSnapshot(1, [], [], null, [], targetedSettings(), ''));
      const spy: SpyDispatch = new SpyDispatch();
      const vm: SettingsViewModel = new SettingsViewModel();
      vm.pickerTarget = 'clipboard';
      vm.setClipboardTarget(model, spy, '');
      expect(spy.saveCalls).assertEqual(1);
      expect(spy.saved.clipboardTarget).assertEqual('');
      expect(spy.saved.clipboardTextSync).assertFalse();
      expect(spy.saved.screenshotTarget).assertEqual('fp-b');
      expect(spy.saved.alias).assertEqual('本机别名');
      expect(vm.pickerTarget).assertEqual('');
      // 引擎发快照→模型回读：目标设备行读到「未选择」态（''）
      model.applySnapshot(mergeSnapshot(2, [], [], null, [], spy.saved, ''));
      expect(vm.settings(model).clipboardTarget).assertEqual('');
    });

    it('setScreenshotTarget_clearWritesEmptyAndKeepsClipboardTarget', 0, () => {
      // 截图目标清除同形：截图目标置空、剪贴板目标不受牵连、面板挂起态关闭
      const model: AppViewModel = new AppViewModel();
      model.applySnapshot(mergeSnapshot(1, [], [], null, [], targetedSettings(), ''));
      const spy: SpyDispatch = new SpyDispatch();
      const vm: SettingsViewModel = new SettingsViewModel();
      vm.pickerTarget = 'screenshot';
      vm.setScreenshotTarget(model, spy, '');
      expect(spy.saveCalls).assertEqual(1);
      expect(spy.saved.screenshotTarget).assertEqual('');
      expect(spy.saved.clipboardTarget).assertEqual('fp-a');
      expect(vm.pickerTarget).assertEqual('');
    });

    it('targetDeviceNameOf_registryHitResolvesNoteAliasFirst', 0, () => {
      // 目标在设备表现册：解析名称（备注名优先），现册形态（无离线后缀）
      const noted: PeerView = peer('aabbccdd', true);
      noted.noteAlias = '小T的电脑';
      const name = targetDeviceNameOf('aabbccdd', [peer('00112233', false), noted], []);
      expect(name.alias).assertEqual('小T的电脑');
      expect(name.fromRegistry).assertTrue();
    });

    it('targetDeviceNameOf_fingerprintMatchCaseInsensitive', 0, () => {
      // 指纹比对归一口径：对端 hex 大小写形态互达（现册与历史回溯同判）
      const upper = targetDeviceNameOf('AABBCCDD', [peer('aabbccdd', false)], []);
      expect(upper.alias).assertEqual('aabbccdd');
      const fromHistory = targetDeviceNameOf('AABBCCDD', [], [historyRecord('aabbccdd', '客厅手机', 1)]);
      expect(fromHistory.alias).assertEqual('客厅手机');
    });

    it('targetDeviceNameOf_historyFallbackResolvesLatestAlias', 0, () => {
      // 目标不在册（重启后注册表空）：持久历史按指纹取最新记录的 peerAlias
      const history: HistoryEntryRecord[] = [
        historyRecord('aabbccdd', '客厅手机', 100),
        historyRecord('aabbccdd', '小T的电脑', 200),
        historyRecord('00112233', '别家设备', 300)
      ];
      const name = targetDeviceNameOf('aabbccdd', [], history);
      expect(name.alias).assertEqual('小T的电脑');
      expect(name.fromRegistry).assertFalse();
    });

    it('targetDeviceNameOf_unresolvableReturnsEmptyForPrefixFallback', 0, () => {
      // 册与历史均无该指纹：''＝解析不到（页面回落指纹前 8 位呈现，不谎报）
      const name = targetDeviceNameOf('11223344', [peer('aabbccdd', false)], [historyRecord('aabbccdd', 'x', 1)]);
      expect(name.alias).assertEqual('');
      expect(name.fromRegistry).assertFalse();
      expect(targetDeviceNameOf('', [], []).alias).assertEqual('');
    });
  });
}