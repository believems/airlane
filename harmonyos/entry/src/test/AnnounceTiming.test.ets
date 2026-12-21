import { describe, it, expect } from '@ohos/hypium';
import { nextAnnounceIntervalMs } from '../main/ets/netstack/MulticastAnnouncer';

/**
 * MulticastAnnouncer announce 定时单测：自适应间隔决策纯函数——
 * 无对端 5s 快 announce（快速发现）、有对端 30s 慢 announce（降组播噪声）。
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
  });
}
