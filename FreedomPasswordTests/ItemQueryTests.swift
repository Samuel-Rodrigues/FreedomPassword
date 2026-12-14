import Foundation
import FreedomCore
import Testing
@testable import FreedomPassword

@Suite("Item list query and formatting")
struct ItemQueryTests {
    let banco = VaultItem.login("Banco Exemplo", username: "samuel@example.com", password: "segredo",
                                urls: ["https://banco.example.com"])
    let correio = VaultItem.login("Correio", username: "samuel", urls: ["mail.example.org"])
    let wifi = VaultItem(content: .secureNote(SecureNote(title: "Wi-Fi de casa", text: "rede Casa\nsenha abacaxi")),
                         isFavorite: true)
    let cartao = VaultItem(content: .card(CardItem(title: "Cartão Viagem", cardholderName: "SAMUEL R",
                                                   number: "4111111111111111")))

    var all: [VaultItem] { [wifi, correio, cartao, banco] }

    @Test func sidebarFilters() {
        #expect(ItemQuery.results(all, selection: .all, search: "", order: .name).count == 4)
        #expect(ItemQuery.results(all, selection: .favorites, search: "", order: .name) == [wifi])
        #expect(ItemQuery.results(all, selection: .kind(.login), search: "", order: .name) == [banco, correio])
        #expect(ItemQuery.count(all, in: .kind(.card)) == 1)
    }

    @Test func nameOrderIgnoresCaseAndAccents() {
        #expect(ItemQuery.results(all, selection: .all, search: "", order: .name).map(\.title)
                == ["Banco Exemplo", "Cartão Viagem", "Correio", "Wi-Fi de casa"])
    }

    @Test func modifiedOrderIsNewestFirst() {
        var old = banco
        old.modifiedAt = .distantPast
        var new = correio
        new.modifiedAt = .now
        #expect(ItemQuery.results([old, new], selection: .all, search: "", order: .modified) == [new, old])
    }

    @Test func searchLooksAtTitleUsernameAndSites() {
        #expect(ItemQuery.results(all, selection: .all, search: "banco", order: .name) == [banco])
        #expect(ItemQuery.results(all, selection: .all, search: "mail.example", order: .name) == [correio])
        #expect(ItemQuery.results(all, selection: .all, search: "SAMUEL", order: .name) == [banco, cartao, correio])
        #expect(ItemQuery.results(all, selection: .all, search: "cartao", order: .name) == [cartao]) // accents ignored
        #expect(ItemQuery.results(all, selection: .all, search: "samuel banco", order: .name) == [banco]) // every term must match
    }

    @Test func secretsAreNotSearchable() {
        #expect(ItemQuery.results(all, selection: .all, search: "segredo", order: .name).isEmpty)
        #expect(ItemQuery.results(all, selection: .all, search: "abacaxi", order: .name).isEmpty)
        #expect(ItemQuery.results(all, selection: .all, search: "4111", order: .name).isEmpty)
    }

    @Test func subtitles() {
        #expect(ItemFormatting.subtitle(of: banco) == "samuel@example.com")
        #expect(ItemFormatting.subtitle(of: wifi) == "rede Casa")
        #expect(ItemFormatting.subtitle(of: cartao) == "•••• 1111")
        #expect(ItemFormatting.subtitle(of: .login("Sem usuário", urls: ["https://www.loja.example/entrar"])) == "loja.example")
    }

    @Test func cardFormatting() {
        #expect(ItemFormatting.groupedCardNumber("4111111111111111") == "4111 1111 1111 1111")
        #expect(ItemFormatting.groupedCardNumber("378282246310005") == "3782 8224 6310 005")
        #expect(ItemFormatting.cardDigits("4111 1111-1111 1111") == "4111111111111111")
        #expect(ItemFormatting.maskedCardNumber("12") == "••••")
        #expect(ItemFormatting.expiration(month: 7, year: 2031) == "07/2031")
        #expect(ItemFormatting.expiration(month: nil, year: nil) == nil)
    }

    @Test func urlNormalization() {
        #expect(ItemFormatting.normalizedURL(" exemplo.com ") == "https://exemplo.com")
        #expect(ItemFormatting.normalizedURL("http://exemplo.com") == "http://exemplo.com")
        #expect(ItemFormatting.domain(of: "https://www.exemplo.com/a") == "exemplo.com")
    }
}
