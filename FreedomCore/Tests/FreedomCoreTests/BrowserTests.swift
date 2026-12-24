import Foundation
import Testing
@testable import FreedomCore

@Suite("Navegador: tabs, favorites and addresses")
struct BrowserTests {
    private let start = Date(timeIntervalSince1970: 1_800_000_000)

    private func entry(_ url: String, id: UUID = UUID(), order: Double = 0, after seconds: TimeInterval = 0) -> BrowserEntry {
        BrowserEntry(id: id, url: url, title: url, device: "Mac", order: order, changedAt: start.addingTimeInterval(seconds))
    }

    @Test func mergeKeepsBothSidesAndTheNewestVersion() {
        let shared = UUID()
        let mac = BrowserState(tabs: [entry("https://a.example", id: shared), entry("https://mac.example", order: 1)])
        let phone = BrowserState(tabs: [entry("https://b.example", id: shared, after: 5), entry("https://phone.example", order: 2)])
        #expect(mac.merged(with: phone) == phone.merged(with: mac))
        #expect(mac.merged(with: phone).openTabs.map(\.url) == ["https://b.example", "https://mac.example", "https://phone.example"])
    }

    @Test func aTabClosedElsewhereStaysClosed() {
        let open = entry("https://a.example")
        var closed = open
        closed.removedAt = start.addingTimeInterval(10)
        closed.changedAt = start.addingTimeInterval(10)
        let merged = BrowserState(tabs: [open]).merged(with: BrowserState(tabs: [closed]))
        #expect(merged.openTabs.isEmpty)
        #expect(merged.merged(with: BrowserState(tabs: [open])).openTabs.isEmpty)
    }

    @Test func tiesMergeTheSameWayOnBothSides() {
        let id = UUID()
        let a = BrowserState(favorites: [entry("https://a.example", id: id)]), b = BrowserState(favorites: [entry("https://b.example", id: id)])
        #expect(a.merged(with: b) == b.merged(with: a))
    }

    @Test func oldRemovalMarksAreForgotten() {
        var gone = entry("https://a.example")
        gone.removedAt = start
        let state = BrowserState(tabs: [gone, entry("https://b.example")])
        #expect(state.pruned(now: start.addingTimeInterval(60)).tabs.count == 2)
        #expect(state.pruned(now: start.addingTimeInterval(BrowserState.removalRetention)).tabs.count == 1)
    }

    @Test func itemIDIsStablePerVault() {
        let vault = UUID()
        #expect(BrowserState.itemID(vaultID: vault) == BrowserState.itemID(vaultID: vault))
        #expect(BrowserState.itemID(vaultID: vault) != BrowserState.itemID(vaultID: UUID()))
    }

    @Test func addressesAreNotInClear() throws {
        let vault = try UnlockedVault.create(password: "senha de teste longa", secretKey: .generate(), iterations: 1_000)
        let item = VaultItem(content: .browser(BrowserState(tabs: [entry("https://enderecosecreto.example")])))
        let record = try vault.seal(item)
        #expect(try vault.open(record) == item)
        let file = try VaultFile(header: vault.header, items: [record]).encoded()
        #expect(file.range(of: Data("enderecosecreto".utf8)) == nil)
        #expect(!ItemKind.itemKinds.contains(.browser))
    }

    @Test func backupsDoNotOfferTheBrowserRecord() {
        let plan = BackupRestorePlan(backup: [VaultItem(content: .browser(BrowserState()))], current: [])
        #expect(plan.missing.isEmpty)
    }

    @Test(arguments: [
        ("exemplo.com", "https://exemplo.com"), ("  exemplo.com.br/a?b=1 ", "https://exemplo.com.br/a?b=1"),
        ("http://exemplo.com/x", "https://exemplo.com/x"), ("http://exemplo.com:80", "https://exemplo.com"),
        ("HTTPS://exemplo.com", "HTTPS://exemplo.com"), ("192.168.0.1", "https://192.168.0.1"),
    ])
    func sites(text: String, expected: String) {
        #expect(BrowserAddress.url(from: text, engine: .duckDuckGo)?.absoluteString == expected)
    }

    @Test(arguments: ["receita de bolo", "bolo", "ana@exemplo.com", "javascript:alert(1)", "file:///etc/passwd", "3.14",
                      "https://banco.com@golpe.net", "data:text/html,oi"])
    func everythingElseIsASearch(text: String) {
        #expect(BrowserAddress.url(from: text, engine: .duckDuckGo)?.host() == "duckduckgo.com")
    }

    @Test func searchKeepsSpecialCharacters() {
        #expect(BrowserAddress.url(from: "c++ & c#", engine: .google)?.absoluteString == "https://www.google.com/search?q=c%2B%2B%20%26%20c%23")
        #expect(BrowserAddress.url(from: "   ", engine: .bing) == nil)
    }

    @Test func trackerRulesAreValidJSON() throws {
        let rules = try JSONSerialization.jsonObject(with: Data(TrackerList.contentRules().utf8)) as? [[String: Any]]
        #expect(rules?.count == TrackerList.domains.count)
        #expect(Set(TrackerList.domains).count == TrackerList.domains.count)
    }
}
