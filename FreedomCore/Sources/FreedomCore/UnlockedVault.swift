import CryptoKit
import Foundation

/// A vault whose key is in memory. Creating, unlocking, re-keying and per-item encryption go through here.
/// Drop the value to lock: `SymmetricKey` zeroes its storage when released.
public struct UnlockedVault: Sendable {
    public let header: VaultHeader
    private let vaultKey: SymmetricKey

    private init(header: VaultHeader, vaultKey: SymmetricKey) {
        self.header = header
        self.vaultKey = vaultKey
    }

    public var vaultID: UUID { header.vaultID }

    // MARK: - Create and unlock

    /// Creates a new vault with a random 256-bit vault key wrapped by the unlock key.
    public static func create(
        password: String,
        secretKey: SecretKey,
        iterations: Int = KDFParameters.defaultIterations,
        vaultID: UUID = UUID(),
        createdAt: Date = .now
    ) throws -> UnlockedVault {
        let vaultKey = SymmetricKey(size: .bits256)
        let header = try makeHeader(
            vaultKey: vaultKey, password: password, secretKey: secretKey,
            iterations: iterations, vaultID: vaultID, createdAt: createdAt)
        return UnlockedVault(header: header, vaultKey: vaultKey)
    }

    public static func unlock(header: VaultHeader, password: String, secretKey: SecretKey) throws -> UnlockedVault {
        try header.validate()
        let unlockKey = try KeyDerivation.unlockKey(
            password: password, secretKey: secretKey, parameters: header.kdf, vaultID: header.vaultID)
        return try unlock(header: header, unlockKey: unlockKey)
    }

    /// Unlocks with an already derived unlock key (the one kept behind Touch ID / Face ID).
    public static func unlock(header: VaultHeader, unlockKey: SymmetricKey) throws -> UnlockedVault {
        try header.validate()
        var raw: Data
        do {
            let box = try AES.GCM.SealedBox(combined: header.wrappedVaultKey)
            raw = try AES.GCM.open(box, using: unlockKey, authenticating: vaultKeyAAD(header.vaultID))
        } catch {
            throw FreedomCoreError.wrongPasswordOrSecretKey
        }
        defer { raw.wipe() }
        guard raw.count == SymmetricKeySize.bits256.bitCount / 8 else { throw FreedomCoreError.wrongPasswordOrSecretKey }
        return UnlockedVault(header: header, vaultKey: SymmetricKey(data: raw))
    }

    /// New header for a new master password and/or Secret Key. The vault key, and so every item,
    /// stays the same: nothing needs to be re-encrypted.
    public func rewrapped(
        password: String,
        secretKey: SecretKey,
        iterations: Int = KDFParameters.defaultIterations
    ) throws -> UnlockedVault {
        let header = try Self.makeHeader(
            vaultKey: vaultKey, password: password, secretKey: secretKey,
            iterations: iterations, vaultID: header.vaultID, createdAt: header.createdAt)
        return UnlockedVault(header: header, vaultKey: vaultKey)
    }

    // MARK: - Items

    public func seal(_ item: VaultItem, version: Int = 1) throws -> EncryptedItem {
        var plaintext = try JSONCoding.encoder().encode(item)
        defer { plaintext.wipe() }
        let box = try AES.GCM.seal(plaintext, using: vaultKey, authenticating: itemAAD(item.id))
        guard let combined = box.combined else { throw FreedomCoreError.corruptedItem }
        return EncryptedItem(id: item.id, version: version, modifiedAt: item.modifiedAt, ciphertext: combined)
    }

    public func open(_ encrypted: EncryptedItem) throws -> VaultItem {
        var plaintext: Data
        do {
            let box = try AES.GCM.SealedBox(combined: encrypted.ciphertext)
            plaintext = try AES.GCM.open(box, using: vaultKey, authenticating: itemAAD(encrypted.id))
        } catch {
            throw FreedomCoreError.corruptedItem
        }
        defer { plaintext.wipe() }
        guard let item = try? JSONCoding.decoder().decode(VaultItem.self, from: plaintext),
              item.id == encrypted.id
        else { throw FreedomCoreError.corruptedItem }
        return item
    }

    // MARK: - Internals

    private static func makeHeader(
        vaultKey: SymmetricKey,
        password: String,
        secretKey: SecretKey,
        iterations: Int,
        vaultID: UUID,
        createdAt: Date
    ) throws -> VaultHeader {
        let kdf = try KDFParameters.generate(iterations: iterations)
        let unlockKey = try KeyDerivation.unlockKey(
            password: password, secretKey: secretKey, parameters: kdf, vaultID: vaultID)
        var rawKey = vaultKey.withUnsafeBytes { Data($0) }
        defer { rawKey.wipe() }
        let box = try AES.GCM.seal(rawKey, using: unlockKey, authenticating: vaultKeyAAD(vaultID))
        guard let wrapped = box.combined else { throw FreedomCoreError.keyDerivationFailed }
        return VaultHeader(
            formatVersion: VaultHeader.currentFormatVersion, vaultID: vaultID, createdAt: createdAt,
            kdf: kdf, wrappedVaultKey: wrapped)
    }

    /// Binds the wrapped key to its vault, so a header cannot be moved to another vault.
    private static func vaultKeyAAD(_ vaultID: UUID) -> Data {
        Data("FreedomPassword/v1/vault-key/".utf8) + vaultID.bytes
    }

    /// Binds each ciphertext to its vault and item ID, so records cannot be swapped or replayed elsewhere.
    private func itemAAD(_ itemID: UUID) -> Data {
        Data("FreedomPassword/v1/item/".utf8) + header.vaultID.bytes + itemID.bytes
    }
}
