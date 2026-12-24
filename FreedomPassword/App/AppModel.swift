import AppKit
import FreedomCore
import os
import Observation

/// Owns the long-lived services and wires the automatic lock to the session.
@Observable
final class AppModel {
    let session: VaultSession
    let clipboard: ClipboardManager
    let cloudSync: CloudSync
    let browser: BrowserModel
    @ObservationIgnored private var autoLock: AutoLockMonitor?
    @ObservationIgnored let windowPrivacy = WindowPrivacy()
    @ObservationIgnored let confirmationGate = ConfirmationGate()
    @ObservationIgnored private var observers: [NSObjectProtocol] = []
    @ObservationIgnored private var started = false
    @ObservationIgnored private var identitySync: CredentialIdentitySync?
    @ObservationIgnored private var browserBridge: BrowserBridgeServer?
    @ObservationIgnored private var lastActivationSync = Date.distantPast

    init(clipboard: ClipboardManager = ClipboardManager()) {
        let location = Self.vaultLocation()
        var session = VaultSession(storage: VaultStorage(location: location))
        #if DEBUG
        if DemoVault.isOn { session = DemoVault.makeSession() }
        #endif
        self.session = session
        self.clipboard = clipboard
        cloudSync = CloudSync(session: session, directory: location.directory, testPrefix: SyncConfig.testPrefix)
        #if DEBUG
        browser = BrowserModel(session: session, inMemoryOnly: DemoVault.isOn)
        #else
        browser = BrowserModel(session: session)
        #endif
    }

    /// iCloud sync is on in Settings (and allowed in this build/run).
    var syncEnabled: Bool {
        SyncConfig.isAllowed && UserDefaults.standard.bool(forKey: SettingsKey.syncEnabled)
    }

    /// Turns sync on or off right away (Settings switch).
    /// Passkeys the AutoFill extension made while the app was elsewhere.
    func absorbInbox() {
        do {
            if try session.absorbInbox() > 0 { Log.app.info("Took new passkeys from the AutoFill extension") }
        } catch {
            Log.app.error("Inbox not taken: \(error.localizedDescription, privacy: .public)")
        }
    }

    func updateSync() {
        if syncEnabled && session.isUnlocked {
            cloudSync.start()
        } else {
            cloudSync.stop()
        }
    }

