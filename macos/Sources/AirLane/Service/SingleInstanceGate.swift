import Foundation

#if canImport(Darwin)
import Darwin
#endif

enum SingleInstanceOutcome {
    case acquired
    case alreadyRunning
}

/// Advisory single-instance gate backed by a non-blocking exclusive `flock`
/// on a lock file under Application Support.
///
/// The winning process keeps the lock file descriptor in static storage for
/// the rest of its lifetime, so the kernel releases the lock automatically
/// when the process exits; there is deliberately no release API, because the
/// gate only has to outlive every other code path in the process. The gate is
/// an optimization, not an availability gate: unexpected failures (missing
/// permissions, unusable storage, ...) fail open — the caller proceeds with
/// `.acquired` plus a warning log instead of blocking startup.
enum SingleInstanceGate {
    /// Written once from the main thread during process startup before any
    /// other task exists; afterwards the descriptor is only held (never
    /// read or closed) until the kernel reclaims it at process exit.
    nonisolated(unsafe) private static var lockFD: Int32?

    static func acquire(lockPath: String? = nil) -> SingleInstanceOutcome {
        let path = lockPath ?? defaultLockPath()
        makeParentDirectory(of: path)

        guard let fd = openLockFile(at: path) else { return .acquired }
        guard flock(fd, LOCK_EX | LOCK_NB) == 0 else {
            let code = errno
            close(fd)
            if code == EWOULDBLOCK || code == EAGAIN {
                return .alreadyRunning
            }
            logTransfer("⚠️ Single-instance flock failed (errno \(code)); failing open")
            return .acquired
        }

        lockFD = fd
        return .acquired
    }

    /// Lock file inside the AirLane support directory, following the
    /// support-directory convention shared with CertificateManager and the
    /// file logger.
    private static func defaultLockPath() -> String {
        let appSupport = FileManager.default
            .urls(for: .applicationSupportDirectory, in: .userDomainMask)
            .first!
        return appSupport
            .appendingPathComponent("AirLane", isDirectory: true)
            .appendingPathComponent(".instance.lock", isDirectory: false)
            .path
    }

    /// Best-effort mkdir -p: `open` with O_CREAT creates the lock file but
    /// not intermediate directories.
    private static func makeParentDirectory(of path: String) {
        let parent = (path as NSString).deletingLastPathComponent
        guard !parent.isEmpty else { return }
        try? FileManager.default.createDirectory(
            atPath: parent,
            withIntermediateDirectories: true
        )
    }

    /// Opens the lock file (created on demand). A single ENOENT retry after
    /// rebuilding the parent directory covers a directory that vanished since
    /// the mkdir; any other open failure fails open with a warning. The lock
    /// file is created empty and never written: it holds no content to leak,
    /// and flock semantics are independent of permission bits, so 0644 is
    /// its steady mode (the 0600 discipline applies to logs, which carry
    /// content).
    private static func openLockFile(at path: String) -> Int32? {
        var fd = open(path, O_RDWR | O_CREAT, 0o644)
        if fd < 0 && errno == ENOENT {
            makeParentDirectory(of: path)
            fd = open(path, O_RDWR | O_CREAT, 0o644)
        }
        guard fd >= 0 else {
            logTransfer("⚠️ Single-instance lock file unavailable (errno \(errno)); failing open")
            return nil
        }
        return fd
    }
}
