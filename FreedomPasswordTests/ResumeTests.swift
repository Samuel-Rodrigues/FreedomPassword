import AppKit
import AVFoundation
import Foundation
import FreedomCore
import Testing
import WebKit
@testable import FreedomPassword

/// Going back to where the tabs and videos were after the app is closed (docs/DESIGN.md §22.5 and §20.5).
@Suite("Where it stopped", .serialized, .timeLimit(.minutes(2)))
@MainActor
struct ResumeTests {
    private static let password = "senha de teste longa"
    private let keys = InMemorySecretKeyStore()
    private let location = makeTemporaryLocation()

    private func create() async throws -> VaultSession {
        let session = makeSession(location: location, secretKeys: keys)
        _ = try await session.createVault(password: Self.password)
        session.finishSetup()
        return session
    }

    /// The same vault in a session of its own, as in another launch.
    private func reopen() async throws -> VaultSession {
        let session = makeSession(location: location, secretKeys: keys)
        await session.load()
        try await session.unlock(password: Self.password)
        return session
    }

    private func browser(_ session: VaultSession) async throws -> BrowserModel {
        let browser = BrowserModel(session: session, defaults: UserDefaults(suiteName: "FreedomPasswordTests-\(UUID().uuidString)")!,
                                   inMemoryOnly: true)
        browser.vaultUnlocked()
        await browser.prepareRules()
        try await browser.unlock(password: Self.password)
        return browser
    }

    private func wait(seconds: Int = 10, _ what: Comment = "timed out", _ condition: () -> Bool) async throws {
        for _ in 0..<(seconds * 50) {
            if condition() { return }
            try await Task.sleep(for: .milliseconds(20))
        }
        Issue.record(what)
    }

