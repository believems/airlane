import AirLaneConsoleSupport
import AirLaneRuntimeCore
import AppKit
import Foundation
import Testing
@testable import AirLane

/// 菜单行差分就地更新的语言切换回归：configure 的等价短路键只覆盖行数
/// 据与文本键、不含语言——语言切换后行数据等价也必须强制重刷构造时固
/// 化的本地化文本（副题状态词、星标/关闭按钮朗读描述、胶囊文案、传输
/// 卡方向文案与聚合计数）。语言偏好读写落在测试进程自身的 bundle 域
/// （与真实 AirLane 域零接触），语言键逐用例存还原；串行执行防语言键
/// 并发互踩。
@MainActor
@Suite(.serialized)
final class MenuLocalizationRefreshTests {

    private let savedLanguageRawValue = UserDefaults.standard.string(
        forKey: AirLaneLocalization.preferenceKey
    )

    deinit {
        if let savedLanguageRawValue {
            UserDefaults.standard.set(
                savedLanguageRawValue,
                forKey: AirLaneLocalization.preferenceKey
            )
        } else {
            UserDefaults.standard.removeObject(forKey: AirLaneLocalization.preferenceKey)
        }
    }

    private func useLanguage(_ language: AirLaneLanguage) {
        AirLaneLocalization.setCurrentLanguage(language.rawValue)
    }

    private func deviceRowInputs(subtitle: String = "Pixel 8") -> DeviceMenuItemView.RowInputs {
        DeviceMenuItemView.RowInputs(
            actionKey: "action-key",
            groupKey: "group-key",
            forgetKey: "forget-key",
            title: "Pixel 8",
            subtitle: subtitle,
            deviceType: "mobile",
            isFavorite: true,
            canForget: true,
            cardLayout: []
        )
    }

    /// 副题标签：行内两枚 NSTextField 中非标题的那枚（副题含「·」分隔
    /// 的状态词）。
    private func subtitleText(of view: NSView, title: String) -> String? {
        view.subviews
            .compactMap { $0 as? NSTextField }
            .first { $0.stringValue != title }?
            .stringValue
    }

    private func labelValues(of view: NSView) -> [String] {
        view.subviews.compactMap { $0 as? NSTextField }.map(\.stringValue)
    }

    private func glyphDescriptions(of view: NSView) -> [String] {
        let imageViews: [NSImageView] = view.subviews.compactMap { $0 as? NSImageView }
        return imageViews.compactMap { imageView in
            imageView.image?.accessibilityDescription
        }
    }

    @Test func deviceRowSubtitleStatusWordFollowsLanguageSwitch() {
        useLanguage(.simplifiedChinese)
        let view = DeviceMenuItemView(row: deviceRowInputs(), state: .idle)
        #expect(subtitleText(of: view, title: "Pixel 8") == "Pixel 8 · 在线")

        useLanguage(.english)
        view.configure(row: deviceRowInputs(), state: .idle)
        #expect(subtitleText(of: view, title: "Pixel 8") == "Pixel 8 · Online")
    }

    @Test func deviceRowGlyphDescriptionsFollowLanguageSwitch() {
        useLanguage(.simplifiedChinese)
        let view = DeviceMenuItemView(row: deviceRowInputs(), state: .idle)
        #expect(glyphDescriptions(of: view).contains("取消收藏"))
        #expect(glyphDescriptions(of: view).contains("忘记设备"))

        useLanguage(.english)
        view.configure(row: deviceRowInputs(), state: .idle)
        #expect(glyphDescriptions(of: view).contains("Unfavorite"))
        #expect(glyphDescriptions(of: view).contains("Forget device"))
    }

    @Test func brandHeaderCapsuleFollowsLanguageSwitch() {
        useLanguage(.simplifiedChinese)
        let view = BrandHeaderMenuItemView(receivePolicy: .fullAccess)
        let zhCapsule = view.subviews
            .compactMap { $0 as? ReceiveStatusCapsuleView }
            .first
        #expect(zhCapsule?.accessibilityLabel() == "接收状态: 自动接收")

        useLanguage(.english)
        view.configure(receivePolicy: .fullAccess)
        let enCapsule = view.subviews
            .compactMap { $0 as? ReceiveStatusCapsuleView }
            .first
        #expect(enCapsule !== zhCapsule)
        #expect(enCapsule?.accessibilityLabel() == "Receive status: Auto accept")
    }

    @Test func transferCardTextFollowsLanguageSwitch() {
        useLanguage(.simplifiedChinese)
        let cards = [
            StatusMenuTransferCard(id: UUID(), isOutgoing: true, peerName: "Pixel 8")
        ]
        let view = TransferProgressMenuView(cards: cards, overflowCount: 1)
        #expect(labelValues(of: view).contains("正在发送至 Pixel 8…"))
        #expect(labelValues(of: view).contains("还有 1 个传输…"))

        useLanguage(.english)
        view.configure(cards: cards, overflowCount: 1)
        #expect(labelValues(of: view).contains("Sending to Pixel 8..."))
        #expect(labelValues(of: view).contains("1 more transfers..."))
    }

