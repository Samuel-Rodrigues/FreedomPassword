import FreedomCore
import SwiftUI

/// Grouped list with the item's fields; secrets of sensitive items ask for Face ID first (docs/DESIGN.md §12.3).
struct ItemDetailView: View {
    @Environment(AppModel.self) private var model
    @Environment(VaultSession.self) private var session
    let itemID: UUID
    @State private var editing: EditorRequest?
    @State private var revealed: Set<String> = []
    @State private var pendingPasskeyDelete: PasskeyCredential?
    @State private var errorMessage: String?

    private var item: VaultItem? { session.item(id: itemID) }

    var body: some View {
        if let item, item.kind == .mediaAlbum {
            MediaAlbumView(albumID: itemID)
        } else if let item {
            List {
                if item.isInTrash {
                    Section {
                        Button {
                            try? session.restore(id: item.id)
                        } label: {
                            Label("Restaurar", systemImage: "arrow.uturn.backward")
                        }
                    } footer: {
                        Text(TrashText.short(item))
                    }
                }
                header(item)
                if item.documentValidity.needsAttention { Section { ValidityBanner(validity: item.documentValidity) } }
                fieldsSection(item)
                notesSection(item)
                AttachmentsSection(item: item)
                if case .login(let login) = item.content, !login.passkeys.isEmpty {
                    passkeysSection(item, login.passkeys)
                }
                if case .login(let login) = item.content, !login.passwordHistory.isEmpty {
                    historySection(item, login.passwordHistory)
                }
                Section {
                } footer: {
                    Text("Modificado em \(item.modifiedAt.formatted(date: .numeric, time: .shortened))\nCriado em \(item.createdAt.formatted(date: .numeric, time: .shortened))")
                }
            }
            .listStyle(.insetGrouped)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                if !item.isInTrash {
                    ToolbarItem(placement: .topBarTrailing) {
                        Button("Editar") { protect(item, "editar") { editing = .edit(item) } }
                    }
                }
            }
            .confirmationDialog("Apagar a passkey de \(pendingPasskeyDelete?.relyingPartyID ?? "")?",
                                isPresented: Binding(get: { pendingPasskeyDelete != nil }, set: { if !$0 { pendingPasskeyDelete = nil } }),
                                titleVisibility: .visible, presenting: pendingPasskeyDelete) { passkey in
                Button("Apagar passkey", role: .destructive) {
                    do { try session.deletePasskey(itemID: item.id, credentialID: passkey.credentialID) }
                    catch { errorMessage = error.localizedDescription }
                }
            } message: { _ in
                Text("Você não vai mais conseguir entrar com ela. Remova a passkey também na sua conta do site.")
            }
            .alert("Não foi possível apagar", isPresented: Binding(get: { errorMessage != nil }, set: { if !$0 { errorMessage = nil } })) {
                Button("OK") {}
            } message: { Text(errorMessage ?? "") }
            .sheet(item: $editing) { request in
                ItemEditorView(request: request) { try session.save($0) }
            }
            .copyToast()
        } else {
            ContentUnavailableView("Item apagado", systemImage: "trash")
        }
    }

    private func protect(_ item: VaultItem, _ reason: String, _ action: @escaping @MainActor () -> Void) {
        model.confirmationGate.perform(for: item, reason: "\(reason) de “\(item.title)”", action)
    }

    private func header(_ item: VaultItem) -> some View {
        Section {
            HStack(spacing: Spacing.md) {
                ItemIcon(kind: item.kind, size: 48)
                VStack(alignment: .leading, spacing: 2) {
                    Text(item.title.isEmpty ? "Sem título" : item.title).font(.title3.weight(.bold))
                    HStack(spacing: Spacing.sm) {
                        Text(subtitle(item)).font(.subheadline).foregroundStyle(.secondary)
                        if item.requiresConfirmation {
                            Label("Sensível", systemImage: "lock.fill").font(.caption).foregroundStyle(Color.fpAccentText)
                        }
                    }
                }
                Spacer()
                Button {
                    try? session.toggleFavorite(id: item.id)
                } label: {
                    Image(systemName: item.isFavorite ? "star.fill" : "star")
                        .foregroundStyle(item.isFavorite ? Color.fpWarning : .secondary)
                        .frame(width: 44, height: 44)
                }
                .buttonStyle(.borderless)
                .accessibilityLabel(item.isFavorite ? "Remover dos favoritos" : "Adicionar aos favoritos")
            }
            if !session.groups.isEmpty && !item.isInTrash {
                groupRow(item)
            }
        }
    }

    /// "Cofre: Trabalho" — a menu that moves the item to another cofre (docs/DESIGN.md §19).
    private func groupRow(_ item: VaultItem) -> some View {
        let current = session.group(of: item)
        let look = current?.vaultGroup.map(ScopePresentation.init) ?? ScopePresentation(.ungrouped, session: session)
        return Menu {
            Section("Mover para") {
                ForEach(session.groups) { group in
                    Button {
                        move(item, to: group.id)
                    } label: {
                        Label(group.title, systemImage: GroupSymbol(stored: group.vaultGroup?.symbol ?? "").systemName)
                    }
                    .disabled(group.id == current?.id)
                }
                Button { move(item, to: nil) } label: { Label("Sem cofre", systemImage: "tray") }
                    .disabled(current == nil)
            }
        } label: {
            HStack(spacing: Spacing.md) {
                GroupBadge(systemName: look.systemName, color: look.color, size: 28)
                Text("Cofre").foregroundStyle(.primary)
                Spacer()
                Text(look.title).foregroundStyle(.secondary)
                Image(systemName: "chevron.up.chevron.down").font(.caption).foregroundStyle(.secondary)
            }
            .frame(minHeight: 44)
        }
        .accessibilityLabel("Cofre: \(look.title). Mover para outro cofre")
    }

    private func move(_ item: VaultItem, to groupID: UUID?) {
        do { try session.moveItems([item.id], toGroup: groupID) } catch { errorMessage = error.localizedDescription }
    }

    private func subtitle(_ item: VaultItem) -> String {
        if case .login(let login) = item.content, let domain = ItemFormatting.domain(of: login.urls.first) { return domain }
        if case .document(let document) = item.content { return document.documentType.title }
        return item.kind.singularName
    }

    @ViewBuilder
    private func fieldsSection(_ item: VaultItem) -> some View {
        Section {
            switch item.content {
            case .login(let login):
                if !login.username.isEmpty { plainRow("usuário", login.username, message: "Usuário copiado") }
                if !login.password.isEmpty { secretRow(item, "senha", login.password, message: "Senha copiada") }
                ForEach(Array(login.urls.enumerated()), id: \.offset) { _, url in
                    plainRow("site", url, message: "Site copiado", link: URL(string: ItemFormatting.normalizedURL(url)))
                }
                if let totp = OneTimeCode.totp(of: item) { totpRow(item, totp) }
            case .card(let card):
                if !card.cardholderName.isEmpty { plainRow("nome no cartão", card.cardholderName, message: "Nome copiado") }
                if !card.number.isEmpty {
                    secretRow(item, "número", ItemFormatting.groupedCardNumber(card.number), message: "Número copiado",
                              copyValue: ItemFormatting.cardDigits(card.number), masked: ItemFormatting.maskedCardNumber(card.number))
                }
                if let expiration = ItemFormatting.expiration(month: card.expirationMonth, year: card.expirationYear) {
                    plainRow("validade", expiration, message: "Validade copiada")
                }
                if !card.securityCode.isEmpty { secretRow(item, "código de segurança", card.securityCode, message: "Código copiado") }
                if !card.pin.isEmpty { secretRow(item, "PIN", card.pin, message: "PIN copiado") }
            case .document(let document):
                if !document.number.isEmpty { secretRow(item, "número", document.number, message: "Número copiado") }
                if !document.holderName.isEmpty { plainRow("nome no documento", document.holderName, message: "Nome copiado") }
                if !document.issuer.isEmpty { plainRow("órgão emissor", document.issuer, message: "Órgão emissor copiado") }
                if let day = document.issuedOn { plainRow("emissão", day.formatted, message: "Data de emissão copiada") }
                if let day = document.expiresOn { plainRow("validade", day.formatted, message: "Validade copiada") }
            case .secureNote, .vaultGroup, .mediaAlbum, .browser, .menuLock:
                EmptyView()
            }
        }
    }

    private func plainRow(_ label: String, _ value: String, message: String, link: URL? = nil) -> some View {
        HStack {
            VStack(alignment: .leading, spacing: 2) {
                Text(label).font(.footnote).foregroundStyle(.secondary)
                Text(value).textSelection(.enabled)
            }
            Spacer()
            if let link, link.scheme?.hasPrefix("http") == true {
                Link(destination: link) { iconLabel("arrow.up.right.square", "Abrir site") }
            }
            Button { model.copy(value, message: message, isSecret: false) } label: { iconLabel("doc.on.doc", "Copiar \(label)") }
                .buttonStyle(.borderless)
        }
        .frame(minHeight: 52)
    }

    private func secretRow(_ item: VaultItem, _ label: String, _ value: String, message: String,
                           copyValue: String? = nil, masked: String? = nil) -> some View {
        let shown = revealed.contains(label)
        return HStack {
            VStack(alignment: .leading, spacing: 2) {
                Text(label).font(.footnote).foregroundStyle(.secondary)
                if shown {
                    SecretText(value: value)
                } else {
                    Text(masked ?? String(repeating: "•", count: 12)).font(.body.monospaced()).foregroundStyle(.secondary)
                }
            }
            Spacer()
            Button {
                if shown { revealed.remove(label) } else { protect(item, "mostrar \(label)") { revealed.insert(label) } }
            } label: { iconLabel(shown ? "eye.slash" : "eye", shown ? "Ocultar \(label)" : "Mostrar \(label)") }
                .buttonStyle(.borderless)
            Button {
                protect(item, "copiar \(label)") { model.copy(copyValue ?? value, message: message, isSecret: true) }
            } label: { iconLabel("doc.on.doc", "Copiar \(label)") }
                .buttonStyle(.borderless)
        }
        .frame(minHeight: 52)
    }

    private func totpRow(_ item: VaultItem, _ totp: TOTP) -> some View {
        let hidden = item.requiresConfirmation && !revealed.contains("2fa")
        return TimelineView(.periodic(from: .now, by: 1)) { context in
            let code = totp.code(at: context.date)
            let remaining = totp.secondsRemaining(at: context.date)
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text("código 2FA").font(.footnote).foregroundStyle(.secondary)
                    Text(hidden ? "••• •••" : OneTimeCode.grouped(code))
                        .font(.title2.monospacedDigit().weight(.semibold))
                        .foregroundStyle(hidden ? Color.secondary : Color.fpAccentText)
                }
                Spacer()
                Text("\(remaining) s").font(.subheadline.monospacedDigit())
                    .foregroundStyle(remaining <= 5 ? Color.fpWarning : .secondary)
                ZStack {
                    Circle().stroke(Color.secondary.opacity(0.25), lineWidth: 3)
                    Circle()
                        .trim(from: 0, to: CGFloat(remaining) / CGFloat(max(totp.period, 1)))
                        .stroke(remaining <= 5 ? Color.fpWarning : Color.fpAccentText,
                                style: StrokeStyle(lineWidth: 3, lineCap: .round))
                        .rotationEffect(.degrees(-90))
                }
                .frame(width: 20, height: 20)
                .accessibilityHidden(true)
                if item.requiresConfirmation {
                    Button {
                        if hidden { protect(item, "mostrar o código 2FA") { revealed.insert("2fa") } } else { revealed.remove("2fa") }
                    } label: { iconLabel(hidden ? "eye" : "eye.slash", hidden ? "Mostrar código" : "Ocultar código") }
                        .buttonStyle(.borderless)
                }
                Button {
                    protect(item, "copiar o código 2FA") {
                        model.copy(totp.code(at: .now), message: "Código copiado", isSecret: true)
                    }
                } label: { iconLabel("doc.on.doc", "Copiar código 2FA") }
                    .buttonStyle(.borderless)
            }
            .frame(minHeight: 56)
            .accessibilityElement(children: .contain)
            .accessibilityValue(hidden ? "oculto" : "\(OneTimeCode.grouped(code)), válido por \(remaining) segundos")
        }
    }

    @ViewBuilder
    private func notesSection(_ item: VaultItem) -> some View {
        let text: String = switch item.content {
        case .login(let login): login.notes
        case .secureNote(let note): note.text
        case .card(let card): card.notes
        case .document(let document): document.notes
        case .vaultGroup, .mediaAlbum, .browser, .menuLock: ""
        }
        if !text.isEmpty {
            Section(item.kind == .secureNote ? "Nota" : "Notas") {
                if item.requiresConfirmation && !revealed.contains("notes") {
                    Button {
                        protect(item, "mostrar a nota") { revealed.insert("notes") }
                    } label: {
                        Label("Conteúdo oculto. Toque para mostrar.", systemImage: "eye").frame(minHeight: 44)
                    }
                } else {
                    Text(text).textSelection(.enabled)
                    Button {
                        protect(item, "copiar a nota") { model.copy(text, message: "Texto copiado", isSecret: item.requiresConfirmation) }
                    } label: { Label("Copiar", systemImage: "doc.on.doc").frame(minHeight: 44) }
                }
            }
        }
    }

    private func passkeysSection(_ item: VaultItem, _ passkeys: [PasskeyCredential]) -> some View {
        Section {
            ForEach(passkeys, id: \.credentialID) { passkey in
                HStack(spacing: Spacing.md) {
                    PasskeyBadge(size: 32)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(passkey.relyingPartyID)
                        Text("\(passkey.userName) · criada em \(passkey.createdAt.formatted(date: .numeric, time: .omitted))")
                            .font(.subheadline).foregroundStyle(.secondary)
                    }
                }
                .frame(minHeight: 52)
                .accessibilityElement(children: .combine)
                if !item.isInTrash {
                    Button("Apagar passkey…", role: .destructive) { pendingPasskeyDelete = passkey }
                        .tint(Color.fpDanger)
                }
            }
        } header: {
            Text(passkeys.count == 1 ? "Passkey" : "Passkeys")
        } footer: {
            Text("Apagar aqui não remove a passkey da sua conta no site. Remova lá também, em Segurança.")
        }
    }

    private func historySection(_ item: VaultItem, _ entries: [PasswordHistoryEntry]) -> some View {
        Section {
            DisclosureGroup("Histórico de senhas (\(entries.count))") {
                ForEach(Array(entries.enumerated()), id: \.offset) { index, entry in
                    secretRow(item, "senha antiga \(index + 1)", entry.password, message: "Senha antiga copiada")
                        .overlay(alignment: .bottomLeading) {
                            Text("Trocada em \(entry.replacedAt.formatted(date: .numeric, time: .shortened))")
                                .font(.caption2).foregroundStyle(.secondary).offset(y: 14)
                        }
                        .padding(.bottom, Spacing.md)
                }
            }
        }
    }

    private func iconLabel(_ symbol: String, _ label: String) -> some View {
        Image(systemName: symbol)
            .frame(width: 44, height: 44)
            .contentShape(Rectangle())
            .accessibilityLabel(label)
    }
}
