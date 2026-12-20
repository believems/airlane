import Foundation
import Network
import AirLaneDiscoverySupport

enum ManualPeerProbeError: LocalizedError {
    case invalidAddress
    case invalidResponse
    case rejectedStatus(Int)
    case missingFingerprint
    case fingerprintMismatch(expected: String, received: String)
    case certificateMismatch
    case localIdentity

    var errorDescription: String? {
        switch self {
        case .invalidAddress: "The address could not be used."
        case .invalidResponse: "The endpoint did not return valid AirLane device information."
        case .rejectedStatus(let status): "The endpoint returned HTTP \(status)."
        case .missingFingerprint: "The endpoint did not provide a device fingerprint."
        case .fingerprintMismatch(let expected, let received): "Fingerprint mismatch: expected \(expected), received \(received)."
        case .certificateMismatch: "The HTTPS certificate does not match the advertised device fingerprint."
        case .localIdentity: "This endpoint is this Mac."
        }
    }
}

final class UDPDiscoveryService: @unchecked Sendable {
    private var group: NWConnectionGroup?
    private let multicastGroupAddress = "224.0.0.167"
    private let discoveryPort = NWEndpoint.Port(rawValue: NetworkPorts.discoveryPort)!
    
    var onDeviceFound: ((Device) -> Void)?
    var onTransportFailure: ((String) -> Void)?

    private let fingerprint: String
    /// 对端可见的本机设备名（announce/register 的 alias 字段——协议自
    /// 由取值字段）：装配层注入（配置自别名>电脑名），设置窗改名经
    /// `setAlias` 即时生效，下一次宣告自然携带新值。
    private var alias: String
    private let deviceModel = "macOS"
    private let deviceType = DeviceType.desktop
    let protocolType: ProtocolType
    private var macAddress: String? { LocalNetworkIdentity.primaryHardwareAddress() }
    private var clientCredential: URLCredential?

    /// announce/register DTO 的 port 字段取值：实际监听端口（传输监听
    /// 备选生效后回写，对端按宣告端口直连；启动窗口期宣告首选端口）；
    /// nil＝传输监听终态，宣告停止（发失效端口会误导对端连接）。表在
    /// 状态队列内读写（main 线程写、NW 队列读）。
    private var announcedPort: Int?
    private let announcedPortStateQueue = DispatchQueue(
        label: "com.airlane.discovery.announce-port",
        qos: .utility
    )
    /// alias 的状态队列（main 线程写、NW 队列读——与 announcedPort 同
    /// 一隔离形态）。
    private let aliasStateQueue = DispatchQueue(
        label: "com.airlane.discovery.alias",
        qos: .utility
    )

    init(fingerprint: String, alias: String? = nil, protocolType: ProtocolType = .https) {
        self.fingerprint = fingerprint
        self.alias = alias ?? Host.current().localizedName ?? "AirLane"
        self.protocolType = protocolType
        announcedPort = Int(NetworkPorts.transferPort)
    }

    /// 实际监听端口回写（传输监听健康变化时 main 侧调用）：备选生效后
    /// announce/register 携带实际端口；传 nil 停止宣告（终态）。
    func setAnnouncedPort(_ port: Int?) {
        announcedPortStateQueue.sync {
            announcedPort = port
        }
    }

    /// 本机设备名更新（设置窗改名路径）：下一次 announce/register 即携
    /// 带新值，无需重启发现服务。
    func setAlias(_ newAlias: String) {
        let trimmed = newAlias.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        aliasStateQueue.sync {
            alias = trimmed
        }
    }

    private var currentAnnouncedPort: Int? {
        announcedPortStateQueue.sync {
            announcedPort
        }
    }

    private var currentAlias: String {
        aliasStateQueue.sync {
            alias
        }
    }

    /// Outbound HTTPS identity: peers that request a client certificate
    /// during the TLS handshake receive this device credential; peers that
    /// never ask see no change.
    func setClientIdentity(_ credential: URLCredential?) {
        clientCredential = credential
    }
    
