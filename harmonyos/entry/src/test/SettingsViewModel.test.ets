import { describe, it, expect } from '@ohos/hypium';
import { PeerView } from '../main/ets/runtime/Snapshot';
import { pinInputError, trustedPeerViews } from '../main/ets/ui/viewmodel/SettingsViewModel';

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
  });
}