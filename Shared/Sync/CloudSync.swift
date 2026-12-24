import CloudKit
import Foundation
import FreedomCore
import Observation
import os

/// What the sidebar footer and Settings show.
nonisolated enum SyncStatus: Equatable, Sendable {
    case off
    case starting
    case noAccount
    case syncing
    case upToDate(Date)
    case failed(String)

    var title: String {
        switch self {
        case .off: "iCloud desligado"
        case .starting: "Conectando ao iCloud…"
        case .noAccount: "Sem conta do iCloud"
        case .syncing: "Sincronizando…"
        case .upToDate(let date): "Sincronizado às \(date.formatted(date: .omitted, time: .shortened))"
        case .failed: "Erro ao sincronizar"
        }
    }

    var symbolName: String {
        switch self {
        case .off, .noAccount: "icloud.slash"
        case .starting, .syncing: "arrow.triangle.2.circlepath.icloud"
        case .upToDate: "checkmark.icloud"
        case .failed: "exclamationmark.icloud"
        }
    }

    var detail: String? {
        if case .failed(let message) = self { return message }
        return nil
    }
}

/// Keeps the open vault in step with iCloud through `CKSyncEngine`: one zone per vault in the private database,
/// a "VaultHeader" record and one "VaultItem" record per item, all already encrypted. Runs only while the vault is
/// unlocked (merging conflicts needs the vault key); changes made offline wait in the engine state.
@MainActor
@Observable
final class CloudSync: CKSyncEngineDelegate {
    private(set) var status: SyncStatus = .off
    /// Something from iCloud was refused for security (a header without a valid signature). Stays until the next
    /// launch: unlike the status, a later successful pass does not clear it.
    private(set) var securityWarning: String?

    @ObservationIgnored private let session: VaultSession
    @ObservationIgnored private let directory: URL
    @ObservationIgnored private let testPrefix: String?
    @ObservationIgnored private var engine: CKSyncEngine?
    @ObservationIgnored private var zoneID: CKRecordZone.ID?
    @ObservationIgnored private var vaultID: UUID?
    @ObservationIgnored private var file = SyncStateFile(zoneName: "", engineState: nil, systemFields: [:])
    @ObservationIgnored private var currentPass: Task<Void, Never>?
    @ObservationIgnored private var attachments: AttachmentCloud?

    /// - Parameters:
    ///   - directory: where `sync-<environment>.json` lives (the vault folder).
    ///   - testPrefix: Debug only, "Teste-<name>-": a separate zone, away from real data.
    init(session: VaultSession, directory: URL, testPrefix: String? = nil) {
        self.session = session
        self.directory = directory
        self.testPrefix = testPrefix
    }

    private var stateURL: URL { SyncStateFile.url(in: directory) }
    /// Short name for debug logs (the folder), to tell two test sessions apart.
    private var tag: String { String(directory.lastPathComponent.suffix(6)) }
    var hasPendingChanges: Bool { !(engine?.state.pendingRecordZoneChanges.isEmpty ?? true) }
    var isRunning: Bool { engine != nil }

    // MARK: - Lifecycle