    private var broadcastConnection: NWConnection?
    private var broadcastListener: NWListener? // Extra listener for raw broadcast
    private var lastFailureReportAt: Date = .distantPast
    private let failureReportCooldown: TimeInterval = 1.0
    /// 同指纹 announce 回应节流窗（秒）：对端短时重复 announce（组播与
    /// 广播双路到达或连发重试）只回一条，抑制「对端连发 → 本机逐条回
    /// → 对端逐条 register」的回应环放大；首响即时、窗过再放行。判定
    /// 与键归一在 AnnouncementResponseThrottle（纯函数），表在状态队
    /// 列内读写。
    private let announcementResponseThrottleWindow: TimeInterval = 10
    private let announcementResponseStateQueue = DispatchQueue(label: "com.airlane.discovery.announce-response-state", qos: .utility)
    private var lastAnnouncementResponseAt: [String: Date] = [:]
    private let subnetProbeQueue = DispatchQueue(label: "com.airlane.discovery.subnet-probe", qos: .utility)
    private let subnetProbeStateQueue = DispatchQueue(label: "com.airlane.discovery.subnet-probe-state", qos: .utility)
    private var isSubnetProbeRunning = false
    private let preferredProbeQueue = DispatchQueue(label: "com.airlane.discovery.preferred-probe", qos: .utility)
    private let preferredProbeStateQueue = DispatchQueue(label: "com.airlane.discovery.preferred-probe-state", qos: .utility)
    private let preferredProbeHostsStore = PreferredDiscoveryHostsStore()
    private var isPreferredProbeRunning = false
    private let subnetProbeConcurrency = 48
    private let preferredProbeConcurrency = 16
    private let largeSubnetProbeTimeout: TimeInterval = 0.35
    private let preferredProbeTimeout: TimeInterval = 0.45
    private var lastSubnetProbeAt = Date.distantPast
    private let subnetProbeCooldown: TimeInterval = 60

    private func makeDiscoverySession(timeout: TimeInterval, delegate: SessionDelegate) -> URLSession {
        let config = URLSessionConfiguration.ephemeral
        config.timeoutIntervalForRequest = timeout
        config.timeoutIntervalForResource = timeout
        config.waitsForConnectivity = false
        config.connectionProxyDictionary = [:]
        return URLSession(configuration: config, delegate: delegate, delegateQueue: nil)
    }
    
    private func reportTransportFailure(_ reason: String) {
        let now = Date()
        if now.timeIntervalSince(lastFailureReportAt) < failureReportCooldown {
            return
        }
        lastFailureReportAt = now
        onTransportFailure?(reason)
    }
    
    func start() {
        let multicastHost = NWEndpoint.Host(multicastGroupAddress)
        let multicastEndpoint = NWEndpoint.hostPort(host: multicastHost, port: discoveryPort)
        
        let parameters = NWParameters.udp
        parameters.allowLocalEndpointReuse = true
        FileLogger.log("📡 Discovery using system-selected network path")
        
        // Define the multicast group
        guard let groupDescriptor = try? NWMulticastGroup(for: [multicastEndpoint]) else {
            print("Failed to create multicast group descriptor")
            return
        }
        
        let group = NWConnectionGroup(with: groupDescriptor, using: parameters)
        
        group.setReceiveHandler(maximumMessageSize: 16384, rejectOversizedMessages: true) { [weak self] (message, content, isComplete) in
            if let content = content, let source = message.remoteEndpoint {
                // FileLogger.log("📩 Received multicast packet (\(content.count) bytes) from \(source)")
                self?.handleMessage(content: content, source: source)
            }
        }
        
        group.stateUpdateHandler = { [weak self] (newState: NWConnectionGroup.State) in
            FileLogger.log("📡 Multicast group state changed: \(newState)")
            switch newState {
            case .ready:
                 FileLogger.log("✅ UDP Discovery (Multicast) Ready")
                 self?.sendAnnouncement()
            case .failed(let error):
                FileLogger.log("❌ UDP Discovery (Multicast) Failed: \(error)")
                self?.reportTransportFailure("multicast failed: \(error)")
            default:
                break
            }
        }
        
        group.start(queue: DispatchQueue.global())
        self.group = group
        
        // Setup Broadcast infrastructure
        setupBroadcast()
        setupBroadcastListener()
    }
    
