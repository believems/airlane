import CryptoKit
import Darwin
import Foundation

/// Plain-HTTP server dedicated to the web share link (default port 53319).
/// Serves the guest pages and their browser endpoints; the LocalSend
/// protocol API stays on the transfer server. Unlike the compatibility
/// server, connections are kept alive and use long socket timeouts so
/// browser downloads can run for minutes.
final class WebShareServer: @unchecked Sendable {
    /// 浏览器上传合成对端身份的来源槽位（alias 恒该值）。合成指纹与
    /// 真 peer 同为 SHA-256 形态、不可判来源，本槽位即确认管线上唯一
    /// 可判的 Web 来源标记（完成通知分流与来源文案共用；实体设备恰
    /// 同名的理论误伤按 m3b 决策记录 #11 口径接受）。
    static let webPeerAlias = "Web browser"

    private let service: WebShareService
    private let alias: String
    private let port: UInt16
    /// 服务日志出口：默认走全局 logTransfer；自测注入捕获以断言 /t/
    /// 路径令牌段的脱敏形态（口令本体不落日志）。
    private let log: @Sendable (String) -> Void
    private var listener: WebShareListener?
    private weak var transferServer: HTTPTransferServer?

    /// Fails when the share port is already taken; the caller surfaces it
    /// through the console activity channel.
    var onStartFailed: (@Sendable (Error) -> Void)?

    init(
        service: WebShareService,
        alias: String,
        port: UInt16 = NetworkPorts.webSharePort,
        log: @escaping @Sendable (String) -> Void = logTransfer
    ) {
        self.service = service
        self.alias = alias
        self.port = port
        self.log = log
    }

    /// Redirects browser uploads into the receive pipeline of the transfer
    /// server; the app updates it whenever the networking stack restarts.
    func setTransferServer(_ server: HTTPTransferServer) {
        transferServer = server
    }

    /// Binds the share port. `bindAddress` restricts the listener (tests use
    /// the loopback address); nil listens on every interface.
    func start(bindAddress: String? = nil) throws {
        guard listener == nil else { return }
        let listener = WebShareListener(port: port, bindAddress: bindAddress)
        listener.onNewConnection = { [weak self] connection in
            Task.detached(priority: .userInitiated) { [weak self] in
                await self?.processConnection(connection)
            }
        }
        do {
            try listener.start()
        } catch {
            onStartFailed?(error)
            throw error
        }
        self.listener = listener
        log("🌐 Web share server listening on port \(port) via BSD sockets.")
    }

    func stop() {
        listener?.stop()
        listener = nil
        log("🌐 Web share server stopped.")
    }

    var isListening: Bool {
        listener != nil
    }

    // MARK: - Connection loop

