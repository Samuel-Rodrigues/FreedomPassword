import CloudKit
import Foundation
import FreedomCore
import os

/// Attachment files in iCloud (docs/DESIGN.md §18.1): a zone of their own, "Anexos-<vault ID>", one
/// "VaultAttachment" record per file (the vault ID and the already-encrypted file as an asset). It stays out of the
/// `CKSyncEngine` zone, so devices download a file only when it is opened, not every file on every sync.
@MainActor
final class AttachmentCloud {
    static let zonePrefix = "Anexos-"
    static let recordType = "VaultAttachment"
    enum Field {
        static let vaultID = "vaultID"
        static let file = "file"
    }

    /// What still has to go up or come down, kept next to the vault per iCloud environment.
    private struct State: Codable {
        var uploaded: Set<UUID> = []
        var toUpload: Set<UUID> = []
        var toDelete: Set<UUID> = []
    }

    private let session: VaultSession
    private let vaultID: UUID
    private let zoneID: CKRecordZone.ID
    private let stateURL: URL
    private var state: State
    private var zoneReady = false
    private var working: Task<Void, Never>?

    private var database: CKDatabase { CKContainer(identifier: CloudRecords.containerIdentifier).privateCloudDatabase }

    init(session: VaultSession, vaultID: UUID, directory: URL, testPrefix: String?) {
        self.session = session
        self.vaultID = vaultID
        zoneID = CKRecordZone.ID(zoneName: (testPrefix ?? "") + Self.zonePrefix + vaultID.uuidString,
                                 ownerName: CKCurrentUserDefaultName)
        stateURL = directory.appending(path: "anexos-\(CloudEnvironment.current.rawValue).json")
        state = (try? JSONDecoder().decode(State.self, from: Data(contentsOf: stateURL))) ?? State()
        // Files added while sync was off, or never confirmed: send them now.
        let referenced = Set(session.allItems.flatMap { $0.storedAttachments.flatMap(\.fileIDs) })
        for id in referenced where !state.uploaded.contains(id) && session.storage.hasAttachment(id) {
            state.toUpload.insert(id)
        }
    }

    func enqueue(upload id: UUID) {
        state.toDelete.remove(id)
        state.toUpload.insert(id)
        save()
        process()
    }

    func enqueue(delete id: UUID) {
        state.toUpload.remove(id)
        state.uploaded.remove(id)
        state.toDelete.insert(id)
        save()
        process()
    }

    /// Sends and removes what is pending (one pass at a time; failures stay for the next pass).
    func process() {
        guard working == nil, !(state.toUpload.isEmpty && state.toDelete.isEmpty) else { return }
        working = Task { [weak self] in
            // Files added during a pass (many photos at once) go in the next one, without waiting for a sync.
            var tried: Set<UUID> = []
            while let self, case let pending = self.state.toUpload.union(self.state.toDelete), !pending.isSubset(of: tried) {
                tried.formUnion(pending)
                await self.runPass()
            }
            self?.working = nil
        }
    }

    /// Downloads one encrypted file (only that file).
    func fetch(_ id: UUID) async throws -> Data? {
        do {
            let record = try await database.record(for: CKRecord.ID(recordName: id.uuidString, zoneID: zoneID))
            guard record.recordType == Self.recordType, record[Field.vaultID] as? String == vaultID.uuidString,
                  let url = (record[Field.file] as? CKAsset)?.fileURL else { return nil }
            return try Data(contentsOf: url)
        } catch let error as CKError where error.code == .unknownItem || error.code == .zoneNotFound {
            return nil
        }
    }

    // MARK: - Internals

    private func runPass() async {
        do {
            try await ensureZone()
            for id in state.toUpload {
                guard session.storage.hasAttachment(id) else {
                    state.toUpload.remove(id)
                    continue
                }
                let record = CKRecord(recordType: Self.recordType,
                                      recordID: CKRecord.ID(recordName: id.uuidString, zoneID: zoneID))
                record[Field.vaultID] = vaultID.uuidString as CKRecordValue
                record[Field.file] = CKAsset(fileURL: session.storage.location.attachmentURL(id))
                let result = try await database.modifyRecords(saving: [record], deleting: [], savePolicy: .allKeys)
                if case .success = result.saveResults[record.recordID] {
                    state.toUpload.remove(id)
                    state.uploaded.insert(id)
                    save()
                }
            }
            for id in state.toDelete {
                let recordID = CKRecord.ID(recordName: id.uuidString, zoneID: zoneID)
                let result = try await database.modifyRecords(saving: [], deleting: [recordID])
                switch result.deleteResults[recordID] {
                case .success, nil:
                    state.toDelete.remove(id)
                case .failure(let error as CKError) where error.code == .unknownItem:
                    state.toDelete.remove(id)
                case .failure:
                    break
                }
                save()
            }
        } catch {
            Log.sync.error("Attachments not synced: \(error.localizedDescription, privacy: .public)")
        }
    }

    private func ensureZone() async throws {
        guard !zoneReady else { return }
        _ = try await database.modifyRecordZones(saving: [CKRecordZone(zoneID: zoneID)], deleting: [])
        zoneReady = true
    }

    private func save() {
        guard let data = try? JSONEncoder().encode(state) else { return }
        try? data.write(to: stateURL, options: .atomic)
        try? FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: stateURL.path)
    }
}