    private func setupBroadcastListener() {
        // We already have NWConnectionGroup handling multicast and broadcast on the same port.
        // Adding a second NWListener on the same port often causes "Address already in use" 
        // even with reuse enabled on macOS.
        FileLogger.log("📡 Discovery: Using NWConnectionGroup for all incoming UDP traffic.")
    }
    
    private func setupBroadcast() {
        // Do not pin discovery to a stale interface. Let the kernel pick the active path.
        let host = NWEndpoint.Host("255.255.255.255")
        let parameters = NWParameters.udp
        parameters.allowLocalEndpointReuse = true

        // Avoid binding a local endpoint here so it can coexist with the multicast group socket.
        let connection = NWConnection(host: host, port: discoveryPort, using: parameters)
        
        connection.stateUpdateHandler = { newState in
            switch newState {
            case .failed(let error):
                FileLogger.log("❌ Broadcast connection failed: \(error)")
            case .waiting(let error):
                FileLogger.log("⚠️ Broadcast connection waiting: \(error)")
            default:
                break
            }
        }
        connection.start(queue: .global())
        self.broadcastConnection = connection
    }
    
    func stop() {
        group?.cancel()
        group = nil
        broadcastConnection?.cancel()
        broadcastConnection = nil
        broadcastListener?.cancel()
        broadcastListener = nil
    }
    
    func sendAnnouncement(isAnnouncement: Bool = true) {
        // 终态停发判据：传输监听全耗尽时 announcedPort 为 nil——失效端
        // 口宣告会误导对端连接，直接停发（与传输监听死亡一致）。
        guard let announcedPort = currentAnnouncedPort else { return }
        let dto = MulticastDto(
            alias: currentAlias,
            version: AirLaneAppMetadata.version,
            deviceModel: deviceModel,
            deviceType: deviceType.rawValue,
            fingerprint: fingerprint,
            macAddress: macAddress,
            port: announcedPort,
            protocolType: protocolType,
            download: true,
            announcement: isAnnouncement,
            announce: isAnnouncement
        )
        
        do {
            let data = try JSONEncoder().encode(dto)
            
            // Send Multicast
            group?.send(content: data) { error in
                if let error {
                    FileLogger.log("❌ Discovery: Multicast send failed: \(error)")
                }
            }

            // Send Broadcast
            broadcastConnection?.send(content: data, completion: .contentProcessed({ error in
                if let error {
                    FileLogger.log("❌ Discovery: Broadcast send failed: \(error)")
                }
            }))
            
        } catch {
            print("Failed to encode announcement: \(error)")
        }
    }

    // Explicit Scan for external triggers
    func triggerScan(allowSubnetSweep: Bool = true) {
        FileLogger.log("📡 Triggering manual discovery scan (Step Burst)...")
        // Official LocalSend pattern: [100ms, 500ms, 2000ms]
        let intervals = [0.1, 0.5, 2.0]
        for delay in intervals {
            DispatchQueue.global().asyncAfter(deadline: .now() + delay) {
                self.sendAnnouncement()
            }
        }
        probePreferredHosts(reason: "manual-scan-preferred")
        if allowSubnetSweep {
            startSubnetProbe(reason: "manual-scan")
        }
    }

