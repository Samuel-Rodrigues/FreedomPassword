import Foundation

/// What the Mac shows as a QR code so another device can get the Secret Key without iCloud:
/// `freedompassword://secret-key?v=1&vault=<UUID>&key=F1-…`.
public struct SecretKeyTransfer: Sendable, Equatable {
    public static let scheme = "freedompassword"
    public static let host = "secret-key"

    public let vaultID: UUID
    public let secretKey: SecretKey

    public init(vaultID: UUID, secretKey: SecretKey) {
        self.vaultID = vaultID
        self.secretKey = secretKey
    }

    public var payload: String {
        "\(Self.scheme)://\(Self.host)?v=1&vault=\(vaultID.uuidString)&key=\(secretKey.formatted)"
    }

    public init(payload: String) throws {
        guard let components = URLComponents(string: payload),
              components.scheme == Self.scheme, components.host == Self.host,
              let items = components.queryItems,
              items.first(where: { $0.name == "v" })?.value == "1",
              let vault = items.first(where: { $0.name == "vault" })?.value.flatMap(UUID.init(uuidString:)),
              let key = items.first(where: { $0.name == "key" })?.value
        else { throw FreedomCoreError.invalidSecretKey }
        self.init(vaultID: vault, secretKey: try SecretKey(string: key))
    }
}
