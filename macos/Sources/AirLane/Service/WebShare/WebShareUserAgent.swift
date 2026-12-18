import Foundation

/// Short browser description parsed from a request's `User-Agent` header,
/// shown on the host's request cards (for example "Chrome (Windows)").
enum WebShareUserAgent {
    static func describe(_ userAgent: String?) -> String {
        guard let userAgent, !userAgent.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            return AirLaneLocalization.localized("Unknown")
        }

        let browser: String
        if userAgent.contains("Edg/") {
            browser = "Edge"
        } else if userAgent.contains("Chrome/") {
            browser = "Chrome"
        } else if userAgent.contains("Firefox/") {
            browser = "Firefox"
        } else if userAgent.contains("Safari/") {
            browser = "Safari"
        } else {
            browser = AirLaneLocalization.localized("Browser")
        }

        let os: String?
        if userAgent.contains("Windows") {
            os = "Windows"
        } else if userAgent.contains("Android") {
            os = "Android"
        } else if userAgent.contains("iPhone") || userAgent.contains("iPad") {
            os = "iOS"
        } else if userAgent.contains("Mac OS") {
            os = "macOS"
        } else if userAgent.contains("Linux") {
            os = "Linux"
        } else {
            os = nil
        }

        guard let os else { return browser }
        return "\(browser) (\(os))"
    }
}
