import AirLaneUpdater
import Cocoa
import Foundation

@MainActor
final class UpdateService {
    static let shared = UpdateService()

    private let updater: any UpdaterProviding
    var onStatusChange: (() -> Void)?

    var currentVersion: String {
        Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "5.0.2"
    }

    var isUpdateReady: Bool {
        updater.updateStatus.isUpdateReady
    }

    var isAvailable: Bool {
        updater.isAvailable
    }

    var unavailableReason: String? {
        updater.unavailableReason
    }

    private init(updater: (any UpdaterProviding)? = nil) {
        self.updater = updater ?? makeUpdaterController(savedAutoUpdate: Self.savedAutoUpdatePreference)
        self.updater.updateStatus.onChange = { [weak self] in
            self?.onStatusChange?()
        }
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

    func checkUpdate(explicit: Bool) {
        guard explicit else {
            return
        }

        guard updater.isAvailable else {
            showUnavailableAlert()
            return
        }

        updater.checkForUpdates(NSApp)
    }

    func installUpdate() {
        guard updater.isAvailable else {
            showUnavailableAlert()
            return
        }

        updater.installUpdate()
    }

    private func showUnavailableAlert() {
        let alert = NSAlert()
        alert.messageText = AirLaneLocalization.localized("Updates Unavailable")
        alert.informativeText = updater.unavailableReason
            ?? AirLaneLocalization.localized("This build cannot use automatic updates.")
        alert.addButton(withTitle: AirLaneLocalization.localized("OK"))
        alert.runModal()
    }
}

@MainActor
private func makeUpdaterController(savedAutoUpdate: Bool) -> any UpdaterProviding {
    _ = savedAutoUpdate
    return DisabledUpdaterController(unavailableReason: "Updates unavailable in this build.")
}
