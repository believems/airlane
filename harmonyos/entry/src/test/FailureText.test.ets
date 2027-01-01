import { describe, it, expect } from '@ohos/hypium';
import { failureTextKey } from '../main/ets/ui/viewmodel/FailureText';

export default function failureTextTest() {
  describe('failureTextTest', () => {
    it('settle_error_mapsToSaveFailedCopy', 0, () => {
      // 落盘收尾失败码→落盘失败提示文案键（失败页消费该键渲染易懂提示）
      expect(failureTextKey('settle_error')).assertEqual('done_fail_settle_error');
    });

    it('otherReasons_passThroughRaw', 0, () => {
      // 其余原因返 ''＝原样呈现（透传诊断文本/已本地化超时文案不二次映射）
      expect(failureTextKey('')).assertEqual('');
      expect(failureTextKey('connection_lost')).assertEqual('');
      expect(failureTextKey('sha256_mismatch')).assertEqual('');
      expect(failureTextKey('upload_oversize')).assertEqual('');
      expect(failureTextKey('已超时自动拒绝')).assertEqual('');
    });
  });
}
