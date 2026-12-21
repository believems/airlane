import { describe, it, expect } from '@ohos/hypium';
import { AccessGate, AccessDecision, evaluateAccess } from '../main/ets/core/security/AccessPolicy';

/**
 * AccessPolicy 单测：门卫四档×信任态 8 组合决策矩阵
 * （off 恒拒/full 恒放行/trusted_only 信任放行否则拒/ask 信任放行否则待确认）。
 */
export default function accessPolicyTest() {
  describe('AccessPolicyTest', () => {
    it('evaluateAccess_matrix', 0, () => {
      // 枚举钉值：四档字符串形态与决策三态数值序
      expect(AccessGate.OFF).assertEqual('off');
      expect(AccessGate.TRUSTED_ONLY).assertEqual('trusted_only');
      expect(AccessGate.ASK).assertEqual('ask');
      expect(AccessGate.FULL_ACCESS).assertEqual('full_access');
      expect(AccessDecision.REJECT).assertEqual(0);
      expect(AccessDecision.AWAIT_DECISION).assertEqual(1);
      expect(AccessDecision.ALLOW).assertEqual(2);
      // off：信任与否恒拒
      expect(evaluateAccess(AccessGate.OFF, true)).assertEqual(AccessDecision.REJECT);
      expect(evaluateAccess(AccessGate.OFF, false)).assertEqual(AccessDecision.REJECT);
      // trusted_only：信任放行，不信任拒
      expect(evaluateAccess(AccessGate.TRUSTED_ONLY, true)).assertEqual(AccessDecision.ALLOW);
      expect(evaluateAccess(AccessGate.TRUSTED_ONLY, false)).assertEqual(AccessDecision.REJECT);
      // ask：信任放行，不信任进待确认（awaiting_acceptance）
      expect(evaluateAccess(AccessGate.ASK, true)).assertEqual(AccessDecision.ALLOW);
      expect(evaluateAccess(AccessGate.ASK, false)).assertEqual(AccessDecision.AWAIT_DECISION);
      // full_access：信任与否恒放行
      expect(evaluateAccess(AccessGate.FULL_ACCESS, true)).assertEqual(AccessDecision.ALLOW);
      expect(evaluateAccess(AccessGate.FULL_ACCESS, false)).assertEqual(AccessDecision.ALLOW);
    });
  });
}
