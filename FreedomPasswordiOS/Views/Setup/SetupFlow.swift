import FreedomCore
import SwiftUI
import UniformTypeIdentifiers

/// First run on the iPhone (docs/DESIGN.md §12.3): open the vault from iCloud (QR code from the Mac or typed
/// Secret Key) or create a new one.
struct SetupFlow: View {
    private enum Step {
        case looking
        case found(CloudVaultLocator.Found)
        case open(CloudVaultLocator.Found, prefilledKey: String)
        case welcome
        case password
        case secretKey(SecretKey)
        case kit(SecretKey)
    }

    @Environment(AppModel.self) private var model
    @State private var step: Step = .looking
    @State private var scanning = false
    @State private var scanError: String?

    var body: some View {
        NavigationStack {
            Group {
                switch step {
                case .looking:
                    VStack(spacing: Spacing.lg) {
                        AppIconView(size: 80)
                        ProgressView()
                        Text("Procurando o seu cofre no iCloud…").foregroundStyle(.secondary)
                        Button("Pular") { step = .welcome }.frame(minHeight: 44)
                    }
                    .task {
                        let found = await model.findCloudVault()
                        guard case .looking = step else { return }
                        step = found.map { .found($0) } ?? .welcome
                    }
                case .found(let found):
                    foundView(found)
                case .open(let found, let key):
                    OpenCloudVaultView(found: found, initialKey: key)
                case .welcome:
                    welcome
                case .password:
                    CreatePasswordStep { step = .secretKey($0) }
                case .secretKey(let key):
                    SecretKeyStep(secretKey: key) { step = .kit(key) }
                case .kit(let key):
                    KitStep(secretKey: key)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }

    private func foundView(_ found: CloudVaultLocator.Found) -> some View {
        ScrollView {
            VStack(alignment: .leading, spacing: Spacing.xl) {
                Image(systemName: "icloud").font(.system(size: 44)).foregroundStyle(Color.fpAccentText)
                    .accessibilityHidden(true)
                Text("Encontramos o seu cofre").font(.largeTitle.weight(.bold))
                Text("No seu iCloud há um cofre criado em \(found.file.header.createdAt.formatted(date: .long, time: .omitted)), "
                     + "com \(found.file.items.count) \(found.file.items.count == 1 ? "item" : "itens"). Para abri-lo aqui, "
                     + "traga a Chave Secreta do Mac e digite a senha mestra.")
                    .foregroundStyle(.secondary)
                VStack(spacing: 0) {
                    Button { scanning = true } label: {
                        choiceRow("Escanear o QR code do Mac", detail: "Ajustes › Cofre › iCloud no Mac", symbol: "qrcode.viewfinder")
                    }
                    Divider().padding(.leading, 56)
                    Button { step = .open(found, prefilledKey: "") } label: {
                        choiceRow("Digitar a Chave Secreta", detail: "Está no Kit de Emergência", symbol: "key")
                    }
                }
                .buttonStyle(.plain)
                .background(Color(uiColor: .secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 12))
                if let scanError { InlineError(message: scanError) }
                Text("A câmera só é usada para ler o QR code. Nada é gravado e a Chave Secreta nunca vai para o iCloud.")
                    .font(.footnote).foregroundStyle(.secondary)
                Button("Criar um cofre novo") { step = .password }
                    .frame(maxWidth: .infinity, minHeight: 44)
            }
            .padding(Spacing.xl)
        }
        .background(Color(uiColor: .systemGroupedBackground))
        .sheet(isPresented: $scanning) {
            QRScanSheet(title: "Chave Secreta", hint: "Aponte para o QR code em Ajustes › Cofre › iCloud no Mac.") { code in
                if let transfer = try? SecretKeyTransfer(payload: code), transfer.vaultID == found.file.header.vaultID {
                    scanError = nil
                    step = .open(found, prefilledKey: transfer.secretKey.formatted)
                } else {
                    scanError = "Esse QR code não é a Chave Secreta deste cofre."
                }
            }
        }
    }

    private func choiceRow(_ title: String, detail: String, symbol: String) -> some View {
        HStack(spacing: Spacing.md) {
            Image(systemName: symbol).font(.title2).foregroundStyle(Color.fpAccentText).frame(width: 32)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.body.weight(.semibold))
                Text(detail).font(.subheadline).foregroundStyle(.secondary)
            }
            Spacer()
            Image(systemName: "chevron.right").foregroundStyle(.tertiary).accessibilityHidden(true)
        }
        .padding(.horizontal, Spacing.lg)
        .frame(minHeight: 64)
        .contentShape(Rectangle())
    }

    private var welcome: some View {
        VStack(spacing: Spacing.xl) {
            Spacer()
            AppIconView(size: 96)
            Text("Freedom Password").font(.largeTitle.weight(.bold))
            Text("Um cofre de senhas que fica com você: criptografado neste iPhone e no seu próprio iCloud.")
                .multilineTextAlignment(.center).foregroundStyle(.secondary).padding(.horizontal, Spacing.xl)
            Spacer()
            Button { step = .password } label: {
                Text("Criar o meu cofre").frame(maxWidth: .infinity, minHeight: 50)
            }
            .buttonStyle(.borderedProminent)
                .tint(Color.fpAccent)
            Button("Procurar no iCloud de novo") { step = .looking }.frame(minHeight: 44)
        }
        .padding(Spacing.xl)
    }
}

private struct OpenCloudVaultView: View {
    @Environment(AppModel.self) private var model
    @Environment(VaultSession.self) private var session
    let found: CloudVaultLocator.Found
    let initialKey: String
    @State private var secretKeyText = ""
    @State private var password = ""
    @State private var useBiometrics = true
    @State private var keyError: String?
    @State private var error: String?
    @State private var isOpening = false

