import AppKit
import FreedomCore
import SwiftUI
import UniformTypeIdentifiers

/// "Backup do cofre" window (docs/DESIGN.md §15): export an encrypted copy of the vault, or bring back items that
/// are no longer in the vault from such a copy (or from the automatic backups).
struct BackupView: View {
    static let windowID = "backup"
    nonisolated static let fileType = UTType(filenameExtension: VaultFile.fileExtension) ?? .data

    @Environment(VaultSession.self) private var session
    @Environment(\.dismissWindow) private var dismissWindow

    private enum Step {
        case start
        case needsKeys(file: URL, backup: VaultFile)
        case review(file: URL, plan: BackupRestorePlan, backupVaultID: UUID)
        case restored(count: Int)
    }

    @State private var step = Step.start
    @State private var exportDocument: VaultBackupDocument?
    @State private var choosingFile = false
    /// Getting the export ready: attachments brought from iCloud so far (total 0 = building the file).
    @State private var preparing: (done: Int, total: Int)?
    /// Attachments that did not come from iCloud; the user decides whether to export without them.
    @State private var missingFiles: [String] = []
    @State private var leftOut = 0
    @State private var message: String?
    @State private var error: String?
    @State private var password = ""
    @State private var secretKeyText = ""
    @State private var isWorking = false
    /// Unpacked `.fpbackup` (temporary, still encrypted): its attachment files.
    @State private var attachmentsFolder: URL?
    @State private var archiveCleanUp: (() -> Void)?

