import FreedomCore
import Observation
import os
import SwiftUI
import UIKit

/// The iPhone's long-lived services: the vault session, iCloud sync, clipboard and the sensitive-item gate.
/// Locks when the app has been away longer than the setting (immediately by default).
@Observable
final class AppModel {
    let session: VaultSession
    let clipboard = ClipboardManager()
    let cloudSync: CloudSync
    let browser: BrowserModel
    @ObservationIgnored let confirmationGate = ConfirmationGate()
    @ObservationIgnored private var started = false
    @ObservationIgnored private var leftAt: Date?
    @ObservationIgnored private var backgroundTask = UIBackgroundTaskIdentifier.invalid
    @ObservationIgnored private var lastActivationSync = Date.distantPast
    @ObservationIgnored private var observers: [NSObjectProtocol] = []
    @ObservationIgnored private var identitySync: CredentialIdentitySync?

    init() {
        let location = VaultLocation.standard
        var session = VaultSession(storage: VaultStorage(location: location))
        #if DEBUG
        if DemoVault.isOn { session = DemoVault.makeSession() }
        #endif
        self.session = session
        cloudSync = CloudSync(session: session, directory: location.directory, testPrefix: SyncConfig.testPrefix)
        #if DEBUG
        browser = BrowserModel(session: session, inMemoryOnly: DemoVault.isOn)
        #else
        browser = BrowserModel(session: session)
        #endif
    }

    var syncEnabled: Bool {
        SyncConfig.isAllowed && UserDefaults.standard.bool(forKey: SettingsKey.syncEnabled)
    }

    func start() async {
        guard !started else { return }
        started = true
        MediaTemporary.removeAll() // left by a video that was being added when the app closed
        UserDefaults.standard.register(defaults: SettingsKey.defaults)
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
        let identitySync = CredentialIdentitySync(session: session)
        identitySync.start()
        self.identitySync = identitySync
        observers.append(NotificationCenter.default.addObserver(
            forName: AppDelegate.remoteNotification, object: nil, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self else { return }
                Task { await self.cloudSync.syncNow() }
            }
        })
        if SyncConfig.isAllowed { UIApplication.shared.registerForRemoteNotifications() }
        await session.load()
        #if DEBUG
        // `-debugOpenBrowser YES` leaves the Navegador open.
        if DemoVault.isOn, let password = try? await DemoVault.fill(session), UserDefaults.standard.bool(forKey: "debugOpenBrowser") {
            try? await browser.unlock(password: password)
        }
        #endif
    }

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

    /// Lock after leaving the app, as set in Ajustes; fetch from iCloud when coming back.
    func scenePhaseChanged(to phase: ScenePhase) {
        switch phase {
        case .background:
            if leftAt == nil { leftAt = .now }
            // Whatever the lock-on-leave setting says.
            browser.lock()
            browser.flush()
            session.closeMedia()
            session.hideMenus()
            session.flushResume()
            sendBeforeSuspension()
        case .active:
            if let leftAt, session.isUnlocked {
                let delay = TimeInterval(UserDefaults.standard.integer(forKey: SettingsKey.lockOnLeaveSeconds))
                if Date.now.timeIntervalSince(leftAt) >= delay { session.lock() }
            }
            leftAt = nil
            if session.isUnlocked { absorbInbox() }
            if cloudSync.isRunning, Date.now.timeIntervalSince(lastActivationSync) > 15 {
                lastActivationSync = .now
                Task { await cloudSync.syncNow() }
            }
        case .inactive:
            // The app switcher: closing the app from there may give no other notice.
            browser.rememberPlaces()
            session.flushResume()
        default:
            break
        }
    }

    /// iOS suspends the app seconds after it leaves the screen: ask for time to send the last tabs and edits, so they
    /// are there when the user picks up the Mac.
    private func sendBeforeSuspension() {
        cloudSync.keepUnsent()
        guard cloudSync.hasPendingChanges, backgroundTask == .invalid else { return }
        backgroundTask = UIApplication.shared.beginBackgroundTask(withName: "sync") { [weak self] in self?.endBackgroundTask() }
        Task {
            await cloudSync.sendPending()
            endBackgroundTask()
        }
    }

    private func endBackgroundTask() {
        guard backgroundTask != .invalid else { return }
        UIApplication.shared.endBackgroundTask(backgroundTask)
        backgroundTask = .invalid
    }

    func copy(_ value: String, message: String, isSecret: Bool) {
        let seconds = UserDefaults.standard.integer(forKey: SettingsKey.clipboardClearSeconds)
        clipboard.copy(value, message: message, isSecret: isSecret, clearAfter: seconds)
    }

    // MARK: - Vault already in iCloud

    func findCloudVault() async -> CloudVaultLocator.Found? {
        guard syncEnabled else { return nil }
        do {
            return try await CloudVaultLocator.find(testPrefix: SyncConfig.testPrefix)
        } catch {
            Log.sync.error("Looking for a vault in iCloud failed: \(error.localizedDescription, privacy: .public)")
            return nil
        }
    }

    func adoptCloudVault(_ found: CloudVaultLocator.Found, password: String, secretKeyText: String) async throws {
        let directory = session.storage.location.directory
        try FileManager.default.createDirectory(
            at: directory, withIntermediateDirectories: true,
            attributes: [.posixPermissions: 0o700, .protectionKey: FileProtectionType.complete])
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
}
