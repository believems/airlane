import Foundation

/// 策略拒绝通知节流窗口：同键（归一化指纹 + 原因）距上次通知
/// ≥ `policyDeclineNoticeInterval` 秒才再次通知（边界含等号）。手动
/// 重试节奏通常在数十秒内，10 分钟窗把一轮重试折叠为一次提示；状态
/// 是进程内内存态，重启清零。
public let policyDeclineNoticeInterval: TimeInterval = 600

/// 策略拒绝通知的纯值节流器（时钟注入，自检台可达）：门控关闭时既
/// 不通知也不记账（重开后的首次拒绝仍可提醒）；过期键在访问时惰性
/// 清理；键字典上限 `maximumTrackedKeys`，超限淘汰最旧键。空指纹用
/// 固定哨兵键——多个无指纹发送方共享同一节流名额，与 Windows 端
/// 同规格。
public struct PolicyDeclineNoticeThrottle: Sendable {
    public static let maximumTrackedKeys = 256

    private struct Key: Hashable, Sendable {
        let fingerprint: String
        let reason: PolicyDeclineReason
    }

    private var lastNotifiedAtByKey: [Key: Date] = [:]
    private var keyOrder: [Key] = []

    public init() {}

    /// 是否应通知：通知闸开启且该键距上次通知已出窗才通知并记账。
    public mutating func shouldNotify(
        fingerprint: String,
        reason: PolicyDeclineReason,
        notificationsEnabled: Bool,
        now: Date
    ) -> Bool {
        guard notificationsEnabled else { return false }
        evictExpiredKeys(now: now)
        let key = Key(fingerprint: Self.keyFingerprint(fingerprint), reason: reason)
        if let lastNotifiedAt = lastNotifiedAtByKey[key],
           now.timeIntervalSince(lastNotifiedAt) < policyDeclineNoticeInterval {
            return false
        }
        if lastNotifiedAtByKey[key] == nil {
            keyOrder.append(key)
        }
        lastNotifiedAtByKey[key] = now
        while keyOrder.count > Self.maximumTrackedKeys {
            let evicted = keyOrder.removeFirst()
            lastNotifiedAtByKey.removeValue(forKey: evicted)
        }
        return true
    }

    private mutating func evictExpiredKeys(now: Date) {
        let expired = lastNotifiedAtByKey.filter {
            now.timeIntervalSince($0.value) >= policyDeclineNoticeInterval
        }
        guard !expired.isEmpty else { return }
        for key in expired.keys {
            lastNotifiedAtByKey.removeValue(forKey: key)
        }
        keyOrder.removeAll { expired.keys.contains($0) }
    }

    private static func keyFingerprint(_ fingerprint: String) -> String {
        let normalized = PeerFingerprintNormalization.normalized(fingerprint)
        return normalized.isEmpty ? "<no-fingerprint>" : normalized
    }
}
