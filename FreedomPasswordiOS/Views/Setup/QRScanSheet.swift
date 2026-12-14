import CoreImage
import PhotosUI
import SwiftUI
import Vision
import VisionKit

/// Reads one QR code with the camera (VisionKit) or from a photo. Used for the Secret Key shown on the Mac and for
/// 2FA keys. Nothing is recorded.
struct QRScanSheet: View {
    let title: String
    let hint: String
    let onCode: (String) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var photo: PhotosPickerItem?
    @State private var error: String?

    var body: some View {
        NavigationStack {
            VStack(spacing: Spacing.lg) {
                if DataScannerViewController.isSupported && DataScannerViewController.isAvailable {
                    QRCameraView { code in
                        onCode(code)
                        dismiss()
                    }
                    .clipShape(RoundedRectangle(cornerRadius: Radius.block))
                    .accessibilityLabel("Câmera lendo o QR code")
                } else {
                    ContentUnavailableView("Câmera indisponível", systemImage: "camera",
                                           description: Text("Escolha uma foto do QR code ou digite a informação."))
                }
                Text(hint).font(.callout).foregroundStyle(.secondary).multilineTextAlignment(.center)
                if let error { InlineError(message: error) }
                PhotosPicker(selection: $photo, matching: .images) {
                    Label("Escolher uma foto do QR code", systemImage: "photo")
                        .frame(maxWidth: .infinity, minHeight: 44)
                }
                .buttonStyle(.bordered)
            }
            .padding(Spacing.lg)
            .navigationTitle(title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancelar") { dismiss() } }
            }
            .onChange(of: photo) { _, item in
                guard let item else { return }
                Task { await read(item) }
            }
        }
    }

    private func read(_ item: PhotosPickerItem) async {
        guard let data = try? await item.loadTransferable(type: Data.self), let image = CIImage(data: data) else {
            error = QRCodeReader.ReadError.unreadableImage.localizedDescription
            return
        }
        guard let code = QRCodeReader.messages(in: image).first else {
            error = QRCodeReader.ReadError.noCode.localizedDescription
            return
        }
        onCode(code)
        dismiss()
    }
}

private struct QRCameraView: UIViewControllerRepresentable {
    let onCode: (String) -> Void

    func makeUIViewController(context: Context) -> DataScannerViewController {
        let scanner = DataScannerViewController(
            recognizedDataTypes: [.barcode(symbologies: [.qr])], qualityLevel: .balanced,
            recognizesMultipleItems: false, isHighFrameRateTrackingEnabled: false, isHighlightingEnabled: true)
        scanner.delegate = context.coordinator
        return scanner
    }

    func updateUIViewController(_ scanner: DataScannerViewController, context: Context) {
        if !scanner.isScanning { try? scanner.startScanning() }
    }

    func makeCoordinator() -> Coordinator { Coordinator(onCode: onCode) }

    final class Coordinator: NSObject, DataScannerViewControllerDelegate {
        let onCode: (String) -> Void
        private var done = false

        init(onCode: @escaping (String) -> Void) { self.onCode = onCode }

        func dataScanner(_ dataScanner: DataScannerViewController, didAdd addedItems: [RecognizedItem],
                         allItems: [RecognizedItem]) {
            for item in addedItems {
                guard !done, case .barcode(let barcode) = item, let text = barcode.payloadStringValue else { continue }
                done = true
                dataScanner.stopScanning()
                onCode(text)
            }
        }
    }
}
