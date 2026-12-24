import CoreImage
import FreedomCore
import SwiftUI

/// New or existing item in a sheet (docs/DESIGN.md §12.3).
struct ItemEditorView: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(VaultSession.self) private var session
    private let original: VaultItem?
    private let onSave: (VaultItem) throws -> Void
    @State private var draft: ItemDraft
    @State private var showGenerator = false
    @State private var scanning = false
    @State private var saveError: String?
    @State private var titleTouched = false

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

    private var canSave: Bool { !draft.trimmedTitle.isEmpty && draft.oneTimePasswordProblem == nil }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField("Título", text: $draft.title)
                        .onSubmit { titleTouched = true }
                    if titleTouched && draft.trimmedTitle.isEmpty { InlineError(message: "Dê um título ao item para salvar.") }
                    if !session.groups.isEmpty { GroupPicker(selection: $draft.groupID) }
                }
                switch draft.kind {
                case .login: loginFields
                case .secureNote:
                    Section("Nota") { TextEditor(text: $draft.notes).frame(minHeight: 200) }
                case .card: cardFields
                case .document:
                    DocumentFields(draft: $draft)
                    Section("Notas") { TextEditor(text: $draft.notes).frame(minHeight: 80) }
                case .mediaAlbum:
                    Section("Notas") { TextEditor(text: $draft.notes).frame(minHeight: 80) }
                case .vaultGroup, .browser, .menuLock: EmptyView()
                }
                Section {
                    Toggle("Item sensível", isOn: $draft.requiresConfirmation)
                        .tint(Color.fpAccent)
                } footer: {
                    Text("Pede \(Biometry.name) antes de mostrar, copiar ou editar os segredos deste item.")
                }
                if let saveError { Section { InlineError(message: saveError) } }
            }
            .onAppear {
                if original == nil, draft.groupID == nil { draft.groupID = session.groupForNewItems }
            }
            .navigationTitle(original == nil ? draft.kind.newItemTitle : "Editar")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancelar") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) { Button("Salvar", action: save).disabled(!canSave) }
            }
            .sheet(isPresented: $showGenerator) {
                NavigationStack { GeneratorView(mode: .use { draft.password = $0 }) }
            }
            .sheet(isPresented: $scanning) {
                QRScanSheet(title: "QR code 2FA", hint: "Aponte para o QR code que o site mostra ao ativar a verificação em duas etapas.") { code in
                    draft.oneTimePassword = code
                }
            }
        }
    }

    @ViewBuilder
    private var loginFields: some View {
        Section {
            TextField("Usuário", text: $draft.username)
                .textContentType(.username)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
            PasswordField(title: "Senha", text: $draft.password)
            Button { showGenerator = true } label: { Label("Gerar senha", systemImage: "wand.and.stars") }
        }
        Section("Sites") {
            ForEach(draft.urls.indices, id: \.self) { index in
                TextField("exemplo.com", text: $draft.urls[index])
                    .keyboardType(.URL)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
            }
            .onDelete { offsets in
                draft.urls.remove(atOffsets: offsets)
                if draft.urls.isEmpty { draft.urls = [""] }
            }
            Button { draft.urls.append("") } label: { Label("Adicionar site", systemImage: "plus") }
        }
        Section {
            TextField("Chave ou link otpauth://", text: $draft.oneTimePassword)
                .font(.body.monospaced())
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
            if let problem = draft.oneTimePasswordProblem { InlineError(message: problem) }
            Button { scanning = true } label: { Label("Escanear QR code", systemImage: "qrcode.viewfinder") }
        } header: {
            Text("Verificação em duas etapas")
        }
        Section("Notas") { TextEditor(text: $draft.notes).frame(minHeight: 80) }
    }

    @ViewBuilder
    private var cardFields: some View {
        Section {
            TextField("Nome no cartão", text: $draft.cardholderName).textInputAutocapitalization(.characters)
            TextField("Número", text: $draft.cardNumber).keyboardType(.numberPad).monospacedDigit()
            HStack {
                Picker("Mês", selection: $draft.expirationMonth) {
                    Text("Mês").tag(Int?.none)
                    ForEach(1...12, id: \.self) { Text(String(format: "%02d", $0)).tag(Int?.some($0)) }
                }
                Picker("Ano", selection: $draft.expirationYear) {
                    Text("Ano").tag(Int?.none)
                    ForEach(yearChoices, id: \.self) { Text(String($0)).tag(Int?.some($0)) }
                }
            }
            PasswordField(title: "Código de segurança", text: $draft.securityCode)
            PasswordField(title: "PIN", text: $draft.pin)
        }
        Section("Notas") { TextEditor(text: $draft.notes).frame(minHeight: 80) }
    }

    private var yearChoices: [Int] {
        let current = Calendar.current.component(.year, from: .now)
        var years = Array(current...(current + 15))
        if let existing = draft.expirationYear, !years.contains(existing) { years.insert(existing, at: 0) }
        return years
    }

    private func save() {
        titleTouched = true
        guard canSave else { return }
        do {
            try onSave(draft.item(from: original))
            dismiss()
        } catch {
            saveError = "Não foi possível salvar: \(error.localizedDescription)"
        }
    }
}
