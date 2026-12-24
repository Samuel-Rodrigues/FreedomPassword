import Foundation
import Observation
import os
import WebKit

/// Files the browser saves. Mac: the Downloads folder, marked as coming from the internet so Gatekeeper checks them.
/// iPhone: a temporary folder, emptied at launch; the user keeps a file with "Salvar ou compartilhar".
@Observable
final class BrowserDownloads: NSObject {
    enum Status: Equatable { case running, done, failed(String) }

    struct Entry: Identifiable {
        let id = UUID()
        let name: String
        let file: URL
        let progress: Progress
        var status: Status = .running
    }

    private(set) var entries: [Entry] = []
    var isRunning: Bool { entries.contains { $0.status == .running } }

    @ObservationIgnored private var active: [ObjectIdentifier: (download: WKDownload, id: UUID?, allowed: (String) async -> Bool)] = [:]
    @ObservationIgnored private let folder: URL

    init(folder: URL = BrowserDownloads.defaultFolder) {
        self.folder = folder
        super.init()
        #if os(iOS)
        try? FileManager.default.removeItem(at: folder)
        #endif
    }

    nonisolated static var defaultFolder: URL {
        #if os(macOS)
        URL.downloadsDirectory
        #else
        URL.temporaryDirectory.appending(path: "Downloads", directoryHint: .isDirectory)
        #endif
    }

    /// - Parameter allowed: asks the user, given the file name.
    func start(_ download: WKDownload, allowed: @escaping (String) async -> Bool) {
        active[ObjectIdentifier(download)] = (download, nil, allowed)
        download.delegate = self
    }

    func cancel(_ id: Entry.ID) {
        guard let (key, item) = active.first(where: { $0.value.id == id }) else { return }
        active[key] = nil
        item.download.cancel { _ in }
        finish(id, .failed("Cancelado"))
    }

    /// Clears the list; the files on the Mac stay where they are.
    func clearList() {
        for entry in entries where entry.status != .running {
            #if os(iOS)
            try? FileManager.default.removeItem(at: entry.file)
            #endif
        }
        entries.removeAll { $0.status != .running }
    }

    private func finish(_ id: UUID?, _ status: Status) {
        guard let index = entries.firstIndex(where: { $0.id == id }) else { return }
        entries[index].status = status
    }

    /// A name with no folder in it and not hidden: "../../.zshrc" becomes "zshrc".
    nonisolated static func safeName(_ suggested: String) -> String {
        let last = suggested.replacingOccurrences(of: "\\", with: "/").split(separator: "/").last.map(String.init) ?? ""
        let cleaned = String(last.unicodeScalars.filter { !CharacterSet.controlCharacters.contains($0) })
            .replacingOccurrences(of: ":", with: "-").trimmingCharacters(in: .whitespaces)
        let visible = String(cleaned.drop { $0 == "." })
        return visible.isEmpty ? "arquivo" : String(visible.suffix(200))
    }

    /// "nota.pdf", "nota 2.pdf"…: never replaces a file.
    nonisolated static func freeURL(for name: String, in folder: URL) -> URL {
        var url = folder.appending(path: name)
        let base = url.deletingPathExtension().lastPathComponent, suffix = url.pathExtension
        var number = 2
        while FileManager.default.fileExists(atPath: url.path) {
            url = folder.appending(path: suffix.isEmpty ? "\(base) \(number)" : "\(base) \(number).\(suffix)")
            number += 1
        }
        return url
    }
}

extension BrowserDownloads: WKDownloadDelegate {
    func download(_ download: WKDownload, decideDestinationUsing response: URLResponse, suggestedFilename: String) async -> URL? {
        let key = ObjectIdentifier(download)
        let name = Self.safeName(suggestedFilename)
        guard let item = active[key], await item.allowed(name) else {
            active[key] = nil
            return nil
        }
        do {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        } catch {
            Log.app.error("No downloads folder: \(error.localizedDescription, privacy: .public)")
            active[key] = nil
            return nil
        }
        let file = Self.freeURL(for: name, in: folder)
        let entry = Entry(name: file.lastPathComponent, file: file, progress: download.progress)
        entries.insert(entry, at: 0)
        active[key]?.id = entry.id
        return file
    }

    func downloadDidFinish(_ download: WKDownload) {
        guard let item = active.removeValue(forKey: ObjectIdentifier(download)),
              let entry = entries.first(where: { $0.id == item.id }) else { return }
        #if os(macOS)
        var file = entry.file
        var values = URLResourceValues()
        values.quarantineProperties = [kLSQuarantineAgentNameKey as String: "Freedom Password",
                                       kLSQuarantineTypeKey as String: kLSQuarantineTypeWebDownload as String]
        do {
            try file.setResourceValues(values)
        } catch {
            // Without the mark Gatekeeper would not check it.
            try? FileManager.default.removeItem(at: file)
            finish(item.id, .failed("Não foi possível marcar o arquivo como baixado da internet"))
            return
        }
        #endif
        finish(item.id, .done)
    }

    func download(_ download: WKDownload, didFailWithError error: any Error, resumeData: Data?) {
        guard let item = active.removeValue(forKey: ObjectIdentifier(download)) else { return }
        finish(item.id, .failed(error.localizedDescription))
    }
}
