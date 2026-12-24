import Foundation
import FreedomCore

/// Where the vault and its companions live: a "Freedom Password" folder in the App Group container shared with the
/// AutoFill extension (iPhone and Mac). Before 0.5 the Mac kept it in `~/Library/Application Support/Freedom Password/`.
nonisolated struct VaultLocation: Sendable {
    let directory: URL

    var vaultURL: URL { directory.appending(path: "cofre.\(VaultFile.fileExtension)") }
    var backupsDirectory: URL { directory.appending(path: "Backups", directoryHint: .isDirectory) }
    /// Touch ID record: a Secure Enclave key blob plus the unlock key sealed to it (useless on any other Mac).
    var biometricURL: URL { directory.appending(path: "touchid.json") }
    /// Items the AutoFill extension made (new passkeys), sealed with the vault key, waiting for the app to take them
    /// into the vault. The extension never writes `cofre.fpvault` itself.
    var inboxURL: URL { directory.appending(path: "entrada.json") }
    /// Where the tabs and videos were (`ResumeState`), sealed with the vault key. This device only.
    var resumeURL: URL { directory.appending(path: "continuar.fpestado") }
    /// Encrypted attachment files (`<id>.fpanexo`), one per attachment.
    var attachmentsDirectory: URL { directory.appending(path: "Anexos", directoryHint: .isDirectory) }
    /// Files of attachments whose item was deleted for good from iCloud, kept 60 days (like the copies of the vault
    /// taken before such deletions).
    var deletedAttachmentsDirectory: URL { attachmentsDirectory.appending(path: "Apagados", directoryHint: .isDirectory) }
    func attachmentURL(_ id: UUID) -> URL { attachmentsDirectory.appending(path: "\(id.uuidString).fpanexo") }

    /// App Group shared with the AutoFill extension. On the Mac it carries the team prefix, which works with
    /// Developer ID signing (`$(TeamIdentifierPrefix)com.samuelrodrigues.FreedomPassword` in the entitlements).
    #if os(iOS)
    static let appGroup = "group.com.samuelrodrigues.FreedomPassword"
    #else
    static let appGroup = "UD9LSJAYDC.com.samuelrodrigues.FreedomPassword"
    #endif

    static var standard: VaultLocation {
        if let group = FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: appGroup) {
            #if DEBUG
            // Debug only: lets the AutoFill extension (which takes no launch arguments) open a test vault in the
            // shared folder. Set with `defaults write <group container>/Library/Preferences/<group> debugVaultSubfolder <name>`.
            if let test = UserDefaults(suiteName: appGroup)?.string(forKey: "debugVaultSubfolder"), !test.isEmpty,
               !test.contains("/"), test != "Freedom Password" {
                return VaultLocation(directory: group.appending(path: test, directoryHint: .isDirectory))
            }
            #endif
            return VaultLocation(directory: group.appending(path: "Freedom Password", directoryHint: .isDirectory))
        }
        return legacyMac
    }

    /// The Mac's folder before 0.5. It stays in place after the move, as a copy of the vault from that day.
    static var legacyMac: VaultLocation {
        let support = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        return VaultLocation(directory: support.appending(path: "Freedom Password", directoryHint: .isDirectory))
    }
}

/// Moves the Mac vault into the shared container once (0.5): copies everything, checks the copy byte for byte and
/// only then uses it. The old folder is left untouched.
nonisolated enum VaultMigration {
    enum Outcome: Equatable {
        case nothingToDo
        case copied
    }

    static func copyIfNeeded(from old: VaultLocation, to new: VaultLocation) throws -> Outcome {
        let manager = FileManager.default
        guard old.directory.standardizedFileURL != new.directory.standardizedFileURL,
              manager.fileExists(atPath: old.vaultURL.path),
              !manager.fileExists(atPath: new.vaultURL.path) else { return .nothingToDo }
        let staging = new.directory.deletingLastPathComponent()
            .appending(path: "Freedom Password.copiando", directoryHint: .isDirectory)
        try? manager.removeItem(at: staging)
        try manager.createDirectory(at: staging.deletingLastPathComponent(), withIntermediateDirectories: true)
        try manager.copyItem(at: old.directory, to: staging)
        let copied = VaultLocation(directory: staging)
        guard try Data(contentsOf: copied.vaultURL) == Data(contentsOf: old.vaultURL),
              (try? VaultFile.decode(from: Data(contentsOf: copied.vaultURL))) != nil else {
            try? manager.removeItem(at: staging)
            throw CocoaError(.fileWriteUnknown)
        }
        try manager.setAttributes([.posixPermissions: 0o700], ofItemAtPath: staging.path)
        if manager.fileExists(atPath: new.directory.path) {
            // An empty folder left by an earlier run (no vault in it): replace it.
            try manager.removeItem(at: new.directory)
        }
        try manager.moveItem(at: staging, to: new.directory)
        return .copied
    }
}