    func probePreferredHosts(reason: String) {
        let hosts = preferredProbeHosts()
        guard !hosts.isEmpty else { return }

        let shouldStart = preferredProbeStateQueue.sync { () -> Bool in
            guard !isPreferredProbeRunning else { return false }
            isPreferredProbeRunning = true
            return true
        }
        guard shouldStart else { return }

        preferredProbeQueue.async { [weak self] in
            guard let self = self else { return }
            Task {
                defer {
                    self.preferredProbeStateQueue.sync {
                        self.isPreferredProbeRunning = false
                    }
                }
                await self.probeHosts(
                    hosts,
                    reason: reason,
                    timeout: self.preferredProbeTimeout,
                    concurrency: min(self.preferredProbeConcurrency, hosts.count),
                    logPrefix: "🎯 Discovery: Preferred host probe"
                )
            }
        }
    }

    func updatePreferredProbeHosts(_ rawHosts: [String]) {
        var validatedHosts: [String] = []
        var seen = Set<String>()

        for rawHost in rawHosts {
            let host = rawHost.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !host.isEmpty,
                  host != "unknown",
                  IPv4Subnet.parse(host) != nil,
                  seen.insert(host).inserted else {
                continue
            }
            validatedHosts.append(host)
        }

        preferredProbeHostsStore.replace(with: validatedHosts)
    }

    func resolveManualPeer(
        alias requestedAlias: String,
        address rawAddress: String,
        port: Int,
        expectedFingerprint: String?,
        timeout: TimeInterval = 5
    ) async throws -> Device {
        let address = rawAddress.trimmingCharacters(in: CharacterSet(charactersIn: "[]").union(.whitespacesAndNewlines))
        guard !address.isEmpty, (1...65_535).contains(port) else {
            throw ManualPeerProbeError.invalidAddress
        }
        let host = address.contains(":") ? "[\(address)]" : address
        guard let url = URL(string: "\(protocolType.rawValue)://\(host):\(port)/api/localsend/v2/info") else {
            throw ManualPeerProbeError.invalidAddress
        }

        let normalizedExpected = expectedFingerprint?
            .lowercased()
            .filter(\.isHexDigit)
        let delegate = SessionDelegate(
            expectedFingerprint: protocolType == .https ? normalizedExpected : nil,
            host: protocolType == .https && normalizedExpected?.isEmpty == false ? address : nil,
            clientCredential: clientCredential
        )
        let session = makeDiscoverySession(timeout: timeout, delegate: delegate)
        defer { session.finishTasksAndInvalidate() }
        var request = URLRequest(url: url, timeoutInterval: timeout)
        request.httpMethod = "GET"
        request.setValue("close", forHTTPHeaderField: "Connection")

        let (data, response) = try await session.data(for: request)
        guard let http = response as? HTTPURLResponse else {
            throw ManualPeerProbeError.invalidResponse
        }
        guard 200..<300 ~= http.statusCode else {
            throw ManualPeerProbeError.rejectedStatus(http.statusCode)
        }
        guard data.count <= 1_048_576,
              let dto = try? JSONDecoder().decode(RegisterDto.self, from: data) else {
            throw ManualPeerProbeError.invalidResponse
        }
        let advertisedFingerprint = dto.fingerprint.lowercased().filter(\.isHexDigit)
        guard !advertisedFingerprint.isEmpty else {
            throw ManualPeerProbeError.missingFingerprint
        }
        if let normalizedExpected, !normalizedExpected.isEmpty,
           !DiscoveryIdentity.fingerprintsMatch(normalizedExpected, advertisedFingerprint) {
            throw ManualPeerProbeError.fingerprintMismatch(
                expected: normalizedExpected,
                received: advertisedFingerprint
            )
        }
        if protocolType == .https {
            guard let certificateFingerprint = delegate.presentedFingerprint,
                  DiscoveryIdentity.fingerprintsMatch(certificateFingerprint, advertisedFingerprint) else {
                throw ManualPeerProbeError.certificateMismatch
            }
        }
        guard !DiscoveryIdentity.fingerprintsMatch(advertisedFingerprint, fingerprint) else {
            throw ManualPeerProbeError.localIdentity
        }

        let alias = requestedAlias.trimmingCharacters(in: .whitespacesAndNewlines)
        return Device(
            id: advertisedFingerprint,
            alias: alias.isEmpty ? dto.alias : alias,
            ip: address,
            port: port,
            deviceModel: dto.deviceModel,
            deviceType: dto.deviceType,
            version: dto.version ?? "",
            https: protocolType == .https,
            download: dto.download ?? true,
            lastSeen: Date()
        )
    }
    