    var body: some View {
        VStack(alignment: .leading, spacing: Spacing.lg) {
            if session.isUnlocked {
                content
            } else {
                ContentUnavailableView("O cofre está bloqueado", systemImage: "lock",
                                       description: Text("Desbloqueie o cofre para fazer ou restaurar um backup."))
                    .frame(maxWidth: .infinity, minHeight: 280)
            }
        }
        .padding(Spacing.xl)
        .frame(width: 520)
        .fileExporter(isPresented: Binding(get: { exportDocument != nil }, set: { if !$0 { exportDocument = nil } }),
                      document: exportDocument, contentType: BackupArchive.type,
                      defaultFilename: "Freedom Password backup \(Date.now.formatted(.iso8601.year().month().day())).\(BackupArchive.fileExtension)") { result in
            switch result {
            case .success(let url):
                try? FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)
                message = "Backup salvo em \"\(url.lastPathComponent)\""
                    + (leftOut > 0 ? ", sem \(Self.filesText(leftOut)) que não veio do iCloud." : ".")
            case .failure(let failure):
                error = "Não foi possível salvar o backup: \(failure.localizedDescription)"
            }
        }
        .fileImporter(isPresented: $choosingFile, allowedContentTypes: [Self.fileType, BackupArchive.type]) { result in
            if case .success(let url) = result { open(url) }
        }
        .alert("\(Self.filesText(missingFiles.count)) não \(missingFiles.count == 1 ? "veio" : "vieram") do iCloud",
               isPresented: Binding(get: { !missingFiles.isEmpty }, set: { if !$0 { missingFiles = [] } })) {
            Button("Tentar de novo") { export() }
            Button("Exportar mesmo assim") {
                let count = missingFiles.count
                Task { await makeArchive(leavingOut: count) }
            }
            Button("Cancelar", role: .cancel) {}
        } message: {
            Text("Esses arquivos não estão neste Mac e ficariam fora do backup: "
                 + missingFiles.prefix(5).joined(separator: ", ") + (missingFiles.count > 5 ? "…" : ".")
                 + " Confira a conexão e a sincronização com o iCloud.")
        }
        .onChange(of: session.isUnlocked) { _, unlocked in
            if !unlocked { reset() } // drop decrypted backup items from memory
        }
    }

    @ViewBuilder
    private var content: some View {
        switch step {
        case .start:
            start
        case .needsKeys(let file, let backup):
            keys(file: file, backup: backup)
        case .review(let file, let plan, let backupVaultID):
            review(file: file, plan: plan, backupVaultID: backupVaultID)
        case .restored(let count):
            restored(count: count)
        }
    }

    // MARK: - Steps

    private var start: some View {
        VStack(alignment: .leading, spacing: Spacing.lg) {
            header("externaldrive", "Backup do cofre")
            card(symbol: "square.and.arrow.up", title: "Exportar backup",
                 text: "Uma cópia criptografada do cofre e dos anexos para guardar fora do iCloud (pendrive, HD externo). "
                       + "Abre só com a senha mestra e a Chave Secreta do Kit de Emergência.") {
                if let preparing {
                    ProgressView().controlSize(.small)
                    Text(preparing.total > 0 ? "Baixando do iCloud: \(preparing.done + 1) de \(preparing.total)" : "Preparando…")
                        .font(.callout).foregroundStyle(.secondary).monospacedDigit()
                }
                Button("Exportar backup…") { export() }
                    .buttonStyle(.borderedProminent)
                    .tint(Color.fpAccent)
                    .disabled(preparing != nil)
            }
            card(symbol: "arrow.uturn.backward", title: "Restaurar de um backup",
                 text: "Traz de volta os itens que não estão mais no cofre. O que ainda está no cofre não muda.") {
                HStack {
                    Button("Mostrar os backups automáticos") {
                        NSWorkspace.shared.open(session.storage.location.backupsDirectory)
                    }
                    Button("Escolher backup…") { choosingFile = true }
                }
            }
            if let message {
                Label(message, systemImage: "checkmark.circle.fill").foregroundStyle(Color.fpSuccess)
            }
            if let error { InlineError(message: error) }
            buttons {
                Button("Fechar") { dismissWindow(id: Self.windowID) }
                    .keyboardShortcut(.cancelAction)
            }
        }
    }

    private func keys(file: URL, backup: VaultFile) -> some View {
        VStack(alignment: .leading, spacing: Spacing.lg) {
            header("key", "Backup de outro cofre")
            Text("\"\(file.lastPathComponent)\" é de outro cofre. Digite a senha mestra e a Chave Secreta dele (do Kit de "
                 + "Emergência daquele cofre).")
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            VStack(alignment: .leading, spacing: Spacing.sm) {
                FieldLabel(text: "Senha mestra")
                PasswordField(title: "Senha mestra", text: $password)
                FieldLabel(text: "Chave Secreta")
                TextField("F1-XXXXXXX-XXXXXXX-XXXXXXX-XXXXXXX", text: $secretKeyText)
                    .textFieldStyle(.roundedBorder)
                    .font(.body.monospaced())
                if let error { InlineError(message: error) }
            }
            buttons {
                Button("Voltar") { reset() }
                    .keyboardShortcut(.cancelAction)
                Button {
                    review(file: file, backup: backup, password: password, secretKeyText: secretKeyText)
                } label: {
                    HStack(spacing: Spacing.sm) {
                        if isWorking { ProgressView().controlSize(.small) }
                        Text("Abrir backup")
                    }
                }
                .keyboardShortcut(.defaultAction)
                .buttonStyle(.borderedProminent)
                .tint(Color.fpAccent)
                .disabled(isWorking || password.isEmpty || secretKeyText.isEmpty)
            }
        }
    }

    private func review(file: URL, plan: BackupRestorePlan, backupVaultID: UUID) -> some View {
        VStack(alignment: .leading, spacing: Spacing.lg) {
            header("doc.text.magnifyingglass", plan.missing.isEmpty ? "Nada a restaurar" : "Itens para restaurar")
            Text(file.lastPathComponent).foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle)
            if plan.missing.isEmpty {
                Text("Todos os itens desse backup ainda estão no cofre.")
            } else {
                List(plan.missing) { item in
                    HStack(spacing: Spacing.md) {
                        ItemIcon(kind: item.kind, size: 24)
                        Text(item.title.isEmpty ? "Sem título" : item.title)
                    }
                }
                .listStyle(.bordered)
                .frame(height: min(CGFloat(plan.missing.count) * 34 + 8, 240))
            }
            VStack(alignment: .leading, spacing: Spacing.sm) {
                if plan.stillInVault > 0 {
                    infoRow("checkmark.circle", "\(plan.stillInVault) \(plan.stillInVault == 1 ? "item ainda está" : "itens ainda estão") no cofre e \(plan.stillInVault == 1 ? "fica" : "ficam") como \(plan.stillInVault == 1 ? "está" : "estão").")
                }
                if plan.inTrash > 0 {
                    infoRow("trash", "\(plan.inTrash) \(plan.inTrash == 1 ? "item está" : "itens estão") em Itens apagados: restaure por lá.")
                }
            }
            if let error { InlineError(message: error) }
            buttons {
                Button("Voltar") { reset() }
                    .keyboardShortcut(.cancelAction)
                if !plan.missing.isEmpty {
                    Button("Restaurar \(plan.missing.count) \(plan.missing.count == 1 ? "item" : "itens")") {
                        restore(plan.missing, backupVaultID: backupVaultID)
                    }
                        .keyboardShortcut(.defaultAction)
                        .buttonStyle(.borderedProminent)
                        .tint(Color.fpAccent)
                }
            }
        }
    }

    private func restored(count: Int) -> some View {
        VStack(alignment: .leading, spacing: Spacing.lg) {
            header("checkmark.circle.fill", "\(count) \(count == 1 ? "item restaurado" : "itens restaurados")", color: Color.fpSuccess)
            Text("Os itens voltaram para o cofre e sobem para o iCloud com a sincronização.").foregroundStyle(.secondary)
            buttons {
                Button("Fechar") { dismissWindow(id: Self.windowID) }
                    .keyboardShortcut(.defaultAction)
                    .buttonStyle(.borderedProminent)
                    .tint(Color.fpAccent)
            }
        }
    }

    // MARK: - Actions

    /// Brings the attachments that are only in iCloud, then saves; if some do not come, asks first.
    private func export() {
        error = nil
        message = nil
        preparing = (0, 0)
        Task {
            let failed = await session.downloadMissingAttachments { done, total in preparing = (done, total) }
            if failed.isEmpty || !session.isUnlocked {
                await makeArchive(leavingOut: 0)
            } else {
                preparing = nil
                missingFiles = failed
            }
        }
    }

    private func makeArchive(leavingOut count: Int) async {
        preparing = (0, 0)
        defer { preparing = nil }
        do {
            let vault = try session.backupData()
            let files = session.attachmentFilesForBackup()
            let data = try await Task.detached(priority: .userInitiated) {
                try BackupArchive.make(vault: vault, attachments: files)
            }.value
            leftOut = count
            exportDocument = VaultBackupDocument(data: data)
        } catch {
            self.error = error.localizedDescription
        }
    }

    private static func filesText(_ count: Int) -> String { count == 1 ? "1 anexo" : "\(count) anexos" }

    private func open(_ url: URL) {
        error = nil
        message = nil
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        cleanUpArchive()
        guard let opened = try? BackupArchive.open(url) else {
            error = "Esse arquivo não é um backup do Freedom Password."
            return
        }
        let backup = opened.vault
        attachmentsFolder = opened.attachments
        archiveCleanUp = opened.cleanUp
        if backup.header.vaultID == session.vaultID {
            review(file: url, backup: backup, password: nil, secretKeyText: nil)
        } else {
            step = .needsKeys(file: url, backup: backup)
        }
    }

    private func review(file: URL, backup: VaultFile, password: String?, secretKeyText: String?) {
        isWorking = true
        error = nil
        Task {
            do {
                let items = try await session.items(inBackup: backup, password: password, secretKeyText: secretKeyText)
                self.password = ""
                self.secretKeyText = ""
                step = .review(file: file, plan: BackupRestorePlan(backup: items, current: session.allItems),
                               backupVaultID: backup.header.vaultID)
            } catch FreedomCoreError.invalidSecretKey {
                error = "Chave Secreta inválida. Confira cada caractere no Kit de Emergência."
            } catch {
                self.error = error.localizedDescription
            }
            isWorking = false
        }
    }

    private func restore(_ items: [VaultItem], backupVaultID: UUID) {
        do {
            try session.addRestored(items, attachmentsFolder: attachmentsFolder, backupVaultID: backupVaultID)
            step = .restored(count: items.count)
        } catch {
            self.error = "Não foi possível gravar no cofre: \(error.localizedDescription)"
        }
    }

    private func cleanUpArchive() {
        archiveCleanUp?()
        archiveCleanUp = nil
        attachmentsFolder = nil
    }

    private func reset() {
        cleanUpArchive()
        step = .start
        password = ""
        secretKeyText = ""
        error = nil
    }

    // MARK: - Pieces

    private func header(_ symbol: String, _ title: String, color: Color = Color.fpAccentText) -> some View {
        HStack(spacing: Spacing.md) {
            Image(systemName: symbol).font(.title).foregroundStyle(color).accessibilityHidden(true)
            Text(title).font(.title2.bold())
        }
    }

    private func card(symbol: String, title: String, text: String,
                      @ViewBuilder actions: () -> some View) -> some View {
        VStack(alignment: .leading, spacing: Spacing.sm) {
            Label(title, systemImage: symbol).font(.headline)
            Text(text).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            HStack {
                Spacer()
                actions()
            }
        }
        .padding(Spacing.md)
        .background(.quaternary.opacity(0.5), in: RoundedRectangle(cornerRadius: 10))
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

/// The encrypted vault bytes, for the save panel.
struct VaultBackupDocument: FileDocument {
    static var readableContentTypes: [UTType] { [BackupView.fileType, BackupArchive.type] }
    let data: Data

    init(data: Data) {
        self.data = data
    }

    init(configuration: ReadConfiguration) throws {
        data = configuration.file.regularFileContents ?? Data()
    }

    func fileWrapper(configuration: WriteConfiguration) throws -> FileWrapper {
        FileWrapper(regularFileWithContents: data)
    }
}
