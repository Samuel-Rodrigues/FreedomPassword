import Foundation

/// Errors thrown by FreedomCore. Messages are in pt-BR because they reach the UI.
public enum FreedomCoreError: Error, Equatable, Sendable {
    case emptyPassword
    case invalidSecretKey
    case invalidKDFParameters
    case keyDerivationFailed
    case randomGenerationFailed
    /// The vault key could not be unwrapped: wrong master password, wrong Secret Key or a tampered header.
    case wrongPasswordOrSecretKey
    /// An item failed authentication or could not be decoded.
    case corruptedItem
    case unsupportedFormat
    case unsupportedFormatVersion(Int)
    /// Not a base32 TOTP key nor an `otpauth://totp` link, or unsupported parameters.
    case invalidOneTimePassword
    /// An attachment over `AttachmentRef.maximumSize`.
    case attachmentTooLarge
}

extension FreedomCoreError: LocalizedError {
    public var errorDescription: String? {
        switch self {
        case .emptyPassword:
            "A senha mestra não pode ficar vazia."
        case .invalidSecretKey:
            "A Chave Secreta não é válida. Confira se foi digitada exatamente como no Kit de Emergência."
        case .invalidKDFParameters:
            "Os parâmetros de derivação de chave do cofre não são válidos."
        case .keyDerivationFailed:
            "Não foi possível derivar a chave de desbloqueio."
        case .randomGenerationFailed:
            "Não foi possível gerar números aleatórios seguros."
        case .wrongPasswordOrSecretKey:
            "Senha mestra ou Chave Secreta incorreta."
        case .corruptedItem:
            "Um item do cofre está corrompido ou foi alterado."
        case .unsupportedFormat:
            "Este arquivo não é um cofre do Freedom Password."
        case .unsupportedFormatVersion(let version):
            "Este cofre usa a versão \(version) do formato, que esta versão do app não reconhece."
        case .invalidOneTimePassword:
            "Não é uma chave 2FA válida. Cole a chave em base32 ou o link otpauth://."
        case .attachmentTooLarge:
            "O arquivo passa de 50 MB, o limite por anexo."
        }
    }
}
