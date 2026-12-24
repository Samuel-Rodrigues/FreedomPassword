import AppKit
import FreedomCore
import PhotosUI
import SwiftUI
import UniformTypeIdentifiers

/// An album's notes and photos in the detail pane (docs/DESIGN.md §20.2, screen 1). A sensitive album shows nothing
/// until Touch ID or the Mac password.
struct MediaAlbumSection: View {
    let item: VaultItem
    let notes: String
    let protect: Protect

    @Environment(VaultSession.self) private var session
    @State private var isRevealed = false
    @State private var choosingFiles = false
    @State private var choosingPhotos = false
    @State private var photos: [PhotosPickerItem] = []
    @State private var adding: MediaAddRequest?
    @State private var viewer: MediaViewerRequest?
    @State private var dropTargeted = false

    var body: some View {
        Group {
            if session.mediaIsOpen { opened } else { MediaLockView().frame(minHeight: 340) }
        }
        .onChange(of: session.mediaIsOpen) { _, _ in isRevealed = false }
    }

    @ViewBuilder
    private var opened: some View {
        if item.requiresConfirmation && !isRevealed {
            ContentUnavailableView {
                Label("Álbum sensível", systemImage: "lock.fill")
            } description: {
                Text("As fotos e as notas ficam ocultas até você confirmar.")
            } actions: {
                Button("Mostrar as fotos…") { protect("mostrar as fotos") { isRevealed = true } }
            }
            .frame(minHeight: 260)
        } else {
            content
        }
    }

    private var content: some View {
        VStack(alignment: .leading, spacing: Spacing.lg) {
            if !notes.isEmpty {
                VStack(alignment: .leading, spacing: 2) {
                    FieldLabel(text: "notas")
                    Text(notes).textSelection(.enabled)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(Spacing.md)
                .background(.quaternary.opacity(0.5), in: RoundedRectangle(cornerRadius: Radius.block))
            }
            if !item.isInTrash {
                HStack {
                    Menu("Adicionar fotos ou vídeos") {
                        Button("Do app Fotos…") { choosingPhotos = true }
                        Button("Do Finder…") { choosingFiles = true }
                    }
                    .fixedSize()
                    Text("ou arraste para cá · até 50 MB cada").font(.callout).foregroundStyle(.secondary)
                }
            }
            if item.attachments.isEmpty {
                ContentUnavailableView("Nenhuma foto ou vídeo ainda", systemImage: "photo",
                                       description: Text("Tudo fica criptografado no cofre e sincroniza pelo iCloud."))
                    .frame(minHeight: 240)
            } else {
                MediaGrid(entries: MediaLibrary.entries(of: item),
                          columns: [GridItem(.adaptive(minimum: 116, maximum: 180), spacing: Spacing.sm)]) { entry in
                    viewer = MediaViewerRequest(entries: MediaLibrary.entries(of: item), start: entry.id)
                }
            }
        }
        .padding(dropTargeted ? Spacing.sm : 0)
        .background {
            if dropTargeted {
                RoundedRectangle(cornerRadius: Radius.block)
                    .strokeBorder(Color.fpAccent, style: StrokeStyle(lineWidth: 2, dash: [6, 4]))
            }
        }
        .dropDestination(for: URL.self) { urls, _ in
            guard !item.isInTrash else { return false }
            let files = urls.filter(\.isFileURL)
            if !files.isEmpty { adding = MediaAddRequest(album: item, sources: files.map(MediaSource.file)) }
            return !files.isEmpty
        } isTargeted: { dropTargeted = $0 && !item.isInTrash }
        .fileImporter(isPresented: $choosingFiles, allowedContentTypes: [.image, .movie], allowsMultipleSelection: true) { result in
            if case .success(let urls) = result, !urls.isEmpty {
                adding = MediaAddRequest(album: item, sources: urls.map(MediaSource.file))
            }
        }
        .photosPicker(isPresented: $choosingPhotos, selection: $photos, matching: .any(of: [.images, .videos]), preferredItemEncoding: .current)
        .onChange(of: photos) { _, picked in
            guard !picked.isEmpty else { return }
            adding = MediaAddRequest(album: item, sources: picked.map(MediaSource.photo))
            photos = []
        }
        .sheet(item: $adding) { MediaAddSheet(request: $0) }
        .sheet(item: $viewer) { MediaViewer(request: $0) }
        #if DEBUG
        .task { // Screenshots: `-debugMediaSheet viewer`, or a folder whose files fill the add sheet.
            guard let what = UserDefaults.standard.string(forKey: "debugMediaSheet") else { return }
            if what == "video", let video = item.attachments.first(where: \.isVideo) {
                viewer = MediaViewerRequest(entries: MediaLibrary.entries(of: item), start: video.id)
            } else if what == "viewer", item.attachments.count > 2 {
                viewer = MediaViewerRequest(entries: MediaLibrary.entries(of: item), start: item.attachments[2].id)
            } else if let files = try? FileManager.default.contentsOfDirectory(at: URL(filePath: what), includingPropertiesForKeys: nil) {
                adding = MediaAddRequest(album: item, sources: files.map(MediaSource.file))
            }
        }
        #endif
    }
}

/// Every album's photos by month (screen 2). Sensitive albums stay out until confirmed.
struct MediaGalleryView: View {
    let search: String
    @Environment(AppModel.self) private var model
    @Environment(VaultSession.self) private var session
    @AppStorage("mediaTileSize") private var tileSize = 130.0
    @State private var showsSensitive = false
    @State private var filter = MediaFilter.all
    @State private var viewer: MediaViewerRequest?

