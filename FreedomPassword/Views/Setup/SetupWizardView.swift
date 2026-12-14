import FreedomCore
import SwiftUI

/// First run: master password → Secret Key → Emergency Kit (docs/DESIGN.md §7.1).
struct SetupWizardView: View {
    private enum Step {
        case lookingForCloudVault
        case cloudVaultFound(CloudVaultLocator.Found)
        case openCloudVault(CloudVaultLocator.Found)
        case password
        case secretKey(SecretKey)
        case kit(SecretKey)
    }

    @Environment(AppModel.self) private var model
    @State private var step: Step = .lookingForCloudVault

    var body: some View {
        switch step {
        case .lookingForCloudVault:
            VStack(spacing: Spacing.lg) {
                AppIconView(size: 64)
                ProgressView()
                Text("Procurando um cofre no iCloud…").foregroundStyle(.secondary)
                Button("Pular") { skipLookup() }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .task {
                let found = await model.findCloudVault()
                guard case .lookingForCloudVault = step else { return }
                step = found.map { .cloudVaultFound($0) } ?? .password
            }
        case .cloudVaultFound(let found):
            CloudVaultFoundStep(found: found, onUse: { step = .openCloudVault(found) }, onCreateNew: { step = .password })
        case .openCloudVault(let found):
            OpenCloudVaultStep(found: found, onBack: { step = .cloudVaultFound(found) })
        case .password:
            MasterPasswordStep { step = .secretKey($0) }
        case .secretKey(let key):
            SecretKeyStep(secretKey: key) { step = .kit(key) }
        case .kit(let key):
            EmergencyKitStep(secretKey: key)
        }
    }

    private func skipLookup() {
        step = .password
    }
}

// MARK: - Vault already in iCloud (docs/DESIGN.md §10.3)

private struct CloudVaultFoundStep: View {
    let found: CloudVaultLocator.Found
    let onUse: () -> Void
    let onCreateNew: () -> Void

    var body: some View {
        VStack(spacing: Spacing.lg) {
            Spacer()
            Image(systemName: "icloud")
                .font(.system(size: 48))
                .foregroundStyle(Color.fpAccentText)
                .accessibilityHidden(true)
            Text("Encontramos um cofre no iCloud").font(.largeTitle.weight(.bold))
                .multilineTextAlignment(.center)
            Text("Criado em \(found.file.header.createdAt.formatted(date: .long, time: .omitted)), com \(found.file.items.count) \(found.file.items.count == 1 ? "item" : "itens"). "
                 + "Para abri-lo neste Mac você vai precisar da senha mestra e da Chave Secreta (do Kit de Emergência).")
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .frame(maxWidth: 420)
            Spacer()
            HStack {
                Button("Criar um cofre novo", action: onCreateNew)
                Spacer()
                Button("Usar este cofre", action: onUse)
                    .keyboardShortcut(.defaultAction)
                    .buttonStyle(.borderedProminent)
            }
        }
        .padding(Spacing.xxl)
    }
}

private struct OpenCloudVaultStep: View {
    @Environment(AppModel.self) private var model
    let found: CloudVaultLocator.Found
    let onBack: () -> Void

    @State private var secretKeyText = ""
    @State private var password = ""
    @State private var error: String?
    @State private var keyError: String?
    @State private var isOpening = false

    var body: some View {
        VStack(alignment: .leading, spacing: Spacing.lg) {
            AppIconView(size: 64).frame(maxWidth: .infinity)
            Text("Abrir o cofre do iCloud").font(.largeTitle.weight(.bold))
            Text("A Chave Secreta está no Kit de Emergência (ou no QR code em Ajustes › Cofre do outro aparelho).")
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            VStack(alignment: .leading, spacing: Spacing.sm) {
                FieldLabel(text: "Chave Secreta")
                TextField("Chave Secreta", text: $secretKeyText, prompt: Text("F1-XXXXXXX-XXXXXXX-XXXXXXX-XXXXXXX"))
                    .labelsHidden()
                    .textFieldStyle(.roundedBorder)
                    .font(.body.monospaced())
                    .autocorrectionDisabled()
                if let keyError { InlineError(message: keyError) }
                FieldLabel(text: "Senha mestra").padding(.top, Spacing.sm)
                PasswordField(title: "Senha mestra", text: $password)
                    .onSubmit(open)
                if let error { InlineError(message: error) }
            }
            Spacer(minLength: 0)
            HStack {
                Button("Voltar", action: onBack).disabled(isOpening)
                Spacer()
                if isOpening { ProgressView().controlSize(.small) }
                Button("Abrir o cofre", action: open)
                    .keyboardShortcut(.defaultAction)
                    .buttonStyle(.borderedProminent)
                    .disabled(isOpening || password.isEmpty || secretKeyText.isEmpty)
            }
        }
        .padding(Spacing.xxl)
    }

