import CoreGraphics

/// 设备行名称帧宽口径：渲染度量宽（`NSTextFieldCell` 的 cellSize，含
/// 水平内边距）经 ceil 上取整后夹逼 [1, 118]。帧宽必须盖住含内边距的
/// cellSize 整宽：`NSTextFieldCell` 绘制恒占 4pt 水平内边距，帧宽若只
/// 取 `NSString.size` 字面度量，有效文本宽 = 帧宽 − 4 不足字面度量宽，
/// 短名会被 byTruncatingTail 截断（“Admin”→“Ad…”）。字面度量与
/// `NSTextField.intrinsicContentSize`（同口径、不含内边距）均不可单独
/// 作帧宽口径：前者丢内边距，后者作为探针读数仅由
/// `DeviceRowTitleDiagnostics` 诊断通道对账。
public enum DeviceRowTitleWidth {
    /// 名称最大宽度：为对勾与副题保底可读空间，超出部分尾部截断。
    public static let maximumWidth: CGFloat = 118
    /// 帧宽下限：零宽标题的 1pt 占位，避免零宽帧布局退化。
    public static let minimumWidth: CGFloat = 1
    /// `NSTextFieldCell` 水平内边距（渲染探针实证：cellSize 宽 =
    /// `NSString.size` 字面度量宽 + 4）。cell 不可用时按此值折算回退
    /// 度量，保证回退口径与渲染口径一致；诊断通道以同值做口径自洽
    /// 对账。
    public static let cellHorizontalPadding: CGFloat = 4

    /// 度量宽 → 帧宽：ceil 上取整、上限截断、下限托底。
    public static func frameWidth(forMeasuredWidth measuredWidth: CGFloat) -> CGFloat {
        max(min(ceil(measuredWidth), maximumWidth), minimumWidth)
    }
}
