import Foundation
import Testing
@testable import FreedomCore

@Suite("Domain matching for AutoFill")
struct DomainMatcherTests {
    @Test(arguments: [
        ("https://www.Banco.com/entrar?x=1", "banco.com"),
        ("banco.com", "banco.com"),
        ("login.banco.com:443", "login.banco.com"),
        ("http://BANCO.COM.", "banco.com"),
    ])
    func hosts(text: String, expected: String) {
        #expect(DomainMatcher.host(of: text) == expected)
    }

    @Test(arguments: ["", "   ", "localhost", "banco", "https://", "a..com"])
    func notSites(text: String) {
        #expect(DomainMatcher.host(of: text) == nil)
    }

    @Test func sameSiteAndSubdomainsMatch() {
        #expect(DomainMatcher.matches(siteHost: "banco.com", itemHost: "banco.com"))
        #expect(DomainMatcher.matches(siteHost: "login.banco.com", itemHost: "banco.com"))
        #expect(DomainMatcher.matches(siteHost: "banco.com", itemHost: "app.banco.com"))
    }

    @Test func lookalikesNeverMatch() {
        #expect(!DomainMatcher.matches(siteHost: "falsobanco.com", itemHost: "banco.com"))
        #expect(!DomainMatcher.matches(siteHost: "banco.com.golpe.net", itemHost: "banco.com"))
        #expect(!DomainMatcher.matches(siteHost: "banco.co", itemHost: "banco.com"))
        #expect(!DomainMatcher.matches(siteHost: "com", itemHost: "banco.com"))
    }

    @Test func sharedHostingOnlyMatchesExactly() {
        #expect(!DomainMatcher.matches(siteHost: "golpe.github.io", itemHost: "github.io"))
        #expect(!DomainMatcher.matches(siteHost: "github.io", itemHost: "meu.github.io"))
        #expect(!DomainMatcher.matches(siteHost: "banco.com.br", itemHost: "com.br"))
        #expect(DomainMatcher.matches(siteHost: "meu.github.io", itemHost: "meu.github.io"))
        #expect(DomainMatcher.matches(siteHost: "docs.meu.github.io", itemHost: "meu.github.io"))
        #expect(DomainMatcher.matches(siteHost: "internet.banco.com.br", itemHost: "banco.com.br"))
    }

    @Test func loginsForASite() {
        let banco = VaultItem(content: .login(LoginItem(title: "Banco", urls: ["https://www.banco.com/login"])))
        let other = VaultItem(content: .login(LoginItem(title: "Outro", urls: ["outro.com"])))
        let note = VaultItem(content: .secureNote(SecureNote(title: "banco.com")))
        #expect(DomainMatcher.logins(in: [banco, other, note], for: "https://conta.banco.com/") == [banco])
        #expect(DomainMatcher.logins(in: [banco, other, note], for: "falsobanco.com").isEmpty)
    }
}