    private func handleMessage(content: Data, source: NWEndpoint) {
        let resolvedIP = normalizedRemoteIP(from: source)

        do {
            let dto = try JSONDecoder().decode(MulticastDto.decode, from: content)
            
            // Ignore own messages
            if DiscoveryIdentity.fingerprintsMatch(dto.fingerprint, self.fingerprint) {
                return
            }
            
            // Extract IP
            let ip = resolvedIP

            let device = Device(
                id: dto.fingerprint,
                alias: dto.alias,
                ip: ip,
                port: dto.port ?? Int(NetworkPorts.transferPort),
                deviceModel: dto.deviceModel,
                deviceType: dto.deviceType, // 这里的 dto.deviceType 已经是 String? 了，但是 Device 构造需要 String?。
                version: dto.version,
                https: dto.protocolType == .https,
                download: dto.download ?? false,
                lastSeen: Date()
            )
            
            // 🔋 日志已移至 main.swift onDeviceFound 回调中（仅新设备）
            onDeviceFound?(device)

            // ACTIVE RESPONSE: If this is an announcement, respond so they see
            // us too. 同指纹节流只抑回应报文——上方 onDeviceFound 已先
            // 行完成设备注册与 lastSeen 刷新（announce 携带的在场信息不
            // 受节流影响），30s 周期广播是发送侧事务不经此闸。回应时间
            // 表在状态队列内判定并记录，指纹键经 AnnouncementResponseThrottle.key 归一。
            if dto.announcement == true || dto.announce == true {
                let shouldRespond = announcementResponseStateQueue.sync { () -> Bool in
                    let key = AnnouncementResponseThrottle.key(for: dto.fingerprint)
                    let now = Date()
                    guard AnnouncementResponseThrottle.shouldRespond(
                        fingerprint: dto.fingerprint,
                        lastRespondedAt: lastAnnouncementResponseAt,
                        now: now,
                        window: announcementResponseThrottleWindow
                    ) else { return false }
                    lastAnnouncementResponseAt[key] = now
                    return true
                }
                if shouldRespond {
                    FileLogger.log("📡 Discovery: Responding to announcement from [\(device.alias)]")
                    sendAnnouncement(isAnnouncement: false)
                }
            }

        } catch {
            let contentString = String(data: content, encoding: .utf8) ?? "binary data"
            FileLogger.log("❌ Discovery: Failed to decode UDP message from \(source). Error: \(error). Content: \(contentString)")
        }
    }

    private func normalizedRemoteIP(from source: NWEndpoint) -> String {
        var ip = "unknown"
        if case let .hostPort(host, _) = source {
            switch host {
            case .ipv4(let ipv4):
                ip = "\(ipv4)"
            case .ipv6(let ipv6):
                ip = "\(ipv6)"
            default:
                break
            }
        }

        if let firstPart = ip.split(separator: "%").first {
            ip = String(firstPart)
        }
        if ip.hasPrefix("::ffff:") {
            ip = String(ip.dropFirst(7))
        }
        if let activeRange = ip.range(of: "%") {
            ip = String(ip[..<activeRange.lowerBound])
        }
        return ip
    }

    private func startSubnetProbe(reason: String) {
        let shouldStart = subnetProbeStateQueue.sync { () -> Bool in
            let now = Date()
            guard !isSubnetProbeRunning,
                  now.timeIntervalSince(lastSubnetProbeAt) >= subnetProbeCooldown else { return false }
            isSubnetProbeRunning = true
            lastSubnetProbeAt = now
            return true
        }
        guard shouldStart else { return }

        subnetProbeQueue.async { [weak self] in
            guard let self = self else { return }
            Task {
                defer {
                    self.subnetProbeStateQueue.sync {
                        self.isSubnetProbeRunning = false
                    }
                }
                await self.probeCurrentSubnet(reason: reason)
            }
        }
    }

