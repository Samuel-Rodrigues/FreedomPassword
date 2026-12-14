import Foundation
import FreedomCore
import Testing
@testable import FreedomPassword

@MainActor
@Suite("Chrome extension requests")
struct BrowserRequestHandlerTests {
    typealias Request = BrowserBridge.Request

    final class Recorder {
        var copied: [(String, Bool)] = []
        var authentications = 0
        var allow = true
    }

    private func setUp() async throws -> (VaultSession, BrowserRequestHandler, Recorder, banco: VaultItem, cofre: VaultItem) {
        let session = makeSession()
        await session.load()
        _ = try await session.createVault(password: "senha mestra de teste longa")
        session.finishSetup()
        let banco = VaultItem(content: .login(LoginItem(title: "Banco", username: "ana", password: "s3nha-banco",
                                                        urls: ["https://banco.com"], oneTimePassword: "JBSWY3DPEHPK3PXP")))
        let cofre = VaultItem(content: .login(LoginItem(title: "Cripto", username: "ana", password: "s3nha-cripto",
                                                        urls: ["cripto.com"])), requiresConfirmation: true)
        try session.save(banco)
        try session.save(cofre)
        let recorder = Recorder()
        let gate = ConfirmationGate { _ in recorder.authentications += 1; return recorder.allow }
        let handler = BrowserRequestHandler(session: session, gate: gate,
                                            copy: { value, _, secret in recorder.copied.append((value, secret)) },
                                            showApp: {})
        return (session, handler, recorder, banco, cofre)
    }

    @Test func loginsForTheSiteFirstAndNeverForLookalikes() async throws {
        let (_, handler, _, banco, _) = try await setUp()
        let forSite = await handler.handle(Request(id: 1, type: .logins, url: "https://login.banco.com/entrar"))
        #expect(forSite.site == "login.banco.com")
        #expect(forSite.suggestions?.map(\.id) == [banco.id.uuidString])
        #expect(forSite.others?.count == 1)
        let lookalike = await handler.handle(Request(id: 2, type: .logins, url: "https://banco.com.golpe.net"))
        #expect(lookalike.suggestions?.isEmpty == true)
    }

    @Test func fillOnlyOnTheMatchingSite() async throws {
        let (_, handler, _, banco, _) = try await setUp()
        let right = await handler.handle(Request(id: 1, type: .fill, url: "https://banco.com/", itemID: banco.id.uuidString))
        #expect(right.credentials == .init(username: "ana", password: "s3nha-banco"))
        let wrong = await handler.handle(Request(id: 2, type: .fill, url: "https://falsobanco.com/", itemID: banco.id.uuidString))
        #expect(!wrong.ok)
        #expect(wrong.credentials == nil)
    }

    @Test func sensitiveItemsNeedConfirmation() async throws {
        let (_, handler, recorder, _, cofre) = try await setUp()
        recorder.allow = false
        let refused = await handler.handle(Request(id: 1, type: .fill, url: "https://cripto.com", itemID: cofre.id.uuidString))
        #expect(refused.credentials == nil)
        recorder.allow = true
        let allowed = await handler.handle(Request(id: 2, type: .copy, itemID: cofre.id.uuidString, field: .password))
        #expect(allowed.ok)
        #expect(recorder.copied.last?.0 == "s3nha-cripto")
        #expect(recorder.copied.last?.1 == true)
        #expect(recorder.authentications == 2)
    }

    @Test func lockedVaultAnswersNothing() async throws {
        let (session, handler, _, banco, _) = try await setUp()
        session.lock()
        let response = await handler.handle(Request(id: 1, type: .fill, url: "https://banco.com", itemID: banco.id.uuidString))
        #expect(!response.ok)
        #expect(response.state == .locked)
        #expect(response.credentials == nil)
        let logins = await handler.handle(Request(id: 2, type: .logins, url: "https://banco.com"))
        #expect(logins.suggestions == nil)
    }

    @Test func savingNewUpdatedAndUnchanged() async throws {
        let (session, handler, _, banco, _) = try await setUp()
        let same = await handler.handle(Request(id: 1, type: .checkSave, url: "https://banco.com", username: "ANA", password: "s3nha-banco"))
        #expect(same.saveOutcome == .unchanged)

        let changed = await handler.handle(Request(id: 2, type: .save, url: "https://banco.com/x", username: "ana", password: "nova"))
        #expect(changed.saveOutcome == .updated)
        guard case .login(let login) = session.item(id: banco.id)?.content else { Issue.record("missing"); return }
        #expect(login.password == "nova")
        #expect(login.passwordHistory.first?.password == "s3nha-banco")

        let new = await handler.handle(Request(id: 3, type: .save, url: "https://www.github.com/login", username: "sam", password: "p"))
        #expect(new.saveOutcome == .saved)
        #expect(session.items.contains { $0.title == "Github" })
    }

    @Test func codeComesFromTheApp() async throws {
        let (_, handler, _, banco, _) = try await setUp()
        let response = await handler.handle(Request(id: 1, type: .code, itemID: banco.id.uuidString))
        #expect(response.code?.code.count == 6)
        #expect(response.code?.period == 30)
    }

    @Test func titlesFromHosts() {
        #expect(BrowserRequestHandler.title(for: "github.com") == "Github")
        #expect(BrowserRequestHandler.title(for: "app.banco.com.br") == "Banco")
        #expect(BrowserRequestHandler.title(for: "accounts.google.com") == "Google")
    }
}