    private func processConnection(_ connection: WebShareConnection) async {
        // Web share sockets use long timeouts, so the loop only ends when the
        // peer goes away (recv EOF) or asks to close.
        connectionLoop: while !connection.isClosed {
            do {
                var accumulated = Data()
                var headerData: Data?
                var bodyOffset = 0

                while true {
                    let chunk = try connection.receive()
                    if chunk.isEmpty { break }
                    accumulated.append(chunk)

                    if let range = accumulated.range(of: Data("\r\n\r\n".utf8)) {
                        headerData = accumulated.subdata(in: 0..<range.upperBound)
                        bodyOffset = range.upperBound
                        break
                    }

                    if accumulated.count > 16384 {
                        break
                    }
                }

                guard !accumulated.isEmpty else {
                    connection.close()
                    return
                }

                guard let header = headerData,
                      let requestInfo = HTTPRequestParser.parseHeader(header) else {
                    log("⚠️ [WebShare] Malformed HTTP header from \(connection.remoteDescription).")
                    connection.close()
                    return
                }

                let bodyPrefix = accumulated.subdata(in: bodyOffset..<accumulated.count)
                let rawContentLength = requestInfo.headers["content-length"]
                guard rawContentLength == nil || (Int(rawContentLength!) != nil && Int(rawContentLength!)! >= 0) else {
                    try connection.sendAll(WebShareResponse.badRequest().serialize(keepAlive: false))
                    connection.close()
                    return
                }
                let contentLength = Int(rawContentLength ?? "0") ?? 0
                let isChunked = requestInfo.headers["transfer-encoding"]?.lowercased() == "chunked"
                let keepAlive = requestInfo.headers["connection"]?.lowercased() != "close"

                if requestInfo.path == "/api/localsend/v2/upload" {
                    let response = await handleUpload(
                        requestInfo: requestInfo,
                        connection: connection,
                        bodyPrefix: bodyPrefix,
                        contentLength: contentLength,
                        isChunked: isChunked
                    )
                    try connection.sendAll(response.serialize(keepAlive: keepAlive && !response.forceClose))
                    if keepAlive, !response.forceClose {
                        continue connectionLoop
                    }
                    connection.close()
                    return
                }

                guard isChunked || contentLength <= maximumControlBodyBytes,
                      bodyPrefix.count <= maximumControlBodyBytes else {
                    try connection.sendAll(WebShareResponse.payloadTooLarge().serialize(keepAlive: false))
                    connection.close()
                    return
                }

                var body: Data
                var mutablePrefix = bodyPrefix
                if isChunked {
                    body = try Self.receiveChunkedBody(
                        from: connection,
                        buffer: &mutablePrefix,
                        maximumLength: maximumControlBodyBytes
                    )
                } else {
                    body = Data(bodyPrefix.prefix(contentLength))
                    if contentLength > 0 {
                        while body.count < contentLength {
                            let remaining = contentLength - body.count
                            let chunk = try connection.receive(maxLength: min(remaining, 65536))
                            if chunk.isEmpty { break }
                            body.append(chunk)
                        }
                    }
                }

                let response = await route(
                    method: requestInfo.method,
                    path: requestInfo.path,
                    queryParams: requestInfo.queryParams,
                    headers: requestInfo.headers,
                    body: body,
                    remoteIP: connection.remoteIP
                )

                if response.fileURLForStreamingBody {
                    try streamFileResponse(response, to: connection)
                } else {
                    try connection.sendAll(response.serialize(keepAlive: keepAlive && !response.forceClose))
                }
                if keepAlive, !response.forceClose {
                    continue connectionLoop
                }
                connection.close()
                return
            } catch {
                log("🔌 [WebShare] Connection \(connection.remoteDescription) ended: \(error.localizedDescription)")
                connection.close()
                return
            }
        }
    }

    // MARK: - Routing

    private func route(
        method: String,
        path: String,
        queryParams: [String: String],
        headers: [String: String],
        body: Data,
        remoteIP: String
    ) async -> WebShareResponse {
        log("📥 [WebShare] \(method) \(Self.redactedPathForLogging(path))")

        switch path {
        case "/":
            guard method == "GET" else { return .notFound() }
            return await handleIndex()
        case let tokenPath where tokenPath.hasPrefix("/t/"):
            return await handleTokenIndex(path: tokenPath, method: method, remoteIP: remoteIP)
        case "/api/localsend/v2/prepare-download":
            guard method == "POST" else { return .notFound() }
            return await handlePrepareDownload(
                remoteIP: remoteIP,
                userAgent: headers["user-agent"],
                pin: queryParams["pin"]
            )
        case "/api/localsend/v2/download":
            guard method == "GET" else { return .notFound() }
            return await handleDownload(
                sessionId: queryParams["sessionId"],
                fileId: queryParams["fileId"],
                remoteIP: remoteIP,
                pin: queryParams["pin"]
            )
        case "/api/localsend/v2/prepare-web-upload":
            guard method == "POST" else { return .notFound() }
            return await handlePrepareWebUpload(
                body: body,
                remoteIP: remoteIP,
                userAgent: headers["user-agent"],
                pin: queryParams["pin"]
            )
        default:
            log("⚠️ [WebShare] Unknown route: \(Self.redactedPathForLogging(path))")
            return .notFound()
        }
    }

    /// 路由日志的路径脱敏：`/t/` 前缀的路径令牌段整段打码为
    /// `/t/<redacted>`（口令本体即令牌，不落日志）；其余路径原样输出。
    static func redactedPathForLogging(_ path: String) -> String {
        path.hasPrefix("/t/") ? "/t/<redacted>" : path
    }