    func start() {
        guard engine == nil, let vaultID = session.vaultID, session.isUnlocked else { return }
        let zoneName = CloudRecords.zoneName(vaultID: vaultID, testPrefix: testPrefix)
        let zoneID = CKRecordZone.ID(zoneName: zoneName, ownerName: CKCurrentUserDefaultName)
        self.zoneID = zoneID
        self.vaultID = vaultID
        if let saved = SyncStateFile.load(from: stateURL), saved.zoneName == zoneName {
            file = saved
        } else {
            file = SyncStateFile(zoneName: zoneName, engineState: nil, systemFields: [:])
        }
        if (file.fullFetchLevel ?? 0) < SyncStateFile.currentFullFetchLevel {
            // Records an older version could not open (and skipped) are only brought again by a fetch from the start.
            file.zoneChangeToken = nil
            file.fullFetchLevel = SyncStateFile.currentFullFetchLevel
        }
        Log.sync.info("Starting sync (\(CloudEnvironment.current.rawValue, privacy: .public))")

        let container = CKContainer(identifier: CloudRecords.containerIdentifier)
        let configuration = CKSyncEngine.Configuration(
            database: container.privateCloudDatabase, stateSerialization: file.engineState, delegate: self)
        let engine = CKSyncEngine(configuration)
        self.engine = engine
        status = .starting

        if file.engineState == nil {
            // First sync of this vault on this Mac: create the zone (no-op if it exists) and send everything.
            engine.state.add(pendingDatabaseChanges: [.saveZone(CKRecordZone(zoneID: zoneID))])
            enqueueEverything()
        } else {
            enqueueUnacknowledged()
            enqueueUnsent()
        }
        session.onLocalChange = { [weak self] change in self?.enqueue(change) }
        let attachments = AttachmentCloud(session: session, vaultID: vaultID, directory: directory, testPrefix: testPrefix)
        self.attachments = attachments
        session.attachmentFetcher = { [weak attachments] id in try await attachments?.fetch(id) }
        attachments.process()
        Task { await refreshAccountAndSync() }
    }

    /// Lock or switch-off: stops the engine; pending changes stay in the saved state for next time.
    func stop() {
        guard let engine else { return }
        keepUnsent()
        session.onLocalChange = nil
        session.attachmentFetcher = nil
        attachments = nil
        self.engine = nil
        Task { await engine.cancelOperations() }
        status = .off
    }

    /// Writes down what is still to send (before stopping or quitting).
    func keepUnsent() {
        guard let engine else { return }
        var saves: [String] = [], deletions: [String] = []
        for change in engine.state.pendingRecordZoneChanges {
            switch change {
            case .saveRecord(let id): saves.append(id.recordName)
            case .deleteRecord(let id): deletions.append(id.recordName)
            @unknown default: break
            }
        }
        guard !saves.isEmpty || !deletions.isEmpty else { return }
        file.unsentSaves = saves
        file.unsentDeletions = deletions
        file.save(to: stateURL)
    }

    private func enqueueUnsent() {
        guard let engine, let zoneID else { return }
        let here = Set(session.encryptedItemIDs.map(\.uuidString))
        engine.state.add(pendingRecordZoneChanges:
            (file.unsentSaves ?? []).map { .saveRecord(CKRecord.ID(recordName: $0, zoneID: zoneID)) }
            + (file.unsentDeletions ?? []).filter { !here.contains($0) }.map { .deleteRecord(CKRecord.ID(recordName: $0, zoneID: zoneID)) })
    }

    /// Only sends, without fetching first: for the few seconds iOS gives an app that left the screen.
    func sendPending() async {
        guard let engine, hasPendingChanges else { return }
        do {
            try await engine.sendChanges()
        } catch {
            Log.sync.error("Changes not sent before leaving: \(error.localizedDescription, privacy: .public)")
        }
    }

    /// Fetches unless that was done a moment ago (the browser asks while it is on screen).
    func refresh(ifOlderThan seconds: TimeInterval) async {
        if case .upToDate(let date) = status, Date.now.timeIntervalSince(date) < seconds { return }
        guard isRunning, status != .syncing, status != .noAccount else { return }
        await syncNow()
    }

    /// "Sincronizar agora", app activation and push notifications. One pass at a time: a call during a pass waits
    /// for it and then runs its own, so changes made meanwhile are sent too.
    func syncNow() async {
        let previous = currentPass
        let pass = Task {
            await previous?.value
            await performSync()
        }
        currentPass = pass
        await pass.value
        if currentPass == pass { currentPass = nil }
    }

