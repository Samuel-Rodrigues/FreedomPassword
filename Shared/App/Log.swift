import Foundation
import os

/// Loggers for `log stream --predicate 'subsystem == "com.samuelrodrigues.FreedomPassword"'`.
/// Never log passwords, the Secret Key, keys or item contents.
nonisolated enum Log {
    static let subsystem = Bundle.main.bundleIdentifier ?? "com.samuelrodrigues.FreedomPassword"

    static let app = Logger(subsystem: subsystem, category: "app")
    static let vault = Logger(subsystem: subsystem, category: "vault")
    static let sync = Logger(subsystem: subsystem, category: "sync")
}