    /// 等价刷新短路语义护栏：行数据、计数与语言均等价时子视图对象原位
    /// 保留（等价刷新零重建）。
    @Test func transferCardEquivalentRefreshKeepsSubviewIdentity() {
        useLanguage(.english)
        let cards = [
            StatusMenuTransferCard(id: UUID(), isOutgoing: true, peerName: "Pixel 8")
        ]
        let view = TransferProgressMenuView(cards: cards, overflowCount: 1)
        let labels = view.subviews.compactMap { $0 as? NSTextField }
        view.configure(cards: cards, overflowCount: 1)
        let refreshedLabels = view.subviews.compactMap { $0 as? NSTextField }
        #expect(labels.count == refreshedLabels.count)
        #expect(zip(labels, refreshedLabels).allSatisfy { $0 === $1 })
    }

    /// 等价刷新短路语义护栏：行数据、态与语言均等价时副题零重写。
    @Test func deviceRowEquivalentRefreshKeepsSubtitle() {
        useLanguage(.english)
        let view = DeviceMenuItemView(row: deviceRowInputs(), state: .idle)
        let subtitle = subtitleText(of: view, title: "Pixel 8")
        view.configure(row: deviceRowInputs(), state: .idle)
        #expect(subtitleText(of: view, title: "Pixel 8") == subtitle)
    }

    /// 行数据变化（副题）在态不变时也须重写呈现——configure 的契约是
    /// 「行数据或连接态变化时重写行内呈现」，副题属行数据。
    @Test func deviceRowSubtitleChangeRefreshesWithoutStateChange() {
        useLanguage(.english)
        let view = DeviceMenuItemView(row: deviceRowInputs(), state: .idle)
        view.configure(row: deviceRowInputs(subtitle: "Pixel 9"), state: .idle)
        #expect(subtitleText(of: view, title: "Pixel 8") == "Pixel 9 · Online")
    }

    @Test func languageTagFollowsLanguageSwitch() {
        useLanguage(.simplifiedChinese)
        let zhTag = AirLaneLocalization.languageTag
        #expect(zhTag == AirLaneLanguage.simplifiedChinese.rawValue)
        useLanguage(.english)
        #expect(AirLaneLocalization.languageTag != zhTag)
        // 同语言重复设置：代次不漂移。
        AirLaneLocalization.setCurrentLanguage(AirLaneLanguage.english.rawValue)
        #expect(AirLaneLocalization.languageTag == AirLaneLanguage.english.rawValue)
        useLanguage(.simplifiedChinese)
        #expect(AirLaneLocalization.languageTag == zhTag)
    }

    @Test func requestIndicatorMessageFollowsLanguageSwitch() {
        useLanguage(.simplifiedChinese)
        let view = RequestIndicatorView(
            message: AirLaneLocalization.localized("Waiting for phone...")
        )
        #expect(labelValues(of: view) == ["正在等待手机…"])

        useLanguage(.english)
        view.configure(message: AirLaneLocalization.localized("Waiting for phone..."))
        #expect(labelValues(of: view) == ["Waiting for phone..."])
    }

    @Test func broadcastRowTitleFollowsLanguageSwitch() {
        useLanguage(.simplifiedChinese)
        let view = BroadcastMenuItemView(state: .idle)
        #expect(labelValues(of: view) == ["所有设备（广播）"])

        useLanguage(.english)
        view.configure(state: .idle)
        #expect(labelValues(of: view) == ["All Devices (Broadcast)"])
        // 连接态仍走 state 通道：勾选态经动态朗读口径核验。
        view.configure(state: .connected)
        #expect(view.accessibilityLabel() == "All Devices (Broadcast), Selected")
    }

    /// 对端 PIN 记忆面新键（弹窗勾选/重记文案/Trusted Devices 分区/去
    /// 抖通知/管理活动）双形态钉死：键缺翻译时英文回退会让中文界面漏
    /// 出英文行，此用例逐键锁定。
    @Test func peerPinMemoryKeysFollowLanguageSwitch() {
        useLanguage(.simplifiedChinese)
        #expect(AirLaneLocalization.localized("Remember this device") == "记住此设备")
        #expect(
            AirLaneLocalization.localized(
                "The entered PIN will replace the PIN remembered for this device."
            ) == "输入的 PIN 将替换此设备已记住的 PIN。"
        )
        #expect(AirLaneLocalization.localized("Remembered PINs") == "已记住的 PIN")
        #expect(AirLaneLocalization.localized("offline peer") == "离线设备")
        #expect(AirLaneLocalization.localized("Clear") == "清除")
        #expect(AirLaneLocalization.localized("Clear remembered PIN") == "清除已记住的 PIN")
        #expect(
            AirLaneLocalization.localized(
                "Remembered PIN storage is unavailable. Peers asking for a PIN will prompt again."
            ) == "已记住 PIN 的存储不可用。对端要求 PIN 时会重新弹出输入。"
        )
        #expect(AirLaneLocalization.localized("Remembered PIN cleared") == "已记住的 PIN 已清除")
        #expect(
            AirLaneLocalization.localized("Pixel 8 requires a PIN. Send manually once to remember it.")
                == "Pixel 8 需要 PIN。手动发送一次即可记住。"
        )

        useLanguage(.english)
        #expect(AirLaneLocalization.localized("Remember this device") == "Remember this device")
        #expect(
            AirLaneLocalization.localized("Pixel 8 requires a PIN. Send manually once to remember it.")
                == "Pixel 8 requires a PIN. Send manually once to remember it."
        )
    }
}