    private var albums: [VaultItem] {
        ItemQuery.results(session.scopedItems, selection: .kind(.mediaAlbum), search: search, order: .name)
    }

    var body: some View {
        let albums = albums
        let months = MediaLibrary.months(albums, includingSensitive: showsSensitive, filter: filter)
        let entries = months.flatMap(\.entries)
        Group {
            if months.isEmpty {
                ContentUnavailableView(search.isEmpty ? (filter == .videos ? "Nenhum vídeo para mostrar" : "Nenhuma foto para mostrar") : "Nada encontrado",
                                       systemImage: "photo.on.rectangle.angled",
                                       description: Text(search.isEmpty ? "Crie um álbum em “Álbuns” e adicione fotos ou vídeos."
                                                                        : "A busca olha o nome dos álbuns."))
            } else {
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: Spacing.xl) {
                        ForEach(months) { month in
                            VStack(alignment: .leading, spacing: Spacing.sm) {
                                HStack(alignment: .firstTextBaseline, spacing: Spacing.sm) {
                                    Text(month.title).font(.headline).accessibilityAddTraits(.isHeader)
                                    Text(MediaLibrary.countText(month.entries.map(\.ref))).font(.callout).foregroundStyle(.secondary)
                                }
                                MediaGrid(entries: month.entries,
                                          columns: [GridItem(.adaptive(minimum: tileSize, maximum: tileSize * 1.5), spacing: 6)],
                                          spacing: 6) { entry in
                                    viewer = MediaViewerRequest(entries: entries, start: entry.id)
                                }
                            }
                        }
                    }
                    .padding(Spacing.xl)
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .safeAreaInset(edge: .top, spacing: 0) {
            // Only once there is a video: before that there is nothing to choose.
            if albums.contains(where: { $0.attachments.contains(where: \.isVideo) }) || filter != .all {
                VStack(spacing: 0) {
                    Picker("Mostrar", selection: $filter) {
                        ForEach(MediaFilter.allCases, id: \.self) { Text($0.title).tag($0) }
                    }
                    .pickerStyle(.segmented)
                    .labelsHidden()
                    .fixedSize()
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, Spacing.xl)
                    .padding(.vertical, Spacing.sm)
                    Divider()
                }
                .background(.bar)
            }
        }
        .safeAreaInset(edge: .bottom, spacing: 0) { footer(hidden: albums.count { $0.requiresConfirmation }) }
        .navigationTitle("Mídias")
        .navigationSubtitle(MediaLibrary.countText(entries.map(\.ref)))
        .sheet(item: $viewer) { MediaViewer(request: $0) }
    }

