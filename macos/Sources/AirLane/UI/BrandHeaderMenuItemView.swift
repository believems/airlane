import Cocoa
import AirLaneConsoleSupport
import AirLaneRuntimeCore

/// 状态栏菜单顶部的品牌头：App 图标、产品名与接收状态胶囊。只读信息
/// 行——菜单项无 action 且保持禁用，视图不接管鼠标；胶囊随接收策略与
/// 语言代次变化就地重建、反映最新文案，菜单打开期间沿用既有的刷新挂
/// 起机制。
@MainActor
class BrandHeaderMenuItemView: NSView {
    /// 行内水平边距，与全菜单各行的行首对齐。
    private static let horizontalMargin: CGFloat = 13
    /// 图标展示尺寸；icns 自带全尺寸 representations，AppKit 按此尺寸
    /// 自动选取最佳并插值。
    private static let iconSize: CGFloat = 36
    private static let iconTextSpacing: CGFloat = 12
    private static let nameFontSize: CGFloat = 18

    private var capsuleView: ReceiveStatusCapsuleView
    /// 胶囊当前文案键：接收策略切换时据此判胶囊是否需要重建（文案与
    /// 色调一一对应，键同即胶囊同）；就地更新后随新胶囊同步。
    private var currentCapsuleTextKey: String
    /// 胶囊文案最近一次构建时的语言代次：文案键不含语言，代次不匹配
    /// 时文案须按新语言重建（宽度依新文案重度量）。
    private var currentLanguageTag: String

    /// 胶囊行内帧位（名称与胶囊同列起点）。
    private static var capsuleOriginX: CGFloat {
        Self.horizontalMargin + Self.iconSize + Self.iconTextSpacing
    }

    init(receivePolicy: ReceivePolicy) {
        currentCapsuleTextKey = receivePolicy.menuStatusTextKey
        currentLanguageTag = AirLaneLocalization.languageTag
        capsuleView = ReceiveStatusCapsuleView(
            textKey: receivePolicy.menuStatusTextKey,
            tint: receivePolicy.menuStatusTint
        )
        super.init(frame: NSRect(
            x: 0,
            y: 0,
            width: MenuMetrics.menuWidth,
            height: MenuMetrics.brandHeaderHeight
        ))
        setupContent()
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    /// 差分重建的就地更新：接收策略切换或语言代次变化时重建胶囊子视
    /// 图（胶囊宽度依文案度量，重建即重布；键同而语言已换时文案与宽
    /// 度同样须重取）；键与语言均等价时短路不动。行视图与图标、名称
    /// 等静态部分复用不变。
    func configure(receivePolicy: ReceivePolicy) {
        let languageChanged = AirLaneLocalization.languageTag != currentLanguageTag
        guard receivePolicy.menuStatusTextKey != currentCapsuleTextKey || languageChanged else { return }
        currentCapsuleTextKey = receivePolicy.menuStatusTextKey
        currentLanguageTag = AirLaneLocalization.languageTag
        capsuleView.removeFromSuperview()
        capsuleView = ReceiveStatusCapsuleView(
            textKey: receivePolicy.menuStatusTextKey,
            tint: receivePolicy.menuStatusTint
        )
        capsuleView.frame.origin = NSPoint(x: Self.capsuleOriginX, y: 9)
        addSubview(capsuleView)
    }

    private func setupContent() {
        // 图标与 Dock / Finder 同源，取自 bundle 内的 AppIcon.icns。裸可
        // 执行形态（无 bundle）取不到图时保留空占位——真机图标在场由
        // 打包形态保证，不设兜底装饰图形。
        if let icon = Bundle.main.image(forResource: "AppIcon") {
            let iconView = NSImageView()
            iconView.image = icon
            iconView.imageScaling = .scaleProportionallyUpOrDown
            iconView.frame = NSRect(
                x: Self.horizontalMargin,
                y: (MenuMetrics.brandHeaderHeight - Self.iconSize) / 2,
                width: Self.iconSize,
                height: Self.iconSize
            )
            addSubview(iconView)
        }

        // 竖向组合：名称 18 + 间距 3 + 胶囊 18（高 39），与图标 36 取大者
        // 加上下内边距得到行高 58。
        let contentX = Self.horizontalMargin + Self.iconSize + Self.iconTextSpacing

        let nameLabel = NSTextField(labelWithString: "AirLane")
        nameLabel.font = .systemFont(ofSize: Self.nameFontSize, weight: .medium)
        nameLabel.textColor = .labelColor
        nameLabel.frame = NSRect(x: contentX, y: 30, width: 120, height: 21)
        addSubview(nameLabel)

        capsuleView.frame.origin = NSPoint(x: contentX, y: 9)
        addSubview(capsuleView)
    }
}

/// 接收状态胶囊：状态点 + 一句状态文案的只读指示。语义色调由
/// `ReceiveStatusTint` 携带（纯数据），AppKit 的具体色查找留在本视图层。
@MainActor
class ReceiveStatusCapsuleView: NSView {
    private static let capsuleHeight: CGFloat = 18
    private static let capsuleCornerRadius: CGFloat = 9
    private static let dotDiameter: CGFloat = 7
    private static let font = NSFont.systemFont(ofSize: 11, weight: .medium)
    private static let horizontalPadding: CGFloat = 7
    private static let dotTextSpacing: CGFloat = 5
    /// 11pt 系统字体的行高，用于文字竖向居中。
    private static let textHeight: CGFloat = 13

