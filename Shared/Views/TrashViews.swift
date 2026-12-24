import FreedomCore
import SwiftUI

/// What is in a row of the trash: the item's icon, a cofre's badge, a file or a passkey.
struct TrashEntryIcon: View {
    let entry: TrashEntry
    var size: CGFloat = 32

    var body: some View {
        switch entry.content {
        case .item:
            if let group = entry.item.vaultGroup {
                let look = ScopePresentation(group)
                GroupBadge(systemName: look.systemName, color: look.color, size: size)
            } else {
                ItemIcon(kind: entry.item.kind, size: size)
            }
        case .attachment:
            Image(systemName: "paperclip")
                .font(.system(size: size * 0.5))
                .foregroundStyle(.secondary)
                .frame(width: size, height: size)
                .background(.secondary.opacity(0.15), in: RoundedRectangle(cornerRadius: size * 0.22))
                .accessibilityHidden(true)
        case .passkey:
            PasskeyBadge(size: size).accessibilityHidden(true)
        }
    }
}

/// The text of a borderless button; on the iPhone the area to touch is 44 pt high, not only the letters.
struct TouchLabel: View {
    let title: String

    var body: some View {
        Text(title).fontWeight(.semibold).foregroundStyle(Color.fpAccentText) // the Mac draws borderless buttons gray
            #if os(iOS)
            .frame(minHeight: 44)
            .contentShape(Rectangle())
            #endif
    }
}

/// Icon, name, what it was and how long it still stays.
struct TrashEntryLabel: View {
    let entry: TrashEntry
    var iconSize: CGFloat = 32

    var body: some View {
        HStack(spacing: Spacing.md) {
            TrashEntryIcon(entry: entry, size: iconSize)
            VStack(alignment: .leading, spacing: 2) {
                Text(entry.title).lineLimit(1).truncationMode(.middle)
                Text(entry.detail()).font(.footnote).foregroundStyle(.secondary).lineLimit(2)
            }
        }
        .accessibilityElement(children: .combine)
    }
}

/// "Tudo", "Logins", "Anexos"…: only the types that are in the trash.
struct TrashFilterBar: View {
    let entries: [TrashEntry]
    @Binding var filter: TrashFilter

    var body: some View {
        let present = TrashFilter.present(in: entries)
        ScrollView(.horizontal) {
            HStack(spacing: Spacing.sm) {
                ForEach(present, id: \.self) { option in
                    Button(option.title) { filter = option }
                        .buttonStyle(.bordered)
                        .buttonBorderShape(.capsule)
                        .tint(filter == option ? Color.fpAccentText : .secondary)
                        .fontWeight(filter == option ? .semibold : .regular)
                        .accessibilityAddTraits(filter == option ? .isSelected : [])
                        #if os(iOS)
                        .frame(minHeight: 44)
                        #endif
                }
            }
        }
        .scrollIndicators(.never)
        .onChange(of: present) { _, now in if !now.contains(filter) { filter = .all } }
    }
}

/// The trash of Mídias (docs/DESIGN.md §24): photos and videos, or whole albums. It exists only while Mídias are open.
struct MediaTrashView: View {
    /// Opens a photo; the viewer is not the same on the Mac and on the iPhone.
    let open: (MediaViewerRequest) -> Void
    @Environment(VaultSession.self) private var session
    @Environment(\.dismiss) private var dismiss
    @State private var section = Section.photos
    @State private var pending: [TrashEntry] = []
    @State private var error: String?

    enum Section { case photos, albums }

    private var photos: [TrashEntry] { session.mediaTrash.filter { $0.content != .item } }
    private var albums: [TrashEntry] { session.mediaTrash.filter { $0.content == .item } }

