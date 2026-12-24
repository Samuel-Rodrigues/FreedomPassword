import Foundation
import FreedomCore

/// Watchtower problems, each a sidebar entry.
nonisolated enum WatchtowerIssue: String, CaseIterable, Hashable, Sendable {
    case weak
    case reused
    case breached

    var title: String {
        switch self {
        case .weak: "Senhas fracas"
        case .reused: "Senhas repetidas"
        case .breached: "Senhas vazadas"
        }
    }

    var symbolName: String {
        switch self {
        case .weak: "exclamationmark.shield"
        case .reused: "arrow.triangle.2.circlepath"
        case .breached: "exclamationmark.triangle"
        }
    }

    /// "3 senhas fracas" (for VoiceOver, instead of a bare number).
    func countLabel(_ count: Int) -> String {
        switch self {
        case .weak: count == 1 ? "1 senha fraca" : "\(count) senhas fracas"
        case .reused: count == 1 ? "1 senha repetida" : "\(count) senhas repetidas"
        case .breached: count == 1 ? "1 senha vazada" : "\(count) senhas vazadas"
        }
    }
}

/// What the Watchtower found, for filtering and the reason shown in each row.
nonisolated struct WatchtowerFindings: Sendable, Equatable {
    var report = Watchtower.Report()
    /// nil until the user runs the breach check.
    var breaches: [UUID: Int]?

    func ids(for issue: WatchtowerIssue) -> Set<UUID> {
        switch issue {
        case .weak: report.weak
        case .reused: Set(report.reused.keys)
        case .breached: Set((breaches ?? [:]).keys)
        }
    }

    /// "Fraca", "Repetida em 3 itens", "Em 12.345 vazamentos".
    func reason(for issue: WatchtowerIssue, item: VaultItem.ID) -> String? {
        switch issue {
        case .weak:
            return report.weak.contains(item) ? "Fraca" : nil
        case .reused:
            return report.reused[item].map { "Repetida em \($0) itens" }
        case .breached:
            guard let count = breaches?[item] else { return nil }
            return count == 1 ? "Em 1 vazamento" : "Em \(count.formatted()) vazamentos"
        }
    }
}

/// What the sidebar selects.
nonisolated enum SidebarSelection: Hashable, Sendable {
    case all
    case favorites
    case kind(ItemKind)
    case watchtower(WatchtowerIssue)
    /// The "Navegador": tabs and sites, no item list.
    case browser
    /// "Itens apagados": the list is built from `VaultSession.trashedItems`.
    case trash

    var title: String {
        switch self {
        case .all: "Todos os itens"
        case .favorites: "Favoritos"
        case .kind(let kind): kind.pluralName
        case .watchtower(let issue): issue.title
        case .trash: "Itens apagados"
        case .browser: "Navegador"
        }
    }

    func includes(_ item: VaultItem, findings: WatchtowerFindings = WatchtowerFindings()) -> Bool {
        switch self {
        case .all: true
        case .favorites: item.isFavorite
        case .kind(let kind): item.kind == kind
        case .watchtower(let issue): findings.ids(for: issue).contains(item.id)
        case .trash: item.isInTrash
        case .browser: false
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
        _ items: [VaultItem], selection: SidebarSelection, search: String, order: ItemSortOrder,
        findings: WatchtowerFindings = WatchtowerFindings()
    ) -> [VaultItem] {
        let terms = search.split(whereSeparator: \.isWhitespace).map(String.init)
        let matching = items.filter { item in
            selection.includes(item, findings: findings) && terms.allSatisfy { term in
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

    static func count(_ items: [VaultItem], in selection: SidebarSelection,
                      findings: WatchtowerFindings = WatchtowerFindings()) -> Int {
        items.count { selection.includes($0, findings: findings) }
    }

    /// Passwords, card numbers and note bodies are deliberately not searchable.
    static func searchableText(of item: VaultItem) -> [String] {
        switch item.content {
        case .login(let login): [login.title, login.username] + login.urls
        case .secureNote(let note): [note.title]
        case .card(let card): [card.title, card.cardholderName]
        case .vaultGroup(let group): [group.name]
        case .mediaAlbum(let album): [album.title]
        case .browser, .menuLock: []
        case .document(let document): [document.title, document.documentType.title, document.holderName]
        }
    }
}