    private func footer(hidden: Int) -> some View {
        VStack(spacing: 0) {
            Divider()
            HStack(spacing: Spacing.sm) {
                if hidden > 0 {
                    Image(systemName: showsSensitive ? "lock.open" : "lock").foregroundStyle(.secondary).accessibilityHidden(true)
                    if showsSensitive {
                        Text("Mostrando também os álbuns sensíveis.").foregroundStyle(.secondary)
                        Button("Ocultar") { showsSensitive = false }
                    } else {
                        Text(hidden == 1 ? "1 álbum sensível não aparece aqui." : "\(hidden) álbuns sensíveis não aparecem aqui.")
                            .foregroundStyle(.secondary)
                        Button("Mostrar…") {
                            Task {
                                if await model.confirmationGate.confirmOnce(reason: "mostrar os álbuns sensíveis na galeria") {
                                    showsSensitive = true
                                }
                            }
                        }
                        .help("Pede Touch ID ou a senha do Mac")
                    }
                }
                Spacer()
                Slider(value: $tileSize, in: 90...240) { Text("Tamanho") }
                    .controlSize(.small)
                    .frame(width: 180)
            }
            .font(.callout)
            .padding(.horizontal, Spacing.xl)
            .padding(.vertical, Spacing.sm)
        }
        .background(.bar)
    }
}

/// One photo at a time, with arrows and a strip of previews (screen 3). Nothing decrypted is written to disk.
struct MediaViewer: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(VaultSession.self) private var session
    @State private var entries: [MediaEntry]
    @State private var current: UUID
    @State private var zoom: CGFloat = 1
    @State private var exporting: ExportDocument?
    @State private var lastDeleted: (entry: MediaEntry, position: Int)?
    @State private var error: String?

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
        VStack(spacing: 0) {
            header
            if let entry {
                HStack(spacing: Spacing.md) {
                    arrow("chevron.left", "Anterior", .leftArrow, step: -1)
                    if entry.ref.isVideo {
                        MediaVideoPlayer(ref: entry.ref)
                    } else {
                        MediaPhotoLoader(ref: entry.ref) { image in
                        GeometryReader { area in
                            ScrollView([.horizontal, .vertical]) {
                                Image(image, scale: 1, label: Text(entry.ref.fileName))
                                    .resizable().scaledToFit()
                                    .frame(width: area.size.width * zoom, height: area.size.height * zoom)
                            }
                            .scrollDisabled(zoom <= 1)
                        }
                        .gesture(MagnifyGesture().onChanged { zoom = min(max($0.magnification, 1), 6) })
                        }
                    }
                    arrow("chevron.right", "Próxima", .rightArrow, step: 1)
                }
                .padding(Spacing.md)
                .undoToast(inMedia: true, undone: putBack)
            }
            if let error { InlineError(message: error).padding(.bottom, Spacing.sm) }
            MediaStrip(entries: entries, current: $current)
            HStack {
                Text("Tudo é aberto só na memória. “Salvar cópia…” grava sem criptografia onde você escolher.")
                Spacer()
                Text(entry?.ref.isVideo == true ? "← → navega · Esc fecha" : "← → navega · ⌘+ amplia · Esc fecha")
            }
            .font(.caption).foregroundStyle(.secondary)
            .padding(Spacing.md)
        }
        .frame(minWidth: 860, idealWidth: 1040, minHeight: 540, idealHeight: 720)
        .background(Color.black.opacity(0.55))
        .environment(\.colorScheme, .dark)
        .background {
            // ⌘+ / ⌘- / ⌘0 without buttons in the way.
            Group {
                Button("Ampliar") { zoom = min(zoom * 1.5, 6) }.keyboardShortcut("+")
                Button("Ampliar") { zoom = min(zoom * 1.5, 6) }.keyboardShortcut("=")
                Button("Reduzir") { zoom = max(zoom / 1.5, 1) }.keyboardShortcut("-")
                Button("Tamanho ajustado") { zoom = 1 }.keyboardShortcut("0")
            }
            .opacity(0).accessibilityHidden(true)
        }
        .onChange(of: session.mediaIsOpen) { _, open in if !open { dismiss() } }
        .onChange(of: current) { _, _ in
            zoom = 1
            error = nil
        }
        .fileExporter(isPresented: Binding(get: { exporting != nil }, set: { if !$0 { exporting = nil } }),
                      document: exporting, contentType: .data, defaultFilename: exporting?.name) { _ in exporting = nil }
    }

    private var header: some View {
        HStack(spacing: Spacing.sm) {
            Button("Fechar") { dismiss() }.keyboardShortcut(.cancelAction)
            Spacer()
            VStack(spacing: 1) {
                Text(entry?.ref.fileName ?? "").font(.headline).lineLimit(1).truncationMode(.middle)
                Text("\(entry?.albumTitle ?? "") · \(index + 1) de \(entries.count)")
                    .font(.callout).foregroundStyle(.secondary).lineLimit(1)
            }
            Spacer()
            Button("Salvar cópia…", action: saveCopy)
            if canDelete { Button("Apagar", role: .destructive, action: delete) }
        }
        .padding(Spacing.md)
    }

    private func arrow(_ symbol: String, _ label: String, _ key: KeyEquivalent, step: Int) -> some View {
        let target = index + step
        return Button {
            if entries.indices.contains(target) { current = entries[target].id }
        } label: {
            Image(systemName: symbol).font(.title2).frame(width: 40, height: 40).background(.quaternary, in: Circle())
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .keyboardShortcut(key, modifiers: [])
        .disabled(!entries.indices.contains(target))
        .accessibilityLabel(label)
        .help(label)
    }

    private func saveCopy() {
        guard let entry else { return }
        Task {
            do { exporting = ExportDocument(data: try await session.attachmentData(entry.ref), name: entry.ref.fileName) }
            catch { self.error = error.localizedDescription }
        }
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
            entries.remove(at: position)
            if entries.isEmpty { dismiss() } else { current = entries[min(position, entries.count - 1)].id }
        } catch {
            self.error = error.localizedDescription
        }
    }
}

