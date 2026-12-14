import CryptoKit
import Foundation
import FreedomCore
@testable import FreedomPassword

/// Low iteration count so tests stay fast; one FreedomCore test covers the real default.
let testIterations = 1_000

/// A fresh, empty vault folder per test.
func makeTemporaryLocation() -> VaultLocation {
    VaultLocation(directory: FileManager.default.temporaryDirectory
        .appending(path: "FreedomPasswordTests-\(UUID().uuidString)", directoryHint: .isDirectory))
}

final class InMemorySecretKeyStore: SecretKeyStoring, @unchecked Sendable {
    private let lock = NSLock()
    private var keys: [UUID: SecretKey] = [:]

    func contains(vaultID: UUID) -> Bool { lock.withLock { keys[vaultID] != nil } }
    func load(vaultID: UUID) throws -> SecretKey? { lock.withLock { keys[vaultID] } }
    func save(_ key: SecretKey, vaultID: UUID) throws { lock.withLock { keys[vaultID] = key } }
    func delete(vaultID: UUID) throws { lock.withLock { keys[vaultID] = nil } }
}

/// Touch ID stand-in: keeps the unlock key in memory and "authenticates" instantly.
final class FakeBiometrics: BiometricUnlocking, @unchecked Sendable {
    private let lock = NSLock()
    private var stored: (UUID, Data)?
    var isAvailable: Bool { true }

    func isEnabled(vaultID: UUID) -> Bool { lock.withLock { stored?.0 == vaultID } }

    func enable(unlockKey: SymmetricKey, vaultID: UUID) throws {
        lock.withLock { stored = (vaultID, unlockKey.withUnsafeBytes { Data($0) }) }
    }

    func unlockKey(vaultID: UUID, reason: String) async throws -> SymmetricKey {
        guard let (id, data) = lock.withLock({ stored }), id == vaultID else { throw BiometricError.notEnabled }
        return SymmetricKey(data: data)
    }

    func disable() { lock.withLock { stored = nil } }
}

@MainActor
func makeSession(
    location: VaultLocation = makeTemporaryLocation(),
    secretKeys: InMemorySecretKeyStore = InMemorySecretKeyStore(),
    biometrics: FakeBiometrics = FakeBiometrics()
) -> VaultSession {
    let defaults = UserDefaults(suiteName: "FreedomPasswordTests-\(UUID().uuidString)")!
    return VaultSession(
        storage: VaultStorage(location: location), secretKeys: secretKeys, biometrics: biometrics,
        iterations: testIterations, defaults: defaults)
}

extension VaultItem {
    static func login(_ title: String, username: String = "", password: String = "", urls: [String] = []) -> VaultItem {
        VaultItem(content: .login(LoginItem(title: title, username: username, password: password, urls: urls)))
    }
}
