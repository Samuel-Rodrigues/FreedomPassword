import Foundation
import FreedomCore

/// One photo and the album it is in.
nonisolated struct MediaEntry: Identifiable, Equatable, Sendable {
    let albumID: UUID
    let albumTitle: String
    let ref: AttachmentRef
    var id: UUID { ref.id }
    /// When it was taken or, if the file does not say, when it was added.
    var date: Date { ref.capturedAt ?? ref.createdAt }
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
    static func months(_ items: [VaultItem], includingSensitive: Bool, calendar: Calendar = .current) -> [Month] {
        let entries = albums(in: items).filter { includingSensitive || !$0.requiresConfirmation }.flatMap(entries(of:))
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

    static func countText(_ count: Int) -> String {
        switch count {
        case 0: "Vazio"
        case 1: "1 foto"
        default: "\(count) fotos"
        }
    }

    /// "9 fotos · 74 MB".
    static func summary(of album: VaultItem) -> String {
        guard !album.attachments.isEmpty else { return "Nenhuma foto" }
        return "\(countText(album.attachments.count)) · \(AttachmentFormatting.size(album.attachments.reduce(0) { $0 + $1.size }))"
    }

    static let notAPhotoMessage = "não é uma foto. Por enquanto, os álbuns guardam só fotos."
}
