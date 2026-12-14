import FreedomCore
import SwiftUI

/// Mac AutoFill window: keyboard first. Search is focused, ↑↓ choose, Return fills, Esc cancels.
struct AutoFillMacView: View {
    @Environment(AutoFillModel.self) private var model
    @Environment(VaultSession.self) private var session

    var body: some View {
        VStack(spacing: 0) {
            header
            Divider()
            Group {
                switch session.phase {
                case .loading:
                    ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity)
                case .needsSetup:
                    AutoFillMessage(symbol: "lock.shield", title: "Ainda não há um cofre neste Mac",
                                    detail: "Abra o app Freedom Password para criar o cofre ou trazê-lo do iCloud.")
                case .locked where session.secretKeyMissing:
                    AutoFillMessage(symbol: "key", title: "Abra o Freedom Password uma vez",
                                    detail: "Desbloqueie o cofre no app para ativar o preenchimento automático neste Mac.")
                case .locked:
                    MacUnlockPane()
                case .unlocked:
                    if let request = model.passkeyRequest {
                        switch request.kind {
                        case .registration: MacPasskeySavePane()
                        case .assertion: MacPasskeySignInPane()
                        }
                    } else {
                        MacPickerPane()
                    }
                case .failed(let message):
                    AutoFillMessage(symbol: "exclamationmark.triangle", title: "Não foi possível abrir o cofre",
                                    detail: message)
                }
            }
        }
        .frame(width: 460, height: 520)
        .background(.background)
    }

    private var header: some View {
        HStack(spacing: Spacing.sm) {
            AppIconView(size: 28)
            VStack(alignment: .leading, spacing: 1) {
                Text("Freedom Password").font(.headline)
                if let site = model.siteName {
                    Text(site).font(.subheadline).foregroundStyle(.secondary)
                }
            }
            Spacer()
            if !session.isUnlocked {
                Button("Cancelar") { model.cancel() }
                    .keyboardShortcut(.cancelAction)
            }
        }
        .padding(.horizontal, Spacing.lg)
        .padding(.vertical, Spacing.md)
    }
}

private struct AutoFillMessage: View {
    let symbol: String
    let title: String
    let detail: String