    private let text: String
    private let tint: ReceiveStatusTint

    init(textKey: String, tint: ReceiveStatusTint) {
        self.text = AirLaneLocalization.localized(textKey)
        self.tint = tint
        let textWidth = (self.text as NSString)
            .size(withAttributes: [.font: Self.font])
            .width
        let width = ceil(
            Self.horizontalPadding * 2 + Self.dotDiameter
                + Self.dotTextSpacing + textWidth
        )
        super.init(frame: NSRect(x: 0, y: 0, width: width, height: Self.capsuleHeight))
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    /// tint → AppKit 语义色（计划既定的视图层映射约定）。
    private var dotColor: NSColor {
        switch tint {
        case .green: .systemGreen
        case .amber: .systemYellow
        case .accent: .controlAccentColor
        case .red: .systemRed
        }
    }

    override func draw(_ dirtyRect: NSRect) {
        // 胶囊容器：圆角 9 的浅底细描边，深浅色由 labelColor 透明度派生。
        let capsulePath = NSBezierPath(
            roundedRect: bounds,
            xRadius: Self.capsuleCornerRadius,
            yRadius: Self.capsuleCornerRadius
        )
        NSColor.labelColor.withAlphaComponent(0.045).setFill()
        capsulePath.fill()
        NSColor.labelColor.withAlphaComponent(0.065).setStroke()
        capsulePath.lineWidth = 0.5
        capsulePath.stroke()

        let dotRect = NSRect(
            x: Self.horizontalPadding,
            y: (bounds.height - Self.dotDiameter) / 2,
            width: Self.dotDiameter,
            height: Self.dotDiameter
        )
        dotColor.setFill()
        NSBezierPath(ovalIn: dotRect).fill()

        let textOrigin = NSPoint(
            x: Self.horizontalPadding + Self.dotDiameter + Self.dotTextSpacing,
            y: (bounds.height - Self.textHeight) / 2
        )
        (text as NSString).draw(
            at: textOrigin,
            withAttributes: [
                .font: Self.font,
                .foregroundColor: NSColor.labelColor
            ]
        )
    }

    // MARK: - Accessibility

    override func isAccessibilityElement() -> Bool {
        true
    }

    override func accessibilityLabel() -> String? {
        // 半角冒号加空格分隔，避免英文态出现全角冒号。
        AirLaneLocalization.localized("Receive status") + ": " + text
    }
}
