import Foundation

/// The trash ("Lixeira"): deleting marks something (`VaultItem.deletedAt`, `TrashedAttachment`, `TrashedPasskey`)
/// instead of removing it, so a mistake or a deletion coming from iCloud can be undone. It leaves for good after
/// `retention`, or when the trash is emptied.
public enum Trash {
    /// 60 days. Tabs and favorites stay as long: see `BrowserState.removalRetention`.
    public static let retention: TimeInterval = 60 * 24 * 60 * 60

    public static func isExpired(_ deletedAt: Date, now: Date = .now) -> Bool {
        now.timeIntervalSince(deletedAt) >= retention
    }

    /// Trashed items whose time is over.
    public static func expired(_ items: [VaultItem], now: Date = .now) -> [VaultItem] {
        items.filter { $0.deletedAt.map { isExpired($0, now: now) } ?? false }
    }

    /// Whole days left before something is deleted for good (0 on its last day).
    public static func daysLeft(since deletedAt: Date, now: Date = .now) -> Int {
        max(0, Int(deletedAt.addingTimeInterval(retention).timeIntervalSince(now) / (24 * 60 * 60)))
    }

    public static func daysLeft(for item: VaultItem, now: Date = .now) -> Int? {
        item.deletedAt.map { daysLeft(since: $0, now: now) }
    }
}

/// A file (or an album's photo) deleted from an item. Its encrypted file stays until it leaves the trash. Kept apart from
/// `VaultItem.attachments`, so versions that do not know the trash do not show it.
public struct TrashedAttachment: Codable, Sendable, Equatable, Identifiable {
    public var ref: AttachmentRef
    public var deletedAt: Date
    public var id: UUID { ref.id }

    public init(ref: AttachmentRef, deletedAt: Date) {
        self.ref = ref
        self.deletedAt = deletedAt
    }
}

/// A passkey deleted from a login. Apart from `LoginItem.passkeys`, so nothing offers it.
public struct TrashedPasskey: Codable, Sendable, Equatable, Identifiable {
    public var passkey: PasskeyCredential
    public var deletedAt: Date
    public var id: Data { passkey.credentialID }

    public init(passkey: PasskeyCredential, deletedAt: Date) {
        self.passkey = passkey
        self.deletedAt = deletedAt
    }
}

extension VaultItem {
    /// Every file the item keeps, trash included: use it for what must be stored, sent or removed with the item.
    public var storedAttachments: [AttachmentRef] { attachments + trashedAttachments.map(\.ref) }

    /// Moves one file to the item's trash. False if the item does not have it.
    public mutating func trashAttachment(_ id: UUID, at date: Date) -> Bool {
        guard let index = attachments.firstIndex(where: { $0.id == id }) else { return false }
        trashedAttachments.append(TrashedAttachment(ref: attachments.remove(at: index), deletedAt: date))
        return true
    }

    /// Puts a file back, next to the ones added around the same time.
    public mutating func restoreAttachment(_ id: UUID) -> Bool {
        guard let index = trashedAttachments.firstIndex(where: { $0.id == id }) else { return false }
        let ref = trashedAttachments.remove(at: index).ref
        attachments.insert(ref, at: attachments.firstIndex { $0.createdAt > ref.createdAt } ?? attachments.count)
        return true
    }

    public mutating func trashPasskey(_ credentialID: Data, at date: Date) -> Bool {
        guard case .login(var login) = content, let index = login.passkeys.firstIndex(where: { $0.credentialID == credentialID })
        else { return false }
        login.trashedPasskeys.append(TrashedPasskey(passkey: login.passkeys.remove(at: index), deletedAt: date))
        content = .login(login)
        return true
    }

    public mutating func restorePasskey(_ credentialID: Data) -> Bool {
        guard case .login(var login) = content, let index = login.trashedPasskeys.firstIndex(where: { $0.id == credentialID })
        else { return false }
        login.passkeys.append(login.trashedPasskeys.remove(at: index).passkey)
        content = .login(login)
        return true
    }

    /// Passkeys in the login's trash.
    public var trashedPasskeys: [TrashedPasskey] {
        if case .login(let login) = content { login.trashedPasskeys } else { [] }
    }

    /// Takes out of the item's own trash whatever `remove` picks. Returns the files that go for good.
    public mutating func emptyOwnTrash(attachments remove: (TrashedAttachment) -> Bool,
                                       passkeys removePasskey: (TrashedPasskey) -> Bool) -> [UUID] {
        let gone = trashedAttachments.filter(remove).flatMap(\.ref.fileIDs)
        trashedAttachments.removeAll(where: remove)
        if case .login(var login) = content {
            login.trashedPasskeys.removeAll(where: removePasskey)
            content = .login(login)
        }
        return gone
    }
}
