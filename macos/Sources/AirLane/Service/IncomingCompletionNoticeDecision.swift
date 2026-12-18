import Foundation

/// 接收会话完成通知的形态决策（纯函数单源，方向 B＝m3b 决策记录 #14）：
/// 会话完成时两路通知的并发关系——剪贴板专用单发（写回反馈）与通用
/// 完成面（落盘反馈）。输入三信号：剪贴板文本/图片命中（接收侧短路
/// 写回调置位暂存位，文本暂存值=末次命中文本）与落盘项数（完成载荷
/// 带出，剪贴板短路写回项已剔除）。
///
/// 决策口径：剪贴板命中即发专用单发（混带/全判据会话与单文件形态同
/// 口径，正文=末次命中文本预览）；通用完成面计数取落盘项数（不含已
/// 删的剪贴板写回项）；零落盘会话抑制通用完成面（不发「N 项」误导通
/// 知，由剪贴板单发承载）。协议会话（ask/Allow 两路同汇聚）与 Web
/// share 两形态消费同一决策，仅通知实现（分类门控与文案模板）各路
/// 自理。
struct IncomingCompletionNoticeDecision: Equatable {
    /// 剪贴板专用单发形态：文本（正文=末次命中预览）或图片（正文=
    /// 字节数）。
    enum ClipboardNotice: Equatable {
        case text
        case image
    }

    /// 剪贴板专用单发（nil＝本会话无剪贴板写回）。
    let clipboardNotice: ClipboardNotice?

    /// 通用完成面计数（nil＝抑制：零落盘会话不发「N 项」通知）。
    let filesNoticeCount: Int?

    /// 控制台活动去向表述（接收会话完成的「实际去向」行）。
    enum ConsoleActivityDetail: Equatable {
        case writtenToClipboard
        case savedToDownloads
    }

    /// 控制台去向口径（与剪贴板专用单发同源判据，方向 B 同族一致）：
    /// 有剪贴板写回（混带/全判据/单文件形态同口径）记剪贴板去向，
    /// 纯普通（含多文件图片落盘）记落盘去向——通知面与控制台面同一
    /// 决策单源，两口径不漂移。计算属性形态（由 clipboardNotice 派
    /// 生）消除镜像存储槽的同步维护面。
    var consoleActivityDetail: ConsoleActivityDetail {
        clipboardNotice != nil ? .writtenToClipboard : .savedToDownloads
    }

    /// 决策入口：文本与图片暂存位互斥（置位来源分别为逐文件文本短
    /// 路与整会话单文件图片短路，单文件会话二者不可兼得），图片优先
    /// 与完成通知分派的既有形态序一致；防御性穷尽处理同真输入。
    static func resolve(hasClipboardText: Bool, hasClipboardImage: Bool, savedFileCount: Int) -> Self {
        Self(
            clipboardNotice: hasClipboardImage
                ? .image
                : (hasClipboardText ? .text : nil),
            filesNoticeCount: savedFileCount > 0 ? savedFileCount : nil
        )
    }
}
