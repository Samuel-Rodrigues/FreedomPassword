import CryptoKit
import Foundation

/// Time-based one-time passwords (RFC 6238, built on HOTP from RFC 4226), as used by 2FA apps.
public struct TOTP: Sendable, Equatable {
    public enum Algorithm: String, Sendable, CaseIterable {
        case sha1 = "SHA1"
        case sha256 = "SHA256"
        case sha512 = "SHA512"
    }

    public let secret: Data
    public var algorithm: Algorithm
    public var digits: Int
    public var period: Int
    /// From the otpauth URI, when there is one ("Google", "samuel@example.com").
    public var issuer: String?
    public var account: String?

    public init(secret: Data, algorithm: Algorithm = .sha1, digits: Int = 6, period: Int = 30,
                issuer: String? = nil, account: String? = nil) throws {
        guard !secret.isEmpty else { throw FreedomCoreError.invalidOneTimePassword }
        guard (6...8).contains(digits), (1...300).contains(period) else { throw FreedomCoreError.invalidOneTimePassword }
        self.secret = secret
        self.algorithm = algorithm
        self.digits = digits
        self.period = period
        self.issuer = issuer
        self.account = account
    }

    /// Parses what users paste: an `otpauth://totp/...` link or a base32 key (spaces, hyphens and case ignored).
    public init(parsing text: String) throws {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.lowercased().hasPrefix("otpauth://") {
            try self.init(uri: trimmed)
        } else {
            try self.init(secret: try Base32.decode(trimmed))
        }
    }

    private init(uri: String) throws {
        guard let components = URLComponents(string: uri),
              components.scheme?.lowercased() == "otpauth",
              components.host?.lowercased() == "totp"
        else { throw FreedomCoreError.invalidOneTimePassword }
        var query: [String: String] = [:]
        for item in components.queryItems ?? [] {
            query[item.name.lowercased()] = item.value
        }
        guard let secretText = query["secret"] else { throw FreedomCoreError.invalidOneTimePassword }

        let algorithm: Algorithm
        if let name = query["algorithm"] {
            guard let parsed = Algorithm(rawValue: name.uppercased()) else { throw FreedomCoreError.invalidOneTimePassword }
            algorithm = parsed
        } else {
            algorithm = .sha1
        }
        let digits = try query["digits"].map { try Self.integer($0) } ?? 6
        let period = try query["period"].map { try Self.integer($0) } ?? 30

        // Label: "Issuer:account" or "account" (percent-decoded by URLComponents).
        let label = String(components.path.drop(while: { $0 == "/" }))
        var issuer = query["issuer"]
        var account: String? = label.isEmpty ? nil : label
        if let colon = label.firstIndex(of: ":") {
            if issuer == nil { issuer = String(label[..<colon]) }
            account = String(label[label.index(after: colon)...]).trimmingCharacters(in: .whitespaces)
        }
        try self.init(secret: try Base32.decode(secretText), algorithm: algorithm, digits: digits, period: period,
                      issuer: issuer, account: account)
    }

    private static func integer(_ text: String) throws -> Int {
        guard let value = Int(text) else { throw FreedomCoreError.invalidOneTimePassword }
        return value
    }

    /// The code valid at `date`, zero-padded to `digits`.
    public func code(at date: Date) -> String {
        let counter = UInt64(max(0, floor(date.timeIntervalSince1970 / Double(period))))
        return Self.hotp(secret: secret, counter: counter, digits: digits, algorithm: algorithm)
    }

    /// Seconds until the code shown at `date` expires (1...period).
    public func secondsRemaining(at date: Date) -> Int {
        let elapsed = Int(floor(date.timeIntervalSince1970)) % period
        return period - elapsed
    }

    /// RFC 4226 §5.3: HMAC of the big-endian counter, dynamic truncation, modulo 10^digits.
    static func hotp(secret: Data, counter: UInt64, digits: Int, algorithm: Algorithm) -> String {
        var bigEndian = counter.bigEndian
        let message = Data(bytes: &bigEndian, count: MemoryLayout<UInt64>.size)
        let key = SymmetricKey(data: secret)
        let mac: [UInt8] = switch algorithm {
        case .sha1: Array(HMAC<Insecure.SHA1>.authenticationCode(for: message, using: key))
        case .sha256: Array(HMAC<SHA256>.authenticationCode(for: message, using: key))
        case .sha512: Array(HMAC<SHA512>.authenticationCode(for: message, using: key))
        }
        let offset = Int(mac[mac.count - 1] & 0x0F)
        let binary = (UInt32(mac[offset] & 0x7F) << 24)
            | (UInt32(mac[offset + 1]) << 16)
            | (UInt32(mac[offset + 2]) << 8)
            | UInt32(mac[offset + 3])
        var modulus: UInt32 = 1
        for _ in 0..<digits { modulus *= 10 }
        let value = binary % modulus
        let text = String(value)
        return String(repeating: "0", count: max(0, digits - text.count)) + text
    }
}

/// RFC 4648 base32 (the alphabet 2FA keys use), decoding only.
public enum Base32 {
    static let alphabet = Array("ABCDEFGHIJKLMNOPQRSTUVWXYZ234567")

    public static func decode(_ text: String) throws -> Data {
        let cleaned = text.uppercased().filter { !$0.isWhitespace && $0 != "-" && $0 != "=" }
        guard !cleaned.isEmpty else { throw FreedomCoreError.invalidOneTimePassword }
        var lookup: [Character: UInt32] = [:]
        for (index, character) in alphabet.enumerated() { lookup[character] = UInt32(index) }

        var bytes: [UInt8] = []
        var buffer: UInt32 = 0
        var bitCount = 0
        for character in cleaned {
            guard let value = lookup[character] else { throw FreedomCoreError.invalidOneTimePassword }
            buffer = (buffer << 5) | value
            bitCount += 5
            if bitCount >= 8 {
                bitCount -= 8
                bytes.append(UInt8((buffer >> UInt32(bitCount)) & 0xFF))
            }
        }
        guard !bytes.isEmpty else { throw FreedomCoreError.invalidOneTimePassword }
        return Data(bytes)
    }
}
