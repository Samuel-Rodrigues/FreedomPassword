import CryptoKit
import Foundation

/// Where the browser tabs and the videos were, so closing the app does not lose the place. It stays on this device,
/// sealed with the vault key in a file of its own: positions change all the time and must not rewrite the vault nor
/// travel through iCloud. Private tabs are never here.
public struct ResumeState: Codable, Sendable, Equatable {
    /// A point of a video. Nil at the very start or the very end: there is nothing to go back to.
    public struct Position: Codable, Sendable, Equatable {
        /// This close to the start or to the end, the video starts over.
        public static let margin = 3.0

        public let seconds: Double
        public let duration: Double

        public init?(seconds: Double, duration: Double) {
            // A live broadcast has no duration.
            guard seconds.isFinite, duration.isFinite, seconds >= Self.margin, duration - seconds >= Self.margin else { return nil }
            self.seconds = seconds
            self.duration = duration
        }
    }

    /// A video of a page. It is recognized by the frame and the duration, so an advertisement shown first in the same
    /// player does not take the place of the film.
    public struct PageVideo: Codable, Sendable, Equatable {
        /// Address of the frame it is in (`frameKey`); nil = the page itself.
        public var frame: String?
        /// Order among the videos of that frame, to tell two of the same duration apart.
        public var index: Int
        public var position: Position

        public init(frame: String?, index: Int, position: Position) {
            self.frame = frame
            self.index = index
            self.position = position
        }

        public func isSame(frame: String?, duration: Double) -> Bool {
            self.frame == frame && abs(position.duration - duration) < 1
        }
    }

    public struct Tab: Codable, Sendable, Equatable {
        public static let videoLimit = 20
        public static let historyLimit = 1 << 20

        public var url: String
        /// WebKit's own record (back list and scroll). Nil when the tab sent a form: WebKit keeps what was sent,
        /// passwords included, and would send it again.
        public var history: Data?
        /// Used when there is no `history`.
        public var scroll: Double
        public var videos: [PageVideo]

        public init(url: String, history: Data? = nil, scroll: Double = 0, videos: [PageVideo] = []) {
            self.url = url
            self.history = history.flatMap { $0.count <= Self.historyLimit ? $0 : nil }
            self.scroll = scroll
            self.videos = videos.suffix(Self.videoLimit)
        }
    }

    public var tabs: [UUID: Tab]
    /// The tab on screen; nil = "Nova aba" or a private one.
    public var selectedTab: UUID?
    /// Videos of Mídias, by attachment.
    public var media: [UUID: Position]

    public init(tabs: [UUID: Tab] = [:], selectedTab: UUID? = nil, media: [UUID: Position] = [:]) {
        self.tabs = tabs
        self.selectedTab = selectedTab
        self.media = media
    }

    /// Without the tabs that are closed.
    public mutating func keepTabs(_ open: Set<UUID>) {
        tabs = tabs.filter { open.contains($0.key) }
        if let selectedTab, !open.contains(selectedTab) { self.selectedTab = nil }
    }

    /// Sites add and drop codes in the address of the page being shown (YouTube's "&ra=m"), so only a parameter that
    /// both have, with another value, makes another page. The part after "#" does not count.
    public static func isSamePage(_ first: String, _ second: String) -> Bool {
        if first == second { return true }
        guard let first = URLComponents(string: first), let second = URLComponents(string: second),
              first.scheme == second.scheme, first.host == second.host, first.port == second.port,
              first.percentEncodedPath == second.percentEncodedPath else { return false }
        func values(_ address: URLComponents) -> [String: [String?]] {
            Dictionary(grouping: address.percentEncodedQueryItems ?? [], by: \.name).mapValues { $0.map(\.value) }
        }
        let others = values(second)
        return values(first).allSatisfy { name, value in others[name].map { $0 == value } ?? true }
    }

    /// Players inside a page often get a new code in the address each time, so only the path counts.
    public static func frameKey(_ address: String) -> String { String(address.prefix { $0 != "#" && $0 != "?" }.prefix(2_000)) }
}

extension UnlockedVault {
    /// AES-256-GCM with the vault key; authenticated as this vault's, and as nothing else.
    public func seal(_ state: ResumeState) throws -> Data {
        guard let combined = try AES.GCM.seal(JSONEncoder().encode(state), using: vaultKey, authenticating: resumeAAD).combined else {
            throw FreedomCoreError.corruptedItem
        }
        return combined
    }

    public func openResumeState(_ sealed: Data) throws -> ResumeState {
        do {
            return try JSONDecoder().decode(ResumeState.self, from: AES.GCM.open(
                AES.GCM.SealedBox(combined: sealed), using: vaultKey, authenticating: resumeAAD))
        } catch {
            throw FreedomCoreError.corruptedItem
        }
    }

    private var resumeAAD: Data { Data("FreedomPassword/v1/resume".utf8) + header.vaultID.bytes }
}
