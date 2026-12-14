import Foundation

/// Detects when the app was launched by Xcode/xcodebuild to host the unit tests.
nonisolated enum TestHostDetector {
    private static let xcTestVariables = [
        "XCTestConfigurationFilePath",
        "XCTestBundlePath",
        "XCTestSessionIdentifier",
    ]

    static func isHostingTests(environment: [String: String]) -> Bool {
        if xcTestVariables.contains(where: { environment[$0] != nil }) {
            return true
        }
        if let inserted = environment["DYLD_INSERT_LIBRARIES"], inserted.contains("libXCTestBundleInject") {
            return true
        }
        return false
    }
}
