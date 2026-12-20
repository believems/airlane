import AirLaneRuntimeCore
import Foundation

enum DiscoveryIdentity {
    static func fingerprintsMatch(_ lhs: String, _ rhs: String) -> Bool {
        let left = normalizedFingerprint(lhs)
        let right = normalizedFingerprint(rhs)
        return !left.isEmpty && left == right
    }

    /// 归一化转发 RuntimeCore 统一实现（PeerFingerprintNormalization，
    /// 五面共用的单一归一化源）：trim + lowercase 语义等价，各消费面
    /// 输出零变化。
    private static func normalizedFingerprint(_ value: String) -> String {
        PeerFingerprintNormalization.normalized(value)
    }
}
