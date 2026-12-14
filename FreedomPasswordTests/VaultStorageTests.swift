import Foundation
import FreedomCore
import Testing
@testable import FreedomPassword

@Suite("Vault storage and backups")
struct VaultStorageTests {
    let storage = VaultStorage(location: makeTemporaryLocation())

    func sampleFile() throws -> VaultFile {
        VaultFile(header: try UnlockedVault.create(password: "senha de teste longa", secretKey: .generate(),
                                                   iterations: testIterations).header)
    }

    @Test func missingFileLoadsAsNil() throws {
        #expect(try storage.load() == nil)
    }

    @Test func saveThenLoad() throws {
        let file = try sampleFile()
        try storage.save(file, keepingBackups: 10)
        #expect(try storage.load() == file)
        let attributes = try FileManager.default.attributesOfItem(atPath: storage.location.vaultURL.path)
        #expect((attributes[.posixPermissions] as? Int) == 0o600)
        #expect(storage.backups().isEmpty) // nothing to back up on the first save
    }

    @Test func backsUpPreviousVersionAtMostEveryTenMinutes() throws {
        let start = Date(timeIntervalSince1970: 2_000_000_000)
        var file = try sampleFile()
        try storage.save(file, keepingBackups: 10, now: start)
        file.items.append(EncryptedItem(id: UUID(), version: 1, modifiedAt: start, ciphertext: Data(repeating: 1, count: 40)))
        try storage.save(file, keepingBackups: 10, now: start.addingTimeInterval(60))
        #expect(storage.backups().count == 1)
        // A second edit within 10 minutes does not add another backup.
        try storage.save(file, keepingBackups: 10, now: start.addingTimeInterval(120))
        #expect(storage.backups().count == 1)
        try storage.save(file, keepingBackups: 10, now: start.addingTimeInterval(60 + VaultStorage.backupInterval))
        #expect(storage.backups().count == 2)
        // The first backup holds the original (item-less) version.
        let oldest = try VaultFile.decode(from: Data(contentsOf: try #require(storage.backups().last)))
        #expect(oldest.items.isEmpty)
    }

    @Test func keepsOnlyTheNewestBackups() throws {
        let file = try sampleFile()
        let start = Date(timeIntervalSince1970: 2_000_000_000)
        for step in 0..<8 {
            try storage.save(file, keepingBackups: 3, now: start.addingTimeInterval(Double(step) * 3600))
        }
        let backups = storage.backups()
        #expect(backups.count == 3)
        #expect(backups.first?.lastPathComponent == VaultStorage.backupName(for: start.addingTimeInterval(7 * 3600)))
        try storage.pruneBackups(keeping: 1)
        #expect(storage.backups().count == 1)
    }

    @Test func backupNamesRoundTrip() {
        let date = Date(timeIntervalSince1970: 1_800_000_000)
        let url = URL(filePath: "/tmp/" + VaultStorage.backupName(for: date))
        #expect(VaultStorage.backupDate(from: url) == date)
        #expect(VaultStorage.backupName(for: date) == "cofre-20270115-080000.fpvault")
    }
}
