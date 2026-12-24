import AuthenticationServices
import FreedomCore
import SwiftUI

/// Settings window with the "Segurança" and "Cofre" tabs (docs/DESIGN.md §7.5).
struct SettingsView: View {
    var body: some View {
        TabView {
            SecuritySettingsView()
                .tabItem { Label("Segurança", systemImage: "lock") }
            VaultSettingsView()
                .tabItem { Label("Cofre", systemImage: "externaldrive") }
        }
        .frame(width: 480)
    }
}

private struct SecuritySettingsView: View {
    @Environment(VaultSession.self) private var session
    @AppStorage(SettingsKey.autoLockMinutes) private var autoLockMinutes = 15
    @AppStorage(SettingsKey.lockOnScreenLock) private var lockOnScreenLock = true
    @AppStorage(SettingsKey.lockOnSleep) private var lockOnSleep = true
    @AppStorage(SettingsKey.clipboardClearSeconds) private var clipboardClearSeconds = 60
    @AppStorage(SettingsKey.hideFromScreenCapture) private var hideFromScreenCapture = true
    @State private var touchIDError: String?
    @State private var showsMenuLock = false
    @State private var autoFillEnabled: Bool?
    @Environment(AppModel.self) private var model
    @AppStorage(SettingsKey.chromeExtensionEnabled) private var chromeExtensionEnabled = false

    var body: some View {
        Form {
            Section("Bloqueio automático") {
                Picker("Bloquear após inatividade", selection: $autoLockMinutes) {
                    ForEach(SettingsKey.autoLockChoices, id: \.self) { minutes in
                        Text(Self.autoLockLabel(minutes)).tag(minutes)
                    }
                }
                Toggle("Bloquear quando a tela for bloqueada", isOn: $lockOnScreenLock)
                Toggle("Bloquear quando o Mac dormir", isOn: $lockOnSleep)
            }
            // The same line whether it is on or off: what is behind it takes a password.
            Section {
                LabeledContent("Menus trancados") {
                    Button("Configurar…") { showsMenuLock = true }.disabled(!session.isUnlocked)
                }
            }
            Section {
                Toggle("Ocultar as janelas em capturas e compartilhamento de tela", isOn: $hideFromScreenCapture)
            } header: {
                Text("Tela")
            } footer: {
                Text("Capturas de tela, gravações e apps de compartilhamento mostram as janelas do Freedom Password em branco. "
                     + "Alguns apps que capturam a tela inteira podem não respeitar isso.")
                    .font(.callout)
                    .foregroundStyle(.secondary)
            }
            Section {
                LabeledContent("Situação") {
                    Text(autoFillEnabled == true ? "Ativado" : (autoFillEnabled == false ? "Desativado" : "…"))
                        .foregroundStyle(autoFillEnabled == true ? Color.fpSuccess : .secondary)
                }
                if autoFillEnabled == false, #available(macOS 15.0, *) {
                    Button("Abrir os Ajustes de Preenchimento Automático…") {
                        ASSettingsHelper.openCredentialProviderAppSettings { _ in }
                    }
                }
            } header: {
                Text("Preenchimento automático")
            } footer: {
                Text("Para preencher senhas no Safari e em apps: Ajustes do Sistema › Geral › Preenchimento Automático e "
                     + "Senhas › ative o Freedom Password. A senha só sai do cofre depois do Touch ID ou da senha mestra.")
                    .font(.callout)
                    .foregroundStyle(.secondary)
            }
            Section {
                Toggle("Permitir a extensão do Chrome", isOn: Binding(
                    get: { chromeExtensionEnabled },
                    set: { model.setChromeExtension(enabled: $0) }))
            } header: {
                Text("Extensão do Chrome")
            } footer: {
                Text("A extensão (Chrome, Brave, Edge, Arc) pede os logins ao app; nada do cofre fica no navegador e a "
                     + "senha mestra nunca é digitada lá. Só a extensão do Freedom Password consegue falar com o app.")
                    .font(.callout)
                    .foregroundStyle(.secondary)
            }
            Section("Área de transferência") {
                Picker("Limpar senhas copiadas após", selection: $clipboardClearSeconds) {
                    ForEach(SettingsKey.clipboardChoices, id: \.self) { seconds in
                        Text(Self.clipboardLabel(seconds)).tag(seconds)
                    }
                }
            }
            Section {
                Toggle("Desbloquear com Touch ID", isOn: Binding(
                    get: { session.touchIDEnabled },
                    set: { enabled in
                        touchIDError = nil
                        do {
                            try session.setTouchID(enabled: enabled)
                        } catch {
                            touchIDError = error.localizedDescription
                        }
                    }))
                .disabled(!session.touchIDAvailable || (!session.isUnlocked && !session.touchIDEnabled))
                if !session.touchIDAvailable {
                    Text("Este Mac não tem Touch ID disponível.").font(.callout).foregroundStyle(.secondary)
                } else if !session.isUnlocked && !session.touchIDEnabled {
                    Text("Desbloqueie o cofre para ativar o Touch ID.").font(.callout).foregroundStyle(.secondary)
                }
                if let touchIDError {
                    InlineError(message: touchIDError)
                }
            } header: {
                Text("Touch ID")
            } footer: {
                Text("A chave de desbloqueio fica protegida pelo Secure Enclave deste Mac e só é liberada com a sua digital. "
                     + "Se as digitais mudarem, o Touch ID é desativado e a senha mestra volta a ser pedida.")
                    .font(.callout)
                    .foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
        .task { autoFillEnabled = await CredentialIdentities.isEnabled }
        .sheet(isPresented: $showsMenuLock) {
            NavigationStack { MenuLockSettingsView() }.frame(width: 500)
        }
        .fixedSize(horizontal: false, vertical: true)
    }

    static func autoLockLabel(_ minutes: Int) -> String {
        switch minutes {
        case 0: "Nunca"
        case 60: "1 hora"
        case 1: "1 minuto"
        default: "\(minutes) minutos"
        }
    }

    static func clipboardLabel(_ seconds: Int) -> String {
        switch seconds {
        case 0: "Nunca"
        case 120: "2 minutos"
        default: "\(seconds) segundos"
        }
    }
}

private struct VaultSettingsView: View {
    @Environment(VaultSession.self) private var session
    @Environment(AppModel.self) private var model
    @Environment(CloudSync.self) private var cloudSync
    @AppStorage(SettingsKey.backupsToKeep) private var backupsToKeep = VaultStorage.defaultBackupsToKeep
    @AppStorage(SettingsKey.syncEnabled) private var syncEnabled = true
    @State private var showChangePassword = false
    @State private var showEmergencyKit = false
    @State private var showSecretKeyQR = false
    @State private var showKitTest = false

