import Foundation

/// 静默启动偏好门面（AirLaneVisualEffectsPreference 同构）：无值默认
/// 开（启动仅常驻菜单栏的纯菜单栏形态，LSUIElement 现状行为显式定
/// 档），用户显式关闭后启动序列尾部直显设置窗。生效值解析为参数注
/// 入纯函数供矩阵回归。
enum AirLaneSilentLaunchPreference {
    static let preferenceKey = "airlane.ui.silent-launch.v1"
    static let smartDefaultEnabled = true

    /// 生效值解析（纯函数）：用户值存在且为 Bool 即覆盖注入默认；其余
    /// 形态（无值或非 Bool）回落注入默认（开）。存在性经
    /// object(forKey:) 判别，与特效门面同理。
    static func resolveEffectiveValue(storedObject: Any?, smartDefault: Bool) -> Bool {
        if let userValue = storedObject as? Bool {
            return userValue
        }
        return smartDefault
    }

    /// 当前生效值：标准域存储对象 + 默认开。
    static var effectiveValue: Bool {
        resolveEffectiveValue(
            storedObject: UserDefaults.standard.object(forKey: preferenceKey),
            smartDefault: smartDefaultEnabled
        )
    }

    /// 用户值存在性：仅存储对象为 Bool 时视为已设置。
    static var hasUserValue: Bool {
        (UserDefaults.standard.object(forKey: preferenceKey) as? Bool) != nil
    }

    static func setUserValue(_ enabled: Bool) {
        UserDefaults.standard.set(enabled, forKey: preferenceKey)
    }

    /// 清值回落默认开（存储语义与门面族同构；设置页无恢复入口——
    /// 默认态即无值态）。
    static func resetToSmartDefault() {
        UserDefaults.standard.removeObject(forKey: preferenceKey)
    }
}
