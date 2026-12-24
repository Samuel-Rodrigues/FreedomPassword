import AVFoundation
import CoreTransferable
import Foundation
import FreedomCore
import UniformTypeIdentifiers

/// Videos of an album (docs/DESIGN.md §20.4): cover and duration, a smaller copy when one passes the limit, and
/// playback from memory.
nonisolated enum MediaVideo {
    enum VideoError: LocalizedError {
        case cannotReduce

        var errorDescription: String? {
            "O vídeo é longo demais para caber em 50 MB, mesmo com a qualidade reduzida. Corte-o no app Fotos e tente de novo."
        }
    }

    /// Cover, date and duration of a video file; nil when this device cannot play it.
    static func preview(of url: URL) async -> MediaImage.Preview? {
        await preview(of: AVURLAsset(url: url))
    }

    static func preview(of asset: AVURLAsset) async -> MediaImage.Preview? {
        guard (try? await asset.load(.isPlayable)) == true,
              let duration = try? await asset.load(.duration), duration.isNumeric, duration.seconds > 0 else { return nil }
        let generator = AVAssetImageGenerator(asset: asset)
        generator.appliesPreferredTrackTransform = true
        generator.maximumSize = CGSize(width: MediaImage.previewSide, height: MediaImage.previewSide)
        // Half a second in: the very first frame is often black.
        let time = CMTime(seconds: min(0.5, duration.seconds / 2), preferredTimescale: 600)
        guard let image = try? await generator.image(at: time).image, let jpeg = MediaImage.jpeg(image) else { return nil }
        let created = try? await asset.load(.creationDate)
        return MediaImage.Preview(jpeg: jpeg, capturedAt: try? await created?.load(.dateValue), duration: duration.seconds)
    }

    /// Goes to a point before playing. AVFoundation refuses to move an item that is not ready yet.
    @MainActor static func move(_ player: AVPlayer, to seconds: Double) async -> Bool {
        for _ in 0..<200 where player.currentItem?.status == .unknown {
            guard !Task.isCancelled else { return false }
            try? await Task.sleep(for: .milliseconds(50))
        }
        guard player.currentItem?.status == .readyToPlay else { return false }
        return await player.seek(to: CMTime(seconds: seconds, preferredTimescale: 600), toleranceBefore: .zero, toleranceAfter: .zero)
    }

    /// Best quality first. Presets only scale down, never up.
    private static let presets = [
        AVAssetExportPresetHEVC1920x1080, AVAssetExportPreset1280x720, AVAssetExportPreset960x540,
        AVAssetExportPreset640x480, AVAssetExportPresetMediumQuality, AVAssetExportPresetLowQuality,
    ]

    /// Makes an MP4 copy of at most `limit` bytes, in the best quality that fits, in `MediaTemporary`. The caller
    /// deletes it. `progress` goes from 0 to 1 and starts again if a quality did not fit.
    static func reduce(_ url: URL, limit: Int = AttachmentRef.maximumSize,
                       progress: @escaping @Sendable (Double) -> Void = { _ in }) async throws -> URL {
        let asset = AVURLAsset(url: url)
        for preset in presets {
            try Task.checkCancellation()
            guard await AVAssetExportSession.compatibility(ofExportPreset: preset, with: asset, outputFileType: .mp4),
                  let session = AVAssetExportSession(asset: asset, presetName: preset) else { continue }
            session.outputFileType = .mp4
            session.shouldOptimizeForNetworkUse = true
            // The estimate skips qualities that clearly do not fit; the real size decides.
            if preset != presets.last, let estimate = try? await session.estimatedOutputFileLengthInBytes, estimate > limit { continue }
            let output = try MediaTemporary.newFile(extension: "mp4")
            session.outputURL = output
            if await run(session, progress: progress), fileSize(output) > 0, fileSize(output) <= limit { return output }
            MediaTemporary.remove(output)
        }
        try Task.checkCancellation()
        throw VideoError.cannotReduce
    }

    private static func run(_ session: AVAssetExportSession, progress: @escaping @Sendable (Double) -> Void) async -> Bool {
        // `progress`, `cancelExport` and `status` may be used from any thread while it exports.
        nonisolated(unsafe) let session = session
        let watcher = Task {
            while !Task.isCancelled {
                progress(Double(session.progress))
                try? await Task.sleep(for: .milliseconds(250))
            }
        }
        defer { watcher.cancel() }
        return await withTaskCancellationHandler {
            await withCheckedContinuation { continuation in
                session.exportAsynchronously { continuation.resume(returning: session.status == .completed) }
            }
        } onCancel: {
            session.cancelExport()
        }
    }

    static func fileSize(_ url: URL) -> Int {
        (try? FileManager.default.attributesOfItem(atPath: url.path)[.size] as? Int) ?? 0
    }
}

