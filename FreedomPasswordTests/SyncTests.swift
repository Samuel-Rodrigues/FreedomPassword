import AppKit
import CloudKit
import CoreImage
import Foundation
import FreedomCore
import Testing
@testable import FreedomPassword

@Suite("Sync merge and records")
struct SyncMergeTests {
    static let early = Date(timeIntervalSince1970: 1_800_000_000)
    static let late = early.addingTimeInterval(60)

    static func login(_ password: String, at date: Date, id: UUID = UUID(uuidString: "11111111-1111-1111-1111-111111111111")!) -> VaultItem {
        var item = VaultItem(content: .login(LoginItem(title: "Banco", password: password)), id: id, createdAt: early)
        item.modifiedAt = date
        return item
    }

    @Test func newerLocalWinsAndKeepsRemotePasswordInHistory() {
        let outcome = SyncMerge.resolve(local: Self.login("local", at: Self.late), remote: Self.login("remota", at: Self.early))
        guard case .login(let login) = outcome.item.content else { return }
        #expect(login.password == "local")
        #expect(login.passwordHistory.map(\.password) == ["remota"])
        #expect(outcome.needsUpload)
    }

    @Test func newerRemoteWinsAndStillGetsTheLocalPassword() {
        let outcome = SyncMerge.resolve(local: Self.login("local", at: Self.early), remote: Self.login("remota", at: Self.late))
        guard case .login(let login) = outcome.item.content else { return }
        #expect(login.password == "remota")
        #expect(login.passwordHistory.map(\.password) == ["local"])
        #expect(outcome.needsUpload) // the server lacks the merged history
    }

    @Test func tieGoesToTheServerAndSamePasswordNeedsNothing() {
        let outcome = SyncMerge.resolve(local: Self.login("igual", at: Self.early), remote: Self.login("igual", at: Self.early))
        #expect(outcome.item == Self.login("igual", at: Self.early))
        #expect(!outcome.needsUpload)
    }

    @Test func notesJustPickTheNewer() {
        var local = VaultItem(content: .secureNote(SecureNote(title: "N", text: "aqui")))
        var remote = local
        remote.content = .secureNote(SecureNote(title: "N", text: "lá"))
        local.modifiedAt = Self.early
        remote.modifiedAt = Self.late
        #expect(SyncMerge.resolve(local: local, remote: remote) == .init(item: remote, needsUpload: false))
    }

    @Test func zoneNames() {
        let id = UUID()
        #expect(CloudRecords.zoneName(vaultID: id) == "Cofre-\(id.uuidString)")
        #expect(CloudRecords.vaultID(fromZoneName: "Cofre-\(id.uuidString)") == id)
        #expect(CloudRecords.vaultID(fromZoneName: "Teste-x-Cofre-\(id.uuidString)") == nil)
        #expect(CloudRecords.vaultID(fromZoneName: "Teste-x-Cofre-\(id.uuidString)", testPrefix: "Teste-x-") == id)
        #expect(CloudRecords.vaultID(fromZoneName: "Notas") == nil)
    }

    @Test func itemRecordRoundTripCarriesOnlyCiphertext() {
        let zone = CKRecordZone.ID(zoneName: "Cofre-teste", ownerName: CKCurrentUserDefaultName)
        let encrypted = EncryptedItem(id: UUID(), version: 3, modifiedAt: Self.early, ciphertext: Data([1, 2, 3, 4]))
        let record = CKRecord(recordType: CloudRecords.itemType, recordID: CloudRecords.recordID(for: encrypted.id, zoneID: zone))
        CloudRecords.write(encrypted, vaultID: UUID(), to: record)
        #expect(Set(record.allKeys()) == ["vaultID", "version", "modifiedAt", "ciphertext"])
        #expect(CloudRecords.item(from: record) == encrypted)
        // System fields survive the archive used between launches.
        let restored = CloudRecords.record(fromSystemFields: CloudRecords.systemFields(of: record))
        #expect(restored?.recordID == record.recordID)
    }

