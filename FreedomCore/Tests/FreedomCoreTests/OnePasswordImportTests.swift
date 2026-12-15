import Foundation
import Testing
@testable import FreedomCore

@Suite("1Password .1pux import")
struct OnePasswordImportTests {
    /// A trimmed `export.data` in the shape 1Password 8 writes (made-up values).
    static let sample = #"""
    {"accounts":[{"attrs":{"name":"Pessoal"},"vaults":[{"attrs":{"uuid":"v1","name":"Pessoal"},"items":[
      {"uuid":"a","favIndex":1,"createdAt":1700000000,"updatedAt":1710000000,"state":"active","categoryUuid":"001",
       "details":{"loginFields":[
          {"value":"ana@exemplo.com","id":"","name":"email","fieldType":"E","designation":"username"},
          {"value":"Senha-Atual-1","id":"","name":"password","fieldType":"P","designation":"password"}],
        "notesPlain":"conta principal",
        "sections":[{"title":"","name":"s1","fields":[
          {"title":"um código","id":"TOTP_1","value":{"totp":"otpauth://totp/Banco:ana?secret=JBSWY3DPEHPK3PXP"}},
          {"title":"Pergunta secreta","id":"q","value":{"concealed":"azul"}}]}],
        "passwordHistory":[{"value":"Senha-Antiga-0","time":1705000000}]},
       "overview":{"title":"Banco","url":"https://banco.com/entrar","urls":[{"label":"","url":"https://banco.com/entrar"},{"label":"app","url":"https://app.banco.com"}]}},
      {"uuid":"b","favIndex":0,"createdAt":1700000000,"updatedAt":1700000000,"state":"active","categoryUuid":"002",
       "details":{"notesPlain":"","sections":[{"title":"","fields":[
          {"title":"titular","id":"cardholder","value":{"string":"ANA SILVA"}},
          {"title":"número","id":"ccnum","value":{"creditCardNumber":"4111111111111111"}},
          {"title":"código","id":"cvv","value":{"concealed":"123"}},
          {"title":"validade","id":"expiry","value":{"monthYear":202911}},
          {"title":"banco emissor","id":"bank","value":{"string":"Banco"}}]}]},
       "overview":{"title":"Visa"}},
      {"uuid":"c","createdAt":1700000000,"updatedAt":1700000000,"state":"active","categoryUuid":"003",
       "details":{"notesPlain":"texto da nota"},"overview":{"title":"Nota"}},
      {"uuid":"d","createdAt":1700000000,"updatedAt":1700000000,"state":"active","categoryUuid":"115",
       "details":{"notesPlain":"","sections":[{"title":"","fields":[
          {"title":"frase de recuperação","id":"seed","value":{"concealed":"palavra1 palavra2"}}]}]},
       "overview":{"title":"Carteira"}},
      {"uuid":"e","createdAt":1700000000,"updatedAt":1700000000,"state":"archived","categoryUuid":"001",
       "details":{},"overview":{"title":"Velho"}},
      {"uuid":"f","createdAt":1700000000,"updatedAt":1700000000,"state":"active","categoryUuid":"006",
       "details":{"documentAttributes":{"fileName":"rg.pdf","documentId":"doc123","decryptedSize":10}},"overview":{"title":"RG"}}
    ]}]}]}
    """#

    private func parse() throws -> OnePasswordImport.Result {
        try OnePasswordImport.parse(exportData: Data(Self.sample.utf8))
    }

    @Test func countsAndSkips() throws {
        let result = try parse()
        #expect(result.items.count == 5)
        #expect(result.archivedSkipped == 1)
        #expect(result.withFilesLeftOut == 1)
        #expect(result.count(of: .login) == 1)
        #expect(result.count(of: .card) == 1)
        #expect(result.count(of: .secureNote) == 3)
        #expect(result.vaultNames == ["Pessoal"])
        #expect(result.files.map(\.documentID) == ["doc123"])
        #expect(result.files.first?.fileName == "rg.pdf")
        #expect(result.files.first?.itemID == result.items.last?.id)
    }

    @Test func loginKeepsEverything() throws {
        let item = try #require(try parse().items.first)
        guard case .login(let login) = item.content else { Issue.record("not a login"); return }
        #expect(login.title == "Banco")
        #expect(login.username == "ana@exemplo.com")
        #expect(login.password == "Senha-Atual-1")
        #expect(login.urls == ["https://banco.com/entrar", "https://app.banco.com"])
        #expect(login.oneTimePassword.hasPrefix("otpauth://totp/"))
        #expect(login.passwordHistory.map(\.password) == ["Senha-Antiga-0"])
        #expect(login.notes.contains("conta principal"))
        #expect(login.notes.contains("Pergunta secreta: azul"))
        #expect(item.isFavorite)
        #expect(item.createdAt == Date(timeIntervalSince1970: 1_700_000_000))
    }

    @Test func cardFields() throws {
        let item = try parse().items[1]
        guard case .card(let card) = item.content else { Issue.record("not a card"); return }
        #expect(card.number == "4111111111111111")
        #expect(card.securityCode == "123")
        #expect(card.cardholderName == "ANA SILVA")
        #expect(card.expirationMonth == 11)
        #expect(card.expirationYear == 2029)
        #expect(card.notes.contains("banco emissor: Banco"))
    }

    @Test func otherCategoriesBecomeSensitiveNotes() throws {
        let item = try parse().items[3]
        guard case .secureNote(let note) = item.content else { Issue.record("not a note"); return }
        #expect(note.text.contains("Carteira de criptomoedas"))
        #expect(note.text.contains("frase de recuperação: palavra1 palavra2"))
        #expect(item.requiresConfirmation)
    }

    @Test func skipsWhatIsAlreadyThere() throws {
        let imported = try parse().items
        let existing = [VaultItem(content: .login(LoginItem(
            title: "Outro nome", username: "ANA@exemplo.com", password: "Senha-Atual-1",
            urls: ["app.banco.com", "banco.com"])))]
        let fresh = OnePasswordImport.newItems(imported + imported, existing: existing)
        #expect(fresh.count == 4)
        #expect(!fresh.contains { $0.kind == .login })
    }

    @Test func remembersEachItemsVault() throws {
        let result = try parse()
        #expect(result.vaultNameByItem.count == result.items.count)
        #expect(Set(result.vaultNameByItem.values) == ["Pessoal"])
        // An item imported earlier (other ID, same login) is matched to its 1Password vault.
        let earlier = VaultItem(content: .login(LoginItem(
            title: "Banco", username: "ana@exemplo.com", password: "Senha-Atual-1",
            urls: ["https://banco.com/entrar", "https://app.banco.com"])))
        let unrelated = VaultItem(content: .login(LoginItem(title: "Outro", username: "x", password: "y")))
        let names = OnePasswordImport.vaultNamesOfExisting([earlier, unrelated], in: result)
        #expect(names == [earlier.id: "Pessoal"])
    }

    @Test func rejectsOtherFiles() {
        #expect(throws: OnePasswordImport.ImportError.notA1PasswordExport) {
            try OnePasswordImport.parse(exportData: Data("{\"x\":1}".utf8))
        }
    }
}
