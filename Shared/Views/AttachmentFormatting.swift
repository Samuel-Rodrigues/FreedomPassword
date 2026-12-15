import Foundation
import FreedomCore
import UniformTypeIdentifiers

/// Shared wording and classification for attachments (Mac and iPhone).
nonisolated enum AttachmentFormatting {
    static func size(_ bytes: Int) -> String {
        ByteCountFormatter.string(fromByteCount: Int64(bytes), countStyle: .file)
    }

    static func detail(_ ref: AttachmentRef) -> String {
        "\(size(ref.size)) · adicionado em \(ref.createdAt.formatted(date: .numeric, time: .omitted))"
    }

    enum Kind {
        case image, pdf, text, other
    }

    static func kind(_ ref: AttachmentRef) -> Kind {
        guard let type = UTType(ref.contentType) else { return .other }
        if type.conforms(to: .image) { return .image }
        if type.conforms(to: .pdf) { return .pdf }
        if type.conforms(to: .plainText) || type.conforms(to: .json) { return .text }
        return .other
    }

    /// Short badge for non-image files ("PDF", "TXT", "ZIP"…).
    static func badge(_ ref: AttachmentRef) -> String {
        let ext = (ref.fileName as NSString).pathExtension.uppercased()
        return ext.isEmpty ? "ARQ" : String(ext.prefix(4))
    }

    static func contentType(for url: URL) -> String {
        (UTType(filenameExtension: url.pathExtension) ?? .data).identifier
    }

    static let tooLargeMessage = "O limite por anexo é 50 MB."
}
