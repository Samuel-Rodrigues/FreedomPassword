import Foundation
import FreedomCore
import Testing
import WebKit
@testable import FreedomPassword

/// Tabs and favorites of the "Navegador". Addresses end in `.invalid`, so nothing leaves the computer.
@Suite("Navegador")
@MainActor
struct BrowserModelTests {
    private let keys = InMemorySecretKeyStore()

    private func open() async throws -> (VaultSession, BrowserModel) {
        let session = makeSession(secretKeys: keys)
        _ = try await session.createVault(password: "senha de teste longa")
        session.finishSetup()
        let defaults = UserDefaults(suiteName: "FreedomPasswordTests-\(UUID().uuidString)")!
        let browser = BrowserModel(session: session, defaults: defaults, inMemoryOnly: true)
        browser.vaultUnlocked()
        try await browser.unlock(password: "senha de teste longa")
        return (session, browser)
    }

    private func url(_ name: String) -> URL { URL(string: "https://\(name).invalid/")! }

    /// What another device would send: the stored state, changed and sealed again.
    private func receive(_ session: VaultSession, _ change: (inout BrowserState) -> Void) throws {
        let id = BrowserState.itemID(vaultID: try #require(session.vaultID))
        var item = try #require(session.item(id: id))
        var state = session.browserState
        change(&state)
        item.content = .browser(state)
        item.modifiedAt = .now.addingTimeInterval(1)
        let header = try #require(try session.storage.load()).header
        let vaultID = try #require(session.vaultID)
        let key = try #require(try keys.load(vaultID: vaultID))
        let vault = try UnlockedVault.unlock(header: header, password: "senha de teste longa", secretKey: key)
        _ = try session.applyRemote(vault.seal(item, version: 99), localPending: false)
    }

    @Test func asksForTheMasterPassword() async throws {
        let (session, browser) = try await open()
        let tab = try #require(browser.openTab(url("a"), isPrivate: false))
        browser.lock()
        #expect(!browser.isOpen && session.isUnlocked)
        #expect(session.browserState.openTabs.count == 1) // saved on the way
        // The refusal is in the model, not only on the screens.
        browser.newTab()
        browser.select(tab)
        #expect(browser.selectedID == nil)
        #expect(browser.openTab(url("b"), isPrivate: false) == nil)
        browser.go(to: "c.invalid")
        #expect(browser.openTabs.count == 1)
        await #expect(throws: VaultSession.SessionError.wrongPassword) { try await browser.unlock(password: "outra senha") }
        #expect(!browser.isOpen)
        try await browser.unlock(password: "senha de teste longa")
        #expect(browser.isOpen)
        browser.select(tab)
        #expect(browser.selectedID == tab && browser.pages[tab] != nil) // the page waited in memory
    }

    @Test func locksWithoutUseAndWithTheVault() async throws {
        let (session, browser) = try await open()
        browser.lockIfIdle(now: .now.addingTimeInterval(BrowserModel.idleLimit - 30))
        #expect(browser.isOpen)
        browser.lockIfIdle(now: .now.addingTimeInterval(BrowserModel.idleLimit + 1))
        #expect(!browser.isOpen && session.isUnlocked)
        try await browser.unlock(password: "senha de teste longa")
        session.lock()
        #expect(!browser.isOpen)
        try await session.unlock(password: "senha de teste longa")
        browser.vaultUnlocked()
        #expect(session.isUnlocked && !browser.isOpen) // opening the vault does not open the browser
        #expect(!session.mediaIsOpen)
    }

    @Test func tabsAreStoredInTheVaultAndHiddenFromItems() async throws {
        let (session, browser) = try await open()
        browser.openTab(url("a"), isPrivate: false)
        browser.openTab(url("b"), isPrivate: false)
        browser.flush()
        #expect(session.browserState.openTabs.map(\.url) == ["https://a.invalid/", "https://b.invalid/"])
        #expect(session.items.isEmpty && session.vaultTrash.isEmpty && session.groups.isEmpty)
        #expect(session.storage.backups().isEmpty) // tabs never push useful backups out
    }

    @Test func lockingSavesAndHidesEverything() async throws {
        let (session, browser) = try await open()
        browser.openTab(url("a"), isPrivate: false) // not saved yet
        session.lock()
        #expect(browser.openTabs.isEmpty && browser.favorites.isEmpty)
        try await session.unlock(password: "senha de teste longa")
        browser.vaultUnlocked()
        #expect(browser.openTabs.map(\.url) == ["https://a.invalid/"])
        #expect(browser.selectedPage != nil) // the page waited in memory
    }

    @Test func privateTabsNeverReachTheVault() async throws {
        let (session, browser) = try await open()
        browser.openTab(url("segredo"), isPrivate: true)
        browser.flush()
        #expect(browser.privateTabs.count == 1 && browser.openTabs.isEmpty)
        #expect(session.browserState == BrowserState())
        let page = try #require(browser.selectedPage)
        #expect(!page.webView.configuration.websiteDataStore.isPersistent)
        browser.close(page.id)
        #expect(!browser.canReopenTab)
    }

    @Test func aTabClosedOnAnotherDeviceClosesHere() async throws {
        let (session, browser) = try await open()
        let id = try #require(browser.openTab(url("a"), isPrivate: false))
        browser.flush()
        try receive(session) { state in
            state.tabs[0].removedAt = .now
            state.tabs[0].changedAt = .now.addingTimeInterval(1)
        }
        #expect(browser.openTabs.isEmpty && browser.pages[id] == nil && browser.selectedID == nil)
    }

    @Test func aTabMovedOnAnotherDeviceIsNotTakenBack() async throws {
        let (session, browser) = try await open()
        let first = try #require(browser.openTab(url("a"), isPrivate: false))
        browser.openTab(url("b"), isPrivate: false)
        let page = try #require(browser.pages[first])
        browser.flush()
        try receive(session) { state in
            let index = state.tabs.firstIndex { $0.id == first }!
            state.tabs[index].url = "https://novo.invalid/"
            state.tabs[index].changedAt = .now.addingTimeInterval(1)
        }
        browser.pageChanged(page)
        #expect(browser.openTabs.first { $0.id == first }?.url == "https://novo.invalid/")
        #expect(browser.pages[first] == nil) // loads the new address when chosen
    }

    @Test func unsavedTabsSurviveARemoteChange() async throws {
        let (session, browser) = try await open()
        browser.openTab(url("a"), isPrivate: false)
        browser.flush()
        browser.openTab(url("b"), isPrivate: false)
        try receive(session) { $0.tabs.append(BrowserEntry(url: "https://c.invalid/", title: "c", device: "iPhone", order: 9, changedAt: .now)) }
        #expect(Set(browser.openTabs.map(\.url)) == ["https://a.invalid/", "https://b.invalid/", "https://c.invalid/"])
        browser.flush()
        #expect(session.browserState.openTabs.count == 3)
    }

    @Test func deletingTheRecordInICloudDoesNotCloseTheTabs() async throws {
        let (session, browser) = try await open()
        browser.openTab(url("a"), isPrivate: false)
        browser.flush()
        let id = BrowserState.itemID(vaultID: try #require(session.vaultID))
        var sent = 0
        session.onLocalChange = { _ in sent += 1 }
        try session.applyRemoteDeletion(id: id)
        #expect(session.browserState.openTabs.count == 1 && sent == 1)
        #expect(session.item(id: id)?.isInTrash == false)
    }

    @Test func conflictsKeepTabsOfBothSides() {
        let date = Date(timeIntervalSince1970: 1_800_000_000)
        func item(_ address: String) -> VaultItem {
            VaultItem(content: .browser(BrowserState(tabs: [BrowserEntry(url: address, title: address, order: 0, changedAt: date)])),
                      id: UUID(uuidString: "11111111-1111-1111-1111-111111111111")!, createdAt: date)
        }
        let outcome = SyncMerge.resolve(local: item("https://mac.invalid"), remote: item("https://phone.invalid"))
        guard case .browser(let state) = outcome.item.content else { Issue.record("not a browser item"); return }
        #expect(state.openTabs.count == 2 && outcome.needsUpload)
    }

    @Test func closingAndReopening() async throws {
        let (_, browser) = try await open()
        browser.openTab(url("a"), isPrivate: false)
        let second = try #require(browser.openTab(url("b"), isPrivate: false))
        browser.close(second)
        #expect(browser.openTabs.map(\.url) == ["https://a.invalid/"])
        #expect(browser.selectedPage?.url == url("a"))
        browser.reopenTab()
        #expect(browser.openTabs.map(\.url) == ["https://a.invalid/", "https://b.invalid/"])
        browser.closeAll()
        #expect(browser.openTabs.isEmpty && browser.selectedID == nil)
    }

    @Test func closedTabsStayAndPrivateOnesNever() async throws {
        let (session, browser) = try await open()
        let tab = try #require(browser.openTab(url("a"), isPrivate: false))
        let hidden = try #require(browser.openTab(url("segredo"), isPrivate: true))
        browser.close(hidden)
        browser.close(tab)
        browser.flush()
        #expect(browser.closedTabs.map(\.url) == ["https://a.invalid/"])
        #expect(session.browserState.closedTabs().map(\.id) == [tab])
        // Still there after the vault locks.
        session.lock()
        #expect(browser.closedTabs.isEmpty)
        try await session.unlock(password: "senha de teste longa")
        browser.vaultUnlocked()
        browser.reopen(tab)
        #expect(browser.openTabs.isEmpty) // the browser is locked
        try await browser.unlock(password: "senha de teste longa")
        browser.reopen(tab)
        #expect(browser.selectedID == tab && browser.closedTabs.isEmpty)

        browser.toggleFavorite(try #require(browser.selectedPage))
        let favorite = try #require(browser.favorites.first)
        browser.removeFavorite(favorite.id)
        #expect(browser.removedFavorites.map(\.id) == [favorite.id])
        browser.restoreFavorite(favorite.id)
        #expect(browser.favorites.map(\.id) == [favorite.id] && browser.removedFavorites.isEmpty)

        browser.removeFavorite(favorite.id)
        browser.close(tab)
        browser.forgetClosed()
        let stored = session.browserState
        #expect(browser.closedTabs.isEmpty && browser.removedFavorites.isEmpty && !browser.canReopenTab)
        #expect((stored.tabs + stored.favorites).allSatisfy { $0.url.isEmpty && $0.title.isEmpty })
    }

    @Test func favorites() async throws {
        let (session, browser) = try await open()
        for name in ["a", "b", "c"] {
            browser.openTab(url(name), isPrivate: false)
            browser.toggleFavorite(try #require(browser.selectedPage))
        }
        #expect(browser.isFavorite(url("a")))
        browser.moveFavorites(from: [0], to: 3)
        browser.renameFavorite(try #require(browser.favorites.first).id, to: "  Banco ")
        browser.toggleFavorite(try #require(browser.selectedPage)) // c: off again
        browser.flush()
        #expect(session.browserState.liveFavorites.map(\.url) == ["https://b.invalid/", "https://a.invalid/"])
        #expect(session.browserState.liveFavorites.first?.title == "Banco")
    }

    @Test func webKitAcceptsTheTrackerRules() async throws {
        let (_, browser) = try await open()
        await browser.prepareRules()
        #expect(browser.ruleList != nil)
    }

    @Test(arguments: [("nota.pdf", "nota.pdf"), ("../../.zshrc", "zshrc"), ("a\\b\\c.txt", "c.txt"), ("..", "arquivo"), ("", "arquivo")])
    func downloadNamesStayInTheFolder(suggested: String, expected: String) {
        #expect(BrowserDownloads.safeName(suggested) == expected)
    }

    @Test func downloadsNeverReplaceAFile() throws {
        let folder = FileManager.default.temporaryDirectory.appending(path: "FreedomPasswordTests-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        try Data().write(to: folder.appending(path: "nota.pdf"))
        #expect(BrowserDownloads.freeURL(for: "nota.pdf", in: folder).lastPathComponent == "nota 2.pdf")
    }

    @Test func unsentRecordsAreKeptAndOldStateFilesStillLoad() throws {
        let old = Data(#"{"zoneName":"z","systemFields":{}}"#.utf8)
        var file = try JSONDecoder().decode(SyncStateFile.self, from: old)
        #expect(file.unsentSaves == nil)
        file.unsentSaves = ["a"]
        #expect(try JSONDecoder().decode(SyncStateFile.self, from: JSONEncoder().encode(file)).unsentSaves == ["a"])
    }
}
