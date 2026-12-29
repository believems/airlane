import { describe, it, expect } from '@ohos/hypium';
import { LanNetCandidate, orderLanNetCandidates } from '../main/ets/core/discovery/LanNetSelection';

/**
 * LAN 网络选择决策单测：组播加组承载过滤＋排序纯函数——
 * WiFi 优先、以太网次之、蜂窝/蓝牙/VPN 排除、同类稳定序、空入空出。
 * 承载值与 connection.NetBearType 同构（CELLULAR=0/WIFI=1/BLUETOOTH=2/
 * ETHERNET=3/VPN=4）。
 */
export default function lanNetSelectionTest() {
  describe('LanNetSelectionTest', () => {
    it('wifiPreferredOverEthernet', 0, () => {
      const input: LanNetCandidate[] = [
        { netId: 101, bearerTypes: [3] },
        { netId: 100, bearerTypes: [1] }
      ];
      const out: LanNetCandidate[] = orderLanNetCandidates(input);
      expect(out.length).assertEqual(2);
      expect(out[0].netId).assertEqual(100);
      expect(out[1].netId).assertEqual(101);
    });

    it('cellularBluetoothVpnExcluded', 0, () => {
      const input: LanNetCandidate[] = [
        { netId: 100, bearerTypes: [0] },
        { netId: 101, bearerTypes: [2] },
        { netId: 102, bearerTypes: [4] }
      ];
      expect(orderLanNetCandidates(input).length).assertEqual(0);
    });

    it('emptyInputEmptyOutput', 0, () => {
      expect(orderLanNetCandidates([]).length).assertEqual(0);
    });

    it('sameBearerStableInputOrder', 0, () => {
      const input: LanNetCandidate[] = [
        { netId: 105, bearerTypes: [1] },
        { netId: 102, bearerTypes: [1] },
        { netId: 109, bearerTypes: [1] }
      ];
      const out: LanNetCandidate[] = orderLanNetCandidates(input);
      expect(out.length).assertEqual(3);
      expect(out[0].netId).assertEqual(105);
      expect(out[1].netId).assertEqual(102);
      expect(out[2].netId).assertEqual(109);
    });

    it('ethernetOnlyKept', 0, () => {
      const input: LanNetCandidate[] = [
        { netId: 100, bearerTypes: [0] },
        { netId: 101, bearerTypes: [3] }
      ];
      const out: LanNetCandidate[] = orderLanNetCandidates(input);
      expect(out.length).assertEqual(1);
      expect(out[0].netId).assertEqual(101);
    });

    it('multiBearerContainingWifiRankedWifi', 0, () => {
      const input: LanNetCandidate[] = [
        { netId: 101, bearerTypes: [3] },
        { netId: 100, bearerTypes: [4, 1] }
      ];
      const out: LanNetCandidate[] = orderLanNetCandidates(input);
      expect(out.length).assertEqual(2);
      expect(out[0].netId).assertEqual(100);
    });

    it('mixedInputFilteredAndOrdered', 0, () => {
      const input: LanNetCandidate[] = [
        { netId: 103, bearerTypes: [3] },
        { netId: 100, bearerTypes: [0] },
        { netId: 102, bearerTypes: [1] },
        { netId: 101, bearerTypes: [4] }
      ];
      const out: LanNetCandidate[] = orderLanNetCandidates(input);
      expect(out.length).assertEqual(2);
      expect(out[0].netId).assertEqual(102);
      expect(out[1].netId).assertEqual(103);
    });

    it('emptyBearerTypesExcluded', 0, () => {
      const input: LanNetCandidate[] = [{ netId: 100, bearerTypes: [] }];
      expect(orderLanNetCandidates(input).length).assertEqual(0);
    });
  });
}
