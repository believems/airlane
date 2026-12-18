import Cocoa
import AirLaneConsoleSupport

/// 状态栏菜单里 Web 分享的访问地址行：等宽字体的链接文本加行尾复制
/// 图标，点击整行复制链接并在原位反馈「已复制」，菜单保持打开——菜
/// 单项不带 action，视图自己处理 `mouseUp`（与 `DeviceMenuItemView`
/// 的设备行同一契约）。监听失败（端口被占用等）时改显示错误文案，
/// 不可复制、不画复制图标。
@MainActor
class WebShareAddressMenuItemView: NSView {
    /// 「已复制」反馈停留时长，到期后地址原位恢复。
    private static let copiedFeedbackDuration: TimeInterval = 1.5

    private var address: String?
    private var listenError: String?

    private let textLabel = NSTextField(labelWithString: "")
    private let copyIconView = NSImageView()

    private var isShowingCopied = false {
        didSet { updateContent() }
    }

    /// 可取消的恢复任务。菜单打开期间 `updateMenu` 被挂起、地址行的
    /// 反馈只活在视图内部，恢复不依赖任何菜单重建。
    private var restoreAddressWorkItem: DispatchWorkItem?

    /// 差分重建的就地更新：地址或监听错误变化时重写行内数据并刷新
    /// 呈现；「已复制」反馈在途时先复位（恢复任务指向旧地址语境，随
    /// 数据更新一并作废）。数据等价时短路不动。
    func configure(address: String?, listenError: String?) {
        guard self.address != address || self.listenError != listenError else { return }
        restoreAddressWorkItem?.cancel()
        restoreAddressWorkItem = nil
        isShowingCopied = false
        self.address = address
        self.listenError = listenError
        updateContent()
    }

