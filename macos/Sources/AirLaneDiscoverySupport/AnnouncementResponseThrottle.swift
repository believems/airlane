import Foundation

/// UDP announce 回应的同指纹节流判定（纯函数）：对端 announce 报文触
/// 发本机回应（isAnnouncement=false）前的去重闸。判定语义——首响即时
/// （指纹无回应记录即放行），节流窗内的重复 announce 抑制回应，窗过
/// 即再放行。节流只抑回应报文：announce 携带的在场信息（设备注册与
/// lastSeen 刷新）在调用侧先于本判定完成，不受节流影响；本机 30s 周
/// 期广播属发送侧事务，不经此闸。
public enum AnnouncementResponseThrottle {
    /// 指纹的节流键：去空白＋小写归一（与设备身份匹配的归一口径同
    /// 构）——同一设备的不同书写形态落到同一键，回应时间表据此去重。
    public static func key(for fingerprint: String) -> String {
        fingerprint.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
    }

    /// 是否回应该指纹的 announce：`lastRespondedAt` 为各指纹上次回应
    /// 时间表（键经 `key(for:)` 归一），`window` 为节流窗时长。
    public static func shouldRespond(
        fingerprint: String,
        lastRespondedAt: [String: Date],
        now: Date,
        window: TimeInterval
    ) -> Bool {
        guard let lastResponded = lastRespondedAt[key(for: fingerprint)] else {
            return true
        }
        return now.timeIntervalSince(lastResponded) >= window
    }
}
