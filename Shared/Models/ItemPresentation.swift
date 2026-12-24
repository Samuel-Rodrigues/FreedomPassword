import Foundation
import FreedomCore

/// pt-BR names and SF Symbols for each item kind.
nonisolated extension ItemKind {
    var singularName: String {
        switch self {
        case .login: "Login"
        case .secureNote: "Nota segura"
        case .card: "Cartão"
        case .vaultGroup: "Cofre"
        case .mediaAlbum: "Álbum"
        case .document: "Documento"
        case .browser: "Navegador"
        case .menuLock: "Menus trancados"
        }
    }

    var pluralName: String {
        switch self {
        case .login: "Logins"
        case .secureNote: "Notas seguras"
        case .card: "Cartões"
        case .vaultGroup: "Cofres"
        case .mediaAlbum: "Mídias"
        case .document: "Documentos"
        case .browser: "Navegador"
        case .menuLock: "Menus trancados"
        }
    }

    /// "Novo login", "Nova nota segura", "Novo cartão".
    var newItemTitle: String {
        switch self {
        case .login: "Novo login"
        case .secureNote: "Nova nota segura"
        case .card: "Novo cartão"
        case .vaultGroup: "Novo cofre"
        case .mediaAlbum: "Novo álbum"
        case .document: "Novo documento"
        case .browser: "Nova aba"
        case .menuLock: ""
        }
    }

    var emptyTitle: String {
        switch self {
        case .login: "Nenhum login ainda"
        case .secureNote: "Nenhuma nota segura ainda"
        case .card: "Nenhum cartão ainda"
        case .vaultGroup: "Nenhum cofre ainda"
        case .mediaAlbum: "Nenhum álbum ainda"
        case .document: "Nenhum documento ainda"
        case .browser: "Nenhuma aba"
        case .menuLock: ""
        }
    }

    var symbolName: String {
        switch self {
        case .login: "person.badge.key"
        case .secureNote: "note.text"
        case .card: "creditcard"
        case .vaultGroup: "square.stack"
        case .mediaAlbum: "photo.on.rectangle.angled"
        case .document: "person.text.rectangle"
        case .browser: "globe"
        case .menuLock: "lock"
        }
    }
}

nonisolated enum ItemFormatting {
    /// Second line in the list: username, start of the note, or the card's last four digits.
    static func subtitle(of item: VaultItem) -> String {
        switch item.content {
        case .login(let login):
            return login.username.isEmpty ? (domain(of: login.urls.first) ?? "") : login.username
        case .secureNote(let note):
            // A sensitive note shows nothing of its text until confirmed.
            if item.requiresConfirmation { return note.text.isEmpty ? "" : "Conteúdo oculto" }
            return note.text.split(whereSeparator: \.isNewline).first.map(String.init) ?? ""
        case .card(let card):
            return maskedCardNumber(card.number)
        case .vaultGroup, .browser, .menuLock:
            return ""
        case .mediaAlbum:
            return item.requiresConfirmation ? "Conteúdo oculto" : MediaLibrary.countText(item.attachments)
        case .document(let document):
            // The type and the dates are no secret; the number is, so it never shows here.
            // A warning stands alone, so a long type name cannot cut it off.
            if item.documentValidity.needsAttention, let warning = item.documentValidity.text { return warning }
            let type = document.documentType == .other ? nil : document.documentType.title
            let parts = [type == document.title ? nil : type, item.documentValidity.text].compactMap { $0 }
            return parts.isEmpty ? document.holderName : parts.joined(separator: " · ")
        }
    }

    /// "banco.example.com" from "https://www.banco.example.com/login".
    static func domain(of urlString: String?) -> String? {
        guard let urlString, !urlString.isEmpty else { return nil }
        let host = URL(string: normalizedURL(urlString))?.host() ?? urlString
        return host.hasPrefix("www.") ? String(host.dropFirst(4)) : host
    }

    /// Adds https:// when the user typed only a domain.
    static func normalizedURL(_ text: String) -> String {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, !trimmed.contains("://") else { return trimmed }
        return "https://" + trimmed
    }

    static func cardDigits(_ number: String) -> String {
        number.filter(\.isNumber)
    }

    /// "4111 1111 1111 1111".
    static func groupedCardNumber(_ number: String) -> String {
        let digits = cardDigits(number)
        guard !digits.isEmpty else { return number }
        return stride(from: 0, to: digits.count, by: 4).map { start in
            let from = digits.index(digits.startIndex, offsetBy: start)
            let to = digits.index(from, offsetBy: 4, limitedBy: digits.endIndex) ?? digits.endIndex
            return String(digits[from..<to])
        }.joined(separator: " ")
    }

    /// "•••• 1111".
    static func maskedCardNumber(_ number: String) -> String {
        let digits = cardDigits(number)
        guard digits.count >= 4 else { return digits.isEmpty ? "" : "••••" }
        return "•••• " + digits.suffix(4)
    }

    /// "07/2031".
    static func expiration(month: Int?, year: Int?) -> String? {
        switch (month, year) {
        case let (month?, year?): String(format: "%02d/%d", month, year)
        case let (month?, nil): String(format: "%02d", month)
        case let (nil, year?): String(year)
        case (nil, nil): nil
        }
    }
}