    /// /t/{token} 路径令牌门（决策 27）：路由只匹配单段非空 token（空
    /// 段与多段路径 404，非 GET 同 404——与参考实现的段路由不匹配形
    /// 态一致）；token 经一次百分号解码后走 `authorizeBrowserToken` 同
    /// 门验证——命中出内嵌口令页（JS 装回 API 请求，免表单）、错 token
    /// 以表单形态出页供当场改输、锁定窗口 429；口令未启用视同根路径
    /// （任意旧 token 出无门页）。
    private func handleTokenIndex(path: String, method: String, remoteIP: String) async -> WebShareResponse {
        let state = await service.snapshot()
        guard state.active, method == "GET" else { return .notFound() }
        let rawToken = String(path.dropFirst(3))
        guard !rawToken.isEmpty, !rawToken.contains("/") else { return .notFound() }
        let token = rawToken.removingPercentEncoding ?? rawToken
        guard !token.isEmpty else { return .notFound() }

        let verdict = await service.authorizeBrowserToken(address: remoteIP, token: token)
        if verdict.authorized {
            return indexResponse(state: state, pinKnown: state.pin != nil ? token : nil)
        }
        if verdict.rateLimited {
            return WebShareResponse(statusCode: 429, body: Data("Too Many Requests".utf8))
        }
        return indexResponse(state: state, pinKnown: nil)
    }

    private func handleIndex() async -> WebShareResponse {
        let state = await service.snapshot()
        guard state.active else { return .notFound() }
        return indexResponse(state: state, pinKnown: nil)
    }

    private func indexResponse(state: WebShareState, pinKnown: String?) -> WebShareResponse {
        let strings = WebSharePageStrings.forCurrentUILanguage()
        let html = WebShareHtml.render(
            title: alias,
            pinRequired: state.pin != nil,
            mode: state.mode,
            strings: strings,
            pinKnown: pinKnown
        )
        return WebShareResponse(statusCode: 200, contentType: "text/html; charset=utf-8", body: Data(html.utf8))
    }

    private func handlePrepareDownload(remoteIP: String, userAgent: String?, pin: String?) async -> WebShareResponse {
        do {
            guard let handle = try await service.beginBrowserSession(
                address: remoteIP,
                userAgent: userAgent,
                pin: pin
            ) else {
                return .forbidden()
            }

            let decision = await handle.awaitDecision(timeout: WebShareService.decisionTimeout)
            guard let accepted = decision else {
                // The decision window elapsed: decline the parked session so
                // the request card disappears and the waiter is released.
                _ = await service.decline(sessionId: handle.sessionId)
                return .requestTimeout()
            }
            guard accepted else { return .forbidden() }

            guard let payload = await service.prepareDownloadResponse(sessionId: handle.sessionId) else {
                return .forbidden()
            }
            let data = (try? JSONEncoder().encode(payload)) ?? Data()
            return WebShareResponse(statusCode: 200, contentType: "application/json", body: data)
        } catch let failure as WebSharePinFailure {
            return pinFailureResponse(failure)
        } catch {
            return .internalServerError()
        }
    }

    private func handleDownload(
        sessionId: String?,
        fileId: String?,
        remoteIP: String,
        pin: String?
    ) async -> WebShareResponse {
        guard let sessionId, !sessionId.isEmpty, let fileId, !fileId.isEmpty else {
            return .badRequest()
        }

        do {
            guard let offered = try await service.openFile(
                sessionId: sessionId,
                fileId: fileId,
                address: remoteIP,
                pin: pin
            ) else {
                return .notFound()
            }

            log("📤 [WebShare] Sending \(offered.file.fileName) to session \(sessionId).")
            let encodedName = offered.file.fileName.addingPercentEncoding(withAllowedCharacters: .alphanumerics) ?? offered.file.fileName
            let quotedName = offered.file.fileName.replacingOccurrences(of: "\"", with: "%22")
            return WebShareResponse(
                statusCode: 200,
                contentType: offered.file.contentType.isEmpty ? "application/octet-stream" : offered.file.contentType,
                headers: [
                    "Content-Disposition": "attachment; filename=\"\(quotedName)\"; filename*=UTF-8''\(encodedName)",
                ],
                body: Data(),
                fileURL: offered.url,
                fileSize: offered.file.size
            )
        } catch let failure as WebSharePinFailure {
            return pinFailureResponse(failure)
        } catch {
            return .internalServerError()
        }
    }

