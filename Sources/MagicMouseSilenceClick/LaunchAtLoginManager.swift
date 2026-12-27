import Foundation
import ServiceManagement

/// Manages zero-config Launch-at-Login registration via `SMAppService.mainApp` when running inside an `.app` bundle.
enum LaunchAtLoginManager {
    private static let initialSetupDefaultsKey = "didConfigureDefaultLaunchAtLogin"

    static var isRunningFromAppBundle: Bool {
        Bundle.main.bundlePath.hasSuffix(".app")
    }

    static var isEnabled: Bool {
        guard isRunningFromAppBundle else { return false }
        return SMAppService.mainApp.status == .enabled
    }

    /// Automatically registers Launch at Login once on the very first `.app` launch so it works out-of-the-box after `brew install`.
    static func configureDefaultOnFirstLaunchIfNeeded() {
        guard isRunningFromAppBundle else { return }
        let defaults = UserDefaults.standard
        guard !defaults.bool(forKey: initialSetupDefaultsKey) else { return }
        defaults.set(true, forKey: initialSetupDefaultsKey)

        if SMAppService.mainApp.status == .notRegistered {
            try? SMAppService.mainApp.register()
        }
    }

    @discardableResult
    static func setEnabled(_ enabled: Bool) -> Bool {
        guard isRunningFromAppBundle else { return false }
        do {
            if enabled {
                if SMAppService.mainApp.status != .enabled {
                    try SMAppService.mainApp.register()
                }
            } else {
                if SMAppService.mainApp.status == .enabled {
                    try SMAppService.mainApp.unregister()
                }
            }
            return true
        } catch {
            return false
        }
    }
}
