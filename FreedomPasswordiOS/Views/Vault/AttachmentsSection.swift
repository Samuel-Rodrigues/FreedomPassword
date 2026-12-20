import FreedomCore
import PDFKit
import PhotosUI
import SwiftUI
import UniformTypeIdentifiers
import VisionKit

/// "Anexos" in the iPhone detail (docs/DESIGN.md §18.2, screens 3 and 4): list, add by scanning, from Photos or
/// Files, open full screen, share, delete. Files are decrypted only in memory; sensitive items ask for Face ID first.
struct AttachmentsSection: View {
    let item: VaultItem
    @Environment(AppModel.self) private var model
    @Environment(VaultSession.self) private var session

    @State private var scanning = false
    @State private var choosingPhoto = false
    @State private var photos: [PhotosPickerItem] = []
    @State private var takingPhoto = false
    @State private var choosingFiles = false
    @State private var working: String?
    @State private var error: String?
    @State private var preview: Preview?
    @State private var pendingDelete: AttachmentRef?

    struct Preview: Identifiable {
        let ref: AttachmentRef
        let data: Data
        var id: UUID { ref.id }
    }

    var body: some View {
        Section {
            ForEach(item.attachments) { ref in
                Button { open(ref) } label: { row(ref) }
                    .tint(.primary)
                    .swipeActions {
                        if !item.isInTrash {
                            Button("Apagar", role: .destructive) { pendingDelete = ref }.tint(Color.fpDanger)
                        }
                    }
            }
            if let working {
                HStack(spacing: Spacing.md) {
                    ProgressView()
                    Text("Criptografando \(working)…").foregroundStyle(.secondary)
                }
            }
            if !item.isInTrash {
                Menu {
                    if VNDocumentCameraViewController.isSupported {
                        Button { scanning = true } label: { Label("Escanear documento", systemImage: "doc.viewfinder") }
                    }
                    if UIImagePickerController.isSourceTypeAvailable(.camera) {
                        Button { takingPhoto = true } label: { Label("Tirar foto", systemImage: "camera") }
                    }
                    Button { choosingPhoto = true } label: { Label("Escolher fotos", systemImage: "photo.on.rectangle") }
                    Button { choosingFiles = true } label: { Label("Escolher arquivo", systemImage: "folder") }
                } label: {
                    Label("Adicionar anexo", systemImage: "plus")
                        .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                        .contentShape(Rectangle())
                }
                .disabled(working != nil)
            }
            if let error { InlineError(message: error) }
        } header: {
            // The pickers and sheets hang from this one view. On the Section, a List repeats them in every row, they
            // compete, and "Escolher foto" opened nothing (0.9 to 0.11).
            Text("Anexos").modifier(presentations)
        } footer: {
            Text(item.requiresConfirmation ? "Itens sensíveis pedem \(Biometry.name) para abrir os anexos. Até 50 MB por arquivo."
                                           : "Fotos, PDFs e arquivos até 50 MB, criptografados no cofre.")
        }
    }

    private var presentations: some ViewModifier { Presentations(section: self) }

    private struct Presentations: ViewModifier {
        let section: AttachmentsSection

        func body(content: Content) -> some View {
            content
                .photosPicker(isPresented: section.$choosingPhoto, selection: section.$photos, matching: .images,
                              preferredItemEncoding: .current)
                .onChange(of: section.photos) { _, picked in
                    guard !picked.isEmpty else { return }
                    section.photos = []
                    section.addPhotos(picked)
                }
                .fileImporter(isPresented: section.$choosingFiles, allowedContentTypes: [.item], allowsMultipleSelection: true) { result in
                    if case .success(let urls) = result { section.addFiles(urls) }
                }
                .fullScreenCover(isPresented: section.$scanning) {
                    DocumentScanner { pages in
                        section.scanning = false
                        if let pages {
                            section.add(data: DocumentScanner.pdf(of: pages), fileName: "Documento escaneado \(AttachmentsSection.stamp()).pdf",
                                        type: UTType.pdf.identifier)
                        }
                    }
                    .ignoresSafeArea()
                }
                .fullScreenCover(isPresented: section.$takingPhoto) {
                    CameraPicker(done: { image in
                        section.takingPhoto = false
                        if let data = image?.jpegData(compressionQuality: 0.9) {
                            section.add(data: data, fileName: "Foto \(AttachmentsSection.stamp()).jpg", type: UTType.jpeg.identifier)
                        }
                    })
                    .ignoresSafeArea()
                }
                .fullScreenCover(item: section.$preview) { preview in
                    AttachmentViewer(ref: preview.ref, data: preview.data)
                }
                .confirmationDialog("Apagar “\(section.pendingDelete?.fileName ?? "")”?",
                                    isPresented: Binding(get: { section.pendingDelete != nil },
                                                         set: { if !$0 { section.pendingDelete = nil } }),
                                    titleVisibility: .visible, presenting: section.pendingDelete) { ref in
                    Button("Apagar anexo", role: .destructive) {
                        do { try section.session.deleteAttachment(ref.id, from: section.item.id) }
                        catch { section.error = error.localizedDescription }
                    }
                } message: { _ in
                    Text("O arquivo sai do cofre em todos os aparelhos.")
                }
        }
    }