/// Reads and writes `cofre.fpvault`, keeping rotating backups of the previous versions.
nonisolated struct VaultStorage: Sendable {
    static let defaultBackupsToKeep = 10
    /// At most one backup per interval, so a burst of edits does not push every older backup out.
    static let backupInterval: TimeInterval = 10 * 60

    let location: VaultLocation

    var vaultExists: Bool { FileManager.default.fileExists(atPath: location.vaultURL.path) }

    /// The vault on disk, or nil before the setup wizard ran.
    func load() throws -> VaultFile? {
        guard vaultExists else { return nil }
        return try VaultFile.decode(from: Data(contentsOf: location.vaultURL))
    }

    /// Writes atomically (temporary file + rename), backing up the version it replaces first.
    func save(_ file: VaultFile, keepingBackups backupsToKeep: Int, now: Date = .now) throws {
        try makeDirectory(location.directory)
        if vaultExists, backupsToKeep > 0 {
            try backUpCurrentVaultIfDue(now: now)
            try pruneBackups(keeping: backupsToKeep)
        }
        #if os(iOS)
        // Readable only while the iPhone is unlocked.
        try file.encoded().write(to: location.vaultURL, options: [.atomic, .completeFileProtection])
        #else
        try file.encoded().write(to: location.vaultURL, options: .atomic)
        #endif
        try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: location.vaultURL.path)
    }

    // MARK: - Where the tabs and videos were (already encrypted)

    func readResume() -> Data? { try? Data(contentsOf: location.resumeURL) }

    func writeResume(_ sealed: Data) throws {
        try makeDirectory(location.directory)
        var url = location.resumeURL
        #if os(iOS)
        try sealed.write(to: url, options: [.atomic, .completeFileProtection])
        #else
        try sealed.write(to: url, options: .atomic)
        #endif
        try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)
        // It is about this device: not in its iCloud or Time Machine backups. Each write makes a new file.
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        try url.setResourceValues(values)
    }

    // MARK: - Attachment files (already encrypted)

    func writeAttachment(_ sealed: Data, id: UUID) throws {
        try makeDirectory(location.attachmentsDirectory)
        let url = location.attachmentURL(id)
        #if os(iOS)
        try sealed.write(to: url, options: [.atomic, .completeFileProtection])
        #else
        try sealed.write(to: url, options: .atomic)
        #endif
        try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)
    }

    /// The encrypted file, here or among the ones kept after a deletion from iCloud.
    func readAttachment(_ id: UUID) -> Data? {
        attachmentFile(id).flatMap { try? Data(contentsOf: $0) }
    }

    /// Where that file is; nil when it is not on this device.
    func attachmentFile(_ id: UUID) -> URL? {
        [location.attachmentURL(id), location.deletedAttachmentsDirectory.appending(path: "\(id.uuidString).fpanexo")]
            .first { FileManager.default.fileExists(atPath: $0.path) }
    }

    func hasAttachment(_ id: UUID) -> Bool { FileManager.default.fileExists(atPath: location.attachmentURL(id).path) }

    func deleteAttachment(_ id: UUID) {
        try? FileManager.default.removeItem(at: location.attachmentURL(id))
    }

    /// Moves the file aside (kept 60 days) instead of deleting it, and drops kept files older than that.
    func setAsideAttachment(_ id: UUID, now: Date = .now) {
        let manager = FileManager.default
        let aside = location.deletedAttachmentsDirectory
        try? makeDirectory(aside)
        let target = aside.appending(path: "\(id.uuidString).fpanexo")
        try? manager.removeItem(at: target)
        try? manager.moveItem(at: location.attachmentURL(id), to: target)
        try? manager.setAttributes([.modificationDate: now], ofItemAtPath: target.path)
        for url in (try? manager.contentsOfDirectory(at: aside, includingPropertiesForKeys: [.contentModificationDateKey])) ?? [] {
            let date = (try? url.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate ?? now
            if now.timeIntervalSince(date) > Self.deletionBackupDays { try? manager.removeItem(at: url) }
        }
    }

    /// IDs of the encrypted files stored here (not the ones set aside).
    func storedAttachmentIDs() -> [UUID] {
        let urls = (try? FileManager.default.contentsOfDirectory(at: location.attachmentsDirectory, includingPropertiesForKeys: nil)) ?? []
        return urls.filter { $0.pathExtension == "fpanexo" }.compactMap { UUID(uuidString: $0.deletingPathExtension().lastPathComponent) }
    }

    /// Before a permanent deletion that came from iCloud: a dated copy of the vault, kept by age (60 days) and not
    /// by count, so a burst of deletions cannot push the copy that still has the items out of the backups.
    static let deletionBackupDays: TimeInterval = 60 * 24 * 60 * 60

    func backUpBeforeRemoteDeletion(now: Date = .now) throws {
        guard vaultExists else { return }
        try makeDirectory(location.backupsDirectory)
        let existing = deletionBackups()
        if let newest = existing.first, let date = Self.deletionBackupDate(from: newest),
           now.timeIntervalSince(date) < Self.backupInterval, now >= date {
            return // one copy per 10 minutes is enough: it was taken before the first deletion of the burst
        }
        let name = "antes-de-apagar-\(Self.backupName(for: now).dropFirst("cofre-".count))"
        try FileManager.default.copyItem(at: location.vaultURL, to: location.backupsDirectory.appending(path: name))
        for url in existing where Self.deletionBackupDate(from: url).map({ now.timeIntervalSince($0) > Self.deletionBackupDays }) ?? false {
            try? FileManager.default.removeItem(at: url)
        }
    }

    /// Copies taken before deletions from iCloud, newest first.
    func deletionBackups() -> [URL] {
        let urls = (try? FileManager.default.contentsOfDirectory(at: location.backupsDirectory, includingPropertiesForKeys: nil)) ?? []
        return urls.filter { $0.lastPathComponent.hasPrefix("antes-de-apagar-") }
            .sorted { $0.lastPathComponent > $1.lastPathComponent }
    }

    static func deletionBackupDate(from url: URL) -> Date? {
        let name = url.deletingPathExtension().lastPathComponent
        guard name.hasPrefix("antes-de-apagar-") else { return nil }
        return backupDate(from: URL(filePath: "cofre-" + name.dropFirst("antes-de-apagar-".count) + ".fpvault"))
    }

    /// Backups, newest first.
    func backups() -> [URL] {
        let urls = (try? FileManager.default.contentsOfDirectory(
            at: location.backupsDirectory, includingPropertiesForKeys: nil)) ?? []
        return urls
            .filter { $0.pathExtension == VaultFile.fileExtension }
            .sorted { $0.lastPathComponent > $1.lastPathComponent }
    }

    func pruneBackups(keeping count: Int) throws {
        for url in backups().dropFirst(max(count, 0)) {
            try FileManager.default.removeItem(at: url)
        }
    }

    // MARK: - Internals

    private func backUpCurrentVaultIfDue(now: Date) throws {
        if let newest = backups().first, let date = Self.backupDate(from: newest),
           now.timeIntervalSince(date) < Self.backupInterval, now >= date {
            return
        }
        try makeDirectory(location.backupsDirectory)
        var destination = location.backupsDirectory.appending(path: Self.backupName(for: now))
        var suffix = 2
        while FileManager.default.fileExists(atPath: destination.path) {
            destination = location.backupsDirectory.appending(
                path: Self.backupName(for: now).replacingOccurrences(of: ".\(VaultFile.fileExtension)", with: "-\(suffix).\(VaultFile.fileExtension)"))
            suffix += 1
        }
        try FileManager.default.copyItem(at: location.vaultURL, to: destination)
    }

    private func makeDirectory(_ url: URL) throws {
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
    }

    // "cofre-20261214-153000.fpvault" (UTC): sorts by name in time order.
    static func backupName(for date: Date) -> String {
        "cofre-\(backupFormatter.string(from: date)).\(VaultFile.fileExtension)"
    }

    static func backupDate(from url: URL) -> Date? {
        let name = url.deletingPathExtension().lastPathComponent
        guard name.hasPrefix("cofre-") else { return nil }
        return backupFormatter.date(from: String(name.dropFirst("cofre-".count).prefix(15)))
    }

    private static var backupFormatter: DateFormatter {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = TimeZone(identifier: "UTC")
        formatter.dateFormat = "yyyyMMdd-HHmmss"
        return formatter
    }
}