/// The trash of Mídias, with the Mac's viewer.
struct MediaTrashSheet: View {
    @State private var viewer: MediaViewerRequest?

    var body: some View {
        NavigationStack { MediaTrashView { viewer = $0 } }
            .frame(minWidth: 620, idealWidth: 760, minHeight: 460, idealHeight: 580)
            .sheet(item: $viewer) { MediaViewer(request: $0) }
    }
}

// MARK: - Adding

enum MediaSource {
    case file(URL)
    case photo(PhotosPickerItem)

    var isVideo: Bool {
        switch self {
        case .file(let url): UTType(AttachmentFormatting.contentType(for: url))?.conforms(to: .movie) == true
        // A Live Photo also carries a movie: it is kept as a photo.
        case .photo(let item): item.supportedContentTypes.contains { $0.conforms(to: .movie) }
            && !item.supportedContentTypes.contains { $0.conforms(to: .image) }
        }
    }
}

struct MediaAddRequest: Identifiable {
    let id = UUID()
    let album: VaultItem
    let sources: [MediaSource]
}

/// The chosen files with their state, the 50 MB limit and the note about the originals (screen 4). A video over the
/// limit can be reduced here.
private struct MediaAddSheet: View {
    let request: MediaAddRequest
    @Environment(\.dismiss) private var dismiss
    @Environment(VaultSession.self) private var session
    @State private var rows: [Row]
    @State private var isAdding = false
    @State private var reducing: [UUID: Task<Void, Never>] = [:]

