import FreedomCore
import SwiftUI

/// Unlock with the master password or Touch ID (docs/DESIGN.md §7.2).
struct UnlockView: View {
    @Environment(VaultSession.self) private var session

    @State private var password = ""
    @State private var secretKeyText = ""
    @State private var enableTouchID = false
    @State private var error: String?
    @State private var secretKeyError: String?
    @State private var isWorking = false
    @State private var triedTouchIDOnAppear = false
    @FocusState private var focus: Field?

    private enum Field { case password, secretKey }

    var body: some View {
        VStack(spacing: Spacing.lg) {
            Spacer()
            AppIconView(size: 80)
            Text("Freedom Password").font(.largeTitle.weight(.bold))
            Text("O cofre está bloqueado.").foregroundStyle(.secondary)

            VStack(alignment: .leading, spacing: Spacing.sm) {
                FieldLabel(text: "Senha mestra")
                PasswordField(title: "Senha mestra", text: $password)
                    .focused($focus, equals: .password)
                    .onSubmit(unlock)
                if let error {
                    InlineError(message: error)
                }

                if session.secretKeyMissing {
                    FieldLabel(text: "Chave Secreta").padding(.top, Spacing.sm)
                    TextField("Chave Secreta", text: $secretKeyText, prompt: Text("F1-XXXXXXX-XXXXXXX-XXXXXXX-XXXXXXX"))
                        .labelsHidden()
                        .textFieldStyle(.roundedBorder)
                        .font(.body.monospaced())
                        .autocorrectionDisabled()
                        .focused($focus, equals: .secretKey)
                        .onSubmit(unlock)
                    if let secretKeyError {
                        InlineError(message: secretKeyError)
                    } else {
                        Text("Este Mac não tem a Chave Secreta deste cofre. Digite a que está no Kit de Emergência.")
                            .font(.callout)
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
            }
            .frame(width: 340)

            HStack(spacing: Spacing.md) {
                Button(action: unlock) {
                    HStack(spacing: Spacing.sm) {
                        if isWorking { ProgressView().controlSize(.small) }
                        Text("Desbloquear")
                    }
                    .frame(minWidth: 120)
                }
                .keyboardShortcut(.defaultAction)
                .buttonStyle(.borderedProminent)
                .controlSize(.large)
                .disabled(isWorking || password.isEmpty)

                if session.touchIDEnabled && session.touchIDAvailable {
                    Text("ou").foregroundStyle(.secondary)
                    Button(action: unlockWithTouchID) {
                        Image(systemName: "touchid").font(.title2)
                    }
                    .buttonStyle(.borderless)
                    .controlSize(.large)
                    .disabled(isWorking)
                    .help("Desbloquear com Touch ID")
                    .accessibilityLabel("Desbloquear com Touch ID")
                }
            }

            if session.touchIDAvailable && !session.touchIDEnabled {
                Toggle("Usar Touch ID na próxima vez", isOn: $enableTouchID)
                    .toggleStyle(.checkbox)
            }
            Spacer()
        }
        .padding(Spacing.xxl)
        .frame(maxWidth: .infinity)
        .onAppear {
            focus = session.secretKeyMissing && !password.isEmpty ? .secretKey : .password
            if !triedTouchIDOnAppear, session.touchIDEnabled, session.touchIDAvailable {
                triedTouchIDOnAppear = true
                unlockWithTouchID()
            }
        }
    }

    private func unlock() {
        guard !password.isEmpty, !isWorking else { return }
        let needsKey = session.secretKeyMissing
        if needsKey, secretKeyText.trimmingCharacters(in: .whitespaces).isEmpty {
            secretKeyError = "Digite a Chave Secreta do Kit de Emergência."
            focus = .secretKey
            return
        }
        isWorking = true
        error = nil
        secretKeyError = nil
        Task {
            do {
                try await session.unlock(
                    password: password, secretKeyText: needsKey ? secretKeyText : nil, enableTouchID: enableTouchID)
                password = ""
                secretKeyText = ""
            } catch FreedomCoreError.invalidSecretKey {
                secretKeyError = "Chave Secreta inválida. Confira cada caractere no Kit de Emergência."
                focus = .secretKey
            } catch VaultSession.SessionError.secretKeyMissing {
                // The field appears now; the password stays typed.
                focus = .secretKey
            } catch {
                self.error = error.localizedDescription
                password = "" // ready to type again
                focus = .password
            }
            isWorking = false
        }
    }

    private func unlockWithTouchID() {
        guard !isWorking else { return }
        isWorking = true
        error = nil
        Task {
            do {
                try await session.unlockWithTouchID()
            } catch BiometricError.cancelled {
                focus = .password
            } catch {
                self.error = error.localizedDescription
                focus = .password
            }
            isWorking = false
        }
    }
}
