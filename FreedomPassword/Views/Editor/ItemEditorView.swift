import FreedomCore
import SwiftUI

/// Editable copy of an item's fields; `item(from:)` builds the item to save.
nonisolated struct ItemDraft: Equatable {
    var kind: ItemKind
    var title = ""
    var username = ""
    var password = ""
    var urls: [String] = [""]
    var notes = ""
    var cardholderName = ""
    var cardNumber = ""
    var expirationMonth: Int?
    var expirationYear: Int?
    var securityCode = ""
    var pin = ""

    init(kind: ItemKind) {
        self.kind = kind
    }

    init(item: VaultItem) {
        kind = item.kind
        switch item.content {
        case .login(let login):
            title = login.title
            username = login.username
            password = login.password
            urls = login.urls.isEmpty ? [""] : login.urls
            notes = login.notes
        case .secureNote(let note):
            title = note.title
            notes = note.text
        case .card(let card):
            title = card.title
            cardholderName = card.cardholderName
            cardNumber = ItemFormatting.groupedCardNumber(card.number)
            expirationMonth = card.expirationMonth
            expirationYear = card.expirationYear
            securityCode = card.securityCode
            pin = card.pin
            notes = card.notes
        }
    }

    var trimmedTitle: String { title.trimmingCharacters(in: .whitespacesAndNewlines) }

    var content: ItemContent {
        switch kind {
        case .login:
            let sites = urls.map(ItemFormatting.normalizedURL).filter { !$0.isEmpty }
            return .login(LoginItem(title: trimmedTitle, username: username.trimmingCharacters(in: .whitespacesAndNewlines),
                                    password: password, urls: sites, notes: notes))
        case .secureNote:
            return .secureNote(SecureNote(title: trimmedTitle, text: notes))
        case .card:
            return .card(CardItem(
                title: trimmedTitle, cardholderName: cardholderName.trimmingCharacters(in: .whitespacesAndNewlines),
                number: ItemFormatting.cardDigits(cardNumber), expirationMonth: expirationMonth,
                expirationYear: expirationYear, securityCode: securityCode.trimmingCharacters(in: .whitespaces),
                pin: pin.trimmingCharacters(in: .whitespaces), notes: notes))
        }
    }

    /// Keeps ID, creation date and favorite flag of the original.
    func item(from original: VaultItem?) -> VaultItem {
        guard var item = original else { return VaultItem(content: content) }
        item.content = content
        return item
    }
}

/// Sheet for a new or existing item (docs/DESIGN.md §7.4).
struct ItemEditorView: View {
    @Environment(\.dismiss) private var dismiss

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

    private var canSave: Bool { !draft.trimmedTitle.isEmpty }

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
                        if titleTouched && !canSave {
                            InlineError(message: "Dê um título ao item para salvar.")
                        }
                    }
                }
                switch draft.kind {
                case .login: loginFields
                case .secureNote: noteFields
                case .card: cardFields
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
        .frame(minHeight: draft.kind == .secureNote ? 420 : 520)
        .onAppear { titleFocused = original == nil }
        .onChange(of: titleFocused) { old, _ in if old { titleTouched = true } }
    }

    private var titlePrompt: String {
        switch draft.kind {
        case .login: "Ex.: Banco, E-mail, Loja"
        case .secureNote: "Ex.: Wi-Fi de casa"
        case .card: "Ex.: Cartão de crédito"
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
                        if let generated = try? PasswordGenerator.random() { draft.password = generated }
                    } label: {
                        Label("Gerar", systemImage: "wand.and.stars")
                    }
                    .help("Gerar uma senha aleatória de \(PasswordGenerator.defaultLength) caracteres")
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
        notesSection("Notas")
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
            titleFocused = true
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
