import Foundation
import FreedomCore
import Testing
@testable import FreedomPassword

@MainActor
@Suite("Attachments in the vault")
struct AttachmentSessionTests {
    static let password = "senha mestra de teste longa"

    private func unlocked(_ location: VaultLocation = makeTemporaryLocation()) async throws -> VaultSession {
        let session = makeSession(location: location)
        await session.load()
        _ = try await session.createVault(password: Self.password)
        session.finishSetup()
        return session
    }

    @Test func addOpenAndDelete() async throws {
        let session = try await unlocked()
        var changes: [VaultSession.LocalChange] = []
        session.onLocalChange = { changes.append($0) }
        let item = VaultItem.login("Banco")
        try session.save(item)
        let data = Data("RG frente e verso".utf8)
        let ref = try await session.addAttachment(to: item.id, fileName: "rg.jpg", contentType: "public.jpeg", data: data)

        // Stored encrypted: the plain bytes are not in the file next to the vault.
        let stored = try Data(contentsOf: session.storage.location.attachmentURL(ref.id))
        #expect(stored.range(of: data) == nil)
        #expect(session.item(id: item.id)?.attachments == [ref])
        #expect(try await session.attachmentData(ref) == data)
        #expect(changes.contains(.attachment(ref.id)))

        // Survives locking (the description is in the item, the file next to the vault).
        session.lock()
        try await session.unlock(password: Self.password)
        #expect(try await session.attachmentData(try #require(session.item(id: item.id)?.attachments.first)) == data)

        try session.trashAttachment(ref.id, from: item.id)
        #expect(session.item(id: item.id)?.attachments.isEmpty == true)
        session.removeOrphanAttachments()
        #expect(session.storage.hasAttachment(ref.id)) // it waits in the trash
        try session.deleteForGood(session.vaultTrash)
        #expect(!session.storage.hasAttachment(ref.id))
        #expect(changes.last == .attachmentDeletion(ref.id))
    }

    @Test func permanentDeletionRemovesFilesAndICloudDeletionKeepsThemAside() async throws {
        let session = try await unlocked()
        let gone = VaultItem.login("Some")
        let remote = VaultItem.login("Do iCloud")
        try session.save(gone)
        try session.save(remote)
        let a = try await session.addAttachment(to: gone.id, fileName: "a.txt", contentType: "public.plain-text", data: Data("a".utf8))
        let b = try await session.addAttachment(to: remote.id, fileName: "b.txt", contentType: "public.plain-text", data: Data("b".utf8))

        try session.moveToTrash(id: gone.id)
        try session.deleteForGood(session.vaultTrash)
        #expect(!session.storage.hasAttachment(a.id))

        try session.applyRemoteDeletion(id: remote.id) // to the trash
        try session.applyRemoteDeletion(id: remote.id) // for good: the file is kept aside 60 days
        #expect(!session.storage.hasAttachment(b.id))
        #expect(session.storage.readAttachment(b.id) != nil)
    }

    @Test func missingFileComesFromTheFetcher() async throws {
        let session = try await unlocked()
        let item = VaultItem.login("Banco")
        try session.save(item)
        let ref = try await session.addAttachment(to: item.id, fileName: "x.pdf", contentType: "com.adobe.pdf", data: Data("pdf".utf8))
        let sealed = try #require(session.storage.readAttachment(ref.id))
        session.storage.deleteAttachment(ref.id)
        await #expect(throws: (any Error).self) { try await session.attachmentData(ref) }
        session.attachmentFetcher = { id in id == ref.id ? sealed : nil }
        #expect(try await session.attachmentData(ref) == Data("pdf".utf8))
        #expect(session.storage.hasAttachment(ref.id))
    }

    @Test func tooLargeIsRefused() async throws {
        let session = try await unlocked()
        let item = VaultItem.login("Banco")
        try session.save(item)
        await #expect(throws: FreedomCoreError.attachmentTooLarge) {
            try await session.addAttachment(to: item.id, fileName: "video.mov", contentType: "public.movie",
                                            data: Data(count: AttachmentRef.maximumSize + 1))
        }
    }
}

@MainActor
@Suite("Backups and import with attachments")
struct AttachmentBackupTests {
    static let password = "senha mestra de teste longa"

