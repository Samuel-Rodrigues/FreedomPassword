import CryptoKit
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
}

/// Open tabs and favorites, stored as one encrypted item of the vault. Private tabs are never here.
public struct BrowserState: Codable, Sendable, Equatable {
    /// Marks of removed entries are dropped after this long.
    public static let removalRetention: TimeInterval = 30 * 24 * 60 * 60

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

    /// Without the marks that are old enough to forget.
    public func pruned(now: Date = .now) -> BrowserState {
        func keep(_ entry: BrowserEntry) -> Bool {
            entry.removedAt.map { now.timeIntervalSince($0) < Self.removalRetention } ?? true
        }
        return BrowserState(tabs: tabs.filter(keep), favorites: favorites.filter(keep))
    }

    /// The ID of a vault's browser item. Derived from the vault, so two devices that open the browser for the first
    /// time create the same item instead of two.
    public static func itemID(vaultID: UUID) -> UUID {
        var bytes = Array(SHA256.hash(data: Data("FreedomPassword/v1/browser/\(vaultID.uuidString)".utf8)).prefix(16))
        bytes[6] = bytes[6] & 0x0F | 0x80 // UUID version 8 (custom)
        bytes[8] = bytes[8] & 0x3F | 0x80
        return bytes.withUnsafeBytes { UUID(uuid: $0.loadUnaligned(as: uuid_t.self)) }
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
