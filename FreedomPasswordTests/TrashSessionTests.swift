import Foundation
import FreedomCore
import Testing
@testable import FreedomPassword

@MainActor
@Suite("Lixeira")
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
        #expect(session.vaultTrash.count == 1)
        #expect(session.watchtower.weak.isEmpty)

        try session.restore(id: item.id)
        #expect(session.items.map(\.id) == [item.id])
        #expect(session.vaultTrash.isEmpty)
    }

    @Test func trashSurvivesLockAndPurgeRemovesOnlyOldItems() async throws {
        let session = try await unlocked()
        let old = VaultItem.login("Velho")
        let recent = VaultItem.login("Recente")
        try session.save(old)
        try session.save(recent)
        try session.moveToTrash(id: old.id, now: .now.addingTimeInterval(-61 * 24 * 3600))
        try session.moveToTrash(id: recent.id)
        session.lock()
        try await session.unlock(password: Self.password)
        #expect(session.vaultTrash.count == 2)

        try session.purgeExpiredTrash()
        #expect(session.vaultTrash.map(\.item.id) == [recent.id])
        #expect(!session.encryptedItemIDs.contains(old.id))

        try session.deleteForGood(session.vaultTrash)
        #expect(session.vaultTrash.isEmpty)
        #expect(session.encryptedItemIDs.isEmpty)
    }

    @Test func eachPlaceHasItsOwnTrash() async throws {
        let session = try await unlocked()
        try await session.openMedia(password: Self.password)
        let passkey = try PasskeyAuthenticator.register(relyingPartyID: "a.example", userName: "ana", userHandle: Data([1]),
                                                        clientDataHash: Data(count: 32)).credential
        let login = VaultItem(content: .login(LoginItem(title: "Banco", passkeys: [passkey])))
        let album = VaultItem(content: .mediaAlbum(MediaAlbum(title: "Viagem")))
        try session.save(login)
        try session.save(album)
        let file = try await session.addAttachment(to: login.id, fileName: "rg.pdf", contentType: "com.adobe.pdf", data: Data("rg".utf8))
        let photo = try await session.addAttachment(to: album.id, fileName: "praia.jpg", contentType: "public.jpeg", data: Data("praia".utf8))
        try session.trashAttachment(file.id, from: login.id)
        try session.trashPasskey(itemID: login.id, credentialID: passkey.credentialID)
        try session.trashAttachment(photo.id, from: album.id)
        #expect(Set(session.vaultTrash.map(\.id)) == [.attachment(file.id, of: login.id), .passkey(passkey.credentialID, of: login.id)])
        #expect(session.mediaTrash.map(\.id) == [.attachment(photo.id, of: album.id)])
        // Behind the lock of Mídias, trash included.
        session.closeMedia()
        #expect(session.mediaTrash.isEmpty && session.undoOffer == nil)
        await #expect(throws: VaultSession.SessionError.mediaClosed) { try await session.attachmentData(photo) }

        // An item in the trash takes its own trash along, and brings it back.
        try session.moveToTrash(id: login.id)
        #expect(session.vaultTrash.map(\.id) == [.item(login.id)])
        try session.restore(id: login.id)
        for entry in session.vaultTrash { try session.restore(entry) }
        #expect(session.vaultTrash.isEmpty && session.item(id: login.id)?.attachments == [file])
        #expect(session.item(id: login.id)?.hasPasskey == true)
        #expect(try await session.attachmentData(file) == Data("rg".utf8))
    }

    @Test func undoPutsBackWhatWasJustDeleted() async throws {
        let session = try await unlocked()
        let item = VaultItem.login("Banco")
        try session.save(item)
        try session.moveToTrash(id: item.id)
        let offer = try #require(session.undoOffer)
        try session.restore(offer.entry)
        #expect(session.items.map(\.id) == [item.id] && session.undoOffer == nil)
        // Not for what another device deleted.
        try session.applyRemoteDeletion(id: item.id)
        #expect(session.item(id: item.id)?.isInTrash == true && session.undoOffer == nil)
        // An old request does not delete what came back meanwhile.
        let entries = session.vaultTrash
        try session.restore(id: item.id)
        try session.deleteForGood(entries)
        #expect(session.items.map(\.id) == [item.id])
    }

    @Test func groupComesBackWithTheItemsDeletedWithIt() async throws {
        let session = try await unlocked()
        let group = try session.createGroup(name: "Trabalho", color: "blue", symbol: "person")
        let together = VaultItem.login("Junto"), earlier = VaultItem.login("Antes")
        try session.save(together)
        try session.save(earlier)
        try session.moveItems([together.id, earlier.id], toGroup: group.id)
        try session.moveToTrash(id: earlier.id, now: .now.addingTimeInterval(-500))
        try session.deleteGroup(id: group.id, items: .trashItems)
        try session.restore(try #require(session.vaultTrash.first { $0.item.id == group.id }))
        #expect(session.groups.map(\.id) == [group.id] && session.items.map(\.id) == [together.id])
        #expect(session.vaultTrash.map(\.item.id) == [earlier.id])
    }

    @Test func purgeEmptiesEveryTrashWithoutTouchingDates() async throws {
        let session = try await unlocked()
        var changes: [VaultSession.LocalChange] = []
        session.onLocalChange = { changes.append($0) }
        let item = VaultItem.login("Banco")
        try session.save(item)
        let old = try await session.addAttachment(to: item.id, fileName: "a", contentType: "public.data", data: Data("a".utf8))
        let recent = try await session.addAttachment(to: item.id, fileName: "b", contentType: "public.data", data: Data("b".utf8))
        try session.trashAttachment(old.id, from: item.id, now: .now.addingTimeInterval(-61 * 24 * 3600))
        try session.trashAttachment(recent.id, from: item.id)
        var closed = BrowserEntry(url: "https://a.invalid/", title: "a", order: 1, changedAt: .now.addingTimeInterval(-61 * 24 * 3600))
        try session.saveBrowserState(BrowserState(tabs: [closed]))
        closed.removedAt = closed.changedAt
        closed.changedAt += 1
        try session.saveBrowserState(BrowserState(tabs: [closed]), now: closed.changedAt)
        #expect(session.browserState.tabs.count == 1)

        let modified = session.item(id: item.id)?.modifiedAt
        try session.purgeExpiredTrash()
        #expect(session.item(id: item.id)?.trashedAttachments.map(\.id) == [recent.id])
        #expect(!session.storage.hasAttachment(old.id) && session.storage.hasAttachment(recent.id))
        #expect(changes.contains(.attachmentDeletion(old.id)))
        #expect(session.item(id: item.id)?.modifiedAt == modified) // must not win over an edit made elsewhere
        #expect(session.browserState.tabs.isEmpty)
    }

    @Test func mergeKeepsTheTrashOfBothSides() {
        func ref(_ name: String) -> AttachmentRef { AttachmentRef(fileName: name, contentType: "public.jpeg", size: 1) }
        let a = ref("a"), b = ref("b"), c = ref("c")
        var local = VaultItem(content: .mediaAlbum(MediaAlbum(title: "Viagem")))
        local.attachments = [a, b]
        var remote = local
        local.attachments.append(c)
        local.modifiedAt = .now.addingTimeInterval(10)
        _ = local.trashAttachment(a.id, at: .now)
        _ = remote.trashAttachment(b.id, at: .now)
        // The newer side threw `a` away and still uses `b`: nothing is listed twice, and nothing is lost.
        let merged = SyncMerge.resolve(local: local, remote: remote).item
        #expect(merged.attachments.map(\.id) == [b.id, c.id] && merged.trashedAttachments.map(\.id) == [a.id])
        // The older side threw `c` away before the newer one heard of it.
        remote.attachments = [a]
        remote.trashedAttachments = [TrashedAttachment(ref: c, deletedAt: .now)]
        local.attachments = [a]; local.trashedAttachments = []
        #expect(SyncMerge.resolve(local: local, remote: remote).item.trashedAttachments.map(\.id) == [c.id])
    }

    @Test func rowsNameWhereThingsCameFrom() {
        var item = VaultItem(content: .secureNote(SecureNote(title: "Wi-Fi")))
        item.attachments = [AttachmentRef(fileName: "foto.jpg", contentType: "public.jpeg", size: 1)]
        let now = Date.now
        _ = item.trashAttachment(item.attachments[0].id, at: now.addingTimeInterval(-47.5 * 86_400))
        let entry = TrashEntry.all(in: [item], media: false)[0]
        #expect(entry.title == "foto.jpg" && entry.detail(now: now) == "Anexo de “Wi-Fi” · faltam 12 dias")
        #expect(entry.matches("wi-fi") && entry.matches("FOTO") && !entry.matches("banco"))
        #expect(TrashFilter.present(in: [entry]) == [.all, .attachments])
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
        try session.deleteForGood(session.vaultTrash)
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
