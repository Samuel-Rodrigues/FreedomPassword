import Foundation
import FreedomCore

/// One row of a trash ("Lixeira", docs/DESIGN.md §24): an item or a cofre, or a file or passkey deleted from an item.
nonisolated struct TrashEntry: Identifiable, Equatable, Sendable {
    enum Content: Equatable, Sendable {
        case item
        case attachment(AttachmentRef)
        case passkey(PasskeyCredential)
    }

    /// The item deleted, or the live one it was deleted from.
    let item: VaultItem
    let content: Content
    let deletedAt: Date

    enum ID: Hashable, Sendable {
        case item(UUID)
        case attachment(UUID, of: UUID)
        case passkey(Data, of: UUID)
    }

    var id: ID {
        switch content {
        case .item: .item(item.id)
        case .attachment(let ref): .attachment(ref.id, of: item.id)
        case .passkey(let passkey): .passkey(passkey.credentialID, of: item.id)
        }
    }

    var title: String {
        switch content {
        case .item: item.title.isEmpty ? "Sem título" : item.title
        case .attachment(let ref): ref.fileName
        case .passkey(let passkey): "Passkey de \(passkey.relyingPartyID)"
        }
    }

    /// "Nota segura", "Cofre", "Anexo de “Banco”".
    var origin: String {
        let owner = item.title.isEmpty ? "item sem título" : "“\(item.title)”"
        return switch content {
        case .item: item.kind.singularName
        case .attachment: item.kind == .mediaAlbum ? "Do álbum \(owner)" : "Anexo de \(owner)"
        case .passkey: "Do login \(owner)"
        }
    }

    /// "Nota segura · faltam 12 dias".
    func detail(now: Date = .now) -> String { "\(origin) · \(TrashText.left(deletedAt, now: now))" }

    /// Space the encrypted files take until they leave the trash.
    var size: Int {
        switch content {
        case .item: item.storedAttachments.reduce(0) { $0 + $1.size }
        case .attachment(let ref): ref.size
        case .passkey: 0
        }
    }

    var kind: TrashFilter {
        switch content {
        case .attachment: .attachments
        case .passkey: .passkeys
        case .item:
            switch item.kind {
            case .login: .logins
            case .card: .cards
            case .secureNote: .notes
            case .document: .documents
            case .vaultGroup: .groups
            case .mediaAlbum, .browser, .menuLock: .all
            }
        }
    }

    /// Titles, users, sites and file names; never a password or the text of a note.
    func matches(_ search: String) -> Bool {
        let texts = [title] + ItemQuery.searchableText(of: item)
        return search.split(whereSeparator: \.isWhitespace).allSatisfy { term in
            texts.contains { $0.range(of: term, options: [.caseInsensitive, .diacriticInsensitive]) != nil }
        }
    }

    /// What is in the trash of the vault (`media` false) or of Mídias (true), last deleted first. Files and passkeys of an
    /// item that is itself in the trash come back with it, so they have no row.
    static func all(in items: [VaultItem], media: Bool) -> [TrashEntry] {
        items.filter { ($0.kind == .mediaAlbum) == media && !$0.isSingleton }.flatMap { item -> [TrashEntry] in
            if let deletedAt = item.deletedAt { return [TrashEntry(item: item, content: .item, deletedAt: deletedAt)] }
            return item.trashedAttachments.map { TrashEntry(item: item, content: .attachment($0.ref), deletedAt: $0.deletedAt) }
                + item.trashedPasskeys.map { TrashEntry(item: item, content: .passkey($0.passkey), deletedAt: $0.deletedAt) }
        }.sorted { $0.deletedAt == $1.deletedAt ? $0.title < $1.title : $0.deletedAt > $1.deletedAt }
    }
}

/// The types offered in the vault's trash. Only the ones that are there are shown.
nonisolated enum TrashFilter: String, CaseIterable, Sendable {
    case all, logins, notes, cards, documents, attachments, passkeys, groups

    var title: String {
        switch self {
        case .all: "Tudo"
        case .logins: "Logins"
        case .notes: "Notas"
        case .cards: "Cartões"
        case .documents: "Documentos"
        case .attachments: "Anexos"
        case .passkeys: "Passkeys"
        case .groups: "Cofres"
        }
    }

    /// "Tudo" and the types present, in order.
    static func present(in entries: [TrashEntry]) -> [TrashFilter] {
        let kinds = Set(entries.map(\.kind))
        return allCases.filter { $0 == .all || kinds.contains($0) }
    }

    func includes(_ entry: TrashEntry) -> Bool { self == .all || entry.kind == self }
}
