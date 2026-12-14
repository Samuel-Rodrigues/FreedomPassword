import CryptoKit
import Foundation
import Testing
@testable import FreedomCore

@Suite("Key derivation")
struct KeyDerivationTests {
    // Published PBKDF2-HMAC-SHA256 vectors (the RFC 6070 inputs, SHA-256 outputs).
    @Test(arguments: [
        ("password", "salt", 1, 32, "120fb6cffcf8b32c43e7225256c4f837a86548c92ccc35480805987cb70be17b"),
        ("password", "salt", 2, 32, "ae4d0c95af6b46d32d0adff928f06dd02a303f8ef3c251dfd6e2d85a95474c43"),
        ("password", "salt", 4096, 32, "c5e478d59288c841aa530db6845c4c8d962893a001ce4e11a4963873aa98134a"),
        ("passwordPASSWORDpassword", "saltSALTsaltSALTsaltSALTsaltSALTsalt", 4096, 40,
         "348c89dbcbd32b2f32d814b8116e84cf2b17347ebc1800181c4e2a1fb8dd53e1c635518c7dac47e9"),
    ])
    func pbkdf2KnownVectors(password: String, salt: String, iterations: Int, length: Int, expected: String) throws {
        let derived = try KeyDerivation.pbkdf2SHA256(
            password: Data(password.utf8), salt: Data(salt.utf8), iterations: iterations, keyByteCount: length)
        #expect(derived.hex == expected)
    }

    @Test func hkdfRFC5869TestCase1() {
        let okm = KeyDerivation.hkdf(
            inputKeyMaterial: Data(repeating: 0x0b, count: 22),
            salt: Data(hex: "000102030405060708090a0b0c"),
            info: Data(hex: "f0f1f2f3f4f5f6f7f8f9"),
            outputByteCount: 42)
        #expect(okm.hex == "3cb25f25faacd57a90434f64d0362f2a2d2d0a90cf1a5a4c5db02d56ecc4c5bf34007208d5b887185865")
    }

    @Test func hkdfRFC5869TestCase3EmptySaltAndInfo() {
        let okm = KeyDerivation.hkdf(
            inputKeyMaterial: Data(repeating: 0x0b, count: 22), salt: Data(), info: Data(), outputByteCount: 42)
        #expect(okm.hex == "8da4e775a563c18f715f802a063c5a31b8a11f5c5ee1879ec3454e5f3c738d2d9d201395faa4b61a96c8")
    }

    @Test func unlockKeyIsDeterministic() throws {
        let fixture = try Fixture()
        let a = try KeyDerivation.unlockKey(
            password: "correct horse", secretKey: fixture.secretKey, parameters: fixture.kdf, vaultID: fixture.vaultID)
        let b = try KeyDerivation.unlockKey(
            password: "correct horse", secretKey: fixture.secretKey, parameters: fixture.kdf, vaultID: fixture.vaultID)
        #expect(a == b)
    }

    @Test func everyInputChangesTheUnlockKey() throws {
        let fixture = try Fixture()
        let base = try fixture.key()
        #expect(try fixture.key(password: "correct horsf") != base)
        #expect(try fixture.key(secretKey: SecretKey.generate()) != base)
        #expect(try fixture.key(vaultID: UUID()) != base)
        #expect(try fixture.key(kdf: KDFParameters.generate(iterations: Fixture.iterations)) != base)
        #expect(try fixture.key(kdf: KDFParameters(salt: fixture.kdf.salt, iterations: Fixture.iterations + 1)) != base)
    }

    @Test func passwordIsUnicodeNormalized() throws {
        let fixture = try Fixture()
        let precomposed = "s\u{00E9}nha"   // é as one code point
        let decomposed = "se\u{0301}nha"   // e + combining acute accent
        #expect(precomposed.unicodeScalars.count != decomposed.unicodeScalars.count)
        #expect(try fixture.key(password: precomposed) == fixture.key(password: decomposed))
    }

    @Test func emptyPasswordIsRejected() throws {
        let fixture = try Fixture()
        #expect(throws: FreedomCoreError.emptyPassword) { try fixture.key(password: "") }
    }

    @Test func invalidParametersAreRejected() throws {
        let fixture = try Fixture()
        let badParameters = [
            KDFParameters(salt: fixture.kdf.salt, iterations: 0),
            KDFParameters(salt: fixture.kdf.salt, iterations: KDFParameters.maximumIterations + 1),
            KDFParameters(salt: Data(count: 8), iterations: 1_000),
            KDFParameters(algorithm: "MD5", salt: fixture.kdf.salt, iterations: 1_000),
        ]
        for parameters in badParameters {
            #expect(throws: FreedomCoreError.invalidKDFParameters) { try fixture.key(kdf: parameters) }
        }
    }

    @Test func generatedSaltsAreRandom() throws {
        let a = try KDFParameters.generate()
        let b = try KDFParameters.generate()
        #expect(a.salt.count == KDFParameters.saltByteCount)
        #expect(a.salt != b.salt)
        #expect(a.iterations == 650_000)
    }
}

struct Fixture {
    static let iterations = 1_000

    let secretKey: SecretKey
    let kdf: KDFParameters
    let vaultID = UUID()

    init() throws {
        secretKey = try SecretKey.generate()
        kdf = try KDFParameters.generate(iterations: Self.iterations)
    }

    func key(
        password: String = "correct horse",
        secretKey: SecretKey? = nil,
        kdf: KDFParameters? = nil,
        vaultID: UUID? = nil
    ) throws -> SymmetricKey {
        try KeyDerivation.unlockKey(
            password: password, secretKey: secretKey ?? self.secretKey,
            parameters: kdf ?? self.kdf, vaultID: vaultID ?? self.vaultID)
    }
}

extension Data {
    init(hex: String) {
        var bytes: [UInt8] = []
        var index = hex.startIndex
        while index < hex.endIndex {
            let next = hex.index(index, offsetBy: 2)
            bytes.append(UInt8(hex[index..<next], radix: 16)!)
            index = next
        }
        self.init(bytes)
    }

    var hex: String { map { String(format: "%02x", $0) }.joined() }
}
