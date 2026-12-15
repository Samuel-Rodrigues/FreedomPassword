import AppKit
import FreedomCore
import SwiftUI
import UniformTypeIdentifiers

/// "Importar do 1Password" window (docs/DESIGN.md §14): how to export, a summary before anything is written, then
/// a reminder to throw the unencrypted export away.
struct OnePasswordImportView: View {
    static let windowID = "import-1password"
    static let debugFileKey = "debugImportFile"

    @Environment(VaultSession.self) private var session
    @Environment(\.dismissWindow) private var dismissWindow

    private enum Step {
        case intro
        case reading
        case summary(file: URL, result: OnePasswordImport.Result, fresh: [VaultItem])
        case done(file: URL, count: Int, files: Int, filesMissing: Int)
        case trashed(count: Int)
    }

    @State private var step = Step.intro
    @State private var error: String?
    @State private var choosingFile = false
    @State private var isImporting = false
    @State private var fileProgress: (done: Int, total: Int)?
    /// One cofre per 1Password vault (on by default when the export has vault names).
    @State private var useVaults = true

    var body: some View {
        VStack(alignment: .leading, spacing: Spacing.lg) {
            if session.isUnlocked {
                content
            } else {
                ContentUnavailableView("O cofre está bloqueado", systemImage: "lock",
                                       description: Text("Desbloqueie o cofre para importar."))
                    .frame(maxWidth: .infinity, minHeight: 280)
            }
        }
        .padding(Spacing.xl)
        .frame(width: 520)
        .fileImporter(isPresented: $choosingFile, allowedContentTypes: [Self.exportType]) { result in
            if case .success(let url) = result { read(url) }
        }
        #if DEBUG
        .task {
            if let path = UserDefaults.standard.string(forKey: Self.debugFileKey) { read(URL(filePath: path)) }
        }
        #endif
        .onChange(of: session.isUnlocked) { _, unlocked in
            if !unlocked { step = .intro } // drop the decrypted export from memory
        }
    }

    private static var exportType: UTType { UTType(filenameExtension: "1pux") ?? .data }

    @ViewBuilder
    private var content: some View {
        switch step {
        case .intro:
            intro
        case .reading:
            HStack(spacing: Spacing.md) {
                ProgressView().controlSize(.small)
                Text("Lendo o arquivo…")
            }
            .frame(maxWidth: .infinity, minHeight: 200)
        case .summary(let file, let result, let fresh):
            summary(file: file, result: result, fresh: fresh)
        case .done(let file, let count, let files, let missing):
            done(file: file, count: count, files: files, filesMissing: missing)
        case .trashed(let count):
            trashed(count: count)
        }
    }

    // MARK: - Steps

    private var intro: some View {
        VStack(alignment: .leading, spacing: Spacing.lg) {
            header(symbol: "square.and.arrow.down", title: "Importar do 1Password")
            VStack(alignment: .leading, spacing: Spacing.sm) {
                numbered(1, "No 1Password do Mac, escolha Arquivo › Exportar e a sua conta.")
                numbered(2, "Escolha o formato **1PUX** e salve o arquivo.")
                numbered(3, "Escolha esse arquivo aqui. Antes de gravar, você vê o que vai entrar no cofre.")
            }
            WarningBox(text: "O arquivo exportado pelo 1Password não é criptografado: tem todas as suas senhas em "
                       + "texto aberto. Depois de importar, mande-o para o Lixo.")
            if let error { InlineError(message: error) }
            buttons {
                Button("Cancelar") { dismissWindow(id: Self.windowID) }
                    .keyboardShortcut(.cancelAction)
                Button("Escolher arquivo .1pux…") { choosingFile = true }
                    .keyboardShortcut(.defaultAction)
                    .buttonStyle(.borderedProminent)
                    .tint(Color.fpAccent)
            }
        }
    }

