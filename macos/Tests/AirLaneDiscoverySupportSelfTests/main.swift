import AirLaneDiscoverySupport
import Dispatch
import Foundation

struct TestFailure: Error, CustomStringConvertible {
    let description: String
}

func expect(_ condition: @autoclosure () -> Bool, _ message: String) throws {
    if !condition() {
        throw TestFailure(description: message)
    }
}

func testSnapshotNormalizationAndReplacement() throws {
    let store = PreferredDiscoveryHostsStore(
        initialHosts: [" 192.168.1.20 ", "", "192.168.1.20", "10.0.0.8"]
    )

    try expect(
        store.snapshot() == ["192.168.1.20", "10.0.0.8"],
        "the snapshot should trim, remove empty values, and preserve first-seen order"
    )

    store.replace(with: ["172.16.0.4"])
    try expect(
        store.snapshot() == ["172.16.0.4"],
        "replacement should atomically discard the previous snapshot"
    )
}

func testConcurrentReadersNeverObserveATornSnapshot() {
    let first = (1...32).map { "10.0.0.\($0)" }
    let second = (1...32).map { "192.168.1.\($0)" }
    let store = PreferredDiscoveryHostsStore(initialHosts: first)

    DispatchQueue.concurrentPerform(iterations: 20_000) { iteration in
        if iteration.isMultiple(of: 4) {
            store.replace(with: iteration.isMultiple(of: 8) ? first : second)
        } else {
            let snapshot = store.snapshot()
            precondition(
                snapshot == first || snapshot == second,
                "a reader observed a partially replaced discovery-host snapshot"
            )
        }
    }
}

func testPreferredHostProbePowerPolicy() throws {
    try expect(PreferredHostProbePolicy.shouldProbe(for: .startup), "startup should recover remembered peers")
    try expect(PreferredHostProbePolicy.shouldProbe(for: .wake), "wake should recover remembered peers")
    try expect(PreferredHostProbePolicy.shouldProbe(for: .networkPathChange), "network changes should recover remembered peers")
    try expect(PreferredHostProbePolicy.shouldProbe(for: .manualRefresh), "manual refresh should probe remembered peers")
    try expect(PreferredHostProbePolicy.shouldProbe(for: .offlineRecovery), "an offline selected target should receive bounded recovery probes")
    try expect(!PreferredHostProbePolicy.shouldProbe(for: .menuOpen), "opening the menu must not start active host probes")
    try expect(!PreferredHostProbePolicy.shouldProbe(for: .periodicAnnouncement), "periodic UDP announcements must not start active host probes")
}

func testAnnouncementResponseThrottle() throws {
    let now = Date()
    let window: TimeInterval = 10

    // First response is immediate: a fingerprint with no record is answered.
    try expect(
        AnnouncementResponseThrottle.shouldRespond(
            fingerprint: "AA:BB:CC",
            lastRespondedAt: [:],
            now: now,
            window: window
        ),
        "a fingerprint with no response record must be answered immediately"
    )

    // Repeats inside the window are suppressed.
    try expect(
        !AnnouncementResponseThrottle.shouldRespond(
            fingerprint: "aabbcc",
            lastRespondedAt: ["aabbcc": now.addingTimeInterval(-5)],
            now: now,
            window: window
        ),
        "a repeat announcement 5s after the last response must be suppressed"
    )

    // The window elapse boundary re-opens the response.
    try expect(
        AnnouncementResponseThrottle.shouldRespond(
            fingerprint: "aabbcc",
            lastRespondedAt: ["aabbcc": now.addingTimeInterval(-window)],
            now: now,
            window: window
        ),
        "an announcement after the full window must be answered again"
    )
    try expect(
        AnnouncementResponseThrottle.shouldRespond(
            fingerprint: "aabbcc",
            lastRespondedAt: ["aabbcc": now.addingTimeInterval(-15)],
            now: now,
            window: window
        ),
        "an announcement well past the window must be answered again"
    )

    // The throttle is per fingerprint: other peers stay unaffected.
    try expect(
        AnnouncementResponseThrottle.shouldRespond(
            fingerprint: "112233",
            lastRespondedAt: ["aabbcc": now],
            now: now,
            window: window
        ),
        "another fingerprint must be answered regardless of a peer's record"
    )

    // One fingerprint answering twice in a row still suppresses the second.
    var records: [String: Date] = [:]
    let key = AnnouncementResponseThrottle.key(for: "AA:BB:CC")
    records[key] = now
    try expect(
        !AnnouncementResponseThrottle.shouldRespond(
            fingerprint: "aa:bb:cc",
            lastRespondedAt: records,
            now: now.addingTimeInterval(0.2),
            window: window
        ),
        "mixed-case fingerprint spellings must map to the same throttle key"
    )
}

