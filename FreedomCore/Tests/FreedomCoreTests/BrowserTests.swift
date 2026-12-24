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

    @Test func closedTabsComeBackAndCanBeErased() {
        func closed(_ name: String, after seconds: Double) -> BrowserEntry {
            var entry = BrowserEntry(url: "https://\(name).example/", title: name, order: 1, changedAt: start.addingTimeInterval(seconds))
            entry.removedAt = entry.changedAt
            return entry
        }
        let first = closed("a", after: 1), last = closed("b", after: 2), now = start.addingTimeInterval(60)
        var state = BrowserState(tabs: [first, last], favorites: [closed("f", after: 1), closed("f", after: 3)])
        #expect(state.closedTabs(now: now).map(\.id) == [last.id, first.id])
        #expect(state.removedFavorites(now: now).count == 1) // the same address once
        #expect(state.closedTabs(now: now.addingTimeInterval(BrowserState.removalRetention)).isEmpty)

        state.bringBack(first.id, in: \.tabs, now: now)
        #expect(state.openTabs.map(\.id) == [first.id] && state.closedTabs(now: now).map(\.id) == [last.id])

        // Erased: no address left, even after meeting a device that still has it and whose clock runs ahead.
        let before = state
        var ahead = state
        ahead.tabs[1].changedAt = now.addingTimeInterval(500)
        ahead.erase([last.id, first.id], in: \.tabs, now: now)
        #expect(ahead.closedTabs(now: now).isEmpty && ahead.openTabs.count == 1)
        #expect(ahead.tabs[1].url.isEmpty && ahead.tabs[1].title.isEmpty && ahead.tabs[1].removedAt != nil)
        #expect(before.merged(with: ahead).closedTabs(now: now).isEmpty)
    }

    @Test func historyIsKeptBelowTheRecordLimit() throws {
        let tabs = (0..<5_000).map { index -> BrowserEntry in
            var entry = BrowserEntry(url: "https://example.com/" + String(repeating: "x", count: 200), title: "\(index)",
                                     device: "iPhone", order: Double(index), changedAt: start.addingTimeInterval(Double(index)))
            entry.removedAt = entry.changedAt
            return entry
        }
        let now = start.addingTimeInterval(10_000)
        let pruned = BrowserState(tabs: tabs).pruned(now: now)
        #expect(try JSONEncoder().encode(pruned).count < 900_000)
        #expect(pruned.closedTabs(now: now).count > 1_000 && pruned.closedTabs(now: now).first?.title == "4999")
        #expect(pruned.pruned(now: now) == pruned)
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