    var body: some View {
        Form {
            Section {
                Toggle("Sincronizar com o iCloud", isOn: $syncEnabled)
                    .onChange(of: syncEnabled) { _, _ in model.updateSync() }
                    .disabled(!SyncConfig.isAllowed)
                LabeledContent("Situação") {
                    Label(cloudSync.status.title, systemImage: cloudSync.status.symbolName)
                        .foregroundStyle(cloudSync.status.detail == nil ? Color.secondary : Color.fpWarning)
                }
                if let detail = cloudSync.status.detail {
                    InlineError(message: detail)
                }
                if let warning = cloudSync.securityWarning {
                    InlineError(message: warning)
                }
                Button("Mostrar Chave Secreta para outro aparelho…") { showSecretKeyQR = true }
                    .disabled(!session.isUnlocked)
            } header: {
                Text("iCloud")
            } footer: {
                Text("Só sobem os itens já criptografados. A Chave Secreta e a senha mestra nunca vão para o iCloud: "
                     + "em outro aparelho, use o Kit de Emergência ou o QR code acima.")
                    .font(.callout)
                    .foregroundStyle(.secondary)
            }
            Section("Arquivo") {
                LabeledContent("Local") {
                    Text(session.storage.location.vaultURL.path)
                        .font(.callout.monospaced())
                        .textSelection(.enabled)
                        .lineLimit(2)
                        .truncationMode(.middle)
                }
                Button("Mostrar no Finder") {
                    NSWorkspace.shared.activateFileViewerSelecting([session.storage.location.vaultURL])
                }
            }
            Section {
                Picker("Backups a guardar", selection: $backupsToKeep) {
                    ForEach(SettingsKey.backupChoices, id: \.self) { Text("\($0)").tag($0) }
                }
                .onChange(of: backupsToKeep) { _, count in
                    try? session.storage.pruneBackups(keeping: count)
                }
                Button("Abrir pasta de backups") {
                    let folder = session.storage.location.backupsDirectory
                    try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
                    NSWorkspace.shared.open(folder)
                }
            } header: {
                Text("Backups")
            } footer: {
                Text("Antes de gravar uma mudança, o cofre anterior é copiado para Backups (no máximo um a cada 10 minutos). "
                     + "Os backups são tão protegidos quanto o cofre.")
                    .font(.callout)
                    .foregroundStyle(.secondary)
            }
            Section {
                Button("Trocar senha mestra…") { showChangePassword = true }
                Button("Gerar novo Kit de Emergência…") { showEmergencyKit = true }
                Button("Testar o Kit de Emergência…") { showKitTest = true }
            } header: {
                Text("Senha mestra e Chave Secreta")
            } footer: {
                if !session.isUnlocked {
                    Text("Desbloqueie o cofre para usar estas opções.").font(.callout).foregroundStyle(.secondary)
                }
            }
            .disabled(!session.isUnlocked)
        }
        .formStyle(.grouped)
        .fixedSize(horizontal: false, vertical: true)
        .sheet(isPresented: $showChangePassword) { ChangePasswordView() }
        .sheet(isPresented: $showEmergencyKit) { EmergencyKitSheet() }
        .sheet(isPresented: $showSecretKeyQR) { SecretKeyQRSheet() }
        .sheet(isPresented: $showKitTest) { KitTestSheet() }
        .onChange(of: session.isUnlocked) { _, unlocked in
            if !unlocked {
                showChangePassword = false
                showEmergencyKit = false
                showSecretKeyQR = false
                showKitTest = false
            }
        }
    }
}

/// Current password, new password (with meter) and confirmation.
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
        VStack(alignment: .leading, spacing: Spacing.md) {
            Text("Trocar senha mestra").font(.title3.weight(.semibold))
            Text("Os itens não são recriptografados: só a chave do cofre é embrulhada de novo. A Chave Secreta continua a mesma, "
                 + "então o Kit de Emergência continua valendo.")
                .font(.callout)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)

