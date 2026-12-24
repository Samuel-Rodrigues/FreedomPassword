import Foundation
import FreedomCore
import Observation
import os
import WebKit

/// The "Navegador" (docs/DESIGN.md §22): open tabs, favorites and the live pages. Tabs and favorites live in the
/// vault (`BrowserState`); private tabs only in memory. While the vault is locked nothing is shown; the pages wait in
/// memory for a few minutes, so leaving the app to read a code does not lose a half-filled form.
/// Like Mídias, it asks for the master password on top of the open vault (`isOpen`, §22.4).
@Observable
final class BrowserModel {
    /// How long the pages outlive a lock.
    static let pageLifetimeWhenLocked: Duration = .seconds(10 * 60)
    #if os(macOS)
    static let deviceName = "Mac"
    static let livePageLimit = 20
    #else
    static let deviceName = "iPhone"
    static let livePageLimit = 8
    #endif

    /// Without use for this long, it locks again (the same as Mídias).
    static let idleLimit = VaultSession.mediaIdleLimit

    /// While false no tab is chosen and no address is opened, whatever screen asks for it.
    private(set) var isOpen = false
    private(set) var state = BrowserState()
    private(set) var privateTabs: [BrowserEntry] = []
    /// The tab on screen; nil = "Nova aba" (favorites and open tabs).
    private(set) var selectedID: UUID? {
        didSet {
            guard isOpen, selectedID != oldValue else { return }
            let tab = selectedID.flatMap { id in openTabs.contains { $0.id == id } ? id : nil } // never a private one
            session.updateResume { $0.selectedTab = tab }
        }
    }
    /// "Nova aba" and the tab list show the private side.
    var isPrivate = false {
        didSet {
            if isPrivate != oldValue, let selectedID, privateTabs.contains(where: { $0.id == selectedID }) != isPrivate {
                self.selectedID = nil
            }
        }
    }
    private(set) var pages: [UUID: BrowserPage] = [:]
    /// Sites where the user turned tracker blocking off (memory only: the vault is the only place for addresses).
    private(set) var unprotectedHosts: Set<String> = []
    private(set) var saveError: String?
    let downloads: BrowserDownloads

    var searchEngine: BrowserAddress.SearchEngine {
        didSet { defaults.set(searchEngine.rawValue, forKey: Self.searchEngineKey) }
    }
    static let searchEngineKey = "browserSearchEngine"

    @ObservationIgnored private let session: VaultSession
    @ObservationIgnored private let defaults: UserDefaults
    @ObservationIgnored private let inMemoryOnly: Bool
    @ObservationIgnored private var dataVaultID: UUID?
    @ObservationIgnored private var store: WKWebsiteDataStore?
    @ObservationIgnored private var privateStore: WKWebsiteDataStore?
    @ObservationIgnored private var rules: Task<WKContentRuleList?, Never>?
    @ObservationIgnored private(set) var ruleList: WKContentRuleList?
    @ObservationIgnored private var recentlyUsed: [UUID] = []
    @ObservationIgnored private var saveTask: Task<Void, Never>?
    @ObservationIgnored private var saveDeadline = Date.distantFuture
    @ObservationIgnored private var discardTask: Task<Void, Never>?
    @ObservationIgnored private var lastUsed = Date.distantPast
    @ObservationIgnored private var idleWatch: Task<Void, Never>?

    /// - Parameter inMemoryOnly: tests and the demo vault: no cookies or cache on disk.
    init(session: VaultSession, defaults: UserDefaults = .standard, inMemoryOnly: Bool = false,
         downloadsFolder: URL = BrowserDownloads.defaultFolder) {
        downloads = BrowserDownloads(folder: downloadsFolder)
        self.session = session
        self.defaults = defaults
        self.inMemoryOnly = inMemoryOnly
        searchEngine = defaults.string(forKey: Self.searchEngineKey).flatMap(BrowserAddress.SearchEngine.init) ?? .duckDuckGo
        session.onWillLock = { [weak self] in self?.vaultWillLock() }
        session.onBrowserAccess = { [weak self] open in open ? self?.open() : self?.lock() }
        session.onRemoteBrowserChange = { [weak self] in self?.takeRemoteChanges() }
    }

    // MARK: - Reading

