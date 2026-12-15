import Foundation

/// UserDefaults keys for the Settings window. Nothing secret is stored in defaults.
nonisolated enum SettingsKey {
    /// 0 = never.
    static let autoLockMinutes = "autoLockMinutes"
    static let lockOnScreenLock = "lockOnScreenLock"
    static let lockOnSleep = "lockOnSleep"
    /// 0 = never.
    static let clipboardClearSeconds = "clipboardClearSeconds"
    static let backupsToKeep = "backupsToKeep"
    static let sortOrder = "itemSortOrder"
    static let syncEnabled = "syncEnabled"
    static let hideFromScreenCapture = "hideFromScreenCapture"
    /// iPhone: lock this long after leaving the app (0 = immediately).
    static let lockOnLeaveSeconds = "lockOnLeaveSeconds"
    /// Mac: the Chrome extension may talk to the app (helper registered with the browsers, socket open). Off by default.
    static let chromeExtensionEnabled = "chromeExtensionEnabled"
    /// The "Cofre" the lists show: "" all, "none" without a cofre, or a group's UUID. Not secret (just an ID).
    static let vaultScope = "vaultScope"

    static var defaults: [String: Any] {
        [
            autoLockMinutes: 15,
            lockOnScreenLock: true,
            lockOnSleep: true,
            clipboardClearSeconds: 60,
            backupsToKeep: VaultStorage.defaultBackupsToKeep,
            sortOrder: ItemSortOrder.name.rawValue,
            syncEnabled: true,
            hideFromScreenCapture: true,
            lockOnLeaveSeconds: 0,
        ]
    }

    static let autoLockChoices = [1, 5, 15, 30, 60, 0]
    static let clipboardChoices = [30, 60, 120, 0]
    static let backupChoices = [5, 10, 20, 50]
    static let lockOnLeaveChoices = [0, 60, 300, 900]
}