    /// Runs once, even if the window closes and reopens (its `.task` runs again).
    func start() async {
        guard !started else { return }
        started = true
        MediaTemporary.removeAll() // left by a video that was being added when the app closed
        UserDefaults.standard.register(defaults: SettingsKey.defaults)
        windowPrivacy.start()
        let monitor = AutoLockMonitor { [weak self] reason in
            guard let self, self.session.isUnlocked else { return }
            Log.app.info("Locking vault: \(reason.rawValue, privacy: .public)")
            self.session.lock()
        }
        monitor.start()
        autoLock = monitor
        let center = NotificationCenter.default
        observers.append(center.addObserver(forName: NSApplication.willTerminateNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.browser.flush()
                self?.browser.rememberPlaces()
                self?.session.flushResume()
                self?.cloudSync.keepUnsent()
                self?.clipboard.clearIfOwned()
            }
        })
        observers.append(center.addObserver(forName: NSApplication.didBecomeActiveNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.syncOnActivation() }
        })
        observers.append(center.addObserver(forName: AppDelegate.remoteNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self else { return }
                Task { await self.cloudSync.syncNow() }
            }
        })
        session.onPhaseChange = { [weak self] phase in
            if phase != .unlocked { self?.confirmationGate.reset() }
            self?.updateSync()
            // After sync starts, so the deletions reach iCloud.
            if phase == .unlocked {
                self?.browser.vaultUnlocked()
                try? self?.session.purgeExpiredTrash()
                self?.absorbInbox()
            }
        }
        Timer.scheduledTimer(withTimeInterval: 20, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self, self.session.isUnlocked else { return }
                self.absorbInbox()
            }
        }
        let identitySync = CredentialIdentitySync(session: session)
        identitySync.start()
        self.identitySync = identitySync
        if SyncConfig.isAllowed { NSApp.registerForRemoteNotifications() }
        if UserDefaults.standard.bool(forKey: SettingsKey.chromeExtensionEnabled) { applyChromeExtension(enabled: true) }
        await session.load()
        #if DEBUG
        // `-debugOpenBrowser YES` leaves the Navegador open.
        if DemoVault.isOn, let password = try? await DemoVault.fill(session), UserDefaults.standard.bool(forKey: "debugOpenBrowser") {
            try? await browser.unlock(password: password)
        }
        #endif
    }

    // MARK: - Chrome extension

    /// Turns the Chrome extension's access on (registers the helper with the browsers, opens the socket) or off.
    func setChromeExtension(enabled: Bool) {
        UserDefaults.standard.set(enabled, forKey: SettingsKey.chromeExtensionEnabled)
        applyChromeExtension(enabled: enabled)
    }

    private func applyChromeExtension(enabled: Bool) {
        if enabled {
            BrowserHostRegistration.register()
            if browserBridge == nil { browserBridge = makeBrowserBridge() }
            browserBridge?.start()
        } else {
            browserBridge?.stop()
            browserBridge = nil
            BrowserHostRegistration.unregister()
        }
    }

    private func makeBrowserBridge() -> BrowserBridgeServer {
        let handler = BrowserRequestHandler(
            session: session, gate: confirmationGate,
            copy: { [weak self] value, message, isSecret in
                let seconds = UserDefaults.standard.integer(forKey: SettingsKey.clipboardClearSeconds)
                self?.clipboard.copy(value, message: message, isSecret: isSecret, clearAfter: seconds)
            },
            showApp: {
                NSApp.activate()
                NSApp.windows.first { $0.identifier?.rawValue == "main" || $0.title == "Freedom Password" }?
                    .makeKeyAndOrderFront(nil)
            })
        return BrowserBridgeServer { line in
            let decoder = JSONDecoder()
            guard let request = try? decoder.decode(BrowserBridge.Request.self, from: line) else {
                return (try? JSONEncoder().encode(BrowserBridge.Response.failure(0, "Pedido inválido."))) ?? Data()
            }
            let response = await handler.handle(request)
            return (try? JSONEncoder().encode(response)) ?? Data()
        }
    }

    /// A vault that another device put in iCloud, for the setup wizard (nil: none, sync off or no account).
    func findCloudVault() async -> CloudVaultLocator.Found? {
        guard syncEnabled else { return nil }
        do {
            return try await CloudVaultLocator.find(testPrefix: SyncConfig.testPrefix)
        } catch {
            Log.sync.error("Looking for a vault in iCloud failed: \(error.localizedDescription, privacy: .public)")
            return nil
        }
    }

    /// Uses the vault found in iCloud on this Mac. The record change tags are saved first, so the first sync
    /// recognizes what is already on the server.
    func adoptCloudVault(_ found: CloudVaultLocator.Found, password: String, secretKeyText: String) async throws {
        let directory = session.storage.location.directory
        try FileManager.default.createDirectory(
            at: directory, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        let stateURL = SyncStateFile.url(in: directory)
        SyncStateFile(zoneName: found.zoneName, engineState: nil, systemFields: found.systemFields,
                      headerChangedAt: found.headerChangedAt).save(to: stateURL)
        do {
            try await session.adoptCloudVault(found.file, password: password, secretKeyText: secretKeyText)
        } catch {
            try? FileManager.default.removeItem(at: stateURL)
            throw error
        }
    }

    /// Fetches when the app comes to the front, at most every 15 s.
    private func syncOnActivation() {
        if session.isUnlocked { absorbInbox() }
        guard cloudSync.isRunning, Date.now.timeIntervalSince(lastActivationSync) > 15 else { return }
        lastActivationSync = .now
        Task { await cloudSync.syncNow() }
    }

    /// Debug builds accept `-debugVaultDirectory <path>` to try the app without touching the real vault.
    private static func vaultLocation() -> VaultLocation {
        #if DEBUG
        if let path = UserDefaults.standard.string(forKey: "debugVaultDirectory"), !path.isEmpty {
            return VaultLocation(directory: URL(filePath: path, directoryHint: .isDirectory))
        }
        // The demo uses a temporary vault: never copy the real one.
        if DemoVault.isOn { return .legacyMac }
        // A Debug copy syncs with the iCloud development environment, so it never opens the real vault (what it
        // changed there would not reach the other devices): it keeps a vault of its own.
        let support = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        return VaultLocation(directory: support.appending(path: "Freedom Password (Debug)", directoryHint: .isDirectory))
        #else
        let standard = VaultLocation.standard
        do {
            if try VaultMigration.copyIfNeeded(from: .legacyMac, to: standard) == .copied {
                Log.app.info("Vault copied to the shared container")
            }
        } catch {
            // Keep using the old folder; AutoFill stays off until the copy works.
            Log.app.error("Vault copy to the shared container failed: \(error.localizedDescription, privacy: .public)")
            return .legacyMac
        }
        return standard
        #endif
    }
}
