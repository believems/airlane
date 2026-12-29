/**
 * LAN 网络选择决策（LocalSend 发现域，纯函数 host 可验）：
 * 组播加组必须经 LAN 承载（WiFi/以太网），蜂窝/蓝牙/VPN 不支持
 * IGMP 加组，排除；候选序 WiFi 优先、以太网次之，同类保持枚举序
 * （稳定排序），空入空出——MulticastAnnouncer 据此做 LAN 准入断言，
 * 无 LAN 显式报错不静默降级。承载值与 connection.NetBearType 同构
 * （纯层零设备依赖，设备面由 MulticastAnnouncer 换算）。
 */

/** 候选网络（netId＋承载类型数组，设备面自 connection 枚举换算）。 */
export interface LanNetCandidate {
  netId: number;
  bearerTypes: number[];
}

/** connection.NetBearType.BEARER_WIFI 同构值。 */
const BEARER_WIFI: number = 1;
/** connection.NetBearType.BEARER_ETHERNET 同构值。 */
const BEARER_ETHERNET: number = 3;

/** LAN 承载优先级：WiFi=0、以太网=1、非 LAN=-1（排除）。 */
function lanRank(bearerTypes: number[]): number {
  if (bearerTypes.includes(BEARER_WIFI)) {
    return 0;
  }
  if (bearerTypes.includes(BEARER_ETHERNET)) {
    return 1;
  }
  return -1;
}

/**
 * 候选过滤＋排序：仅留 LAN 承载，WiFi 先以太网后，同类保持输入序。
 * 空入空出（调用方据此显式报错，不静默降级）。
 */
export function orderLanNetCandidates(candidates: LanNetCandidate[]): LanNetCandidate[] {
  const lan: LanNetCandidate[] = candidates.filter((c: LanNetCandidate): boolean => lanRank(c.bearerTypes) >= 0);
  return lan.sort((a: LanNetCandidate, b: LanNetCandidate): number => lanRank(a.bearerTypes) - lanRank(b.bearerTypes));
}