    private func handlePrepareWebUpload(body: Data, remoteIP: String, userAgent: String?, pin: String?) async -> WebShareResponse {
        do {
            guard let autoAccept = try await service.authorizeBrowserUpload(address: remoteIP, pin: pin) else {
                return .notFound()
            }

            let payload: WebShareUploadPrepareRequest
            do {
                payload = try JSONDecoder().decode(WebShareUploadPrepareRequest.self, from: body)
            } catch {
                return .badRequest()
            }

            let files = payload.files
            let identifiers = Set(files.map(\.id))
            guard !files.isEmpty, identifiers.count == files.count,
                  files.allSatisfy({ $0.size >= 0 && !$0.id.isEmpty && !$0.fileName.isEmpty && !$0.fileType.isEmpty && $0.fileName.utf8.count <= 1_024 }) else {
                return .badRequest()
            }

            // The upload itself is admitted by the receive pipeline under a
            // synthetic web-peer identity, so it flows through the same host
            // confirmation, staging, and progress records as peer uploads.
            let syntheticFingerprint = Self.webPeerFingerprint(remoteIP: remoteIP, userAgent: userAgent)
            let dto = PrepareUploadRequestDto(
                info: RegisterDto(
                    alias: Self.webPeerAlias,
                    version: "2.0",
                    deviceModel: WebShareUserAgent.describe(userAgent),
                    deviceType: "web",
                    fingerprint: syntheticFingerprint,
                    macAddress: nil,
                    port: 1,
                    protocolType: ProtocolType.http.rawValue,
                    download: false
                ),
                files: Dictionary(uniqueKeysWithValues: files.map { file in
                    (file.id, FileDto(
                        id: file.id,
                        fileName: file.fileName,
                        size: file.size,
                        fileType: file.fileType,
                        sha256: nil,
                        preview: nil
                    ))
                })
            )

            guard let transferServer else {
                return .internalServerError()
            }
            let raw = await transferServer.prepareUploadForWebShare(dto: dto, remoteIP: remoteIP, autoAccepted: autoAccept)
            return WebShareResponse(
                statusCode: raw.statusCode,
                contentType: "application/json",
                body: raw.body
            )
        } catch let failure as WebSharePinFailure {
            return pinFailureResponse(failure)
        } catch {
            return .internalServerError()
        }
    }

    private func handleUpload(
        requestInfo: HTTPRequestParser.HeaderInfo,
        connection: WebShareConnection,
        bodyPrefix: Data,
        contentLength: Int,
        isChunked: Bool
    ) async -> WebShareResponse {
        guard let transferServer else { return .internalServerError() }
        let raw = await transferServer.handleWebShareUploadStreaming(
            query: requestInfo.queryParams,
            contentLength: contentLength,
            isChunked: isChunked,
            bodyPrefix: bodyPrefix,
            readChunk: { maxLength in try connection.receive(maxLength: maxLength) },
            readLine: { buffer in try Self.readLine(from: connection, buffer: &buffer) }
        )
        var response = WebShareResponse(statusCode: raw.statusCode, contentType: "application/json", body: raw.body)
        // 上传早失败（claim 校验 403/参数缺失 400/尺寸不符 400 等——在
        // 请求体消费前返回）不保证耗尽已声明请求体：keep-alive 连接上
        // 的残留体会使同连接的后续请求解析错位（客户端连接池复用即触
        // 发）。非 2xx 一律断连兜底——响应先落线再关连接，客户端换新
        // 连接重试，语义不变；成功路径体已流式读尽，维持 keep-alive。
        if !(200...299).contains(response.statusCode) {
            response.forceClose = true
        }
        return response
    }

    // MARK: - Streaming

    private func streamFileResponse(_ response: WebShareResponse, to connection: WebShareConnection) throws {
        guard let fileURL = response.fileURL, let fileSize = response.fileSize else {
            try connection.sendAll(response.serialize(keepAlive: false))
            return
        }
        let header = response.serializeStreamingHeader(totalLength: fileSize, keepAlive: !response.forceClose)
        try connection.sendAll(header)

        let handle = try FileHandle(forReadingFrom: fileURL)
        defer { try? handle.close() }
        var remaining = Int(max(0, fileSize))
        let chunkSize = 65_536
        while remaining > 0 {
            let toRead = min(remaining, chunkSize)
            let chunk = try handle.read(upToCount: toRead)
            guard let chunk, !chunk.isEmpty else { break }
            try connection.sendAll(chunk)
            remaining -= chunk.count
        }
    }

    // MARK: - Helpers

