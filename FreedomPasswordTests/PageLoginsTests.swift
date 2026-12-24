import Foundation
import FreedomCore
import Testing
import WebKit
@testable import FreedomPassword

/// Filling logins and codes in real pages written by the test (nothing comes from the internet).
@Suite("Navegador: filling", .serialized, .timeLimit(.minutes(1)))
@MainActor
struct PageLoginsTests {
    static let key = "JBSWY3DPEHPK3PXP"
    static let form = "<form><input id=u name=email type=email><input id=p type=password><button>Entrar</button></form>"

    private struct Setup {
        let session: VaultSession
        let browser: BrowserModel
        let page: BrowserPage
        let item: VaultItem
    }

    private func open(_ html: String, site: String = "https://site.invalid/entrar", login: String = "https://site.invalid",
                      sensitive: Bool = false) async throws -> Setup {
        let session = makeSession()
        _ = try await session.createVault(password: "senha de teste longa")
        session.finishSetup()
        let item = VaultItem(content: .login(LoginItem(title: "Site", username: "ana@example.com", password: "s'e\"n</script>ha", urls: [login],
                                                       oneTimePassword: Self.key)), requiresConfirmation: sensitive)
        try session.save(item)
        let browser = BrowserModel(session: session, defaults: UserDefaults(suiteName: "FreedomPasswordTests-\(UUID().uuidString)")!,
                                   inMemoryOnly: true)
        browser.vaultUnlocked()
        await browser.prepareRules()
        try await browser.unlock(password: "senha de teste longa")
        browser.openTab(URL(string: "https://inicio.invalid/")!, isPrivate: false)
        let page = try #require(browser.selectedPage)
        try await wait { page.failure != nil }
        try await show(html, in: page, at: site)
        return Setup(session: session, browser: browser, page: page, item: item)
    }

    private func show(_ html: String, in page: BrowserPage, at site: String) async throws {
        let title = "Pronta \(UUID().uuidString)"
        page.webView.loadHTMLString("<title>\(title)</title><body>\(html)</body>", baseURL: URL(string: site))
        try await wait { page.title == title && !page.isLoading }
    }

    private func wait(_ condition: () -> Bool) async throws {
        for _ in 0..<500 {
            if condition() { return }
            try await Task.sleep(for: .milliseconds(20))
        }
        Issue.record("timed out")
    }

    /// Read in the page's own world, as the site does.
    private func value(_ id: String, in page: BrowserPage) async throws -> String? {
        try await page.webView.callAsyncJavaScript("return String(document.getElementById(id).value)", arguments: ["id": id],
                                                   contentWorld: .page) as? String
    }

    private func fill(_ part: PageLogins.Part, _ setup: Setup, gate: ConfirmationGate = ConfirmationGate { _ in
        Issue.record("asked for a login that is not sensitive")
        return false
    }) async throws(PageLogins.Failure) {
        try await PageLogins.fill(part, of: setup.item.id, in: setup.page, session: setup.session, gate: gate)
    }

    @Test func userAndPasswordAreFilledAsWritten() async throws {
        let setup = try await open(Self.form)
        try await wait { setup.page.fields == .init(login: true, code: false) }
        #expect(PageLogins.logins(for: setup.page.url, in: setup.session).map(\.id) == [setup.item.id])
        #expect(try await value("p", in: setup.page) == "") // nothing before the tap
        try await fill(.login, setup)
        #expect(try await value("u", in: setup.page) == "ana@example.com")
        #expect(try await value("p", in: setup.page) == "s'e\"n</script>ha")
    }

    @Test(arguments: ["https://site.invalid.golpe.invalid/", "https://outrosite.invalid/"])
    func otherSitesGetNothing(site: String) async throws {
        let setup = try await open(Self.form, site: site)
        await #expect(throws: PageLogins.Failure.self) { try await fill(.login, setup) }
        #expect(try await value("p", in: setup.page) == "")
    }

    /// An http page never opens (it is sent to https), so there is no document to fill.
    @Test func httpPagesNeverOpen() async throws {
        let setup = try await open("<p>vazia</p>")
        setup.page.webView.loadHTMLString(Self.form, baseURL: URL(string: "http://site.invalid/"))
        try await wait { setup.page.failure != nil }
        #expect(await setup.page.documentHost() != nil) // still the https page from before
        await #expect(throws: PageLogins.Failure.noField) { try await fill(.login, setup) }
    }

