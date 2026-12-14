import FreedomCore
import SwiftUI

/// First run: master password → Secret Key → Emergency Kit (docs/DESIGN.md §7.1).
struct SetupWizardView: View {
    private enum Step {
        case password
        case secretKey(SecretKey)
        case kit(SecretKey)
    }

    @State private var step: Step = .password

    var body: some View {
        switch step {
        case .password:
            MasterPasswordStep { step = .secretKey($0) }
        case .secretKey(let key):
            SecretKeyStep(secretKey: key) { step = .kit(key) }
        case .kit(let key):
            EmergencyKitStep(secretKey: key)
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
