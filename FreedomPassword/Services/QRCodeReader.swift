import AppKit
import CoreImage

/// Reads QR codes from images with Core Image (no network, nothing stored).
nonisolated enum QRCodeReader {
    enum ReadError: LocalizedError, Equatable {
        case unreadableImage
        case noCode
        case notTwoFactor

        var errorDescription: String? {
            switch self {
            case .unreadableImage: "Não foi possível abrir a imagem."
            case .noCode: "Nenhum QR code encontrado na imagem."
            case .notTwoFactor: "O QR code da imagem não é de verificação em duas etapas (otpauth://)."
            }
        }
    }

    /// Every QR code message in the image.
    static func messages(in image: CIImage) -> [String] {
        let detector = CIDetector(ofType: CIDetectorTypeQRCode, context: nil, options: [CIDetectorAccuracy: CIDetectorAccuracyHigh])
        return (detector?.features(in: image) ?? []).compactMap { ($0 as? CIQRCodeFeature)?.messageString }
    }

    /// The first `otpauth://` link in the image at `url`.
    static func oneTimePasswordLink(inImageAt url: URL) throws -> String {
        guard let image = CIImage(contentsOf: url) else { throw ReadError.unreadableImage }
        return try oneTimePasswordLink(in: image)
    }

    static func oneTimePasswordLink(in image: CIImage) throws -> String {
        let found = messages(in: image)
        guard !found.isEmpty else { throw ReadError.noCode }
        guard let link = found.first(where: { $0.lowercased().hasPrefix("otpauth://") }) else { throw ReadError.notTwoFactor }
        return link
    }
}