    /// The address already names the bank while its page loads, but the page on screen is still the other one.
    @Test func theDocumentCountsNotTheAddressBeingLoaded() async throws {
        let setup = try await open(Self.form, site: "https://golpe.invalid/")
        setup.page.willLoad(URL(string: "https://site.invalid/")!)
        #expect(!PageLogins.logins(for: setup.page.url, in: setup.session).isEmpty)
        await #expect(throws: PageLogins.Failure.wrongSite) { try await fill(.login, setup) }
        #expect(try await value("p", in: setup.page) == "")
    }

    @Test func aPageSwappedDuringTheConfirmationGetsNothing() async throws {
        let setup = try await open(Self.form, sensitive: true)
        let gate = ConfirmationGate { _ in
            try? await show(Self.form, in: setup.page, at: "https://golpe.invalid/")
            return true
        }
        await #expect(throws: PageLogins.Failure.pageChanged) { try await fill(.login, setup, gate: gate) }
        #expect(try await value("p", in: setup.page) == "")
    }

    @Test func sensitiveLoginsNeedAYesAndAnOpenVault() async throws {
        let setup = try await open(Self.form, sensitive: true)
        await #expect(throws: PageLogins.Failure.cancelled) { try await fill(.login, setup, gate: ConfirmationGate { _ in false }) }
        let locking = ConfirmationGate { _ in
            setup.session.lock()
            return true
        }
        await #expect(throws: PageLogins.Failure.pageChanged) { try await fill(.login, setup, gate: locking) }
        #expect(try await value("p", in: setup.page) == "")
    }

    @Test func emailFirstScreensGetOnlyTheEmail() async throws {
        let setup = try await open("<form><input id=u type=email name=login><button>Avançar</button></form>")
        try await wait { setup.page.fields.login }
        try await fill(.login, setup)
        #expect(try await value("u", in: setup.page) == "ana@example.com")
    }

    @Test func codesGoToOneFieldOrOneBoxPerDigit() async throws {
        let setup = try await open("<form><input id=c autocomplete=one-time-code></form>")
        try await wait { setup.page.fields == .init(login: false, code: true) }
        let totp = try TOTP(parsing: Self.key)
        var valid = [totp.code(at: .now)]
        try await fill(.code, setup)
        valid.append(totp.code(at: .now)) // the period may turn meanwhile
        #expect(valid.contains(try await value("c", in: setup.page) ?? ""))

        let boxes = (0..<6).map { "<input id=c\($0) name=code\($0) maxlength=1 size=1>" }.joined()
        try await show("<form>\(boxes)</form>", in: setup.page, at: "https://site.invalid/2fa")
        try await wait { setup.page.fields.code }
        valid = [totp.code(at: .now)]
        try await fill(.code, setup)
        valid.append(totp.code(at: .now))
        var typed = ""
        for index in 0..<6 { typed += try await value("c\(index)", in: setup.page) ?? "" }
        #expect(valid.contains(typed))
    }

    @Test(arguments: ["<input name=q placeholder=Buscar>", "<form><input name=email type=email><button>Assinar novidades</button></form>",
                      "<input name=zipcode>", "<input name=cupom placeholder='Código do cupom'>",
                      "<input type=password style='display:none'>"])
    func ordinaryFieldsAreNotLogins(html: String) async throws {
        let setup = try await open(html, site: "https://site.invalid/loja")
        try await Task.sleep(for: .milliseconds(400))
        #expect(setup.page.fields.isEmpty)
    }

    @Test func fieldsThatShowUpLaterAreNoticed() async throws {
        let setup = try await open("<div id=d></div>", site: "https://site.invalid/loja")
        try await Task.sleep(for: .milliseconds(100))
        #expect(setup.page.fields.isEmpty)
        _ = try await setup.page.webView.callAsyncJavaScript(
            "document.getElementById('d').innerHTML = '<input type=password>'; return true", contentWorld: .page)
        try await wait { setup.page.fields.login }
    }

    @Test func thePageCannotReachOurScript() async throws {
        let setup = try await open(Self.form)
        let seen = try await setup.page.webView.callAsyncJavaScript(
            "return typeof freedomPassword + ' ' + typeof window.webkit?.messageHandlers?.fields", contentWorld: .page) as? String
        #expect(seen == "undefined undefined")
    }
}
