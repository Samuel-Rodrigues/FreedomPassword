import Foundation
import FreedomCore

/// What the sidebar selects.
nonisolated enum SidebarSelection: Hashable, Sendable {
    case all
    case favorites
    case kind(ItemKind)

    var title: String {
        switch self {
        case .all: "Todos os itens"
        case .favorites: "Favoritos"
        case .kind(let kind): kind.pluralName
        }
    }

    func includes(_ item: VaultItem) -> Bool {
        switch self {
        case .all: true
        case .favorites: item.isFavorite
        case .kind(let kind): item.kind == kind
        }
    }
}

nonisolated enum ItemSortOrder: String, CaseIterable, Sendable {
    case name
    case modified

    var title: String {
        switch self {
        case .name: "Nome"
        case .modified: "Data de modificação"
        }
    }
}

nonisolated enum ItemQuery {
    /// Items for the list: sidebar filter, then search (title, username, sites, cardholder), then order.
    static func results(
        _ items: [VaultItem], selection: SidebarSelection, search: String, order: ItemSortOrder
    ) -> [VaultItem] {
        let terms = search.split(whereSeparator: \.isWhitespace).map(String.init)
        let matching = items.filter { item in
            selection.includes(item) && terms.allSatisfy { term in
                searchableText(of: item).contains { $0.range(of: term, options: [.caseInsensitive, .diacriticInsensitive]) != nil }
            }
        }
        switch order {
        case .name:
            return matching.sorted {
                let comparison = $0.title.localizedStandardCompare($1.title)
                return comparison == .orderedSame ? $0.id.uuidString < $1.id.uuidString : comparison == .orderedAscending
            }
        case .modified:
            return matching.sorted { $0.modifiedAt == $1.modifiedAt ? $0.title < $1.title : $0.modifiedAt > $1.modifiedAt }
        }
    }

    static func count(_ items: [VaultItem], in selection: SidebarSelection) -> Int {
        items.count(where: selection.includes)
    }

    /// Passwords, card numbers and note bodies are deliberately not searchable.
    static func searchableText(of item: VaultItem) -> [String] {
        switch item.content {
        case .login(let login): [login.title, login.username] + login.urls
        case .secureNote(let note): [note.title]
        case .card(let card): [card.title, card.cardholderName]
        }
    }
}
