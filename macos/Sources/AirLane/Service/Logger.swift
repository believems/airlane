import AirLaneConsoleSupport
import Foundation

@Sendable
func logTransfer(_ message: String) {
    FileLogger.log(message)
}

enum FileLogger {
    private static let store = FileLogStore.shared

    static func bootstrap() {
        Task(priority: .background) {
            await store.bootstrap()
        }
    }
    static func log(_ message: String) {
        let formatter = ISO8601DateFormatter()
        let timestamp = formatter.string(from: Date())
        let logMessage = "[\(timestamp)] \(message)\n"
        print(logMessage, terminator: "")

        Task(priority: .background) {
            await store.persist(logMessage)
        }
    }

    static func tail(maxLines: Int = 120) async -> [String] {
        await store.tail(maxLines: maxLines)
    }

    static func export(to destinationURL: URL) async throws {
        try await store.export(to: destinationURL)
    }

    static func clear() async throws {
        try await store.clear()
    }

    static func storageURL() async -> URL {
        await store.storageURL()
    }
}