    private func probeCurrentSubnet(reason: String) async {
        let candidates = subnetProbeCandidates()
        guard !candidates.isEmpty else { return }
        let requestTimeout = candidates.count > 1024 ? largeSubnetProbeTimeout : 1.2
        let concurrency = min(subnetProbeConcurrency, candidates.count)

        await probeHosts(
            candidates,
            reason: reason,
            timeout: requestTimeout,
            concurrency: concurrency,
            logPrefix: "🔎 Discovery: Subnet probe"
        )
    }

    private func probeHosts(
        _ hosts: [String],
        reason: String,
        timeout: TimeInterval,
        concurrency: Int,
        logPrefix: String
    ) async {
        guard !hosts.isEmpty else { return }

        FileLogger.log("\(logPrefix) [\(reason)] scanning \(hosts.count) host(s) (timeout \(String(format: "%.2f", timeout))s)")

        await withTaskGroup(of: Void.self) { group in
            var iterator = hosts.makeIterator()
            let initialTasks = min(max(1, concurrency), hosts.count)

            for _ in 0..<initialTasks {
                guard let host = iterator.next() else { break }
                group.addTask { [weak self] in
                    guard let self = self else { return }
                    await self.probeHost(host, timeout: timeout)
                }
            }

            while await group.next() != nil {
                guard let host = iterator.next() else { continue }
                group.addTask { [weak self] in
                    guard let self = self else { return }
                    await self.probeHost(host, timeout: timeout)
                }
            }
        }
    }

    private func probeHost(_ host: String, timeout: TimeInterval) async {
        // 终态停发判据与 announce 同源：传输监听全耗尽时携带失效端口的
        // register 同样停止（子网探测是宣告形态——找到对端后对端按
        // 宣告端口回连/register 本机，失效端口同样误导）。
        guard let announcedPort = currentAnnouncedPort else { return }
        let registerDto = RegisterDto(
            alias: currentAlias,
            version: AirLaneAppMetadata.version,
            deviceModel: deviceModel,
            deviceType: deviceType.rawValue,
            fingerprint: fingerprint,
            macAddress: macAddress,
            port: announcedPort,
            protocolType: protocolType.rawValue,
            download: true
        )

        for candidatePort in candidateProbePorts() {
            guard let url = URL(string: "\(protocolType.rawValue)://\(host):\(candidatePort)/api/localsend/v2/register") else {
                continue
            }

            do {
                let delegate = SessionDelegate(clientCredential: clientCredential)
                let session = makeDiscoverySession(timeout: timeout, delegate: delegate)
                defer { session.finishTasksAndInvalidate() }
                var request = URLRequest(url: url, timeoutInterval: timeout)
                request.httpMethod = "POST"
                request.setValue("application/json", forHTTPHeaderField: "Content-Type")
                request.httpBody = try JSONEncoder().encode(registerDto)

                let (data, response) = try await session.data(for: request)
                guard let http = response as? HTTPURLResponse, 200..<300 ~= http.statusCode else {
                    continue
                }
                guard data.count <= 1_048_576 else { continue }

                let dto = try JSONDecoder().decode(RegisterDto.self, from: data)
                guard !DiscoveryIdentity.fingerprintsMatch(dto.fingerprint, fingerprint) else {
                    return
                }
                if protocolType == .https {
                    guard let certificateFingerprint = delegate.presentedFingerprint,
                          DiscoveryIdentity.fingerprintsMatch(certificateFingerprint, dto.fingerprint) else {
                        FileLogger.log("❌ Discovery rejected \(host): certificate and device fingerprints differ")
                        continue
                    }
                }
                let device = Device(
                    id: dto.fingerprint,
                    alias: dto.alias,
                    ip: host,
                    port: dto.port ?? candidatePort,
                    deviceModel: dto.deviceModel,
                    deviceType: dto.deviceType,
                    version: dto.version ?? "",
                    https: dto.protocolType == ProtocolType.https.rawValue,
                    download: dto.download ?? false,
                    lastSeen: Date()
                )
                FileLogger.log("✅ Discovery: HTTP subnet probe found [\(device.alias)] at \(device.ip):\(device.port)")
                onDeviceFound?(device)
                return
            } catch {
                // Keep subnet probing quiet; UDP remains the primary discovery mechanism.
            }
        }
    }