    private func performSync() async {
        guard let engine else { return }
        status = .syncing
        do {
            // Ask for this vault's zone directly: the database-wide change feed (which zones changed) can lag
            // by minutes, so a plain fetch right after another device saved often brings nothing.
            try await engine.fetchChanges()
            // The engine only goes to the network when a push told it something changed; pushes do not always
            // arrive (and never between two sessions on one Mac). So also read this vault's zone directly, with our
            // own change token. Applying a change twice is harmless.
            try await fetchZoneDirectly()
            try await engine.sendChanges()
            attachments?.process()
            session.removeOrphanAttachments()
            status = .upToDate(.now)
        } catch {
            Log.sync.error("Sync failed: \(error.localizedDescription, privacy: .public)")
            status = (error as? CKError)?.code == .notAuthenticated ? .noAccount : .failed(Self.describe(error))
        }
    }

    private func fetchZoneDirectly() async throws {
        guard let zoneID else { return }
        let database = CKContainer(identifier: CloudRecords.containerIdentifier).privateCloudDatabase
        var token = file.zoneChangeToken.flatMap(Self.unarchiveToken)
        var moreComing = true
        while moreComing {
            let changes: (modificationResultsByID: [CKRecord.ID: Result<CKDatabase.RecordZoneChange.Modification, any Error>],
                          deletions: [CKDatabase.RecordZoneChange.Deletion], changeToken: CKServerChangeToken, moreComing: Bool)
            do {
                changes = try await database.recordZoneChanges(inZoneWith: zoneID, since: token)
            } catch let error as CKError where error.code == .zoneNotFound {
                return // not created yet: the engine's first send creates it
            } catch let error as CKError where error.code == .changeTokenExpired {
                token = nil
                continue
            }
            for result in changes.modificationResultsByID.values {
                if case .success(let modification) = result { apply(remote: modification.record) }
            }
            for deletion in changes.deletions { applyRemoteDeletion(deletion.recordID) }
            token = changes.changeToken
            moreComing = changes.moreComing
        }
        file.zoneChangeToken = token.flatMap(Self.archiveToken)
        file.save(to: stateURL)
    }

    private static func archiveToken(_ token: CKServerChangeToken) -> Data? {
        try? NSKeyedArchiver.archivedData(withRootObject: token, requiringSecureCoding: true)
    }

    private static func unarchiveToken(_ data: Data) -> CKServerChangeToken? {
        try? NSKeyedUnarchiver.unarchivedObject(ofClass: CKServerChangeToken.self, from: data)
    }

    private func refreshAccountAndSync() async {
        let container = CKContainer(identifier: CloudRecords.containerIdentifier)
        let account = try? await container.accountStatus()
        guard engine != nil else { return }
        if account == .available {
            await syncNow()
        } else {
            status = .noAccount
        }
    }

    // MARK: - Local changes

    private func enqueue(_ change: VaultSession.LocalChange) {
        guard let engine, let zoneID else { return }
        switch change {
        case .item(let id):
            engine.state.add(pendingRecordZoneChanges: [.saveRecord(CloudRecords.recordID(for: id, zoneID: zoneID))])
        case .deletion(let id):
            let recordID = CloudRecords.recordID(for: id, zoneID: zoneID)
            engine.state.remove(pendingRecordZoneChanges: [.saveRecord(recordID)])
            if file.systemFields[recordID.recordName] != nil {
                engine.state.add(pendingRecordZoneChanges: [.deleteRecord(recordID)])
            }
        case .header:
            file.headerChangedAt = .now
            file.save(to: stateURL)
            engine.state.add(pendingRecordZoneChanges: [.saveRecord(CloudRecords.headerRecordID(zoneID: zoneID))])
        case .attachment(let id):
            attachments?.enqueue(upload: id)
        case .attachmentDeletion(let id):
            attachments?.enqueue(delete: id)
        }
    }

    private func enqueueEverything() {
        guard let engine, let zoneID else { return }
        var changes: [CKSyncEngine.PendingRecordZoneChange] = [.saveRecord(CloudRecords.headerRecordID(zoneID: zoneID))]
        changes += session.encryptedItemIDs.map { .saveRecord(CloudRecords.recordID(for: $0, zoneID: zoneID)) }
        engine.state.add(pendingRecordZoneChanges: changes)
    }

