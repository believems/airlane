import Foundation

/// Direction of an active browser share link: `send` lets browsers download
/// files offered by this Mac, `receive` lets browsers upload files to it.
enum WebShareMode: String, Sendable, CaseIterable {
    case send
    case receive
}

/// A file offered through a browser share link.
struct WebShareFile: Codable, Hashable, Sendable, Identifiable {
    let id: String
    let fileName: String
    let size: Int64
    let contentType: String
}

/// A browser that opened the share link, as shown on the host's request cards.
struct WebShareRequest: Identifiable, Hashable, Sendable {
    let sessionId: String
    let deviceInfo: String
    let ip: String
    let pending: Bool

    var id: String { sessionId }
}

/// UI snapshot of the current web share session.
struct WebShareState: Equatable, Sendable {
    static let inactive = WebShareState(active: false, mode: .send, files: [], requests: [], autoAccept: false, pin: nil)

    let active: Bool
    let mode: WebShareMode
    let files: [WebShareFile]
    let requests: [WebShareRequest]
    let autoAccept: Bool
    let pin: String?
}

/// Options applied when a web share link is started.
struct WebShareOptions: Sendable {
    var autoAccept: Bool = false
    var pin: String? = nil

    init(autoAccept: Bool = false, pin: String? = nil) {
        self.autoAccept = autoAccept
        self.pin = pin
    }
}

/// PIN gate outcome for a browser request, mirroring the dedicated exception
/// types of the reference implementation: `unauthorized` answers 401,
/// `rateLimited` answers 429 after too many wrong attempts.
enum WebSharePinFailure: Error, Equatable, Sendable {
    case unauthorized
    case rateLimited
}

/// JSON body of `prepare-download`: the accepted session plus the file list.
struct WebSharePrepareDownloadResponse: Codable, Sendable {
    struct FileEntry: Codable, Sendable {
        let id: String
        let fileName: String
        let size: Int64
    }

    let sessionId: String
    let files: [FileEntry]
}

/// JSON body the browser sends to `prepare-web-upload`.
struct WebShareUploadPrepareRequest: Codable, Sendable {
    struct UploadFile: Codable, Sendable {
        let id: String
        let fileName: String
        let size: Int64
        let fileType: String
    }

    var files: [UploadFile]
}

/// Outcome of a browser upload preparation routed into the receive pipeline.
struct WebShareUploadPreparation: Sendable {
    let sessionID: String
    let tokens: [String: String]

    var responseStatus: Int { 200 }
}

/// Guest-page text injected into the HTML. Mirrors the reference
/// implementation's shared string table so both pages render the same
/// wording across languages.
struct WebSharePageStrings: Sendable {
    let htmlLang: String
    let pinPrompt: String
    let pick: String
    let waiting: String
    let incorrectPin: String
    let rateLimited: String
    let busy: String
    let declined: String
    let timedOut: String
    let tooLarge: String
    let requestFailed: String
    let uploading: String
    let sentFiles: String
    let sentFile: String
    let noneAccepted: String
    let uploadFailed: String

    static func forCurrentUILanguage() -> WebSharePageStrings {
        switch AirLaneLocalization.currentLanguage {
        case .simplifiedChinese:
            return WebSharePageStrings(
                htmlLang: "zh-CN",
                pinPrompt: "请输入 PIN",
                pick: "选择并上传文件",
                waiting: "等待 AirLane 接收…",
                incorrectPin: "PIN 不正确",
                rateLimited: "请求过于频繁，请稍后重试",
                busy: "接收方正忙于其他传输",
                declined: "接收方已拒绝",
                timedOut: "等待接收超时",
                tooLarge: "文件过大或数量过多",
                requestFailed: "请求失败：",
                uploading: "正在上传",
                sentFiles: "已发送 {count} 个文件",
                sentFile: "已发送 {count} 个文件",
                noneAccepted: "没有文件被接受",
                uploadFailed: "上传失败"
            )
        case .english:
            return WebSharePageStrings(
                htmlLang: "en",
                pinPrompt: "Enter PIN",
                pick: "Choose files to upload",
                waiting: "Waiting for AirLane…",
                incorrectPin: "Incorrect PIN",
                rateLimited: "Too many requests; try again later.",
                busy: "The receiver is busy with another transfer.",
                declined: "The receiver declined",
                timedOut: "The request timed out",
                tooLarge: "The selection is too large",
                requestFailed: "Request failed: ",
                uploading: "Uploading",
                sentFiles: "Sent {count} files",
                sentFile: "Sent {count} file",
                noneAccepted: "No files were accepted",
                uploadFailed: "Upload failed"
            )
        }
    }

    /// JSON object literal embedded in the page script; keys match the
    /// reference page script's `s` table.
    func toJsonLiteral() -> String {
        let fields: [(String, String)] = [
            ("htmlLang", htmlLang),
            ("pinPrompt", pinPrompt),
            ("pick", pick),
            ("waiting", waiting),
            ("incorrectPin", incorrectPin),
            ("rateLimited", rateLimited),
            ("busy", busy),
            ("declined", declined),
            ("timedOut", timedOut),
            ("tooLarge", tooLarge),
            ("requestFailed", requestFailed),
            ("uploading", uploading),
            ("sentFiles", sentFiles),
            ("sentFile", sentFile),
            ("noneAccepted", noneAccepted),
            ("uploadFailed", uploadFailed),
        ]
        let entries = fields.map { key, value in
            "\(WebShareHtml.javaScriptStringLiteral(key)):\(WebShareHtml.javaScriptStringLiteral(value))"
        }
        return "{\(entries.joined(separator: ","))}"
    }
}
