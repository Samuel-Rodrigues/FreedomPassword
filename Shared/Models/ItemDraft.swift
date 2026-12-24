import Foundation
import FreedomCore

/// Editable copy of an item's fields; `item(from:)` builds the item to save.
nonisolated struct ItemDraft: Equatable {
    var kind: ItemKind
    var title = ""
    var username = ""
    var password = ""
    var urls: [String] = [""]
    var notes = ""
    var oneTimePassword = ""
    var requiresConfirmation = false
    var cardholderName = ""
    var cardNumber = ""
    var expirationMonth: Int?
    var expirationYear: Int?
    var securityCode = ""
    var pin = ""
    var documentType = DocumentType.other.rawValue
    var documentNumber = ""
    var holderName = ""
    var issuer = ""
    var issuedOn: CalendarDay?
    var expiresOn: CalendarDay?
    /// The "Cofre" (nil = "Sem cofre").
    var groupID: UUID?

    init(kind: ItemKind, groupID: UUID? = nil) {
        self.kind = kind
        self.groupID = groupID
        requiresConfirmation = kind == .document // numbers and scans of IDs: sensitive unless turned off
    }

    init(item: VaultItem) {
        kind = item.kind
        requiresConfirmation = item.requiresConfirmation
        groupID = item.groupID
        switch item.content {
        case .login(let login):
            title = login.title
            username = login.username
            password = login.password
            urls = login.urls.isEmpty ? [""] : login.urls
            notes = login.notes
            oneTimePassword = login.oneTimePassword
        case .secureNote(let note):
            title = note.title
            notes = note.text
        case .card(let card):
            title = card.title
            cardholderName = card.cardholderName
            cardNumber = ItemFormatting.groupedCardNumber(card.number)
            expirationMonth = card.expirationMonth
            expirationYear = card.expirationYear
            securityCode = card.securityCode
            pin = card.pin
            notes = card.notes
        case .vaultGroup(let group):
            title = group.name
        case .mediaAlbum(let album):
            title = album.title
            notes = album.notes
        case .browser, .menuLock:
            break // never edited as an item
        case .document(let document):
            title = document.title
            documentType = document.type
            documentNumber = document.number
            holderName = document.holderName
            issuer = document.issuer
            issuedOn = document.issuedOn
            expiresOn = document.expiresOn
            notes = document.notes
        }
    }

    var trimmedTitle: String { title.trimmingCharacters(in: .whitespacesAndNewlines) }

    /// Picks the document type and, unless the user wrote a title of their own, names the item after it.
    mutating func chooseDocumentType(_ type: DocumentType) {
        let current = DocumentType(rawValue: documentType) ?? .other
        if trimmedTitle.isEmpty || title == current.suggestedTitle { title = type.suggestedTitle }
        documentType = type.rawValue
    }

    /// Error for the 2FA field, or nil when it is empty or valid.
    var oneTimePasswordProblem: String? {
        let text = oneTimePassword.trimmingCharacters(in: .whitespacesAndNewlines)
        guard kind == .login, !text.isEmpty else { return nil }
        do {
            _ = try TOTP(parsing: text)
            return nil
        } catch {
            return error.localizedDescription
        }
    }

    var content: ItemContent {
        switch kind {
        case .login:
            let sites = urls.map(ItemFormatting.normalizedURL).filter { !$0.isEmpty }
            return .login(LoginItem(title: trimmedTitle, username: username.trimmingCharacters(in: .whitespacesAndNewlines),
                                    password: password, urls: sites, notes: notes,
                                    oneTimePassword: oneTimePassword.trimmingCharacters(in: .whitespacesAndNewlines)))
        case .secureNote:
            return .secureNote(SecureNote(title: trimmedTitle, text: notes))
        case .card:
            return .card(CardItem(
                title: trimmedTitle, cardholderName: cardholderName.trimmingCharacters(in: .whitespacesAndNewlines),
                number: ItemFormatting.cardDigits(cardNumber), expirationMonth: expirationMonth,
                expirationYear: expirationYear, securityCode: securityCode.trimmingCharacters(in: .whitespaces),
                pin: pin.trimmingCharacters(in: .whitespaces), notes: notes))
        case .vaultGroup:
            // Groups have their own editor; this keeps the switch complete.
            return .vaultGroup(VaultGroup(name: trimmedTitle))
        case .mediaAlbum:
            return .mediaAlbum(MediaAlbum(title: trimmedTitle, notes: notes))
        case .browser:
            return .browser(BrowserState())
        case .menuLock:
            return .menuLock(MenuLock())
        case .document:
            return .document(DocumentItem(
                title: trimmedTitle, type: documentType, number: documentNumber.trimmingCharacters(in: .whitespacesAndNewlines),
                holderName: holderName.trimmingCharacters(in: .whitespacesAndNewlines),
                issuer: issuer.trimmingCharacters(in: .whitespacesAndNewlines),
                issuedOn: issuedOn, expiresOn: expiresOn, notes: notes))
        }
    }

    /// Keeps ID, creation date and favorite flag of the original.
    func item(from original: VaultItem?) -> VaultItem {
        guard var item = original else {
            var created = VaultItem(content: content, requiresConfirmation: requiresConfirmation)
            created.groupID = groupID
            return created
        }
        var newContent = content
        // The editor has no passkey fields: keep the ones the item has.
        if case .login(let old) = item.content, case .login(var edited) = newContent {
            edited.passkeys = old.passkeys
            edited.trashedPasskeys = old.trashedPasskeys
            newContent = .login(edited)
        }
        item.content = newContent
        item.requiresConfirmation = requiresConfirmation
        item.groupID = groupID
        return item
    }
}
