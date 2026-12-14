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

/// One generic-password item per vault. iPhone: the data protection keychain, in the group shared with the AutoFill
/// extension. Mac: the same (0.5+), so the sandboxed extension can read it; the login-keychain item written by
/// 0.4 stays where it was and is copied over the first time it is read.
nonisolated struct KeychainSecretKeyStore: SecretKeyStoring {
    static let service = "com.samuelrodrigues.FreedomPassword.secret-key"

    private func query(_ vaultID: UUID, legacy: Bool = false) -> [String: Any] {
        var query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: Self.service,
            kSecAttrAccount as String: vaultID.uuidString,
        ]
        #if os(macOS)
        if !legacy { query[kSecUseDataProtectionKeychain as String] = true }
        #endif
        return query
    }

    func contains(vaultID: UUID) -> Bool {
        if exists(query(vaultID)) { return true }
        #if os(macOS)
        return exists(query(vaultID, legacy: true))
        #else
        return false
        #endif
    }

    func load(vaultID: UUID) throws -> SecretKey? {
        if let key = try read(query(vaultID)) { return key }
        #if os(macOS)
        guard let key = try read(query(vaultID, legacy: true)) else { return nil }
        // Copy to the shared keychain for AutoFill; if this build cannot (no entitlement), the old item still works.
        try? add(key, to: query(vaultID))
        return key
        #else
        return nil
        #endif
    }

    func save(_ key: SecretKey, vaultID: UUID) throws {
        try delete(vaultID: vaultID)
        do {
            try add(key, to: query(vaultID))
        } catch SecretKeyStoreError.keychain(errSecMissingEntitlement) {
            #if os(macOS)
            // Builds without a provisioning profile (tests) only have the login keychain.
            try add(key, to: query(vaultID, legacy: true))
            #else
            throw SecretKeyStoreError.keychain(errSecMissingEntitlement)
            #endif
        }
    }

    func delete(vaultID: UUID) throws {
        var queries = [query(vaultID)]
        #if os(macOS)
        queries.append(query(vaultID, legacy: true))
        #endif
        for query in queries {
            let status = SecItemDelete(query as CFDictionary)
            guard status == errSecSuccess || status == errSecItemNotFound || status == errSecMissingEntitlement else {
                throw SecretKeyStoreError.keychain(status)
            }
        }
    }

    // MARK: - Internals

    private func exists(_ query: [String: Any]) -> Bool {
        var request = query
        request[kSecReturnAttributes as String] = true
        request[kSecMatchLimit as String] = kSecMatchLimitOne
        return SecItemCopyMatching(request as CFDictionary, nil) == errSecSuccess
    }

    private func read(_ query: [String: Any]) throws -> SecretKey? {
        var request = query
        request[kSecReturnData as String] = true
        request[kSecMatchLimit as String] = kSecMatchLimitOne
        var result: CFTypeRef?
        let status = SecItemCopyMatching(request as CFDictionary, &result)
        switch status {
        case errSecSuccess:
            guard let data = result as? Data else { return nil }
            return try SecretKey(bytes: data)
        case errSecItemNotFound, errSecMissingEntitlement:
            return nil
        default:
            throw SecretKeyStoreError.keychain(status)
        }
    }

    private func add(_ key: SecretKey, to query: [String: Any]) throws {
        var item = query
        item[kSecValueData as String] = key.bytes
        item[kSecAttrLabel as String] = "Freedom Password — Chave Secreta"
        item[kSecAttrDescription as String] = "Chave Secreta do cofre"
        item[kSecAttrAccessible as String] = kSecAttrAccessibleWhenUnlockedThisDeviceOnly
        let status = SecItemAdd(item as CFDictionary, nil)
        if status == errSecDuplicateItem { return }
        guard status == errSecSuccess else { throw SecretKeyStoreError.keychain(status) }
    }
}