    @Test func headerRecordRoundTrip() throws {
        let header = try UnlockedVault.create(password: "senha de teste longa", secretKey: .generate(), iterations: testIterations).header
        let zone = CKRecordZone.ID(zoneName: "Cofre-teste", ownerName: CKCurrentUserDefaultName)
        let record = CKRecord(recordType: CloudRecords.headerType, recordID: CloudRecords.headerRecordID(zoneID: zone))
        try CloudRecords.write(header: header, mac: Data([9, 9, 9]), changedAt: Self.late, to: record)
        let parsed = try #require(CloudRecords.header(from: record))
        #expect(parsed.header == header)
        #expect(parsed.changedAt == Self.late)
        #expect(parsed.mac == Data([9, 9, 9]))

        // A header written by 0.4.0 (JSON alone) still reads, without a MAC.
        record[CloudRecords.Field.header] = try header.encoded() as CKRecordValue
        let legacy = try #require(CloudRecords.header(from: record))
        #expect(legacy.header == header)
        #expect(legacy.mac == nil)
    }
}

@MainActor
@Suite("Applying remote changes")
struct ApplyRemoteTests {
    static let password = "cavalo correto bateria grampo"

    /// Two sessions over the same vault key, like two Macs: B is A's file copied, then opened.
    func twoMacs() async throws -> (VaultSession, VaultSession) {
        let keys = InMemorySecretKeyStore()
        let locationA = makeTemporaryLocation()
        let a = makeSession(location: locationA, secretKeys: keys)
        await a.load()
        _ = try await a.createVault(password: Self.password)
        a.finishSetup()
        let locationB = makeTemporaryLocation()
        try FileManager.default.createDirectory(at: locationB.directory, withIntermediateDirectories: true)
        try FileManager.default.copyItem(at: locationA.vaultURL, to: locationB.vaultURL)
        let b = makeSession(location: locationB, secretKeys: keys)
        await b.load()
        try await b.unlock(password: Self.password)
        return (a, b)
    }

    @Test func newItemArrives() async throws {
        let (a, b) = try await twoMacs()
        let item = VaultItem.login("Banco", password: "s1")
        try a.save(item)
        let record = try #require(a.encryptedItem(id: item.id))
        #expect(try b.applyRemote(record, localPending: false) == false)
        #expect(b.items.map(\.title) == ["Banco"])
        #expect(b.encryptedItem(id: item.id) == record)
    }

