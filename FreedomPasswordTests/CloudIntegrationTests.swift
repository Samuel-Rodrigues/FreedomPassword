import CloudKit
import Foundation
import FreedomCore
import Testing
@testable import FreedomPassword

/// Real iCloud (development environment), in a throwaway zone "Teste-<uuid>-Cofre-…" that is deleted at the end.
/// Runs only with `TEST_RUNNER_FP_CLOUD_TESTS=1 xcodebuild … test` (needs the signed app as test host).
@MainActor
@Suite("iCloud integration", .enabled(if: ProcessInfo.processInfo.environment["FP_CLOUD_TESTS"] == "1"),
       .serialized, .timeLimit(.minutes(5)))
struct CloudIntegrationTests {
    static let password = "cavalo correto bateria grampo"

    /// Syncs every side in turn until `condition` holds and nothing is left to send. iCloud's change feed takes a
    /// few seconds to show a new change, so a single fetch right after a send is not enough.
    @discardableResult
    func converge(_ syncs: [CloudSync], seconds: Double = 60, until condition: () -> Bool) async -> Bool {
        let deadline = Date.now.addingTimeInterval(seconds)
        repeat {
            for sync in syncs { await sync.syncNow() }
            if condition() && syncs.allSatisfy({ !$0.hasPendingChanges }) { return true }
            try? await Task.sleep(for: .seconds(1))
        } while Date.now < deadline
        return false
    }

    /// Removes every "Teste-…" zone (this run's and leftovers of interrupted runs).
    static func deleteTestZones() async {
        let database = CKContainer(identifier: CloudRecords.containerIdentifier).privateCloudDatabase
        guard let zones = try? await database.allRecordZones() else { return }
        for zone in zones where zone.zoneID.zoneName.hasPrefix("Teste-") {
            _ = try? await database.deleteRecordZone(withID: zone.zoneID)
        }
    }

