import Foundation
import Security

/// Which CloudKit environment this build talks to. Developer ID builds carry
/// `com.apple.developer.icloud-container-environment = Production`; development builds
/// (Debug, tests) have no such entitlement and use Development.
nonisolated enum CloudEnvironment: String, Sendable {
    case development
    case production

    static let current: CloudEnvironment = {
        #if os(macOS)
        guard let task = SecTaskCreateFromSelf(nil),
              let value = SecTaskCopyValueForEntitlement(task, "com.apple.developer.icloud-container-environment" as CFString, nil)
        else { return .development }
        let text = (value as? String) ?? ((value as? [String])?.first ?? "")
        return text.caseInsensitiveCompare("Production") == .orderedSame ? .production : .development
        #else
        // iOS cannot read its own entitlements: Release builds carry the Production entitlement
        // (Config/FreedomPasswordiOS-Release.entitlements), Debug builds use Development.
        #if DEBUG
        return .development
        #else
        return .production
        #endif
        #endif
    }()

    /// Sync state file for this environment, so a production build never reads the
    /// change tokens of the development database (and vice versa).
    func stateURL(in directory: URL) -> URL {
        directory.appendingPathComponent("sync-\(rawValue).json")
    }
}