    @Test func conflictKeepsBothPasswords() async throws {
        let (a, b) = try await twoMacs()
        let item = VaultItem.login("Banco", password: "original")
        try a.save(item)
        try b.applyRemote(try #require(a.encryptedItem(id: item.id)), localPending: false)

        // Both edit offline; B edits later.
        var onA = item
        onA.content = .login(LoginItem(title: "Banco", password: "de-A"))
        try a.save(onA, now: .now)
        var onB = item
        onB.content = .login(LoginItem(title: "Banco", password: "de-B"))
        try b.save(onB, now: .now.addingTimeInterval(5))

        // A receives B's version while its own edit is pending: B is newer and wins, A's password is kept.
        let needsUpload = try a.applyRemote(try #require(b.encryptedItem(id: item.id)), localPending: true)
        #expect(needsUpload)
        guard case .login(let merged) = a.items.first?.content else { return }
        #expect(merged.password == "de-B")
        #expect(Set(merged.passwordHistory.map(\.password)).isSuperset(of: ["de-A", "original"]))
    }

    @Test func deletionArrives() async throws {
        let (a, b) = try await twoMacs()
        let item = VaultItem.login("Some")
        try a.save(item)
        try b.applyRemote(try #require(a.encryptedItem(id: item.id)), localPending: false)
        // First a live item goes to the trash (it can still be restored)…
        try b.applyRemoteDeletion(id: item.id)
        #expect(b.items.isEmpty)
        #expect(b.vaultTrash.map(\.item.id) == [item.id])
        // …then the deletion of a trashed item (emptied elsewhere) removes it.
        try b.applyRemoteDeletion(id: item.id)
        #expect(b.encryptedItem(id: item.id) == nil)
    }

    @Test func newHeaderFromAPasswordChangeElsewhere() async throws {
        let (a, b) = try await twoMacs()
        try await a.changeMasterPassword(current: Self.password, new: "senha nova trocada no outro mac")
        try b.applyRemoteHeader(try #require(a.currentHeader))
        #expect(b.currentHeader == a.currentHeader)
        b.lock()
        await #expect(throws: VaultSession.SessionError.wrongPassword) { try await b.unlock(password: Self.password) }
        try await b.unlock(password: "senha nova trocada no outro mac")
    }

    @Test func olderGenuineVersionIsRejected() async throws {
        let (a, b) = try await twoMacs()
        var item = VaultItem.login("Banco", password: "antiga")
        try a.save(item, now: .now.addingTimeInterval(-60))
        let oldRecord = try #require(a.encryptedItem(id: item.id))
        try b.applyRemote(oldRecord, localPending: false)
        item.content = .login(LoginItem(title: "Banco", password: "nova"))
        try a.save(item, now: .now)
        try b.applyRemote(try #require(a.encryptedItem(id: item.id)), localPending: false)

        // Someone with access to iCloud sends the old record again (with a fresh-looking clear date).
        var replay = oldRecord
        replay.modifiedAt = .now.addingTimeInterval(3_600)
        #expect(try b.applyRemote(replay, localPending: false)) // rejected; ours must go back up
        guard case .login(let login) = b.item(id: item.id)?.content else { return }
        #expect(login.password == "nova")
    }

    @Test func recordsFromAnotherVaultAreRejected() async throws {
        let (_, b) = try await twoMacs()
        let stranger = try UnlockedVault.create(password: "senha de outro cofre", secretKey: .generate(),
                                                iterations: testIterations, vaultID: try #require(b.vaultID))
        let foreign = try stranger.seal(.login("Intruso"))
        #expect(try b.applyRemote(foreign, localPending: false) == false)
        #expect(b.items.isEmpty)
        #expect(b.encryptedItem(id: foreign.id) == nil)
    }

    @Test func headerSignatures() async throws {
        let (a, b) = try await twoMacs()
        try await a.changeMasterPassword(current: Self.password, new: "senha nova trocada no outro mac")
        let header = try #require(a.currentHeader)
        let mac = try #require(a.headerMAC(for: header))
        #expect(b.isAuthenticHeader(header, mac: mac))
        #expect(!b.isAuthenticHeader(header, mac: nil))
        #expect(!b.isAuthenticHeader(header, mac: Data(repeating: 0, count: 32)))
    }

    @Test func localChangesAreReported() async throws {
        let (a, _) = try await twoMacs()
        var changes: [VaultSession.LocalChange] = []
        a.onLocalChange = { changes.append($0) }
        let item = VaultItem.login("X")
        try a.save(item)
        try a.deletePermanently(id: item.id)
        try await a.changeMasterPassword(current: Self.password, new: "outra senha mestra comprida")
        #expect(changes == [.item(item.id), .deletion(item.id), .header])
    }
}

@MainActor
@Suite("Secret Key QR code")
struct SecretKeyQRTests {
    @Test func qrCodeReadsBackAsTheTransferPayload() throws {
        let transfer = SecretKeyTransfer(vaultID: UUID(), secretKey: try .generate())
        let image = try #require(SecretKeyQRSheet.qrImage(transfer.payload))
        let cgImage = try #require(image.cgImage(forProposedRect: nil, context: nil, hints: nil))
        // White margin, as the sheet draws it, so the detector sees a quiet zone.
        let code = CIImage(cgImage: cgImage)
        let framed = code.composited(over: CIImage(color: .white).cropped(to: code.extent.insetBy(dx: -40, dy: -40)))
        let messages = QRCodeReader.messages(in: framed)
        #expect(messages == [transfer.payload])
        #expect(try SecretKeyTransfer(payload: messages[0]) == transfer)
    }
}
