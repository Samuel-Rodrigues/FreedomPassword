import Foundation
import Testing
@testable import FreedomCore

@Suite("TOTP")
struct TOTPTests {
    // RFC 6238 Appendix B: ASCII seeds of 20, 32 and 64 bytes, 8 digits, 30 s.
    static let seed1 = Data("12345678901234567890".utf8)
    static let seed256 = Data("12345678901234567890123456789012".utf8)
    static let seed512 = Data("1234567890123456789012345678901234567890123456789012345678901234".utf8)

    @Test(arguments: [
        (59.0, "94287082", "46119246", "90693936"),
        (1111111109.0, "07081804", "68084774", "25091201"),
        (1111111111.0, "14050471", "67062674", "99943326"),
        (1234567890.0, "89005924", "91819424", "93441116"),
        (2000000000.0, "69279037", "90698825", "38618901"),
        (20000000000.0, "65353130", "77737706", "47863826"),
    ])
    func rfc6238Vectors(time: Double, sha1: String, sha256: String, sha512: String) throws {
        let date = Date(timeIntervalSince1970: time)
        #expect(try TOTP(secret: Self.seed1, algorithm: .sha1, digits: 8).code(at: date) == sha1)
        #expect(try TOTP(secret: Self.seed256, algorithm: .sha256, digits: 8).code(at: date) == sha256)
        #expect(try TOTP(secret: Self.seed512, algorithm: .sha512, digits: 8).code(at: date) == sha512)
    }

    // RFC 4226 Appendix D: HOTP values for counters 0...9 (6 digits).
    @Test func rfc4226Vectors() {
        let expected = ["755224", "287082", "359152", "969429", "338314", "254676", "287922", "162583", "399871", "520489"]
        for (counter, code) in expected.enumerated() {
            #expect(TOTP.hotp(secret: Self.seed1, counter: UInt64(counter), digits: 6, algorithm: .sha1) == code)
        }
    }

    @Test func base32KeyAsPasted() throws {
        // "12345678901234567890" in base32, lower case with spaces as some sites show it.
        let totp = try TOTP(parsing: "gezd gnbv gy3t qojq gezd gnbv gy3t qojq")
        #expect(totp.secret == Self.seed1)
        #expect(totp.digits == 6 && totp.period == 30 && totp.algorithm == .sha1)
        #expect(totp.code(at: Date(timeIntervalSince1970: 59)) == "287082")
    }

    @Test func otpauthURI() throws {
        let totp = try TOTP(parsing:
            "otpauth://totp/Exemplo:samuel%40example.com?secret=GEZDGNBVGY3TQOJQGEZDGNBVGY3TQOJQ&issuer=Exemplo&algorithm=SHA256&digits=8&period=60")
        #expect(totp.issuer == "Exemplo")
        #expect(totp.account == "samuel@example.com")
        #expect(totp.algorithm == .sha256)
        #expect(totp.digits == 8)
        #expect(totp.period == 60)
    }

    @Test func uriWithoutIssuerParameterTakesItFromTheLabel() throws {
        let totp = try TOTP(parsing: "otpauth://totp/Banco:samuel?secret=JBSWY3DPEHPK3PXP")
        #expect(totp.issuer == "Banco")
        #expect(totp.account == "samuel")
    }

    @Test(arguments: ["", "   ", "não é base32!", "otpauth://hotp/X?secret=JBSWY3DPEHPK3PXP",
                      "otpauth://totp/X?issuer=Sem", "otpauth://totp/X?secret=JBSWY3DPEHPK3PXP&digits=4",
                      "otpauth://totp/X?secret=JBSWY3DPEHPK3PXP&algorithm=MD5", "https://example.com"])
    func invalidInputIsRejected(text: String) {
        #expect(throws: FreedomCoreError.invalidOneTimePassword) { try TOTP(parsing: text) }
    }

    @Test func secondsRemaining() throws {
        let totp = try TOTP(secret: Self.seed1)
        #expect(totp.secondsRemaining(at: Date(timeIntervalSince1970: 60)) == 30)
        #expect(totp.secondsRemaining(at: Date(timeIntervalSince1970: 89.9)) == 1)
    }
}