    private enum RowState {
        case reading, ready, encrypting, added
        /// A video over the limit: reduce it or leave it out.
        case tooLarge
        case reducing(Double)
        case refused(String)
    }

    private struct Row: Identifiable {
        let id = UUID()
        let source: MediaSource
        var name: String
        var size = 0
        var type = UTType.image.identifier
        var preview: MediaImage.Preview?
        var image: CGImage?
        var state = RowState.reading
        /// What to read when adding, when it is not the source itself: a video from Photos, or a reduced copy.
        var workingCopy: URL?
        var wasReduced = false

        var isReady: Bool { if case .ready = state { true } else { false } }
        var isBusy: Bool {
            switch state {
            case .reading, .reducing: true
            default: false
            }
        }
        /// Keeps the sheet open after adding.
        var needsAttention: Bool {
            switch state {
            case .refused, .tooLarge: true
            default: false
            }
        }
    }

    init(request: MediaAddRequest) {
        self.request = request
        _rows = State(initialValue: request.sources.enumerated().map { index, source in
            switch source {
            case .file(let url): Row(source: source, name: url.lastPathComponent)
            case .photo: Row(source: source, name: "\(source.isVideo ? "Vídeo" : "Foto") \(index + 1)")
            }
        })
    }

    private var readyCount: Int { rows.count(where: \.isReady) }

    var body: some View {
        VStack(alignment: .leading, spacing: Spacing.lg) {
            VStack(alignment: .leading, spacing: 2) {
                Text("Adicionar a “\(request.album.title)”").font(.title3.weight(.semibold)).lineLimit(1)
                Text("\(rows.count == 1 ? "1 arquivo escolhido" : "\(rows.count) arquivos escolhidos") · até 50 MB cada")
                    .foregroundStyle(.secondary)
            }
            List(rows) { row in rowView(row) }
                .listStyle(.bordered)
                .frame(height: min(CGFloat(rows.count) * 62 + 12, 300))
            Label("Os originais continuam onde estão, sem criptografia. Se quiser que fiquem só no cofre, apague-os do Fotos ou do Finder depois.",
                  systemImage: "exclamationmark.triangle")
                .font(.callout)
                .foregroundStyle(Color.fpWarning)
                .fixedSize(horizontal: false, vertical: true)
            HStack {
                Spacer()
                Button("Cancelar", role: .cancel) { dismiss() }
                    .keyboardShortcut(.cancelAction)
                    .disabled(isAdding)
                Button(readyCount == 1 ? "Adicionar 1 item" : "Adicionar \(readyCount) itens") { add() }
                    .keyboardShortcut(.defaultAction)
                    .buttonStyle(.borderedProminent)
                    .tint(Color.fpAccent)
                    .disabled(isAdding || readyCount == 0 || rows.contains(where: \.isBusy))
            }
        }
        .padding(Spacing.xl)
        .frame(width: 560)
        .interactiveDismissDisabled(isAdding)
        .task { await inspect() }
        .onDisappear {
            reducing.values.forEach { $0.cancel() }
            rows.forEach { MediaTemporary.remove($0.workingCopy) }
        }
    }

    private func rowView(_ row: Row) -> some View {
        HStack(spacing: Spacing.md) {
            Color.secondary.opacity(0.12)
                .overlay {
                    if let image = row.image {
                        Image(decorative: image, scale: 1).resizable().scaledToFill()
                    } else if row.source.isVideo {
                        Image(systemName: "video").foregroundStyle(.secondary)
                    }
                }
                .frame(width: 40, height: 40)
                .clipShape(RoundedRectangle(cornerRadius: Radius.field))
            VStack(alignment: .leading, spacing: 2) {
                Text(row.name).lineLimit(1).truncationMode(.middle)
                subtitle(row)
            }
            Spacer()
            trailing(row)
        }
        .padding(.vertical, 3)
        .accessibilityElement(children: .contain)
    }

