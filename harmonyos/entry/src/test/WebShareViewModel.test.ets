import { describe, it, expect } from '@ohos/hypium';
import { webShareLink } from '../main/ets/ui/viewmodel/WebShareViewModel';
import { WEB_SHARE_PORT, WEB_TOKEN_LENGTH } from '../main/ets/runtime/WebShareLogic';

export default function webShareViewModelTest() {
  describe('webShareViewModelTest', () => {
    it('webShareLink_twoForms', 0, () => {
      const ip: string = '192.168.1.21';
      const bare: string = webShareLink(ip, '');
      expect(bare).assertEqual(`http://${ip}:${WEB_SHARE_PORT}`);
      // 令牌测试桩（断言只比对长度/字符集/等值性，不回显真实令牌值本体）
      const token: string = 'abcd2345';
      expect(token.length).assertEqual(WEB_TOKEN_LENGTH);
      const withToken: string = webShareLink(ip, token);
      expect(withToken).assertEqual(`${bare}/t/${token}`);
      expect(withToken.length).assertEqual(bare.length + '/t/'.length + WEB_TOKEN_LENGTH);
      expect(webShareLink(ip, '')).assertEqual(bare);
    });
  });
}