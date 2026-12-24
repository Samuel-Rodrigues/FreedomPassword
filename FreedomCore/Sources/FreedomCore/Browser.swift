import Foundation

/// A tab or a favorite of the "Navegador" (0.14). Closed or removed entries stay for a while as a mark, so a device
/// that was offline does not bring them back.
public struct BrowserEntry: Codable, Sendable, Equatable, Identifiable {
    public var id: UUID
    public var url: String
    public var title: String
    /// Where it was last opened: "Mac" or "iPhone". Empty for favorites.
    public var device: String
    /// Position in the tab bar or in the favorites; ties are sorted by ID.
    public var order: Double
    /// Last change, `removedAt` included: on two devices, the newer version of an entry wins.
    public var changedAt: Date
    public var removedAt: Date?

    public init(id: UUID = UUID(), url: String, title: String, device: String = "", order: Double, changedAt: Date) {
        self.id = id
        self.url = url
        self.title = title
        self.device = device
        self.order = order
        self.changedAt = changedAt
        self.removedAt = nil
    }

    /// Marks a change that has to win over the known version, even one from a device whose clock runs ahead.
    mutating func touch(_ now: Date) { changedAt = max(now, changedAt.addingTimeInterval(0.001)) }
}

/// Open tabs and favorites, stored as one encrypted item of the vault. Private tabs are never here.
public struct BrowserState: Codable, Sendable, Equatable {
    /// Removed entries, address and title included, are dropped after this long.
    public static let removalRetention: TimeInterval = 60 * 24 * 60 * 60

    public var tabs: [BrowserEntry]
    public var favorites: [BrowserEntry]

    public init(tabs: [BrowserEntry] = [], favorites: [BrowserEntry] = []) {
        self.tabs = tabs
        self.favorites = favorites
    }

