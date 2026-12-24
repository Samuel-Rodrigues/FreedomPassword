import Foundation
import Testing
@testable import FreedomCore

@Suite("Trash")
struct TrashTests {
    private let now = Date(timeIntervalSince1970: 1_800_000_000)
    private let day: TimeInterval = 24 * 60 * 60

    private func trashed(daysAgo: Double) -> VaultItem {
        var item = VaultItem(content: .secureNote(SecureNote(title: "x")))
        item.deletedAt = now.addingTimeInterval(-daysAgo * day)
        return item
    }

    @Test func expiresAfterSixtyDays() {
        let live = VaultItem(content: .secureNote(SecureNote(title: "vivo")))
        let fresh = trashed(daysAgo: 59.9)
        let old = trashed(daysAgo: 60)
        #expect(Trash.expired([live, fresh, old], now: now).map(\.id) == [old.id])
        #expect(Trash.daysLeft(for: fresh, now: now) == 0)
        #expect(Trash.daysLeft(for: trashed(daysAgo: 1), now: now) == 59)
        #expect(Trash.daysLeft(for: live, now: now) == nil)
    }

    @Test func deletedAtRoundTripsAndOldItemsDecodeLive() throws {
        let item = trashed(daysAgo: 2)
        let decoded = try JSONDecoder().decode(VaultItem.self, from: JSONEncoder().encode(item))
        #expect(decoded.deletedAt == item.deletedAt)
        #expect(decoded.isInTrash)

        var live = VaultItem(content: .secureNote(SecureNote(title: "antigo")))
        live.deletedAt = nil
        let json = String(decoding: try JSONEncoder().encode(live), as: UTF8.self)
        #expect(!json.contains("deletedAt"))
        #expect(try JSONDecoder().decode(VaultItem.self, from: Data(json.utf8)).isInTrash == false)
    }

    @Test func attachmentGoesToTheItemsTrashAndBackToItsPlace() throws {
        var item = VaultItem(content: .mediaAlbum(MediaAlbum(title: "Viagem")))
        item.attachments = (0..<3).map {
            AttachmentRef(fileName: "\($0).jpg", contentType: "public.jpeg", size: 1, createdAt: now.addingTimeInterval(Double($0)), thumbnailID: UUID())
        }
        let before = item.attachments
        let plain = String(decoding: try JSONEncoder().encode(item), as: UTF8.self)
        #expect(!plain.contains("trashedAttachments")) // items without a trash are written as before

        let results = [item.trashAttachment(before[1].id, at: now), item.trashAttachment(before[1].id, at: now)]
        #expect(results == [true, false])
        #expect(item.attachments == [before[0], before[2]] && item.storedAttachments.count == 3)
        item = try JSONDecoder().decode(VaultItem.self, from: JSONEncoder().encode(item))
        #expect(item.trashedAttachments.map(\.ref) == [before[1]])
        _ = item.restoreAttachment(before[1].id)
        #expect(item.attachments == before && item.trashedAttachments.isEmpty)

        _ = item.trashAttachment(before[0].id, at: now)
        let files = item.emptyOwnTrash(attachments: { _ in true }, passkeys: { _ in true })
        #expect(files == before[0].fileIDs)
        #expect(item.storedAttachments == [before[1], before[2]])
    }

    @Test func trashedPasskeyIsNotOffered() throws {
        let passkey = try PasskeyAuthenticator.register(relyingPartyID: "a.example", userName: "ana", userHandle: Data([1]),
                                                        clientDataHash: Data(count: 32)).credential
        var item = VaultItem(content: .login(LoginItem(title: "A", passkeys: [passkey])))
        #expect(!String(decoding: try JSONEncoder().encode(item), as: UTF8.self).contains("trashedPasskeys"))
        _ = item.trashPasskey(passkey.credentialID, at: now)
        item = try JSONDecoder().decode(VaultItem.self, from: JSONEncoder().encode(item))
        guard case .login(let login) = item.content else { return }
        #expect(login.passkeys.isEmpty && item.trashedPasskeys.map(\.passkey) == [passkey])
        _ = item.restorePasskey(passkey.credentialID)
        #expect(item.trashedPasskeys.isEmpty && item.content.kind == .login)
    }
}
