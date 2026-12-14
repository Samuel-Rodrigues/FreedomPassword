import AppKit
import CloudKit
import os

/// Push notifications from CloudKit (another device changed the vault) are turned into a notification the
/// `AppModel` listens to.
final class AppDelegate: NSObject, NSApplicationDelegate {
    static let remoteNotification = Notification.Name("FreedomPasswordCloudKitPush")

    func application(_ application: NSApplication, didReceiveRemoteNotification userInfo: [String: Any]) {
        guard CKNotification(fromRemoteNotificationDictionary: userInfo) != nil else { return }
        NotificationCenter.default.post(name: Self.remoteNotification, object: nil)
    }

    func application(_ application: NSApplication, didFailToRegisterForRemoteNotificationsWithError error: Error) {
        Log.sync.error("Push registration failed: \(error.localizedDescription, privacy: .public)")
    }
}
