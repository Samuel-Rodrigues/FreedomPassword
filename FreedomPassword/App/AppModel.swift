import AppKit
import os
import Observation

/// Owns the long-lived services and wires the automatic lock to the session.
@Observable
final class AppModel {
    let session: VaultSession
    let clipboard: ClipboardManager
    @ObservationIgnored private var autoLock: AutoLockMonitor?
    @ObservationIgnored private var terminateObserver: NSObjectProtocol?
    @ObservationIgnored private var started = false

    init(session: VaultSession? = nil, clipboard: ClipboardManager = ClipboardManager()) {
        self.session = session ?? VaultSession(storage: VaultStorage(location: Self.vaultLocation()))
        self.clipboard = clipboard
    }

    /// Runs once, even if the window closes and reopens (its `.task` runs again).
    func start() async {
        guard !started else { return }
        started = true
        UserDefaults.standard.register(defaults: SettingsKey.defaults)
        let monitor = AutoLockMonitor { [weak self] reason in
            guard let self, self.session.isUnlocked else { return }
            Log.app.info("Locking vault: \(reason.rawValue, privacy: .public)")
            self.session.lock()
        }
        monitor.start()
        autoLock = monitor
        terminateObserver = NotificationCenter.default.addObserver(
            forName: NSApplication.willTerminateNotification, object: nil, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.clipboard.clearIfOwned() }
        }
        await session.load()
    }

    /// Debug builds accept `-debugVaultDirectory <path>` to try the app without touching the real vault.
    private static func vaultLocation() -> VaultLocation {
        #if DEBUG
        if let path = UserDefaults.standard.string(forKey: "debugVaultDirectory"), !path.isEmpty {
            return VaultLocation(directory: URL(filePath: path, directoryHint: .isDirectory))
        }
        #endif
        return .standard
    }
}
