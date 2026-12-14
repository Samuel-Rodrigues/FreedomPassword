import FreedomCore
import SwiftUI

/// Face ID first (asked on appear), master password as the alternative (docs/DESIGN.md §12.3).
struct UnlockView: View {
    @Environment(VaultSession.self) private var session
    @State private var showPassword = false
    @State private var password = ""
    @State private var secretKeyText = ""
    @State private var error: String?
    @State private var isWorking = false
    @State private var triedBiometrics = false
    @FocusState private var focused: Bool

    private var canUseBiometrics: Bool { session.touchIDEnabled && session.touchIDAvailable }

    var body: some View {
        VStack(spacing: Spacing.xl) {
            Spacer()
            AppIconView(size: 80)
            VStack(spacing: Spacing.xs) {
                Text("Freedom Password").font(.largeTitle.weight(.bold))
                Text("O cofre está bloqueado").foregroundStyle(.secondary)
            }
            if showPassword || !canUseBiometrics {
                VStack(alignment: .leading, spacing: Spacing.sm) {
                    FieldLabel(text: "Senha mestra")
                    PasswordField(title: "Senha mestra", text: $password, boxed: true)
                        .focused($focused)
                        .onSubmit(unlock)
                    if session.secretKeyMissing {
                        FieldLabel(text: "Chave Secreta").padding(.top, Spacing.sm)
                        TextField("Chave Secreta", text: $secretKeyText, prompt: Text("F1-XXXXXXX-…"))
                            .textFieldStyle(.roundedBorder)
                            .font(.body.monospaced())
                            .textInputAutocapitalization(.characters)
                            .autocorrectionDisabled()
                    }
                    if let error { InlineError(message: error) }
                }
                .padding(.horizontal, Spacing.xl)
            } else if let error {
                InlineError(message: error).padding(.horizontal, Spacing.xl)
            }
            Spacer()
            VStack(spacing: Spacing.md) {
                if canUseBiometrics && !showPassword {
                    Button(action: unlockWithBiometrics) {
                        Label("Desbloquear com \(Biometry.name)", systemImage: Biometry.symbolName)
                            .frame(maxWidth: .infinity, minHeight: 50)
                    }
                    .buttonStyle(.borderedProminent)
                .tint(Color.fpAccent)
                    .disabled(isWorking)
                    Button("Usar a senha mestra") {
                        showPassword = true
                        focused = true
                    }
                    .frame(minHeight: 44)
                } else {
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
                    if canUseBiometrics {
                        Button("Usar \(Biometry.name)") { unlockWithBiometrics() }.frame(minHeight: 44)
                    }
                }
            }
            .padding(.horizontal, Spacing.xl)
            .padding(.bottom, Spacing.lg)
        }
        .sensoryFeedback(.error, trigger: error)
        .task {
            guard !triedBiometrics, canUseBiometrics else {
                focused = true
                return
            }
            triedBiometrics = true
            unlockWithBiometrics()
        }
    }

    private func unlock() {
        guard !password.isEmpty, !isWorking else { return }
        isWorking = true
        error = nil
        Task {
            do {
                try await session.unlock(password: password,
                                         secretKeyText: session.secretKeyMissing ? secretKeyText : nil)
                password = ""
            } catch {
                self.error = error.localizedDescription
                password = ""
                focused = true
            }
            isWorking = false
        }
    }

    private func unlockWithBiometrics() {
        guard !isWorking else { return }
        isWorking = true
        error = nil
        Task {
            do {
                try await session.unlockWithTouchID()
            } catch BiometricError.cancelled {
                showPassword = true
            } catch {
                self.error = error.localizedDescription
                showPassword = true
            }
            isWorking = false
        }
    }
}