    @ViewBuilder
    private func subtitle(_ row: Row) -> some View {
        switch row.state {
        case .refused(let reason):
            Text(reason).font(.callout).foregroundStyle(Color.fpDanger).lineLimit(2)
        case .tooLarge:
            Text("Tem \(AttachmentFormatting.size(row.size)): passa do limite de 50 MB.")
                .font(.callout).foregroundStyle(Color.fpDanger).lineLimit(2)
        case .reducing(let fraction):
            ProgressView(value: fraction).frame(maxWidth: 220).accessibilityLabel("Reduzindo a qualidade")
        default:
            if row.size > 0 {
                Text(AttachmentFormatting.size(row.size) + (row.wasReduced ? " · qualidade reduzida" : ""))
                    .font(.callout).foregroundStyle(.secondary)
            }
        }
    }

    @ViewBuilder
    private func trailing(_ row: Row) -> some View {
        switch row.state {
        case .reading: ProgressView().controlSize(.small).accessibilityLabel("Lendo")
        case .encrypting:
            Text("Criptografando…").font(.callout).foregroundStyle(.secondary)
            ProgressView().controlSize(.small)
        case .ready: Label("Pronto", systemImage: "checkmark").font(.callout).foregroundStyle(Color.fpSuccess)
        case .added: Label("Adicionado", systemImage: "checkmark.circle.fill").font(.callout).foregroundStyle(Color.fpSuccess)
        case .tooLarge:
            Button("Reduzir qualidade") { reduce(row) }.disabled(isAdding)
            Button("Remover") { remove(row) }.disabled(isAdding)
        case .reducing: Button("Cancelar") { remove(row) }
        case .refused: Button("Remover") { remove(row) }.disabled(isAdding)
        }
    }

    private func update(_ id: UUID, _ change: (inout Row) -> Void) {
        if let index = rows.firstIndex(where: { $0.id == id }) { change(&rows[index]) }
    }

    private func remove(_ row: Row) {
        reducing[row.id]?.cancel()
        reducing[row.id] = nil
        MediaTemporary.remove(row.workingCopy)
        rows.removeAll { $0.id == row.id }
    }

    private static func read(_ row: Row) async -> Data? {
        let url: URL
        switch (row.workingCopy, row.source) {
        case (let copy?, _): url = copy
        case (nil, .file(let file)): url = file
        case (nil, .photo(let item)): return try? await item.loadTransferable(type: Data.self)
        }
        return await Task.detached { try? Data(contentsOf: url) }.value
    }

    /// Checks each file and makes its preview. The bytes are read again when adding, so many files do not pile up.
    private func inspect() async {
        for row in rows {
            guard !Task.isCancelled else { return }
            if row.source.isVideo { await inspectVideo(row) } else { await inspectPhoto(row) }
        }
    }

    private func inspectVideo(_ row: Row) async {
        let url: URL
        switch row.source {
        case .file(let file):
            url = file
        case .photo(let item):
            guard let copy = try? await item.loadTransferable(type: PickedVideo.self)?.url else {
                update(row.id) { $0.state = .refused("Não foi possível ler o vídeo.") }
                return
            }
            // Removed (or the sheet closed) while Photos was handing it over.
            guard !Task.isCancelled, rows.contains(where: { $0.id == row.id }) else {
                MediaTemporary.remove(copy)
                return
            }
            url = copy
            update(row.id) {
                $0.workingCopy = copy
                $0.name += ".\(copy.pathExtension)"
            }
        }
        let preview = await MediaVideo.preview(of: url)
        let size = MediaVideo.fileSize(url)
        update(row.id) { row in
            row.size = size
            row.type = AttachmentFormatting.contentType(for: url)
            row.preview = preview
            row.image = preview.flatMap { MediaImage.decode($0.jpeg, maximumSide: 120) }
            row.state = preview == nil ? .refused("Este arquivo \(MediaLibrary.notMediaMessage)")
                : size > AttachmentRef.maximumSize ? .tooLarge : .ready
        }
    }

