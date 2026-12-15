import Foundation

/// Messages between the Chrome extension and the Mac app (docs/DESIGN.md §16). The extension talks to the
/// `FreedomPasswordBridge` helper with Chrome's native messaging; the helper relays each message, unchanged, to the
/// app over a local socket. Only the app opens the vault, matches sites and asks for Touch ID.
public enum BrowserBridge {
    /// Chrome's native-messaging host name and the folder file it registers.
    public static let hostName = "com.samuelrodrigues.freedompassword"
    /// The extension's fixed ID (from the public key in its manifest).
    public static let extensionIDs: Set<String> = ["fpmfjhhfcnklbpbeepfddgjbgjboknid"]
    /// Socket file in the App Group container, readable only by the user.
    public static let socketName = "FreedomPassword-chrome.sock"

    /// The socket lives in the user's private temporary folder (`confstr(_CS_DARWIN_USER_TEMP_DIR)`, mode 0700):
    /// short enough for a Unix socket path, and the same for the app and the helper.
    public static var socketPath: String {
        var buffer = [CChar](repeating: 0, count: 1024)
        let length = confstr(_CS_DARWIN_USER_TEMP_DIR, &buffer, buffer.count)
        let bytes = buffer.prefix { $0 != 0 }.map { UInt8(bitPattern: $0) }
        let folder = length > 0 ? String(decoding: bytes, as: UTF8.self) : NSTemporaryDirectory()
        return (folder as NSString).appendingPathComponent(socketName)
    }

    /// Code requirement the app checks on whoever connects to the socket: our helper, signed by our team.
    public static let helperRequirement =
        "identifier \"com.samuelrodrigues.FreedomPassword.Bridge\" and anchor apple generic and certificate leaf[subject.OU] = \"UD9LSJAYDC\""

    /// The helper must have been started by one of these browsers (code signed by Google, Brave, Microsoft or The
    /// Browser Company). Any other program running the helper is refused, so it cannot be used to ask for passwords.
    public static let browserRequirement = "anchor apple generic and (certificate leaf[subject.OU] = \"EQHXZ8M8AV\" "
        + "or certificate leaf[subject.OU] = \"KL8N8XSYF4\" or certificate leaf[subject.OU] = \"UBF8T346G9\" "
        + "or certificate leaf[subject.OU] = \"S6N382Y83G\")"

    /// Error the helper sends when the app does not answer (the extension shows "app not found").
    public static let appUnavailable = "app-unavailable"
    /// Chrome refuses bigger messages from the host; requests from the extension are much smaller.
    public static let maximumMessageSize = 1024 * 1024

    public struct Request: Codable, Sendable, Equatable {
        public enum Kind: String, Codable, Sendable {
            case status, unlock, lock, logins, item, fill, copy, copyText, code, checkSave, save, generate, openApp
        }
        public enum Field: String, Codable, Sendable {
            case username, password, code
        }

        public var id: Int
        public var type: Kind
        /// The tab's address, set by the extension's service worker from Chrome (never by the page).
        public var url: String?
        public var query: String?
        public var itemID: String?
        public var field: Field?
        public var username: String?
        public var password: String?

        public init(id: Int, type: Kind, url: String? = nil, query: String? = nil, itemID: String? = nil,
                    field: Field? = nil, username: String? = nil, password: String? = nil) {
            self.id = id
            self.type = type
            self.url = url
            self.query = query
            self.itemID = itemID
            self.field = field
            self.username = username
            self.password = password
        }
    }

    public struct Summary: Codable, Sendable, Equatable {
        public var id: String
        public var title: String
        public var username: String
        public var hasPassword: Bool
        public var hasCode: Bool
        public var sensitive: Bool

        public init(id: String, title: String, username: String, hasPassword: Bool, hasCode: Bool, sensitive: Bool) {
            self.id = id
            self.title = title
            self.username = username
            self.hasPassword = hasPassword
            self.hasCode = hasCode
            self.sensitive = sensitive
        }
    }

    public struct Credentials: Codable, Sendable, Equatable {
        public var username: String
        public var password: String

        public init(username: String, password: String) {
            self.username = username
            self.password = password
        }
    }

    public struct Code: Codable, Sendable, Equatable {
        public var code: String
        public var remaining: Int
        public var period: Int

        public init(code: String, remaining: Int, period: Int) {
            self.code = code
            self.remaining = remaining
            self.period = period
        }
    }

    public struct Response: Codable, Sendable, Equatable {
        public enum State: String, Codable, Sendable {
            case locked, unlocked, noVault
        }
        public enum SaveOutcome: String, Codable, Sendable {
            case saved, updated, unchanged
        }

        public var id: Int
        public var ok: Bool
        /// Shown to the user as is (pt-BR).
        public var error: String?
        public var state: State?
        public var touchID: Bool?
        public var site: String?
        public var suggestions: [Summary]?
        public var others: [Summary]?
        public var item: Summary?
        public var sites: [String]?
        public var credentials: Credentials?
        public var code: Code?
        public var generated: String?
        public var saveOutcome: SaveOutcome?
        /// For "save": an item with this username already exists for the site and has another password.
        public var existingItemID: String?

        public init(id: Int, ok: Bool = true, error: String? = nil) {
            self.id = id
            self.ok = ok
            self.error = error
        }

        public static func failure(_ id: Int, _ message: String) -> Response {
            Response(id: id, ok: false, error: message)
        }
    }
}

/// Chrome's native-messaging frames: a 32-bit length in the machine's byte order (little-endian on Macs), then that
/// many bytes of UTF-8 JSON.
public enum NativeMessageFrame {
    public enum FrameError: Error, Equatable {
        case tooLarge(Int)
        case truncated
    }

    public static func encode(_ payload: Data) throws -> Data {
        guard payload.count <= BrowserBridge.maximumMessageSize else { throw FrameError.tooLarge(payload.count) }
        var length = UInt32(payload.count).littleEndian
        var data = Data(bytes: &length, count: 4)
        data.append(payload)
        return data
    }

    /// Reads one frame from the start of `buffer`: the payload and how many bytes it used, or nil if incomplete.
    public static func decode(_ buffer: Data) throws -> (payload: Data, consumed: Int)? {
        guard buffer.count >= 4 else { return nil }
        let start = buffer.startIndex
        let length = Int(UInt32(buffer[start]) | UInt32(buffer[start + 1]) << 8
                         | UInt32(buffer[start + 2]) << 16 | UInt32(buffer[start + 3]) << 24)
        guard length <= BrowserBridge.maximumMessageSize else { throw FrameError.tooLarge(length) }
        guard buffer.count >= 4 + length else { return nil }
        return (Data(buffer[(start + 4)..<(start + 4 + length)]), 4 + length)
    }
}
