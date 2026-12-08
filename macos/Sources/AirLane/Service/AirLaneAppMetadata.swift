import Foundation

enum AirLaneAppMetadata {
    static var version: String {
        let value = Bundle.main
            .object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String
        let normalized = value?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        return normalized.isEmpty ? "development" : normalized
    }
}
