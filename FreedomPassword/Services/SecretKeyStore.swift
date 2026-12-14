import Foundation
import FreedomCore
import Security

/// Keeps the Secret Key of each vault on this Mac. It never goes to the vault file, backups or iCloud.
nonisolated protocol SecretKeyStoring: Sendable {
    /// Whether a key is stored, without reading it (so no Keychain prompt).
    func contains(vaultID: UUID) -> Bool
    func load(vaultID: UUID) throws -> SecretKey?
    func save(_ key: SecretKey, vaultID: UUID) throws
    func delete(vaultID: UUID) throws
}

nonisolated enum SecretKeyStoreError: LocalizedError, Equatable {
    case keychain(OSStatus)

    var errorDescription: String? {
        switch self {
        case .keychain(let status):
            let detail = SecCopyErrorMessageString(status, nil) as String? ?? "erro \(status)"
            return "Não foi possível usar as Chaves do macOS (\(detail))."
        }
    }
}

/// The login keychain, one generic-password item per vault.
nonisolated struct KeychainSecretKeyStore: SecretKeyStoring {
    static let service = "com.samuelrodrigues.FreedomPassword.secret-key"

    private func query(_ vaultID: UUID) -> [String: Any] {
        [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: Self.service,
            kSecAttrAccount as String: vaultID.uuidString,
        ]
    }

    func contains(vaultID: UUID) -> Bool {
        var request = query(vaultID)
        request[kSecReturnAttributes as String] = true
        request[kSecMatchLimit as String] = kSecMatchLimitOne
        return SecItemCopyMatching(request as CFDictionary, nil) == errSecSuccess
    }

    func load(vaultID: UUID) throws -> SecretKey? {
        var request = query(vaultID)
        request[kSecReturnData as String] = true
        request[kSecMatchLimit as String] = kSecMatchLimitOne
        var result: CFTypeRef?
        let status = SecItemCopyMatching(request as CFDictionary, &result)
        switch status {
        case errSecSuccess:
            guard let data = result as? Data else { return nil }
            return try SecretKey(bytes: data)
        case errSecItemNotFound:
            return nil
        default:
            throw SecretKeyStoreError.keychain(status)
        }
    }

    func save(_ key: SecretKey, vaultID: UUID) throws {
        try delete(vaultID: vaultID)
        var item = query(vaultID)
        item[kSecValueData as String] = key.bytes
        item[kSecAttrLabel as String] = "Freedom Password — Chave Secreta"
        item[kSecAttrDescription as String] = "Chave Secreta do cofre"
        item[kSecAttrAccessible as String] = kSecAttrAccessibleWhenUnlockedThisDeviceOnly
        let status = SecItemAdd(item as CFDictionary, nil)
        guard status == errSecSuccess else { throw SecretKeyStoreError.keychain(status) }
    }

    func delete(vaultID: UUID) throws {
        let status = SecItemDelete(query(vaultID) as CFDictionary)
        guard status == errSecSuccess || status == errSecItemNotFound else { throw SecretKeyStoreError.keychain(status) }
    }
}
