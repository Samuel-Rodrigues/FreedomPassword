import CommonCrypto
import CryptoKit
import Foundation

/// Parameters stored in the vault header to re-derive the unlock key.
public struct KDFParameters: Codable, Sendable, Equatable {
    public static let algorithmName = "PBKDF2-HMAC-SHA256+HKDF-SHA256"
    public static let defaultIterations = 650_000
    public static let maximumIterations = 10_000_000
    public static let saltByteCount = 16

    public var algorithm: String
    public var salt: Data
    public var iterations: Int

    public init(algorithm: String = algorithmName, salt: Data, iterations: Int) {
        self.algorithm = algorithm
        self.salt = salt
        self.iterations = iterations
    }

    /// Fresh parameters with a random salt.
    public static func generate(iterations: Int = defaultIterations) throws -> KDFParameters {
        let parameters = try KDFParameters(salt: SecureRandom.bytes(saltByteCount), iterations: iterations)
        try parameters.validate()
        return parameters
    }

    public func validate() throws {
        guard algorithm == Self.algorithmName,
              salt.count >= Self.saltByteCount,
              (1...Self.maximumIterations).contains(iterations)
        else { throw FreedomCoreError.invalidKDFParameters }
    }
}

/// Two-secret key derivation, modeled on the public 1Password security design:
///
/// ```
/// pbkdfSalt  = HKDF(salt, salt: vaultID, info: "…/pbkdf2-salt")
/// passwordK  = PBKDF2-HMAC-SHA256(NFKD(password), pbkdfSalt, iterations)
/// secretK    = HKDF(secretKey, salt: vaultID, info: "…/secret-key")
/// unlockKey  = HKDF(passwordK ‖ secretK, salt: salt, info: "…/unlock-key")
/// ```
///
/// Without the Secret Key, guessing the master password is useless even with the vault file in hand.
public enum KeyDerivation {
    static let keyByteCount = 32

    public static func unlockKey(
        password: String,
        secretKey: SecretKey,
        parameters: KDFParameters,
        vaultID: UUID
    ) throws -> SymmetricKey {
        try parameters.validate()
        var passwordBytes = normalizedPassword(password)
        defer { passwordBytes.wipe() }
        guard !passwordBytes.isEmpty else { throw FreedomCoreError.emptyPassword }

        let vaultIDBytes = vaultID.bytes
        let pbkdfSalt = hkdf(
            inputKeyMaterial: parameters.salt, salt: vaultIDBytes, info: "FreedomPassword/v1/pbkdf2-salt")
        var passwordKey = try pbkdf2SHA256(
            password: passwordBytes, salt: pbkdfSalt, iterations: parameters.iterations, keyByteCount: keyByteCount)
        defer { passwordKey.wipe() }
        var secretPart = hkdf(
            inputKeyMaterial: secretKey.bytes, salt: vaultIDBytes, info: "FreedomPassword/v1/secret-key")
        defer { secretPart.wipe() }

        var combined = passwordKey + secretPart
        defer { combined.wipe() }
        var unlock = hkdf(inputKeyMaterial: combined, salt: parameters.salt, info: "FreedomPassword/v1/unlock-key")
        defer { unlock.wipe() }
        return SymmetricKey(data: unlock)
    }

    /// Unicode NFKD, so the same password typed on different keyboards derives the same key.
    static func normalizedPassword(_ password: String) -> Data {
        Data(password.decomposedStringWithCompatibilityMapping.utf8)
    }

    public static func pbkdf2SHA256(password: Data, salt: Data, iterations: Int, keyByteCount: Int) throws -> Data {
        guard !password.isEmpty, iterations > 0, iterations <= UInt32.max, keyByteCount > 0 else {
            throw FreedomCoreError.keyDerivationFailed
        }
        var derived = Data(count: keyByteCount)
        let status = derived.withUnsafeMutableBytes { output in
            password.withUnsafeBytes { passwordBuffer in
                salt.withUnsafeBytes { saltBuffer in
                    CCKeyDerivationPBKDF(
                        CCPBKDFAlgorithm(kCCPBKDF2),
                        passwordBuffer.baseAddress?.assumingMemoryBound(to: CChar.self), passwordBuffer.count,
                        saltBuffer.baseAddress?.assumingMemoryBound(to: UInt8.self), saltBuffer.count,
                        CCPseudoRandomAlgorithm(kCCPRFHmacAlgSHA256), UInt32(iterations),
                        output.baseAddress?.assumingMemoryBound(to: UInt8.self), keyByteCount)
                }
            }
        }
        guard status == kCCSuccess else {
            derived.wipe()
            throw FreedomCoreError.keyDerivationFailed
        }
        return derived
    }

    static func hkdf(inputKeyMaterial: Data, salt: Data, info: String, outputByteCount: Int = keyByteCount) -> Data {
        hkdf(inputKeyMaterial: inputKeyMaterial, salt: salt, info: Data(info.utf8), outputByteCount: outputByteCount)
    }

    static func hkdf(inputKeyMaterial: Data, salt: Data, info: Data, outputByteCount: Int) -> Data {
        let key = HKDF<SHA256>.deriveKey(
            inputKeyMaterial: SymmetricKey(data: inputKeyMaterial),
            salt: salt,
            info: info,
            outputByteCount: outputByteCount)
        return key.withUnsafeBytes { Data($0) }
    }
}
