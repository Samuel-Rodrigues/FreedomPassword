import AppKit
import FreedomCore
import PDFKit
import SwiftUI
import UniformTypeIdentifiers

/// "Anexos" in the item detail (docs/DESIGN.md §18.2, screen 1): list, add by button or drop, view, save a copy,
/// delete. Files are decrypted only in memory; sensitive items ask for Touch ID first (`protect`).
struct AttachmentsSection: View {
    let item: VaultItem
    let protect: Protect
    @Environment(VaultSession.self) private var session

    @State private var selection: UUID?
    @State private var choosingFiles = false
    @State private var progress: (name: String, done: Int, total: Int)?
    @State private var error: String?
    @State private var dropTargeted = false
    @State private var preview: Preview?
    @State private var exporting: ExportDocument?
    @State private var pendingDelete: AttachmentRef?

    struct Preview: Identifiable {
        let ref: AttachmentRef
        let data: Data
        var id: UUID { ref.id }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: Spacing.sm) {
            HStack(alignment: .firstTextBaseline) {
                Text(item.attachments.isEmpty ? "Anexos" : "Anexos (\(item.attachments.count))").font(.callout.weight(.medium))
                Text("até 50 MB por arquivo").font(.caption).foregroundStyle(.secondary)
            }
            if !item.attachments.isEmpty {
                VStack(spacing: 0) {
                    ForEach(Array(item.attachments.enumerated()), id: \.element.id) { index, ref in
                        if index > 0 { Divider().padding(.leading, Spacing.lg) }
                        row(ref)
                    }
                }
                .background(Color(nsColor: .controlBackgroundColor), in: RoundedRectangle(cornerRadius: Radius.block))
                .overlay(RoundedRectangle(cornerRadius: Radius.block).strokeBorder(.separator))
            }
            if let progress {
                HStack(spacing: Spacing.sm) {
                    Text("Criptografando \(progress.name)…").font(.callout).foregroundStyle(.secondary)
                    ProgressView(value: Double(progress.done), total: Double(max(progress.total, 1)))
                }
                .accessibilityElement(children: .combine)
            }
            if !item.isInTrash {
                dropZone
            }
            if let error {
                Text(error).font(.callout).foregroundStyle(Color.fpDanger)
                    .accessibilityAddTraits(.isStaticText)
                    .accessibilityLabel("Erro: \(error)")
            }
        }
        .fileImporter(isPresented: $choosingFiles, allowedContentTypes: [.item], allowsMultipleSelection: true) { result in
            if case .success(let urls) = result { add(urls) }
        }
        .fileExporter(isPresented: Binding(get: { exporting != nil }, set: { if !$0 { exporting = nil } }),
                      document: exporting, contentType: .data, defaultFilename: exporting?.name) { _ in exporting = nil }
        .sheet(item: $preview) { preview in
            AttachmentPreviewWindow(ref: preview.ref, data: preview.data) { saveCopy(preview.ref, preview.data) }
        }
        .confirmationDialog("Apagar “\(pendingDelete?.fileName ?? "")”?",
                            isPresented: Binding(get: { pendingDelete != nil }, set: { if !$0 { pendingDelete = nil } }),
                            titleVisibility: .visible, presenting: pendingDelete) { ref in
            Button("Apagar anexo", role: .destructive) {
                do { try session.deleteAttachment(ref.id, from: item.id) } catch { self.error = error.localizedDescription }
            }
            Button("Cancelar", role: .cancel) {}
        } message: { _ in
            Text("O arquivo sai do cofre em todos os aparelhos.")
        }
    }

    // MARK: - Pieces

    private func row(_ ref: AttachmentRef) -> some View {
        let isSelected = selection == ref.id
        return HStack(spacing: Spacing.md) {
            thumbnail(ref)
            VStack(alignment: .leading, spacing: 1) {
                Text(ref.fileName).lineLimit(1).truncationMode(.middle)
                Text(AttachmentFormatting.detail(ref)).font(.caption).foregroundStyle(.secondary)
            }
            Spacer()
            if isSelected {
                Button("Visualizar") { open(ref) }
                Button("Salvar cópia…") { load(ref) { saveCopy(ref, $0) } }
                if !item.isInTrash {
                    Button("Apagar…", role: .destructive) { pendingDelete = ref }
                }
            }
        }
        .padding(.horizontal, Spacing.lg)
        .padding(.vertical, Spacing.sm)
        .background(isSelected ? Color.fpAccent.opacity(0.08) : .clear)
        .contentShape(Rectangle())
        .onTapGesture { selection = ref.id }
        .onTapGesture(count: 2) { open(ref) }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("\(ref.fileName), \(AttachmentFormatting.size(ref.size))")
        .accessibilityAction(named: "Visualizar") { open(ref) }
    }

    private func thumbnail(_ ref: AttachmentRef) -> some View {
        let kind = AttachmentFormatting.kind(ref)
        let tint: Color = switch kind {
        case .image: .blue
        case .pdf: Color.fpDanger
        case .text: PasskeyBadge.tint
        case .other: .secondary
        }
        return Group {
            if kind == .image {
                Image(systemName: "photo").font(.system(size: 16))
            } else {
                Text(AttachmentFormatting.badge(ref)).font(.system(size: 10, weight: .bold))
            }
        }
        .foregroundStyle(tint)
        .frame(width: 36, height: 36)
        .background(tint.opacity(0.12), in: RoundedRectangle(cornerRadius: 6))
        .accessibilityHidden(true)
    }

    private var dropZone: some View {
        Button { choosingFiles = true } label: {
            VStack(spacing: 2) {
                Text("Arraste arquivos para cá ou **Adicionar arquivo…**").foregroundStyle(Color.fpAccentText)
                Text("Fotos, PDFs e qualquer arquivo até 50 MB. Ficam criptografados no cofre e sincronizam pelo iCloud.")
                    .font(.caption).foregroundStyle(.secondary).multilineTextAlignment(.center)
            }
            .frame(maxWidth: .infinity)
            .padding(Spacing.md)
            .background(RoundedRectangle(cornerRadius: Radius.block)
                .strokeBorder(style: StrokeStyle(lineWidth: 1.5, dash: [5, 4]))
                .foregroundStyle(dropTargeted ? Color.fpAccent : Color.fpAccent.opacity(0.4)))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(progress != nil)
        .onDrop(of: [.fileURL], isTargeted: $dropTargeted) { providers in
            Task {
                var urls: [URL] = []
                for provider in providers {
                    if let url = try? await provider.loadItem(forTypeIdentifier: UTType.fileURL.identifier) as? URL { urls.append(url) }
                    else if let data = try? await provider.loadItem(forTypeIdentifier: UTType.fileURL.identifier) as? Data,
                            let url = URL(dataRepresentation: data, relativeTo: nil) { urls.append(url) }
                }
                add(urls)
            }
            return true
        }
        .accessibilityLabel("Adicionar arquivo")
    }

    // MARK: - Actions

    private func add(_ urls: [URL]) {
        guard !urls.isEmpty else { return }
        error = nil
        Task {
            for (index, url) in urls.enumerated() {
                progress = (url.lastPathComponent, index, urls.count)
                let scoped = url.startAccessingSecurityScopedResource()
                defer { if scoped { url.stopAccessingSecurityScopedResource() } }
                let size = (try? url.resourceValues(forKeys: [.fileSizeKey]))?.fileSize ?? 0
                guard size <= AttachmentRef.maximumSize else {
                    error = "“\(url.lastPathComponent)” tem \(AttachmentFormatting.size(size)): \(AttachmentFormatting.tooLargeMessage)"
                    continue
                }
                do {
                    let data = try Data(contentsOf: url)
                    try await session.addAttachment(to: item.id, fileName: url.lastPathComponent,
                                                    contentType: AttachmentFormatting.contentType(for: url), data: data)
                } catch {
                    self.error = "“\(url.lastPathComponent)” não foi adicionado: \(error.localizedDescription)"
                }
            }
            progress = nil
        }
    }

    private func load(_ ref: AttachmentRef, then action: @escaping @MainActor (Data) -> Void) {
        protect("abrir o anexo “\(ref.fileName)”") {
            Task {
                do { action(try await session.attachmentData(ref)) } catch { self.error = error.localizedDescription }
            }
        }
    }

    private func open(_ ref: AttachmentRef) {
        selection = ref.id
        load(ref) { data in preview = Preview(ref: ref, data: data) }
    }

    private func saveCopy(_ ref: AttachmentRef, _ data: Data) {
        exporting = ExportDocument(data: data, name: ref.fileName)
    }
}

