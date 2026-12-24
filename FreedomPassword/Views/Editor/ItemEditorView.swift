import FreedomCore
import SwiftUI
import UniformTypeIdentifiers

/// Sheet for a new or existing item (docs/DESIGN.md §7.4).
struct ItemEditorView: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(VaultSession.self) private var session

    private let original: VaultItem?
    private let onSave: (VaultItem) throws -> Void
    @State private var draft: ItemDraft
    @State private var titleTouched = false
    @State private var saveError: String?
    @FocusState private var titleFocused: Bool

    init(request: EditorRequest, onSave: @escaping (VaultItem) throws -> Void) {
        switch request {
        case .new(let kind):
            original = nil
            _draft = State(initialValue: ItemDraft(kind: kind))
        case .edit(let item):
            original = item
            _draft = State(initialValue: ItemDraft(item: item))
        }
        self.onSave = onSave
    }

    @State private var showGenerator = false
    @State private var qrError: String?
    @State private var isDroppingImage = false

    private var canSave: Bool { !draft.trimmedTitle.isEmpty && draft.oneTimePasswordProblem == nil }

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: Spacing.md) {
                ItemIcon(kind: draft.kind, size: 32)
                Text(original == nil ? draft.kind.newItemTitle : "Editar \(draft.kind.singularName.lowercased())")
                    .font(.title3.weight(.semibold))
                Spacer()
            }
            .padding(.horizontal, Spacing.xl)
            .padding(.top, Spacing.xl)

            Form {
                Section {
                    VStack(alignment: .leading, spacing: Spacing.xs) {
                        TextField("Título", text: $draft.title, prompt: Text(titlePrompt))
                            .focused($titleFocused)
                        if titleTouched && draft.trimmedTitle.isEmpty {
                            InlineError(message: "Dê um título ao item para salvar.")
                        }
                    }
                    if !session.groups.isEmpty {
                        GroupPicker(selection: $draft.groupID)
                    }
                }
                switch draft.kind {
                case .login: loginFields
                case .secureNote: noteFields
                case .mediaAlbum: notesSection("Notas", minHeight: 80)
                case .card: cardFields
                case .document:
                    DocumentFields(draft: $draft)
                    notesSection("Notas")
                case .vaultGroup, .browser, .menuLock: EmptyView()
                }
                Section {
                    Toggle("Item sensível", isOn: $draft.requiresConfirmation)
                } footer: {
                    Text("Pede Touch ID ou a senha do Mac antes de mostrar, copiar ou editar os segredos deste item. "
                         + "Use para bancos, documentos e o que for mais importante.")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                }
                if let saveError {
                    Section { InlineError(message: saveError) }
                }
            }
            .formStyle(.grouped)

            Divider()
            HStack {
                Spacer()
                Button("Cancelar", role: .cancel) { dismiss() }
                    .keyboardShortcut(.cancelAction)
                Button("Salvar", action: save)
                    .keyboardShortcut(.defaultAction)
                    .buttonStyle(.borderedProminent)
                    .disabled(!canSave)
                // ⌘S as well as Return.
                Button("Salvar", action: save)
                    .keyboardShortcut("s")
                    .hidden()
                    .frame(width: 0)
                    .accessibilityHidden(true)
            }
            .padding(Spacing.lg)
        }
        .frame(width: 520)
        .frame(minHeight: draft.kind == .secureNote || draft.kind == .mediaAlbum ? 420 : 520)
        .onAppear {
            titleFocused = original == nil
            if original == nil, draft.groupID == nil { draft.groupID = session.groupForNewItems }
        }
        .onChange(of: titleFocused) { old, _ in if old { titleTouched = true } }
    }

    private var titlePrompt: String {
        switch draft.kind {
        case .login: "Ex.: Banco, E-mail, Loja"
        case .secureNote: "Ex.: Wi-Fi de casa"
        case .card: "Ex.: Cartão de crédito"
        case .vaultGroup: "Ex.: Trabalho"
        case .browser, .menuLock: ""
        case .mediaAlbum: "Ex.: Documentos do carro"
        case .document: "Ex.: CNH, Passaporte"
        }
    }

    // MARK: - Kinds

    @ViewBuilder
    private var loginFields: some View {
        Section {
            TextField("Usuário", text: $draft.username, prompt: Text("e-mail ou nome de usuário"))
                .textContentType(.username)
                .autocorrectionDisabled()
            LabeledContent("Senha") {
                HStack(spacing: Spacing.sm) {
                    PasswordField(title: "Senha", text: $draft.password)
                        .frame(minWidth: 220)
                    Button {
                        showGenerator = true
                    } label: {
                        Label("Gerar", systemImage: "wand.and.stars")
                    }
                    .help("Abrir o gerador de senhas")
                    .popover(isPresented: $showGenerator, arrowEdge: .bottom) {
                        PasswordGeneratorView(mode: .use { draft.password = $0 })
                    }
                }
            }
        }
        Section("Sites") {
            ForEach(draft.urls.indices, id: \.self) { index in
                HStack {
                    TextField("Site \(index + 1)", text: $draft.urls[index], prompt: Text("exemplo.com"))
                        .labelsHidden()
                        .autocorrectionDisabled()
                    Button {
                        draft.urls.remove(at: index)
                        if draft.urls.isEmpty { draft.urls = [""] }
                    } label: {
                        Image(systemName: "minus.circle")
                    }
                    .buttonStyle(.borderless)
                    .help("Remover site")
                    .accessibilityLabel("Remover site \(index + 1)")
                }
            }
            Button {
                draft.urls.append("")
            } label: {
                Label("Adicionar site", systemImage: "plus")
            }
            .buttonStyle(.borderless)
        }
        oneTimePasswordSection
        notesSection("Notas")
    }

    private var oneTimePasswordSection: some View {
        Section {
            VStack(alignment: .leading, spacing: Spacing.xs) {
                TextField("Chave 2FA", text: $draft.oneTimePassword, prompt: Text("Chave ou link otpauth://"))
                    .labelsHidden()
                    .font(.body.monospaced())
                    .autocorrectionDisabled()
                    .onChange(of: draft.oneTimePassword) { _, _ in qrError = nil }
                if let problem = draft.oneTimePasswordProblem {
                    InlineError(message: problem)
                } else if let qrError {
                    InlineError(message: qrError)
                }
            }
            Button {
                chooseQRImage()
            } label: {
                Label("Ler QR code de imagem…", systemImage: "qrcode.viewfinder")
            }
            .buttonStyle(.borderless)
        } header: {
            Text("Verificação em duas etapas")
        } footer: {
            Text("Cole a chave que o site mostra ao ativar a verificação em duas etapas, ou arraste para cá uma imagem do QR code.")
                .font(.callout)
                .foregroundStyle(.secondary)
        }
        .dropDestination(for: URL.self) { urls, _ in
            guard let url = urls.first else { return false }
            readQR(at: url)
            return true
        } isTargeted: { isDroppingImage = $0 }
        .listRowBackground(isDroppingImage ? Color.fpAccent.opacity(0.12) : nil)
    }

    private func chooseQRImage() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.image]
        panel.allowsMultipleSelection = false
        panel.message = "Escolha uma imagem com o QR code da verificação em duas etapas"
        guard panel.runModal() == .OK, let url = panel.url else { return }
        readQR(at: url)
    }

    private func readQR(at url: URL) {
        do {
            draft.oneTimePassword = try QRCodeReader.oneTimePasswordLink(inImageAt: url)
            qrError = nil
        } catch {
            qrError = error.localizedDescription
        }
    }

    @ViewBuilder
    private var noteFields: some View {
        notesSection("Nota", minHeight: 200)
    }

    @ViewBuilder
    private var cardFields: some View {
        Section {
            TextField("Nome no cartão", text: $draft.cardholderName)
                .autocorrectionDisabled()
            TextField("Número", text: $draft.cardNumber, prompt: Text("0000 0000 0000 0000"))
                .monospacedDigit()
                .onChange(of: draft.cardNumber) { _, value in
                    let digits = ItemFormatting.cardDigits(value)
                    let grouped = ItemFormatting.groupedCardNumber(String(digits.prefix(19)))
                    if grouped != value, !digits.isEmpty { draft.cardNumber = grouped }
                }
            LabeledContent("Validade") {
                HStack {
                    Picker("Mês", selection: $draft.expirationMonth) {
                        Text("Mês").tag(Int?.none)
                        ForEach(1...12, id: \.self) { Text(String(format: "%02d", $0)).tag(Int?.some($0)) }
                    }
                    .labelsHidden()
                    .fixedSize()
                    Picker("Ano", selection: $draft.expirationYear) {
                        Text("Ano").tag(Int?.none)
                        ForEach(yearChoices, id: \.self) { Text(String($0)).tag(Int?.some($0)) }
                    }
                    .labelsHidden()
                    .fixedSize()
                }
            }
            LabeledContent("Código de segurança") {
                PasswordField(title: "Código de segurança", text: $draft.securityCode)
                    .frame(maxWidth: 160)
            }
            LabeledContent("PIN") {
                PasswordField(title: "PIN", text: $draft.pin)
                    .frame(maxWidth: 160)
            }
        }
        notesSection("Notas")
    }

    private var yearChoices: [Int] {
        let current = Calendar.current.component(.year, from: .now)
        var years = Array(current...(current + 15))
        if let existing = draft.expirationYear, !years.contains(existing) { years.insert(existing, at: 0) }
        return years
    }

    private func notesSection(_ title: String, minHeight: CGFloat = 80) -> some View {
        Section(title) {
            TextEditor(text: $draft.notes)
                .font(.body)
                .frame(minHeight: minHeight)
                .scrollContentBackground(.hidden)
                .accessibilityLabel(title)
        }
    }

    private func save() {
        titleTouched = true
        guard canSave else {
            if draft.trimmedTitle.isEmpty { titleFocused = true }
            return
        }
        do {
            try onSave(draft.item(from: original))
            dismiss()
        } catch {
            saveError = "Não foi possível salvar: \(error.localizedDescription)"
        }
    }
}