    private enum CodingKeys: String, CodingKey { case tabs, favorites }

    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        tabs = try container.decodeIfPresent([BrowserEntry].self, forKey: .tabs) ?? []
        favorites = try container.decodeIfPresent([BrowserEntry].self, forKey: .favorites) ?? []
    }

    public var openTabs: [BrowserEntry] { Self.live(tabs) }
    public var liveFavorites: [BrowserEntry] { Self.live(favorites) }

    private static func live(_ entries: [BrowserEntry]) -> [BrowserEntry] {
        entries.filter { $0.removedAt == nil }
            .sorted { $0.order == $1.order ? $0.id.uuidString < $1.id.uuidString : $0.order < $1.order }
    }

    /// Both sides together, entry by entry. The order of the arguments does not matter, so two devices that merge
    /// the same versions end up equal.
    public func merged(with other: BrowserState) -> BrowserState {
        BrowserState(tabs: Self.merge(tabs, other.tabs), favorites: Self.merge(favorites, other.favorites))
    }

    private static func merge(_ first: [BrowserEntry], _ second: [BrowserEntry]) -> [BrowserEntry] {
        var byID: [UUID: BrowserEntry] = [:]
        for entry in first + second {
            guard let known = byID[entry.id] else {
                byID[entry.id] = entry
                continue
            }
            if wins(entry, over: known) { byID[entry.id] = entry }
        }
        return byID.values.sorted { $0.id.uuidString < $1.id.uuidString }
    }

    private static func wins(_ entry: BrowserEntry, over known: BrowserEntry) -> Bool {
        if entry.changedAt != known.changedAt { return entry.changedAt > known.changedAt }
        if (entry.removedAt != nil) != (known.removedAt != nil) { return entry.removedAt != nil }
        // Same instant, different content: any fixed rule will do.
        return (entry.url, entry.title, entry.device, entry.order) > (known.url, known.title, known.device, known.order)
    }

    // MARK: Closed tabs and removed favorites

    /// Closed tabs that can be opened again, last closed first. An erased one is only a mark, without its address.
    public func closedTabs(now: Date = .now) -> [BrowserEntry] { Self.removed(tabs, now: now) }

    /// Removed favorites that can come back, last removed first: once per address, and not if it is a favorite again.
    public func removedFavorites(now: Date = .now) -> [BrowserEntry] {
        var seen = Set(liveFavorites.map(\.url))
        return Self.removed(favorites, now: now).filter { seen.insert($0.url).inserted }
    }

    private static func removed(_ entries: [BrowserEntry], now: Date) -> [BrowserEntry] {
        entries.filter { entry in
            guard let removedAt = entry.removedAt, !entry.url.isEmpty else { return false }
            return now.timeIntervalSince(removedAt) < removalRetention
        }.sorted { ($0.removedAt ?? .distantPast, $0.id.uuidString) > ($1.removedAt ?? .distantPast, $1.id.uuidString) }
    }

    /// Opens a closed tab or brings back a favorite, at the end of its list.
    public mutating func bringBack(_ id: UUID, in list: WritableKeyPath<BrowserState, [BrowserEntry]>, now: Date = .now) {
        guard let index = self[keyPath: list].firstIndex(where: { $0.id == id && $0.removedAt != nil && !$0.url.isEmpty }) else { return }
        let last = Self.live(self[keyPath: list]).last?.order
        self[keyPath: list][index].removedAt = nil
        self[keyPath: list][index].order = (last ?? 0) + 1
        self[keyPath: list][index].touch(now)
    }

    /// Forgets the address and title of removed entries, on every device. The mark stays, so a device that still has the
    /// entry does not bring it back.
    public mutating func erase(_ ids: Set<UUID>, in list: WritableKeyPath<BrowserState, [BrowserEntry]>, now: Date = .now) {
        for index in self[keyPath: list].indices
        where ids.contains(self[keyPath: list][index].id) && self[keyPath: list][index].removedAt != nil
            && !self[keyPath: list][index].url.isEmpty {
            self[keyPath: list][index].url = ""
            self[keyPath: list][index].title = ""
            self[keyPath: list][index].touch(now)
        }
    }

    /// iCloud takes records up to 1 MB, and this one item holds every closed tab: beyond this the oldest are forgotten
    /// early (thousands of tabs).
    static let maximumHistoryBytes = 300_000
    static let maximumMarks = 2_000

    /// Without what is old enough, or too much, to keep.
    public func pruned(now: Date = .now) -> BrowserState {
        func prune(_ entries: [BrowserEntry]) -> [BrowserEntry] {
            var bytes = 0
            var kept: [UUID: BrowserEntry] = [:]
            let marks = entries.filter { $0.removedAt.map { now.timeIntervalSince($0) < Self.removalRetention } ?? false }
                .sorted { ($0.removedAt ?? .distantPast, $0.id.uuidString) > ($1.removedAt ?? .distantPast, $1.id.uuidString) }
            for var entry in marks.prefix(Self.maximumMarks) {
                bytes += entry.url.utf8.count + entry.title.utf8.count
                if bytes > Self.maximumHistoryBytes { (entry.url, entry.title) = ("", "") }
                kept[entry.id] = entry
            }
            return entries.compactMap { $0.removedAt == nil ? $0 : kept[$0.id] }
        }
        return BrowserState(tabs: prune(tabs), favorites: prune(favorites))
    }

    /// The ID of a vault's browser item. Derived from the vault, so two devices that open the browser for the first
    /// time create the same item instead of two.
    public static func itemID(vaultID: UUID) -> UUID {
        VaultItem.derivedID(vaultID: vaultID, label: "browser")
    }
}

/// What was typed in the address bar: a site or a search. Never runs `javascript:` and never opens files.
public enum BrowserAddress {
    public enum SearchEngine: String, CaseIterable, Sendable {
        case duckDuckGo, google, bing

        public var name: String {
            switch self {
            case .duckDuckGo: "DuckDuckGo"
            case .google: "Google"
            case .bing: "Bing"
            }
        }

        func url(for query: String) -> URL? {
            var components = URLComponents()
            components.scheme = "https"
            switch self {
            case .duckDuckGo: components.host = "duckduckgo.com"; components.path = "/"
            case .google: components.host = "www.google.com"; components.path = "/search"
            case .bing: components.host = "www.bing.com"; components.path = "/search"
            }
            components.queryItems = [URLQueryItem(name: "q", value: query)]
            // "+" is valid in a query but servers read it as a space.
            components.percentEncodedQuery = components.percentEncodedQuery?.replacingOccurrences(of: "+", with: "%2B")
            return components.url
        }
    }