    private func candidateProbePorts() -> [Int] {
        var ports: [Int] = []
        let orderedPorts: [Int]
        if protocolType == .http {
            orderedPorts = [53319, Int(NetworkPorts.transferPort), Int(NetworkPorts.discoveryPort)]
        } else {
            orderedPorts = [Int(NetworkPorts.transferPort), 53319, Int(NetworkPorts.discoveryPort)]
        }

        for port in orderedPorts where !ports.contains(port) {
            ports.append(port)
        }
        return ports
    }

    private func subnetProbeCandidates() -> [String] {
        let subnets = currentPrivateIPv4Subnets()
        guard !subnets.isEmpty else { return [] }

        var seen = Set<String>()
        var candidates: [String] = []

        for host in preferredProbeHosts() {
            if seen.insert(host).inserted {
                candidates.append(host)
            }
        }

        for subnet in subnets {
            for host in subnet.hosts {
                if host != subnet.address, seen.insert(host).inserted {
                    candidates.append(host)
                }
            }
        }
        return candidates
    }

    private func preferredProbeHosts() -> [String] {
        preferredProbeHostsStore.snapshot()
    }

    private func currentPrivateIPv4Subnets() -> [IPv4Subnet] {
        var results: [IPv4Subnet] = []
        var pointer: UnsafeMutablePointer<ifaddrs>?

        guard getifaddrs(&pointer) == 0, let first = pointer else {
            return []
        }
        defer { freeifaddrs(pointer) }

        var current: UnsafeMutablePointer<ifaddrs>? = first
        while let interface = current {
            defer { current = interface.pointee.ifa_next }

            let flags = Int32(interface.pointee.ifa_flags)
            guard (flags & IFF_UP) != 0,
                  (flags & IFF_RUNNING) != 0,
                  (flags & IFF_LOOPBACK) == 0,
                  let addr = interface.pointee.ifa_addr,
                  addr.pointee.sa_family == UInt8(AF_INET),
                  let mask = interface.pointee.ifa_netmask,
                  mask.pointee.sa_family == UInt8(AF_INET) else {
                continue
            }

            let name = String(cString: interface.pointee.ifa_name)
            guard !isExcludedProbeInterface(name) else { continue }

            var addrCopy = addr.pointee
            var maskCopy = mask.pointee
            var hostBuffer = [CChar](repeating: 0, count: Int(NI_MAXHOST))
            var maskBuffer = [CChar](repeating: 0, count: Int(NI_MAXHOST))

            let addrResult = getnameinfo(
                &addrCopy,
                socklen_t(addr.pointee.sa_len),
                &hostBuffer,
                socklen_t(hostBuffer.count),
                nil,
                0,
                NI_NUMERICHOST
            )
            let maskResult = getnameinfo(
                &maskCopy,
                socklen_t(mask.pointee.sa_len),
                &maskBuffer,
                socklen_t(maskBuffer.count),
                nil,
                0,
                NI_NUMERICHOST
            )
            guard addrResult == 0, maskResult == 0 else { continue }

            let ip = String(
                decoding: hostBuffer.prefix { $0 != 0 }.map { UInt8(bitPattern: $0) },
                as: UTF8.self
            )
            let netmask = String(
                decoding: maskBuffer.prefix { $0 != 0 }.map { UInt8(bitPattern: $0) },
                as: UTF8.self
            )
            guard let subnet = IPv4Subnet(address: ip, netmask: netmask), subnet.isPrivate else {
                continue
            }
            results.append(subnet)
        }

        return results
    }