    private func row(_ ref: AttachmentRef) -> some View {
        HStack(spacing: Spacing.md) {
            AttachmentThumb(ref: ref)
            VStack(alignment: .leading, spacing: 2) {
                Text(ref.fileName).lineLimit(1).truncationMode(.middle)
                Text(AttachmentFormatting.size(ref.size)).font(.subheadline).foregroundStyle(.secondary)
            }
            Spacer()
            Image(systemName: "chevron.right").font(.footnote.weight(.semibold)).foregroundStyle(.tertiary)
        }
        .frame(minHeight: 52)
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
        .accessibilityHint("Abre o anexo")
    }

    // MARK: - Actions

    private func open(_ ref: AttachmentRef) {
        model.confirmationGate.perform(for: item, reason: "abrir o anexo “\(ref.fileName)”") {
            Task {
                do { preview = Preview(ref: ref, data: try await session.attachmentData(ref)) }
                catch { self.error = error.localizedDescription }
            }
        }
    }

    /// One at a time, so several photos are not all in memory together.
    private func addPhotos(_ picked: [PhotosPickerItem]) {
        error = nil
        let stamp = Self.stamp()
        Task {
            for (index, item) in picked.enumerated() {
                let type = item.supportedContentTypes.first { $0.conforms(to: .image) } ?? .jpeg
                let number = picked.count > 1 ? " \(index + 1)" : ""
                let name = "Foto \(stamp)\(number).\(type.preferredFilenameExtension ?? "jpg")"
                working = name
                guard let data = try? await item.loadTransferable(type: Data.self) else {
                    error = "Não foi possível ler uma das fotos."
                    continue
                }
                await store(data: data, fileName: name, type: type.identifier)
            }
            working = nil
        }
    }

    private func addFiles(_ urls: [URL]) {
        for url in urls {
            let scoped = url.startAccessingSecurityScopedResource()
            defer { if scoped { url.stopAccessingSecurityScopedResource() } }
            guard let data = try? Data(contentsOf: url) else {
                error = "Não foi possível ler “\(url.lastPathComponent)”."
                continue
            }
            add(data: data, fileName: url.lastPathComponent, type: AttachmentFormatting.contentType(for: url))
        }
    }

    private func add(data: Data, fileName: String, type: String) {
        error = nil
        working = fileName
        Task {
            await store(data: data, fileName: fileName, type: type)
            working = nil
        }
    }

    private func store(data: Data, fileName: String, type: String) async {
        guard data.count <= AttachmentRef.maximumSize else {
            error = "“\(fileName)” tem \(AttachmentFormatting.size(data.count)): \(AttachmentFormatting.tooLargeMessage)"
            return
        }
        do { try await session.addAttachment(to: item.id, fileName: fileName, contentType: type, data: data) }
        catch { self.error = "“\(fileName)” não foi adicionado: \(error.localizedDescription)" }
    }

    private static func stamp() -> String {
        Date.now.formatted(.dateTime.day().month(.twoDigits).year().hour().minute()).replacingOccurrences(of: "/", with: "-")
    }
}

private struct AttachmentThumb: View {
    let ref: AttachmentRef

    var body: some View {
        let kind = AttachmentFormatting.kind(ref)
        let tint: Color = switch kind {
        case .image: .blue
        case .pdf: Color.fpDanger
        case .text: PasskeyBadge.tint
        case .other: .secondary
        }
        Group {
            if kind == .image {
                Image(systemName: "photo").font(.system(size: 16))
            } else {
                Text(AttachmentFormatting.badge(ref)).font(.system(size: 10, weight: .bold))
            }
        }
        .foregroundStyle(tint)
        .frame(width: 40, height: 40)
        .background(tint.opacity(0.12), in: RoundedRectangle(cornerRadius: 8))
        .accessibilityHidden(true)
    }
}

