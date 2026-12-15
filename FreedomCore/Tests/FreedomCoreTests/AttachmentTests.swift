import Foundation
import Testing
@testable import FreedomCore

@Suite("Attachments")
struct AttachmentTests {
    private func vault() throws -> UnlockedVault {
        try UnlockedVault.create(password: "senha de teste longa", secretKey: .generate(), iterations: 1_000)
    }

    @Test func sealedFilesOpenOnlyWithTheirOwnID() throws {
        let vault = try vault()
        let data = Data("conteúdo do documento".utf8)
        let id = UUID()
        let sealed = try vault.sealAttachment(data, id: id)
        #expect(sealed != data)
        #expect(sealed.range(of: data) == nil)
        #expect(try vault.openAttachment(sealed, id: id) == data)
        #expect(throws: FreedomCoreError.corruptedItem) { try vault.openAttachment(sealed, id: UUID()) }
        #expect(throws: FreedomCoreError.corruptedItem) { try self.vault().openAttachment(sealed, id: id) }
    }

    @Test func refusesHugeFiles() throws {
        let vault = try vault()
        let big = Data(count: AttachmentRef.maximumSize + 1)
        #expect(throws: FreedomCoreError.attachmentTooLarge) { try vault.sealAttachment(big, id: UUID()) }
    }

    @Test func itemsWithoutAttachmentsEncodeAsBefore() throws {
        var item = VaultItem(content: .secureNote(SecureNote(title: "x")))
        #expect(!String(decoding: try JSONEncoder().encode(item), as: UTF8.self).contains("attachments"))
        item.attachments = [AttachmentRef(fileName: "rg.jpg", contentType: "public.jpeg", size: 10)]
        let decoded = try JSONDecoder().decode(VaultItem.self, from: JSONEncoder().encode(item))
        #expect(decoded.attachments == item.attachments)
    }
}
