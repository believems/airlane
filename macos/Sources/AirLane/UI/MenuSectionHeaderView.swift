import AirLaneConsoleSupport
import Cocoa

/// 分组标题行：「设备 N」——11pt semibold 二级文字色标题 + 右侧三级文字色
/// 计数（N 为卡内设备行数，同名冲突组按展开后的行数计）。
@MainActor
class MenuSectionHeaderView: NSView {
    private let titleLabel = NSTextField(labelWithString: "")
    private let countLabel = NSTextField(labelWithString: "")

    init(title: String, count: Int) {
        super.init(frame: NSRect(x: 0, y: 0, width: MenuMetrics.menuWidth, height: 24))
        setupContent(title: title, count: count)
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    private func setupContent(title: String, count: Int) {
        titleLabel.font = .systemFont(ofSize: 11, weight: .semibold)
        titleLabel.textColor = .secondaryLabelColor
        titleLabel.frame = NSRect(x: 13, y: 5, width: 220, height: 14)
        addSubview(titleLabel)

        countLabel.font = .systemFont(ofSize: 11)
        countLabel.textColor = .tertiaryLabelColor
        countLabel.alignment = .right
        addSubview(countLabel)
        applyContent(title: title, count: count)
    }

    /// 差分重建的就地更新：文案与计数等价时短路（计数帧宽度量是
    /// cellSize 调用，等价短路免无谓度量），不等则重写并按新计数重
    /// 布右缘锚定帧位。
    func configure(title: String, count: Int) {
        guard titleLabel.stringValue != title || countLabel.stringValue != "\(count)" else { return }
        applyContent(title: title, count: count)
    }

    private func applyContent(title: String, count: Int) {
        titleLabel.stringValue = title
        countLabel.stringValue = "\(count)"
        // 帧宽口径=渲染 cellSize（含 cell 4pt 内边距，防右缘尾 glyph 裁
        // 剪）：与设备行名称截断同族根因（字面度量帧宽不含 cell 内边
        // 距、必截尾 glyph，探针实证）；4pt 为 NSTextFieldCell 渲染探
        // 针实证的通用 cell 口径（复用 DeviceRowTitleWidth，非设备行
        // 专属），cell 缺席时按 intrinsic + 4 折算回退。右缘锚定：加宽
        // 后 x 左移、右缘不动。
        let measuredCountWidth: CGFloat
        if let countCell = countLabel.cell {
            measuredCountWidth = countCell.cellSize(
                forBounds: NSRect(
                    x: 0,
                    y: 0,
                    width: CGFloat.greatestFiniteMagnitude,
                    height: CGFloat.greatestFiniteMagnitude
                )
            ).width
        } else {
            measuredCountWidth = countLabel.intrinsicContentSize.width
                + DeviceRowTitleWidth.cellHorizontalPadding
        }
        let countWidth = ceil(measuredCountWidth)
        countLabel.frame = NSRect(
            x: MenuMetrics.menuWidth - 13 - countWidth,
            y: 5,
            width: countWidth,
            height: 14
        )
    }
}
