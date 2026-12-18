import AirLaneUpdater
import Cocoa
import Foundation

@MainActor
final class UpdateService {
    static let shared = UpdateService()

    private let updater: any UpdaterProviding

    var currentVersion: String {
        Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "0.1.0"
    }

    private init(updater: (any UpdaterProviding)? = nil) {
        self.updater = updater ?? makeUpdaterController()
    }

    static var savedAutoUpdatePreference: Bool {
        let defaults = UserDefaults.standard
        if defaults.object(forKey: Self.autoUpdateDefaultsKey) == nil {
            return true
        }
        return defaults.bool(forKey: Self.autoUpdateDefaultsKey)
    }

    static let autoUpdateDefaultsKey = "auto_update_enabled"

    func configureAutoUpdate(enabled: Bool) {
        updater.automaticallyChecksForUpdates = enabled
        updater.automaticallyDownloadsUpdates = enabled
    }
}

@MainActor
private func makeUpdaterController() -> any UpdaterProviding {
    DisabledUpdaterController(unavailableReason: "Updates unavailable in this build.")
}
