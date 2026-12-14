import CloudKit
import os
import UIKit

/// CloudKit pushes (another device changed the vault) become a notification the `AppModel` listens to.
final class AppDelegate: NSObject, UIApplicationDelegate {
    static let remoteNotification = Notification.Name("FreedomPasswordCloudKitPush")

    func application(
        _ application: UIApplication, didReceiveRemoteNotification userInfo: [AnyHashable: Any]
    ) async -> UIBackgroundFetchResult {
        guard CKNotification(fromRemoteNotificationDictionary: userInfo) != nil else { return .noData }
        NotificationCenter.default.post(name: Self.remoteNotification, object: nil)
        return .newData
    }

    func application(_ application: UIApplication, didFailToRegisterForRemoteNotificationsWithError error: Error) {
        Log.sync.error("Push registration failed: \(error.localizedDescription, privacy: .public)")
    }
}
