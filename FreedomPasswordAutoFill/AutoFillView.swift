import FreedomCore
import SwiftUI

/// "Para banco.com" suggestions first, then every other login with search (docs/DESIGN.md §12.3).
struct AutoFillView: View {
    @Environment(AutoFillModel.self) private var model
    @Environment(VaultSession.self) private var session

    var body: some View {
        NavigationStack {
            Group {
                switch session.phase {
                case .loading:
                    ProgressView()
                case .needsSetup:
                    ContentUnavailableView("O cofre ainda não está neste iPhone", systemImage: "lock.shield",
                                           description: Text("Abra o app Freedom Password para criar o cofre ou trazê-lo do iCloud."))
                case .locked where session.secretKeyMissing:
                    ContentUnavailableView("Abra o Freedom Password uma vez", systemImage: "key",
                                           description: Text("Desbloqueie o cofre no app para ativar o preenchimento automático."))
                case .locked:
                    AutoFillUnlockView()
                case .unlocked:
                    AutoFillListView()
                case .failed(let message):
                    ContentUnavailableView("Não foi possível abrir o cofre", systemImage: "exclamationmark.triangle",
                                           description: Text(message))
                }
            }
            .navigationTitle("Freedom Password")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancelar") { model.cancel() } }
            }
        }
    }
}

private struct AutoFillListView: View {
    @Environment(AutoFillModel.self) private var model
    @State private var search = ""

    var body: some View {
        let suggestions = model.suggestions
        let others = model.others(search: search)
        List {
            if search.isEmpty {
                Section {
                    if suggestions.isEmpty {
                        Text(model.mode == .oneTimeCodes ? "Nenhum login com código 2FA para este site."
                                                         : "Nenhum login salvo para este site.")
                            .foregroundStyle(.secondary)
                    }
                    ForEach(suggestions) { item in row(item) }
                } header: {
                    Text(model.siteName.map { "Para \($0)" } ?? "Sugestões")
                }
            }
            Section(model.mode == .oneTimeCodes ? "Logins com código 2FA" : "Todos os logins") {
                ForEach(others) { item in row(item) }
            }
        }
        .listStyle(.insetGrouped)
        .searchable(text: $search, prompt: "Buscar")
    }

    private func row(_ item: VaultItem) -> some View {
        Button { model.fill(item) } label: {
            HStack(spacing: Spacing.md) {
                ItemIcon(kind: item.kind, size: 32)
                VStack(alignment: .leading, spacing: 2) {
                    Text(item.title.isEmpty ? "Sem título" : item.title).foregroundStyle(.primary)
                    let subtitle = ItemFormatting.subtitle(of: item)
                    if !subtitle.isEmpty { Text(subtitle).font(.subheadline).foregroundStyle(.secondary) }
                }
                Spacer()
                Image(systemName: model.mode == .oneTimeCodes ? "number" : "key.fill")
                    .foregroundStyle(Color.fpAccentText)
                    .accessibilityHidden(true)
            }
            .frame(minHeight: 52)
            .contentShape(Rectangle())
        }
        .tint(.primary)
        .accessibilityHint(model.mode == .oneTimeCodes ? "Preenche o código" : "Preenche usuário e senha")
    }
}

private struct AutoFillUnlockView: View {
    @Environment(VaultSession.self) private var session
    @State private var password = ""
    @State private var error: String?
    @State private var isWorking = false
    @FocusState private var focused: Bool

    var body: some View {
        VStack(spacing: Spacing.lg) {
            AppIconView(size: 64).padding(.top, Spacing.xl)
            Text("O cofre está bloqueado").foregroundStyle(.secondary)
            if session.touchIDEnabled && session.touchIDAvailable {
                Button(action: unlockWithBiometrics) {
                    Label("Desbloquear com \(Biometry.name)", systemImage: Biometry.symbolName)
                        .frame(maxWidth: .infinity, minHeight: 50)
                }
                .buttonStyle(.borderedProminent)
                .tint(Color.fpAccent)
                .disabled(isWorking)
            }
            VStack(alignment: .leading, spacing: Spacing.sm) {
                FieldLabel(text: "Senha mestra")
                PasswordField(title: "Senha mestra", text: $password, boxed: true)
                    .focused($focused)
                    .onSubmit(unlock)
                if let error { InlineError(message: error) }
            }
            Button(action: unlock) {
                HStack(spacing: Spacing.sm) {
                    if isWorking { ProgressView() }
                    Text("Desbloquear")
                }
                .frame(maxWidth: .infinity, minHeight: 50)
            }
            .buttonStyle(.borderedProminent)
            .tint(Color.fpAccent)
            .disabled(isWorking || password.isEmpty)
            Spacer()
        }
        .padding(.horizontal, Spacing.xl)
        .onAppear { if !(session.touchIDEnabled && session.touchIDAvailable) { focused = true } }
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