    var body: some View {
        Form {
            Section {
                TextField("F1-XXXXXXX-XXXXXXX-XXXXXXX-XXXXXXX", text: $secretKeyText)
                    .font(.body.monospaced())
                    .textInputAutocapitalization(.characters)
                    .autocorrectionDisabled()
                if let keyError { InlineError(message: keyError) }
            } header: {
                Text("Chave Secreta")
            } footer: {
                Text(initialKey.isEmpty ? "Está no Kit de Emergência." : "Lida do QR code do Mac.")
            }
            Section("Senha mestra") {
                PasswordField(title: "Senha mestra", text: $password).onSubmit(open)
                if let error { InlineError(message: error) }
            }
            if session.touchIDAvailable {
                Section {
                    Toggle("Desbloquear com \(Biometry.name)", isOn: $useBiometrics)
                        .tint(Color.fpAccent)
                }
            }
            Section {
                Button(action: open) {
                    HStack {
                        Spacer()
                        if isOpening { ProgressView() } else { Text("Abrir o cofre").bold() }
                        Spacer()
                    }
                    .frame(minHeight: 44)
                }
                .disabled(isOpening || password.isEmpty || secretKeyText.isEmpty)
            }
        }
        .navigationTitle("Abrir o cofre")
        .onAppear { if secretKeyText.isEmpty { secretKeyText = initialKey } }
        .sensoryFeedback(.error, trigger: error)
    }

    private func open() {
        guard !isOpening, !password.isEmpty, !secretKeyText.isEmpty else { return }
        isOpening = true
        keyError = nil
        error = nil
        Task {
            do {
                try await model.adoptCloudVault(found, password: password, secretKeyText: secretKeyText)
                if useBiometrics && session.touchIDAvailable { try? session.setTouchID(enabled: true) }
            } catch FreedomCoreError.invalidSecretKey {
                keyError = "Chave Secreta inválida. Confira cada caractere no Kit de Emergência."
            } catch {
                self.error = error.localizedDescription
                password = ""
            }
            isOpening = false
        }
    }
}

private struct CreatePasswordStep: View {
    @Environment(VaultSession.self) private var session
    let onCreated: (SecretKey) -> Void
    @State private var password = ""
    @State private var confirmation = ""
    @State private var showProblems = false
    @State private var isCreating = false
    @State private var error: String?

    private var strength: PasswordStrength { PasswordStrength.evaluate(password) }

