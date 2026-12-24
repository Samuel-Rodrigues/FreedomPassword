import FreedomCore
import PhotosUI
import SwiftUI
import UniformTypeIdentifiers
import VisionKit

/// The Mídias tab: albums in two columns, or every photo by month (docs/DESIGN.md §20.2).
struct MediaView: View {
    @Environment(AppModel.self) private var model
    @Environment(VaultSession.self) private var session
    @AppStorage("mediaMode") private var mode: MediaMode = .albums
    @State private var search = ""
    @State private var path: [UUID] = []
    @State private var editor: EditorRequest?
    @State private var viewer: MediaViewerRequest?
    @State private var showsSensitive = false
    @State private var filter = MediaFilter.all
    @State private var showTrash = false

    private var albums: [VaultItem] {
        ItemQuery.results(session.scopedItems, selection: .kind(.mediaAlbum), search: search, order: .modified)
    }

    var body: some View {
        NavigationStack(path: $path) {
            Group {
                if session.mediaIsOpen { library } else { MediaLockView() }
            }
            .background(Color(uiColor: .systemGroupedBackground))
            .navigationTitle(session.groups.isEmpty || !session.mediaIsOpen ? "Mídias"
                                : "Mídias · \(ScopePresentation(session.effectiveScope, session: session).title)")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                if session.mediaIsOpen {
                    ToolbarItem(placement: .topBarLeading) {
                        Button { session.closeMedia() } label: { Label("Trancar Mídias", systemImage: "lock") }
                    }
                    ToolbarItem(placement: .topBarTrailing) {
                        Button { showTrash = true } label: { Label("Lixeira de Mídias", systemImage: "trash") }
                    }
                    ToolbarItem(placement: .topBarTrailing) {
                        Button { editor = .new(.mediaAlbum) } label: { Label("Novo álbum", systemImage: "plus") }
                    }
                }
            }
            .navigationDestination(for: UUID.self) { MediaAlbumView(albumID: $0) }
            .undoToast(inMedia: true)
            .sheet(isPresented: $showTrash) { MediaTrashSheet() }
            .sheet(item: $editor) { request in
                ItemEditorView(request: request) { item in
                    try session.save(item)
                    path = [item.id]
                }
            }
            .fullScreenCover(item: $viewer) { MediaViewer(request: $0) }
            .onChange(of: session.mediaIsOpen) { _, _ in showsSensitive = false }
        }
    }

    private var library: some View {
        @Bindable var session = session
        return ScrollView {
                Picker("Ver como", selection: $mode) {
                    ForEach(MediaMode.allCases, id: \.self) { Text($0.title).tag($0) }
                }
                .pickerStyle(.segmented)
                .padding(.horizontal, Spacing.lg)
                .padding(.vertical, Spacing.sm)
                if albums.isEmpty {
                    emptyState.padding(.top, 80)
                } else if mode == .albums {
                    albumGrid
                } else {
                    gallery
                }
            }
            .toolbarTitleMenu {
                if !session.groups.isEmpty {
                    Picker("Cofre", selection: $session.scope) {
                        Label("Todos os cofres", systemImage: "square.stack").tag(VaultScope.all)
                        ForEach(session.groups) { group in
                            Label(group.title, systemImage: GroupSymbol(stored: group.vaultGroup?.symbol ?? "").systemName)
                                .tag(VaultScope.group(group.id))
                        }
                        Label("Sem cofre", systemImage: "tray").tag(VaultScope.ungrouped)
                    }
                }
            }
            .searchable(text: $search, placement: .navigationBarDrawer(displayMode: .always), prompt: "Buscar álbum")
    }

    private var albumGrid: some View {
        LazyVGrid(columns: [GridItem(.flexible(), spacing: Spacing.md), GridItem(.flexible())], spacing: Spacing.lg) {
            ForEach(albums) { album in
                NavigationLink(value: album.id) {
                    VStack(alignment: .leading, spacing: 2) {
                        AlbumCover(album: album)
                            .frame(height: 134)
                            .frame(maxWidth: .infinity)
                            .clipShape(RoundedRectangle(cornerRadius: 12))
                            .padding(.bottom, Spacing.xs)
                        HStack(spacing: Spacing.xs) {
                            Text(album.title).font(.subheadline.weight(.semibold)).lineLimit(1)
                            if album.isFavorite {
                                Image(systemName: "star.fill").font(.caption2).foregroundStyle(Color.fpWarning)
                                    .accessibilityLabel("Favorito")
                            }
                        }
                        Text(ItemFormatting.subtitle(of: album)).font(.footnote).foregroundStyle(.secondary)
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityElement(children: .combine)
            }
        }
        .padding(.horizontal, Spacing.lg)
        .padding(.bottom, Spacing.xl)
    }

    private var gallery: some View {
        let months = MediaLibrary.months(albums, includingSensitive: showsSensitive, filter: filter)
        let entries = months.flatMap(\.entries)
        let hidden = albums.count { $0.requiresConfirmation }
        return LazyVStack(alignment: .leading, spacing: Spacing.lg) {
            // Only once there is a video: before that there is nothing to choose.
            if albums.contains(where: { $0.attachments.contains(where: \.isVideo) }) || filter != .all {
                HStack(spacing: Spacing.sm) {
                    ForEach(MediaFilter.allCases, id: \.self) { option in
                        Button(option.title) { filter = option }
                            .buttonStyle(.bordered)
                            .buttonBorderShape(.capsule)
                            .tint(filter == option ? Color.fpAccentText : .secondary)
                            .fontWeight(filter == option ? .semibold : .regular)
                            .accessibilityAddTraits(filter == option ? .isSelected : [])
                            .frame(minHeight: 44)
                    }
                }
                .padding(.horizontal, Spacing.lg)
            }
            ForEach(months) { month in
                VStack(alignment: .leading, spacing: Spacing.sm) {
                    HStack(alignment: .firstTextBaseline, spacing: Spacing.sm) {
                        Text(month.title).font(.headline).accessibilityAddTraits(.isHeader)
                        Text(MediaLibrary.countText(month.entries.map(\.ref))).font(.footnote).foregroundStyle(.secondary)
                    }
                    .padding(.horizontal, Spacing.lg)
                    MediaGrid(entries: month.entries, columns: MediaAlbumView.columns, spacing: 2, cornerRadius: 0) { entry in
                        viewer = MediaViewerRequest(entries: entries, start: entry.id)
                    }
                }
            }
            if months.isEmpty {
                Text(filter == .videos ? "Nenhum vídeo para mostrar." : "Nenhuma foto para mostrar.").foregroundStyle(.secondary).frame(maxWidth: .infinity).padding(.top, 60)
            }
            if hidden > 0 { sensitiveNote(hidden) }
        }
        .padding(.bottom, Spacing.xl)
    }

    private func sensitiveNote(_ count: Int) -> some View {
        VStack(spacing: 0) {
            Label(showsSensitive ? "Mostrando também os álbuns sensíveis."
                    : count == 1 ? "1 álbum sensível não aparece aqui." : "\(count) álbuns sensíveis não aparecem aqui.",
                  systemImage: showsSensitive ? "lock.open" : "lock")
                .font(.footnote).foregroundStyle(.secondary)
            Button(showsSensitive ? "Ocultar" : "Mostrar com \(Biometry.name)…") {
                if showsSensitive {
                    showsSensitive = false
                } else {
                    Task {
                        if await model.confirmationGate.confirmOnce(reason: "mostrar os álbuns sensíveis na galeria") {
                            showsSensitive = true
                        }
                    }
                }
            }
            .font(.subheadline)
            .frame(minHeight: 44)
        }
        .frame(maxWidth: .infinity)
    }

    @ViewBuilder
    private var emptyState: some View {
        if search.isEmpty {
            ContentUnavailableView {
                Label("Nenhum álbum ainda", systemImage: ItemKind.mediaAlbum.symbolName)
            } description: {
                Text("Guarde fotos e vídeos criptografados no cofre, separados por álbum.")
            } actions: {
                Button("Novo álbum") { editor = .new(.mediaAlbum) }
            }
        } else {
            ContentUnavailableView.search(text: search)
        }
    }
}

/// The trash of Mídias, with the iPhone's viewer.
private struct MediaTrashSheet: View {
    @State private var viewer: MediaViewerRequest?

    var body: some View {
        NavigationStack {
            MediaTrashView { viewer = $0 }.navigationBarTitleDisplayMode(.inline)
        }
        .fullScreenCover(item: $viewer) { MediaViewer(request: $0) }
    }
}

/// One album: photos in three columns, notes, and adding from Photos, the camera, a scan or Files.
struct MediaAlbumView: View {
    static let columns = Array(repeating: GridItem(.flexible(), spacing: 2), count: 3)

    @Environment(AppModel.self) private var model
    @Environment(VaultSession.self) private var session
    @Environment(\.dismiss) private var dismiss
    let albumID: UUID
    @State private var isRevealed = false
    @State private var editing: EditorRequest?
    @State private var viewer: MediaViewerRequest?
    @State private var choosingPhotos = false
    @State private var photos: [PhotosPickerItem] = []
    @State private var takingPhoto = false
    @State private var scanning = false
    @State private var choosingFiles = false
    @State private var progress: (done: Int, total: Int)?
    @State private var errors: [String] = []

    /// A video over the limit, waiting for the user's choice; `url` is a working copy.
    @State private var oversized: [Oversized] = []
    @State private var reducing: (name: String, fraction: Double)?

    private struct Oversized {
        let name: String
        let url: URL
        let preview: MediaImage.Preview
    }

    /// Something still to be read, so a large selection is not all in memory at once.
    private struct Pending {
        let name: String
        let type: String
        let source: Source

        enum Source {
            case photo(() async -> Data?)
            /// Gives a working copy in `MediaTemporary`.
            case video(() async -> URL?)
        }
    }

    var body: some View {
        if let album = session.item(id: albumID), case .mediaAlbum(let content) = album.content {
            Group {
                if !session.mediaIsOpen {
                    MediaLockView()
                } else if album.requiresConfirmation && !isRevealed {
                    locked(album)
                } else {
                    photosView(album, notes: content.notes)
                }
            }
            .background(Color(uiColor: .systemGroupedBackground))
            .navigationTitle(album.title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { if session.mediaIsOpen { toolbar(album) } }
            .undoToast(inMedia: true)
            .onChange(of: session.mediaIsOpen) { _, _ in
                isRevealed = false
                discardOversized()
            }
            .alert(oversized.count == 1 ? "O vídeo passa de 50 MB" : "\(oversized.count) vídeos passam de 50 MB",
                   isPresented: Binding(get: { !oversized.isEmpty && reducing == nil }, set: { _ in })) {
                Button("Reduzir qualidade") { reduceOversized() }
                Button("Não adicionar", role: .cancel) { discardOversized() }
            } message: {
                Text(oversized.map { "\($0.name): \(AttachmentFormatting.size(MediaVideo.fileSize($0.url)))" }.joined(separator: "\n")
                     + "\n\nA cópia no cofre fica menor. O original no app Fotos não muda.")
            }
            .sheet(item: $editing) { request in ItemEditorView(request: request) { try session.save($0) } }
            .fullScreenCover(item: $viewer) { MediaViewer(request: $0) }
            .photosPicker(isPresented: $choosingPhotos, selection: $photos, matching: .any(of: [.images, .videos]),
                          preferredItemEncoding: .current)
            .onChange(of: photos) { _, picked in
                guard !picked.isEmpty else { return }
                photos = []
                add(picked.enumerated().map { index, item in
                    // A Live Photo also carries a movie: it is kept as a photo.
                    if !item.supportedContentTypes.contains(where: { $0.conforms(to: .image) }),
                       let type = item.supportedContentTypes.first(where: { $0.conforms(to: .movie) }) {
                        return Pending(name: "Vídeo \(Self.stamp()) \(index + 1).\(type.preferredFilenameExtension ?? "mov")",
                                       type: type.identifier,
                                       source: .video { try? await item.loadTransferable(type: PickedVideo.self)?.url })
                    }
                    let type = item.supportedContentTypes.first { $0.conforms(to: .image) } ?? .jpeg
                    return Pending(name: "Foto \(Self.stamp()) \(index + 1).\(type.preferredFilenameExtension ?? "jpg")",
                                   type: type.identifier, source: .photo { try? await item.loadTransferable(type: Data.self) })
                })
            }
            .fileImporter(isPresented: $choosingFiles, allowedContentTypes: [.image, .movie], allowsMultipleSelection: true) { result in
                if case .success(let urls) = result {
                    add(urls.map { url in
                        let type = AttachmentFormatting.contentType(for: url)
                        let isVideo = UTType(type)?.conforms(to: .movie) == true
                        return Pending(name: url.lastPathComponent, type: type, source: isVideo
                            ? .video { Self.reading(url) { try MediaTemporary.copy($0) } }
                            : .photo { Self.reading(url) { try Data(contentsOf: $0) } })
                    })
                }
            }
            .fullScreenCover(isPresented: $takingPhoto) {
                CameraPicker(done: { image in
                    takingPhoto = false
                    if let image { addImages([image], name: "Foto") }
                }, recorded: { url in
                    takingPhoto = false
                    add([Pending(name: "Vídeo \(Self.stamp()).\(url.pathExtension)", type: AttachmentFormatting.contentType(for: url),
                                 source: .video { url })])
                })
                .ignoresSafeArea()
            }
            .fullScreenCover(isPresented: $scanning) {
                DocumentScanner { pages in
                    scanning = false
                    if let pages { addImages(pages, name: "Documento") }
                }
                .ignoresSafeArea()
            }
        } else {
            ContentUnavailableView("Álbum apagado", systemImage: "trash")
        }
    }

    private func locked(_ album: VaultItem) -> some View {
        ContentUnavailableView {
            Label("Álbum sensível", systemImage: "lock.fill")
        } description: {
            Text("As fotos e as notas ficam ocultas até você confirmar.")
        } actions: {
            Button("Mostrar com \(Biometry.name)") {
                model.confirmationGate.perform(for: album, reason: "mostrar as fotos de “\(album.title)”") { isRevealed = true }
            }
            .buttonStyle(.borderedProminent)
            .tint(Color.fpAccent)
        }
    }

    private func photosView(_ album: VaultItem, notes: String) -> some View {
        let entries = MediaLibrary.entries(of: album)
        return ScrollView {
            VStack(alignment: .leading, spacing: Spacing.lg) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(MediaLibrary.summary(of: album)).foregroundStyle(.secondary)
                    if let group = session.group(of: album) { Text(group.title).foregroundStyle(.secondary) }
                }
                .font(.subheadline)
                .padding(.horizontal, Spacing.lg)
                if album.isInTrash {
                    VStack(alignment: .leading, spacing: Spacing.xs) {
                        Button { restore(album) } label: {
                            Label("Restaurar", systemImage: "arrow.uturn.backward").frame(minHeight: 44)
                        }
                        Text(TrashText.short(album)).font(.footnote).foregroundStyle(.secondary)
                    }
                    .padding(.horizontal, Spacing.lg)
                }
                if let progress {
                    ProgressView(value: Double(progress.done), total: Double(progress.total)) {
                        Text("Criptografando \(progress.done + 1) de \(progress.total)…").font(.subheadline)
                    }
                    .padding(.horizontal, Spacing.lg)
                }
                if let reducing {
                    ProgressView(value: reducing.fraction) {
                        Text("Reduzindo a qualidade do vídeo… \(Int(reducing.fraction * 100))%").font(.subheadline).monospacedDigit()
                    }
                    .padding(.horizontal, Spacing.lg)
                }
                ForEach(errors, id: \.self) { InlineError(message: $0).padding(.horizontal, Spacing.lg) }
                if entries.isEmpty && progress == nil && reducing == nil {
                    ContentUnavailableView {
                        Label("Nenhuma foto ou vídeo ainda", systemImage: "photo")
                    } description: {
                        Text("Até 50 MB por arquivo. Os originais continuam no app Fotos.")
                    } actions: {
                        if !album.isInTrash { Menu("Adicionar fotos ou vídeos") { addMenu } }
                    }
                } else {
                    MediaGrid(entries: entries, columns: Self.columns, spacing: 2, cornerRadius: 0) { entry in
                        viewer = MediaViewerRequest(entries: entries, start: entry.id)
                    }
                }
                if !notes.isEmpty {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("notas").font(.footnote).foregroundStyle(.secondary)
                        Text(notes).textSelection(.enabled)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(Spacing.lg)
                    .background(Color(uiColor: .secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 12))
                    .padding(.horizontal, Spacing.lg)
                }
            }
            .padding(.vertical, Spacing.md)
        }
    }

    @ToolbarContentBuilder
    private func toolbar(_ album: VaultItem) -> some ToolbarContent {
        if !album.isInTrash {
            if !album.requiresConfirmation || isRevealed {
                ToolbarItem(placement: .topBarTrailing) {
                    Menu { addMenu } label: { Label("Adicionar fotos ou vídeos", systemImage: "plus") }
                        .disabled(progress != nil || reducing != nil)
                }
            }
            ToolbarItem(placement: .topBarTrailing) {
                Menu {
                    Button {
                        model.confirmationGate.perform(for: album, reason: "editar “\(album.title)”") { editing = .edit(album) }
                    } label: { Label("Editar álbum", systemImage: "pencil") }
                    Button { attempt { try session.toggleFavorite(id: album.id) } } label: {
                        Label(album.isFavorite ? "Desfavoritar" : "Favoritar", systemImage: album.isFavorite ? "star.slash" : "star")
                    }
                    Button(role: .destructive) {
                        attempt { try session.moveToTrash(id: album.id) }
                        dismiss()
                    } label: { Label("Apagar álbum", systemImage: "trash") }
                } label: { Label("Mais opções", systemImage: "ellipsis.circle") }
            }
        }
    }

    @ViewBuilder
    private var addMenu: some View {
        Section("Os originais continuam no app Fotos") {
            Button { choosingPhotos = true } label: { Label("Escolher do Fotos", systemImage: "photo.on.rectangle") }
            if UIImagePickerController.isSourceTypeAvailable(.camera) {
                Button { takingPhoto = true } label: { Label("Tirar foto ou gravar vídeo", systemImage: "camera") }
            }
            if VNDocumentCameraViewController.isSupported {
                Button { scanning = true } label: { Label("Escanear documento", systemImage: "doc.viewfinder") }
            }
            Button { choosingFiles = true } label: { Label("Escolher arquivo", systemImage: "folder") }
        }
    }

    // MARK: - Actions

    private func attempt(_ action: () throws -> Void) {
        do { try action() } catch { errors = [error.localizedDescription] }
    }

    private func restore(_ album: VaultItem) { attempt { try session.restore(id: album.id) } }

    private func addImages(_ images: [UIImage], name: String) {
        add(images.enumerated().map { index, image in
            Pending(name: "\(name) \(Self.stamp()) \(index + 1).jpg", type: UTType.jpeg.identifier,
                    source: .photo { image.jpegData(compressionQuality: 0.9) })
        })
    }

    private static func reading<T>(_ url: URL, _ body: (URL) throws -> T) -> T? {
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        return try? body(url)
    }

    private func add(_ pending: [Pending]) {
        guard !pending.isEmpty else { return }
        errors = []
        progress = (0, pending.count)
        Task {
            var waiting: [Oversized] = []
            for (index, item) in pending.enumerated() {
                progress = (index, pending.count)
                switch item.source {
                case .photo(let read): await addPhoto(item, data: await read())
                case .video(let file):
                    if let large = await addVideo(item, url: await file()) { waiting.append(large) }
                }
            }
            progress = nil
            oversized = waiting
        }
    }

    private func addPhoto(_ photo: Pending, data: Data?) async {
        guard let data else {
            errors.append("Não foi possível ler “\(photo.name)”.")
            return
        }
        guard data.count <= AttachmentRef.maximumSize else {
            errors.append("“\(photo.name)” tem \(AttachmentFormatting.size(data.count)): \(AttachmentFormatting.tooLargeMessage)")
            return
        }
        guard let preview = await Task.detached(operation: { MediaImage.preview(of: data) }).value else {
            errors.append("“\(photo.name)” \(MediaLibrary.notMediaMessage)")
            return
        }
        await store(data, name: photo.name, type: photo.type, preview: preview)
    }

    /// Adds the video and deletes its working copy; one over the limit comes back, to ask about it.
    private func addVideo(_ video: Pending, url: URL?) async -> Oversized? {
        guard let url else {
            errors.append("Não foi possível ler “\(video.name)”.")
            return nil
        }
        guard let preview = await MediaVideo.preview(of: url) else {
            errors.append("“\(video.name)” \(MediaLibrary.notMediaMessage)")
            MediaTemporary.remove(url)
            return nil
        }
        if MediaVideo.fileSize(url) > AttachmentRef.maximumSize { return Oversized(name: video.name, url: url, preview: preview) }
        await storeVideo(url, name: video.name, type: video.type, preview: preview)
        return nil
    }

    private func storeVideo(_ url: URL, name: String, type: String, preview: MediaImage.Preview) async {
        defer { MediaTemporary.remove(url) }
        guard let data = await Task.detached(operation: { try? Data(contentsOf: url) }).value else {
            errors.append("Não foi possível ler “\(name)”.")
            return
        }
        await store(data, name: name, type: type, preview: preview)
    }

    private func store(_ data: Data, name: String, type: String, preview: MediaImage.Preview) async {
        do {
            try await session.addAttachment(to: albumID, fileName: name, contentType: type, data: data, preview: preview)
        } catch {
            errors.append("“\(name)” não foi adicionado: \(error.localizedDescription)")
        }
    }

    private func reduceOversized() {
        let videos = oversized
        guard let first = videos.first else { return }
        reducing = (first.name, 0)
        oversized = []
        Task {
            for video in videos {
                reducing = (video.name, 0)
                do {
                    let reduced = try await MediaVideo.reduce(video.url) { fraction in
                        Task { @MainActor in
                            guard reducing != nil else { return }
                            reducing = (video.name, fraction)
                            session.keepMediaOpen()
                        }
                    }
                    let name = (video.name as NSString).deletingPathExtension + ".mp4"
                    await storeVideo(reduced, name: name, type: UTType.mpeg4Movie.identifier, preview: video.preview)
                } catch {
                    errors.append("“\(video.name)”: \(error.localizedDescription)")
                }
                MediaTemporary.remove(video.url)
            }
            reducing = nil
        }
    }

    private func discardOversized() {
        oversized.forEach { MediaTemporary.remove($0.url) }
        oversized = []
    }

    private static func stamp() -> String {
        Date.now.formatted(.dateTime.day().month(.twoDigits).year().hour().minute())
            .replacingOccurrences(of: "/", with: "-").replacingOccurrences(of: ":", with: ".")
    }
}