/// Unencrypted working copies while a video is being added: the system hands videos over as files, and the export
/// writes one. Never used for anything read from the vault. Deleted right after use, and at launch in case the app
/// was closed midway.
nonisolated enum MediaTemporary {
    static var directory: URL { FileManager.default.temporaryDirectory.appending(path: "MidiasTemporario", directoryHint: .isDirectory) }

    static func newFile(extension ext: String) throws -> URL {
        #if os(iOS)
        let attributes: [FileAttributeKey: Any] = [.posixPermissions: 0o700, .protectionKey: FileProtectionType.complete]
        #else
        let attributes: [FileAttributeKey: Any] = [.posixPermissions: 0o700]
        #endif
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true, attributes: attributes)
        return directory.appending(path: UUID().uuidString).appendingPathExtension(ext.isEmpty ? "mov" : ext)
    }

    static func copy(_ url: URL) throws -> URL {
        let target = try newFile(extension: url.pathExtension)
        try FileManager.default.copyItem(at: url, to: target)
        return target
    }

    /// Only ever deletes inside `directory`: never the user's own file.
    static func remove(_ url: URL?) {
        guard let url, url.deletingLastPathComponent().standardizedFileURL.path == directory.standardizedFileURL.path else { return }
        try? FileManager.default.removeItem(at: url)
    }

    static func removeAll() { try? FileManager.default.removeItem(at: directory) }
}

/// A video picked in Photos, as a working copy in `MediaTemporary`.
nonisolated struct PickedVideo: Transferable {
    let url: URL

    static var transferRepresentation: some TransferRepresentation {
        FileRepresentation(contentType: .movie) { SentTransferredFile($0.url) } importing: { received in
            PickedVideo(url: try MediaTemporary.copy(received.file))
        }
    }
}

/// Serves a decrypted video to AVFoundation straight from memory, so it is never written to disk.
nonisolated final class MemoryVideo: NSObject, AVAssetResourceLoaderDelegate, @unchecked Sendable {
    let asset: AVURLAsset
    private let data: Data
    private let contentType: String
    private let queue = DispatchQueue(label: "com.samuelrodrigues.FreedomPassword.video")

    init(data: Data, contentType: String) {
        self.data = data
        self.contentType = contentType
        let ext = UTType(contentType)?.preferredFilenameExtension ?? "mov"
        // Not a scheme the system knows, so every read comes to the delegate below.
        asset = AVURLAsset(url: URL(string: "fpmidia://video/\(UUID().uuidString).\(ext)")!)
        super.init()
        asset.resourceLoader.setDelegate(self, queue: queue)
    }

    func resourceLoader(_ resourceLoader: AVAssetResourceLoader,
                        shouldWaitForLoadingOfRequestedResource request: AVAssetResourceLoadingRequest) -> Bool {
        if let information = request.contentInformationRequest {
            information.contentType = contentType
            information.contentLength = Int64(data.count)
            information.isByteRangeAccessSupported = true
        }
        if let wanted = request.dataRequest {
            let start = Int(wanted.currentOffset)
            guard start <= data.count else {
                request.finishLoading(with: URLError(.badServerResponse))
                return true
            }
            let end = wanted.requestsAllDataToEndOfResource
                ? data.count : min(Int(wanted.requestedOffset) + wanted.requestedLength, data.count)
            if end > start { wanted.respond(with: data.subdata(in: start..<end)) }
        }
        request.finishLoading()
        return true
    }
}
