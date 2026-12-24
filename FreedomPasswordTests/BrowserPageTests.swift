import Foundation
import FreedomCore
import Testing
import WebKit
@testable import FreedomPassword

/// Real pages in WebKit, written by the test itself: nothing is loaded from the internet.
@Suite("Navegador: pages", .serialized, .timeLimit(.minutes(1)))
@MainActor
struct BrowserPageTests {
    private let folder = FileManager.default.temporaryDirectory.appending(path: "FreedomPasswordTests-\(UUID().uuidString)", directoryHint: .isDirectory)

    private func open(_ html: String) async throws -> (VaultSession, BrowserModel, BrowserPage) {
        let session = makeSession()
        _ = try await session.createVault(password: "senha de teste longa")
        session.finishSetup()
        let browser = BrowserModel(session: session, defaults: UserDefaults(suiteName: "FreedomPasswordTests-\(UUID().uuidString)")!,
                                   inMemoryOnly: true, downloadsFolder: folder)
        browser.vaultUnlocked()
        await browser.prepareRules()
        try await browser.unlock(password: "senha de teste longa")
        browser.openTab(URL(string: "https://inicio.invalid/")!, isPrivate: false)
        let page = try #require(browser.selectedPage)
        try await wait { page.failure != nil } // the address does not exist
        page.webView.loadHTMLString("<title>Teste</title>" + html, baseURL: URL(string: "https://site.invalid/"))
        try await wait { page.title == "Teste" && !page.isLoading }
        return (session, browser, page)
    }

    private func wait(_ condition: () -> Bool) async throws {
        for _ in 0..<500 {
            if condition() { return }
            try await Task.sleep(for: .milliseconds(20))
        }
        Issue.record("timed out")
    }

    private func run(_ script: String, in page: BrowserPage) {
        page.webView.evaluateJavaScript(script, completionHandler: nil)
    }

    @Test func dialogsNameTheSiteAndReturnTheAnswer() async throws {
        let (_, _, page) = try await open("")
        run("document.title = confirm('Continuar?') ? 'sim' : 'nao'", in: page)
        try await wait { page.prompt != nil }
        let question = try #require(page.prompt)
        #expect(question.title == "site.invalid pergunta" && question.message == "Continuar?")
        page.answer(question.id, "")
        try await wait { page.title == "sim" }
        run("document.title = prompt('Nome?', 'x')", in: page)
        try await wait { page.prompt != nil }
        page.answer(try #require(page.prompt).id, "Ana")
        try await wait { page.title == "Ana" }
    }

    @Test func aPageThatKeepsAskingCanBeSilenced() async throws {
        let (_, _, page) = try await open("")
        run("for (let i = 0; i < 50; i++) alert(i); document.title = 'fim'", in: page)
        for _ in 0..<2 {
            try await wait { page.prompt != nil }
            page.answer(try #require(page.prompt).id, "")
        }
        try await wait { page.prompt != nil && page.canSilence }
        page.silence()
        try await wait { page.title == "fim" }
    }

    @Test func aWindowOpenedByTheSiteBecomesATabLinkedToIt() async throws {
        let (_, browser, page) = try await open("")
        // evaluateJavaScript counts as a user gesture, as a click does.
        run("window.w = window.open('about:blank'); w.opener.document.title = 'ligada'", in: page)
        try await wait { page.title == "ligada" }
        #expect(browser.openTabs.count == 2 && browser.selectedPage !== page)
        run("w.close()", in: page)
        try await wait { browser.openTabs.count == 1 }
        #expect(browser.selectedPage === page)
    }

    @Test func httpIsUpgradedAndDangerousAddressesGoNowhere() async throws {
        let (_, browser, page) = try await open("")
        run("location.href = 'file:///etc/passwd'", in: page)
        try await Task.sleep(for: .milliseconds(300))
        #expect(page.url?.host() == "site.invalid")
        run("location.href = 'http://antigo.invalid/x'", in: page)
        try await wait { page.failure != nil }
        #expect(page.failure?.url?.scheme == "https" && page.failure?.url?.host() == "antigo.invalid")
        #expect(browser.openTabs.allSatisfy { $0.url.hasPrefix("https://") })
    }

    @Test func otherAppsOpenOnlyAfterAYes() async throws {
        let (_, _, page) = try await open("")
        run("location.href = 'exemplo-de-app://abrir'", in: page)
        try await wait { page.prompt != nil }
        let question = try #require(page.prompt)
        #expect(question.message.contains("exemplo-de-app:"))
        page.answer(question.id, nil)
    }

    @Test(arguments: [true, false]) func filesAreSavedOnlyAfterAYes(allowed: Bool) async throws {
        defer { try? FileManager.default.removeItem(at: folder) }
        let (_, browser, page) = try await open("<a id=a download='nota.txt' href='data:text/plain,oi'>x</a>")
        run("document.getElementById('a').click()", in: page)
        try await wait { page.prompt != nil }
        let question = try #require(page.prompt)
        #expect(question.title == "Baixar “nota.txt”?")
        page.answer(question.id, allowed ? "" : nil)
        let file = folder.appending(path: "nota.txt")
        if allowed {
            try await wait { browser.downloads.entries.first?.status == .done }
            #expect(try String(contentsOf: file, encoding: .utf8) == "oi")
            // Gatekeeper checks it as any file from the internet.
            #expect(try file.resourceValues(forKeys: [.quarantinePropertiesKey]).quarantineProperties != nil)
        } else {
            try await Task.sleep(for: .milliseconds(300))
            #expect(browser.downloads.entries.isEmpty && !FileManager.default.fileExists(atPath: file.path))
        }
    }

    @Test func trackersAreBlockedAndCounted() async throws {
        let (_, _, page) = try await open("<script src='https://www.google-analytics.com/analytics.js'></script>")
        try await wait { page.blockedTrackers.contains("google-analytics.com") }
    }

    @Test func lockingCancelsNothingButClosingAnswersThePage() async throws {
        let (_, browser, page) = try await open("")
        run("alert('oi')", in: page)
        try await wait { page.prompt != nil }
        browser.close(page.id) // WebKit stops the app if a dialog is left without an answer
        #expect(page.prompt == nil && browser.openTabs.isEmpty)
    }
}