func testTransferListenPortFallbackStateMachine() throws {
    // 端口不可用判别：EADDRINUSE(48) 命中，其余 POSIX 码不命中。
    try expect(
        TransferListenPortFallback.isPortUnavailable(posixCode: 48),
        "EADDRINUSE must classify as a port-unavailable failure"
    )
    try expect(
        !TransferListenPortFallback.isPortUnavailable(posixCode: 13),
        "EACCES must not classify as port-unavailable (permission errors are not retry candidates)"
    )
    try expect(
        !TransferListenPortFallback.isPortUnavailable(posixCode: -1),
        "unknown/absent POSIX codes must not classify as port-unavailable"
    )

    let candidates: [UInt16] = [53318, 53319, 53317, 54000]

    // EADDRINUSE -> next candidate in order.
    try expect(
        TransferListenPortFallback.nextStep(
            afterFailure: .portUnavailable, candidates: candidates, currentIndex: 0
        ) == .retry(53319),
        "an in-use port must retry the next candidate in order"
    )
    try expect(
        TransferListenPortFallback.nextStep(
            afterFailure: .portUnavailable, candidates: candidates, currentIndex: 2
        ) == .retry(54000),
        "the last fixed candidate advances to the random high port"
    )

    // Exhaustion -> terminal, no more retries.
    try expect(
        TransferListenPortFallback.nextStep(
            afterFailure: .portUnavailable, candidates: candidates, currentIndex: 3
        ) == .terminal,
        "exhausting all candidates must enter the terminal state"
    )
    try expect(
        TransferListenPortFallback.nextStep(
            afterFailure: .portUnavailable, candidates: [53318], currentIndex: 0
        ) == .terminal,
        "a single-candidate list is terminal after its only failure"
    )

    // Non-port errors bypass fallback entirely.
    try expect(
        TransferListenPortFallback.nextStep(
            afterFailure: .other, candidates: candidates, currentIndex: 0
        ) == .terminal,
        "certificate/parameter failures must go straight to terminal visibility"
    )

    // Cooldown: no failure record allows retry; within window throttles; past window reopens.
    let now = Date()
    try expect(
        TransferListenPortFallback.isRetryAllowed(lastFailureAt: nil, now: now, cooldown: 2.0),
        "the first failure has no cooldown to honor"
    )
    try expect(
        !TransferListenPortFallback.isRetryAllowed(
            lastFailureAt: now.addingTimeInterval(-1.0), now: now, cooldown: 2.0
        ),
        "a retry one second after the last failure must be throttled"
    )
    try expect(
        TransferListenPortFallback.isRetryAllowed(
            lastFailureAt: now.addingTimeInterval(-2.0), now: now, cooldown: 2.0
        ),
        "a retry at the cooldown boundary must be allowed"
    )
}

func testTransferAnnouncedPortWriteback() throws {
    // Announce port writeback: an effective listener port maps to the DTO
    // port value peers connect to; terminal (no listener) yields nil so
    // discovery announcements stop instead of advertising a dead port.
    try expect(
        TransferListenPortFallback.announcedPort(effectiveListenPort: 53318) == 53318,
        "the preferred port must be announced as-is"
    )
    try expect(
        TransferListenPortFallback.announcedPort(effectiveListenPort: 53319) == 53319,
        "a fallback port must be announced as the effective port"
    )
    try expect(
        TransferListenPortFallback.announcedPort(effectiveListenPort: nil) == nil,
        "terminal state must yield nil (announce stops, dead ports are never advertised)"
    )
}

let tests: [(String, () throws -> Void)] = [
    ("snapshotNormalizationAndReplacement", testSnapshotNormalizationAndReplacement),
    ("concurrentReadersNeverObserveATornSnapshot", testConcurrentReadersNeverObserveATornSnapshot),
    ("preferredHostProbePowerPolicy", testPreferredHostProbePowerPolicy),
    ("announcementResponseThrottle", testAnnouncementResponseThrottle),
    ("transferListenPortFallbackStateMachine", testTransferListenPortFallbackStateMachine),
    ("transferAnnouncedPortWriteback", testTransferAnnouncedPortWriteback),
]

do {
    for (name, test) in tests {
        do {
            try test()
        } catch {
            throw TestFailure(description: "\(name): \(error)")
        }
    }
    print("AirLaneDiscoverySupportSelfTests passed")
} catch {
    fputs("AirLaneDiscoverySupportSelfTests failed: \(error)\n", stderr)
    exit(1)
}
