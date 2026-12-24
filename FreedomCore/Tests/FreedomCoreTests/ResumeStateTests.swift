import Foundation
import Testing
@testable import FreedomCore

@Suite("Where the tabs and videos were")
struct ResumeStateTests {
    private func vault() throws -> UnlockedVault {
        try UnlockedVault.create(password: "senha", secretKey: SecretKey.generate(), iterations: Fixture.iterations)
    }

    @Test func isSealedAndOpensOnlyWithItsVault() throws {
        let vault = try vault()
        let position = try #require(ResumeState.Position(seconds: 63, duration: 120))
        let tab = ResumeState.Tab(url: "https://exemplo.com/filme", history: Data([1, 2]), scroll: 40,
                                  videos: [.init(frame: nil, index: 0, position: position)])
        let id = UUID()
        let state = ResumeState(tabs: [id: tab], selectedTab: id, media: [UUID(): position])
        let sealed = try vault.seal(state)
        #expect(sealed.range(of: Data("exemplo".utf8)) == nil)
        #expect(try vault.openResumeState(sealed) == state)
        #expect(throws: FreedomCoreError.self) { try self.vault().openResumeState(sealed) }
        #expect(throws: FreedomCoreError.self) { try vault.openResumeState(Data("lixo".utf8)) }
        #expect(throws: FreedomCoreError.self) { try vault.openAttachment(sealed, id: id) } // not interchangeable
    }

    @Test(arguments: [(2.0, 120.0), (118, 120), (120, 120), (10, .infinity), (.nan, 120), (4, 5)])
    func nothingToGoBackTo(seconds: Double, duration: Double) {
        #expect(ResumeState.Position(seconds: seconds, duration: duration) == nil)
    }

    @Test func aVideoIsKnownByFrameAndDuration() throws {
        let video = ResumeState.PageVideo(frame: nil, index: 0, position: try #require(.init(seconds: 63, duration: 120)))
        #expect(video.isSame(frame: nil, duration: 120.4))
        #expect(!video.isSame(frame: nil, duration: 15)) // the advertisement
        #expect(!video.isSame(frame: "https://a.com/p", duration: 120))
        #expect(ResumeState.frameKey("https://a.com/p/1?codigo=9#x") == "https://a.com/p/1")
        let watch = "https://m.youtube.com/watch?v=abc"
        for same in ["#x", "&ra=m", "&ra=m&pp=1#t"] { #expect(ResumeState.isSamePage(watch, watch + same)) }
        #expect(ResumeState.isSamePage(watch + "&ra=m", watch))
        for other in ["https://m.youtube.com/watch?v=abd", "https://m.youtube.com/", "https://youtube.com/watch?v=abc",
                      "http://m.youtube.com/watch?v=abc"] { #expect(!ResumeState.isSamePage(watch, other)) }
    }

    @Test func closedTabsAndHugeHistoriesAreDropped() {
        let (open, closed) = (UUID(), UUID())
        var state = ResumeState(tabs: [open: .init(url: "a"), closed: .init(url: "b")], selectedTab: closed)
        state.keepTabs([open])
        #expect(Array(state.tabs.keys) == [open] && state.selectedTab == nil)
        #expect(ResumeState.Tab(url: "a", history: Data(count: ResumeState.Tab.historyLimit + 1)).history == nil)
    }
}
