import { describe, it, expect } from '@ohos/hypium';
import { PeerView } from '../main/ets/runtime/Snapshot';
import { pinInputError, trustedPeerViews, nextVersionTapCount, VERSION_TAP_WINDOW_MS, VERSION_TAP_TRIGGER } from '../main/ets/ui/viewmodel/SettingsViewModel';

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
  });
}