    private func open() {
        guard !isOpening, !password.isEmpty, !secretKeyText.isEmpty else { return }
        isOpening = true
        error = nil
        keyError = nil
        Task {
            do {
                try await model.adoptCloudVault(found, password: password, secretKeyText: secretKeyText)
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

/// Shared frame of the three steps: icon, title, "Passo n de 3", body, primary button row.
struct WizardPage<Content: View, Buttons: View>: View {
    let step: Int
    let title: String
    let subtitle: String
    @ViewBuilder var content: Content
    @ViewBuilder var buttons: Buttons

    var body: some View {
        VStack(alignment: .leading, spacing: Spacing.lg) {
            AppIconView(size: 64)
                .frame(maxWidth: .infinity)
            HStack(alignment: .firstTextBaseline) {
                Text(title).font(.largeTitle.weight(.bold))
                Spacer()
                Text("Passo \(step) de 3").font(.callout).foregroundStyle(.secondary)
            }
            Text(subtitle)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            content
            Spacer(minLength: 0)
            HStack {
                Spacer()
                buttons
            }
        }
        .padding(Spacing.xxl)
    }
}

// MARK: - Step 1

private struct MasterPasswordStep: View {
    @Environment(VaultSession.self) private var session
    let onCreated: (SecretKey) -> Void

    @State private var password = ""
    @State private var confirmation = ""
    @State private var showPasswordProblem = false
    @State private var showMismatch = false
    @State private var isCreating = false
    @State private var creationError: String?
    @FocusState private var focus: Field?

    private enum Field { case password, confirmation }

    private var strength: PasswordStrength { PasswordStrength.evaluate(password) }
    private var mismatch: Bool { !confirmation.isEmpty && confirmation != password }

    var body: some View {
        WizardPage(
            step: 1,
            title: "Crie sua senha mestra",
            subtitle: "É a única senha que você vai precisar lembrar. Ninguém consegue recuperá-la — nem este app."
        ) {
            VStack(alignment: .leading, spacing: Spacing.sm) {
                FieldLabel(text: "Senha mestra")
                PasswordField(title: "Senha mestra", text: $password)
                    .focused($focus, equals: .password)
                StrengthMeter(strength: strength)
                    .frame(height: 18, alignment: .leading)
                if showPasswordProblem, let problem = strength.masterPasswordProblem {
                    InlineError(message: problem)
                }

                FieldLabel(text: "Confirme a senha mestra").padding(.top, Spacing.sm)
                PasswordField(title: "Confirme a senha mestra", text: $confirmation)
                    .focused($focus, equals: .confirmation)
                    .onSubmit(create)
                if showMismatch && (mismatch || confirmation.isEmpty) {
                    InlineError(message: "As senhas não coincidem.")
                }
                if let creationError {
                    InlineError(message: creationError)
                }
            }
        } buttons: {
            if isCreating {
                ProgressView().controlSize(.small)
                Text("Criando o cofre…").foregroundStyle(.secondary)
            }
            Button("Continuar", action: create)
                .keyboardShortcut(.defaultAction)
                .buttonStyle(.borderedProminent)
                .disabled(isCreating)
        }
        .onAppear { focus = .password }
        .onChange(of: focus) { old, _ in
            // Errors appear after leaving a field, not while typing.
            if old == .password, !password.isEmpty { showPasswordProblem = true }
            if old == .confirmation, !confirmation.isEmpty { showMismatch = true }
        }
    }

    private func create() {
        showPasswordProblem = true
        showMismatch = true
        guard strength.masterPasswordProblem == nil else {
            focus = .password
            return
        }
        guard confirmation == password else {
            focus = .confirmation
            return
        }
        isCreating = true
        creationError = nil
        Task {
            do {
                let key = try await session.createVault(password: password)
                password = ""
                confirmation = ""
                onCreated(key)
            } catch {
                creationError = "Não foi possível criar o cofre: \(error.localizedDescription)"
            }
            isCreating = false
        }
    }
}

// MARK: - Step 2

private struct SecretKeyStep: View {
    let secretKey: SecretKey
    let onContinue: () -> Void

    var body: some View {
        WizardPage(
            step: 2,
            title: "Sua Chave Secreta",
            subtitle: "Junto com a senha mestra, esta chave abre o cofre. Ela fica guardada só neste Mac, nas Chaves "
                + "do macOS, e no Kit de Emergência que você vai salvar no próximo passo."
        ) {
            VStack(spacing: Spacing.md) {
                Text(secretKey.formatted)
                    .font(.title2.monospaced().weight(.semibold))
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
                    .padding(.vertical, Spacing.xl)
                    .frame(maxWidth: .infinity)
                    .background(.quaternary.opacity(0.5), in: RoundedRectangle(cornerRadius: Radius.block))
                    .overlay(RoundedRectangle(cornerRadius: Radius.block).strokeBorder(.separator))
                    .accessibilityLabel("Chave Secreta")
                    .accessibilityValue(secretKey.formatted.map(String.init).joined(separator: " "))
                Label("Não há botão de copiar de propósito: a Chave Secreta nunca passa pela área de transferência.",
                      systemImage: "info.circle")
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        } buttons: {
            Button("Continuar", action: onContinue)
                .keyboardShortcut(.defaultAction)
                .buttonStyle(.borderedProminent)
        }
    }
}

// MARK: - Step 3

private struct EmergencyKitStep: View {
    @Environment(VaultSession.self) private var session
    let secretKey: SecretKey

    @State private var kitStored = false
    @State private var pdf: Data?

    var body: some View {
        WizardPage(
            step: 3,
            title: "Kit de Emergência",
            subtitle: "Salve ou imprima o Kit e guarde-o fora do computador. Ele é a única forma de abrir o cofre "
                + "em outro Mac ou se a Chave Secreta sumir deste."
        ) {
            HStack(alignment: .top, spacing: Spacing.xl) {
                EmergencyKitThumbnail(secretKey: secretKey, createdAt: session.createdAt ?? .now,
                                      vaultPath: session.storage.location.vaultURL.path)
                VStack(alignment: .leading, spacing: Spacing.md) {
                    Button {
                        Task { await EmergencyKit.save(kitData, in: NSApp.keyWindow) }
                    } label: {
                        Label("Salvar PDF…", systemImage: "arrow.down.doc")
                    }
                    Button {
                        EmergencyKit.print(kitData, in: NSApp.keyWindow)
                    } label: {
                        Label("Imprimir…", systemImage: "printer")
                    }
                    Spacer(minLength: Spacing.md)
                    Toggle("Guardei o Kit de Emergência em lugar seguro", isOn: $kitStored)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        } buttons: {
            Button("Abrir o cofre") { session.finishSetup() }
                .keyboardShortcut(.defaultAction)
                .buttonStyle(.borderedProminent)
                .disabled(!kitStored)
        }
    }

    private var kitData: Data {
        if let pdf { return pdf }
        let data = EmergencyKit.pdfData(
            secretKey: secretKey, createdAt: session.createdAt ?? .now,
            vaultPath: session.storage.location.vaultURL.path)
        pdf = data
        return data
    }
}

/// Small preview of the Kit page.
struct EmergencyKitThumbnail: View {
    let secretKey: SecretKey
    let createdAt: Date
    let vaultPath: String
    var width: CGFloat = 140

    var body: some View {
        let scale = width / EmergencyKit.pageSize.width
        EmergencyKitPage(secretKey: secretKey.formatted, createdAt: createdAt, vaultPath: vaultPath)
            .frame(width: EmergencyKit.pageSize.width, height: EmergencyKit.pageSize.height)
            .environment(\.colorScheme, .light)
            .scaleEffect(scale, anchor: .topLeading)
            .frame(width: width, height: EmergencyKit.pageSize.height * scale, alignment: .topLeading)
            .clipShape(RoundedRectangle(cornerRadius: 4))
            .overlay(RoundedRectangle(cornerRadius: 4).strokeBorder(.separator))
            .shadow(color: .black.opacity(0.12), radius: 3, y: 1)
            .accessibilityLabel("Prévia do Kit de Emergência")
    }
}
