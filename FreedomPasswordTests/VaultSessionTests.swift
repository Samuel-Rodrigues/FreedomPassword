import CryptoKit
import Foundation
import FreedomCore
import Testing
@testable import FreedomPassword

@MainActor
@Suite("Vault session")
struct VaultSessionTests {
    static let password = "cavalo correto bateria grampo"

    @Test func freshInstallNeedsSetup() async {
        let session = makeSession()
        await session.load()
        #expect(session.phase == .needsSetup)
    }

    @Test func setupCreatesFileAndStoresSecretKey() async throws {
        let location = makeTemporaryLocation()
        let keys = InMemorySecretKeyStore()
        let session = makeSession(location: location, secretKeys: keys)
        await session.load()
        let secretKey = try await session.createVault(password: Self.password)
        #expect(session.phase == .needsSetup) // until the wizard finishes
        #expect(FileManager.default.fileExists(atPath: location.vaultURL.path))
        #expect(try keys.load(vaultID: #require(session.vaultID)) == secretKey)
        session.finishSetup()
        #expect(session.phase == .unlocked)
        #expect(session.items.isEmpty)
    }

    @Test func itemsSurviveLockAndUnlock() async throws {
        let location = makeTemporaryLocation()
        let keys = InMemorySecretKeyStore()
        let session = makeSession(location: location, secretKeys: keys)
        await session.load()
        _ = try await session.createVault(password: Self.password)
        session.finishSetup()

        let item = VaultItem.login("Banco", username: "samuel", password: "s3nha!", urls: ["https://banco.example"])
        try session.save(item)
        session.lock()
        #expect(session.phase == .locked)
        #expect(session.items.isEmpty)

        // A new session reading the same folder, like the next launch.
        let reopened = makeSession(location: location, secretKeys: keys)
        await reopened.load()
        #expect(reopened.phase == .locked)
        #expect(!reopened.secretKeyMissing)
        try await reopened.unlock(password: Self.password)
        #expect(reopened.items.map(\.id) == [item.id])
        #expect(reopened.items.first?.content == item.content)
    }

    @Test func fileHoldsNoPlaintext() async throws {
        let location = makeTemporaryLocation()
        let session = makeSession(location: location)
        await session.load()
        _ = try await session.createVault(password: Self.password)
        session.finishSetup()
        try session.save(.login("Correio Secreto", username: "usuario-unico", password: "senha-unica-123"))
        let text = try String(contentsOf: location.vaultURL, encoding: .utf8)
        for secret in ["Correio Secreto", "usuario-unico", "senha-unica-123", Self.password] {
            #expect(!text.contains(secret))
        }
    }

