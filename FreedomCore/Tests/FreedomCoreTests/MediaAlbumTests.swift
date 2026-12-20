import Foundation
import Testing
@testable import FreedomCore

@Suite("Albums")
struct MediaAlbumTests {
    @Test func sealsAndOpens() throws {
        let vault = try UnlockedVault.create(password: "senha de teste longa", secretKey: .generate(), iterations: 1_000)
        var item = VaultItem(content: .mediaAlbum(MediaAlbum(title: "AlbumSecretoXYZ", notes: "nota")))
        item.attachments = [AttachmentRef(fileName: "a.heic", contentType: "public.heic", size: 3, thumbnailID: UUID(),
                                          capturedAt: Date(timeIntervalSince1970: 1_000))]
        let record = try vault.seal(item)
        #expect(!String(decoding: try JSONEncoder().encode(record), as: UTF8.self).contains("AlbumSecretoXYZ"))
        let opened = try vault.open(record)
        #expect(opened.content == item.content)
        #expect(opened.attachments.first?.fileIDs.count == 2)
        #expect(opened.attachments.first?.capturedAt == item.attachments.first?.capturedAt)
        #expect(ItemKind.itemKinds.contains(.mediaAlbum))
    }

    /// Attachments written by 0.9 and 0.10 have neither field; ones without a preview are still written that way.
    @Test func olderAttachmentsStillDecode() throws {
        let ref = AttachmentRef(fileName: "rg.jpg", contentType: "public.jpeg", size: 10)
        let data = try JSONEncoder().encode(ref)
        let text = String(decoding: data, as: UTF8.self)
        #expect(!text.contains("thumbnailID") && !text.contains("capturedAt"))
        #expect(try JSONDecoder().decode(AttachmentRef.self, from: data) == ref)
        #expect(ref.fileIDs == [ref.id])
    }
}
