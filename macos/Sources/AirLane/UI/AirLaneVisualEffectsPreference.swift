import Foundation

/// 特效生效来源：智能默认（编译期架构定档）或用户覆盖值。
enum AirLaneVisualEffectsSource: Equatable {
    case smartDefault
    case userValue
}

/// 界面模糊特效偏好门面（AirLaneAppearance 同构）：无用户值时按编译
/// 期架构智能默认，用户值存在即覆盖。生效值解析为参数注入纯函数供
/// 矩阵回归；读写落 UserDefaults 标准域。
enum AirLaneVisualEffectsPreference {
    static let preferenceKey = "airlane.ui.effects.v1"

    /// 智能默认（编译期常量）：universal 双 slice 各自编译各自定档——
    /// arm64 slice（含 arm64e 家族）判开、x86_64 slice 判关。Rosetta
    /// 转译进程执行的是 x86_64 slice 代码，判关自动成立，与「Rosetta
    /// 跑 x86_64 判关为正确行为」裁决一致；零运行时开销、无 SDK API
    /// 依赖（运行时架构查询 API 不存在于当前 SDK，编译期判定为唯一
    /// 可靠形态）。
    static let smartDefaultEnabled: Bool = {
        #if arch(arm64)
        true
        #else
        false
        #endif
    }()

    /// 生效值解析（纯函数）：用户值存在且为 Bool 即覆盖注入默认；其余
    /// 形态（无值或非 Bool）回落注入默认。存在性必须经
    /// object(forKey:) 判别——bool(forKey:) 无值返回 false，无法区分
    /// 「用户未设置」与「用户显式关」。
    static func resolveEffectiveValue(storedObject: Any?, smartDefault: Bool) -> Bool {
        if let userValue = storedObject as? Bool {
            return userValue
        }
        return smartDefault
    }

    /// 当前生效值：标准域存储对象 + 编译期智能默认。
    static var effectiveValue: Bool {
        resolveEffectiveValue(
            storedObject: UserDefaults.standard.object(forKey: preferenceKey),
            smartDefault: smartDefaultEnabled
        )
    }

    /// 用户值存在性：仅存储对象为 Bool 时视为已设置（非 Bool 形态与无
    /// 值同路回落智能默认）。
    static var hasUserValue: Bool {
        (UserDefaults.standard.object(forKey: preferenceKey) as? Bool) != nil
    }

    /// 生效来源：用户值存在取 userValue，否则 smartDefault。
    static var effectiveSource: AirLaneVisualEffectsSource {
        hasUserValue ? .userValue : .smartDefault
    }

    static func setUserValue(_ enabled: Bool) {
        UserDefaults.standard.set(enabled, forKey: preferenceKey)
    }

    /// 恢复智能默认：移除存储键，生效值回落架构默认。
    static func resetToSmartDefault() {
        UserDefaults.standard.removeObject(forKey: preferenceKey)
    }
}
