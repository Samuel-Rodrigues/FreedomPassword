import CloudKit
import Foundation
import os
import FreedomCore

/// The container, zones and record layout. Only encrypted data and clear-text sync metadata go to iCloud:
/// the header (no secrets: salt, iterations, wrapped vault key) and one record per item (AES-GCM blob).
nonisolated enum CloudRecords {
    static let containerIdentifier = "iCloud.com.samuelrodrigues.FreedomPassword"
    static let zonePrefix = "Cofre-"
    static let itemType = "VaultItem"
    static let headerType = "VaultHeader"
    static let headerRecordName = "header"

    enum Field {
        static let vaultID = "vaultID"
        static let version = "version"
        static let modifiedAt = "modifiedAt"
        static let ciphertext = "ciphertext"
        static let header = "header"
        static let changedAt = "changedAt"
    }

    /// One zone per vault ("Cofre-<UUID>"), so two vaults never overwrite each other.
    /// Debug test runs put `Teste-<name>-` in front, away from real data.
    static func zoneName(vaultID: UUID, testPrefix: String? = nil) -> String {
        (testPrefix ?? "") + zonePrefix + vaultID.uuidString
    }

    static func vaultID(fromZoneName name: String, testPrefix: String? = nil) -> UUID? {
        let prefix = (testPrefix ?? "") + zonePrefix
        guard name.hasPrefix(prefix) else { return nil }
        return UUID(uuidString: String(name.dropFirst(prefix.count)))
    }

    // MARK: Items

    static func recordID(for itemID: UUID, zoneID: CKRecordZone.ID) -> CKRecord.ID {
        CKRecord.ID(recordName: itemID.uuidString, zoneID: zoneID)
    }

    static func write(_ item: EncryptedItem, vaultID: UUID, to record: CKRecord) {
        record[Field.vaultID] = vaultID.uuidString as CKRecordValue
        record[Field.version] = Int64(item.version) as CKRecordValue
        record[Field.modifiedAt] = item.modifiedAt as CKRecordValue
        record[Field.ciphertext] = item.ciphertext as CKRecordValue
    }

    static func item(from record: CKRecord) -> EncryptedItem? {
        guard record.recordType == itemType,
              let id = UUID(uuidString: record.recordID.recordName),
              let version = record[Field.version] as? Int64,
              let modifiedAt = record[Field.modifiedAt] as? Date,
              let ciphertext = record[Field.ciphertext] as? Data
        else { return nil }
        return EncryptedItem(id: id, version: Int(version), modifiedAt: modifiedAt, ciphertext: ciphertext)
    }

    // MARK: Header

    static func headerRecordID(zoneID: CKRecordZone.ID) -> CKRecord.ID {
        CKRecord.ID(recordName: headerRecordName, zoneID: zoneID)
    }

    /// The `header` field holds `{"header": <header JSON>, "mac": <HMAC>}` (version 0.4.0 wrote the header JSON
    /// alone, without a MAC).
    private struct SignedHeader: Codable {
        var header: Data
        var mac: Data
    }

    static func write(header: VaultHeader, mac: Data, changedAt: Date, to record: CKRecord) throws {
        let signed = SignedHeader(header: try header.encoded(), mac: mac)
        record[Field.vaultID] = header.vaultID.uuidString as CKRecordValue
        record[Field.header] = try JSONEncoder().encode(signed) as CKRecordValue
        record[Field.changedAt] = changedAt as CKRecordValue
    }

    /// The header, when it was changed, and its MAC (nil for headers written by 0.4.0).
    static func header(from record: CKRecord) -> (header: VaultHeader, changedAt: Date, mac: Data?)? {
        guard record.recordType == headerType, let data = record[Field.header] as? Data else { return nil }
        let header: VaultHeader
        let mac: Data?
        if let signed = try? JSONDecoder().decode(SignedHeader.self, from: data),
           let decoded = try? VaultHeader.decode(from: signed.header) {
            header = decoded
            mac = signed.mac
        } else if let legacy = try? VaultHeader.decode(from: data) {
            header = legacy
            mac = nil
        } else {
            return nil
        }
        return (header, record[Field.changedAt] as? Date ?? header.createdAt, mac)
    }

    // MARK: System fields (change tags), kept locally between launches

    static func systemFields(of record: CKRecord) -> Data {
        let coder = NSKeyedArchiver(requiringSecureCoding: true)
        record.encodeSystemFields(with: coder)
        coder.finishEncoding()
        return coder.encodedData
    }

    static func record(fromSystemFields data: Data) -> CKRecord? {
        guard let coder = try? NSKeyedUnarchiver(forReadingFrom: data) else { return nil }
        coder.requiresSecureCoding = true
        defer { coder.finishDecoding() }
        return CKRecord(coder: coder)
    }
}

/// Sync bookkeeping next to the vault (`sync-development.json` / `sync-production.json`): the engine state and the
/// system fields of each record. Nothing secret.
nonisolated struct SyncStateFile: Codable {
    var zoneName: String
    var engineState: CKSyncEngine.State.Serialization?
    var systemFields: [String: Data]
    /// When this Mac last changed the header (master password), to pick the newer one in a conflict.
    var headerChangedAt: Date?
    /// Our own change token for the vault zone (see `CloudSync.fetchZoneDirectly`).
    var zoneChangeToken: Data?
    /// Raised when a version starts reading records older versions refused, so the zone is read again from the
    /// start once. 1 = 0.10 ("Cofres": a 0.9 device dropped the group records it could not open);
    /// 2 = 0.11 ("Mídias": the same for albums); 3 = 0.12 ("Documentos"); 4 = 0.14 ("Navegador");
    /// 5 = 0.15 ("Menus trancados").
    var fullFetchLevel: Int?
    static let currentFullFetchLevel = 5
    /// Records still to send when sync stopped (saved right before a lock or quit). The engine reports its state
    /// a moment later, too late for us to write it, so they are kept here and queued again at the next start.
    var unsentSaves: [String]?
    var unsentDeletions: [String]?

    static func url(in directory: URL) -> URL {
        CloudEnvironment.current.stateURL(in: directory)
    }

    static func load(from url: URL) -> SyncStateFile? {
        guard let data = try? Data(contentsOf: url) else { return nil }
        return try? JSONDecoder().decode(SyncStateFile.self, from: data)
    }

    func save(to url: URL) {
        do {
            try JSONEncoder().encode(self).write(to: url, options: .atomic)
            try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)
        } catch {
            Log.sync.error("Cannot save sync state: \(error.localizedDescription, privacy: .public)")
        }
    }
}
