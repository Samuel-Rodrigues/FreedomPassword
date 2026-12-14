import CryptoKit
import Foundation
import LocalAuthentication

/// Touch ID unlock: the unlock key, sealed to a Secure Enclave key that only works after a fingerprint.
nonisolated protocol BiometricUnlocking: Sendable {
    /// This Mac has Touch ID set up (and a Secure Enclave).
    var isAvailable: Bool { get }
    func isEnabled(vaultID: UUID) -> Bool
    func enable(unlockKey: SymmetricKey, vaultID: UUID) throws
    /// Asks for a fingerprint, then returns the stored unlock key.
    func unlockKey(vaultID: UUID, reason: String) async throws -> SymmetricKey
    func disable()
}

/// "Face ID", "Touch ID" or "Optic ID", for the texts.
nonisolated enum Biometry {
    static var name: String {
        let context = LAContext()
        _ = context.canEvaluatePolicy(.deviceOwnerAuthenticationWithBiometrics, error: nil)
        switch context.biometryType {
        case .faceID: return "Face ID"
        case .opticID: return "Optic ID"
        default: return "Touch ID"
        }
    }

    static var symbolName: String {
        name == "Face ID" ? "faceid" : (name == "Optic ID" ? "opticid" : "touchid")
    }
}

nonisolated enum BiometricError: LocalizedError, Equatable {
    case unavailable
    case notEnabled
    case cancelled
    /// Fingerprints were added or removed: `biometryCurrentSet` invalidated the key.
    case invalidated
    case failed(String)

    var errorDescription: String? {
        let name = Biometry.name
        return switch self {
        case .unavailable: "O \(name) não está disponível neste aparelho."
        case .notEnabled: "O \(name) não está ativado para este cofre."
        case .cancelled: nil
        case .invalidated: "O \(name) mudou (digitais ou rosto cadastrados). Desbloqueie com a senha mestra para ativá-lo de novo."
        case .failed(let message): message
        }
    }
}

/// The record on disk holds nothing usable elsewhere: the Secure Enclave key blob only works inside this Mac's
/// Secure Enclave, and only after Touch ID; the unlock key is HPKE-sealed (RFC 9180) to that key's public half.
nonisolated struct SecureEnclaveBiometricUnlock: BiometricUnlocking {
    private struct Record: Codable {
        var vaultID: UUID
        var enclaveKey: Data
        var encapsulatedKey: Data
        var ciphertext: Data
    }

    private static let ciphersuite = HPKE.Ciphersuite.P256_SHA256_AES_GCM_256

    let fileURL: URL

    var isAvailable: Bool {
        guard SecureEnclave.isAvailable else { return false }
        return LAContext().canEvaluatePolicy(.deviceOwnerAuthenticationWithBiometrics, error: nil)
    }

    func isEnabled(vaultID: UUID) -> Bool {
        (try? readRecord())?.vaultID == vaultID
    }

    func enable(unlockKey: SymmetricKey, vaultID: UUID) throws {
        guard isAvailable else { throw BiometricError.unavailable }
        var error: Unmanaged<CFError>?
        guard let access = SecAccessControlCreateWithFlags(
            nil, kSecAttrAccessibleWhenUnlockedThisDeviceOnly, [.privateKeyUsage, .biometryCurrentSet], &error)
        else { throw BiometricError.failed("Não foi possível configurar o Touch ID.") }
        let enclaveKey = try SecureEnclave.P256.KeyAgreement.PrivateKey(accessControl: access)
        var sender = try HPKE.Sender(recipientKey: enclaveKey.publicKey, ciphersuite: Self.ciphersuite, info: Self.info(vaultID))
        let ciphertext = try unlockKey.withUnsafeBytes { try sender.seal(Data($0)) }
        let record = Record(
            vaultID: vaultID, enclaveKey: enclaveKey.dataRepresentation,
            encapsulatedKey: sender.encapsulatedKey, ciphertext: ciphertext)
        try FileManager.default.createDirectory(
            at: fileURL.deletingLastPathComponent(), withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        try JSONEncoder().encode(record).write(to: fileURL, options: .atomic)
        try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: fileURL.path)
    }

    func unlockKey(vaultID: UUID, reason: String) async throws -> SymmetricKey {
        guard let record = try? readRecord(), record.vaultID == vaultID else { throw BiometricError.notEnabled }
        let context = LAContext()
        do {
            _ = try await context.evaluatePolicy(.deviceOwnerAuthenticationWithBiometrics, localizedReason: reason)
        } catch let error as LAError {
            switch error.code {
            case .userCancel, .appCancel, .systemCancel, .userFallback: throw BiometricError.cancelled
            case .biometryNotAvailable, .biometryNotEnrolled: throw BiometricError.unavailable
            default: throw BiometricError.failed(error.localizedDescription)
            }
        }
        let enclaveKey: SecureEnclave.P256.KeyAgreement.PrivateKey
        do {
            enclaveKey = try SecureEnclave.P256.KeyAgreement.PrivateKey(
                dataRepresentation: record.enclaveKey, authenticationContext: context)
            var recipient = try HPKE.Recipient(
                privateKey: enclaveKey, ciphersuite: Self.ciphersuite, info: Self.info(vaultID),
                encapsulatedKey: record.encapsulatedKey)
            var raw = try recipient.open(record.ciphertext)
            defer { raw.resetBytes(in: raw.startIndex..<raw.endIndex) }
            return SymmetricKey(data: raw)
        } catch {
            // The Secure Enclave refuses a key whose biometric set changed.
            disable()
            throw BiometricError.invalidated
        }
    }

    func disable() {
        try? FileManager.default.removeItem(at: fileURL)
    }

    private func readRecord() throws -> Record {
        try JSONDecoder().decode(Record.self, from: Data(contentsOf: fileURL))
    }

    private static func info(_ vaultID: UUID) -> Data {
        Data("FreedomPassword/v1/touch-id/".utf8) + withUnsafeBytes(of: vaultID.uuid) { Data($0) }
    }
}