/// Full screen: swipe or arrows, pinch to zoom, share, delete. Photos are decrypted only in memory.
struct MediaViewer: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(VaultSession.self) private var session
    @State private var entries: [MediaEntry]
    @State private var current: UUID
    @State private var sharing: SharedPhoto?
    @State private var lastDeleted: (entry: MediaEntry, position: Int)?
    @State private var error: String?

    private struct SharedPhoto {
        let id: UUID
        let attachment: SharedAttachment
    }

    init(request: MediaViewerRequest) {
        _entries = State(initialValue: request.entries)
        _current = State(initialValue: request.start)
    }

    private var index: Int { entries.firstIndex { $0.id == current } ?? 0 }
    private var entry: MediaEntry? { entries.indices.contains(index) ? entries[index] : nil }
    private var canDelete: Bool {
        // Not a photo opened from the trash.
        guard let entry, let album = session.item(id: entry.albumID), !album.isInTrash else { return false }
        return album.attachments.contains { $0.id == entry.id }
    }

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                TabView(selection: $current) {
                    ForEach(entries) { entry in
                        Group {
                            if entry.ref.isVideo {
                                MediaVideoPlayer(ref: entry.ref, isActive: entry.id == current)
                            } else {
                                MediaPhotoLoader(ref: entry.ref) { image in
                                    ZoomablePhoto(image: image, name: entry.ref.fileName)
                                }
                            }
                        }
                        .tag(entry.id)
                    }
                }
                .tabViewStyle(.page(indexDisplayMode: .never))
                .undoToast(inMedia: true, undone: putBack)
                if let error { InlineError(message: error).padding(Spacing.sm) }
                if entries.count > 1 { MediaStrip(entries: entries, current: $current) }
                controls
                Text("Compartilhar cria uma cópia sem criptografia fora do cofre.")
                    .font(.footnote).foregroundStyle(.secondary).multilineTextAlignment(.center)
                    .padding(.horizontal, Spacing.xl).padding(.bottom, Spacing.sm)
            }
            .background(Color.black)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Fechar") { dismiss() } }
                ToolbarItem(placement: .principal) {
                    VStack(spacing: 0) {
                        Text(entry?.ref.fileName ?? "").font(.subheadline.weight(.semibold)).lineLimit(1).truncationMode(.middle)
                        Text("\(index + 1) de \(entries.count)").font(.footnote).foregroundStyle(.secondary)
                    }
                    .accessibilityElement(children: .combine)
                }
            }
            .navigationBarTitleDisplayMode(.inline)
        }
        .preferredColorScheme(.dark)
        .tint(Color.fpAccentText)
        .task(id: current) { await prepareSharing() }
        .onChange(of: session.mediaIsOpen) { _, open in if !open { dismiss() } }
    }

    private var controls: some View {
        HStack {
            if let entry, let sharing, sharing.id == entry.id {
                ShareLink(item: sharing.attachment, preview: SharePreview(entry.ref.fileName)) {
                    icon("square.and.arrow.up")
                }
                .accessibilityLabel("Compartilhar")
            } else {
                icon("square.and.arrow.up").foregroundStyle(.tertiary).accessibilityHidden(true)
            }
            Spacer()
            step("chevron.left", "Anterior", -1)
            step("chevron.right", "Próxima", 1)
            Spacer()
            Button(role: .destructive, action: delete) { icon("trash") }
                .accessibilityLabel(entry?.ref.isVideo == true ? "Apagar vídeo" : "Apagar foto")
                .disabled(!canDelete)
        }
        .padding(.horizontal, Spacing.lg)
    }

    private func icon(_ name: String) -> some View {
        Image(systemName: name).font(.title3).frame(width: 48, height: 44).contentShape(Rectangle())
    }

    private func step(_ symbol: String, _ label: String, _ offset: Int) -> some View {
        let target = index + offset
        return Button {
            if entries.indices.contains(target) { withAnimation { current = entries[target].id } }
        } label: { icon(symbol) }
            .accessibilityLabel(label)
            .disabled(!entries.indices.contains(target))
    }

    /// The share button works once the photo is open here; only the current photo's bytes are kept.
    private func prepareSharing() async {
        error = nil
        sharing = nil
        guard let entry, let data = try? await session.attachmentData(entry.ref), !Task.isCancelled else { return }
        sharing = SharedPhoto(id: entry.id, attachment: SharedAttachment(
            data: data, fileName: entry.ref.fileName, contentType: entry.ref.contentType))
    }

    /// "Desfazer": the photo takes its place again.
    private func putBack(_ undone: TrashEntry) {
        guard let (entry, position) = lastDeleted, undone.id == .attachment(entry.id, of: entry.albumID) else { return }
        entries.insert(entry, at: min(position, entries.count))
        current = entry.id
        lastDeleted = nil
    }

    private func delete() {
        guard let entry else { return }
        let position = index
        do {
            try session.trashAttachment(entry.id, from: entry.albumID)
            lastDeleted = (entry, position)
            let next = entries.indices.contains(position + 1) ? position + 1 : position - 1
            if entries.indices.contains(next) { current = entries[next].id }
            entries.remove(at: position)
            if entries.isEmpty { dismiss() }
        } catch {
            self.error = error.localizedDescription
        }
    }
}

