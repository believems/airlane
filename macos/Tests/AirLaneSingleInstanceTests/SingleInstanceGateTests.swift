import Foundation
@testable import AirLane
import Testing

/// Verifies the flock-based single-instance gate. Serialized because the
/// gate keeps its lock descriptor in shared static storage; each case works
/// on its own temporary path so the cases stay order-independent.
///
/// The gate has no release API by design — the winning process holds the fd
/// until the kernel reclaims it at exit — so a case's `acquire` overwrites
/// the fd stored by an earlier case and that earlier descriptor stays open
/// for the remainder of the test-runner process. That leak is bounded by
/// the number of cases and is harmless: the runner process is short-lived
/// and its fd limit is far above the case count.
@Suite(.serialized)
final class SingleInstanceGateTests {
    /// Directories created by this instance's cases; removed in `deinit`
    /// (Swift Testing's per-case teardown hook for class suites) so the
    /// suite leaves nothing accumulating under the system temp directory.
    private var createdDirectories: [URL] = []

    deinit {
        for directory in createdDirectories {
            try? FileManager.default.removeItem(at: directory)
        }
    }

    private func makeTemporaryDirectory() throws -> URL {
        let base = FileManager.default.temporaryDirectory
            .appendingPathComponent("AirLaneSingleInstanceTests", isDirectory: true)
        let directory = base.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        createdDirectories.append(directory)
        return directory
    }

    private func lockPath(under directory: URL) -> String {
        directory.appendingPathComponent(".instance.lock").path
    }

    @Test func acquireOnFreshPathAcquires() throws {
        let path = lockPath(under: try makeTemporaryDirectory())

        #expect(SingleInstanceGate.acquire(lockPath: path) == .acquired)
        #expect(FileManager.default.fileExists(atPath: path))
    }

    /// flock is bound to the open file description, so a second open() on the
    /// same path fails with EWOULDBLOCK under LOCK_NB even inside the same
    /// process — this is the branch a second launch of the app hits.
    @Test func secondAcquireOnSamePathReportsAlreadyRunning() throws {
        let path = lockPath(under: try makeTemporaryDirectory())

        #expect(SingleInstanceGate.acquire(lockPath: path) == .acquired)
        #expect(SingleInstanceGate.acquire(lockPath: path) == .alreadyRunning)
    }

    @Test func acquireCreatesMissingParentDirectories() throws {
        let nestedParent = try makeTemporaryDirectory()
            .appendingPathComponent("nested", isDirectory: true)
            .appendingPathComponent("parent", isDirectory: true)
        let path = lockPath(under: nestedParent)

        #expect(SingleInstanceGate.acquire(lockPath: path) == .acquired)
        #expect(FileManager.default.fileExists(atPath: path))
    }

    /// Fail-open fallback, exercised without mocking errno: `open` with
    /// O_RDWR|O_CREAT on an existing directory fails (EISDIR — not ENOENT,
    /// so the parent-rebuild retry does not fire) and the gate must hand
    /// back `.acquired` so a broken lock location never blocks startup.
    @Test func acquireWhenLockPathIsExistingDirectoryFailsOpen() throws {
        let occupiedDirectory = try makeTemporaryDirectory()
            .appendingPathComponent("occupied", isDirectory: true)
        try FileManager.default.createDirectory(at: occupiedDirectory, withIntermediateDirectories: true)

        #expect(SingleInstanceGate.acquire(lockPath: occupiedDirectory.path) == .acquired)
    }
}