    /// Items iCloud never acknowledged in this environment: written while this engine was not running (by another
    /// build of the app, which syncs with the other iCloud environment, or before a crash). Sent now; if the server
    /// already has one, the conflict path merges them.
    private func enqueueUnacknowledged() {
        guard let engine, let zoneID else { return }
        let unsent = session.encryptedItemIDs.filter { file.systemFields[$0.uuidString] == nil }
        guard !unsent.isEmpty else { return }
        Log.sync.info("Queuing \(unsent.count) items iCloud has not acknowledged")
        engine.state.add(pendingRecordZoneChanges: unsent.map { .saveRecord(CloudRecords.recordID(for: $0, zoneID: zoneID)) })
    }

    private func hasPendingSave(_ recordID: CKRecord.ID) -> Bool {
        engine?.state.pendingRecordZoneChanges.contains(.saveRecord(recordID)) ?? false
    }

    /// The record to send, or nil to drop the pending change (the item is gone).
    private func record(for recordID: CKRecord.ID) -> CKRecord? {
        guard let vaultID else { return nil }
        let saved = file.systemFields[recordID.recordName].flatMap(CloudRecords.record(fromSystemFields:))
        if recordID.recordName == CloudRecords.headerRecordName {
            guard let header = session.currentHeader, let mac = session.headerMAC(for: header) else { return nil }
            let record = saved ?? CKRecord(recordType: CloudRecords.headerType, recordID: recordID)
            try? CloudRecords.write(header: header, mac: mac, changedAt: file.headerChangedAt ?? header.createdAt, to: record)
            return record
        }
        guard let id = UUID(uuidString: recordID.recordName), let item = session.encryptedItem(id: id) else {
            engine?.state.remove(pendingRecordZoneChanges: [.saveRecord(recordID)])
            return nil
        }
        let record = saved ?? CKRecord(recordType: CloudRecords.itemType, recordID: recordID)
        CloudRecords.write(item, vaultID: vaultID, to: record)
        return record
    }

    private func remember(_ record: CKRecord) {
        file.systemFields[record.recordID.recordName] = CloudRecords.systemFields(of: record)
        file.save(to: stateURL)
    }

    private func forget(_ recordID: CKRecord.ID) {
        file.systemFields[recordID.recordName] = nil
        file.save(to: stateURL)
    }

    // MARK: - Remote changes

    private func apply(remote record: CKRecord) {
        guard record.recordID.zoneID == zoneID else { return }
        // A fetch also returns what this Mac just saved: same change tag while an edit is pending = not news.
        let known = file.systemFields[record.recordID.recordName]
            .flatMap(CloudRecords.record(fromSystemFields:))?.recordChangeTag
        let pending = hasPendingSave(record.recordID)
        Log.sync.debug("[\(self.tag, privacy: .public)] apply \(record.recordID.recordName.prefix(6), privacy: .public) pending=\(pending) knownTag=\(record.recordChangeTag == known)")
        if pending, let tag = record.recordChangeTag, tag == known { return }
        remember(record)

        if record.recordType == CloudRecords.headerType {
            guard let (header, changedAt, mac) = CloudRecords.header(from: record) else { return }
            if pending, let local = file.headerChangedAt, local > changedAt { return } // ours is newer: keep sending it
            if pending { engine?.state.remove(pendingRecordZoneChanges: [.saveRecord(record.recordID)]) }
            applyHeader(header, changedAt: changedAt, mac: mac, recordID: record.recordID)
            return
        }

        guard let item = CloudRecords.item(from: record) else { return }
        do {
            if try session.applyRemote(item, localPending: pending) {
                engine?.state.add(pendingRecordZoneChanges: [.saveRecord(record.recordID)])
            } else if pending {
                engine?.state.remove(pendingRecordZoneChanges: [.saveRecord(record.recordID)])
            }
        } catch {
            Log.sync.error("Item from iCloud not applied: \(error.localizedDescription, privacy: .public)")
        }
    }

