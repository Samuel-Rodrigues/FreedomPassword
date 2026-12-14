import Foundation
import FreedomCore

/// Opens a 1Password `.1pux` export (a zip) and reads its `export.data` straight into memory: nothing from it is
/// written to disk. Uses the system's `unzip`, since Foundation has no zip reader.
nonisolated enum OnePasswordFile {
    enum ReadError: LocalizedError {
        case unreadable

        var errorDescription: String? {
            "Não foi possível ler esse arquivo. Exporte de novo no 1Password, no formato 1PUX."
        }
    }

    /// Larger than any real export.data, small enough not to exhaust memory on a wrong file.
    static let maximumSize = 512 * 1024 * 1024

    static func read(_ url: URL) async throws -> OnePasswordImport.Result {
        try await Task.detached(priority: .userInitiated) {
            let data = try exportData(of: url)
            do {
                return try OnePasswordImport.parse(exportData: data)
            } catch {
                throw ReadError.unreadable
            }
        }.value
    }

    private static func exportData(of url: URL) throws -> Data {
        let process = Process()
        process.executableURL = URL(filePath: "/usr/bin/unzip")
        process.arguments = ["-p", url.path, "export.data"]
        let output = Pipe()
        process.standardOutput = output
        process.standardError = FileHandle.nullDevice
        try process.run()
        var data = Data()
        while let chunk = try output.fileHandleForReading.read(upToCount: 1 << 20), !chunk.isEmpty {
            data.append(chunk)
            if data.count > maximumSize {
                process.terminate()
                throw ReadError.unreadable
            }
        }
        process.waitUntilExit()
        guard process.terminationStatus == 0, !data.isEmpty else { throw ReadError.unreadable }
        return data
    }
}
