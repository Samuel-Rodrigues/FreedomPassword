import AuthenticationServices
import FreedomCore
import SwiftUI

/// Ajustes (docs/DESIGN.md §12.3): security, iCloud and the vault.
struct SettingsView: View {
    @Environment(AppModel.self) private var model
    @Environment(VaultSession.self) private var session
    @Environment(CloudSync.self) private var cloudSync
    @AppStorage(SettingsKey.lockOnLeaveSeconds) private var lockOnLeave = 0
    @AppStorage(SettingsKey.clipboardClearSeconds) private var clipboardClear = 60
    @AppStorage(SettingsKey.hideFromScreenCapture) private var hideWhenCaptured = true
    @AppStorage(SettingsKey.syncEnabled) private var syncEnabled = true
    @State private var biometricError: String?
    @State private var autoFillEnabled: Bool?
    @State private var sheet: Sheet?

    private enum Sheet: String, Identifiable {
        case kitTest, kit, changePassword
        var id: String { rawValue }
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    if session.touchIDAvailable {
                        Toggle("Desbloquear com \(Biometry.name)", isOn: Binding(
                            get: { session.touchIDEnabled },
                            set: { enabled in
                                biometricError = nil
                                do { try session.setTouchID(enabled: enabled) } catch { biometricError = error.localizedDescription }
                            }))
                            .tint(Color.fpAccent)
                        if let biometricError { InlineError(message: biometricError) }
                    }
                    Picker("Bloquear ao sair do app", selection: $lockOnLeave) {
                        ForEach(SettingsKey.lockOnLeaveChoices, id: \.self) { Text(Self.leaveLabel($0)).tag($0) }
                    }
                    Picker("Limpar senhas copiadas", selection: $clipboardClear) {
                        ForEach(SettingsKey.clipboardChoices, id: \.self) { Text(Self.clipboardLabel($0)).tag($0) }
                    }
                    Toggle("Ocultar ao gravar ou espelhar a tela", isOn: $hideWhenCaptured)
                        .tint(Color.fpAccent)
                } header: {
                    Text("Segurança")
                } footer: {
                    Text("Cobre o app em gravações de tela e no AirPlay. O Espelhamento do iPhone no Mac não avisa o app, "
                         + "então o conteúdo aparece lá: use-o só no seu próprio Mac.")
                }
                // The same line whether it is on or off: what is behind it takes a password.
                Section {
                    NavigationLink("Menus trancados") { MenuLockSettingsView() }
                }
                Section {
                    HStack {
                        Text("Situação")
                        Spacer()
                        Text(autoFillEnabled == true ? "Ativado" : (autoFillEnabled == false ? "Desativado" : "…"))
                            .foregroundStyle(autoFillEnabled == true ? Color.fpSuccess : .secondary)
                    }
                    .accessibilityElement(children: .combine)
                    if autoFillEnabled == false {
                        if #available(iOS 18.0, *) {
                            Button("Abrir os ajustes de preenchimento") {
                                ASSettingsHelper.openCredentialProviderAppSettings { _ in }
                            }
                        }
                    }
                } header: {
                    Text("Preenchimento automático")
                } footer: {
                    Text("Para preencher senhas e códigos no Safari, em apps e no Chrome: Ajustes do iPhone › Geral › "
                         + "Preenchimento Automático e Senhas › ative o Freedom Password. As sugestões acima do teclado "
                         + "mostram só o site e o usuário; a senha só sai do cofre depois do \(Biometry.name) ou da senha mestra.")
                }
                Section {
                    Toggle("Sincronizar com o iCloud", isOn: $syncEnabled)
                        .tint(Color.fpAccent)
                        .disabled(!SyncConfig.isAllowed)
                        .onChange(of: syncEnabled) { _, _ in model.updateSync() }
                    HStack {
                        Text("Situação")
                        Spacer()
                        Image(systemName: cloudSync.status.symbolName).accessibilityHidden(true)
                        Text(cloudSync.status.title)
                    }
                    .foregroundStyle(cloudSync.status.detail == nil ? Color.secondary : Color.fpWarning)
                    .accessibilityElement(children: .combine)
                    if let detail = cloudSync.status.detail { InlineError(message: detail) }
                    if let warning = cloudSync.securityWarning { InlineError(message: warning) }
                    Button("Sincronizar agora") { Task { await cloudSync.syncNow() } }
                        .disabled(!cloudSync.isRunning)
                } header: {
                    Text("iCloud")
                } footer: {
                    Text("Só sobem os itens já criptografados. A Chave Secreta e a senha mestra nunca vão para o iCloud.")
                }
                Section("Cofre") {
                    Button("Testar o Kit de Emergência…") { sheet = .kitTest }
                    Button("Compartilhar um novo Kit de Emergência…") { sheet = .kit }
                    Button("Trocar senha mestra…") { sheet = .changePassword }
                    Button("Bloquear agora", role: .destructive) { session.lock() }
                }
                Section {
                    LabeledContent("Versão", value: Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "")
                } footer: {
                    Text("Freedom Password · código aberto (MIT) em github.com/Samuel-Rodrigues/FreedomPassword")
                }
            }
            .navigationTitle("Ajustes")
            .task { autoFillEnabled = await CredentialIdentities.isEnabled }
            .sheet(item: $sheet) { which in
                NavigationStack {
                    switch which {
                    case .kitTest: KitTestView()
                    case .kit: KitShareView()
                    case .changePassword: ChangePasswordView()
                    }
                }
            }
        }
    }

    static func leaveLabel(_ seconds: Int) -> String {
        switch seconds {
        case 0: "Imediatamente"
        case 60: "Após 1 minuto"
        default: "Após \(seconds / 60) minutos"
        }
    }

    static func clipboardLabel(_ seconds: Int) -> String {
        switch seconds {
        case 0: "Nunca"
        case 120: "Após 2 minutos"
        default: "Após \(seconds) segundos"
        }
    }
}