    private func pinFailureResponse(_ failure: WebSharePinFailure) -> WebShareResponse {
        switch failure {
        case .unauthorized:
            log("🔐 [WebShare] PIN rejected for a browser request.")
            return WebShareResponse(statusCode: 401, body: Data())
        case .rateLimited:
            log("🔒 [WebShare] Browser PIN attempts rate limited.")
            return WebShareResponse(statusCode: 429, body: Data())
        }
    }

    /// Stable synthetic peer fingerprint for a browser uploader, mirroring
    /// the reference: SHA-256 over "<ip>|<user agent>" in uppercase hex.
    private static func webPeerFingerprint(remoteIP: String, userAgent: String?) -> String {
        let input = "\(remoteIP)|\(userAgent ?? "")"
        return SHA256.hash(data: Data(input.utf8))
            .map { String(format: "%02X", $0) }
            .joined()
    }

    private static func readLine(from connection: WebShareConnection, buffer: inout Data) throws -> String {
        while true {
            if let range = buffer.range(of: Data("\r\n".utf8)) {
                let lineData = buffer.subdata(in: 0..<range.lowerBound)
                buffer.removeSubrange(0..<range.upperBound)
                return String(data: lineData, encoding: .utf8) ?? ""
            }
            let chunk = try connection.receive()
            if chunk.isEmpty { break }
            buffer.append(chunk)
        }
        return ""
    }

    private static func receiveChunkedBody(
        from connection: WebShareConnection,
        buffer: inout Data,
        maximumLength: Int
    ) throws -> Data {
        var body = Data()
        while true {
            let sizeLine = try readLine(from: connection, buffer: &buffer)
            let trimmedSize = sizeLine.trimmingCharacters(in: .whitespaces)
            guard !trimmedSize.isEmpty, let size = Int(trimmedSize, radix: 16), size >= 0 else {
                throw NSError(
                    domain: "WebShareServer",
                    code: -1,
                    userInfo: [NSLocalizedDescriptionKey: "Invalid chunk size"]
                )
            }
            if size == 0 {
                _ = try readLine(from: connection, buffer: &buffer)
                break
            }
            guard size <= maximumLength - body.count else {
                throw NSError(
                    domain: "WebShareServer",
                    code: -1,
                    userInfo: [NSLocalizedDescriptionKey: "Control request body is too large"]
                )
            }

            var chunkData = Data()
            while chunkData.count < size {
                if !buffer.isEmpty {
                    let toTake = min(buffer.count, size - chunkData.count)
                    chunkData.append(buffer.subdata(in: 0..<toTake))
                    buffer.removeSubrange(0..<toTake)
                } else {
                    let next = try connection.receive(maxLength: size - chunkData.count)
                    if next.isEmpty {
                        throw NSError(
                            domain: "WebShareServer",
                            code: -1,
                            userInfo: [NSLocalizedDescriptionKey: "Truncated chunked body"]
                        )
                    }
                    buffer.append(next)
                }
            }
            body.append(chunkData)
            _ = try readLine(from: connection, buffer: &buffer)
        }
        return body
    }
}

private let maximumControlBodyBytes = 1_048_576

// MARK: - Response model

/// HTTP response for the web share link. Responses with a file body are
/// streamed after the headers instead of being buffered into memory.
struct WebShareResponse {
    let statusCode: Int
    var contentType: String?
    var headers: [String: String]
    var body: Data
    var fileURL: URL?
    var fileSize: Int64?
    var forceClose: Bool = false

    init(
        statusCode: Int,
        contentType: String? = "application/json",
        headers: [String: String] = [:],
        body: Data = Data(),
        fileURL: URL? = nil,
        fileSize: Int64? = nil,
        forceClose: Bool = false
    ) {
        self.statusCode = statusCode
        self.contentType = contentType
        self.headers = headers
        self.body = body
        self.fileURL = fileURL
        self.fileSize = fileSize
        self.forceClose = forceClose
    }

    var fileURLForStreamingBody: Bool {
        fileURL != nil
    }

    static func badRequest() -> WebShareResponse {
        WebShareResponse(statusCode: 400, body: Data("Bad Request".utf8))
    }

    static func payloadTooLarge() -> WebShareResponse {
        WebShareResponse(statusCode: 413, body: Data("Payload Too Large".utf8))
    }

    static func forbidden() -> WebShareResponse {
        WebShareResponse(statusCode: 403, body: Data("Forbidden".utf8))
    }

    static func notFound() -> WebShareResponse {
        WebShareResponse(statusCode: 404, body: Data("Not Found".utf8))
    }

