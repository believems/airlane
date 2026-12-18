import Foundation

/// Web 来源文件完成通知的来源分流与模板正文（单源纯函数）：Web share
/// auto-accept 短路会话与 ask 档确认管线浏览器上传两路共用（分歧③
/// 裁决＝m3b 决策记录 #13，BOSS 2026-12-13 拍板）：非剪贴板 Web 文
/// 件完成通知统一走 WebShare 分类门控与 Web 模板——Mac ask 路与
/// auto 路两路一致，且与 Windows 端（两路均 WebShare）对齐。双端通
/// 知分类对齐另一裁决（分歧②＝m3b 决策记录 #12）：多文件混带
/// clipboard.txt 的逐文件写回以 Mac 既有语义为基准，Windows 侧修齐
/// 以对齐（Windows 侧修复在途）；其通知面形态＝Mac 补通知（方向 B，
/// m3b 决策记录 #14：混带/全判据剪贴板文本写回发 clipboardSync 专用
/// 单发＋通用完成面计数改落盘口径），Web 模板 count 与 size 两槽输
/// 入由调用方取落盘口径（落盘项数与同源集合的字节和）。
enum WebShareCompletionNotice {
    /// 文件完成通知的来源分流：Web 合成对端走 Web 分享分类，协议设备
    /// 来源走传输结果分类。剪贴板形态由调用前的专用分支（clipboardSync
    /// 分类）消化，不进入本判定。
    enum Routing: Equatable {
        case webShare
        case transferResult
    }

    /// 来源判定＝alias 精确等值（WebShareServer 合成 RegisterDto 恒注
    /// 入 webPeerAlias；合成指纹与真 peer 同形态不可判，别名即唯一信
    /// 号）。
    static func routing(senderAlias: String) -> Routing {
        senderAlias == WebShareServer.webPeerAlias ? .webShare : .transferResult
    }

    /// 标题：与设备来源接收通知区隔的 Web 专属文案（两路同构）。
    static var titleText: String {
        AirLaneLocalization.localized("Received from Web browser")
    }

    /// 正文：count/size 模板（两路同构，插值槽经 localized 表值模板
    /// 落地，单复数按英文语法区分；count/size 两槽输入均落盘口径＝
    /// 落盘项数与同源集合字节和，m3b 决策记录 #14）。
    static func bodyText(fileCount: Int, totalSize: Int64) -> String {
        let size = ByteCountFormatter.string(fromByteCount: totalSize, countStyle: .file)
        let countText = AirLaneLocalization.currentLanguage == .simplifiedChinese
            ? "\(fileCount) 项"
            : "\(fileCount) item\(fileCount == 1 ? "" : "s")"
        return AirLaneLocalization
            .localized("Web browser upload · \\(count) · \\(size)")
            .replacingOccurrences(of: "\\(count)", with: countText)
            .replacingOccurrences(of: "\\(size)", with: size)
    }
}
