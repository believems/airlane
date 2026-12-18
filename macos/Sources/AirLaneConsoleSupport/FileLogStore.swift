import AirLaneRuntimeCore
import Darwin
import Foundation

/// 持久日志仓（actor 串行化写入）：主日志超阈值轮转归档（保留 5 份、
/// 总量 8MB、14 天过期，6 小时一清）。文件字节数走每次真实 stat——
/// URL.resourceValues 对同一 URL 值缓存首读结果，append/重建/目录枚
/// 举均不刷新，轮转阈值会读到启动定格值（定格大值逐行爆炸归档、定
/// 格小值永不轮转）。
public actor FileLogStore {
    public static let shared = FileLogStore()

    private let fileManager = FileManager.default
    private let defaults = UserDefaults.standard
    private let logDirectoryURL: URL
    private let currentLogURL: URL
    private let legacyLogURL: URL
    private let logVersionDefaultsKey = "airlane.logger.last_app_version"
    private let maxCurrentLogBytes: Int
    private let maxTotalLogBytes = 8 * 1024 * 1024
    private let maxArchivedLogs = 5
    private let cleanupInterval: TimeInterval = 6 * 60 * 60
    private let retentionInterval: TimeInterval = 14 * 24 * 60 * 60

    private var didPrepareStorage = false
    private var lastCleanupAt: Date = .distantPast

    private init() {
        let appSupport = fileManager.urls(for: .applicationSupportDirectory, in: .userDomainMask).first!
            .appendingPathComponent("AirLane", isDirectory: true)
        self.logDirectoryURL = appSupport.appendingPathComponent(".logs", isDirectory: true)
        self.currentLogURL = logDirectoryURL.appendingPathComponent(".airlane.log", isDirectory: false)
        self.legacyLogURL = fileManager.homeDirectoryForCurrentUser.appendingPathComponent("AirLane.log", isDirectory: false)
        self.maxCurrentLogBytes = 2 * 1024 * 1024
    }

    /// 自测注入构造：storage/legacy 路径与轮转阈值全部注入——自测以
    /// 小阈值驱动轮转（免写 2MB），注入域与真实日志目录、真实遗留文
    /// 件零接触；版本重置读 bundle 版本号，无 Info.plist 的自测进程天
    /// 然短路，不触任何偏好域。
    public init(storageRootURL: URL, legacyLogURL: URL, maxCurrentLogBytes: Int) {
        self.logDirectoryURL = storageRootURL.appendingPathComponent(".logs", isDirectory: true)
        self.currentLogURL = logDirectoryURL.appendingPathComponent(".airlane.log", isDirectory: false)
        self.legacyLogURL = legacyLogURL
        self.maxCurrentLogBytes = maxCurrentLogBytes
    }

    public func bootstrap() {
        prepareStorageIfNeeded()
        rotateCurrentLogIfNeeded()
        cleanupLogsIfNeeded(force: true)
    }

    public func persist(_ message: String) {
        prepareStorageIfNeeded()
        append(data: Data(message.utf8), to: currentLogURL)
        rotateCurrentLogIfNeeded()
        cleanupLogsIfNeeded(force: false)
    }

    /// 退出时点的同步落盘通道：正常写入走 actor persist（串行队列），
    /// 但 quit 时进程即将终止、异步 Task 无法保证执行——本通道不经
    /// actor 串行队列直写当前日志。并发安全：与 actor 侧 append 共用
    /// writeAtomically（O_APPEND 内核原子追加），两侧写入并存互不覆
    /// 盖 by construction（单进程内写者仅本仓）；目录与文件在启动
    /// bootstrap 已就绪，O_CREAT 兜底。仅退出路径使用，勿作常规通道。
    public nonisolated func persistSynchronously(_ message: String) {
        FileLogStore.writeAtomically(
            Data(message.utf8),
            to: currentLogURL,
            failureLabel: "AirLane quit log write failed"
        )
    }

    public func tail(maxLines: Int) -> [String] {
        prepareStorageIfNeeded()
        guard let data = try? Data(contentsOf: currentLogURL),
              let text = String(data: data, encoding: .utf8) else { return [] }
        let bounded = max(1, min(maxLines, 1_000))
        return Array(text.split(whereSeparator: \.isNewline).suffix(bounded)).map(String.init)
    }

    public func export(to destinationURL: URL) throws {
        prepareStorageIfNeeded()
        let files = existingLogFiles().sorted { lhs, rhs in
            (fileTimestamp(for: lhs) ?? .distantPast) < (fileTimestamp(for: rhs) ?? .distantPast)
        }
        var output = Data()
        output.append(automationCapabilitiesSection())
        for file in files {
            output.append(Data("===== \(file.lastPathComponent) =====\n".utf8))
            if let data = try? Data(contentsOf: file) {
                output.append(data)
                if data.last != 0x0A { output.append(0x0A) }
            }
        }
        try output.write(to: destinationURL, options: .atomic)
    }

    // 能力清单注册表只经导出日志输出（诊断区不展示该清单）；段头沿用
    // 导出产物既有的 "===== 段名 =====" 风格，清单按字典序逐行输出。
    private func automationCapabilitiesSection() -> Data {
        let lines = ["===== Automation capabilities (protocol v\(AirLaneRuntimeCapabilities.protocolVersion)) ====="]
            + AirLaneRuntimeCapabilities.current.sorted()
        return Data((lines.joined(separator: "\n") + "\n").utf8)
    }

    public func clear() throws {
        prepareStorageIfNeeded()
        for file in existingLogFiles() {
            try? fileManager.removeItem(at: file)
        }
        fileManager.createFile(
            atPath: currentLogURL.path,
            contents: nil,
            attributes: [.posixPermissions: 0o600]
        )
    }

    public func storageURL() -> URL {
        prepareStorageIfNeeded()
        return logDirectoryURL
    }

    /// 当前主日志字节数（实时 stat）：自测机理哨兵——append 后再读必
    /// 反映增量（resourceValues 恒返定格值的回归防线）。
    public func currentLogFileSize() -> Int? {
        fileSize(of: currentLogURL)
    }

    private func prepareStorageIfNeeded() {
        guard !didPrepareStorage else { return }

        do {
            try fileManager.createDirectory(at: logDirectoryURL, withIntermediateDirectories: true, attributes: nil)
            try resetLogsIfVersionChanged()

            if !fileManager.fileExists(atPath: currentLogURL.path) {
                try migrateLegacyLogIfNeeded()
            }

            if !fileManager.fileExists(atPath: currentLogURL.path) {
                fileManager.createFile(
                    atPath: currentLogURL.path,
                    contents: nil,
                    attributes: [.posixPermissions: 0o600]
                )
            }

            didPrepareStorage = true
        } catch {
            fputs("AirLane logger setup failed: \(error)\n", stderr)
        }
    }

    private func resetLogsIfVersionChanged() throws {
        guard let currentVersion = currentAppVersion else { return }

        let previousVersion = defaults.string(forKey: logVersionDefaultsKey)
        defer {
            defaults.set(currentVersion, forKey: logVersionDefaultsKey)
        }

        guard let previousVersion else { return }
        guard previousVersion != currentVersion else { return }

        for file in existingLogFiles() {
            try? fileManager.removeItem(at: file)
        }

        if fileManager.fileExists(atPath: legacyLogURL.path) {
            try? fileManager.removeItem(at: legacyLogURL)
        }
    }

    // AirLane 自身不产出 ~/AirLane.log（日志只写 Application Support 下 .logs/.airlane.log）；此迁移分支仅为兼容历史遗留文件保留。
    private func migrateLegacyLogIfNeeded() throws {
        guard fileManager.fileExists(atPath: legacyLogURL.path) else { return }

        if !fileManager.fileExists(atPath: currentLogURL.path) {
            try fileManager.moveItem(at: legacyLogURL, to: currentLogURL)
            return
        }

        let legacyData = try Data(contentsOf: legacyLogURL)
        if !legacyData.isEmpty {
            append(data: legacyData, to: currentLogURL)
        }

        try? fileManager.removeItem(at: legacyLogURL)
    }

    /// O_APPEND 原子追加写循环（actor append 与 quit 同步通道共用）：
    /// open(O_WRONLY|O_CREAT|O_APPEND) 后逐段 write 处理部分写入，
    /// 写满或失败为止。两侧写者每次 write 均由内核原子落位文件尾，
    /// 无 seek/write 分离窗口，写者间覆写竞态 by construction 消除
    /// （单进程内写者仅本仓）；每次 open/write/close 的开销与原
    /// FileHandle 逐次开闭等量。open 的创建 mode 受进程 umask 掩码
    /// （极端 umask 0700 得 0000），open 后 fstat 校验不符则 fchmod
    /// 精确 0600——与 createFile 后置 attributes 的精确 0600 口径对
    /// 齐，先收紧权限再写数据。open/fstat/fchmod/write 失败感知到
    /// stderr 一行（fstat 失败时权限位未知，仍盲收紧 0600——保守
    /// 优先，盲收紧失败再报一行）；write≤0 中断时保留已写部分、放
    /// 弃剩余，不做 ftruncate 回退——并发 O_APPEND 写者并存时回退会
    /// 截掉他人已追加的数据，追加式日志半行残留危害更小。空载荷零迭
    /// 代直返。
    private nonisolated static func writeAtomically(_ data: Data, to url: URL, failureLabel: String) {
        guard !data.isEmpty else { return }

        let descriptor = open(url.path, O_WRONLY | O_CREAT | O_APPEND, 0o600)
        guard descriptor >= 0 else {
            fputs("\(failureLabel): open errno \(errno)\n", stderr)
            return
        }
        defer { close(descriptor) }

        var fileInfo = stat()
        if fstat(descriptor, &fileInfo) != 0 {
            // 刚 open 成功的 fd 上 fstat 失败几乎不可能；失败不缺席感知，
            // 报一行后仍尝试盲收紧（fchmod 结果按失败感知口径上报）。
            fputs("\(failureLabel): fstat errno \(errno)\n", stderr)
            if fchmod(descriptor, 0o600) != 0 {
                fputs("\(failureLabel): fchmod errno \(errno)\n", stderr)
            }
        } else if fileInfo.st_mode & 0o777 != 0o600 {
            if fchmod(descriptor, 0o600) != 0 {
                fputs("\(failureLabel): fchmod errno \(errno)\n", stderr)
            }
        }

        let writeError: Int32? = data.withUnsafeBytes { rawBuffer -> Int32? in
            var offset = 0
            while offset < rawBuffer.count {
                let written = write(descriptor, rawBuffer.baseAddress! + offset, rawBuffer.count - offset)
                if written < 0, errno == EINTR { continue } // 信号中断属可重试暂态，原地重试
                guard written > 0 else { return errno }
                offset += written
            }
            return nil
        }
        if let writeError {
            fputs("\(failureLabel): write errno \(writeError)\n", stderr)
        }
    }

    private func append(data: Data, to url: URL) {
        FileLogStore.writeAtomically(data, to: url, failureLabel: "AirLane logger write failed")
    }

    private func rotateCurrentLogIfNeeded() {
        guard let fileSize = fileSize(of: currentLogURL), fileSize > maxCurrentLogBytes else { return }

        let archiveURL = nextArchiveURL()
        do {
            if fileManager.fileExists(atPath: archiveURL.path) {
                try fileManager.removeItem(at: archiveURL)
            }
            try fileManager.moveItem(at: currentLogURL, to: archiveURL)
            // move 与 create 之间存在窄窗：quit 通道（O_CREAT）若恰落
            // 在 move 之后、create 之前，已重建当前日志文件；createFile
            // 对已存在文件是截断语义，会把该间隙写入的行截掉。故先探
            // 存在性——已存在（间隙写者已重建）保留其内容不截断，仅
            // 缺失时才补建空文件。
            if !fileManager.fileExists(atPath: currentLogURL.path) {
                fileManager.createFile(
                    atPath: currentLogURL.path,
                    contents: nil,
                    attributes: [.posixPermissions: 0o600]
                )
            }
        } catch {
            fputs("AirLane logger rotation failed: \(error)\n", stderr)
        }
    }

    private func cleanupLogsIfNeeded(force: Bool) {
        let now = Date()
        guard force || now.timeIntervalSince(lastCleanupAt) >= cleanupInterval else { return }
        lastCleanupAt = now

        var logFiles = existingLogFiles()
        let expirationDate = now.addingTimeInterval(-retentionInterval)

        for file in logFiles where file != currentLogURL {
            let modifiedAt = fileTimestamp(for: file) ?? .distantPast
            if modifiedAt < expirationDate {
                try? fileManager.removeItem(at: file)
            }
        }

        var archivedLogs = existingLogFiles()
            .filter { $0 != currentLogURL }
            .sorted(by: oldestFirst)

        while archivedLogs.count > maxArchivedLogs {
            let file = archivedLogs.removeFirst()
            try? fileManager.removeItem(at: file)
        }

        logFiles = existingLogFiles()
        var totalBytes = logFiles.reduce(0) { $0 + (fileSize(of: $1) ?? 0) }
        archivedLogs = logFiles.filter { $0 != currentLogURL }.sorted(by: oldestFirst)

        while totalBytes > maxTotalLogBytes, let oldest = archivedLogs.first {
            let removedBytes = fileSize(of: oldest) ?? 0
            try? fileManager.removeItem(at: oldest)
            archivedLogs.removeFirst()
            totalBytes = max(0, totalBytes - removedBytes)
        }
    }

    private func existingLogFiles() -> [URL] {
        (try? fileManager.contentsOfDirectory(
            at: logDirectoryURL,
            includingPropertiesForKeys: [.contentModificationDateKey, .creationDateKey, .fileSizeKey],
            options: [.skipsSubdirectoryDescendants]
        )) ?? []
    }

    private func fileSize(of url: URL) -> Int? {
        // 每次真实 stat：URL.resourceValues 对同一 URL 值缓存首读结果，
        // append/归档重建/目录枚举均不刷新，轮转阈值会读到启动定格值
        // （定格大值逐行爆炸归档、定格小值永不轮转）；attributesOfItem
        // 走内核 stat，恒返当前真实值。
        (try? fileManager.attributesOfItem(atPath: url.path))?[.size] as? Int
    }

    private func fileTimestamp(for url: URL) -> Date? {
        // 与 fileSize 同口径的真实 stat：URL.resourceValues 对同一 URL 值
        // 缓存首读结果，归档重建后修改时间不刷新，14 天过期清理与
        // oldestFirst 排序会读到定格旧值；attributesOfItem 走内核 stat，
        // 恒返当前真实值。
        guard let attributes = try? fileManager.attributesOfItem(atPath: url.path) else { return nil }
        return (attributes[.modificationDate] as? Date) ?? (attributes[.creationDate] as? Date)
    }

    private func oldestFirst(_ lhs: URL, _ rhs: URL) -> Bool {
        (fileTimestamp(for: lhs) ?? .distantPast) < (fileTimestamp(for: rhs) ?? .distantPast)
    }

    private func nextArchiveURL() -> URL {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyyMMdd-HHmmss"

        let stamp = formatter.string(from: Date())
        var candidate = logDirectoryURL.appendingPathComponent(".airlane-\(stamp).log", isDirectory: false)
        var suffix = 1

        while fileManager.fileExists(atPath: candidate.path) {
            candidate = logDirectoryURL.appendingPathComponent(".airlane-\(stamp)-\(suffix).log", isDirectory: false)
            suffix += 1
        }

        return candidate
    }

    private var currentAppVersion: String? {
        let shortVersion = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String
        let buildVersion = Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String

        if let shortVersion, let buildVersion, !buildVersion.isEmpty, buildVersion != shortVersion {
            return "\(shortVersion) (\(buildVersion))"
        }

        return shortVersion ?? buildVersion
    }
}
