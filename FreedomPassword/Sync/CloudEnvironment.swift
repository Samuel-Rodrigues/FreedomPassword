import Foundation
import Security

/// Which CloudKit environment this build talks to. Developer ID builds carry
/// `com.apple.developer.icloud-container-environment = Production`; development builds
/// (Debug, tests) have no such entitlement and use Development.
nonisolated enum CloudEnvironment: String, Sendable {
    case development
    case production

    static let current: CloudEnvironment = {
        guard let task = SecTaskCreateFromSelf(nil),
              let value = SecTaskCopyValueForEntitlement(task, "com.apple.developer.icloud-container-environment" as CFString, nil)
        else { return .development }
        let text = (value as? String) ?? ((value as? [String])?.first ?? "")
        return text.caseInsensitiveCompare("Production") == .orderedSame ? .production : .development
    }()

    /// Sync state file for this environment, so a production build never reads the
    /// change tokens of the development database (and vice versa).
    func stateURL(in directory: URL) -> URL {
        directory.appendingPathComponent("sync-\(rawValue).json")
    }
}