    private func summary(file: URL, result: OnePasswordImport.Result, fresh: [VaultItem]) -> some View {
        let duplicates = result.items.count - fresh.count
        let sensitive = fresh.filter(\.requiresConfirmation).count
        return VStack(alignment: .leading, spacing: Spacing.lg) {
            header(symbol: "doc.text.magnifyingglass", title: "Pronto para importar")
            Text(file.lastPathComponent + (result.vaultNames.isEmpty ? "" : " · " + result.vaultNames.joined(separator: ", ")))
                .foregroundStyle(.secondary)
                .lineLimit(1)
                .truncationMode(.middle)
            HStack(spacing: Spacing.md) {
                countTile(.login, fresh.filter { $0.kind == .login }.count, "Logins")
                countTile(.card, fresh.filter { $0.kind == .card }.count, "Cartões")
                countTile(.secureNote, fresh.filter { $0.kind == .secureNote }.count, "Notas seguras")
            }
            VStack(alignment: .leading, spacing: Spacing.sm) {
                if duplicates > 0 {
                    infoRow("arrow.triangle.2.circlepath", "\(duplicates) já \(duplicates == 1 ? "está" : "estão") no cofre e \(duplicates == 1 ? "será pulado" : "serão pulados").")
                }
                if sensitive > 0 {
                    infoRow("hand.raised", "\(sensitive) \(sensitive == 1 ? "item sensível" : "itens sensíveis") (conta bancária, carteira de cripto, chave SSH…) \(sensitive == 1 ? "vai" : "vão") pedir Touch ID para mostrar ou copiar.")
                }
                infoRow("doc.plaintext", "Outros tipos do 1Password (identidade, conta bancária, servidor…) viram notas seguras com todos os campos.")
                if result.archivedSkipped > 0 {
                    infoRow("archivebox", "\(result.archivedSkipped) \(result.archivedSkipped == 1 ? "item arquivado não será importado" : "itens arquivados não serão importados").")
                }
                let freshIDs = Set(fresh.map(\.id))
                let files = result.files.filter { freshIDs.contains($0.itemID) }.count
                if files > 0 {
                    infoRow("paperclip", "\(files) \(files == 1 ? "arquivo anexado vem" : "arquivos anexados vêm") junto, criptografados (até 50 MB cada).")
                }
            }
            if !result.vaultNames.isEmpty {
                let sorting = existingToSort(result).count
                VStack(alignment: .leading, spacing: Spacing.xs) {
                    Toggle("Separar em cofres como no 1Password (\(Set(result.vaultNames).sorted().joined(separator: ", ")))",
                           isOn: $useVaults)
                    if sorting > 0 {
                        Text("Inclui \(sorting) \(sorting == 1 ? "item que já está" : "itens que já estão") no cofre sem cofre definido.")
                            .font(.callout)
                            .foregroundStyle(.secondary)
                    }
                }
            }
            if let fileProgress {
                HStack(spacing: Spacing.sm) {
                    Text("Trazendo anexos (\(fileProgress.done) de \(fileProgress.total))…").foregroundStyle(.secondary)
                    ProgressView(value: Double(fileProgress.done), total: Double(fileProgress.total))
                }
            }
            if let error { InlineError(message: error) }
            buttons {
                Button("Cancelar") { step = .intro }
                    .keyboardShortcut(.cancelAction)
                let sorting = useVaults ? existingToSort(result).count : 0
                Button(importTitle(fresh: fresh.count, sorting: sorting)) {
                    save(fresh, from: file, result: result)
                }
                .keyboardShortcut(.defaultAction)
                .buttonStyle(.borderedProminent)
                .tint(Color.fpAccent)
                .disabled((fresh.isEmpty && sorting == 0) || isImporting)
            }
        }
    }

    private func done(file: URL, count: Int, files: Int, filesMissing: Int) -> some View {
        VStack(alignment: .leading, spacing: Spacing.lg) {
            header(symbol: "checkmark.circle.fill",
                   title: count == 0 ? "Itens separados em cofres" : "\(count) \(count == 1 ? "item importado" : "itens importados")",
                   color: Color.fpSuccess)
            if files > 0 {
                Text("\(files) \(files == 1 ? "anexo veio" : "anexos vieram") junto.").foregroundStyle(.secondary)
            }
            if filesMissing > 0 {
                Text("\(filesMissing) \(filesMissing == 1 ? "anexo não pôde ser trazido" : "anexos não puderam ser trazidos") (não estavam no arquivo ou passam de 50 MB).")
                    .foregroundStyle(Color.fpWarning)
            }
            Text("Os itens já estão no cofre e sobem para o iCloud com a sincronização.")
                .foregroundStyle(.secondary)
            WarningBox(text: "\"\(file.lastPathComponent)\" continua no disco com as senhas em texto aberto. "
                       + "Mande-o para o Lixo e esvazie o Lixo.")
            if let error { InlineError(message: error) }
            buttons {
                Button("Manter o arquivo") { dismissWindow(id: Self.windowID) }
                    .keyboardShortcut(.cancelAction)
                Button("Mover o arquivo para o Lixo") { trash(file, count: count) }
                    .keyboardShortcut(.defaultAction)
                    .buttonStyle(.borderedProminent)
                    .tint(Color.fpAccent)
            }
        }
    }

    private func trashed(count: Int) -> some View {
        VStack(alignment: .leading, spacing: Spacing.lg) {
            header(symbol: "trash", title: "Arquivo no Lixo")
            Text("Esvazie o Lixo do Finder para apagá-lo de vez. Se o arquivo estiver também em outro lugar (Downloads, "
                 + "um pendrive, o iCloud Drive), apague lá também.")
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            buttons {
                Button("Fechar") { dismissWindow(id: Self.windowID) }
                    .keyboardShortcut(.defaultAction)
                    .buttonStyle(.borderedProminent)
                    .tint(Color.fpAccent)
            }
        }
    }

    // MARK: - Actions

