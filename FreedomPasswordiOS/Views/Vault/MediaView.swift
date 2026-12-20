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
                        Button { editor = .new(.mediaAlbum) } label: { Label("Novo álbum", systemImage: "plus") }
                    }
                }
            }
            .navigationDestination(for: UUID.self) { MediaAlbumView(albumID: $0) }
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
        let months = MediaLibrary.months(albums, includingSensitive: showsSensitive)
        let entries = months.flatMap(\.entries)
        let hidden = albums.count { $0.requiresConfirmation }
        return LazyVStack(alignment: .leading, spacing: Spacing.lg) {
            ForEach(months) { month in
                VStack(alignment: .leading, spacing: Spacing.sm) {
                    HStack(alignment: .firstTextBaseline, spacing: Spacing.sm) {
                        Text(month.title).font(.headline).accessibilityAddTraits(.isHeader)
                        Text(MediaLibrary.countText(month.entries.count)).font(.footnote).foregroundStyle(.secondary)
                    }
                    .padding(.horizontal, Spacing.lg)
                    MediaGrid(entries: month.entries, columns: MediaAlbumView.columns, spacing: 2, cornerRadius: 0) { entry in
                        viewer = MediaViewerRequest(entries: entries, start: entry.id)
                    }
                }
            }
            if months.isEmpty {
                Text("Nenhuma foto para mostrar.").foregroundStyle(.secondary).frame(maxWidth: .infinity).padding(.top, 60)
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
                Text("Guarde fotos criptografadas no cofre, separadas por álbum.")
            } actions: {
                Button("Novo álbum") { editor = .new(.mediaAlbum) }
            }
        } else {
            ContentUnavailableView.search(text: search)
        }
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

    /// A photo still to be read, so a large selection is not all in memory at once.
    private typealias Pending = (name: String, type: String, read: () async -> Data?)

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
            .onChange(of: session.mediaIsOpen) { _, _ in isRevealed = false }
            .sheet(item: $editing) { request in ItemEditorView(request: request) { try session.save($0) } }
            .fullScreenCover(item: $viewer) { MediaViewer(request: $0) }
            .photosPicker(isPresented: $choosingPhotos, selection: $photos, matching: .images, preferredItemEncoding: .current)
            .onChange(of: photos) { _, picked in
                guard !picked.isEmpty else { return }
                photos = []
                add(picked.enumerated().map { index, item in
                    let type = item.supportedContentTypes.first { $0.conforms(to: .image) } ?? .jpeg
                    return ("Foto \(Self.stamp()) \(index + 1).\(type.preferredFilenameExtension ?? "jpg")", type.identifier,
                            { try? await item.loadTransferable(type: Data.self) })
                })
            }
            .fileImporter(isPresented: $choosingFiles, allowedContentTypes: [.image], allowsMultipleSelection: true) { result in
                if case .success(let urls) = result {
                    add(urls.map { url in (url.lastPathComponent, AttachmentFormatting.contentType(for: url), {
                        let scoped = url.startAccessingSecurityScopedResource()
                        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
                        return try? Data(contentsOf: url)
                    }) })
                }
            }
            .fullScreenCover(isPresented: $takingPhoto) {
                CameraPicker { image in
                    takingPhoto = false
                    if let image { addImages([image], name: "Foto") }
                }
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
                ForEach(errors, id: \.self) { InlineError(message: $0).padding(.horizontal, Spacing.lg) }
                if entries.isEmpty && progress == nil {
                    ContentUnavailableView {
                        Label("Nenhuma foto ainda", systemImage: "photo")
                    } description: {
                        Text("Até 50 MB por foto. Os originais continuam no app Fotos.")
                    } actions: {
                        if !album.isInTrash { Menu("Adicionar fotos") { addMenu } }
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
                    Menu { addMenu } label: { Label("Adicionar fotos", systemImage: "plus") }
                        .disabled(progress != nil)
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
                    } label: { Label("Mover para Itens apagados", systemImage: "trash") }
                } label: { Label("Mais opções", systemImage: "ellipsis.circle") }
            }
        }
    }

    @ViewBuilder
    private var addMenu: some View {
        Section("Os originais continuam no app Fotos") {
            Button { choosingPhotos = true } label: { Label("Escolher do Fotos", systemImage: "photo.on.rectangle") }
            if UIImagePickerController.isSourceTypeAvailable(.camera) {
                Button { takingPhoto = true } label: { Label("Tirar foto", systemImage: "camera") }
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
            ("\(name) \(Self.stamp()) \(index + 1).jpg", UTType.jpeg.identifier, { image.jpegData(compressionQuality: 0.9) })
        })
    }

    private func add(_ pending: [Pending]) {
        guard !pending.isEmpty else { return }
        errors = []
        progress = (0, pending.count)
        Task {
            for (index, photo) in pending.enumerated() {
                progress = (index, pending.count)
                do {
                    guard let data = await photo.read() else {
                        errors.append("Não foi possível ler “\(photo.name)”.")
                        continue
                    }
                    guard data.count <= AttachmentRef.maximumSize else {
                        errors.append("“\(photo.name)” tem \(AttachmentFormatting.size(data.count)): \(AttachmentFormatting.tooLargeMessage)")
                        continue
                    }
                    guard let preview = await Task.detached(operation: { MediaImage.preview(of: data) }).value else {
                        errors.append("“\(photo.name)” \(MediaLibrary.notAPhotoMessage)")
                        continue
                    }
                    try await session.addAttachment(to: albumID, fileName: photo.name, contentType: photo.type,
                                                    data: data, preview: preview)
                } catch {
                    errors.append("“\(photo.name)” não foi adicionada: \(error.localizedDescription)")
                }
            }
            progress = nil
        }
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
    @State private var confirmDelete = false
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
    private var canDelete: Bool { session.item(id: entry?.albumID)?.isInTrash == false }

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                TabView(selection: $current) {
                    ForEach(entries) { entry in
                        MediaPhotoLoader(ref: entry.ref) { image in
                            ZoomablePhoto(image: image, name: entry.ref.fileName)
                        }
                        .tag(entry.id)
                    }
                }
                .tabViewStyle(.page(indexDisplayMode: .never))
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
        .confirmationDialog("Apagar “\(entry?.ref.fileName ?? "")”?", isPresented: $confirmDelete, titleVisibility: .visible) {
            Button("Apagar foto", role: .destructive, action: delete)
        } message: {
            Text("A foto sai do cofre em todos os aparelhos e não passa por Itens apagados.")
        }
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
            step("chevron.left", "Foto anterior", -1)
            step("chevron.right", "Próxima foto", 1)
            Spacer()
            Button(role: .destructive) { confirmDelete = true } label: { icon("trash") }
                .accessibilityLabel("Apagar foto")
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

    private func delete() {
        guard let entry else { return }
        let position = index
        do {
            try session.deleteAttachment(entry.id, from: entry.albumID)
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

/// The system camera for one photo; it goes straight to the vault, not to the Photos library.
private struct CameraPicker: UIViewControllerRepresentable {
    let done: (UIImage?) -> Void

    func makeCoordinator() -> Coordinator { Coordinator(done: done) }

    func makeUIViewController(context: Context) -> UIImagePickerController {
        let picker = UIImagePickerController()
        picker.sourceType = .camera
        picker.delegate = context.coordinator
        return picker
    }

    func updateUIViewController(_ picker: UIImagePickerController, context: Context) {}

    final class Coordinator: NSObject, UIImagePickerControllerDelegate, UINavigationControllerDelegate {
        let done: (UIImage?) -> Void

        init(done: @escaping (UIImage?) -> Void) {
            self.done = done
        }

        func imagePickerController(_ picker: UIImagePickerController,
                                   didFinishPickingMediaWithInfo info: [UIImagePickerController.InfoKey: Any]) {
            done(info[.originalImage] as? UIImage)
        }

        func imagePickerControllerDidCancel(_ picker: UIImagePickerController) { done(nil) }
    }
}
