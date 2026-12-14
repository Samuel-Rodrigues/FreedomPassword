import Foundation

/// "Itens apagados": deleting an item marks it (`VaultItem.deletedAt`) instead of removing it, so a mistake or a
/// deletion coming from iCloud can be undone. Items leave for good after `retention`, or when the trash is emptied.
public enum Trash {
    public static let retention: TimeInterval = 30 * 24 * 60 * 60

    /// Trashed items whose 30 days are over.
    public static func expired(_ items: [VaultItem], now: Date = .now) -> [VaultItem] {
        items.filter { item in
            guard let deletedAt = item.deletedAt else { return false }
            return now.timeIntervalSince(deletedAt) >= retention
        }
    }

    /// When a trashed item will be deleted for good.
    public static func purgeDate(of item: VaultItem) -> Date? {
        item.deletedAt.map { $0.addingTimeInterval(retention) }
    }

    /// Whole days left before the item is deleted for good (0 on its last day).
    public static func daysLeft(for item: VaultItem, now: Date = .now) -> Int? {
        guard let purge = purgeDate(of: item) else { return nil }
        return max(0, Int(purge.timeIntervalSince(now) / (24 * 60 * 60)))
    }
}