    var body: some View {
        let all = session.mediaTrash
        let shown = section == .photos ? photos : albums
        ScrollView {
            VStack(spacing: Spacing.lg) {
                Picker("Mostrar", selection: $section) {
                    Text("Fotos e vídeos (\(photos.count))").tag(Section.photos)
                    Text("Álbuns (\(albums.count))").tag(Section.albums)
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                if let error { InlineError(message: error) }
                if shown.isEmpty {
                    ContentUnavailableView(section == .photos ? "Nenhuma foto ou vídeo na lixeira" : "Nenhum álbum na lixeira",
                                           systemImage: "trash",
                                           description: Text("O que você apagar das Mídias fica aqui por \(TrashText.days) dias, e dá para restaurar."))
                        .padding(.top, Spacing.xxl)
                } else {
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 150, maximum: 260), spacing: Spacing.md)], spacing: Spacing.lg) {
                        ForEach(shown) { tile($0) }
                    }
                }
                if !all.isEmpty {
                    Text("Ocupa espaço até sair da lixeira: \(AttachmentFormatting.size(all.reduce(0) { $0 + $1.size })).")
                        .font(.footnote).foregroundStyle(.secondary)
                }
            }
            .padding(Spacing.lg)
        }
        .navigationTitle("Lixeira de Mídias")
        .toolbar {
            ToolbarItem(placement: .cancellationAction) { Button("Fechar") { dismiss() } }
            ToolbarItem(placement: .destructiveAction) {
                Button("Esvaziar", role: .destructive) { pending = all }.tint(Color.fpDanger).disabled(all.isEmpty)
            }
        }
        .confirmationDialog(question, isPresented: Binding(get: { !pending.isEmpty }, set: { if !$0 { pending = [] } }),
                            titleVisibility: .visible, presenting: pending.isEmpty ? nil : pending) { entries in
            Button("Apagar de vez", role: .destructive) { perform { try session.deleteForGood(entries) } }
            Button("Cancelar", role: .cancel) {}
        } message: { _ in
            Text("Sai de todos os aparelhos e não dá para recuperar.")
        }
        .onAppear { if photos.isEmpty && !albums.isEmpty { section = .albums } }
        .onChange(of: session.mediaIsOpen) { _, isOpen in if !isOpen { dismiss() } }
    }

    private var question: String {
        pending.count == 1 ? "Apagar “\(pending[0].title)” de vez?" : "Apagar de vez o que está na lixeira?"
    }

    private func tile(_ entry: TrashEntry) -> some View {
        VStack(alignment: .leading, spacing: Spacing.xs) {
            picture(entry)
                .overlay(alignment: .topLeading) {
                    Text(TrashText.left(entry.deletedAt))
                        .font(.caption.weight(.semibold)).foregroundStyle(.white)
                        .padding(.horizontal, 7).padding(.vertical, 4)
                        .background(.black.opacity(0.7), in: Capsule())
                        .padding(6)
                        .accessibilityHidden(true) // said with the name below
                }
            VStack(alignment: .leading, spacing: 1) {
                Text(entry.title).font(.subheadline.weight(.medium)).lineLimit(1).truncationMode(.middle)
                Text(entry.content == .item ? MediaLibrary.countText(entry.item.attachments) : entry.origin)
                    .font(.caption).foregroundStyle(.secondary).lineLimit(1)
            }
            .accessibilityElement(children: .combine)
            .accessibilityValue(TrashText.left(entry.deletedAt))
            HStack(spacing: Spacing.sm) {
                Button { perform { try session.restore(entry) } } label: { Text("Restaurar").frame(minHeight: labelHeight) }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .accessibilityLabel("Restaurar \(entry.title)")
                Button(role: .destructive) { pending = [entry] } label: {
                    Image(systemName: "trash").frame(minWidth: labelHeight, minHeight: labelHeight)
                }
                    .tint(Color.fpDanger)
                    .accessibilityLabel("Apagar \(entry.title) de vez")
                    .help("Apagar de vez")
            }
            .buttonStyle(.bordered)
        }
    }

    /// With the padding of a bordered button, 44 pt to touch on the iPhone.
    private var labelHeight: CGFloat? {
        #if os(iOS)
        30
        #else
        nil
        #endif
    }

    @ViewBuilder
    private func picture(_ entry: TrashEntry) -> some View {
        switch entry.content {
        case .attachment(let ref) where !entry.item.requiresConfirmation:
            Button {
                let entries = photos.compactMap { photo -> MediaEntry? in
                    guard case .attachment(let ref) = photo.content, !photo.item.requiresConfirmation else { return nil }
                    return MediaEntry(albumID: photo.item.id, albumTitle: photo.item.title, ref: ref)
                }
                open(MediaViewerRequest(entries: entries, start: ref.id))
            } label: {
                MediaThumbnail(ref: ref)
                    .frame(height: 124)
                    .overlay(alignment: .bottomTrailing) { VideoBadge(ref: ref) }
                    .clipShape(RoundedRectangle(cornerRadius: Radius.block))
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Ver \(entry.title)")
        case .attachment, .passkey:
            // The photo of a sensitive album: only after it is back there.
            Color.secondary.opacity(0.15)
                .overlay { Image(systemName: "lock.fill").foregroundStyle(.secondary) }
                .frame(height: 124)
                .clipShape(RoundedRectangle(cornerRadius: Radius.block))
                .accessibilityHidden(true)
        case .item:
            AlbumCover(album: entry.item).frame(height: 124)
        }
    }

    private func perform(_ action: () throws -> Void) {
        do {
            try action()
            error = nil
        } catch {
            self.error = error.localizedDescription
        }
    }
}