    private func read(_ url: URL) {
        error = nil
        step = .reading
        Task {
            let scoped = url.startAccessingSecurityScopedResource()
            defer { if scoped { url.stopAccessingSecurityScopedResource() } }
            do {
                let result = try await OnePasswordFile.read(url)
                let fresh = OnePasswordImport.newItems(result.items, existing: session.items)
                step = .summary(file: url, result: result, fresh: fresh)
            } catch {
                self.error = error.localizedDescription
                step = .intro
            }
        }
    }

    /// Items already in this vault, without a cofre, that came from a named 1Password vault.
    private func existingToSort(_ result: OnePasswordImport.Result) -> [VaultItem.ID: String] {
        let known = Set(session.groups.map(\.id))
        let ungrouped = session.items.filter { VaultScope.ungrouped.includes($0, knownGroups: known) }
        return OnePasswordImport.vaultNamesOfExisting(ungrouped, in: result)
    }

    private func importTitle(fresh: Int, sorting: Int) -> String {
        if fresh == 0 {
            return sorting == 0 ? "Nada novo para importar" : "Separar \(sorting) \(sorting == 1 ? "item" : "itens") em cofres"
        }
        return "Importar \(fresh) \(fresh == 1 ? "item" : "itens")"
    }

    private func save(_ items: [VaultItem], from file: URL, result: OnePasswordImport.Result) {
        let files = result.files
        isImporting = true
        error = nil
        Task {
            do {
                // Computed before adding, so the new items are not matched to themselves.
                let existing = useVaults ? existingToSort(result) : [:]
                try session.addImported(items)
                if useVaults {
                    var names = existing
                    for item in items { if let name = result.vaultNameByItem[item.id] { names[item.id] = name } }
                    try session.organize(byGroupName: names)
                }
            } catch {
                self.error = "Não foi possível gravar no cofre: \(error.localizedDescription)"
                isImporting = false
                return
            }
            // Then the attached files, one at a time (each read from the export straight into memory).
            let ids = Set(items.map(\.id))
            let wanted = files.filter { ids.contains($0.itemID) }
            let entries = wanted.isEmpty ? [] : OnePasswordFile.fileEntries(of: file)
            var brought = 0
            var missing = 0
            for (index, imported) in wanted.enumerated() {
                fileProgress = (index + 1, wanted.count)
                guard let data = OnePasswordFile.fileData(of: file, documentID: imported.documentID, entries: entries),
                      data.count <= AttachmentRef.maximumSize else {
                    missing += 1
                    continue
                }
                let type = AttachmentFormatting.contentType(for: URL(filePath: imported.fileName))
                if (try? await session.addAttachment(to: imported.itemID, fileName: imported.fileName, contentType: type,
                                                     data: data)) != nil {
                    brought += 1
                } else {
                    missing += 1
                }
            }
            fileProgress = nil
            step = .done(file: file, count: items.count, files: brought, filesMissing: missing)
            isImporting = false
        }
    }

    private func trash(_ file: URL, count: Int) {
        do {
            try FileManager.default.trashItem(at: file, resultingItemURL: nil)
            step = .trashed(count: count)
        } catch {
            self.error = "Não foi possível mover para o Lixo. Apague o arquivo pelo Finder."
        }
    }

    // MARK: - Pieces

    private func header(symbol: String, title: String, color: Color = Color.fpAccentText) -> some View {
        HStack(spacing: Spacing.md) {
            Image(systemName: symbol)
                .font(.title)
                .foregroundStyle(color)
                .accessibilityHidden(true)
            Text(title).font(.title2.bold())
        }
    }

    private func numbered(_ number: Int, _ text: LocalizedStringKey) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: Spacing.sm) {
            Text("\(number).").monospacedDigit().foregroundStyle(.secondary)
            Text(text).fixedSize(horizontal: false, vertical: true)
        }
    }

    private func countTile(_ kind: ItemKind, _ count: Int, _ label: String) -> some View {
        VStack(spacing: Spacing.xs) {
            ItemIcon(kind: kind, size: 28)
            Text("\(count)").font(.title2.bold()).monospacedDigit()
            Text(label).font(.callout).foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, Spacing.md)
        .background(.quaternary.opacity(0.5), in: RoundedRectangle(cornerRadius: 10))
        .accessibilityElement(children: .combine)
    }

    private func infoRow(_ symbol: String, _ text: String) -> some View {
        Label {
            Text(text).fixedSize(horizontal: false, vertical: true)
        } icon: {
            Image(systemName: symbol).foregroundStyle(.secondary)
        }
    }

    private func buttons(@ViewBuilder _ content: () -> some View) -> some View {
        HStack {
            Spacer()
            content()
        }
        .controlSize(.large)
    }
}

private struct WarningBox: View {
    let text: String

    var body: some View {
        Label {
            Text(text).fixedSize(horizontal: false, vertical: true)
        } icon: {
            Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(Color.fpWarning)
        }
        .padding(Spacing.md)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.fpWarning.opacity(0.12), in: RoundedRectangle(cornerRadius: 8))
    }
}
