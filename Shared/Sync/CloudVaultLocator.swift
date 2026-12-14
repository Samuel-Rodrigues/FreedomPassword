import CloudKit
import Foundation
import FreedomCore

/// Finds a vault that another device already put in iCloud, for the setup wizard on a new Mac.
nonisolated enum CloudVaultLocator {
    struct Found: Sendable {
        let file: VaultFile
        let zoneName: String
        /// Change tags of the downloaded records, so the first sync does not see them as conflicts.
        let systemFields: [String: Data]
        let headerChangedAt: Date
    }

    /// The most recently changed vault in this iCloud account, or nil (none, or no account).
    static func find(testPrefix: String?) async throws -> Found? {
        let container = CKContainer(identifier: CloudRecords.containerIdentifier)
        guard try await container.accountStatus() == .available else { return nil }
        let database = container.privateCloudDatabase
        let zones = try await database.allRecordZones()
            .filter { CloudRecords.vaultID(fromZoneName: $0.zoneID.zoneName, testPrefix: testPrefix) != nil }

        var best: Found?
        for zone in zones {
            guard let found = try await download(zone.zoneID, from: database) else { continue }
            if best == nil || found.headerChangedAt > best!.headerChangedAt { best = found }
        }
        return best
    }

    private static func download(_ zoneID: CKRecordZone.ID, from database: CKDatabase) async throws -> Found? {
        var header: (VaultHeader, Date)?
        var items: [EncryptedItem] = []
        var systemFields: [String: Data] = [:]
        var token: CKServerChangeToken?
        var moreComing = true
        while moreComing {
            let changes = try await database.recordZoneChanges(inZoneWith: zoneID, since: token)
            for result in changes.modificationResultsByID.values {
                guard case .success(let modification) = result else { continue }
                let record = modification.record
                if let parsed = CloudRecords.header(from: record) {
                    header = (parsed.header, parsed.changedAt)
                } else if let item = CloudRecords.item(from: record) {
                    items.append(item)
                } else {
                    continue
                }
                systemFields[record.recordID.recordName] = CloudRecords.systemFields(of: record)
            }
            token = changes.changeToken
            moreComing = changes.moreComing
        }
        guard let (vaultHeader, changedAt) = header else { return nil }
        return Found(file: VaultFile(header: vaultHeader, items: items), zoneName: zoneID.zoneName,
                     systemFields: systemFields, headerChangedAt: changedAt)
    }
}

/// Debug switches for sync tests: with `-debugVaultDirectory`, sync is off unless `-debugSyncZone <name>` is also
/// given, which uses zones named "Teste-<name>-Cofre-…" (real vault zones are never touched).
nonisolated enum SyncConfig {
    static var testPrefix: String? {
        #if DEBUG
        if let name = UserDefaults.standard.string(forKey: "debugSyncZone"), !name.isEmpty { return "Teste-\(name)-" }
        #endif
        return nil
    }

    static var isAllowed: Bool {
        #if DEBUG
        if UserDefaults.standard.bool(forKey: "debugDemoVault") { return false }
        if UserDefaults.standard.string(forKey: "debugVaultDirectory") != nil { return testPrefix != nil }
        #endif
        return true
    }
}
