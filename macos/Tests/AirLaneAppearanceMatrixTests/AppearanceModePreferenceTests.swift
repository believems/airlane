import AppKit
import Foundation
import Testing
@testable import AirLane

/// App 内外观三档偏好回归：mode↔NSAppearance 映射与 UserDefaults 往
/// 返。映射是全 App 唯一外观强制点——system 档须为 nil（清除强制、回
/// 落系统外观），light/dark 须 canonical aqua/darkAqua（不带高对比度
/// 等变体），任何偏差都会让设置窗材质子类、Ink 动态墨色与 SwiftUI
/// colorScheme 在强制档下解析错深浅。偏好读写落测试进程自身的
/// bundle 域（与真实 AirLane 域零接触）；外观键以套件级初值快照存/
/// 还原，串行执行防外观键并发互踩。
@MainActor
@Suite(.serialized)
final class AirLaneAppearanceModePreferenceTests {

    /// 套件进入前的外观键初值快照：类型属性在首个用例实例化时求值
    /// 一次（快照点先于任何用例测试体写入，不依赖用例执行顺序），
    /// 全部用例 deinit 统一还原到该值——套件结束保证外观键回到套件
    /// 前状态，用例间的中间写入不参与还原基准。nonisolated：deinit
    /// 是非隔离上下文，快照须非隔离方可在 deinit 中读取还原。
    private nonisolated static let suiteEntryModeRawValue = UserDefaults.standard.string(
        forKey: AirLaneAppearance.preferenceKey
    )

    init() {
        _ = Self.suiteEntryModeRawValue
    }

    deinit {
        let entryModeRawValue = Self.suiteEntryModeRawValue
        if let entryModeRawValue {
            UserDefaults.standard.set(
                entryModeRawValue,
                forKey: AirLaneAppearance.preferenceKey
            )
        } else {
            UserDefaults.standard.removeObject(forKey: AirLaneAppearance.preferenceKey)
        }
    }

    // MARK: - mode↔NSAppearance 映射

    @Test
    func systemModeMapsToNilAppearance() {
        #expect(
            AirLaneAppearanceMode.system.nsAppearance == nil,
            "system 档须映射 nil：非 nil 会把「跟随系统」锁死成固定深浅"
        )
    }

    @Test
    func lightModeMapsToCanonicalAqua() {
        let appearance = AirLaneAppearanceMode.light.nsAppearance
        #expect(
            appearance?.name == NSAppearance.Name.aqua,
            "light 档须映射 canonical aqua：带变体名会让深浅判别矩阵外的名字进入解析链"
        )
    }

    @Test
    func darkModeMapsToCanonicalDarkAqua() {
        let appearance = AirLaneAppearanceMode.dark.nsAppearance
        #expect(
            appearance?.name == NSAppearance.Name.darkAqua,
            "dark 档须映射 canonical darkAqua：带变体名会让深浅判别矩阵外的名字进入解析链"
        )
    }

    @Test
    func allCasesCoverThreeModes() {
        #expect(
            AirLaneAppearanceMode.allCases.map(\.rawValue) == ["system", "light", "dark"],
            "三档枚举须恰为 system/light/dark：设置窗 Picker 与持久化串都以全案例驱动"
        )
    }

    // MARK: - 持久化往返

    @Test
    func unsetPreferenceDefaultsToSystem() {
        UserDefaults.standard.removeObject(forKey: AirLaneAppearance.preferenceKey)
        #expect(
            AirLaneAppearance.currentMode == .system,
            "无存储值须默认跟随系统：首次启动不得强制任何深浅"
        )
    }

    @Test
    func roundTripsThroughUserDefaults() {
        for mode in AirLaneAppearanceMode.allCases {
            AirLaneAppearance.setCurrentMode(mode.rawValue)
            #expect(
                AirLaneAppearance.currentMode == mode,
                "\(mode.rawValue) 档写读往返须一致：读写不同值会把设置窗选择与生效档拆叉"
            )
        }
    }

    @Test
    func invalidRawValueFallsBackToSystem() {
        UserDefaults.standard.set("neon", forKey: AirLaneAppearance.preferenceKey)
        #expect(
            AirLaneAppearance.currentMode == .system,
            "非法存储串须回落 system：外部改动偏好域不得让 App 启动在未定义外观"
        )

        AirLaneAppearance.setCurrentMode("neon")
        #expect(
            UserDefaults.standard.string(forKey: AirLaneAppearance.preferenceKey)
                == AirLaneAppearanceMode.system.rawValue,
            "写入非法串须归一为 system 落盘：持久化层不得出现枚举外取值"
        )
    }
}
