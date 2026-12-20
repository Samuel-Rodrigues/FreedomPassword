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

/// First photo of an album; a lock for a sensitive one, the kind icon for an empty one.
struct AlbumCover: View {
    let album: VaultItem
    var size: CGFloat?

    var body: some View {
        Group {
            if album.requiresConfirmation {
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
                        .clipShape(RoundedRectangle(cornerRadius: cornerRadius))
                }
                .buttonStyle(.plain)
                .accessibilityLabel("\(entry.ref.fileName), \(entry.date.formatted(date: .long, time: .omitted))")
                .accessibilityHint("Abre a foto")
            }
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