private struct KitTestView: View {
    @Environment(VaultSession.self) private var session
    @Environment(\.dismiss) private var dismiss
    @State private var key = ""
    @State private var password = ""
    @State private var result: Bool?
    @State private var message: String?
    @State private var isChecking = false

    var body: some View {
        Form {
            if result == true {
                Section {
                    Label("Tudo certo: com a Chave Secreta do Kit e a sua senha mestra, o cofre abre em qualquer aparelho.",
                          systemImage: "checkmark.shield.fill").foregroundStyle(Color.fpSuccess)
                }
            } else {
                Section {
                    TextField("F1-XXXXXXX-XXXXXXX-XXXXXXX-XXXXXXX", text: $key)
                        .font(.body.monospaced()).textInputAutocapitalization(.characters).autocorrectionDisabled()
                } header: { Text("Chave Secreta do Kit") } footer: { Text("Digite olhando o Kit impresso. Nada é alterado.") }
                Section("Senha mestra") {
                    PasswordField(title: "Senha mestra", text: $password)
                    if let message { InlineError(message: message) }
                }
                Section {
                    Button(action: check) {
                        HStack { Spacer(); if isChecking { ProgressView() } else { Text("Testar").bold() }; Spacer() }.frame(minHeight: 44)
                    }
                    .disabled(isChecking || key.isEmpty || password.isEmpty)
                }
            }
        }
        .navigationTitle("Testar o Kit")
        .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Fechar") { dismiss() } } }
        .sensoryFeedback(.success, trigger: result) { _, new in new == true }
    }

    private func check() {
        isChecking = true
        message = nil
        Task {
            do {
                try await session.verifyRecovery(secretKeyText: key, password: password)
                result = true
            } catch FreedomCoreError.invalidSecretKey {
                message = "Essa Chave Secreta não é válida: algum caractere foi digitado diferente do Kit."
            } catch {
                message = "Não abriu: confira a Chave Secreta do Kit e a senha mestra."
            }
            password = ""
            isChecking = false
        }
    }
}

private struct KitShareView: View {
    @Environment(VaultSession.self) private var session
    @Environment(\.dismiss) private var dismiss
    @State private var pdf: Data?
    @State private var error: String?

    var body: some View {
        Form {
            Section {
                if let pdf {
                    ShareLink(item: KitPDF(data: pdf), preview: SharePreview("Kit de Emergência")) {
                        Label("Compartilhar o PDF do Kit", systemImage: "square.and.arrow.up").frame(minHeight: 44)
                    }
                } else if let error {
                    InlineError(message: error)
                } else {
                    ProgressView()
                }
            } footer: {
                Text("A Chave Secreta continua a mesma; este é só um novo PDF para imprimir ou guardar fora do iPhone.")
            }
        }
        .navigationTitle("Kit de Emergência")
        .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Fechar") { dismiss() } } }
        .task {
            do {
                let key = try await session.secretKeyForEmergencyKit()
                pdf = EmergencyKit.pdfData(secretKey: key, createdAt: session.createdAt ?? .now, vaultPath: "iPhone (App Group)")
            } catch {
                self.error = error.localizedDescription
            }
        }
    }
}

private struct ChangePasswordView: View {
    @Environment(VaultSession.self) private var session
    @Environment(\.dismiss) private var dismiss
    @State private var current = ""
    @State private var new = ""
    @State private var confirmation = ""
    @State private var error: String?
    @State private var newProblem: String?
    @State private var isWorking = false

    var body: some View {
        Form {
            Section("Senha mestra atual") {
                PasswordField(title: "Senha mestra atual", text: $current)
                if let error { InlineError(message: error) }
            }
            Section {
                PasswordField(title: "Nova senha mestra", text: $new)
                StrengthMeter(strength: PasswordStrength.evaluate(new))
                PasswordField(title: "Confirme a nova senha", text: $confirmation)
                if let newProblem { InlineError(message: newProblem) }
            } header: { Text("Nova senha mestra") } footer: {
                Text("A Chave Secreta continua a mesma, então o Kit de Emergência continua valendo.")
            }
            Section {
                Button(action: change) {
                    HStack { Spacer(); if isWorking { ProgressView() } else { Text("Trocar senha").bold() }; Spacer() }.frame(minHeight: 44)
                }
                .disabled(isWorking || current.isEmpty || new.isEmpty)
            }
        }
        .navigationTitle("Trocar senha mestra")
        .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Cancelar") { dismiss() } } }
    }

    private func change() {
        error = nil
        newProblem = PasswordStrength.evaluate(new).masterPasswordProblem
        if newProblem == nil, new != confirmation { newProblem = "As senhas não coincidem." }
        guard newProblem == nil else { return }
        isWorking = true
        Task {
            do {
                try await session.changeMasterPassword(current: current, new: new)
                dismiss()
            } catch {
                self.error = error.localizedDescription
            }
            isWorking = false
        }
    }
}