/// Pinch and double-tap zoom with panning; at 1× a horizontal swipe goes to the next photo.
private struct ZoomablePhoto: UIViewRepresentable {
    let image: CGImage
    let name: String

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeUIView(context: Context) -> UIScrollView {
        let scroll = UIScrollView()
        scroll.maximumZoomScale = 6
        scroll.showsHorizontalScrollIndicator = false
        scroll.showsVerticalScrollIndicator = false
        scroll.contentInsetAdjustmentBehavior = .never
        scroll.delegate = context.coordinator
        let view = context.coordinator.imageView
        view.contentMode = .scaleAspectFit
        view.image = UIImage(cgImage: image)
        view.frame = scroll.bounds
        view.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        view.isAccessibilityElement = true
        view.accessibilityLabel = name
        view.accessibilityTraits = .image
        scroll.addSubview(view)
        let doubleTap = UITapGestureRecognizer(target: context.coordinator, action: #selector(Coordinator.toggleZoom(_:)))
        doubleTap.numberOfTapsRequired = 2
        scroll.addGestureRecognizer(doubleTap)
        return scroll
    }

    func updateUIView(_ scroll: UIScrollView, context: Context) {}

    final class Coordinator: NSObject, UIScrollViewDelegate {
        let imageView = UIImageView()

        func viewForZooming(in scrollView: UIScrollView) -> UIView? { imageView }

        @objc func toggleZoom(_ gesture: UITapGestureRecognizer) {
            guard let scroll = gesture.view as? UIScrollView else { return }
            if scroll.zoomScale > 1 {
                scroll.setZoomScale(1, animated: true)
            } else {
                let point = gesture.location(in: imageView)
                let size = CGSize(width: scroll.bounds.width / 3, height: scroll.bounds.height / 3)
                scroll.zoom(to: CGRect(x: point.x - size.width / 2, y: point.y - size.height / 2,
                                       width: size.width, height: size.height), animated: true)
            }
        }
    }
}

/// The system camera for one photo (or one video, with `recorded`); it goes straight to the vault, not to the Photos
/// library. `recorded` gets a working copy in `MediaTemporary`.
struct CameraPicker: UIViewControllerRepresentable {
    let done: (UIImage?) -> Void
    var recorded: ((URL) -> Void)?

