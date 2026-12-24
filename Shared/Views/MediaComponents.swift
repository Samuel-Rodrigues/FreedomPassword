import FreedomCore
import SwiftUI

/// "Álbuns" or "Galeria" in Mídias (docs/DESIGN.md §20).
enum MediaMode: String, CaseIterable {
    case albums
    case gallery

    var title: String {
        switch self {
        case .albums: "Álbuns"
        case .gallery: "Galeria"
        }
    }
}

/// A photo preview that fills its frame. It reserves its space while loading and tries again when it reappears.
struct MediaThumbnail: View {
    let ref: AttachmentRef
    @Environment(VaultSession.self) private var session
    @State private var image: CGImage?
    @State private var failed = false

    var body: some View {
        Color.secondary.opacity(0.12)
            .overlay {
                if let image {
                    Image(decorative: image, scale: 1).resizable().scaledToFill()
                } else if failed && ref.isVideo {
                    Image(systemName: "video").foregroundStyle(.secondary)
                } else if failed {
                    Image(systemName: "icloud.and.arrow.down").foregroundStyle(.secondary)
                }
            }
            .clipped()
            .contentShape(Rectangle())
            .task(id: ref.id) {
                image = await session.thumbnail(for: ref)
                failed = image == nil
            }
    }
}

/// Asks for the master password before anything of Mídias is shown (docs/DESIGN.md §20.3).
struct MediaLockView: View {
    @Environment(VaultSession.self) private var session

    var body: some View {
        AreaLockView(title: "Mídias trancadas", message: "Digite a senha mestra para ver seus álbuns, mesmo com o cofre aberto.",
                     action: "Abrir Mídias") { try await session.openMedia(password: $0) }
    }
}

/// Password screen of a part that stays locked with the vault open (Mídias, Navegador, Menus trancados).
struct AreaLockView: View {
    let title: String
    let message: String
    let action: String
    var fieldTitle = "Senha mestra"
    /// Throws if the password is wrong.
    let unlock: (String) async throws -> Void
    @State private var password = ""
    @State private var error: String?
    @State private var isChecking = false
    @FocusState private var isFocused: Bool

    var body: some View {
        VStack(spacing: Spacing.lg) {
            Image(systemName: "lock.fill").font(.system(size: 40)).foregroundStyle(.secondary).accessibilityHidden(true)
            VStack(spacing: Spacing.xs) {
                Text(title).font(.title2.weight(.bold)).accessibilityAddTraits(.isHeader)
                Text(message)
                    .foregroundStyle(.secondary).multilineTextAlignment(.center)
            }
            VStack(alignment: .leading, spacing: Spacing.xs) {
                FieldLabel(text: fieldTitle)
                PasswordField(title: fieldTitle, text: $password, boxed: true)
                    .focused($isFocused)
                    .onSubmit(open)
                if let error { InlineError(message: error) }
            }
            Button(action: open) {
                HStack(spacing: Spacing.sm) {
                    if isChecking { ProgressView().controlSize(.small) }
                    Text(action)
                }
                .frame(maxWidth: .infinity)
            }
            .buttonStyle(.borderedProminent)
            .tint(Color.fpAccent)
            .controlSize(.large)
            .disabled(isChecking || password.isEmpty)
        }
        .frame(maxWidth: 320)
        .padding(Spacing.xl)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        #if os(iOS)
        .background(Color(uiColor: .systemBackground)) // the field's own gray needs a white page behind it
        #endif
        .onAppear { isFocused = true }
    }

    private func open() {
        guard !isChecking, !password.isEmpty else { return }
        isChecking = true
        error = nil
        let typed = password
        Task {
            do {
                try await unlock(typed)
                password = ""
            } catch {
                self.error = error.localizedDescription
                password = ""
                isFocused = true
            }
            isChecking = false
        }
    }
}

/// First photo of an album; a lock for a sensitive one or while Mídias are closed, the kind icon for an empty one.
struct AlbumCover: View {
    let album: VaultItem
    var size: CGFloat?
    @Environment(VaultSession.self) private var session

    var body: some View {
        Group {
            if album.requiresConfirmation || !session.mediaIsOpen {
                placeholder("lock.fill")
            } else if let first = album.attachments.first {
                MediaThumbnail(ref: first)
            } else {
                placeholder(ItemKind.mediaAlbum.symbolName)
            }
        }
        .frame(width: size, height: size)
        .accessibilityHidden(true)
        .clipShape(RoundedRectangle(cornerRadius: size == nil ? Radius.block : Radius.field))
    }

    private func placeholder(_ symbol: String) -> some View {
        Color.secondary.opacity(0.15)
            .overlay { Image(systemName: symbol).font(size == nil ? .title : .body).foregroundStyle(.secondary) }
    }
}