    var body: some View {
        Form {
            Section {
                PasswordField(title: "Senha mestra", text: $password)
                StrengthMeter(strength: strength)
                if showProblems, let problem = strength.masterPasswordProblem { InlineError(message: problem) }
            } header: {
                Text("Senha mestra")
            } footer: {
                Text("É a única senha que você vai precisar lembrar. Ninguém consegue recuperá-la.")
            }
            Section("Confirme a senha mestra") {
                PasswordField(title: "Confirme a senha mestra", text: $confirmation).onSubmit(create)
                if showProblems && confirmation != password { InlineError(message: "As senhas não coincidem.") }
            }
            if let error { Section { InlineError(message: error) } }
            Section {
                Button(action: create) {
                    HStack {
                        Spacer()
                        if isCreating { ProgressView() } else { Text("Continuar").bold() }
                        Spacer()
                    }
                    .frame(minHeight: 44)
                }
                .disabled(isCreating)
            }
        }
        .navigationTitle("Passo 1 de 3")
    }

    private func create() {
        showProblems = true
        guard strength.masterPasswordProblem == nil, confirmation == password else { return }
        isCreating = true
        Task {
            do {
                let key = try await session.createVault(password: password)
                if session.touchIDAvailable { try? session.setTouchID(enabled: true) }
                onCreated(key)
            } catch {
                self.error = "Não foi possível criar o cofre: \(error.localizedDescription)"
            }
            isCreating = false
        }
    }
}

private struct SecretKeyStep: View {
    let secretKey: SecretKey
    let onContinue: () -> Void

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: Spacing.xl) {
                Text("Sua Chave Secreta").font(.largeTitle.weight(.bold))
                Text("Junto com a senha mestra, esta chave abre o cofre. Ela fica só neste iPhone e no Kit de Emergência do próximo passo.")
                    .foregroundStyle(.secondary)
                Text(secretKey.formatted)
                    .font(.title3.monospaced().weight(.semibold))
                    .minimumScaleFactor(0.6)
                    .lineLimit(2)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, Spacing.xl)
                    .background(Color(uiColor: .secondarySystemBackground), in: RoundedRectangle(cornerRadius: Radius.block))
                    .accessibilityLabel("Chave Secreta")
                Button(action: onContinue) { Text("Continuar").frame(maxWidth: .infinity, minHeight: 50) }
                    .buttonStyle(.borderedProminent)
                .tint(Color.fpAccent)
            }
            .padding(Spacing.xl)
        }
        .navigationTitle("Passo 2 de 3")
        .navigationBarTitleDisplayMode(.inline)
    }
}

/// The Kit as a PDF for the share sheet (Print, Save to Files…); built in memory.
nonisolated struct KitPDF: Transferable {
    let data: Data

    static var transferRepresentation: some TransferRepresentation {
        DataRepresentation(exportedContentType: .pdf) { $0.data }
            .suggestedFileName(EmergencyKit.suggestedFileName)
    }
}

private struct KitStep: View {
    @Environment(VaultSession.self) private var session
    let secretKey: SecretKey
    @State private var stored = false

    var body: some View {
        Form {
            Section {
                ShareLink(item: KitPDF(data: EmergencyKit.pdfData(
                    secretKey: secretKey, createdAt: session.createdAt ?? .now, vaultPath: "iPhone (App Group)")),
                          preview: SharePreview("Kit de Emergência")) {
                    Label("Compartilhar o PDF do Kit", systemImage: "square.and.arrow.up").frame(minHeight: 44)
                }
            } footer: {
                Text("Imprima ou salve o Kit fora do iPhone. Ele é a única forma de abrir o cofre em outro aparelho ou se a Chave Secreta sumir.")
            }
            Section {
                Toggle("Guardei o Kit de Emergência em lugar seguro", isOn: $stored)
                    .tint(Color.fpAccent)
            }
            Section {
                Button { session.finishSetup() } label: {
                    HStack { Spacer(); Text("Abrir o cofre").bold(); Spacer() }.frame(minHeight: 44)
                }
                .disabled(!stored)
            }
        }
        .navigationTitle("Passo 3 de 3")
    }
}