    private func applyRemoteDeletion(_ recordID: CKRecord.ID) {
        guard recordID.zoneID == zoneID else { return }
        forget(recordID)
        // Edited here meanwhile: the edit wins and is sent again as a new record.
        guard !hasPendingSave(recordID), let id = UUID(uuidString: recordID.recordName) else { return }
        try? session.applyRemoteDeletion(id: id)
    }

    // MARK: - CKSyncEngineDelegate

    func handleEvent(_ event: CKSyncEngine.Event, syncEngine: CKSyncEngine) async {
        guard syncEngine === engine else { return }
        switch event {
        case .stateUpdate(let update):
            file.engineState = update.stateSerialization
            // The engine now carries them itself.
            file.unsentSaves = nil
            file.unsentDeletions = nil
            file.save(to: stateURL)

        case .accountChange(let change):
            switch change.changeType {
            case .signIn:
                enqueueEverything()
                status = .syncing
            case .signOut:
                // The vault stays on this Mac; sync waits for an account.
                file.systemFields.removeAll()
                file.save(to: stateURL)
                status = .noAccount
            case .switchAccounts:
                file.systemFields.removeAll()
                file.save(to: stateURL)
                enqueueEverything()
            @unknown default:
                break
            }

        case .fetchedDatabaseChanges(let changes):
            for deletion in changes.deletions where deletion.zoneID == zoneID {
                // Zone removed on the server (iCloud data reset): this Mac's vault is the truth, send it again.
                Log.sync.notice("Vault zone deleted on the server: sending everything again")
                file.systemFields.removeAll()
                file.save(to: stateURL)
                if let zoneID { syncEngine.state.add(pendingDatabaseChanges: [.saveZone(CKRecordZone(zoneID: zoneID))]) }
                enqueueEverything()
            }

        case .fetchedRecordZoneChanges(let changes):
            Log.sync.debug("[\(self.tag, privacy: .public)] fetched \(changes.modifications.count) modification(s): \(changes.modifications.map { String($0.record.recordID.recordName.prefix(6)) }.joined(separator: ","), privacy: .public); \(changes.deletions.count) deletion(s)")
            for modification in changes.modifications {
                apply(remote: modification.record)
            }
            for deletion in changes.deletions { applyRemoteDeletion(deletion.recordID) }

        case .sentRecordZoneChanges(let sent):
            Log.sync.debug("[\(self.tag, privacy: .public)] sent \(sent.savedRecords.map { String($0.recordID.recordName.prefix(6)) }.joined(separator: ","), privacy: .public); deleted \(sent.deletedRecordIDs.count); failed \(sent.failedRecordSaves.map { "\($0.record.recordID.recordName.prefix(6)):\($0.error.code.rawValue)" }.joined(separator: ","), privacy: .public)")
            for record in sent.savedRecords { remember(record) }
            for recordID in sent.deletedRecordIDs { forget(recordID) }
            for failure in sent.failedRecordSaves { handleFailedSave(failure, syncEngine: syncEngine) }

        case .willFetchChanges, .willSendChanges:
            status = .syncing

        case .didFetchChanges, .didSendChanges:
            if syncEngine.state.pendingRecordZoneChanges.isEmpty { status = .upToDate(.now) }

        case .sentDatabaseChanges, .willFetchRecordZoneChanges, .didFetchRecordZoneChanges:
            break

        @unknown default:
            break
        }
    }

    /// Only the vault's zone: the attachments zone is fetched file by file, when a file is opened.
    func nextFetchChangesOptions(
        _ context: CKSyncEngine.FetchChangesContext, syncEngine: CKSyncEngine
    ) async -> CKSyncEngine.FetchChangesOptions {
        var options = context.options
        if let zoneID { options.scope = .zoneIDs([zoneID]) }
        return options
    }