            FieldLabel(text: "Senha mestra atual")
            PasswordField(title: "Senha mestra atual", text: $current)
            if let error { InlineError(message: error) }

            FieldLabel(text: "Nova senha mestra").padding(.top, Spacing.sm)
            PasswordField(title: "Nova senha mestra", text: $new)
            StrengthMeter(strength: PasswordStrength.evaluate(new))
            if let newProblem { InlineError(message: newProblem) }

            FieldLabel(text: "Confirme a nova senha mestra")
            PasswordField(title: "Confirme a nova senha mestra", text: $confirmation)
                .onSubmit(change)

            HStack {
                Spacer()
                Button("Cancelar", role: .cancel) { dismiss() }
                    .keyboardShortcut(.cancelAction)
                Button(action: change) {
                    HStack(spacing: Spacing.sm) {
                        if isWorking { ProgressView().controlSize(.small) }
                        Text("Trocar senha")
                    }
                }
                .keyboardShortcut(.defaultAction)
                .buttonStyle(.borderedProminent)
                .disabled(isWorking || current.isEmpty || new.isEmpty)
            }
            .padding(.top, Spacing.sm)
        }
        .padding(Spacing.xl)
        .frame(width: 440)
    }

    private func change() {
        error = nil
        newProblem = PasswordStrength.evaluate(new).masterPasswordProblem
        if newProblem == nil, new != confirmation { newProblem = "As senhas não coincidem." }
        if newProblem == nil, new == current { newProblem = "A nova senha é igual à atual." }
        guard newProblem == nil, !current.isEmpty else { return }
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

/// Preview plus Save/Print for a fresh copy of the Emergency Kit (same Secret Key).
private struct EmergencyKitSheet: View {
    @Environment(VaultSession.self) private var session
    @Environment(\.dismiss) private var dismiss
    @State private var secretKey: SecretKey?
    @State private var error: String?

    var body: some View {
        VStack(alignment: .leading, spacing: Spacing.lg) {
            Text("Kit de Emergência").font(.title3.weight(.semibold))
            Text("A Chave Secreta continua a mesma; este é só um novo PDF para salvar ou imprimir.")
                .font(.callout)
                .foregroundStyle(.secondary)
            if let secretKey {
                HStack(alignment: .top, spacing: Spacing.xl) {
                    EmergencyKitThumbnail(secretKey: secretKey, createdAt: session.createdAt ?? .now,
                                          vaultPath: session.storage.location.vaultURL.path, width: 180)
                    VStack(alignment: .leading, spacing: Spacing.md) {
                        Button {
                            Task { await EmergencyKit.save(pdf(secretKey), in: NSApp.keyWindow) }
                        } label: {
                            Label("Salvar PDF…", systemImage: "arrow.down.doc")
                        }
                        Button {
                            EmergencyKit.print(pdf(secretKey), in: NSApp.keyWindow)
                        } label: {
                            Label("Imprimir…", systemImage: "printer")
                        }
                    }
                }
            } else if let error {
                InlineError(message: error)
            } else {
                ProgressView()
            }
            HStack {
                Spacer()
                Button("Fechar") { dismiss() }
                    .keyboardShortcut(.defaultAction)
            }
        }
        .padding(Spacing.xl)
        .frame(width: 440)
        .task {
            do {
                secretKey = try await session.secretKeyForEmergencyKit()
            } catch {
                self.error = error.localizedDescription
            }
        }
    }

    private func pdf(_ key: SecretKey) -> Data {
        EmergencyKit.pdfData(secretKey: key, createdAt: session.createdAt ?? .now,
                             vaultPath: session.storage.location.vaultURL.path)
    }
}

/// Recovery drill: type the Secret Key from the paper Kit and the master password, as on a new device.
private struct KitTestSheet: View {
    @Environment(VaultSession.self) private var session
    @Environment(\.dismiss) private var dismiss
    @State private var secretKeyText = ""
    @State private var password = ""
    @State private var error: String?
    @State private var keyError: String?
    @State private var succeeded = false
    @State private var isChecking = false

    var body: some View {
        VStack(alignment: .leading, spacing: Spacing.md) {
            Text("Testar o Kit de Emergência").font(.title3.weight(.semibold))
            if succeeded {
                Label("Tudo certo: com a Chave Secreta do Kit e a sua senha mestra, o cofre abre em qualquer aparelho.",
                      systemImage: "checkmark.shield.fill")
                    .foregroundStyle(Color.fpSuccess)
                    .fixedSize(horizontal: false, vertical: true)
                HStack {
                    Spacer()
                    Button("Fechar") { dismiss() }.keyboardShortcut(.defaultAction)
                }
            } else {
                Text("Digite a Chave Secreta **olhando o Kit impresso** (não copie da tela) e a senha mestra. Nada é alterado: "
                     + "é só para ter certeza de que o Kit guardado funciona.")
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                FieldLabel(text: "Chave Secreta do Kit")
                TextField("Chave Secreta", text: $secretKeyText, prompt: Text("F1-XXXXXXX-XXXXXXX-XXXXXXX-XXXXXXX"))
                    .labelsHidden()
                    .textFieldStyle(.roundedBorder)
                    .font(.body.monospaced())
                    .autocorrectionDisabled()
                if let keyError { InlineError(message: keyError) }
                FieldLabel(text: "Senha mestra")
                PasswordField(title: "Senha mestra", text: $password)
                    .onSubmit(check)
                if let error { InlineError(message: error) }
                HStack {
                    Spacer()
                    Button("Cancelar", role: .cancel) { dismiss() }.keyboardShortcut(.cancelAction)
                    Button(action: check) {
                        HStack(spacing: Spacing.sm) {
                            if isChecking { ProgressView().controlSize(.small) }
                            Text("Testar")
                        }
                    }
                    .keyboardShortcut(.defaultAction)
                    .buttonStyle(.borderedProminent)
                    .disabled(isChecking || secretKeyText.isEmpty || password.isEmpty)
                }
            }
        }
        .padding(Spacing.xl)
        .frame(width: 440)
    }

    private func check() {
        guard !isChecking, !secretKeyText.isEmpty, !password.isEmpty else { return }
        isChecking = true
        error = nil
        keyError = nil
        Task {
            do {
                try await session.verifyRecovery(secretKeyText: secretKeyText, password: password)
                succeeded = true
                password = ""
                secretKeyText = ""
            } catch FreedomCoreError.invalidSecretKey {
                keyError = "Essa Chave Secreta não é válida: algum caractere foi digitado diferente do Kit."
            } catch {
                self.error = "Não abriu: confira a Chave Secreta do Kit e a senha mestra. Se a Chave do Kit estiver errada, "
                    + "gere um Kit novo em Ajustes › Cofre."
                password = ""
            }
            isChecking = false
        }
    }
}