    /// "Navegador": two devices with the same vault share one list of tabs.
    @Test func tabsThroughICloud() async throws {
        await Self.deleteTestZones()
        let prefix = "Teste-\(UUID().uuidString.prefix(8))-"
        let locationA = makeTemporaryLocation(), locationB = makeTemporaryLocation()
        let a = makeSession(location: locationA)
        await a.load()
        let secretKey = try await a.createVault(password: Self.password)
        a.finishSetup()
        let syncA = CloudSync(session: a, directory: locationA.directory, testPrefix: prefix)
        syncA.start()
        await syncA.syncNow()

        let found = try #require(try await CloudVaultLocator.find(testPrefix: prefix))
        let b = makeSession(location: locationB)
        await b.load()
        try FileManager.default.createDirectory(at: locationB.directory, withIntermediateDirectories: true)
        SyncStateFile(zoneName: found.zoneName, engineState: nil, systemFields: found.systemFields,
                      headerChangedAt: found.headerChangedAt).save(to: SyncStateFile.url(in: locationB.directory))
        try await b.adoptCloudVault(found.file, password: Self.password, secretKeyText: secretKey.formatted)
        let syncB = CloudSync(session: b, directory: locationB.directory, testPrefix: prefix)
        syncB.start()

        func browser(_ session: VaultSession) async throws -> BrowserModel {
            let model = BrowserModel(session: session, defaults: UserDefaults(suiteName: "FreedomPasswordTests-\(UUID().uuidString)")!,
                                     inMemoryOnly: true)
            model.vaultUnlocked()
            try await model.unlock(password: Self.password)
            return model
        }
        func hosts(_ model: BrowserModel) -> Set<String> { Set(model.openTabs.map(\.siteName)) }
        func open(_ name: String, in model: BrowserModel) throws -> UUID {
            try #require(model.openTab(URL(string: "https://\(name).invalid/")!, isPrivate: false))
        }
        let mac = try await browser(a), phone = try await browser(b)

        // Both open their first tab before knowing of each other: one record, both tabs.
        let first = try open("mac", in: mac)
        _ = try open("phone", in: phone)
        phone.toggleFavorite(try #require(phone.selectedPage))
        mac.openTab(URL(string: "https://segredo.invalid/")!, isPrivate: true)
        mac.flush()
        phone.flush()
        #expect(await converge([syncA, syncB]) { [mac, phone].allSatisfy { hosts($0) == ["mac.invalid", "phone.invalid"] } })
        #expect(mac.favorites.map(\.siteName) == ["phone.invalid"])

        // One closes a tab while the other opens one.
        mac.close(first)
        _ = try open("outra", in: phone)
        mac.flush()
        phone.flush()
        #expect(await converge([syncA, syncB]) { [mac, phone].allSatisfy { hosts($0) == ["phone.invalid", "outra.invalid"] } })

        // A tab opened right before locking is sent after the next unlock, by a new engine.
        _ = try open("ultima", in: mac)
        a.lock()
        syncA.stop()
        try await a.unlock(password: Self.password)
        let restarted = CloudSync(session: a, directory: locationA.directory, testPrefix: prefix)
        restarted.start()
        mac.vaultUnlocked()
        #expect(await converge([restarted, syncB]) { hosts(phone).contains("ultima.invalid") })
        #expect(a.vaultTrash.isEmpty && b.vaultTrash.isEmpty && b.items.isEmpty)

        restarted.stop()
        syncB.stop()
        await Self.deleteTestZones()
    }

    @Test func twoMacsThroughICloud() async throws {
        await Self.deleteTestZones()
        let prefix = "Teste-\(UUID().uuidString.prefix(8))-"
        let keys = InMemorySecretKeyStore()

        // Mac A creates the vault and syncs it up.
        let locationA = makeTemporaryLocation()
        let a = makeSession(location: locationA, secretKeys: keys)
        await a.load()
        let secretKey = try await a.createVault(password: Self.password)
        a.finishSetup()
        let syncA = CloudSync(session: a, directory: locationA.directory, testPrefix: prefix)
        syncA.start()
        let banco = VaultItem.login("Banco", username: "samuel", password: "senha-1")
        try a.save(banco)
        await syncA.syncNow()
        #expect(syncA.status.detail == nil, "\(syncA.status)")

        // Mac B finds it and opens it with the Secret Key.
        let found = try #require(try await CloudVaultLocator.find(testPrefix: prefix))
        #expect(found.file.header == a.currentHeader)
        #expect(found.file.items.map(\.id) == [banco.id])
        let locationB = makeTemporaryLocation()
        let b = makeSession(location: locationB, secretKeys: InMemorySecretKeyStore())
        await b.load()
        try FileManager.default.createDirectory(at: locationB.directory, withIntermediateDirectories: true)
        SyncStateFile(zoneName: found.zoneName, engineState: nil, systemFields: found.systemFields,
                      headerChangedAt: found.headerChangedAt).save(to: SyncStateFile.url(in: locationB.directory))
        try await b.adoptCloudVault(found.file, password: Self.password, secretKeyText: secretKey.formatted)
        #expect(b.items.first?.content == banco.content)
        let syncB = CloudSync(session: b, directory: locationB.directory, testPrefix: prefix)
        syncB.start()
        await syncB.syncNow()

        // B edits and adds; A fetches.
        var edited = banco
        edited.content = .login(LoginItem(title: "Banco", username: "samuel", password: "senha-2"))
        try b.save(edited)
        let correio = VaultItem.login("Correio")
        try b.save(correio)
        let edited2 = await converge([syncB, syncA]) {
            if case .login(let login) = a.item(id: banco.id)?.content { return login.password == "senha-2" && a.items.count == 2 }
            return false
        }
        #expect(edited2)
        guard case .login(let onA) = a.item(id: banco.id)?.content else {
            Issue.record("A did not receive the edit")
            return
        }
        #expect(onA.password == "senha-2")
        #expect(onA.passwordHistory.map(\.password) == ["senha-1"])

        // A sends an item to the trash: B gets it in the trash too. A empties the trash: it leaves B as well.
        try a.moveToTrash(id: correio.id)
        #expect(await converge([syncA, syncB]) { b.item(id: correio.id)?.isInTrash == true })
        try a.deleteForGood(a.vaultTrash)
        #expect(await converge([syncA, syncB]) { b.item(id: correio.id) == nil })

        // Conflict: both edit the same item before syncing; the later edit (B) wins, A's password is kept.
        var fromA = try #require(a.item(id: banco.id))
        fromA.content = .login(LoginItem(title: "Banco", username: "samuel", password: "conflito-A"))
        try a.save(fromA, now: .now)
        var fromB = try #require(b.item(id: banco.id))
        fromB.content = .login(LoginItem(title: "Banco", username: "samuel", password: "conflito-B"))
        try b.save(fromB, now: .now.addingTimeInterval(5))
        let merged = await converge([syncA, syncB]) {
            [a, b].allSatisfy { session in
                guard case .login(let login) = session.item(id: banco.id)?.content else { return false }
                return login.password == "conflito-B" && login.passwordHistory.contains { $0.password == "conflito-A" }
            }
        }
        #expect(merged)
        for session in [a, b] {
            guard case .login(let login) = session.item(id: banco.id)?.content else { continue }
            #expect(login.password == "conflito-B")
            #expect(login.passwordHistory.contains { $0.password == "conflito-A" })
        }

        // A changes the master password: B accepts the signed header and unlocks with the new password.
        try await a.changeMasterPassword(current: Self.password, new: "senha nova bem comprida")
        let newHeader = try #require(a.currentHeader)
        #expect(await converge([syncA, syncB]) { b.currentHeader == newHeader })

        // Someone with access to the iCloud account swaps in a header made without the vault key: rejected.
        let zoneID = CKRecordZone.ID(zoneName: CloudRecords.zoneName(vaultID: try #require(a.vaultID), testPrefix: prefix),
                                     ownerName: CKCurrentUserDefaultName)
        let database = CKContainer(identifier: CloudRecords.containerIdentifier).privateCloudDatabase
        let serverHeader = try await database.record(for: CloudRecords.headerRecordID(zoneID: zoneID))
        let intruder = try UnlockedVault.create(password: "senha do invasor", secretKey: .generate(),
                                                iterations: testIterations, vaultID: try #require(a.vaultID))
        try CloudRecords.write(header: intruder.header, mac: try intruder.headerMAC(for: intruder.header),
                               changedAt: .now.addingTimeInterval(60), to: serverHeader)
        _ = try await database.save(serverHeader)
        #expect(await converge([syncB]) { syncB.securityWarning != nil })
        #expect(b.currentHeader == newHeader)
        b.lock()
        try await b.unlock(password: "senha nova bem comprida")

        // A attaches a file; B downloads only that file when it opens it.
        let original = Data((0..<200_000).map { UInt8($0 % 251) })
        let ref = try await a.addAttachment(to: banco.id, fileName: "contrato.pdf", contentType: "com.adobe.pdf", data: original)
        #expect(await converge([syncA, syncB], seconds: 90) {
            b.item(id: banco.id)?.attachments.contains(ref) == true
        })
        // Give the upload of the file itself a moment (it runs after the item is sent).
        for _ in 0..<30 where (try? await b.attachmentData(ref)) == nil {
            await syncA.syncNow()
            try? await Task.sleep(for: .seconds(1))
        }
        #expect(try await b.attachmentData(ref) == original)

        // Items written while A's sync was off (another build of the app, which syncs with the other iCloud
        // environment, imported them into the same vault): a later start sends them anyway.
        syncA.stop()
        let imported = (1...3).map { VaultItem.login("Importado \($0)") }
        try a.addImported(imported)
        let restartedA = CloudSync(session: a, directory: locationA.directory, testPrefix: prefix)
        restartedA.start()
        #expect(await converge([restartedA, syncB], seconds: 90) {
            imported.allSatisfy { b.item(id: $0.id) != nil }
        })

        restartedA.stop()
        syncB.stop()
        await Self.deleteTestZones()
    }
}