/// "“Netflix” foi para a lixeira · Desfazer", for a few seconds after something is deleted.
private struct UndoToast: ViewModifier {
    /// The photos of an album are only named inside Mídias.
    let inMedia: Bool
    let undone: (TrashEntry) -> Void
    @Environment(VaultSession.self) private var session
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var error: String?

    private var offer: VaultSession.UndoOffer? {
        guard let offer = session.undoOffer else { return nil }
        return inMedia || offer.entry.item.kind != .mediaAlbum || offer.entry.content == .item ? offer : nil
    }

    func body(content: Content) -> some View {
        content
            .overlay(alignment: .bottom) {
                if let offer {
                    HStack(spacing: Spacing.md) {
                        Text("“\(offer.entry.title)” foi para a lixeira").lineLimit(1).truncationMode(.middle)
                        Button { undo(offer.entry) } label: { TouchLabel(title: "Desfazer") }
                            .buttonStyle(.borderless)
                    }
                    .font(.callout)
                    .padding(.horizontal, Spacing.lg)
                    #if os(macOS)
                    .padding(.vertical, Spacing.sm)
                    #endif
                    .background(.regularMaterial, in: Capsule())
                    .overlay(Capsule().strokeBorder(.separator))
                    .padding(.horizontal, Spacing.lg)
                    .padding(.bottom, Spacing.md)
                    .transition(reduceMotion ? .opacity : .move(edge: .bottom).combined(with: .opacity))
                    .accessibilityElement(children: .contain)
                }
            }
            .animation(.easeOut(duration: 0.2), value: offer)
            .onChange(of: offer?.id) { _, id in
                if id != nil, let offer {
                    AccessibilityNotification.Announcement("“\(offer.entry.title)” foi para a lixeira").post()
                }
            }
            .alert("Não foi possível desfazer", isPresented: Binding(get: { error != nil }, set: { if !$0 { error = nil } })) {
                Button("OK") {}
            } message: { Text(error ?? "") }
    }

    private func undo(_ entry: TrashEntry) {
        do {
            try session.restore(entry)
            undone(entry)
        } catch {
            self.error = error.localizedDescription
        }
    }
}

extension View {
    func undoToast(inMedia: Bool = false, undone: @escaping (TrashEntry) -> Void = { _ in }) -> some View {
        modifier(UndoToast(inMedia: inMedia, undone: undone))
    }
}
