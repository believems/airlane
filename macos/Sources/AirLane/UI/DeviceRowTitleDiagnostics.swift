import AirLaneConsoleSupport
import AppKit
import CoreGraphics

/// 设备行名称宽度诊断：布局输入（渲染口径 cellSize）与「字面字体度量
/// + 实证内边距」的独立折算值对账，任一条件命中即产出一行日志
/// （FileLogger 通道）；正常路径返回 nil 静默——设备行随菜单重建反
/// 复构建，诊断不得刷屏。布局只采信渲染口径 cellSize；intrinsic 读数
/// 不含内边距，仅作日志对照上下文，不参与任何条件判定。
@MainActor
enum DeviceRowTitleDiagnostics {
    /// 触发条件（任一命中即产出日志行）：
    /// 1. 渲染度量宽超过最终帧宽——标题按上限 118 截断（长名常态，
    ///    非异常），原文与度量值一并落日志，供截断症状复核；
    /// 2. 渲染度量宽与「字面度量宽 + 实证 4pt 内边距」差超过 1pt——
    ///    渲染口径自洽检查。对账取独立折算形态（不以 intrinsic 直接对
    ///    账）的理由：该检查同时绊住两类回归——AppKit 内边距口径漂移
    ///    （4pt 假设失效）与度量路径退回字面口径（差恒为 4pt）；而
    ///    intrinsic 不含内边距，直接对账恒差 4pt 必刷屏，故折算基准取
    ///    同一渲染口径；
    /// 3. 标题含非预期字符（控制/格式/分隔符类标量，会干扰文本测量）。
    ///
    /// - Parameters:
    ///   - title: 设备行名称原文。
    ///   - measuredWidth: 渲染口径度量宽（布局输入，cellSize 产出）。
    ///   - frameWidth: 最终帧宽（`DeviceRowTitleWidth.frameWidth` 产出）。
    ///   - label: 名称标签（intrinsic 对照读数与折算用字体来源）。
    /// - Returns: 诊断日志行；正常路径 nil。
    static func logLine(
        title: String,
        measuredWidth: CGFloat,
        frameWidth: CGFloat,
        label: NSTextField
    ) -> String? {
        let intrinsicWidth = label.intrinsicContentSize.width

        var reasons: [String] = []
        if measuredWidth > frameWidth {
            reasons.append(
                "rendered \(format(measuredWidth)) exceeds frame \(format(frameWidth)) (title truncated at cap)"
            )
        }
        if let literalFont = label.font {
            let literalWidth = (title as NSString).size(
                withAttributes: [.font: literalFont]
            ).width
            let padding = DeviceRowTitleWidth.cellHorizontalPadding
            let divergence = abs(measuredWidth - (literalWidth + padding))
            if divergence > 1 {
                reasons.append(
                    "rendered \(format(measuredWidth)) diverges from literal \(format(literalWidth)) + padding \(format(padding)) by \(format(divergence))pt"
                )
            }
        }
        let unexpected = unexpectedScalars(in: title)
        if !unexpected.isEmpty {
            reasons.append("unexpected scalars: \(unexpected.joined(separator: ", "))")
        }

        guard !reasons.isEmpty else { return nil }
        return "🧪 [DeviceRowTitle] title=\(title.debugDescription)"
            + " intrinsic=\(format(intrinsicWidth))"
            + " rendered=\(format(measuredWidth))"
            + " frame=\(format(frameWidth))"
            + " | \(reasons.joined(separator: "; "))"
    }

    /// 非预期字符：控制（Cc，含换行/制表）、格式（Cf，零宽/双向控制）、
    /// 行/段分隔（Zl/Zp）类标量——不可见或操纵排版的字符会干扰文本测
    /// 量。正常可读文本（中文、emoji、标点、组合记号）不触发。
    private static func unexpectedScalars(in title: String) -> [String] {
        title.unicodeScalars
            .filter { scalar in
                switch scalar.properties.generalCategory {
                case .control, .format, .lineSeparator, .paragraphSeparator:
                    return true
                default:
                    return false
                }
            }
            .map { "U+\(String($0.value, radix: 16, uppercase: true))" }
    }

    private static func format(_ value: CGFloat) -> String {
        String(format: "%.1f", value)
    }
}
