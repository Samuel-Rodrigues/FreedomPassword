import CryptoKit
import Foundation

/// A file attached to an item: its description, kept inside the encrypted item. The file itself is encrypted on its
/// own (`UnlockedVault.sealAttachment`) and stored next to the vault and in iCloud.
public struct AttachmentRef: Codable, Sendable, Equatable, Hashable, Identifiable {
    public var id: UUID
    public var fileName: String
    /// Uniform type identifier ("public.jpeg", "com.adobe.pdf").
    public var contentType: String
    /// Size of the original (decrypted) file, in bytes.
    public var size: Int
    public var createdAt: Date
    /// Small preview of a photo (0.11), encrypted and stored like any attachment file under this ID.
    public var thumbnailID: UUID?
    /// When the photo was taken, if the file says so (0.11).
    public var capturedAt: Date?
    /// Length of a video in seconds (0.13).
    public var duration: Double?

    /// Largest file accepted.
    public static let maximumSize = 50 * 1024 * 1024

    public init(id: UUID = UUID(), fileName: String, contentType: String, size: Int, createdAt: Date = .now,
                thumbnailID: UUID? = nil, capturedAt: Date? = nil, duration: Double? = nil) {
        self.id = id
        self.fileName = fileName
        self.contentType = contentType
        self.size = size
        self.createdAt = createdAt
        self.thumbnailID = thumbnailID
        self.capturedAt = capturedAt
        self.duration = duration
    }

    /// Every stored file this attachment owns: the original and, for photos, the preview.
    public var fileIDs: [UUID] { [id] + (thumbnailID.map { [$0] } ?? []) }
}

extension UnlockedVault {
    /// AES-256-GCM with the vault key; the vault and attachment IDs are authenticated, so a file cannot be swapped
    /// for another attachment's or another vault's.
    public func sealAttachment(_ data: Data, id: UUID) throws -> Data {
        guard data.count <= AttachmentRef.maximumSize else { throw FreedomCoreError.attachmentTooLarge }
        guard let combined = try AES.GCM.seal(data, using: vaultKey, authenticating: attachmentAAD(id)).combined else {
            throw FreedomCoreError.corruptedItem
        }
        return combined
    }

    public func openAttachment(_ sealed: Data, id: UUID) throws -> Data {
        do {
            return try AES.GCM.open(AES.GCM.SealedBox(combined: sealed), using: vaultKey, authenticating: attachmentAAD(id))
        } catch {
            throw FreedomCoreError.corruptedItem
        }
    }

    private func attachmentAAD(_ id: UUID) -> Data {
        Data("FreedomPassword/v1/attachment".utf8) + header.vaultID.bytes + id.bytes
    }
}