    private func isExcludedProbeInterface(_ name: String) -> Bool {
        let lower = name.lowercased()
        return lower == "lo0"
            || lower.hasPrefix("utun")
            || lower.hasPrefix("awdl")
            || lower.hasPrefix("llw")
            || lower.hasPrefix("bridge")
            || lower.hasPrefix("anpi")
    }
}

// Helper to decode MulticastDto correctly since we have custom keys
extension MulticastDto {
     static var decode: MulticastDto.Type {
         return MulticastDto.self
     }
}

private struct IPv4Subnet {
    private static let largeSubnetHostLimit = 1_024

    let address: String
    let hosts: [String]
    let isPrivate: Bool

    init?(address: String, netmask: String) {
        guard let addressValue = Self.parse(address),
              let netmaskValue = Self.parse(netmask) else {
            return nil
        }

        self.address = address
        self.isPrivate = Self.isPrivate(addressValue)

        let hostMask = ~netmaskValue
        let hostCount = Int(hostMask)
        let baseNetwork = addressValue & netmaskValue
        let broadcast = baseNetwork | hostMask

        if hostCount <= 1 {
            self.hosts = []
            return
        }

        if hostCount > 254 {
            self.hosts = Self.largeSubnetHosts(
                addressValue: addressValue,
                baseNetwork: baseNetwork,
                broadcast: broadcast,
                limit: Self.largeSubnetHostLimit
            )
            return
        }

        var generated: [String] = []
        generated.reserveCapacity(max(0, hostCount - 1))
        for offset in 1..<hostCount {
            generated.append(Self.string(baseNetwork + UInt32(offset)))
        }
        self.hosts = generated
    }

    static func parse(_ ip: String) -> UInt32? {
        let parts = ip.split(separator: ".")
        guard parts.count == 4 else { return nil }
        var value: UInt32 = 0
        for part in parts {
            guard let octet = UInt8(part) else { return nil }
            value = (value << 8) | UInt32(octet)
        }
        return value
    }

    private static func octets(_ value: UInt32) -> (UInt32, UInt32, UInt32, UInt32) {
        (
            (value >> 24) & 0xff,
            (value >> 16) & 0xff,
            (value >> 8) & 0xff,
            value & 0xff
        )
    }

    private static func string(_ value: UInt32) -> String {
        let octets = octets(value)
        return "\(octets.0).\(octets.1).\(octets.2).\(octets.3)"
    }

    private static func largeSubnetHosts(addressValue: UInt32, baseNetwork: UInt32, broadcast: UInt32, limit: Int) -> [String] {
        let currentSlice = addressValue & 0xffffff00
        let firstSlice = baseNetwork & 0xffffff00
        let lastSlice = broadcast & 0xffffff00

        var slices: [UInt32] = []
        var slice = firstSlice
        while slice <= lastSlice {
            slices.append(slice)
            if slice > UInt32.max - 256 {
                break
            }
            slice += 256
        }

        let orderedSlices = slices.sorted {
            let lhsDistance = abs(Int64($0) - Int64(currentSlice))
            let rhsDistance = abs(Int64($1) - Int64(currentSlice))
            if lhsDistance == rhsDistance {
                return $0 < $1
            }
            return lhsDistance < rhsDistance
        }

        var generated: [String] = []
        generated.reserveCapacity(limit)

        for sliceBase in orderedSlices {
            for host in 1...254 {
                let candidate = sliceBase + UInt32(host)
                guard candidate > baseNetwork, candidate < broadcast, candidate != addressValue else {
                    continue
                }
                generated.append(string(candidate))
                if generated.count >= limit {
                    return generated
                }
            }
        }

        return generated
    }

    private static func isPrivate(_ value: UInt32) -> Bool {
        let first = (value >> 24) & 0xff
        let second = (value >> 16) & 0xff
        return first == 10 || (first == 172 && (16...31).contains(Int(second))) || (first == 192 && second == 168)
    }
}
