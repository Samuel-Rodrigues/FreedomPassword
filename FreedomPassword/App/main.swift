import AppKit
import SwiftUI

// When Xcode launches the app to host unit tests, skip the UI: no window, no vault, no Keychain access.
if TestHostDetector.isHostingTests(environment: ProcessInfo.processInfo.environment) {
    let app = NSApplication.shared
    app.setActivationPolicy(.prohibited)
    app.run()
} else {
    FreedomPasswordApp.main()
}
