import CryptoKit
import Foundation

/// 128 random bits generated on first use. It never leaves the user's devices (Keychain) and the
/// printed Emergency Kit, so a stolen vault file alone cannot be brute-forced through the master password.
///
/// Text form: `F1-XXXXXXX-XXXXXXX-XXXXXXX-XXXXXXX`, Crockford base32: 26 characters of key
/// followed by 2 characters (10 bits) of checksum that catch typos.
public struct SecretKey: Sendable, Equatable, CustomStringConvertible {
    public static let byteCount = 16

    static let prefix = "F1"
    static let alphabet = Array("0123456789ABCDEFGHJKMNPQRSTVWXYZ")
    static let keyCharacterCount = 26
    static let checksumCharacterCount = 2
    static let groupSize = 7

    public let bytes: Data

    public init(bytes: Data) throws {
        guard bytes.count == Self.byteCount else { throw FreedomCoreError.invalidSecretKey }
        self.bytes = Data(bytes)
    }

    public static func generate() throws -> SecretKey {
        try SecretKey(bytes: SecureRandom.bytes(byteCount))
    }

    /// Parses the text form. Case, spaces and hyphens are ignored; O is read as 0 and I/L as 1.
    public init(string: String) throws {
        let cleaned = string.uppercased().compactMap { character -> Character? in
            switch character {
            case "-", " ", "\t", "\n": nil
            case "O": "0"
            case "I", "L": "1"
            default: character
            }
        }
        let body = cleaned.dropFirst(Self.prefix.count)
        guard String(cleaned.prefix(Self.prefix.count)) == Self.prefix,
              body.count == Self.keyCharacterCount + Self.checksumCharacterCount
        else { throw FreedomCoreError.invalidSecretKey }

        let keyCharacters = Array(body.prefix(Self.keyCharacterCount))
        let checksumCharacters = Array(body.suffix(Self.checksumCharacterCount))
        guard let decoded = Self.base32Decode(keyCharacters, byteCount: Self.byteCount),
              checksumCharacters == Self.checksum(of: decoded)
        else { throw FreedomCoreError.invalidSecretKey }
        self.bytes = decoded
    }

    /// Text form for display and the Emergency Kit.
    public var formatted: String {
        let body = Self.base32Encode(bytes) + Self.checksum(of: bytes)
        let groups = stride(from: 0, to: body.count, by: Self.groupSize).map {
            String(body[$0..<min($0 + Self.groupSize, body.count)])
        }
        return ([Self.prefix] + groups).joined(separator: "-")
    }

    /// Never prints the key, so it cannot leak through logs or string interpolation.
    public var description: String { "SecretKey(<redacted>)" }

    // MARK: - Encoding

    static func checksum(of bytes: Data) -> [Character] {
        let digest = Array(SHA256.hash(data: Data(prefix.utf8) + bytes))
        let value = (Int(digest[0]) << 2) | (Int(digest[1]) >> 6)
        return [alphabet[(value >> 5) & 31], alphabet[value & 31]]
    }

    static func base32Encode(_ bytes: Data) -> [Character] {
        var output: [Character] = []
        var buffer = 0
        var bitCount = 0
        for byte in bytes {
            buffer = (buffer << 8) | Int(byte)
            bitCount += 8
            while bitCount >= 5 {
                bitCount -= 5
                output.append(alphabet[(buffer >> bitCount) & 31])
            }
            buffer &= (1 << bitCount) - 1
        }
        if bitCount > 0 {
            output.append(alphabet[(buffer << (5 - bitCount)) & 31])
        }
        return output
    }

    static func base32Decode(_ characters: [Character], byteCount: Int) -> Data? {
        var output = Data()
        var buffer = 0
        var bitCount = 0
        for character in characters {
            guard let value = alphabet.firstIndex(of: character) else { return nil }
            buffer = (buffer << 5) | value
            bitCount += 5
            if bitCount >= 8 {
                bitCount -= 8
                output.append(UInt8((buffer >> bitCount) & 0xFF))
            }
            buffer &= (1 << bitCount) - 1
        }
        // Padding bits must be zero, so every key has exactly one valid spelling.
        guard output.count == byteCount, buffer == 0 else { return nil }
        return output
    }
}