    private func video(_ seconds: Double, of duration: Double, frame: String? = nil) throws -> ResumeState.PageVideo {
        ResumeState.PageVideo(frame: frame, index: 0, position: try #require(.init(seconds: seconds, duration: duration)))
    }

    /// WebKit loads videos only for a page in a window. This one is out of sight.
    private func show(_ page: BrowserPage) -> NSWindow {
        let window = NSWindow(contentRect: NSRect(x: -5000, y: -5000, width: 800, height: 600), styleMask: [.borderless],
                              backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = page.webView
        window.orderBack(nil)
        return window
    }

    // MARK: - The file

    @Test func isEncryptedPrivateAndOutOfBackups() async throws {
        let session = try await create()
        let tab = UUID()
        session.updateResume { $0.tabs[tab] = .init(url: "https://segredo.invalid/", scroll: 10) }
        #expect(session.storage.readResume() == nil) // grouped
        session.lock()
        #expect(session.resume == ResumeState())
        let file = location.resumeURL
        let sealed = try Data(contentsOf: file)
        #expect(sealed.range(of: Data("segredo".utf8)) == nil)
        #expect(try FileManager.default.attributesOfItem(atPath: file.path)[.posixPermissions] as? Int == 0o600)
        #expect(try file.resourceValues(forKeys: [.isExcludedFromBackupKey]).isExcludedFromBackup == true)
        #expect(session.storage.backups().isEmpty)
        #expect(try await reopen().resume.tabs[tab]?.scroll == 10)
        try Data("lixo".utf8).write(to: file)
        #expect(try await reopen().resume == ResumeState()) // the vault still opens
    }

    // MARK: - Mídias

    @Test func aVideoGoesOnInAnotherLaunch() async throws {
        let session = try await create()
        try await session.openMedia(password: Self.password)
        let album = VaultItem(content: .mediaAlbum(MediaAlbum(title: "Viagem")))
        try session.save(album)
        let file = try await DemoVault.sampleVideo(seconds: 8)
        defer { MediaTemporary.remove(file) }
        let ref = try await session.addAttachment(to: album.id, fileName: "v.mov", contentType: "com.apple.quicktime-movie",
                                                  data: Data(contentsOf: file))
        session.noteMediaPosition(ref.id, seconds: 4, duration: 8)
        session.noteMediaPosition(UUID(), seconds: 4, duration: 8) // no such file: not kept
        session.closeMedia()
        session.noteMediaPosition(ref.id, seconds: 5, duration: 8) // closed: nothing is noted
        session.lock()

        let again = try await reopen()
        #expect(Array(again.resume.media.keys) == [ref.id])
        let seconds = try #require(again.resume.media[ref.id]).seconds
        #expect(seconds == 4)
        try await again.openMedia(password: Self.password)
        let memory = MemoryVideo(data: try await again.attachmentData(ref), contentType: ref.contentType)
        let player = AVPlayer(playerItem: AVPlayerItem(asset: memory.asset))
        #expect(await MediaVideo.move(player, to: seconds))
        #expect(abs(player.currentTime().seconds - 4) < 0.05 && player.rate == 0)
        again.noteMediaPosition(ref.id, seconds: 7.9, duration: 8) // watched to the end
        #expect(again.resume.media.isEmpty)
    }

    // MARK: - Navegador

    @Test func closingATabForgetsItsPlaceAndPrivateTabsHaveNone() async throws {
        let session = try await create()
        let browser = try await browser(session)
        let first = try #require(browser.openTab(URL(string: "https://a.invalid/")!, isPrivate: false))
        #expect(session.resume.selectedTab == first)
        session.updateResume { $0.tabs[first] = .init(url: "https://a.invalid/", scroll: 10) }
        browser.close(first)
        #expect(session.resume == ResumeState())
        browser.openTab(URL(string: "https://b.invalid/")!, isPrivate: true)
        let page = try #require(browser.selectedPage)
        page.note(video: nil, index: 0, seconds: 50, duration: 100, isPlaying: true)
        browser.remember(page)
        #expect(page.place == nil && session.resume == ResumeState())
    }

    @Test func theLastTabComesBackUnlessItMovedElsewhere() async throws {
        let session = try await create()
        let first = try await browser(session)
        let tab = try #require(first.openTab(URL(string: "https://a.invalid/")!, isPrivate: false))
        session.updateResume { $0.tabs[tab] = .init(url: "https://a.invalid/", videos: [try! video(63, of: 120)]) }
        session.lock()

        let again = try await reopen()
        let browser = try await browser(again)
        #expect(browser.selectedID == tab)
        let page = try #require(browser.selectedPage)
        try await wait { page.failure != nil } // offline, in a way: the place must not be lost
        browser.remember(page)
        #expect(again.resume.tabs[tab]?.videos == [try video(63, of: 120)])
        again.lock()
        let other = try await reopen()
        other.updateResume { $0.tabs[tab]?.url = "https://antigo.invalid/" } // the tab is not there any more
        other.lock()
        #expect(try await self.browser(reopen()).selectedID == nil)
    }

    @Test func clearingTheSitesForgetsEveryPlace() async throws {
        let session = try await create()
        let browser = try await browser(session)
        let tab = try #require(browser.openTab(URL(string: "https://a.invalid/")!, isPrivate: false))
        session.updateResume { $0.tabs[tab] = .init(url: "https://a.invalid/", scroll: 10) }
        await browser.clearWebsiteData()
        #expect(session.resume == ResumeState() && browser.openTabs.count == 1)
    }

    /// The page script with a real video, written by the test: an advertisement first, then the film.
    @Test func theFilmGoesBackAndTheAdvertisementDoesNot() async throws {
        let session = try await create()
        let browser = try await browser(session)
        browser.openTab(URL(string: "https://inicio.invalid/")!, isPrivate: false)
        let page = try #require(browser.selectedPage)
        try await wait { page.failure != nil }
        func source(_ seconds: Int) async throws -> String {
            let file = try await DemoVault.sampleVideo(seconds: seconds, side: 160)
            defer { MediaTemporary.remove(file) }
            return "data:video/mp4;base64," + (try Data(contentsOf: file).base64EncodedString())
        }
        let (ad, film) = (try await source(8), try await source(20))
        let window = show(page)
        defer { window.close() }
        page.willLoad(URL(string: "https://site.invalid/")!,
                      returningTo: .init(url: "https://site.invalid/", videos: [try video(12, of: 20)]))
        page.webView.loadHTMLString("""
            <title>Teste</title><video id=v muted preload=metadata src="\(ad)"></video>
            <script>const seen = []; v.onloadedmetadata = () => setTimeout(() => { seen.push(Math.round(v.currentTime));
              if (seen.length === 1) { v.src = "\(film)"; } else document.title = seen.join(); }, 700);</script>
            """, baseURL: URL(string: "https://site.invalid/"))
        try await wait("titles: \(page.title)") { page.title.contains(",") }
        #expect(page.title == "0,12")
        // YouTube loads the video, throws it away and loads it again to play it: it goes back both times.
        _ = try await page.webView.evaluateJavaScript("v.load(); 1")
        try await wait("titles: \(page.title)") { page.title == "0,12,12" }
        #expect(page.takeNoted() == [12])
        try await page.webView.evaluateJavaScript("v.currentTime = 7; 1")
        try await wait { page.takeNoted() == [7] }
        #expect(page.returnPoint(frame: nil, index: 0, duration: 20) == nil) // it went on: no more answers
    }

    @Test func aVideoTakenBackWaitsUntilItGoesOn() async throws {
        let browser = try await browser(create())
        browser.openTab(URL(string: "https://site.invalid/")!, isPrivate: false)
        let page = try #require(browser.selectedPage)
        func comeBack() throws {
            page.willLoad(URL(string: "https://site.invalid/")!,
                          returningTo: .init(url: "https://site.invalid/", videos: [try video(60, of: 100)]))
        }
        func note(_ seconds: Double, isPlaying: Bool) -> Double? {
            page.note(video: nil, index: 0, seconds: seconds, duration: 100, isPlaying: isPlaying)
            return page.returnPoint(frame: nil, index: 0, duration: 100)
        }
        try comeBack()
        #expect(note(60, isPlaying: false) == 60) // where we took it
        #expect(note(0, isPlaying: true) == 60) // the player started before we answered
        #expect(page.takeNoted() == [60])
        #expect(note(61, isPlaying: true) == nil && page.takeNoted() == [61])
        try comeBack()
        #expect(note(30, isPlaying: false) == nil && page.takeNoted() == [30]) // moved while paused
        try comeBack()
        #expect(note(99, isPlaying: false) == nil && page.takeNoted() == []) // over
    }

    /// Real sites, so only when asked: `TEST_RUNNER_FP_WEB_TESTS=1`.
    @Test(.enabled(if: ProcessInfo.processInfo.environment["FP_WEB_TESTS"] == "1"))
    func aRealPageGoesBackInAnotherLaunch() async throws {
        let session = try await create()
        let first = try await browser(session)
        first.go(to: "https://commons.wikimedia.org/wiki/Main_Page")
        let page = try #require(first.selectedPage)
        let window = show(page)
        defer { window.close() }
        try await wait(seconds: 30, "main page") { !page.isLoading && page.webView.backForwardList.currentItem != nil }
        first.go(to: "https://commons.wikimedia.org/wiki/File:Big_Buck_Bunny_4K.webm")
        try await wait(seconds: 40, "video page") { !page.isLoading && page.title.contains("Bunny") && page.canGoBack }
        try await page.webView.evaluateJavaScript("""
            const v = document.querySelector('video'); v.preload = 'metadata'; v.load();
            v.addEventListener('loadedmetadata', () => { v.currentTime = 95 }, { once: true }); scrollTo(0, 300); 1
            """)
        try await wait(seconds: 30, "position noted") { page.takeNoted() == [95] }
        try await Task.sleep(for: .seconds(1))
        session.lock()

        let browser = try await browser(reopen())
        let back = try #require(browser.selectedPage)
        let another = show(back)
        defer { another.close() }
        try await wait(seconds: 40, "page again") { !back.isLoading && back.title.contains("Bunny") }
        #expect(back.canGoBack)
        try await Task.sleep(for: .seconds(1))
        let scroll = try await back.webView.evaluateJavaScript("scrollY") as? Double
        #expect(scroll == 300)
        _ = try await back.webView.evaluateJavaScript("const w = document.querySelector('video'); w.preload = 'metadata'; w.load(); 1")
        try await wait(seconds: 30, "video again") { back.takeNoted() == [95] }

        // A form: WebKit's record would hold what was typed, so it is not stored.
        #expect(back.place?.history != nil)
        _ = try await back.webView.evaluateJavaScript("""
            const f = document.createElement('form'); f.method = 'post'; f.action = '/wiki/Special:Search';
            f.innerHTML = '<input name=search value=segredo123>'; document.body.append(f); f.submit(); 1
            """)
        try await wait(seconds: 30, "form") { !back.isLoading && !back.title.contains("Bunny") }
        let place = try #require(back.place)
        #expect(place.history == nil)
        #expect(try JSONEncoder().encode(place).range(of: Data("segredo123".utf8)) == nil)
    }
}

private extension BrowserPage {
    /// Seconds of the videos known now, rounded.
    func takeNoted() -> [Int] { knownVideos.map { Int($0.position.seconds.rounded()) } }
}
