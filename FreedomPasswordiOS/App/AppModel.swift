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
    @ObservationIgnored let confirmationGate = ConfirmationGate()
    @ObservationIgnored private var started = false
    @ObservationIgnored private var leftAt: Date?
    @ObservationIgnored private var lastActivationSync = Date.distantPast
    @ObservationIgnored private var observers: [NSObjectProtocol] = []
    @ObservationIgnored private var identityUpdate: Task<Void, Never>?

    init() {
        let location = VaultLocation.standard
        var session = VaultSession(storage: VaultStorage(location: location))
        #if DEBUG
        if DemoVault.isOn { session = DemoVault.makeSession() }
        #endif
        self.session = session
        cloudSync = CloudSync(session: session, directory: location.directory, testPrefix: SyncConfig.testPrefix)
    }

    var syncEnabled: Bool {
        SyncConfig.isAllowed && UserDefaults.standard.bool(forKey: SettingsKey.syncEnabled)
    }

    func start() async {
        guard !started else { return }
        started = true
        UserDefaults.standard.register(defaults: SettingsKey.defaults)
        session.onPhaseChange = { [weak self] phase in
            if phase != .unlocked { self?.confirmationGate.reset() }
            self?.updateSync()
        }
        observeItemsForAutoFill()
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
        if DemoVault.isOn { try? await DemoVault.fill(session) }
        #endif
    }

    /// Refreshes the AutoFill suggestions whenever the decrypted items change (unlock, edits, sync), a second
    /// after the last change.
    private func observeItemsForAutoFill() {
        withObservationTracking {
            _ = session.items
        } onChange: { [weak self] in
            Task { @MainActor in
                guard let self else { return }
                self.scheduleIdentityUpdate()
                self.observeItemsForAutoFill()
            }
        }
    }

    private func scheduleIdentityUpdate() {
        guard session.isUnlocked else { return }
        identityUpdate?.cancel()
        identityUpdate = Task { [weak self] in
            try? await Task.sleep(for: .seconds(1))
            guard !Task.isCancelled, let self, self.session.isUnlocked else { return }
            await CredentialIdentities.update(from: self.session.items)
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
        case .active:
            if let leftAt, session.isUnlocked {
                let delay = TimeInterval(UserDefaults.standard.integer(forKey: SettingsKey.lockOnLeaveSeconds))
                if Date.now.timeIntervalSince(leftAt) >= delay { session.lock() }
            }
            leftAt = nil
            if cloudSync.isRunning, Date.now.timeIntervalSince(lastActivationSync) > 15 {
                lastActivationSync = .now
                Task { await cloudSync.syncNow() }
            }
        default:
            break
        }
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
