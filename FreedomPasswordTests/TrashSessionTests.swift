import Foundation
import FreedomCore
import Testing
@testable import FreedomPassword

@MainActor
@Suite("Itens apagados")
struct TrashSessionTests {
    static let password = "senha mestra de teste longa"

    private func unlocked() async throws -> VaultSession {
        let session = makeSession()
        await session.load()
        _ = try await session.createVault(password: Self.password)
        session.finishSetup()
        return session
    }

    @Test func trashHidesAndRestoreBringsBack() async throws {
        let session = try await unlocked()
        let item = VaultItem.login("Banco", password: "a-1")
        try session.save(item)
        try session.moveToTrash(id: item.id)
        #expect(session.items.isEmpty)
        #expect(session.trashedItems.count == 1)
        #expect(session.watchtower.weak.isEmpty)

        try session.restore(id: item.id)
        #expect(session.items.map(\.id) == [item.id])
        #expect(session.trashedItems.isEmpty)
    }

    @Test func trashSurvivesLockAndPurgeRemovesOnlyOldItems() async throws {
        let session = try await unlocked()
        let old = VaultItem.login("Velho")
        let recent = VaultItem.login("Recente")
        try session.save(old)
        try session.save(recent)
        try session.moveToTrash(id: old.id, now: .now.addingTimeInterval(-31 * 24 * 3600))
        try session.moveToTrash(id: recent.id)
        session.lock()
        try await session.unlock(password: Self.password)
        #expect(session.trashedItems.count == 2)

        try session.purgeExpiredTrash()
        #expect(session.trashedItems.map(\.id) == [recent.id])
        #expect(!session.encryptedItemIDs.contains(old.id))

        try session.emptyTrash()
        #expect(session.trashedItems.isEmpty)
        #expect(session.encryptedItemIDs.isEmpty)
    }

    @Test func deletionFromICloudGoesToTheTrashFirst() async throws {
        let session = try await unlocked()
        var changes: [VaultSession.LocalChange] = []
        session.onLocalChange = { changes.append($0) }
        let item = VaultItem.login("Banco")
        try session.save(item)

        try session.applyRemoteDeletion(id: item.id)
        #expect(session.item(id: item.id)?.isInTrash == true)
        #expect(changes.last == .item(item.id)) // sent back, as a trashed item

        try session.applyRemoteDeletion(id: item.id)
        #expect(session.item(id: item.id) == nil)
        // A copy of the vault with the item was kept before it went for good.
        let copies = session.storage.deletionBackups()
        #expect(copies.count == 1)
        let copy = try VaultFile.decode(from: Data(contentsOf: try #require(copies.first)))
        #expect(copy.items.contains { $0.id == item.id })
    }
}

@MainActor
@Suite("Backups")
struct BackupSessionTests {
    static let password = "senha mestra de teste longa"

    @Test func sameVaultBackupOpensWithoutAskingAndBringsBackDeletedItems() async throws {
        let session = makeSession()
        await session.load()
        _ = try await session.createVault(password: Self.password)
        session.finishSetup()
        let kept = VaultItem.login("Fica")
        let lost = VaultItem.login("Some", password: "x-9")
        try session.save(kept)
        try session.save(lost)
        let backup = try VaultFile.decode(from: session.backupData())

        try session.moveToTrash(id: lost.id)
        try session.emptyTrash()
        // The master password changes after the backup: the vault key stays, so the backup still opens.
        try await session.changeMasterPassword(current: Self.password, new: "outra senha mestra bem comprida")

        let items = try await session.items(inBackup: backup)
        let plan = BackupRestorePlan(backup: items, current: session.allItems)
        #expect(plan.missing.map(\.id) == [lost.id])
        #expect(plan.stillInVault == 1)
        try session.addImported(plan.missing)
        #expect(session.items.count == 2)
    }

    @Test func otherVaultBackupNeedsItsKeys() async throws {
        let other = makeSession()
        await other.load()
        let otherKey = try await other.createVault(password: Self.password)
        other.finishSetup()
        try other.save(.login("De outro cofre"))
        let backup = try VaultFile.decode(from: other.backupData())

        let session = makeSession()
        await session.load()
        _ = try await session.createVault(password: Self.password)
        session.finishSetup()
        await #expect(throws: VaultSession.SessionError.secretKeyMissing) { try await session.items(inBackup: backup) }
        await #expect(throws: VaultSession.SessionError.wrongPasswordOrSecretKey) {
            try await session.items(inBackup: backup, password: "errada", secretKeyText: otherKey.formatted)
        }
        let items = try await session.items(inBackup: backup, password: Self.password, secretKeyText: otherKey.formatted)
        #expect(items.map(\.title) == ["De outro cofre"])
    }
}
