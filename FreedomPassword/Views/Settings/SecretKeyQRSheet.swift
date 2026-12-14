import CoreImage
import CoreImage.CIFilterBuiltins
import FreedomCore
import SwiftUI

/// Asks for the master password, then shows the Secret Key as a QR code for another device (docs/DESIGN.md §10.2).
/// Closes by itself after two minutes.
struct SecretKeyQRSheet: View {
    static let visibleSeconds = 120

    @Environment(VaultSession.self) private var session
    @Environment(\.dismiss) private var dismiss
    @State private var password = ""
    @State private var error: String?
    @State private var isChecking = false
    @State private var transfer: SecretKeyTransfer?
    @State private var secondsLeft = Self.visibleSeconds

    var body: some View {
        VStack(alignment: .leading, spacing: Spacing.lg) {
            Text("Chave Secreta para outro aparelho").font(.title3.weight(.semibold))
            if let transfer {
                shown(transfer)
            } else {
                confirm
            }
        }
        .padding(Spacing.xl)
        .frame(width: 420)
    }

    private var confirm: some View {
        VStack(alignment: .leading, spacing: Spacing.md) {
            Text("Digite a senha mestra para mostrar o QR code. Ele contém a Chave Secreta: mostre só para o seu aparelho.")
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            FieldLabel(text: "Senha mestra")
            PasswordField(title: "Senha mestra", text: $password)
                .onSubmit(check)
            if let error { InlineError(message: error) }
            HStack {
                Spacer()
                Button("Cancelar", role: .cancel) { dismiss() }
                    .keyboardShortcut(.cancelAction)
                Button(action: check) {
                    HStack(spacing: Spacing.sm) {
                        if isChecking { ProgressView().controlSize(.small) }
                        Text("Mostrar")
                    }
                }
                .keyboardShortcut(.defaultAction)
                .buttonStyle(.borderedProminent)
                .disabled(password.isEmpty || isChecking)
            }
        }
    }

    private func shown(_ transfer: SecretKeyTransfer) -> some View {
        VStack(spacing: Spacing.md) {
            if let image = Self.qrImage(transfer.payload) {
                Image(nsImage: image)
                    .interpolation(.none)
                    .resizable()
                    .frame(width: 240, height: 240)
                    .padding(Spacing.md)
                    .background(Color.white, in: RoundedRectangle(cornerRadius: Radius.block))
                    .accessibilityLabel("QR code da Chave Secreta")
            }
            Text(transfer.secretKey.formatted)
                .font(.body.monospaced().weight(.semibold))
                .accessibilityLabel("Chave Secreta")
            Label("Mostre só para o seu aparelho. Fecha sozinho em \(secondsLeft) s.", systemImage: "eye.trianglebadge.exclamationmark")
                .font(.callout)
                .foregroundStyle(Color.fpWarning)
                .monospacedDigit()
            HStack {
                Spacer()
                Button("Fechar") { dismiss() }
                    .keyboardShortcut(.defaultAction)
            }
        }
        .frame(maxWidth: .infinity)
        .task {
            while secondsLeft > 0 {
                try? await Task.sleep(for: .seconds(1))
                guard !Task.isCancelled else { return }
                secondsLeft -= 1
            }
            dismiss()
        }
    }

    private func check() {
        guard !password.isEmpty, !isChecking else { return }
        isChecking = true
        error = nil
        Task {
            do {
                try await session.verifyMasterPassword(password)
                let key = try await session.secretKeyForEmergencyKit()
                if let vaultID = session.vaultID {
                    transfer = SecretKeyTransfer(vaultID: vaultID, secretKey: key)
                }
                password = ""
            } catch {
                self.error = error.localizedDescription
                password = ""
            }
            isChecking = false
        }
    }

    /// QR code drawn in memory (Core Image); never written to disk.
    static func qrImage(_ text: String) -> NSImage? {
        let filter = CIFilter.qrCodeGenerator()
        filter.message = Data(text.utf8)
        filter.correctionLevel = "M"
        guard let output = filter.outputImage?.transformed(by: CGAffineTransform(scaleX: 10, y: 10)) else { return nil }
        let representation = NSCIImageRep(ciImage: output)
        let image = NSImage(size: representation.size)
        image.addRepresentation(representation)
        return image
    }
}