/// The decrypted bytes, for the save panel (written only where the user chooses).
struct ExportDocument: FileDocument {
    static var readableContentTypes: [UTType] { [.data] }
    let data: Data
    var name: String = ""

    init(data: Data, name: String) {
        self.data = data
        self.name = name
    }

    init(configuration: ReadConfiguration) throws {
        data = configuration.file.regularFileContents ?? Data()
    }

    func fileWrapper(configuration: WriteConfiguration) throws -> FileWrapper {
        FileWrapper(regularFileWithContents: data)
    }
}

/// Screen 2: the file shown from memory, with "Salvar cópia…" and "Fechar".
private struct AttachmentPreviewWindow: View {
    let ref: AttachmentRef
    let data: Data
    let saveCopy: () -> Void
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Text(ref.fileName).font(.headline).lineLimit(1).truncationMode(.middle)
                Spacer()
                Button("Salvar cópia…") { saveCopy() }
                Button("Fechar") { dismiss() }
                    .keyboardShortcut(.defaultAction)
                    .buttonStyle(.borderedProminent)
                    .tint(Color.fpAccent)
            }
            .padding(Spacing.md)
            Divider()
            content
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(Color(nsColor: .underPageBackgroundColor))
            Divider()
            Text("Aberto só na memória: nada decifrado é gravado no disco. “Salvar cópia…” grava onde você escolher, sem criptografia.")
                .font(.caption).foregroundStyle(.secondary)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(Spacing.md)
        }
        .frame(minWidth: 640, idealWidth: 760, minHeight: 520, idealHeight: 640)
    }

    @ViewBuilder
    private var content: some View {
        switch AttachmentFormatting.kind(ref) {
        case .image:
            if let image = NSImage(data: data) {
                Image(nsImage: image).resizable().scaledToFit().padding(Spacing.lg)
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
        case .other:
            unsupported
        }
    }

    private var unsupported: some View {
        ContentUnavailableView("Sem visualização", systemImage: "doc",
                               description: Text("Use “Salvar cópia…” para abrir este arquivo em outro app."))
    }
}

private struct PDFDataView: NSViewRepresentable {
    let data: Data

    func makeNSView(context: Context) -> PDFView {
        let view = PDFView()
        view.autoScales = true
        view.document = PDFDocument(data: data)
        return view
    }

    func updateNSView(_ view: PDFView, context: Context) {}
}
