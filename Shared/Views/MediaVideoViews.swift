import AVKit
import Combine
import FreedomCore
import SwiftUI

/// Opens one video of an album and plays it from memory with the system controls. While `isActive` is false (another
/// page of the iPhone viewer) nothing is decrypted or kept. It goes on from where it stopped, even in another launch.
struct MediaVideoPlayer: View {
    let ref: AttachmentRef
    var isActive = true
    @Environment(VaultSession.self) private var session
    @State private var video: MemoryVideo?
    @State private var player: AVPlayer?
    @State private var error: String?
    @State private var started = false
    /// Where it had stopped, in seconds.
    @State private var resumedAt: Double?

    var body: some View {
        ZStack {
            if let player {
                SystemPlayer(player: player)
                    .accessibilityLabel("Vídeo \(ref.fileName)")
                    .onReceive(player.publisher(for: \.timeControlStatus).receive(on: DispatchQueue.main)) { status in
                        if status == .playing { started = true }
                    }
                if !started {
                    // The system controls stay hidden until a tap: without this the video looks like a photo.
                    Button { player.play() } label: {
                        VStack(spacing: Spacing.sm) {
                            Image(systemName: "play.fill")
                                .font(.system(size: 26))
                                .frame(width: 68, height: 68)
                                .background(.black.opacity(0.65), in: Circle())
                            if let resumedAt {
                                Text("Continuar em \(AttachmentRef.timeText(resumedAt))")
                                    .font(.callout.weight(.medium)).monospacedDigit()
                                    .padding(.horizontal, Spacing.md).padding(.vertical, Spacing.xs)
                                    .background(.black.opacity(0.65), in: Capsule())
                            }
                        }
                        .foregroundStyle(.white)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(resumedAt.map { "Continuar o vídeo em \(AttachmentRef.timeText($0))" } ?? "Reproduzir vídeo")
                }
            } else if let error {
                ContentUnavailableView {
                    Label("Não foi possível abrir", systemImage: "video.slash")
                } description: {
                    Text(error)
                } actions: {
                    Button("Tentar de novo") { Task { await load() } }
                }
            } else {
                ProgressView().accessibilityLabel("Carregando o vídeo")
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .task(id: isActive ? ref.id : nil) {
            close()
            guard isActive else { return }
            await load()
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(1))
                guard !Task.isCancelled, let player, let duration = player.currentItem?.duration.seconds else { continue }
                // Watching counts as using Mídias: they do not close in the middle of a long video.
                if player.rate > 0 { session.keepMediaOpen() }
                session.noteMediaPosition(ref.id, seconds: player.currentTime().seconds, duration: duration)
            }
        }
        .onDisappear { close() }
    }

    private func load() async {
        error = nil
        do {
            let data = try await session.attachmentData(ref)
            guard !Task.isCancelled else { return }
            let video = MemoryVideo(data: data, contentType: ref.contentType)
            guard (try? await video.asset.load(.isPlayable)) == true else {
                if !Task.isCancelled { error = "Este aparelho não consegue reproduzir este vídeo." }
                return
            }
            guard !Task.isCancelled else { return }
            let player = AVPlayer(playerItem: AVPlayerItem(asset: video.asset))
            player.allowsExternalPlayback = false // stays on this device
            if let position = session.resume.media[ref.id], await MediaVideo.move(player, to: position.seconds) {
                resumedAt = position.seconds
            }
            guard !Task.isCancelled else { return }
            self.video = video
            self.player = player
        } catch is CancellationError {
        } catch {
            if !Task.isCancelled { self.error = error.localizedDescription }
        }
    }

    private func close() {
        player?.pause()
        player?.replaceCurrentItem(with: nil)
        player = nil
        video = nil
        started = false
        resumedAt = nil
    }
}

#if os(macOS)
private struct SystemPlayer: NSViewRepresentable {
    let player: AVPlayer

    func makeNSView(context: Context) -> AVPlayerView {
        let view = AVPlayerView()
        view.controlsStyle = .inline
        view.allowsPictureInPicturePlayback = false
        view.updatesNowPlayingInfoCenter = false
        view.player = player
        return view
    }

    func updateNSView(_ view: AVPlayerView, context: Context) {
        if view.player !== player { view.player = player }
    }

    static func dismantleNSView(_ view: AVPlayerView, coordinator: ()) { view.player = nil }
}
#else
private struct SystemPlayer: UIViewControllerRepresentable {
    let player: AVPlayer

    func makeUIViewController(context: Context) -> AVPlayerViewController {
        let controller = AVPlayerViewController()
        controller.allowsPictureInPicturePlayback = false
        // The lock screen and Control Center must not show what is being watched.
        controller.updatesNowPlayingInfoCenter = false
        controller.player = player
        return controller
    }

    func updateUIViewController(_ controller: AVPlayerViewController, context: Context) {
        if controller.player !== player { controller.player = player }
    }

    static func dismantleUIViewController(_ controller: AVPlayerViewController, coordinator: ()) { controller.player = nil }
}
#endif
