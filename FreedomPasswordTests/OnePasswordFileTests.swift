import Foundation
import FreedomCore
import Testing
@testable import FreedomPassword

@MainActor
@Suite("Importing a .1pux file")
struct OnePasswordFileTests {
    static let exportData = #"""
    {"accounts":[{"attrs":{},"vaults":[{"attrs":{"name":"Pessoal"},"items":[
      {"uuid":"a","createdAt":1700000000,"updatedAt":1700000000,"state":"active","categoryUuid":"001",
       "details":{"loginFields":[{"value":"ana","designation":"username","fieldType":"T"},
                                 {"value":"S3nha-Importada","designation":"password","fieldType":"P"}]},
       "overview":{"title":"Site","url":"https://site.com"}},
      {"uuid":"b","createdAt":1700000000,"updatedAt":1700000000,"state":"active","categoryUuid":"003",
       "details":{"notesPlain":"nota"},"overview":{"title":"Nota"}}]}]}]}
    """#

    /// Builds a real zip like 1Password does (export.attributes + export.data) in a temporary folder.
    private func makeExport() throws -> URL {
        let folder = FileManager.default.temporaryDirectory.appending(path: "1pux-\(UUID().uuidString)", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try Data(Self.exportData.utf8).write(to: folder.appending(path: "export.data"))
        try Data("{\"version\":3}".utf8).write(to: folder.appending(path: "export.attributes"))
        let zip = Process()
        zip.executableURL = URL(filePath: "/usr/bin/zip")
        zip.currentDirectoryURL = folder
        zip.arguments = ["-q", "teste.1pux", "export.data", "export.attributes"]
        try zip.run()
        zip.waitUntilExit()
        return folder.appending(path: "teste.1pux")
    }

    @Test func readsAndImportsOnce() async throws {
        let file = try makeExport()
        let result = try await OnePasswordFile.read(file)
        #expect(result.items.count == 2)

        let session = makeSession()
        _ = try await session.createVault(password: "senha-de-teste-longa-1")
        try await session.unlock(password: "senha-de-teste-longa-1")
        try session.addImported(OnePasswordImport.newItems(result.items, existing: session.items))
        #expect(session.items.count == 2)

        // Importing the same file again adds nothing.
        #expect(OnePasswordImport.newItems(result.items, existing: session.items).isEmpty)

        // The vault on disk has the items (reopen it).
        session.lock()
        try await session.unlock(password: "senha-de-teste-longa-1")
        #expect(session.items.contains { $0.title == "Site" })
    }

    @Test func rejectsANonZip() async throws {
        let file = FileManager.default.temporaryDirectory.appending(path: "nada-\(UUID().uuidString).1pux")
        try Data("não é zip".utf8).write(to: file)
        await #expect(throws: (any Error).self) { try await OnePasswordFile.read(file) }
    }
}