    private func inspectPhoto(_ row: Row) async {
        if case .file(let url) = row.source {
            let size = MediaVideo.fileSize(url)
            let type = AttachmentFormatting.contentType(for: url)
            update(row.id) { $0.size = size; $0.type = type }
            guard UTType(type)?.conforms(to: .image) == true else {
                update(row.id) { $0.state = .refused("Este arquivo \(MediaLibrary.notMediaMessage)") }
                return
            }
            guard size <= AttachmentRef.maximumSize else {
                update(row.id) { $0.state = .refused("Tem \(AttachmentFormatting.size(size)): \(AttachmentFormatting.tooLargeMessage)") }
                return
            }
        }
        guard let data = await Self.read(row) else {
            update(row.id) { $0.state = .refused("Não foi possível ler o arquivo.") }
            return
        }
        guard data.count <= AttachmentRef.maximumSize else {
            update(row.id) { $0.state = .refused("Tem \(AttachmentFormatting.size(data.count)): \(AttachmentFormatting.tooLargeMessage)") }
            return
        }
        let (preview, image) = await Task.detached(priority: .userInitiated) {
            (MediaImage.preview(of: data), MediaImage.decode(data, maximumSide: 120))
        }.value
        update(row.id) { row in
            row.size = data.count
            row.preview = preview
            row.image = image
            if case .photo(let item) = row.source {
                let type = item.supportedContentTypes.first { $0.conforms(to: .image) } ?? .jpeg
                row.type = type.identifier
                row.name += ".\(type.preferredFilenameExtension ?? "jpg")"
            }
            row.state = preview == nil ? .refused("Este arquivo \(MediaLibrary.notMediaMessage)") : .ready
        }
    }

    private func reduce(_ row: Row) {
        let original: URL
        switch (row.workingCopy, row.source) {
        case (let copy?, _): original = copy
        case (nil, .file(let file)): original = file
        case (nil, .photo): return
        }
        let id = row.id
        update(id) { $0.state = .reducing(0) }
        reducing[id] = Task {
            do {
                let reduced = try await MediaVideo.reduce(original) { fraction in
                    Task { @MainActor in
                        update(id) { if case .reducing = $0.state { $0.state = .reducing(fraction) } }
                    }
                }
                guard !Task.isCancelled, rows.contains(where: { $0.id == id }) else {
                    MediaTemporary.remove(reduced)
                    return
                }
                MediaTemporary.remove(row.workingCopy) // the larger copy from Photos; never the user's own file
                update(id) { row in
                    row.workingCopy = reduced
                    row.size = MediaVideo.fileSize(reduced)
                    row.type = UTType.mpeg4Movie.identifier
                    row.name = (row.name as NSString).deletingPathExtension + ".mp4"
                    row.wasReduced = true
                    row.state = .ready
                }
            } catch {
                if !Task.isCancelled { update(id) { $0.state = .refused(error.localizedDescription) } }
            }
            reducing[id] = nil
        }
    }

    private func add() {
        isAdding = true
        Task {
            for row in rows where row.isReady {
                update(row.id) { $0.state = .encrypting }
                do {
                    guard let data = await Self.read(row) else { throw CocoaError(.fileReadUnknown) }
                    try await session.addAttachment(to: request.album.id, fileName: row.name, contentType: row.type,
                                                    data: data, preview: row.preview)
                    MediaTemporary.remove(row.workingCopy)
                    update(row.id) { $0.state = .added }
                } catch {
                    update(row.id) { $0.state = .refused("Não foi adicionado: \(error.localizedDescription)") }
                }
            }
            isAdding = false
            // Stays open only to show what still needs a decision.
            if !rows.contains(where: \.needsAttention) { dismiss() }
        }
    }
}
