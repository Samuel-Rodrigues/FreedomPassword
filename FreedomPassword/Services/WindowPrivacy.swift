import AppKit

/// Keeps every window of the app (main window, sheets, popovers, Settings, generator) out of screenshots and screen
/// sharing when the setting is on, by marking them `sharingType = .none`.
final class WindowPrivacy {
    private var observer: NSObjectProtocol?

    func start() {
        guard observer == nil else { return }
        // Cheap: a handful of windows, and only those whose value differs are touched.
        observer = NotificationCenter.default.addObserver(
            forName: NSApplication.didUpdateNotification, object: nil, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.apply() }
        }
        apply()
    }

    func apply() {
        let hidden = UserDefaults.standard.bool(forKey: SettingsKey.hideFromScreenCapture)
        let wanted: NSWindow.SharingType = hidden ? .none : .readOnly
        for window in NSApp.windows where window.sharingType != wanted {
            window.sharingType = wanted
        }
    }
}