    init(address: String?, listenError: String?) {
        self.address = address
        self.listenError = listenError
        super.init(frame: NSRect(
            x: 0,
            y: 0,
            width: MenuMetrics.menuWidth,
            height: 28
        ))
        setupUI()
        updateContent()
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    /// 错误文案仅在非空时视为「存在」；保持普通 Optional，让不可复制
    /// 的判断收敛为单个 guard。
    private var errorText: String? {
        guard let listenError, !listenError.isEmpty else { return nil }
        return listenError
    }

    private func setupUI() {
        // 11pt 等宽、246pt 标签宽（x=13 到 259，与 x=267 的复制图标留
        // 8pt 间距；图标右缘 283，与全菜单 13pt 行尾边距对齐）：更长地址
        // 走中部截断保留。
        textLabel.font = .monospacedSystemFont(ofSize: 11, weight: .regular)
        textLabel.lineBreakMode = .byTruncatingMiddle
        textLabel.frame = NSRect(x: 13, y: 6, width: 246, height: 16)
        addSubview(textLabel)

        let iconConfig = NSImage.SymbolConfiguration(pointSize: 16, weight: .regular)
        copyIconView.image = NSImage(systemSymbolName: "doc.on.doc", accessibilityDescription: nil)?
            .withSymbolConfiguration(iconConfig)
        copyIconView.imageAlignment = .alignCenter
        copyIconView.imageScaling = .scaleProportionallyDown
        copyIconView.frame = NSRect(x: 267, y: 6, width: 16, height: 16)
        addSubview(copyIconView)
    }

    // 文案与颜色统一由本方法管理（setupUI 只定字体、折行与布局）；
    // 末尾置脏重画，让 draw 按当前高亮/反馈状态重算最终配色。
    private func updateContent() {
        if let errorText {
            textLabel.textColor = .secondaryLabelColor
            textLabel.stringValue = errorText
            copyIconView.isHidden = true
            return
        }
        copyIconView.isHidden = false
        if isShowingCopied {
            textLabel.textColor = .systemGreen
            textLabel.stringValue = AirLaneLocalization.localized("Copied")
            let checkmarkConfig = NSImage.SymbolConfiguration(pointSize: 16, weight: .regular)
            copyIconView.image = NSImage(systemSymbolName: "checkmark", accessibilityDescription: nil)?
                .withSymbolConfiguration(checkmarkConfig)
            copyIconView.contentTintColor = .systemGreen
        } else {
            textLabel.textColor = .secondaryLabelColor
            textLabel.stringValue = address ?? ""
            let copyConfig = NSImage.SymbolConfiguration(pointSize: 16, weight: .regular)
            copyIconView.image = NSImage(systemSymbolName: "doc.on.doc", accessibilityDescription: nil)?
                .withSymbolConfiguration(copyConfig)
            copyIconView.contentTintColor = .secondaryLabelColor
        }
        needsDisplay = true
    }

    override func draw(_ dirtyRect: NSRect) {
        // 悬停高亮与动作行同一套：读 enclosingMenuItem.isHighlighted 画
        // 圆角选中底（内缩 6/1、圆角 6，全菜单统一）。但「已复制」的绿色
        // 确认色优先于高亮反色——鼠标停在行上也不丢复制成功的反馈；其
        // 余状态文字与图标随高亮在选中色与次级色之间切换。
        if let enclosingMenuItem, enclosingMenuItem.isHighlighted {
            let selectionRect = bounds.insetBy(
                dx: MenuMetrics.highlightInsetX,
                dy: MenuMetrics.highlightInsetY
            )
            let path = NSBezierPath(
                roundedRect: selectionRect,
                xRadius: MenuMetrics.highlightCornerRadius,
                yRadius: MenuMetrics.highlightCornerRadius
            )
            NSColor.selectedContentBackgroundColor.set()
            path.fill()
        }
        if isShowingCopied {
            textLabel.textColor = .systemGreen
            copyIconView.contentTintColor = .systemGreen
        } else if let enclosingMenuItem, enclosingMenuItem.isHighlighted {
            textLabel.textColor = .alternateSelectedControlTextColor
            copyIconView.contentTintColor = .alternateSelectedControlTextColor
        } else {
            textLabel.textColor = .secondaryLabelColor
            copyIconView.contentTintColor = .secondaryLabelColor
        }
    }

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool {
        return true
    }

    // 菜单项不带 action，AppKit 在点击后继续跟踪、mouseUp 落到本视图
    // ——菜单保持打开，与设备行点击行为一致。
    override func mouseUp(with event: NSEvent) {
        copyAddressToPasteboard()
    }

    private func copyAddressToPasteboard() {
        guard errorText == nil, let address, !address.isEmpty else { return }
        let pasteboard = NSPasteboard.general
        pasteboard.clearContents()
        pasteboard.setString(address, forType: .string)
        showCopiedFeedback()
    }

    private func showCopiedFeedback() {
        isShowingCopied = true
        restoreAddressWorkItem?.cancel()
        let workItem = DispatchWorkItem { [weak self] in
            // 停止 Web 分享必然重建菜单（直接重建或经 menuDidClose 的挂
            // 起刷新），本行随之从菜单窗口移除；脱离窗口的视图没有可
            // 恢复的在屏状态。
            guard let self, self.window != nil else { return }
            self.isShowingCopied = false
        }
        restoreAddressWorkItem = workItem
        DispatchQueue.main.asyncAfter(
            deadline: .now() + Self.copiedFeedbackDuration,
            execute: workItem
        )
    }

    // MARK: - Accessibility

    override func isAccessibilityElement() -> Bool {
        return true
    }

    override func accessibilityRole() -> NSAccessibility.Role? {
        return .button
    }

    override func accessibilityLabel() -> String? {
        guard errorText == nil, let address, !address.isEmpty else {
            return errorText
        }
        return AirLaneLocalization.localized("Copy Access Address") + " " + address
    }

    override func accessibilityPerformPress() -> Bool {
        guard errorText == nil, address != nil else { return false }
        copyAddressToPasteboard()
        return true
    }
}