    private func unlocked() async throws -> (VaultSession, SecretKey) {
        let session = makeSession()
        await session.load()
        let key = try await session.createVault(password: Self.password)
        session.finishSetup()
        return (session, key)
    }

    @Test func backupBringsAttachmentsBackInTheSameVault() async throws {
        let (session, _) = try await unlocked()
        let item = VaultItem.login("Banco")
        try session.save(item)
        let data = Data("contrato assinado".utf8)
        let ref = try await session.addAttachment(to: item.id, fileName: "contrato.pdf", contentType: "com.adobe.pdf", data: data)
        let archive = try BackupArchive.make(vault: session.backupData(), attachments: session.attachmentFilesForBackup())
        #expect(archive.range(of: data) == nil) // nothing readable inside the zip

        try session.moveToTrash(id: item.id)
        try session.deleteForGood(session.vaultTrash)

        let url = FileManager.default.temporaryDirectory.appending(path: "teste-\(UUID().uuidString).fpbackup")
        try archive.write(to: url)
        let opened = try BackupArchive.open(url)
        defer { opened.cleanUp() }
        let items = try await session.items(inBackup: opened.vault)
        let plan = BackupRestorePlan(backup: items, current: session.allItems)
        try session.addRestored(plan.missing, attachmentsFolder: opened.attachments, backupVaultID: opened.vault.header.vaultID)
        let restored = try #require(session.item(id: item.id)?.attachments.first)
        #expect(restored == ref)
        #expect(try await session.attachmentData(restored) == data)
    }

    @Test func attachmentsFromAnotherVaultAreReencrypted() async throws {
        let (other, otherKey) = try await unlocked()
        let item = VaultItem.login("De outro cofre")
        try other.save(item)
        let data = Data("arquivo do outro cofre".utf8)
        _ = try await other.addAttachment(to: item.id, fileName: "a.txt", contentType: "public.plain-text", data: data)
        let url = FileManager.default.temporaryDirectory.appending(path: "outro-\(UUID().uuidString).fpbackup")
        try BackupArchive.make(vault: other.backupData(), attachments: other.attachmentFilesForBackup()).write(to: url)

        let (session, _) = try await unlocked()
        let opened = try BackupArchive.open(url)
        defer { opened.cleanUp() }
        let items = try await session.items(inBackup: opened.vault, password: Self.password, secretKeyText: otherKey.formatted)
        try session.addRestored(items, attachmentsFolder: opened.attachments, backupVaultID: opened.vault.header.vaultID)
        let ref = try #require(session.item(id: item.id)?.attachments.first)
        #expect(try await session.attachmentData(ref) == data)
    }

    @Test func onePasswordExportBringsItsFiles() async throws {
        let folder = FileManager.default.temporaryDirectory.appending(path: "1pux-\(UUID().uuidString)", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: folder.appending(path: "files"), withIntermediateDirectories: true)
        let exportData = #"{"accounts":[{"attrs":{},"vaults":[{"attrs":{"name":"Pessoal"},"items":[{"uuid":"d","createdAt":1700000000,"updatedAt":1700000000,"state":"active","categoryUuid":"006","details":{"documentAttributes":{"fileName":"rg.pdf","documentId":"abc123","decryptedSize":9}},"overview":{"title":"RG"}}]}]}]}"#
        try Data(exportData.utf8).write(to: folder.appending(path: "export.data"))
        try Data("%PDF-rg!!".utf8).write(to: folder.appending(path: "files/abc123__rg.pdf"))
        let zip = Process()
        zip.executableURL = URL(filePath: "/usr/bin/zip")
        zip.currentDirectoryURL = folder
        zip.arguments = ["-q", "-r", "teste.1pux", "export.data", "files"]
        try zip.run()
        zip.waitUntilExit()
        let file = folder.appending(path: "teste.1pux")

        let result = try await OnePasswordFile.read(file)
        #expect(result.files.count == 1)
        let entries = OnePasswordFile.fileEntries(of: file)
        let data = try #require(OnePasswordFile.fileData(of: file, documentID: "abc123", entries: entries))
        #expect(data == Data("%PDF-rg!!".utf8))
    }
}