    func makeCoordinator() -> Coordinator { Coordinator(done: done, recorded: recorded) }

    func makeUIViewController(context: Context) -> UIImagePickerController {
        let picker = UIImagePickerController()
        picker.sourceType = .camera
        if recorded != nil {
            picker.mediaTypes = [UTType.image.identifier, UTType.movie.identifier]
            picker.videoQuality = .typeHigh
        }
        picker.delegate = context.coordinator
        return picker
    }

    func updateUIViewController(_ picker: UIImagePickerController, context: Context) {}

    final class Coordinator: NSObject, UIImagePickerControllerDelegate, UINavigationControllerDelegate {
        let done: (UIImage?) -> Void
        let recorded: ((URL) -> Void)?

        init(done: @escaping (UIImage?) -> Void, recorded: ((URL) -> Void)?) {
            self.done = done
            self.recorded = recorded
        }

        func imagePickerController(_ picker: UIImagePickerController,
                                   didFinishPickingMediaWithInfo info: [UIImagePickerController.InfoKey: Any]) {
            if let recorded, let url = info[.mediaURL] as? URL {
                let copy = try? MediaTemporary.copy(url)
                try? FileManager.default.removeItem(at: url) // the camera's own temporary file
                if let copy { recorded(copy) } else { done(nil) }
                return
            }
            done(info[.originalImage] as? UIImage)
        }

        func imagePickerControllerDidCancel(_ picker: UIImagePickerController) { done(nil) }
    }
}