    /// Nil only for blank text.
    public static func url(from text: String, engine: SearchEngine) -> URL? {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        return site(from: trimmed) ?? engine.url(for: trimmed)
    }

    /// The https address when the text looks like one ("exemplo.com", "http://exemplo.com/x"); nil for a search.
    static func site(from text: String) -> URL? {
        guard !text.contains(where: \.isWhitespace) else { return nil }
        let lowered = text.lowercased()
        let hasScheme = lowered.hasPrefix("https://") || lowered.hasPrefix("http://")
        guard let url = URL(string: hasScheme ? text : "https://" + text), let host = url.host(), !host.isEmpty else { return nil }
        // "ana@exemplo.com" is an e-mail, and "banco.com@golpe.net" a trick.
        guard url.user() == nil, url.password() == nil else { return nil }
        if !hasScheme {
            let labels = host.split(separator: ".", omittingEmptySubsequences: false)
            let isIPv4 = labels.count == 4 && labels.allSatisfy { UInt8($0) != nil }
            let last = labels.last ?? ""
            let isDomain = labels.count >= 2 && !labels.contains("") && last.count >= 2
                && (last.allSatisfy(\.isLetter) || last.lowercased().hasPrefix("xn--"))
            guard isIPv4 || isDomain else { return nil }
        }
        return secure(url)
    }

    /// http → https (port 80 dropped); other addresses unchanged.
    public static func secure(_ url: URL) -> URL {
        guard url.scheme?.lowercased() == "http", var components = URLComponents(url: url, resolvingAgainstBaseURL: true) else { return url }
        components.scheme = "https"
        if components.port == 80 { components.port = nil }
        return components.url ?? url
    }
}

/// Known tracking domains, blocked when a site of someone else loads them.
public enum TrackerList {
    public static let domains = [
        "2mdn.net", "adform.net", "adnxs.com", "adroll.com", "adsafeprotected.com", "adsrvr.org", "adsymptotic.com",
        "advertising.com", "agkn.com", "amazon-adsystem.com", "amplitude.com", "appsflyer.com", "atdmt.com",
        "bat.bing.com", "bidswitch.net", "bluekai.com", "bounceexchange.com", "branch.io", "casalemedia.com",
        "chartbeat.com", "chartbeat.net", "clarity.ms", "connect.facebook.net", "contextweb.com", "crazyegg.com",
        "criteo.com", "criteo.net", "crwdcntrl.net", "demdex.net", "dotomi.com", "doubleclick.net", "doubleverify.com",
        "everesttech.net", "exelator.com", "eyeota.net", "flashtalking.com", "fullstory.com", "google-analytics.com",
        "googleadservices.com", "googlesyndication.com", "googletagmanager.com", "googletagservices.com", "heapanalytics.com",
        "hotjar.com", "imrworldwide.com", "indexww.com", "kissmetrics.com", "krxd.net", "liadm.com", "lijit.com",
        "mathtag.com", "media.net", "mixpanel.com", "moatads.com", "mookie1.com", "mouseflow.com", "navdmp.com",
        "omnitagjs.com", "omtrdc.net", "openx.net", "optimizely.com", "outbrain.com", "permutive.com", "pubmatic.com",
        "quantcount.com", "quantserve.com", "rlcdn.com", "rubiconproject.com", "scorecardresearch.com", "sharethrough.com",
        "smartadserver.com", "snap.licdn.com", "ads.linkedin.com", "analytics.tiktok.com", "analytics.twitter.com",
        "static.ads-twitter.com", "taboola.com", "tailtarget.com", "tapad.com", "teads.tv", "tremorhub.com",
        "turn.com", "yieldmo.com", "zedo.com",
    ]

    /// Rules for `WKContentRuleList`: third-party loads from the list are blocked.
    public static func contentRules() throws -> String {
        let rules = domains.map { domain in
            ["trigger": ["url-filter": "^[^:]+://+([^:/]+\\.)?" + domain.replacingOccurrences(of: ".", with: "\\.") + "[:/]",
                         "load-type": ["third-party"]] as [String: Any],
             "action": ["type": "block"]] as [String: Any]
        }
        return String(decoding: try JSONSerialization.data(withJSONObject: rules), as: UTF8.self)
    }
}