    static func requestTimeout() -> WebShareResponse {
        WebShareResponse(statusCode: 408, body: Data("Request Timeout".utf8))
    }

    static func internalServerError() -> WebShareResponse {
        WebShareResponse(statusCode: 500, body: Data("Internal Server Error".utf8))
    }

    func serialize(keepAlive: Bool) -> Data {
        var serialized = serializeStreamingHeader(totalLength: Int64(body.count), keepAlive: keepAlive)
        serialized.append(body)
        return serialized
    }

    func serializeStreamingHeader(totalLength: Int64, keepAlive: Bool) -> Data {
        var text = "HTTP/1.1 \(statusCode) \(Self.statusPhrase(statusCode))\r\n"
        if let contentType {
            text += "Content-Type: \(contentType)\r\n"
        }
        for (name, value) in headers.sorted(by: { $0.key < $1.key }) {
            text += "\(name): \(value)\r\n"
        }
        text += "Content-Length: \(totalLength)\r\n"
        text += "Server: AirLane-WebShare\r\n"
        text += "Connection: \(keepAlive ? "keep-alive" : "close")\r\n"
        text += "\r\n"
        return Data(text.utf8)
    }

    private static func statusPhrase(_ statusCode: Int) -> String {
        switch statusCode {
        case 200: return "OK"
        case 400: return "Bad Request"
        case 401: return "Unauthorized"
        case 403: return "Forbidden"
        case 404: return "Not Found"
        case 408: return "Request Timeout"
        case 413: return "Payload Too Large"
        case 429: return "Too Many Requests"
        default: return "Internal Server Error"
        }
    }
}

// MARK: - Listener (BSD socket skeleton)

/// BSD-socket accept loop for the web share port. Accepted sockets stay
/// blocking with keep-alive and long timeouts: browser downloads are long
/// connections, unlike the compatibility server's one-shot 120-second mode.
final class WebShareListener: @unchecked Sendable {
    typealias NewConnectionHandler = @Sendable (WebShareConnection) -> Void

    private let port: UInt16
    private let bindAddress: String?
    private let listenerQueue = DispatchQueue(label: "com.airlane.webshare.listener", qos: .userInteractive)
    private let activeSocketsQueue = DispatchQueue(label: "com.airlane.webshare.active")

    private var listeningSocket: Int32 = -1
    private var acceptSource: DispatchSourceRead?
    private var activeSockets: Set<Int32> = []

    var onNewConnection: NewConnectionHandler?

    init(port: UInt16, bindAddress: String? = nil) {
        self.port = port
        self.bindAddress = bindAddress
    }