/// Grid of photos; a click or tap opens one.
struct MediaGrid: View {
    let entries: [MediaEntry]
    let columns: [GridItem]
    var spacing: CGFloat = Spacing.sm
    var cornerRadius: CGFloat = Radius.field
    let open: (MediaEntry) -> Void

    var body: some View {
        LazyVGrid(columns: columns, spacing: spacing) {
            ForEach(entries) { entry in
                Button { open(entry) } label: {
                    MediaThumbnail(ref: entry.ref)
                        .aspectRatio(1, contentMode: .fit)
                        .overlay(alignment: .bottomTrailing) { VideoBadge(ref: entry.ref) }
                        .clipShape(RoundedRectangle(cornerRadius: cornerRadius))
                }
                .buttonStyle(.plain)
                .accessibilityLabel("\(entry.ref.isVideo ? "Vídeo, " : "")\(entry.ref.fileName), \(entry.date.formatted(date: .long, time: .omitted))")
                .accessibilityHint(entry.ref.isVideo ? "Abre o vídeo" : "Abre a foto")
            }
        }
    }
}

/// "▶ 0:38" on a video's cover.
struct VideoBadge: View {
    let ref: AttachmentRef

    var body: some View {
        if ref.isVideo {
            HStack(spacing: 3) {
                Image(systemName: "play.fill").font(.system(size: 8))
                if let text = ref.durationText { Text(text).font(.caption2.weight(.semibold)).monospacedDigit() }
            }
            .foregroundStyle(.white)
            .padding(.horizontal, 5)
            .padding(.vertical, 3)
            .background(.black.opacity(0.7), in: RoundedRectangle(cornerRadius: 5))
            .padding(5)
            .accessibilityHidden(true)
        }
    }
}

/// What the viewer opens on.
struct MediaViewerRequest: Identifiable {
    let entries: [MediaEntry]
    let start: UUID
    var id: UUID { start }
}

/// The viewer's strip of previews: the current photo is outlined and kept in sight.
struct MediaStrip: View {
    let entries: [MediaEntry]
    @Binding var current: UUID

    var body: some View {
        ScrollViewReader { proxy in
            ScrollView(.horizontal, showsIndicators: false) {
                LazyHStack(spacing: Spacing.xs) {
                    ForEach(entries) { entry in
                        Button { current = entry.id } label: {
                            MediaThumbnail(ref: entry.ref)
                                .frame(width: 48, height: 48)
                                .clipShape(RoundedRectangle(cornerRadius: Radius.field))
                                .padding(3)
                                .overlay {
                                    if entry.id == current {
                                        RoundedRectangle(cornerRadius: Radius.field + 2).strokeBorder(Color.fpAccentText, lineWidth: 2)
                                    }
                                }
                        }
                        .buttonStyle(.plain)
                        .id(entry.id)
                        .accessibilityLabel(entry.ref.fileName)
                        .accessibilityAddTraits(entry.id == current ? .isSelected : [])
                    }
                }
                .padding(.horizontal, Spacing.md)
            }
            .frame(height: 58)
            .onAppear { proxy.scrollTo(current, anchor: .center) }
            .onChange(of: current) { _, id in proxy.scrollTo(id, anchor: .center) }
        }
    }
}

/// Loads one photo for the viewer, scaled to a sane size off the main thread.
struct MediaPhotoLoader<Content: View>: View {
    let ref: AttachmentRef
    @ViewBuilder let content: (CGImage) -> Content
    @Environment(VaultSession.self) private var session
    @State private var image: CGImage?
    @State private var error: String?

    var body: some View {
        ZStack {
            if let image {
                content(image)
            } else if let error {
                ContentUnavailableView {
                    Label("Não foi possível abrir", systemImage: "photo.badge.exclamationmark")
                } description: {
                    Text(error)
                } actions: {
                    Button("Tentar de novo") { Task { await load() } }
                }
            } else {
                ProgressView().accessibilityLabel("Carregando a foto")
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .task(id: ref.id) { await load() }
    }

    private func load() async {
        image = nil
        error = nil
        do {
            let data = try await session.attachmentData(ref)
            let decoded = await Task.detached(priority: .userInitiated) {
                MediaImage.decode(data, maximumSide: MediaImage.viewerSide)
            }.value
            guard !Task.isCancelled else { return }
            image = decoded
            if decoded == nil { error = "O arquivo não é uma imagem que este aparelho consiga mostrar." }
        } catch is CancellationError {
        } catch {
            if !Task.isCancelled { self.error = error.localizedDescription }
        }
    }
}
