import Foundation

/// Clear-text header of a vault: what is needed to re-derive the unlock key and unwrap the vault key.
/// Holds no secrets.
public struct VaultHeader: Codable, Sendable, Equatable {
    public static let currentFormatVersion = 1
    /// AES-GCM combined form of a 256-bit key: 12-byte nonce + 32 bytes + 16-byte tag.
    static let wrappedKeyByteCount = 12 + 32 + 16

    public var formatVersion: Int
    public var vaultID: UUID
    public var createdAt: Date
    public var kdf: KDFParameters
    /// The random vault key, sealed with the unlock key (AES-256-GCM).
    public var wrappedVaultKey: Data

    /// JSON form, for storing the header outside the vault file (the iCloud record).
    public func encoded() throws -> Data {
        try JSONCoding.encoder().encode(self)
    }

    public static func decode(from data: Data) throws -> VaultHeader {
        let header: VaultHeader
        do {
            header = try JSONCoding.decoder().decode(VaultHeader.self, from: data)
        } catch {
            throw FreedomCoreError.unsupportedFormat
        }
        try header.validate()
        return header
    }

    public func validate() throws {
        guard formatVersion == Self.currentFormatVersion else {
            throw FreedomCoreError.unsupportedFormatVersion(formatVersion)
        }
        try kdf.validate()
        guard wrappedVaultKey.count == Self.wrappedKeyByteCount else { throw FreedomCoreError.wrongPasswordOrSecretKey }
    }
}

/// One encrypted record per item, so sync can resolve conflicts item by item.
/// Only `id`, `version` and `modifiedAt` are in clear text.
public struct EncryptedItem: Codable, Sendable, Equatable, Identifiable {
    public var id: UUID
    public var version: Int
    public var modifiedAt: Date
    /// AES-256-GCM combined form (nonce + ciphertext + tag) of the JSON-encoded `VaultItem`.
    public var ciphertext: Data

    public init(id: UUID, version: Int, modifiedAt: Date, ciphertext: Data) {
        self.id = id
        self.version = version
        self.modifiedAt = modifiedAt
        self.ciphertext = ciphertext
    }
}

/// On-disk `cofre.fpvault`: JSON with the header and the encrypted records.
public struct VaultFile: Codable, Sendable, Equatable {
    public static let fileExtension = "fpvault"
    static let formatIdentifier = "com.samuelrodrigues.FreedomPassword.vault"

    public var format: String
    public var header: VaultHeader
    public var items: [EncryptedItem]

    public init(header: VaultHeader, items: [EncryptedItem] = []) {
        self.format = Self.formatIdentifier
        self.header = header
        self.items = items
    }

    public func encoded() throws -> Data {
        try JSONCoding.encoder().encode(self)
    }

    public static func decode(from data: Data) throws -> VaultFile {
        let file: VaultFile
        do {
            file = try JSONCoding.decoder().decode(VaultFile.self, from: data)
        } catch {
            throw FreedomCoreError.unsupportedFormat
        }
        guard file.format == formatIdentifier else { throw FreedomCoreError.unsupportedFormat }
        try file.header.validate()
        return file
    }
}

enum JSONCoding {
    static func encoder() -> JSONEncoder {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        return encoder
    }

    static func decoder() -> JSONDecoder {
        JSONDecoder()
    }
}
