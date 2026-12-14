import CryptoKit
import Foundation
import Testing
@testable import FreedomCore

@Suite("Passkeys (WebAuthn authenticator)")
struct PasskeyTests {
    let clientDataHash = Data(SHA256.hash(data: Data(#"{"type":"webauthn.get","challenge":"abc"}"#.utf8)))

    @Test func cborMatchesKnownEncodings() {
        #expect(CBOR.encode(.int(10)) == Data([0x0A]))
        #expect(CBOR.encode(.int(-7)) == Data([0x26]))
        #expect(CBOR.encode(.int(500)) == Data([0x19, 0x01, 0xF4]))
        #expect(CBOR.encode(.text("fmt")) == Data([0x63, 0x66, 0x6D, 0x74]))
        #expect(CBOR.encode(.map([(.text("a"), .bytes(Data([1, 2])))])) == Data([0xA1, 0x61, 0x61, 0x42, 0x01, 0x02]))
    }

    @Test func registrationLaysOutAuthenticatorDataAndCOSEKey() throws {
        let registration = try PasskeyAuthenticator.register(relyingPartyID: "github.com", userName: "samuel",
                                                              userHandle: Data([9, 9]), clientDataHash: clientDataHash)
        let object = registration.attestationObject
        // {"fmt": "none", "attStmt": {}, "authData": bytes}
        #expect(object.prefix(1) == Data([0xA3]))
        #expect(object.range(of: Data("none".utf8)) != nil)
        let authStart = try #require(object.range(of: Data("authData".utf8))).upperBound
        // byte string header: 0x58 (one-byte length) or 0x59 (two-byte length)
        let lengthBytes = object[authStart] == 0x58 ? 1 : 2
        let authData = object.suffix(from: authStart + 1 + lengthBytes)
        #expect(Data(authData.prefix(32)) == Data(SHA256.hash(data: Data("github.com".utf8))))
        #expect(authData[authData.startIndex + 32] == 0x5D) // UP, UV, BE, BS, AT
        let idStart = authData.startIndex + 37 + 16
        #expect(Data(authData[idStart..<idStart + 2]) == Data([0, 16]))
        #expect(Data(authData[(idStart + 2)..<(idStart + 18)]) == registration.credential.credentialID)
        // The COSE key holds the same public key as the stored private key.
        let key = try P256.Signing.PrivateKey(rawRepresentation: registration.credential.privateKey)
        let cose = Data(authData.suffix(from: idStart + 18))
        #expect(cose == PasskeyAuthenticator.coseKey(key.publicKey))
        #expect(cose.range(of: key.publicKey.rawRepresentation.prefix(32)) != nil)
    }

    @Test func assertionVerifiesWithThePublicKey() throws {
        let registration = try PasskeyAuthenticator.register(relyingPartyID: "github.com", userName: "samuel",
                                                              userHandle: Data([1]), clientDataHash: clientDataHash)
        let assertion = try PasskeyAuthenticator.assert(registration.credential, clientDataHash: clientDataHash)
        #expect(assertion.authenticatorData.count == 37)
        #expect(assertion.authenticatorData[32] == 0x1D)
        let publicKey = try P256.Signing.PrivateKey(rawRepresentation: registration.credential.privateKey).publicKey
        let signature = try P256.Signing.ECDSASignature(derRepresentation: assertion.signature)
        #expect(publicKey.isValidSignature(signature, for: assertion.authenticatorData + clientDataHash))
        #expect(!publicKey.isValidSignature(signature, for: assertion.authenticatorData + Data(repeating: 0, count: 32)))
    }

    @Test func passkeysFoundByRelyingPartyAndAllowList() throws {
        let one = try PasskeyAuthenticator.register(relyingPartyID: "github.com", userName: "a", userHandle: Data([1]),
                                                     clientDataHash: clientDataHash).credential
        let other = try PasskeyAuthenticator.register(relyingPartyID: "gitlab.com", userName: "a", userHandle: Data([1]),
                                                       clientDataHash: clientDataHash).credential
        let item = VaultItem(content: .login(LoginItem(title: "GitHub", passkeys: [one, other])))
        #expect(PasskeyAuthenticator.passkeys(in: [item], relyingPartyID: "github.com").map(\.passkey) == [one])
        #expect(PasskeyAuthenticator.passkeys(in: [item], relyingPartyID: "github.com", allowed: [Data([0])]).isEmpty)
    }

    @Test func loginsWithoutPasskeysEncodeAsBefore() throws {
        let plain = LoginItem(title: "x")
        #expect(!String(decoding: try JSONEncoder().encode(plain), as: UTF8.self).contains("passkeys"))
        let decoded = try JSONDecoder().decode(LoginItem.self, from: Data(#"{"title":"x"}"#.utf8))
        #expect(decoded.passkeys.isEmpty)
    }
}
