import CryptoKit
import Foundation

/// A WebAuthn credential ("passkey") kept in a login item. The private key is a P-256 key made with CryptoKit on the
/// device that created it; it is stored encrypted with the item and never leaves the vault.
public struct PasskeyCredential: Codable, Sendable, Equatable, Hashable, Identifiable {
    /// The relying party ID the site asked for ("github.com").
    public var relyingPartyID: String
    public var userName: String
    public var userHandle: Data
    public var credentialID: Data
    /// `P256.Signing.PrivateKey.rawRepresentation`.
    public var privateKey: Data
    public var createdAt: Date

    public var id: Data { credentialID }

    public init(relyingPartyID: String, userName: String, userHandle: Data, credentialID: Data, privateKey: Data,
                createdAt: Date) {
        self.relyingPartyID = relyingPartyID
        self.userName = userName
        self.userHandle = userHandle
        self.credentialID = credentialID
        self.privateKey = privateKey
        self.createdAt = createdAt
    }
}

/// The authenticator side of WebAuthn: making a passkey (registration) and signing in with it (assertion), in the
/// formats the system passes to websites. Signatures come from CryptoKit; this only lays out the bytes.
public enum PasskeyAuthenticator {
    /// Freedom Password's authenticator model ID (AAGUID).
    public static let aaguid = UUID(uuidString: "6F0C5E7B-1D3A-4C2E-9B8A-F12E5D0C7A41")!

    /// Flags in authenticator data: user present, user verified, backup eligible, backed up (synced by iCloud).
    static let assertionFlags: UInt8 = 0x01 | 0x04 | 0x08 | 0x10
    /// The same plus "attested credential data included".
    static let registrationFlags: UInt8 = assertionFlags | 0x40

    public struct Registration: Sendable {
        public var credential: PasskeyCredential
        public var attestationObject: Data
    }

    public struct Assertion: Sendable {
        public var authenticatorData: Data
        public var signature: Data
    }

    /// A new passkey for `relyingPartyID`, and the attestation object ("none" format) to hand back to the site.
    public static func register(relyingPartyID: String, userName: String, userHandle: Data, clientDataHash: Data,
                                now: Date = .now) throws -> Registration {
        let key = P256.Signing.PrivateKey()
        let credentialID = try SecureRandom.bytes(16)
        let credential = PasskeyCredential(relyingPartyID: relyingPartyID, userName: userName, userHandle: userHandle,
                                           credentialID: credentialID, privateKey: key.rawRepresentation, createdAt: now)
        _ = clientDataHash // the "none" attestation does not sign it; the system binds it to the response
        var authData = authenticatorData(relyingPartyID: relyingPartyID, flags: registrationFlags)
        authData.append(aaguid.bytes)
        authData.append(UInt8(credentialID.count >> 8))
        authData.append(UInt8(credentialID.count & 0xFF))
        authData.append(credentialID)
        authData.append(coseKey(key.publicKey))
        let attestation = CBOR.encode(.map([
            (.text("fmt"), .text("none")),
            (.text("attStmt"), .map([])),
            (.text("authData"), .bytes(authData)),
        ]))
        return Registration(credential: credential, attestationObject: attestation)
    }

    /// Signs in: authenticator data and an ES256 signature over it and the client data hash.
    public static func assert(_ credential: PasskeyCredential, clientDataHash: Data) throws -> Assertion {
        let key = try P256.Signing.PrivateKey(rawRepresentation: credential.privateKey)
        let authData = authenticatorData(relyingPartyID: credential.relyingPartyID, flags: assertionFlags)
        let signature = try key.signature(for: authData + clientDataHash)
        return Assertion(authenticatorData: authData, signature: signature.derRepresentation)
    }

    /// SHA-256 of the RP ID, the flags and a zero signature counter (synced passkeys do not count).
    static func authenticatorData(relyingPartyID: String, flags: UInt8) -> Data {
        var data = Data(SHA256.hash(data: Data(relyingPartyID.utf8)))
        data.append(flags)
        data.append(contentsOf: [0, 0, 0, 0])
        return data
    }

    /// The public key as a COSE_Key: EC2 (1: 2), ES256 (3: -7), P-256 (-1: 1), x (-2), y (-3).
    static func coseKey(_ key: P256.Signing.PublicKey) -> Data {
        let raw = key.rawRepresentation // x ‖ y, 32 bytes each
        return CBOR.encode(.map([
            (.int(1), .int(2)),
            (.int(3), .int(-7)),
            (.int(-1), .int(1)),
            (.int(-2), .bytes(raw.prefix(32))),
            (.int(-3), .bytes(raw.suffix(32))),
        ]))
    }

    /// Passkeys in `items` for a relying party; with `allowed` IDs from the site, only those.
    public static func passkeys(in items: [VaultItem], relyingPartyID: String, allowed: [Data] = [])
        -> [(item: VaultItem, passkey: PasskeyCredential)] {
        items.flatMap { item -> [(item: VaultItem, passkey: PasskeyCredential)] in
            guard !item.isInTrash, case .login(let login) = item.content else { return [] }
            return login.passkeys
                .filter { $0.relyingPartyID == relyingPartyID && (allowed.isEmpty || allowed.contains($0.credentialID)) }
                .map { (item, $0) }
        }
    }
}

/// The small part of CBOR (RFC 8949) WebAuthn needs, in the canonical order the caller gives.
enum CBOR {
    indirect enum Value {
        case int(Int)
        case bytes(Data)
        case text(String)
        case map([(Value, Value)])
    }

    static func encode(_ value: Value) -> Data {
        var out = Data()
        write(value, into: &out)
        return out
    }

    private static func write(_ value: Value, into out: inout Data) {
        switch value {
        case .int(let number):
            if number >= 0 { head(0, UInt64(number), &out) } else { head(1, UInt64(-1 - number), &out) }
        case .bytes(let data):
            head(2, UInt64(data.count), &out)
            out.append(data)
        case .text(let text):
            let utf8 = Data(text.utf8)
            head(3, UInt64(utf8.count), &out)
            out.append(utf8)
        case .map(let pairs):
            head(5, UInt64(pairs.count), &out)
            for (key, value) in pairs {
                write(key, into: &out)
                write(value, into: &out)
            }
        }
    }

    private static func head(_ major: UInt8, _ length: UInt64, _ out: inout Data) {
        let type = major << 5
        switch length {
        case 0..<24: out.append(type | UInt8(length))
        case 24..<0x100: out.append(contentsOf: [type | 24, UInt8(length)])
        case 0x100..<0x10000: out.append(contentsOf: [type | 25, UInt8(length >> 8), UInt8(length & 0xFF)])
        default:
            out.append(type | 26)
            for shift in stride(from: 24, through: 0, by: -8) { out.append(UInt8((length >> UInt64(shift)) & 0xFF)) }
        }
    }
}