    var body: some View {
        ContentUnavailableView(title, systemImage: symbol, description: Text(detail))
            .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

private struct MacPickerPane: View {
    @Environment(AutoFillModel.self) private var model
    @State private var search = ""
    @State private var selection: UUID?
    @FocusState private var searchFocused: Bool

    var body: some View {
        let suggestions = search.isEmpty ? model.suggestions : []
        let others = model.others(search: search)
        let ordered = suggestions + others
        VStack(spacing: 0) {
            TextField("Buscar por nome, usuário ou site", text: $search)
                .textFieldStyle(.roundedBorder)
                .focused($searchFocused)
                .onKeyPress(.downArrow) { move(1, in: ordered); return .handled }
                .onKeyPress(.upArrow) { move(-1, in: ordered); return .handled }
                .padding(Spacing.md)
            if ordered.isEmpty {
                AutoFillMessage(
                    symbol: "magnifyingglass",
                    title: search.isEmpty ? "Nenhum login salvo" : "Nenhum login encontrado",
                    detail: search.isEmpty ? "Salve logins no app Freedom Password para preenchê-los aqui."
                                           : "Tente o nome do site, do serviço ou o usuário.")
            } else {
                ScrollViewReader { proxy in
                    List(selection: $selection) {
                        if !suggestions.isEmpty {
                            Section(model.siteName.map { "Para \($0)" } ?? "Sugestões") {
                                ForEach(suggestions) { MacItemRow(item: $0) }
                            }
                        }
                        Section(model.mode == .oneTimeCodes ? "Logins com código 2FA" : "Todos os logins") {
                            ForEach(others) { MacItemRow(item: $0) }
                        }
                    }
                    .listStyle(.inset)
                    .contextMenu(forSelectionType: UUID.self) { _ in } primaryAction: { ids in
                        if let id = ids.first, let item = ordered.first(where: { $0.id == id }) { model.fill(item) }
                    }
                    .onChange(of: selection) { _, id in if let id { proxy.scrollTo(id) } }
                }
            }
            Divider()
            HStack {
                Text(model.mode == .oneTimeCodes ? "Preenche o código de 2FA." : "Preenche usuário e senha.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Spacer()
                Button("Cancelar") { model.cancel() }
                    .keyboardShortcut(.cancelAction)
                Button("Preencher") {
                    if let item = ordered.first(where: { $0.id == selection }) { model.fill(item) }
                }
                .keyboardShortcut(.defaultAction)
                .buttonStyle(.borderedProminent)
                .tint(Color.fpAccent)
                .disabled(selection == nil)
            }
            .padding(Spacing.md)
        }
        .onAppear {
            searchFocused = true
            selection = (suggestions.first ?? others.first)?.id
        }
        .onChange(of: search) {
            let list = model.others(search: search)
            selection = (search.isEmpty ? (model.suggestions.first ?? list.first) : list.first)?.id
        }
    }

    private func move(_ step: Int, in list: [VaultItem]) {
        guard !list.isEmpty else { return }
        let current = list.firstIndex { $0.id == selection } ?? (step > 0 ? -1 : list.count)
        selection = list[min(max(current + step, 0), list.count - 1)].id
    }
}

private struct MacItemRow: View {
    @Environment(AutoFillModel.self) private var model
    let item: VaultItem

    var body: some View {
        HStack(spacing: Spacing.md) {
            ItemIcon(kind: item.kind, size: 28)
            VStack(alignment: .leading, spacing: 1) {
                Text(item.title.isEmpty ? "Sem título" : item.title)
                let subtitle = ItemFormatting.subtitle(of: item)
                if !subtitle.isEmpty { Text(subtitle).font(.subheadline).foregroundStyle(.secondary) }
            }
            Spacer()
        }
        .padding(.vertical, 3)
        .tag(item.id)
        .id(item.id)
        .accessibilityHint(model.mode == .oneTimeCodes ? "Preenche o código" : "Preenche usuário e senha")
    }
}

private struct MacUnlockPane: View {
    @Environment(VaultSession.self) private var session
    @State private var password = ""
    @State private var error: String?
    @State private var isWorking = false
    @FocusState private var focused: Bool

    private var biometricsReady: Bool { session.touchIDEnabled && session.touchIDAvailable }

    var body: some View {
        VStack(spacing: Spacing.lg) {
            Spacer()
            AppIconView(size: 64)
            Text("O cofre está bloqueado").font(.title3).foregroundStyle(.secondary)
            if biometricsReady {
                Button(action: unlockWithBiometrics) {
                    Label("Desbloquear com Touch ID", systemImage: "touchid").frame(maxWidth: .infinity)
                }
                .controlSize(.large)
                .buttonStyle(.borderedProminent)
                .tint(Color.fpAccent)
                .disabled(isWorking)
            }
            VStack(alignment: .leading, spacing: Spacing.sm) {
                FieldLabel(text: "Senha mestra")
                PasswordField(title: "Senha mestra", text: $password)
                    .focused($focused)
                    .onSubmit(unlock)
                if let error { InlineError(message: error) }
            }
            Button(action: unlock) {
                HStack(spacing: Spacing.sm) {
                    if isWorking { ProgressView().controlSize(.small) }
                    Text("Desbloquear")
                }
                .frame(maxWidth: .infinity)
            }
            .controlSize(.large)
            .buttonStyle(.borderedProminent)
            .tint(biometricsReady ? Color.secondary : Color.fpAccent)
            .keyboardShortcut(.defaultAction)
            .disabled(isWorking || password.isEmpty)
            Spacer()
        }
        .padding(.horizontal, 64)
        .onAppear { focused = true }
    }

    private func unlock() {
        guard !password.isEmpty, !isWorking else { return }
        isWorking = true
        error = nil
        Task {
            do {
                try await session.unlock(password: password)
            } catch {
                self.error = error.localizedDescription
                password = ""
            }
            isWorking = false
        }
    }

    private func unlockWithBiometrics() {
        isWorking = true
        error = nil
        Task {
            do { try await session.unlockWithTouchID() } catch BiometricError.cancelled {} catch {
                self.error = error.localizedDescription
            }
            isWorking = false
        }
    }
}

private struct MacPasskeySignInPane: View {
    @Environment(AutoFillModel.self) private var model
    @State private var selection: Data?

    var body: some View {
        let choices = model.passkeyChoices
        VStack(spacing: 0) {
            Text("Passkeys para \(model.passkeyRequest?.relyingPartyID ?? "")")
                .font(.headline)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(Spacing.md)
            if choices.isEmpty {
                AutoFillMessage(symbol: "person.badge.key", title: "Nenhuma passkey para este site",
                                detail: "Este cofre não tem passkey para este site.")
            } else {
                List(selection: $selection) {
                    ForEach(choices, id: \.passkey.credentialID) { choice in
                        HStack(spacing: Spacing.md) {
                            PasskeyBadge()
                            VStack(alignment: .leading, spacing: 1) {
                                Text(choice.item.title)
                                Text(choice.passkey.userName).font(.subheadline).foregroundStyle(.secondary)
                            }
                            Spacer()
                        }
                        .padding(.vertical, 3)
                        .tag(choice.passkey.credentialID)
                    }
                }
                .listStyle(.inset)
                .contextMenu(forSelectionType: Data.self) { _ in } primaryAction: { ids in signIn(ids.first, choices) }
            }
            if let error = model.passkeyError { InlineError(message: error).padding(.horizontal, Spacing.md) }
            Divider()
            HStack {
                Text("O site recebe só a assinatura, nunca a chave.").font(.caption).foregroundStyle(.secondary)
                Spacer()
                Button("Cancelar") { model.cancel() }.keyboardShortcut(.cancelAction)
                Button("Entrar") { signIn(selection, choices) }
                    .keyboardShortcut(.defaultAction)
                    .buttonStyle(.borderedProminent)
                    .tint(Color.fpAccent)
                    .disabled(selection == nil)
            }
            .padding(Spacing.md)
        }
        .onAppear { selection = choices.first?.passkey.credentialID }
    }

    private func signIn(_ id: Data?, _ choices: [(item: VaultItem, passkey: PasskeyCredential)]) {
        guard let choice = choices.first(where: { $0.passkey.credentialID == id }) else { return }
        model.signIn(with: choice.passkey)
    }
}

private struct MacPasskeySavePane: View {
    @Environment(AutoFillModel.self) private var model
    @State private var target: UUID?
    @State private var chosen = false

    var body: some View {
        let targets = model.registrationTargets
        let userName: String = if case .registration(let name, _) = model.passkeyRequest?.kind { name } else { "" }
        VStack(alignment: .leading, spacing: Spacing.lg) {
            HStack(spacing: Spacing.md) {
                PasskeyBadge(size: 44)
                VStack(alignment: .leading, spacing: 2) {
                    Text("Salvar passkey para \(model.passkeyRequest?.relyingPartyID ?? "")").font(.headline)
                    Text("Conta: \(userName)").foregroundStyle(.secondary)
                }
            }
            Picker("Guardar em", selection: $target) {
                ForEach(targets) { item in
                    Text("\(item.title) · \(ItemFormatting.subtitle(of: item)) (login existente)").tag(Optional(item.id))
                }
                Text("Novo item, só com a passkey").tag(UUID?.none)
            }
            .pickerStyle(.radioGroup)
            Text("A passkey fica no cofre, criptografada como as senhas, e sincroniza pelo iCloud. O site recebe só a chave pública.")
                .font(.callout)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            if let error = model.passkeyError { InlineError(message: error) }
            Spacer()
            HStack {
                Spacer()
                Button("Cancelar") { model.cancel() }.keyboardShortcut(.cancelAction)
                Button("Salvar passkey") { model.register(into: targets.first { $0.id == target }) }
                    .keyboardShortcut(.defaultAction)
                    .buttonStyle(.borderedProminent)
                    .tint(Color.fpAccent)
            }
            .controlSize(.large)
        }
        .padding(Spacing.xl)
        .onAppear {
            if !chosen { target = targets.first?.id; chosen = true }
        }
    }
}
