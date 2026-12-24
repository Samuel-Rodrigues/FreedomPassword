import Foundation
import FreedomCore
import UniformTypeIdentifiers

/// One photo and the album it is in.
nonisolated struct MediaEntry: Identifiable, Equatable, Sendable {
    let albumID: UUID
    let albumTitle: String
    let ref: AttachmentRef
    var id: UUID { ref.id }
    /// When it was taken or, if the file does not say, when it was added.
    var date: Date { ref.capturedAt ?? ref.createdAt }
}

nonisolated extension AttachmentRef {
    var isVideo: Bool { UTType(contentType)?.conforms(to: .movie) == true }

    /// "0:38", "1:02:05"; nil for photos.
    var durationText: String? {
        guard isVideo, let duration else { return nil }
        return Self.timeText(max(duration.rounded(), 1))
    }

    static func timeText(_ time: Double) -> String {
        let seconds = Int(time)
        let rest = String(format: "%02d", seconds % 60)
        return seconds < 3600 ? "\(seconds / 60):\(rest)" : "\(seconds / 3600):\(String(format: "%02d", seconds / 60 % 60)):\(rest)"
    }
}

/// "Tudo", "Fotos" or "Vídeos" in the gallery.
nonisolated enum MediaFilter: String, CaseIterable, Sendable {
    case all, photos, videos

    var title: String {
        switch self {
        case .all: "Tudo"
        case .photos: "Fotos"
        case .videos: "Vídeos"
        }
    }

    func includes(_ ref: AttachmentRef) -> Bool {
        switch self {
        case .all: true
        case .photos: !ref.isVideo
        case .videos: ref.isVideo
        }
    }
}

/// "Mídias" (docs/DESIGN.md §20): the photos of the albums, for the album grid and the gallery.
nonisolated enum MediaLibrary {
    struct Month: Identifiable, Equatable {
        let id: Date
        let title: String
        let entries: [MediaEntry]
    }

    static func albums(in items: [VaultItem]) -> [VaultItem] { items.filter { $0.kind == .mediaAlbum } }

    static func entries(of album: VaultItem) -> [MediaEntry] {
        album.attachments.map { MediaEntry(albumID: album.id, albumTitle: album.title, ref: $0) }
    }

    /// Photos of every album by month, newest first. Sensitive albums stay out unless `includingSensitive`.
    static func months(_ items: [VaultItem], includingSensitive: Bool, filter: MediaFilter = .all,
                       calendar: Calendar = .current) -> [Month] {
        let entries = albums(in: items).filter { includingSensitive || !$0.requiresConfirmation }.flatMap(entries(of:))
            .filter { filter.includes($0.ref) }
        let groups = Dictionary(grouping: entries) { entry in
            calendar.dateInterval(of: .month, for: entry.date)?.start ?? entry.date
        }
        return groups.keys.sorted(by: >).map { start in
            Month(id: start, title: title(of: start, calendar: calendar),
                  entries: groups[start, default: []].sorted { $0.date == $1.date ? $0.id.uuidString < $1.id.uuidString : $0.date > $1.date })
        }
    }

    /// "Dezembro de 2026".
    private static func title(of date: Date, calendar: Calendar) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "pt_BR")
        formatter.calendar = calendar
        formatter.timeZone = calendar.timeZone
        formatter.dateFormat = "MMMM 'de' yyyy"
        let text = formatter.string(from: date)
        return text.prefix(1).uppercased() + text.dropFirst()
    }

    /// "8 fotos e 1 vídeo", "2 vídeos", "Vazio".
    static func countText(_ refs: [AttachmentRef]) -> String {
        let videos = refs.count(where: \.isVideo), photos = refs.count - videos
        let parts = [photos == 0 ? nil : photos == 1 ? "1 foto" : "\(photos) fotos",
                     videos == 0 ? nil : videos == 1 ? "1 vídeo" : "\(videos) vídeos"].compactMap { $0 }
        return parts.isEmpty ? "Vazio" : parts.joined(separator: " e ")
    }

    /// "9 fotos · 74 MB".
    static func summary(of album: VaultItem) -> String {
        guard !album.attachments.isEmpty else { return "Nenhuma foto ou vídeo" }
        return "\(countText(album.attachments)) · \(AttachmentFormatting.size(album.attachments.reduce(0) { $0 + $1.size }))"
    }

    static let notMediaMessage = "não é uma foto nem um vídeo que este aparelho consiga abrir."
}
