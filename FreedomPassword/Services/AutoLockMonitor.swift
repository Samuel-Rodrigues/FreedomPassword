import AppKit
import CoreGraphics

/// Locks the vault after inactivity, when the screen locks and before the Mac sleeps (each per Settings).
final class AutoLockMonitor {
    enum Reason: String {
        case inactivity, screenLocked, sleep
    }

    private let defaults: UserDefaults
    private let onLock: (Reason) -> Void
    private var observers: [(NotificationCenter, NSObjectProtocol)] = []
    private var idleTask: Task<Void, Never>?

    init(defaults: UserDefaults = .standard, onLock: @escaping (Reason) -> Void) {
        self.defaults = defaults
        self.onLock = onLock
    }

    func start() {
        guard observers.isEmpty else { return }
        let workspace = NSWorkspace.shared.notificationCenter
        observe(workspace, NSWorkspace.willSleepNotification) { [weak self] in
            guard let self, self.defaults.bool(forKey: SettingsKey.lockOnSleep) else { return }
            self.onLock(.sleep)
        }
        let distributed = DistributedNotificationCenter.default()
        observe(distributed, Notification.Name("com.apple.screenIsLocked")) { [weak self] in
            guard let self, self.defaults.bool(forKey: SettingsKey.lockOnScreenLock) else { return }
            self.onLock(.screenLocked)
        }
        idleTask = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(10))
                self?.checkIdle()
            }
        }
    }

    func stop() {
        for (center, token) in observers { center.removeObserver(token) }
        observers.removeAll()
        idleTask?.cancel()
        idleTask = nil
    }

    private func observe(_ center: NotificationCenter, _ name: Notification.Name, _ action: @escaping @MainActor () -> Void) {
        let token = center.addObserver(forName: name, object: nil, queue: .main) { _ in
            MainActor.assumeIsolated { action() }
        }
        observers.append((center, token))
    }

    private func checkIdle() {
        let minutes = defaults.integer(forKey: SettingsKey.autoLockMinutes)
        guard Self.shouldLock(idleSeconds: Self.systemIdleSeconds(), limitMinutes: minutes) else { return }
        onLock(.inactivity)
    }

    nonisolated static func shouldLock(idleSeconds: TimeInterval, limitMinutes: Int) -> Bool {
        limitMinutes > 0 && idleSeconds >= TimeInterval(limitMinutes * 60)
    }

    /// Seconds since the last keyboard, mouse or trackpad event anywhere in the user session.
    nonisolated static func systemIdleSeconds() -> TimeInterval {
        // kCGAnyInputEventType (~0) is not a declared case, but imported C enums accept any raw value.
        guard let anyInput = CGEventType(rawValue: ~0) else { return 0 }
        return CGEventSource.secondsSinceLastEventType(.combinedSessionState, eventType: anyInput)
    }
}