    var openTabs: [BrowserEntry] { state.openTabs }
    var visibleTabs: [BrowserEntry] { isPrivate ? privateTabs : openTabs }
    var favorites: [BrowserEntry] { state.liveFavorites }
    var selectedPage: BrowserPage? { selectedID.flatMap { pages[$0] } }
    /// Closed tabs and removed favorites, kept for `BrowserState.removalRetention` ("Fechadas"). Never a private tab.
    var closedTabs: [BrowserEntry] { state.closedTabs() }
    var removedFavorites: [BrowserEntry] { state.removedFavorites() }
    var canReopenTab: Bool { !closedTabs.isEmpty }

    func page(showing webView: WKWebView) -> BrowserPage? { pages.values.first { $0.webView === webView } }

    // MARK: - Lock

    /// Opens the browser with the master password (never Touch ID / Face ID).
    func unlock(password: String) async throws {
        try await session.verifyMasterPassword(password)
        guard session.isUnlocked else { throw VaultSession.SessionError.notUnlocked } // locked while checking
        open()
    }

    private func open() {
        discardTask?.cancel()
        lastUsed = .now
        isOpen = true
        idleWatch?.cancel()
        idleWatch = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(10))
                guard let self, self.isOpen else { return }
                self.lockIfIdle()
            }
        }
        #if DEBUG
        // Tests by hand: `-debugBrowserURL "site um|site dois"` with the demo vault.
        if inMemoryOnly, pages.isEmpty, let sites = defaults.string(forKey: "debugBrowserURL") {
            for site in sites.split(separator: "|") { newTab(); go(to: String(site)) }
        }
        #endif
        reopenLastTab()
    }

    /// The app was closed, or the pages waited too long: the tab that was on screen comes back. Not if another device
    /// took it to a new address: that one loads only when chosen.
    private func reopenLastTab() {
        guard selectedID == nil, !isPrivate, let id = session.resume.selectedTab,
              let entry = openTabs.first(where: { $0.id == id }), session.resume.tabs[id]?.url == entry.url else { return }
        select(id)
    }

    /// With the vault, on leaving the app (iPhone), by the button, or after `idleLimit` without use.
    func lock() {
        guard isOpen else { return }
        rememberPlaces()
        isOpen = false
        idleWatch?.cancel()
        flush()
        for page in pages.values {
            page.webView.closeAllMediaPresentations {} // a full screen video would stay over the lock
            page.webView.pauseAllMediaPlayback()
        }
        discardTask?.cancel()
        discardTask = Task { [weak self] in
            try? await Task.sleep(for: Self.pageLifetimeWhenLocked)
            guard !Task.isCancelled else { return }
            self?.discardPages()
        }
        session.menuClosed(.browser)
    }

    func lockIfIdle(now: Date = .now) {
        guard !session.opensWithMenus(.browser) else { return } // they close together (`hideMenusIfIdle`)
        if now.timeIntervalSince(lastUsed) >= Self.idleLimit { lock() }
    }

    /// The user did something in the browser.
    func noteUse() {
        lastUsed = .now
        if session.opensWithMenus(.browser) { session.noteMenuUse() }
    }

    // MARK: - Vault

    func vaultUnlocked() {
        if dataVaultID != session.vaultID {
            discardPages()
            store = nil
            dataVaultID = session.vaultID
        }
        state = session.browserState
        // A page may have moved on while the vault was locked, and its tab may have been closed elsewhere.
        dropPagesOfClosedTabs()
        for page in pages.values { pageChanged(page) }
        dropPagesMovedElsewhere()
        rememberPlaces()
    }

    private func vaultWillLock() {
        lock()
        flush() // it may have been locked already, with a change from a page since then
        state = BrowserState()
    }

    private func discardPages() {
        for page in pages.values { page.tearDown() }
        pages = [:]
        privateTabs = []
        privateStore = nil
        selectedID = nil
        isPrivate = false
        unprotectedHosts = []
        recentlyUsed = []
    }

    private func takeRemoteChanges() {
        guard session.isUnlocked else { return }
        // What this device has not saved yet is merged, not lost.
        state = session.browserState.merged(with: state)
        dropPagesOfClosedTabs()
        dropPagesMovedElsewhere()
    }

    /// Tabs another device took to a new address load it when chosen. The page on screen is left alone.
    private func dropPagesMovedElsewhere() {
        for entry in openTabs where entry.id != selectedID {
            if let recorded = pages[entry.id]?.recordedURL, recorded != entry.url { drop(entry.id) }
        }
    }

    private func dropPagesOfClosedTabs() {
        let open = Set((openTabs + privateTabs).map(\.id))
        session.updateResume(within: 1) { $0.keepTabs(open) }
        for id in pages.keys where !open.contains(id) { drop(id) }
        if let selectedID, !open.contains(selectedID) { self.selectedID = nil }
    }

    private func drop(_ id: UUID) {
        pages.removeValue(forKey: id)?.tearDown()
        recentlyUsed.removeAll { $0 == id }
    }

    // MARK: - Where the tabs were (§22.5)

    /// Stores the scroll, the back list and the videos of the page, on this device only.
    func remember(_ page: BrowserPage) {
        guard pages[page.id] === page, let place = page.place else { return }
        session.updateResume { $0.tabs[page.id] = place }
    }

    func rememberPlaces() {
        for page in pages.values { remember(page) }
    }

    // MARK: - Saving

    /// Tabs change all the time: writes are grouped, and a new title alone waits longer than a new address.
    private func scheduleSave(within seconds: TimeInterval) {
        let deadline = Date.now.addingTimeInterval(seconds)
        guard deadline < saveDeadline else { return }
        saveDeadline = deadline
        saveTask?.cancel()
        saveTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(seconds))
            guard !Task.isCancelled else { return }
            self?.flush()
        }
    }

    /// Writes pending changes now (before locking, or when the app leaves the screen).
    func flush() {
        guard saveDeadline != .distantFuture else { return }
        saveTask?.cancel()
        saveDeadline = .distantFuture
        guard session.isUnlocked else { return }
        do {
            state = try session.saveBrowserState(state)
            saveError = nil
        } catch {
            Log.app.error("Tabs not saved: \(error.localizedDescription, privacy: .public)")
            saveError = "As abas e os favoritos não foram salvos: \(error.localizedDescription)"
        }
    }

    // MARK: - Tabs

    func select(_ id: UUID) {
        guard isOpen else { return }
        noteUse()
        if let entry = privateTabs.first(where: { $0.id == id }) {
            selectedID = id
            isPrivate = true
            show(entry, isPrivate: true)
        } else if let entry = openTabs.first(where: { $0.id == id }) {
            selectedID = id
            isPrivate = false
            show(entry, isPrivate: false)
        }
    }

    /// The start page, where the next address opens a new tab.
    func newTab(isPrivate: Bool = false) {
        noteUse()
        selectedID = nil
        self.isPrivate = isPrivate
    }

    /// Address bar: goes there in this tab, or in a new one from "Nova aba".
    func go(to text: String) {
        guard let url = BrowserAddress.url(from: text, engine: searchEngine) else { return }
        open(url)
    }

    func open(_ url: URL) {
        guard isOpen else { return }
        noteUse()
        if let page = selectedPage { load(url, in: page) } else { openTab(url, isPrivate: isPrivate) }
    }

    @discardableResult
    func openTab(_ url: URL, isPrivate: Bool, inBackground: Bool = false) -> UUID? {
        guard isOpen else { return nil }
        let entry = addEntry(url: url, isPrivate: isPrivate)
        if !inBackground { select(entry.id) }
        return entry.id
    }

    private func addEntry(url: URL?, isPrivate: Bool) -> BrowserEntry {
        let siblings = isPrivate ? privateTabs : openTabs
        // Next to the tab it came from, else at the end.
        let position = siblings.firstIndex { $0.id == selectedID }
        let order: Double = if let position, position + 1 < siblings.count {
            (siblings[position].order + siblings[position + 1].order) / 2
        } else {
            (siblings.last?.order ?? 0) + 1
        }
        let entry = BrowserEntry(url: url?.absoluteString ?? "", title: url?.host() ?? "", device: Self.deviceName,
                                 order: order, changedAt: .now)
        if isPrivate {
            privateTabs.insert(entry, at: position.map { $0 + 1 } ?? privateTabs.count)
        } else {
            state.tabs.append(entry)
            scheduleSave(within: 3)
        }
        return entry
    }

    /// A window a site opened (sign-in pop-ups need the link to their opener, so WebKit's configuration is kept).
    func openPopup(configuration: WKWebViewConfiguration, from opener: BrowserPage, url: URL?) -> WKWebView? {
        guard isOpen, pages[opener.id] != nil else { return nil }
        let entry = addEntry(url: url, isPrivate: opener.isPrivate)
        let page = BrowserPage(id: entry.id, isPrivate: opener.isPrivate, configuration: configuration, model: self)
        pages[entry.id] = page
        touch(entry.id)
        if selectedID == opener.id { selectedID = entry.id }
        return page.webView
    }

    func close(_ id: UUID) {
        let siblings = privateTabs.contains { $0.id == id } ? privateTabs : openTabs
        guard let position = siblings.firstIndex(where: { $0.id == id }) else { return }
        if selectedID == id {
            let neighbor = position + 1 < siblings.count ? siblings[position + 1] : position > 0 ? siblings[position - 1] : nil
            // Only a page already open takes its place: closing a tab never loads another site.
            selectedID = neighbor.flatMap { pages[$0.id] == nil ? nil : $0.id }
        }
        if let index = privateTabs.firstIndex(where: { $0.id == id }) {
            privateTabs.remove(at: index)
        } else {
            markRemoved(id, in: \.tabs)
            session.updateResume(within: 1) { $0.tabs[id] = nil }
        }
        drop(id)
        if privateTabs.isEmpty { privateStore = nil } // its cookies go with the last private tab
    }

    /// Every tab of the side on screen (normal or private).
    func closeAll() {
        for tab in visibleTabs { close(tab.id) }
    }

    // MARK: - Closed tabs

    /// The last tab closed.
    func reopenTab() {
        if let entry = closedTabs.first { reopen(entry.id) }
    }

    /// Opens a closed tab again, on this device. It loads the address: the scroll and the videos went when it closed.
    func reopen(_ id: UUID) {
        guard isOpen, closedTabs.contains(where: { $0.id == id }) else { return }
        state.bringBack(id, in: \.tabs)
        if let index = state.tabs.firstIndex(where: { $0.id == id }) { state.tabs[index].device = Self.deviceName }
        scheduleSave(within: 1)
        select(id)
    }

    func restoreFavorite(_ id: UUID) {
        state.bringBack(id, in: \.favorites)
        scheduleSave(within: 1)
    }

    /// Forgets one closed tab or removed favorite (with its copies: the same address may have been removed before).
    func forget(_ entry: BrowserEntry) {
        state.erase([entry.id], in: \.tabs)
        if state.favorites.contains(where: { $0.id == entry.id }) {
            state.erase(Set(state.favorites.filter { $0.url == entry.url }.map(\.id)), in: \.favorites)
        }
        scheduleSave(within: 1)
    }

    /// Forgets all of them, on every device.
    func forgetClosed() {
        state.erase(Set(state.tabs.map(\.id)), in: \.tabs)
        state.erase(Set(state.favorites.map(\.id)), in: \.favorites)
        scheduleSave(within: 1)
        flush()
    }

    private func markRemoved(_ id: UUID, in list: WritableKeyPath<BrowserState, [BrowserEntry]>) {
        guard let index = state[keyPath: list].firstIndex(where: { $0.id == id }) else { return }
        state[keyPath: list][index].removedAt = .now
        state[keyPath: list][index].changedAt = .now
        scheduleSave(within: 3)
    }

    /// The page went somewhere or changed its title.
    func pageChanged(_ page: BrowserPage) {
        guard let url = page.url, url.scheme == "https" else { return }
        let address = url.absoluteString, title = page.title
        func update(_ entry: inout BrowserEntry) -> TimeInterval? {
            let moved = entry.url != address
            guard moved || (!title.isEmpty && entry.title != title) else { return nil }
            entry.url = address
            entry.title = title.isEmpty ? url.host() ?? address : title
            entry.device = Self.deviceName
            entry.changedAt = .now
            return moved ? 3 : 45
        }
        if let index = privateTabs.firstIndex(where: { $0.id == page.id }) {
            _ = update(&privateTabs[index])
            page.recordedURL = address
        } else if let index = state.tabs.firstIndex(where: { $0.id == page.id && $0.removedAt == nil }) {
            // The page stood still and another device took the tab elsewhere: that address is the newer one.
            if page.recordedURL == address, state.tabs[index].url != address { return }
            if let delay = update(&state.tabs[index]) { scheduleSave(within: delay) }
            page.recordedURL = address
        }
    }

    // MARK: - Pages

    private func show(_ entry: BrowserEntry, isPrivate: Bool) {
        touch(entry.id)
        guard pages[entry.id] == nil else { return }
        let page = BrowserPage(id: entry.id, isPrivate: isPrivate, configuration: makeConfiguration(isPrivate: isPrivate), model: self)
        page.recordedURL = entry.url
        pages[entry.id] = page
        let place = isPrivate ? nil : session.resume.tabs[entry.id]
        if let url = URL(string: entry.url) { load(url, in: page, returningTo: place?.url == entry.url ? place : nil) }
        discardLeastUsed()
    }

    private func load(_ url: URL, in page: BrowserPage, returningTo place: ResumeState.Tab? = nil) {
        page.willLoad(url, returningTo: place)
        Task {
            await prepareRules() // nothing loads before the blocker is ready
            page.load(url)
        }
    }

    private func touch(_ id: UUID) {
        recentlyUsed.removeAll { $0 == id }
        recentlyUsed.append(id)
    }

    /// Old pages leave memory and load again when chosen. Private ones stay: they exist nowhere else.
    private func discardLeastUsed() {
        for id in recentlyUsed where pages.count > Self.livePageLimit {
            guard id != selectedID, let page = pages[id], !page.isPrivate else { continue }
            remember(page)
            drop(id)
        }
    }

    private func makeConfiguration(isPrivate: Bool) -> WKWebViewConfiguration {
        let configuration = WKWebViewConfiguration()
        configuration.websiteDataStore = dataStore(isPrivate: isPrivate)
        configuration.applicationNameForUserAgent = Self.userAgentSuffix
        configuration.upgradeKnownHostsToHTTPS = true
        configuration.preferences.javaScriptCanOpenWindowsAutomatically = false
        configuration.preferences.isFraudulentWebsiteWarningEnabled = true
        configuration.preferences.isElementFullscreenEnabled = true
        configuration.mediaTypesRequiringUserActionForPlayback = .all
        #if os(iOS)
        configuration.allowsInlineMediaPlayback = true
        #endif
        TrackerReporter.install(in: configuration.userContentController, model: self)
        PageLogins.install(in: configuration.userContentController, model: self)
        UseReporter.install(in: configuration.userContentController, model: self)
        if !isPrivate { PagePlace.install(in: configuration.userContentController, model: self) }
        return configuration
    }

    /// Each vault has its own cookies and cache, apart from Safari and from other apps.
    private func dataStore(isPrivate: Bool) -> WKWebsiteDataStore {
        if isPrivate {
            let store = privateStore ?? .nonPersistent()
            privateStore = store
            return store
        }
        let store = store ?? (inMemoryOnly ? .nonPersistent() : session.vaultID.map { WKWebsiteDataStore(forIdentifier: $0) } ?? .nonPersistent())
        self.store = store
        return store
    }

    /// The same words Safari uses for this engine; without them many sites serve a reduced page.
    private static var userAgentSuffix: String {
        let system = ProcessInfo.processInfo.operatingSystemVersion
        #if os(macOS)
        let major = system.majorVersion < 26 ? system.majorVersion + 3 : system.majorVersion
        return "Version/\(major).\(system.minorVersion) Safari/605.1.15"
        #else
        return "Version/\(system.majorVersion).\(system.minorVersion) Mobile/15E148 Safari/604.1"
        #endif
    }

    // MARK: - Protection

    func prepareRules() async {
        if rules == nil {
            rules = Task {
                do {
                    return try await WKContentRuleListStore.default().compileContentRuleList(
                        forIdentifier: "trackers", encodedContentRuleList: TrackerList.contentRules())
                } catch {
                    Log.app.error("Tracker rules not compiled: \(error.localizedDescription, privacy: .public)")
                    return nil
                }
            }
        }
        ruleList = await rules?.value
    }

    func isProtected(_ url: URL?) -> Bool { !(url?.host().map(unprotectedHosts.contains) ?? false) }

    /// Tracker blocking for the site on screen, until the vault stays locked or the app closes.
    func setProtection(_ on: Bool, for page: BrowserPage) {
        guard let host = page.url?.host() else { return }
        if on { unprotectedHosts.remove(host) } else { unprotectedHosts.insert(host) }
        page.reload()
    }

    /// Signs out of every site on this device, and forgets where the pages were. Tabs, favorites and downloaded files stay.
    func clearWebsiteData() async {
        let store = dataStore(isPrivate: false)
        for page in pages.values where !page.isPrivate { drop(page.id) }
        if let selectedID, pages[selectedID] == nil { self.selectedID = nil }
        session.updateResume { $0.tabs = [:] }
        session.flushResume()
        await store.removeData(ofTypes: WKWebsiteDataStore.allWebsiteDataTypes(), modifiedSince: .distantPast)
    }

    // MARK: - Favorites

    func isFavorite(_ url: URL?) -> Bool {
        guard let address = url?.absoluteString else { return false }
        return favorites.contains { $0.url == address }
    }

    func toggleFavorite(_ page: BrowserPage) {
        guard let url = page.url, url.scheme == "https" else { return }
        let known = favorites.filter { $0.url == url.absoluteString }
        if known.isEmpty {
            let title = page.title.isEmpty ? url.host() ?? url.absoluteString : page.title
            state.favorites.append(BrowserEntry(url: url.absoluteString, title: title,
                                                order: (favorites.last?.order ?? 0) + 1, changedAt: .now))
            scheduleSave(within: 1)
        } else {
            for entry in known { removeFavorite(entry.id) }
        }
    }

    func removeFavorite(_ id: UUID) { markRemoved(id, in: \.favorites) }

    func renameFavorite(_ id: UUID, to title: String) {
        let title = title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !title.isEmpty, let index = state.favorites.firstIndex(where: { $0.id == id }), state.favorites[index].title != title else { return }
        state.favorites[index].title = title
        state.favorites[index].changedAt = .now
        scheduleSave(within: 1)
    }

    func moveFavorites(from source: IndexSet, to destination: Int) {
        var ids = favorites.map(\.id)
        let moved = source.map { ids[$0] }
        let target = destination - source.count { $0 < destination }
        ids.removeAll { moved.contains($0) }
        ids.insert(contentsOf: moved, at: target)
        for (position, id) in ids.enumerated() {
            guard let index = state.favorites.firstIndex(where: { $0.id == id }), state.favorites[index].order != Double(position) else { continue }
            state.favorites[index].order = Double(position)
            state.favorites[index].changedAt = .now
        }
        scheduleSave(within: 1)
    }
}