    func nextRecordZoneChangeBatch(
        _ context: CKSyncEngine.SendChangesContext, syncEngine: CKSyncEngine
    ) async -> CKSyncEngine.RecordZoneChangeBatch? {
        let scope = context.options.scope
        let pending = syncEngine.state.pendingRecordZoneChanges.filter { scope.contains($0) }
        guard !pending.isEmpty else { return nil }
        return await CKSyncEngine.RecordZoneChangeBatch(pendingChanges: pending) { recordID in
            await self.record(for: recordID)
        }
    }

    /// Applies a header from iCloud only if it was signed with this vault's key; an unsigned copy of our own header
    /// (written by 0.4.0) is replaced by a signed one.
    private func applyHeader(_ header: VaultHeader, changedAt: Date, mac: Data?, recordID: CKRecord.ID) {
        if header == session.currentHeader {
            if mac == nil { engine?.state.add(pendingRecordZoneChanges: [.saveRecord(recordID)]) }
            return
        }
        guard session.isAuthenticHeader(header, mac: mac) else {
            Log.sync.error("Rejected a vault header from iCloud without a valid signature")
            securityWarning = "Uma mudança do cofre vinda do iCloud foi recusada por não ser autêntica. Se você trocou "
                + "a senha mestra em outro aparelho com uma versão antiga do app, atualize-a e troque de novo."
            return
        }
        do {
            try session.applyRemoteHeader(header)
            file.headerChangedAt = changedAt
            file.save(to: stateURL)
        } catch {
            Log.sync.error("Header from iCloud not applied: \(error.localizedDescription, privacy: .public)")
        }
    }

    private func resolveConflict(with serverRecord: CKRecord, syncEngine: CKSyncEngine) {
        remember(serverRecord) // the next save must carry the server's change tag
        let recordID = serverRecord.recordID
        if serverRecord.recordType == CloudRecords.headerType {
            guard let (header, changedAt, mac) = CloudRecords.header(from: serverRecord) else { return }
            if let local = file.headerChangedAt, local > changedAt {
                syncEngine.state.add(pendingRecordZoneChanges: [.saveRecord(recordID)])
            } else {
                applyHeader(header, changedAt: changedAt, mac: mac, recordID: recordID)
            }
            return
        }
        guard let item = CloudRecords.item(from: serverRecord) else { return }
        do {
            if try session.applyRemote(item, localPending: true) {
                syncEngine.state.add(pendingRecordZoneChanges: [.saveRecord(recordID)])
            }
        } catch {
            Log.sync.error("Conflict not resolved: \(error.localizedDescription, privacy: .public)")
        }
    }

    private func handleFailedSave(
        _ failure: CKSyncEngine.Event.SentRecordZoneChanges.FailedRecordSave, syncEngine: CKSyncEngine
    ) {
        let recordID = failure.record.recordID
        switch failure.error.code {
        case .serverRecordChanged:
            // Changed elsewhere since our last fetch. The engine already dropped our pending save, so this is a
            // conflict with a local edit by definition: merge, then send again if ours (or the merge) must win.
            guard let serverRecord = failure.error.serverRecord else { return }
            resolveConflict(with: serverRecord, syncEngine: syncEngine)
        case .zoneNotFound:
            if let zoneID { syncEngine.state.add(pendingDatabaseChanges: [.saveZone(CKRecordZone(zoneID: zoneID))]) }
            forget(recordID)
            syncEngine.state.add(pendingRecordZoneChanges: [.saveRecord(recordID)])
        case .unknownItem:
            forget(recordID)
            syncEngine.state.add(pendingRecordZoneChanges: [.saveRecord(recordID)])
        case .networkFailure, .networkUnavailable, .zoneBusy, .serviceUnavailable,
             .notAuthenticated, .operationCancelled, .requestRateLimited:
            break // the engine retries these
        default:
            Log.sync.error("Save failed: \(failure.error.localizedDescription, privacy: .public)")
            status = .failed(Self.describe(failure.error))
        }
    }

    private static func describe(_ error: Error) -> String {
        let message = error.localizedDescription
        return message.count > 120 ? String(message.prefix(120)) + "…" : message
    }
}
