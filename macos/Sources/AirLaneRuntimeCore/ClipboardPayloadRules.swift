import Foundation

/// 剪贴板负载判定规则（纯函数集，两类判定层级）。
///
/// - 负载级 `isClipboardImagePayload`（单文件三元组）：会话级
///   「整会话单文件」条件不入该规则——`files.count == 1` 由
///   HTTPTransferServer 接收侧判定；
/// - 请求形态级 `isClipboardTextRequest`（会话文件表快照
///   `fileCount` + `fileNames`）：自带单文件约束。
/// - 文本写回短路判据双源关系：`isClipboardTextRequest` 的名称判
///   据为基准形态，server 侧逐文件变体
///   `HTTPTransferServer.isClipboardPayload` 在同名称判据上附加
///   大小（0 < size ≤ 1MB）与 MIME（text/plain）约束——名称形
///   态变更须双点同步（server 侧变体 doc 为对向警示锚点）。
public enum ClipboardPayloadRules {
    /// 剪贴板图片大小上限（64MB）：接收判定与发送侧预检共用，双端同值。
    public static let clipboardImageByteLimit: Int64 = 64 * 1024 * 1024

    /// 兼容 MIME 集：本端新约定与双端自动同步统一 PNG，官方互通兼容
    /// png/jpeg/gif/bmp 四类（分号前、trim、lowercased 后比较）。
    private static let imageMimeTypes: Set<String> = [
        "image/png",
        "image/jpeg",
        "image/gif",
        "image/bmp",
    ]

    /// `clipboard-image.*` 形态的兼容扩展集（Windows 手动发送既有，
    /// 设计稿字面四扩展，不含 jpeg）。
    private static let clipboardImageExtensions: Set<String> = [
        "png", "jpg", "bmp", "gif",
    ]

    /// 官方 `clipboard_*` 形态的兼容扩展集（LocalSend 魔数判定返回
    /// png/jpeg/gif/bmp，jpg 为宽化收录；I4 裁定）。
    private static let officialClipboardExtensions: Set<String> = [
        "png", "jpg", "jpeg", "gif", "bmp",
    ]

    /// 请求形态级判定：剪贴板文本请求的文件形态（自带单文件约束：
    /// `fileCount == 1`）——单个 text/plain 文件，本机发送方固定
    /// clipboard.txt，官方 LocalSend 发 10–13 位数字名的 .txt。
    /// 文件名判定 lastPathComponent + lowercased 后比较。
    public static func isClipboardTextRequest(fileCount: Int, fileNames: [String]) -> Bool {
        guard fileCount == 1, let name = fileNames.first else { return false }
        let fileName = (name as NSString).lastPathComponent.lowercased()
        if fileName == "clipboard.txt" { return true }
        guard fileName.hasSuffix(".txt") else { return false }
        let stem = String(fileName.dropLast(4))
        return (10...13).contains(stem.utf8.count) && stem.utf8.allSatisfy { (48...57).contains($0) }
    }

    /// 负载级判定：大小、MIME、文件名三条件全部满足才命中。
    ///
    /// 文件名与 MIME 判定大小写不敏感；`byteSize` 边界为开下闭上
    /// （0 排除、上限本身命中）。不命中走普通文件接收，现有路径零改动。
    public static func isClipboardImagePayload(
        fileName: String,
        mimeType: String,
        byteSize: Int64
    ) -> Bool {
        guard byteSize > 0, byteSize <= clipboardImageByteLimit else { return false }

        let normalizedMimeType = mimeType
            .split(separator: ";", maxSplits: 1)
            .first?
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .lowercased()
        guard let normalizedMimeType, imageMimeTypes.contains(normalizedMimeType) else {
            return false
        }

        return isClipboardImageFileName(fileName)
    }

    /// 文件名四形态判定（lastPathComponent + lowercased 后比较）：
    /// 1. `clipboard.png`——双端自动同步新约定主形态；
    /// 2. `clipboard-image.<png|jpg|bmp|gif>`——Windows 手动发送既有形态；
    /// 3. `mac_clipboard_<非空纯数字>.png`——macOS 旧版互通形态；
    /// 4. `clipboard_` 前缀 + `<png|jpg|jpeg|gif|bmp>` 扩展——官方
    ///    `clipboard_<日期>_<时间>.<ext>` 的宽化兼容形态（I4 裁定，
    ///    不校验日期结构）。
    private static func isClipboardImageFileName(_ rawFileName: String) -> Bool {
        let fileName = (rawFileName as NSString).lastPathComponent.lowercased()

        if fileName == "clipboard.png" { return true }

        if fileName.hasPrefix("clipboard-image.") {
            let fileExtension = String(fileName.dropFirst("clipboard-image.".count))
            return clipboardImageExtensions.contains(fileExtension)
        }

        if fileName.hasPrefix("mac_clipboard_"), fileName.hasSuffix(".png") {
            let stem = fileName.dropFirst("mac_clipboard_".count).dropLast(".png".count)
            return !stem.isEmpty && stem.utf8.allSatisfy { (48...57).contains($0) }
        }

        if fileName.hasPrefix("clipboard_") {
            let fileExtension = (fileName as NSString).pathExtension
            return officialClipboardExtensions.contains(fileExtension)
        }

        return false
    }
}