/// Counts trackers. WebKit blocks them without telling the app, so a small script (in a world of its own, out of the
/// page's reach) reports scripts, images and frames from the list that failed to load. It is a minimum, not a total.
private final class TrackerReporter: NSObject, WKScriptMessageHandler {
    private static let world = PageLogins.world
    private static let name = "tracker"
    private weak var model: BrowserModel?

    private init(model: BrowserModel) { self.model = model }

    static func install(in controller: WKUserContentController, model: BrowserModel) {
        controller.add(TrackerReporter(model: model), contentWorld: world, name: name)
        controller.addUserScript(WKUserScript(source: script, injectionTime: .atDocumentStart, forMainFrameOnly: false, in: world))
    }

    func userContentController(_ controller: WKUserContentController, didReceive message: WKScriptMessage) {
        guard let domain = message.body as? String, TrackerList.domains.contains(domain), let webView = message.webView else { return }
        model?.page(showing: webView)?.trackerBlocked(domain)
    }

    private static let script = """
        (() => {
          const domains = \(TrackerList.domains);
          addEventListener("error", event => {
            const address = event.target && (event.target.src || event.target.href);
            if (typeof address !== "string") return;
            let host;
            try { host = new URL(address, location.href).hostname; } catch { return; }
            const found = domains.find(domain => host === domain || host.endsWith("." + domain));
            if (found) webkit.messageHandlers.\(name).postMessage(found);
          }, true);
        })();
        """
}