    func start() throws {
        guard listeningSocket == -1 else { return }

        let socketFD = Darwin.socket(AF_INET, SOCK_STREAM, 0)
        guard socketFD >= 0 else {
            throw Self.makePOSIXError(function: "socket")
        }

        do {
            try Self.configureListeningSocket(socketFD)

            var address = sockaddr_in()
            address.sin_len = UInt8(MemoryLayout<sockaddr_in>.stride)
            address.sin_family = sa_family_t(AF_INET)
            address.sin_port = port.bigEndian
            if let bindAddress {
                guard inet_pton(AF_INET, bindAddress, &address.sin_addr) == 1 else {
                    throw NSError(
                        domain: "WebShareListener",
                        code: -1,
                        userInfo: [NSLocalizedDescriptionKey: "Invalid bind address \(bindAddress)"]
                    )
                }
            } else {
                address.sin_addr = in_addr(s_addr: in_addr_t(0))
            }

            let bindResult = withUnsafePointer(to: &address) { pointer in
                pointer.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                    Darwin.bind(socketFD, $0, socklen_t(MemoryLayout<sockaddr_in>.stride))
                }
            }
            guard bindResult == 0 else {
                throw Self.makePOSIXError(function: "bind")
            }

            guard Darwin.listen(socketFD, SOMAXCONN) == 0 else {
                throw Self.makePOSIXError(function: "listen")
            }

            let source = DispatchSource.makeReadSource(fileDescriptor: socketFD, queue: listenerQueue)
            source.setEventHandler { [weak self] in
                self?.acceptPendingConnections()
            }
            source.setCancelHandler {
                Darwin.close(socketFD)
            }
            source.resume()

            listeningSocket = socketFD
            acceptSource = source
        } catch {
            Darwin.close(socketFD)
            throw error
        }
    }

    func stop() {
        let source = acceptSource
        acceptSource = nil

        if listeningSocket != -1 {
            Darwin.shutdown(listeningSocket, SHUT_RDWR)
            source?.cancel()
            listeningSocket = -1
        } else {
            source?.cancel()
        }

        let sockets = activeSocketsQueue.sync { () -> [Int32] in
            let copy = Array(activeSockets)
            activeSockets.removeAll()
            return copy
        }

        for socketFD in sockets {
            Darwin.shutdown(socketFD, SHUT_RDWR)
            Darwin.close(socketFD)
        }
    }

    private func acceptPendingConnections() {
        while true {
            var storage = sockaddr_storage()
            var length = socklen_t(MemoryLayout<sockaddr_storage>.stride)

            let clientSocket = withUnsafeMutablePointer(to: &storage) { pointer in
                pointer.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                    Darwin.accept(listeningSocket, $0, &length)
                }
            }

            if clientSocket == -1 {
                if errno == EWOULDBLOCK || errno == EAGAIN {
                    break
                }
                if errno != EBADF {
                    logTransfer("❌ [WebShare] accept failed: \(WebShareListener.makePOSIXError(function: "accept").localizedDescription)")
                }
                break
            }

            do {
                try Self.configureAcceptedSocket(clientSocket)
            } catch {
                logTransfer("❌ [WebShare] Failed to configure accepted socket: \(error.localizedDescription)")
                Darwin.close(clientSocket)
                continue
            }

            _ = activeSocketsQueue.sync {
                activeSockets.insert(clientSocket)
            }

            let connection = WebShareConnection(
                socket: clientSocket,
                remoteAddress: storage,
                onClose: { [weak self] closedSocket in
                    _ = self?.activeSocketsQueue.sync {
                        self?.activeSockets.remove(closedSocket)
                    }
                }
            )

            onNewConnection?(connection)
        }
    }

    private static func configureListeningSocket(_ socketFD: Int32) throws {
        var yes: Int32 = 1
        guard setsockopt(socketFD, SOL_SOCKET, SO_REUSEADDR, &yes, socklen_t(MemoryLayout<Int32>.size)) == 0 else {
            throw makePOSIXError(function: "setsockopt(SO_REUSEADDR)")
        }
        guard setsockopt(socketFD, SOL_SOCKET, SO_NOSIGPIPE, &yes, socklen_t(MemoryLayout<Int32>.size)) == 0 else {
            throw makePOSIXError(function: "setsockopt(SO_NOSIGPIPE)")
        }

        let currentFlags = fcntl(socketFD, F_GETFL, 0)
        guard currentFlags != -1 else {
            throw makePOSIXError(function: "fcntl(F_GETFL)")
        }
        guard fcntl(socketFD, F_SETFL, currentFlags | O_NONBLOCK) != -1 else {
            throw makePOSIXError(function: "fcntl(F_SETFL)")
        }
    }

    private static func configureAcceptedSocket(_ socketFD: Int32) throws {
        var yes: Int32 = 1
        guard setsockopt(socketFD, IPPROTO_TCP, TCP_NODELAY, &yes, socklen_t(MemoryLayout<Int32>.size)) == 0 else {
            throw makePOSIXError(function: "setsockopt(TCP_NODELAY)")
        }
        guard setsockopt(socketFD, SOL_SOCKET, SO_KEEPALIVE, &yes, socklen_t(MemoryLayout<Int32>.size)) == 0 else {
            throw makePOSIXError(function: "setsockopt(SO_KEEPALIVE)")
        }
        guard setsockopt(socketFD, SOL_SOCKET, SO_NOSIGPIPE, &yes, socklen_t(MemoryLayout<Int32>.size)) == 0 else {
            throw makePOSIXError(function: "setsockopt(SO_NOSIGPIPE)")
        }

        let currentFlags = fcntl(socketFD, F_GETFL, 0)
        guard currentFlags != -1 else {
            throw makePOSIXError(function: "fcntl(F_GETFL)")
        }
        guard fcntl(socketFD, F_SETFL, currentFlags & ~O_NONBLOCK) != -1 else {
            throw makePOSIXError(function: "fcntl(F_SETFL)")
        }

        // Long timeouts: a browser download can legitimately run for
        // minutes, and a parked request can wait out the host decision
        // window without socket traffic.
        var timeout = timeval(tv_sec: 600, tv_usec: 0)
        guard setsockopt(socketFD, SOL_SOCKET, SO_RCVTIMEO, &timeout, socklen_t(MemoryLayout<timeval>.stride)) == 0 else {
            throw makePOSIXError(function: "setsockopt(SO_RCVTIMEO)")
        }
        guard setsockopt(socketFD, SOL_SOCKET, SO_SNDTIMEO, &timeout, socklen_t(MemoryLayout<timeval>.stride)) == 0 else {
            throw makePOSIXError(function: "setsockopt(SO_SNDTIMEO)")
        }
    }

    fileprivate static func makePOSIXError(function: String, errnoCode: Int32 = errno) -> NSError {
        NSError(
            domain: NSPOSIXErrorDomain,
            code: Int(errnoCode),
            userInfo: [NSLocalizedDescriptionKey: "\(function) failed: \(String(cString: strerror(errnoCode)))"]
        )
    }
}

