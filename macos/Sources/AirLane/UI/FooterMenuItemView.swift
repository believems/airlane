import Cocoa
import AirLaneConsoleSupport

/// 状态栏菜单底栏：左侧本机局域网地址（与 Web 分享链接同源）、右侧版本
/// 号（等宽数字）。只读信息行——菜单项无 action 且保持禁用。
@MainActor
class FooterMenuItemView: NSView {
    private static let horizontalMargin: CGFloat = 13
    private static let labelFontSize: CGFloat = 11
    private static let labelHeight: CGFloat = 14

    private let addressLabel = NSTextField(labelWithString: "")

    init() {
        super.init(frame: NSRect(
            x: 0,
            y: 0,
            width: MenuMetrics.menuWidth,
            height: MenuMetrics.actionRowHeight
        ))
        setupContent()
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    /// 差分重建的就地更新：本机地址随网络环境变化（网络切换、地址重
    /// 分配），复用行视图时主动重读——等价时短路不动。版本号取自
    /// bundle 元数据，进程内不变，不参与刷新。
    func refreshAddressIfNeeded() {
        // 本机地址与 Web 分享链接同源：首个私有 IPv4；没有局域网地址时
        // 回退环回地址。
        let address = LocalNetworkIdentity.allPrivateIPv4Addresses().first ?? "127.0.0.1"
        guard addressLabel.stringValue != address else { return }
        addressLabel.stringValue = address
    }

    private func setupContent() {
        let labelY = (MenuMetrics.actionRowHeight - Self.labelHeight) / 2

        addressLabel.font = .systemFont(ofSize: Self.labelFontSize)
        addressLabel.textColor = .tertiaryLabelColor
        addressLabel.frame = NSRect(
            x: Self.horizontalMargin,
            y: labelY,
            width: MenuMetrics.menuWidth / 2,
            height: Self.labelHeight
        )
        addSubview(addressLabel)
        refreshAddressIfNeeded()

        // 版本号读 bundle 元数据（AirLaneAppMetadata.version），不硬编码；
        // 等宽数字让版本位对齐稳定。
        let versionLabel = NSTextField(labelWithString: AirLaneAppMetadata.version)
        versionLabel.font = .monospacedDigitSystemFont(
            ofSize: Self.labelFontSize,
            weight: .regular
        )
        versionLabel.textColor = .tertiaryLabelColor
        // 帧宽口径=渲染 cellSize（含 cell 4pt 内边距，防右缘尾 glyph 裁
        // 剪）：与设备行名称截断同族根因（字面度量帧宽不含 cell 内边
        // 距、必截尾 glyph，探针实证）；4pt 为 NSTextFieldCell 渲染探
        // 针实证的通用 cell 口径（复用 DeviceRowTitleWidth，非设备行
        // 专属），cell 缺席时按 intrinsic + 4 折算回退。右缘锚定：加宽
        // 后 x 左移、右对齐视觉不变。
        let measuredVersionWidth: CGFloat
        if let versionCell = versionLabel.cell {
            measuredVersionWidth = versionCell.cellSize(
                forBounds: NSRect(
                    x: 0,
                    y: 0,
                    width: CGFloat.greatestFiniteMagnitude,
                    height: CGFloat.greatestFiniteMagnitude
                )
            ).width
        } else {
            measuredVersionWidth = versionLabel.intrinsicContentSize.width
                + DeviceRowTitleWidth.cellHorizontalPadding
        }
        let versionWidth = ceil(measuredVersionWidth)
        versionLabel.frame = NSRect(
            x: MenuMetrics.menuWidth - Self.horizontalMargin - versionWidth,
            y: labelY,
            width: versionWidth,
            height: Self.labelHeight
        )
        addSubview(versionLabel)
    }
}
