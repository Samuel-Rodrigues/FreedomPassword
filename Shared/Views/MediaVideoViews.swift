import AVKit
import Combine
import FreedomCore
import SwiftUI

/// Opens one video of an album and plays it from memory with the system controls. While `isActive` is false (another
/// page of the iPhone viewer) nothing is decrypted or kept.
struct MediaVideoPlayer: View {
    let ref: AttachmentRef
    var isActive = true
    @Environment(VaultSession.self) private var session
    @State private var video: MemoryVideo?
    @State private var player: AVPlayer?
    @State private var error: String?
    @State private var started = false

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
                        Image(systemName: "play.fill")
                            .font(.system(size: 26))
                            .foregroundStyle(.white)
                            .frame(width: 68, height: 68)
                            .background(.black.opacity(0.65), in: Circle())
                            .contentShape(Circle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Reproduzir vídeo")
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
            // Watching counts as using Mídias: they do not close in the middle of a long video.
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(20))
                if let player, player.rate > 0 { session.keepMediaOpen() }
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