/// Screen 4: full screen, pinch to zoom, share (a copy without encryption, as the note says).
private struct AttachmentViewer: View {
    let ref: AttachmentRef
    let data: Data
    @Environment(\.dismiss) private var dismiss
    @State private var scale: CGFloat = 1

    var body: some View {
        NavigationStack {
            content
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(Color.black)
                .safeAreaInset(edge: .bottom) {
                    Text("Compartilhar cria uma cópia sem criptografia fora do cofre.")
                        .font(.footnote).foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity).padding(Spacing.md).background(.bar)
                }
                .navigationTitle(ref.fileName)
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) { Button("Fechar") { dismiss() } }
                    ToolbarItem(placement: .primaryAction) {
                        ShareLink(item: SharedAttachment(data: data, fileName: ref.fileName, contentType: ref.contentType),
                                  preview: SharePreview(ref.fileName)) {
                            Label("Compartilhar", systemImage: "square.and.arrow.up")
                        }
                    }
                }
        }
    }

    @ViewBuilder
    private var content: some View {
        switch AttachmentFormatting.kind(ref) {
        case .image:
            if let image = UIImage(data: data) {
                Image(uiImage: image).resizable().scaledToFit()
                    .scaleEffect(scale)
                    .gesture(MagnifyGesture().onChanged { scale = max(1, min($0.magnification, 5)) })
                    .accessibilityLabel("Imagem \(ref.fileName)")
            } else {
                unsupported
            }
        case .pdf:
            PDFDataView(data: data)
        case .text:
            ScrollView {
                Text(String(decoding: data, as: UTF8.self)).font(.body.monospaced()).textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading).padding(Spacing.lg)
            }
            .background(Color(uiColor: .systemBackground))
        case .other:
            unsupported
        }
    }

    private var unsupported: some View {
        ContentUnavailableView("Sem visualização", systemImage: "doc",
                               description: Text("Use Compartilhar para abrir este arquivo em outro app."))
    }
}

/// The decrypted file for the share sheet.
struct SharedAttachment: Transferable {
    let data: Data
    let fileName: String
    let contentType: String

    static var transferRepresentation: some TransferRepresentation {
        DataRepresentation(exportedContentType: .data) { $0.data }
            .suggestedFileName { $0.fileName }
    }
}

private struct PDFDataView: UIViewRepresentable {
    let data: Data

    func makeUIView(context: Context) -> PDFView {
        let view = PDFView()
        view.autoScales = true
        view.document = PDFDocument(data: data)
        return view
    }

    func updateUIView(_ view: PDFView, context: Context) {}
}

/// The system document camera. Attachments keep the pages as one PDF, albums as photos; both are made in memory.
struct DocumentScanner: UIViewControllerRepresentable {
    let done: ([UIImage]?) -> Void

    static func pdf(of pages: [UIImage]) -> Data {
        let bounds = CGRect(x: 0, y: 0, width: 612, height: 792)
        return UIGraphicsPDFRenderer(bounds: bounds).pdfData { context in
            for page in pages {
                context.beginPage()
                let scale = min(bounds.width / page.size.width, bounds.height / page.size.height)
                let size = CGSize(width: page.size.width * scale, height: page.size.height * scale)
                page.draw(in: CGRect(x: (bounds.width - size.width) / 2, y: (bounds.height - size.height) / 2,
                                     width: size.width, height: size.height))
            }
        }
    }

    func makeCoordinator() -> Coordinator { Coordinator(done: done) }

    func makeUIViewController(context: Context) -> VNDocumentCameraViewController {
        let controller = VNDocumentCameraViewController()
        controller.delegate = context.coordinator
        return controller
    }

    func updateUIViewController(_ controller: VNDocumentCameraViewController, context: Context) {}

    final class Coordinator: NSObject, VNDocumentCameraViewControllerDelegate {
        let done: ([UIImage]?) -> Void

        init(done: @escaping ([UIImage]?) -> Void) {
            self.done = done
        }

        func documentCameraViewController(_ controller: VNDocumentCameraViewController, didFinishWith scan: VNDocumentCameraScan) {
            done((0..<scan.pageCount).map(scan.imageOfPage(at:)))
        }

        func documentCameraViewControllerDidCancel(_ controller: VNDocumentCameraViewController) { done(nil) }

        func documentCameraViewController(_ controller: VNDocumentCameraViewController, didFailWithError error: any Error) {
            done(nil)
        }
    }
}
