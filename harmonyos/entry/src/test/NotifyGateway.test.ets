import { describe, it, expect } from '@ohos/hypium';
import { noticeScenario } from '../main/ets/netstack/NotifyGateway';

/**
 * 通知场景映射纯函数单测：terminalState×foreground→通知形态。前台态传输结果
 * 由 S05/S06/S07 页面本体呈现（suppress，A 稿 5.7）；后台态三终态各映射对应
 * 结果通知场景；非终态/未知态恒 suppress（结果通知只在终态发一次）。
 * 拒收气泡降级判定 rejectBubbleEligible 由 ReceiveCoordinator.test 保锚。
 */
export default function notifyGatewayTest() {
  describe('NotifyGatewayTest', () => {
    it('noticeScenario_foregroundSuppresses', 0, () => {
      expect(noticeScenario('completed', true)).assertEqual('suppress');
      expect(noticeScenario('failed', true)).assertEqual('suppress');
      expect(noticeScenario('cancelled', true)).assertEqual('suppress');
    });

    it('noticeScenario_backgroundTerminalKinds', 0, () => {
      expect(noticeScenario('completed', false)).assertEqual('completed');
      expect(noticeScenario('failed', false)).assertEqual('failed');
      expect(noticeScenario('cancelled', false)).assertEqual('cancelled');
    });

    it('noticeScenario_nonTerminalSuppresses', 0, () => {
      expect(noticeScenario('transferring', false)).assertEqual('suppress');
      expect(noticeScenario('queued', false)).assertEqual('suppress');
      expect(noticeScenario('', false)).assertEqual('suppress');
      expect(noticeScenario('unknown_state', false)).assertEqual('suppress');
      expect(noticeScenario('transferring', true)).assertEqual('suppress');
    });
  });
}
