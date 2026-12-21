import { describe, it, expect } from '@ohos/hypium';
import { PinCheckInputs, checkReceiverPin, inboundRejectStatus } from '../main/ets/core/security/ReceiverPinGate';

/**
 * ReceiverPinGate 单测：PIN 三分支（关→放行；启用有码→比对；启用码不可得
 * →放行 fail-open 防锁死）与入站拒绝判序（403 指纹先于 401 PIN，0=放行交门卫）。
 * PIN 值一律以占位串表达，不入断言文本。
 */
export default function receiverPinGateTest() {
  describe('ReceiverPinGateTest', () => {
    it('checkReceiverPin_threeBranches', 0, () => {
      // 分支一：PIN 关——任意提交（含缺失）放行
      const disabledNull: PinCheckInputs = { pinEnabled: false, storedPin: null, submittedPin: null };
      const disabledWithStored: PinCheckInputs = { pinEnabled: false, storedPin: 'pin-stub', submittedPin: null };
      const disabledMismatch: PinCheckInputs = { pinEnabled: false, storedPin: 'pin-stub', submittedPin: 'other-stub' };
      expect(checkReceiverPin(disabledNull)).assertTrue();
      expect(checkReceiverPin(disabledWithStored)).assertTrue();
      expect(checkReceiverPin(disabledMismatch)).assertTrue();
      // 分支二：启用且存储非空码——对码放行，错码/缺失拒
      const correct: PinCheckInputs = { pinEnabled: true, storedPin: 'pin-stub', submittedPin: 'pin-stub' };
      const wrong: PinCheckInputs = { pinEnabled: true, storedPin: 'pin-stub', submittedPin: 'other-stub' };
      const missing: PinCheckInputs = { pinEnabled: true, storedPin: 'pin-stub', submittedPin: null };
      expect(checkReceiverPin(correct)).assertTrue();
      expect(checkReceiverPin(wrong)).assertFalse();
      expect(checkReceiverPin(missing)).assertFalse();
      // 分支三：启用但码不可得（null/空串）——放行（fail-open 防锁死，
      // 与「启用未设码」共用分支）；任意提交均放行
      const storedNull: PinCheckInputs = { pinEnabled: true, storedPin: null, submittedPin: 'pin-stub' };
      const storedNullNoSubmit: PinCheckInputs = { pinEnabled: true, storedPin: null, submittedPin: null };
      const storedEmpty: PinCheckInputs = { pinEnabled: true, storedPin: '', submittedPin: 'pin-stub' };
      const storedEmptyNoSubmit: PinCheckInputs = { pinEnabled: true, storedPin: '', submittedPin: null };
      expect(checkReceiverPin(storedNull)).assertTrue();
      expect(checkReceiverPin(storedNullNoSubmit)).assertTrue();
      expect(checkReceiverPin(storedEmpty)).assertTrue();
      expect(checkReceiverPin(storedEmptyNoSubmit)).assertTrue();
    });

    it('inboundRejectStatus_ordering', 0, () => {
      // 判序单源：指纹不符恒 403（此时不看 pinOk——403 先于 401）
      expect(inboundRejectStatus(false, true)).assertEqual(403);
      expect(inboundRejectStatus(false, false)).assertEqual(403);
      // 指纹符而 PIN 不过→401
      expect(inboundRejectStatus(true, false)).assertEqual(401);
      // 两者过→0 放行交门卫
      expect(inboundRejectStatus(true, true)).assertEqual(0);
    });
  });
}