/// Tells the model that the page on screen is in use, so the browser does not lock over someone reading or watching.
/// Only what the person does counts (`isTrusted`), or a video with sound: a page cannot keep the browser open alone.
private final class UseReporter: NSObject, WKScriptMessageHandler {
    private static let name = "inUse"
    private weak var model: BrowserModel?

    private init(model: BrowserModel) { self.model = model }

    static func install(in controller: WKUserContentController, model: BrowserModel) {
        controller.add(UseReporter(model: model), contentWorld: PageLogins.world, name: name)
        controller.addUserScript(WKUserScript(source: script, injectionTime: .atDocumentStart, forMainFrameOnly: false, in: PageLogins.world))
    }

    func userContentController(_ controller: WKUserContentController, didReceive message: WKScriptMessage) {
        guard let model, let webView = message.webView, model.selectedPage?.webView === webView else { return }
        model.noteUse()
    }

    private static let script = """
        (() => {
          let last = 0;
          const report = event => {
            if (!event.isTrusted || document.visibilityState !== "visible" || Date.now() - last < 5000) return;
            if (event.type === "timeupdate" && (event.target.muted || event.target.volume === 0 || event.target.paused)) return;
            last = Date.now();
            webkit.messageHandlers.\(name).postMessage(true);
          };
          for (const type of ["pointerdown", "mousemove", "wheel", "touchstart", "touchmove", "keydown", "timeupdate"]) {
            addEventListener(type, report, { capture: true, passive: true });
          }
        })();
        """
}
