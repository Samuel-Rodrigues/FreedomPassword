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

    @Test func expiresAfterThirtyDays() {
        let live = VaultItem(content: .secureNote(SecureNote(title: "vivo")))
        let fresh = trashed(daysAgo: 29.9)
        let old = trashed(daysAgo: 30)
        #expect(Trash.expired([live, fresh, old], now: now).map(\.id) == [old.id])
        #expect(Trash.daysLeft(for: fresh, now: now) == 0)
        #expect(Trash.daysLeft(for: trashed(daysAgo: 1), now: now) == 29)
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
}
