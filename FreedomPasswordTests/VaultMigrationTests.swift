import Foundation
import FreedomCore
import Testing
@testable import FreedomPassword

@MainActor
@Suite("Moving the Mac vault to the shared container")
struct VaultMigrationTests {
    private func locations() -> (old: VaultLocation, new: VaultLocation) {
        let root = FileManager.default.temporaryDirectory.appending(path: "migration-\(UUID().uuidString)", directoryHint: .isDirectory)
        return (VaultLocation(directory: root.appending(path: "Application Support/Freedom Password")),
                VaultLocation(directory: root.appending(path: "Group/Freedom Password")))
    }

    @Test func copiesEverythingAndKeepsTheOldFolder() async throws {
        let (old, new) = locations()
        _ = try await makeSession(location: old).createVault(password: "senha-de-teste-longa-1")
        try FileManager.default.createDirectory(at: old.backupsDirectory, withIntermediateDirectories: true)
        try Data("backup".utf8).write(to: old.backupsDirectory.appending(path: "cofre-20261201-000000.fpvault"))
        try Data("{}".utf8).write(to: old.directory.appending(path: "sync-production.json"))

        #expect(try VaultMigration.copyIfNeeded(from: old, to: new) == .copied)

        #expect(try Data(contentsOf: new.vaultURL) == Data(contentsOf: old.vaultURL))
        #expect(FileManager.default.fileExists(atPath: new.backupsDirectory.appending(path: "cofre-20261201-000000.fpvault").path))
        #expect(FileManager.default.fileExists(atPath: new.directory.appending(path: "sync-production.json").path))
        #expect(FileManager.default.fileExists(atPath: old.vaultURL.path))
    }

    @Test func runsOnlyOnce() async throws {
        let (old, new) = locations()
        _ = try await makeSession(location: old).createVault(password: "senha-de-teste-longa-1")
        #expect(try VaultMigration.copyIfNeeded(from: old, to: new) == .copied)
        let first = try Data(contentsOf: new.vaultURL)
        try Data("changed".utf8).write(to: old.vaultURL)
        #expect(try VaultMigration.copyIfNeeded(from: old, to: new) == .nothingToDo)
        #expect(try Data(contentsOf: new.vaultURL) == first)
    }

    @Test func nothingWithoutAnOldVault() throws {
        let (old, new) = locations()
        #expect(try VaultMigration.copyIfNeeded(from: old, to: new) == .nothingToDo)
        #expect(!FileManager.default.fileExists(atPath: new.directory.path))
    }

    @Test func refusesACorruptVault() throws {
        let (old, new) = locations()
        try FileManager.default.createDirectory(at: old.directory, withIntermediateDirectories: true)
        try Data("not a vault".utf8).write(to: old.vaultURL)
        #expect(throws: (any Error).self) { try VaultMigration.copyIfNeeded(from: old, to: new) }
        #expect(!FileManager.default.fileExists(atPath: new.vaultURL.path))
    }
}