// MARK: - Connection

final class WebShareConnection: @unchecked Sendable {
    let socket: Int32
    let remoteIP: String
    let remoteDescription: String

    private let closeLock = NSLock()
    private var closed = false
    private let onClose: @Sendable (Int32) -> Void

    var isClosed: Bool {
        closeLock.lock()
        defer { closeLock.unlock() }
        return closed
    }

    init(socket: Int32, remoteAddress: sockaddr_storage, onClose: @escaping @Sendable (Int32) -> Void) {
        self.socket = socket
        self.onClose = onClose

        let resolved = Self.describe(remoteAddress: remoteAddress)
        self.remoteIP = resolved.host
        self.remoteDescription = resolved.description
    }

    func receive(maxLength: Int = 65536) throws -> Data {
        var buffer = [UInt8](repeating: 0, count: maxLength)

        while true {
            let readCount = Darwin.recv(socket, &buffer, maxLength, 0)
            if readCount > 0 {
                return Data(buffer.prefix(readCount))
            }
            if readCount == 0 {
                return Data()
            }
            if errno == EINTR {
                continue
            }
            throw WebShareListener.makePOSIXError(function: "recv")
        }
    }

    func sendAll(_ data: Data) throws {
        try data.withUnsafeBytes { rawBuffer in
            guard let baseAddress = rawBuffer.baseAddress else { return }

            var bytesSent = 0
            while bytesSent < rawBuffer.count {
                let remaining = rawBuffer.count - bytesSent
                let result = Darwin.send(socket, baseAddress.advanced(by: bytesSent), remaining, 0)

                if result > 0 {
                    bytesSent += result
                    continue
                }
                if result == -1 && errno == EINTR {
                    continue
                }
                throw WebShareListener.makePOSIXError(function: "send")
            }
        }
    }

    func close() {
        closeLock.lock()
        if closed {
            closeLock.unlock()
            return
        }
        closed = true
        closeLock.unlock()

        Darwin.shutdown(socket, SHUT_RDWR)
        Darwin.close(socket)
        onClose(socket)
    }

    private static func describe(remoteAddress: sockaddr_storage) -> (host: String, description: String) {
        var storage = remoteAddress
        var hostBuffer = [CChar](repeating: 0, count: Int(NI_MAXHOST))
        var serviceBuffer = [CChar](repeating: 0, count: Int(NI_MAXSERV))
        let addressLength = socklen_t(storage.ss_len)

        let result = withUnsafePointer(to: &storage) { pointer in
            pointer.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                getnameinfo(
                    $0,
                    addressLength,
                    &hostBuffer,
                    socklen_t(hostBuffer.count),
                    &serviceBuffer,
                    socklen_t(serviceBuffer.count),
                    NI_NUMERICHOST | NI_NUMERICSERV
                )
            }
        }

        guard result == 0 else {
            return ("unknown", "unknown")
        }

        let host = String(decoding: hostBuffer.prefix { $0 != 0 }.map { UInt8(bitPattern: $0) }, as: UTF8.self)
        let service = String(decoding: serviceBuffer.prefix { $0 != 0 }.map { UInt8(bitPattern: $0) }, as: UTF8.self)
        var normalized = host
        if normalized.hasPrefix("::ffff:") {
            normalized = String(normalized.dropFirst(7))
        }
        return (normalized, "\(normalized):\(service)")
    }
}
