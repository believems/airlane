import { describe, it, expect } from '@ohos/hypium';
import { nextAnnounceIntervalMs, burstAccepted, burstGapMs,
  ANNOUNCE_BURST_COUNT, ANNOUNCE_BURST_GAP_MS } from '../main/ets/netstack/MulticastAnnouncer';

/**
 * MulticastAnnouncer announce 定时单测：自适应间隔决策纯函数——
 * 无对端 5s 快 announce（快速发现）、有对端 30s 慢 announce（降组播噪声）；
 * burst 决策纯函数——准入（未 running no-op/重入忽略）与发间间隔（末发零）。
 * 组播报文编解码由 DeviceInfo 测试覆盖（同一编解码路径）。
 */
export default function announceTimingTest() {
  describe('AnnounceTimingTest', () => {
    it('nextAnnounceInterval_fastWhenAlone', 0, () => {
      expect(nextAnnounceIntervalMs(false)).assertEqual(5000);
    });

    it('slowWhenPeersPresent', 0, () => {
      expect(nextAnnounceIntervalMs(true)).assertEqual(30000);
    });

    it('burstConstants_pinned', 0, () => {
      expect(ANNOUNCE_BURST_COUNT).assertEqual(3);
      expect(ANNOUNCE_BURST_GAP_MS).assertEqual(300);
    });

    it('burstAccepted_runningGuard', 0, () => {
      expect(burstAccepted(true, false)).assertTrue();
      // 未 running no-op（复用 sendAnnounce 守卫语义，决策单源可验）
      expect(burstAccepted(false, false)).assertFalse();
      expect(burstAccepted(false, true)).assertFalse();
    });

    it('burstAccepted_reentryIgnored', 0, () => {
      // burst 进行中重入忽略（连发窗口内再次重扫共享在途 burst 不叠发）
      expect(burstAccepted(true, true)).assertFalse();
    });

    it('burstGapMs_lastSendZero', 0, () => {
      expect(burstGapMs(0)).assertEqual(300);
      expect(burstGapMs(1)).assertEqual(300);
      expect(burstGapMs(2)).assertEqual(0);
    });
  });
}
