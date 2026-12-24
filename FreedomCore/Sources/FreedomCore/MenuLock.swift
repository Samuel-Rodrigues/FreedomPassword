import CryptoKit
import Foundation

/// "Menus trancados" (0.15): the menus that stay out of sight until a password is typed in the search field. Stored as
/// one encrypted item of the vault, so it follows the user to every device. Only a verifier of the password is kept.
public struct MenuLock: Codable, Sendable, Equatable {
    public enum Menu: String, CaseIterable, Sendable {
        case media
        case browser
    }

    /// Shorter than a master password: it only hides parts of a vault that is already open.
    public static let minimumPasswordLength = 6

    /// Empty = the feature is off.
    public private(set) var menus: Set<Menu>
    private var parameters: KDFParameters?
    private var verifier: Data?

    /// Off.
    public init() {
        menus = []
        parameters = nil
        verifier = nil
    }

    /// On, with a new password. Slow on purpose (PBKDF2): call it off the main thread.
    public init(menus: Set<Menu>, password: String, iterations: Int = KDFParameters.defaultIterations) throws {
        let parameters = try KDFParameters.generate(iterations: iterations)
        self.menus = menus
        self.parameters = parameters
        verifier = try Self.derive(password, parameters)
    }

    public var isOn: Bool { !menus.isEmpty }

    /// The same password for other menus. With none it is turned off and the verifier is forgotten.
    public func locking(_ menus: Set<Menu>) -> MenuLock {
        guard !menus.isEmpty else { return MenuLock() }
        var copy = self
        copy.menus = menus
        return copy
    }

    /// Slow on purpose (PBKDF2): call it off the main thread.
    public func matches(_ password: String) -> Bool {
        guard isOn, let parameters, let verifier, let typed = try? Self.derive(password, parameters) else { return false }
        return SymmetricKey(data: typed) == SymmetricKey(data: verifier) // constant time
    }

    public static func isLongEnough(_ password: String) -> Bool { trimmed(password).count >= minimumPasswordLength }

    /// Keyboards add a space after a word, so the ends do not count.
    private static func trimmed(_ password: String) -> String { password.trimmingCharacters(in: .whitespacesAndNewlines) }

    private static func derive(_ password: String, _ parameters: KDFParameters) throws -> Data {
        try parameters.validate()
        return try KeyDerivation.pbkdf2SHA256(
            password: KeyDerivation.normalizedPassword(trimmed(password)),
            salt: KeyDerivation.hkdf(inputKeyMaterial: parameters.salt, salt: Data(), info: "FreedomPassword/v1/menu-lock"),
            iterations: parameters.iterations, keyByteCount: KeyDerivation.keyByteCount)
    }

    private enum CodingKeys: String, CodingKey { case menus, parameters, verifier }

    /// Menus a newer version may add are ignored here.
    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        menus = Set(try container.decodeIfPresent([String].self, forKey: .menus)?.compactMap(Menu.init) ?? [])
        parameters = try container.decodeIfPresent(KDFParameters.self, forKey: .parameters)
        verifier = try container.decodeIfPresent(Data.self, forKey: .verifier)
    }

    public func encode(to encoder: any Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(menus.map(\.rawValue).sorted(), forKey: .menus)
        try container.encodeIfPresent(parameters, forKey: .parameters)
        try container.encodeIfPresent(verifier, forKey: .verifier)
    }

    /// The ID of a vault's menu lock, the same on every device (like `BrowserState.itemID`).
    public static func itemID(vaultID: UUID) -> UUID { VaultItem.derivedID(vaultID: vaultID, label: "menu-lock") }
}

extension VaultItem {
    /// A fixed ID for something each vault has only one of, so two devices create the same item instead of two.
    static func derivedID(vaultID: UUID, label: String) -> UUID {
        var bytes = Array(SHA256.hash(data: Data("FreedomPassword/v1/\(label)/\(vaultID.uuidString)".utf8)).prefix(16))
        bytes[6] = bytes[6] & 0x0F | 0x80 // UUID version 8 (custom)
        bytes[8] = bytes[8] & 0x3F | 0x80
        return bytes.withUnsafeBytes { UUID(uuid: $0.loadUnaligned(as: uuid_t.self)) }
    }
}
