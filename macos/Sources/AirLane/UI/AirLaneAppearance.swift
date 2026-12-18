import AppKit

/// App 内外观三档值（与 AirLaneLanguage 同构的偏好值类型）：system 跟
/// 随系统、light 浅色、dark 深色；rawValue 即持久化串。
enum AirLaneAppearanceMode: String, CaseIterable, Identifiable {
    case system
    case light
    case dark

    var id: String { rawValue }

    /// 选项显示名：英文原文即本地化表键，中文由 AirLaneLocalization 表转换。
    var displayName: String {
        switch self {
        case .system: "Follow System"
        case .light: "Light"
        case .dark: "Dark"
        }
    }

    /// 三档到 NSApp.appearance 的映射（纯函数，回归矩阵钉死）：system
    /// 为 nil——清除强制、回落系统外观；light/dark 取 canonical aqua/
    /// darkAqua，不带高对比度等变体。全 App 深浅解析只读有效外观（设
    /// 置窗材质子类 viewDidChangeEffectiveAppearance、Ink 动态墨色、
    /// SwiftUI colorScheme、状态栏图标渲染键均随 NSApp.appearance 自动
    /// 跟随），本映射是唯一的强制点——不另设任何按档写死的颜色分支。
    var nsAppearance: NSAppearance? {
        switch self {
        case .system: nil
        case .light: NSAppearance(named: .aqua)
        case .dark: NSAppearance(named: .darkAqua)
        }
    }
}

/// 外观偏好门面：UserDefaults 读写模式照 AirLaneLocalization 同构——
/// 无值默认 system 档，非法串写读双双回落 system。
enum AirLaneAppearance {
    static let preferenceKey = "airlane.ui.appearance.v1"
    static let defaultMode = AirLaneAppearanceMode.system

    static var currentMode: AirLaneAppearanceMode {
        let rawValue = UserDefaults.standard.string(forKey: preferenceKey)
        return rawValue.flatMap(AirLaneAppearanceMode.init(rawValue:)) ?? defaultMode
    }

    static func setCurrentMode(_ rawValue: String) {
        let mode = AirLaneAppearanceMode(rawValue: rawValue) ?? defaultMode
        UserDefaults.standard.set(mode.rawValue, forKey: preferenceKey)
    }

    /// 把持久化档位应用到 NSApp（幂等）：启动早期（窗口创建前）应用一
    /// 次与设置窗切换即时生效共用同一入口，保证两路径行为同构。
    @MainActor
    static func applyStoredAppearance() {
        NSApp.appearance = currentMode.nsAppearance
    }
}