    @Test func wrongPasswordIsReported() async throws {
        let session = makeSession()
        await session.load()
        _ = try await session.createVault(password: Self.password)
        session.finishSetup()
        session.lock()
        await #expect(throws: VaultSession.SessionError.wrongPassword) {
            try await session.unlock(password: "outra senha qualquer")
        }
        #expect(session.phase == .locked)
    }

    @Test func missingSecretKeyCanBeTypedFromTheKit() async throws {
        let location = makeTemporaryLocation()
        let keys = InMemorySecretKeyStore()
        let session = makeSession(location: location, secretKeys: keys)
        await session.load()
        let secretKey = try await session.createVault(password: Self.password)
        session.finishSetup()
        try session.save(.login("Loja"))

        // Same file on a Mac without the key (e.g. restored from a backup).
        let otherMac = makeSession(location: location)
        await otherMac.load()
        #expect(otherMac.secretKeyMissing)
        await #expect(throws: VaultSession.SessionError.secretKeyMissing) {
            try await otherMac.unlock(password: Self.password)
        }
        let wrongKey = try SecretKey.generate()
        await #expect(throws: VaultSession.SessionError.wrongPasswordOrSecretKey) {
            try await otherMac.unlock(password: Self.password, secretKeyText: wrongKey.formatted)
        }
        await #expect(throws: FreedomCoreError.invalidSecretKey) {
            try await otherMac.unlock(password: Self.password, secretKeyText: "F1-nada")
        }
        try await otherMac.unlock(password: Self.password, secretKeyText: secretKey.formatted.lowercased())
        #expect(otherMac.items.map(\.title) == ["Loja"])
        #expect(!otherMac.secretKeyMissing)
        #expect(otherMac.secretKeys.contains(vaultID: try #require(otherMac.vaultID)))
    }

    @Test func editDeleteAndFavorite() async throws {
        let session = makeSession()
        await session.load()
        _ = try await session.createVault(password: Self.password)
        session.finishSetup()

        var item = VaultItem.login("Velho")
        try session.save(item)
        item.content = .login(LoginItem(title: "Novo"))
        try session.save(item)
        #expect(session.items.map(\.title) == ["Novo"])

        try session.toggleFavorite(id: item.id)
        #expect(session.items.first?.isFavorite == true)

        try session.moveToTrash(id: item.id)
        #expect(session.items.isEmpty)
        #expect(session.vaultTrash.map(\.item.id) == [item.id])
    }

    @Test func savingWhileLockedFails() async throws {
        let session = makeSession()
        await session.load()
        _ = try await session.createVault(password: Self.password)
        session.finishSetup()
        session.lock()
        #expect(throws: VaultSession.SessionError.notUnlocked) { try session.save(.login("X")) }
    }

    @Test func changingMasterPasswordKeepsItems() async throws {
        let location = makeTemporaryLocation()
        let keys = InMemorySecretKeyStore()
        let session = makeSession(location: location, secretKeys: keys)
        await session.load()
        _ = try await session.createVault(password: Self.password)
        session.finishSetup()
        try session.save(.login("Banco"))

        await #expect(throws: VaultSession.SessionError.wrongPassword) {
            try await session.changeMasterPassword(current: "errada", new: "nova senha mestra bem longa")
        }
        try await session.changeMasterPassword(current: Self.password, new: "nova senha mestra bem longa")
        try session.save(.login("Correio"))
        session.lock()

        await #expect(throws: VaultSession.SessionError.wrongPassword) { try await session.unlock(password: Self.password) }
        try await session.unlock(password: "nova senha mestra bem longa")
        #expect(Set(session.items.map(\.title)) == ["Banco", "Correio"])
    }

    @Test func touchIDUnlockAndInvalidationAfterPasswordChange() async throws {
        let location = makeTemporaryLocation()
        let keys = InMemorySecretKeyStore()
        let biometrics = FakeBiometrics()
        let session = makeSession(location: location, secretKeys: keys, biometrics: biometrics)
        await session.load()
        _ = try await session.createVault(password: Self.password)
        session.finishSetup()
        try session.save(.login("Banco"))

        try session.setTouchID(enabled: true)
        #expect(session.touchIDEnabled)
        session.lock()
        try await session.unlockWithTouchID()
        #expect(session.items.map(\.title) == ["Banco"])

        // Changing the password re-enrolls Touch ID with the new unlock key.
        try await session.changeMasterPassword(current: Self.password, new: "outra senha mestra comprida")
        session.lock()
        try await session.unlockWithTouchID()
        #expect(session.phase == .unlocked)

        // A stale key (password changed elsewhere) turns Touch ID off.
        try biometrics.enable(unlockKey: .init(size: .bits256), vaultID: try #require(session.vaultID))
        session.lock()
        await #expect(throws: BiometricError.invalidated) { try await session.unlockWithTouchID() }
        #expect(!session.touchIDEnabled)
    }

    @Test func unlockCanEnableTouchID() async throws {
        let session = makeSession()
        await session.load()
        _ = try await session.createVault(password: Self.password)
        session.finishSetup()
        session.lock()
        try await session.unlock(password: Self.password, enableTouchID: true)
        #expect(session.touchIDEnabled)
    }

    @Test func corruptFileIsReportedNotOverwritten() async throws {
        let location = makeTemporaryLocation()
        try FileManager.default.createDirectory(at: location.directory, withIntermediateDirectories: true)
        try Data("isto não é um cofre".utf8).write(to: location.vaultURL)
        let session = makeSession(location: location)
        await session.load()
        guard case .failed = session.phase else {
            Issue.record("expected .failed, got \(session.phase)")
            return
        }
        #expect(try String(contentsOf: location.vaultURL, encoding: .utf8) == "isto não é um cofre")
    }
}
