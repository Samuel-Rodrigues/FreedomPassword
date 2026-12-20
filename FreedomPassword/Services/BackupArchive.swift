import Foundation
import FreedomCore
import UniformTypeIdentifiers

/// The exported backup with attachments: a zip (`.fpbackup`) holding `cofre.fpvault` and `Anexos/<id>.fpanexo`, all
/// still encrypted. Older backups are a bare `.fpvault`; both are accepted.
nonisolated enum BackupArchive {
    static let fileExtension = "fpbackup"
    static var type: UTType { UTType(filenameExtension: fileExtension) ?? .zip }

    static func make(vault: Data, attachments: [(id: UUID, url: URL)]) throws -> Data {
        let manager = FileManager.default
        let work = manager.temporaryDirectory.appending(path: "fpbackup-\(UUID().uuidString)", directoryHint: .isDirectory)
        defer { try? manager.removeItem(at: work) }
        let root = work.appending(path: "Freedom Password backup", directoryHint: .isDirectory)
        let folder = root.appending(path: "Anexos", directoryHint: .isDirectory)
        try manager.createDirectory(at: folder, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        try vault.write(to: root.appending(path: "cofre.\(VaultFile.fileExtension)"))
        for attachment in attachments {
            try manager.copyItem(at: attachment.url, to: folder.appending(path: "\(attachment.id.uuidString).fpanexo"))
        }
        let zip = work.appending(path: "backup.zip")
        try ditto(["-c", "-k", "--keepParent", root.path, zip.path])
        // Mapped, not read: albums can make this big. The mapping outlives the deleted file.
        return try Data(contentsOf: zip, options: .alwaysMapped)
    }

    /// Opens either format. For a `.fpbackup`, the returned folder (temporary, still encrypted) holds the attachment
    /// files; call `cleanUp` when done.
    static func open(_ url: URL) throws -> (vault: VaultFile, attachments: URL?, cleanUp: () -> Void) {
        let data = try Data(contentsOf: url)
        if let vault = try? VaultFile.decode(from: data) { return (vault, nil, {}) }
        let manager = FileManager.default
        let work = manager.temporaryDirectory.appending(path: "fpbackup-\(UUID().uuidString)", directoryHint: .isDirectory)
        let cleanUp: () -> Void = { try? manager.removeItem(at: work) }
        do {
            try manager.createDirectory(at: work, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
            try ditto(["-x", "-k", url.path, work.path])
            let found = manager.enumerator(at: work, includingPropertiesForKeys: nil)?
                .compactMap { $0 as? URL }.first { $0.pathExtension == VaultFile.fileExtension }
            guard let vaultURL = found else { throw CocoaError(.fileReadCorruptFile) }
            let vault = try VaultFile.decode(from: Data(contentsOf: vaultURL))
            return (vault, vaultURL.deletingLastPathComponent().appending(path: "Anexos", directoryHint: .isDirectory), cleanUp)
        } catch {
            cleanUp()
            throw error
        }
    }

    private static func ditto(_ arguments: [String]) throws {
        let process = Process()
        process.executableURL = URL(filePath: "/usr/bin/ditto")
        process.arguments = arguments
        process.standardOutput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        try process.run()
        process.waitUntilExit()
        guard process.terminationStatus == 0 else { throw CocoaError(.fileWriteUnknown) }
    }
}
