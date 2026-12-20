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
                    Menu("Adicionar fotos") {
                        Button("Do app Fotos…") { choosingPhotos = true }
                        Button("Do Finder…") { choosingFiles = true }
                    }
                    .fixedSize()
                    Text("ou arraste para cá · até 50 MB cada").font(.callout).foregroundStyle(.secondary)
                }
            }
            if item.attachments.isEmpty {
                ContentUnavailableView("Nenhuma foto ainda", systemImage: "photo",
                                       description: Text("Elas ficam criptografadas no cofre e sincronizam pelo iCloud."))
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
        .fileImporter(isPresented: $choosingFiles, allowedContentTypes: [.image], allowsMultipleSelection: true) { result in
            if case .success(let urls) = result, !urls.isEmpty {
                adding = MediaAddRequest(album: item, sources: urls.map(MediaSource.file))
            }
        }
        .photosPicker(isPresented: $choosingPhotos, selection: $photos, matching: .images, preferredItemEncoding: .current)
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
            if what == "viewer", item.attachments.count > 2 {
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
    @State private var viewer: MediaViewerRequest?

    private var albums: [VaultItem] {
        ItemQuery.results(session.scopedItems, selection: .kind(.mediaAlbum), search: search, order: .name)
    }

    var body: some View {
        let albums = albums
        let months = MediaLibrary.months(albums, includingSensitive: showsSensitive)
        let entries = months.flatMap(\.entries)
        Group {
            if months.isEmpty {
                ContentUnavailableView(search.isEmpty ? "Nenhuma foto para mostrar" : "Nada encontrado para “\(search)”",
                                       systemImage: "photo.on.rectangle.angled",
                                       description: Text(search.isEmpty ? "Crie um álbum em “Álbuns” e adicione fotos."
                                                                        : "A busca olha o nome dos álbuns."))
            } else {
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: Spacing.xl) {
                        ForEach(months) { month in
                            VStack(alignment: .leading, spacing: Spacing.sm) {
                                HStack(alignment: .firstTextBaseline, spacing: Spacing.sm) {
                                    Text(month.title).font(.headline).accessibilityAddTraits(.isHeader)
                                    Text(MediaLibrary.countText(month.entries.count)).font(.callout).foregroundStyle(.secondary)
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
        .safeAreaInset(edge: .bottom, spacing: 0) { footer(hidden: albums.count { $0.requiresConfirmation }) }
        .navigationTitle("Mídias")
        .navigationSubtitle(MediaLibrary.countText(entries.count))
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
    @State private var confirmDelete = false
    @State private var error: String?

    init(request: MediaViewerRequest) {
        _entries = State(initialValue: request.entries)
        _current = State(initialValue: request.start)
    }

    private var index: Int { entries.firstIndex { $0.id == current } ?? 0 }
    private var entry: MediaEntry? { entries.indices.contains(index) ? entries[index] : nil }
    private var canDelete: Bool { session.item(id: entry?.albumID)?.isInTrash == false }

    var body: some View {
        VStack(spacing: 0) {
            header
            if let entry {
                HStack(spacing: Spacing.md) {
                    arrow("chevron.left", "Foto anterior", .leftArrow, step: -1)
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
                    arrow("chevron.right", "Próxima foto", .rightArrow, step: 1)
                }
                .padding(Spacing.md)
            }
            if let error { InlineError(message: error).padding(.bottom, Spacing.sm) }
            MediaStrip(entries: entries, current: $current)
            HStack {
                Text("Aberta só na memória. “Salvar cópia…” grava sem criptografia onde você escolher.")
                Spacer()
                Text("← → navega · ⌘+ amplia · Esc fecha")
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
        .confirmationDialog("Apagar “\(entry?.ref.fileName ?? "")”?", isPresented: $confirmDelete, titleVisibility: .visible) {
            Button("Apagar foto", role: .destructive, action: delete)
            Button("Cancelar", role: .cancel) {}
        } message: {
            Text("A foto sai do cofre em todos os aparelhos e não passa por Itens apagados.")
        }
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
            if canDelete { Button("Apagar…", role: .destructive) { confirmDelete = true } }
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

    private func delete() {
        guard let entry else { return }
        let position = index
        do {
            try session.deleteAttachment(entry.id, from: entry.albumID)
            entries.remove(at: position)
            if entries.isEmpty { dismiss() } else { current = entries[min(position, entries.count - 1)].id }
        } catch {
            self.error = error.localizedDescription
        }
    }
}

// MARK: - Adding

enum MediaSource {
    case file(URL)
    case photo(PhotosPickerItem)
}

struct MediaAddRequest: Identifiable {
    let id = UUID()
    let album: VaultItem
    let sources: [MediaSource]
}

/// The chosen files with their state, the 50 MB limit and the note about the originals (screen 4).
private struct MediaAddSheet: View {
    let request: MediaAddRequest
    @Environment(\.dismiss) private var dismiss
    @Environment(VaultSession.self) private var session
    @State private var rows: [Row]
    @State private var isAdding = false

    private enum RowState {
        case reading, ready, encrypting, added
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

        var isReady: Bool { if case .ready = state { true } else { false } }
        var isReading: Bool { if case .reading = state { true } else { false } }
    }

    init(request: MediaAddRequest) {
        self.request = request
        _rows = State(initialValue: request.sources.enumerated().map { index, source in
            switch source {
            case .file(let url): Row(source: source, name: url.lastPathComponent)
            case .photo: Row(source: source, name: "Foto \(index + 1)")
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
                .frame(height: min(CGFloat(rows.count) * 58 + 12, 300))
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
                Button(readyCount == 1 ? "Adicionar 1 foto" : "Adicionar \(readyCount) fotos") { add() }
                    .keyboardShortcut(.defaultAction)
                    .buttonStyle(.borderedProminent)
                    .tint(Color.fpAccent)
                    .disabled(isAdding || readyCount == 0 || rows.contains(where: \.isReading))
            }
        }
        .padding(Spacing.xl)
        .frame(width: 540)
        .interactiveDismissDisabled(isAdding)
        .task { await inspect() }
    }

    private func rowView(_ row: Row) -> some View {
        HStack(spacing: Spacing.md) {
            Color.secondary.opacity(0.12)
                .overlay { if let image = row.image { Image(decorative: image, scale: 1).resizable().scaledToFill() } }
                .frame(width: 40, height: 40)
                .clipShape(RoundedRectangle(cornerRadius: Radius.field))
            VStack(alignment: .leading, spacing: 2) {
                Text(row.name).lineLimit(1).truncationMode(.middle)
                if case .refused(let reason) = row.state {
                    Text(reason).font(.callout).foregroundStyle(Color.fpDanger).lineLimit(2)
                } else if row.size > 0 {
                    Text(AttachmentFormatting.size(row.size)).font(.callout).foregroundStyle(.secondary)
                }
            }
            Spacer()
            switch row.state {
            case .reading: ProgressView().controlSize(.small).accessibilityLabel("Lendo")
            case .encrypting:
                Text("Criptografando…").font(.callout).foregroundStyle(.secondary)
                ProgressView().controlSize(.small)
            case .ready: Label("Pronta", systemImage: "checkmark").font(.callout).foregroundStyle(Color.fpSuccess)
            case .added: Label("Adicionada", systemImage: "checkmark.circle.fill").font(.callout).foregroundStyle(Color.fpSuccess)
            case .refused:
                Button("Remover") { rows.removeAll { $0.id == row.id } }.disabled(isAdding)
            }
        }
        .padding(.vertical, 3)
        .accessibilityElement(children: .contain)
    }

    private func update(_ id: UUID, _ change: (inout Row) -> Void) {
        if let index = rows.firstIndex(where: { $0.id == id }) { change(&rows[index]) }
    }

    private static func read(_ source: MediaSource) async -> Data? {
        switch source {
        case .file(let url): await Task.detached { try? Data(contentsOf: url) }.value
        case .photo(let item): try? await item.loadTransferable(type: Data.self)
        }
    }

    /// Checks each file and makes its preview. The bytes are read again when adding, so many photos do not pile up.
    private func inspect() async {
        for row in rows {
            if case .file(let url) = row.source {
                let size = (try? url.resourceValues(forKeys: [.fileSizeKey]))?.fileSize ?? 0
                let type = AttachmentFormatting.contentType(for: url)
                update(row.id) { $0.size = size; $0.type = type }
                guard size <= AttachmentRef.maximumSize else {
                    update(row.id) { $0.state = .refused("Tem \(AttachmentFormatting.size(size)): \(AttachmentFormatting.tooLargeMessage)") }
                    continue
                }
                guard UTType(type)?.conforms(to: .image) == true else {
                    update(row.id) { $0.state = .refused("Este arquivo \(MediaLibrary.notAPhotoMessage)") }
                    continue
                }
            }
            let data = await Self.read(row.source)
            guard !Task.isCancelled else { return }
            guard let data else {
                update(row.id) { $0.state = .refused("Não foi possível ler o arquivo.") }
                continue
            }
            guard data.count <= AttachmentRef.maximumSize else {
                update(row.id) { $0.state = .refused("Tem \(AttachmentFormatting.size(data.count)): \(AttachmentFormatting.tooLargeMessage)") }
                continue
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
                row.state = preview == nil ? .refused("Este arquivo \(MediaLibrary.notAPhotoMessage)") : .ready
            }
        }
    }

    private func add() {
        isAdding = true
        Task {
            for row in rows where row.isReady {
                update(row.id) { $0.state = .encrypting }
                do {
                    guard let data = await Self.read(row.source) else { throw CocoaError(.fileReadUnknown) }
                    try await session.addAttachment(to: request.album.id, fileName: row.name, contentType: row.type,
                                                    data: data, preview: row.preview)
                    update(row.id) { $0.state = .added }
                } catch {
                    update(row.id) { $0.state = .refused("Não foi adicionada: \(error.localizedDescription)") }
                }
            }
            isAdding = false
            // Stays open only to show what failed.
            if !rows.contains(where: { if case .refused = $0.state { true } else { false } }) { dismiss() }
        }
    }
}
