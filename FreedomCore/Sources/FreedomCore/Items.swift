import Foundation

public enum ItemKind: String, Codable, CaseIterable, Sendable {
    case login
    case secureNote
    case card
    /// A "Cofre": a named group of items (0.10). Stored and synced like an item, but never listed as one.
    case vaultGroup
    /// An album of photos ("Mídias", 0.11). The photos are the item's attachments.
    case mediaAlbum
    /// A personal document (0.12): see `DocumentItem`.
    case document
    /// Tabs and favorites of the "Navegador" (0.14): one per vault, never listed. See `BrowserState`.
    case browser
    /// "Menus trancados" (0.15): one per vault, never listed. See `MenuLock`.
    case menuLock

    /// The kinds people create and list (everything but the internal ones, see `VaultItem.isInternal`).
    public static let itemKinds: [ItemKind] = [.login, .secureNote, .card, .document, .mediaAlbum]
}

public struct LoginItem: Codable, Sendable, Equatable {
    /// Passwords kept in an item's history.
    public static let historyLimit = 20

    public var title: String
    public var username: String
    public var password: String
    public var urls: [String]
    public var notes: String
    /// TOTP secret: an `otpauth://` URI or a bare base32 key. Empty when the login has no 2FA.
    public var oneTimePassword: String
    /// Previous passwords, newest first.
    public var passwordHistory: [PasswordHistoryEntry]
    /// Passkeys for this site (0.8+). Each holds its private key: like the password, it never leaves the vault.
    public var passkeys: [PasskeyCredential]
    /// Deleted passkeys, until they leave the trash (0.16).
    public var trashedPasskeys: [TrashedPasskey] = []

    public init(
        title: String,
        username: String = "",
        password: String = "",
        urls: [String] = [],
        notes: String = "",
        oneTimePassword: String = "",
        passwordHistory: [PasswordHistoryEntry] = [],
        passkeys: [PasskeyCredential] = []
    ) {
        self.title = title
        self.username = username
        self.password = password
        self.urls = urls
        self.notes = notes
        self.oneTimePassword = oneTimePassword
        self.passwordHistory = passwordHistory
        self.passkeys = passkeys
    }

    private enum CodingKeys: String, CodingKey {
        case title, username, password, urls, notes, oneTimePassword, passwordHistory, passkeys, trashedPasskeys
    }

    /// Fields added after stage 2 are optional, so vaults written by older versions still open.
    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        title = try container.decode(String.self, forKey: .title)
        username = try container.decodeIfPresent(String.self, forKey: .username) ?? ""
        password = try container.decodeIfPresent(String.self, forKey: .password) ?? ""
        urls = try container.decodeIfPresent([String].self, forKey: .urls) ?? []
        notes = try container.decodeIfPresent(String.self, forKey: .notes) ?? ""
        oneTimePassword = try container.decodeIfPresent(String.self, forKey: .oneTimePassword) ?? ""
        passwordHistory = try container.decodeIfPresent([PasswordHistoryEntry].self, forKey: .passwordHistory) ?? []
        passkeys = try container.decodeIfPresent([PasskeyCredential].self, forKey: .passkeys) ?? []
        trashedPasskeys = try container.decodeIfPresent([TrashedPasskey].self, forKey: .trashedPasskeys) ?? []
    }

    /// Only writes `passkeys` when there are some, so items without them look exactly as before 0.8.
    public func encode(to encoder: any Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(title, forKey: .title)
        try container.encode(username, forKey: .username)
        try container.encode(password, forKey: .password)
        try container.encode(urls, forKey: .urls)
        try container.encode(notes, forKey: .notes)
        try container.encode(oneTimePassword, forKey: .oneTimePassword)
        try container.encode(passwordHistory, forKey: .passwordHistory)
        if !passkeys.isEmpty { try container.encode(passkeys, forKey: .passkeys) }
        if !trashedPasskeys.isEmpty { try container.encode(trashedPasskeys, forKey: .trashedPasskeys) }
    }

    /// The same login after the user saved `newer`: if the password changed, the old one goes to the history.
    public func recordingPasswordChange(to newer: LoginItem, at date: Date) -> LoginItem {
        var result = newer
        result.passwordHistory = passwordHistory
        if !password.isEmpty, password != newer.password {
            result.passwordHistory.insert(PasswordHistoryEntry(password: password, replacedAt: date), at: 0)
        }
        result.passwordHistory = Array(result.passwordHistory.prefix(Self.historyLimit))
        return result
    }
}

public struct PasswordHistoryEntry: Codable, Sendable, Equatable, Hashable {
    public var password: String
    /// When this password stopped being the current one.
    public var replacedAt: Date

    public init(password: String, replacedAt: Date) {
        self.password = password
        self.replacedAt = replacedAt
    }
}

public struct SecureNote: Codable, Sendable, Equatable {
    public var title: String
    public var text: String

    public init(title: String, text: String = "") {
        self.title = title
        self.text = text
    }
}

public struct CardItem: Codable, Sendable, Equatable {
    public var title: String
    public var cardholderName: String
    public var number: String
    public var expirationMonth: Int?
    public var expirationYear: Int?
    public var securityCode: String
    public var pin: String
    public var notes: String

    public init(
        title: String,
        cardholderName: String = "",
        number: String = "",
        expirationMonth: Int? = nil,
        expirationYear: Int? = nil,
        securityCode: String = "",
        pin: String = "",
        notes: String = ""
    ) {
        self.title = title
        self.cardholderName = cardholderName
        self.number = number
        self.expirationMonth = expirationMonth
        self.expirationYear = expirationYear
        self.securityCode = securityCode
        self.pin = pin
        self.notes = notes
    }
}

/// An album ("Mídias", 0.11). Its photos are `VaultItem.attachments`.
public struct MediaAlbum: Codable, Sendable, Equatable {
    public var title: String
    public var notes: String

    public init(title: String, notes: String = "") {
        self.title = title
        self.notes = notes
    }
}

/// A "Cofre" (0.10): a named group inside the one vault. Items point to it with `VaultItem.groupID`. Its name,
/// color and symbol are encrypted like any item; the app maps `color` and `symbol` to its own palette.
public struct VaultGroup: Codable, Sendable, Equatable {
    public var name: String
    public var color: String
    public var symbol: String
    /// Position in menus; ties are sorted by name.
    public var order: Int

    public init(name: String, color: String = "blue", symbol: String = "person", order: Int = 0) {
        self.name = name
        self.color = color
        self.symbol = symbol
        self.order = order
    }

    private enum CodingKeys: String, CodingKey { case name, color, symbol, order }

    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        name = try container.decode(String.self, forKey: .name)
        color = try container.decodeIfPresent(String.self, forKey: .color) ?? "blue"
        symbol = try container.decodeIfPresent(String.self, forKey: .symbol) ?? "person"
        order = try container.decodeIfPresent(Int.self, forKey: .order) ?? 0
    }
}

/// The type-specific part of an item, encoded as `{"type": "...", "data": {...}}`.
public enum ItemContent: Codable, Sendable, Equatable {
    case login(LoginItem)
    case secureNote(SecureNote)
    case card(CardItem)
    case vaultGroup(VaultGroup)
    case mediaAlbum(MediaAlbum)
    case document(DocumentItem)
    case browser(BrowserState)
    case menuLock(MenuLock)

    public var kind: ItemKind {
        switch self {
        case .login: .login
        case .secureNote: .secureNote
        case .card: .card
        case .vaultGroup: .vaultGroup
        case .mediaAlbum: .mediaAlbum
        case .document: .document
        case .browser: .browser
        case .menuLock: .menuLock
        }
    }

    public var title: String {
        switch self {
        case .login(let item): item.title
        case .secureNote(let item): item.title
        case .card(let item): item.title
        case .vaultGroup(let group): group.name
        case .mediaAlbum(let album): album.title
        case .document(let document): document.title
        case .browser, .menuLock: ""
        }
    }

    private enum CodingKeys: String, CodingKey {
        case type
        case data
    }

    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        switch try container.decode(ItemKind.self, forKey: .type) {
        case .login: self = .login(try container.decode(LoginItem.self, forKey: .data))
        case .secureNote: self = .secureNote(try container.decode(SecureNote.self, forKey: .data))
        case .card: self = .card(try container.decode(CardItem.self, forKey: .data))
        case .vaultGroup: self = .vaultGroup(try container.decode(VaultGroup.self, forKey: .data))
        case .mediaAlbum: self = .mediaAlbum(try container.decode(MediaAlbum.self, forKey: .data))
        case .document: self = .document(try container.decode(DocumentItem.self, forKey: .data))
        case .browser: self = .browser(try container.decode(BrowserState.self, forKey: .data))
        case .menuLock: self = .menuLock(try container.decode(MenuLock.self, forKey: .data))
        }
    }

    public func encode(to encoder: any Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(kind, forKey: .type)
        switch self {
        case .login(let item): try container.encode(item, forKey: .data)
        case .secureNote(let item): try container.encode(item, forKey: .data)
        case .card(let item): try container.encode(item, forKey: .data)
        case .vaultGroup(let group): try container.encode(group, forKey: .data)
        case .mediaAlbum(let album): try container.encode(album, forKey: .data)
        case .document(let document): try container.encode(document, forKey: .data)
        case .browser(let state): try container.encode(state, forKey: .data)
        case .menuLock(let lock): try container.encode(lock, forKey: .data)
        }
    }
}

/// A decrypted vault item. Everything here, title and URLs included, is encrypted at rest.
public struct VaultItem: Codable, Sendable, Equatable, Identifiable {
    public var id: UUID
    public var createdAt: Date
    public var modifiedAt: Date
    public var isFavorite: Bool
    /// Sensitive item: showing, copying or editing its secrets asks for Touch ID (or the Mac password) first.
    public var requiresConfirmation: Bool
    /// When the item went to the trash ("Lixeira"); nil for a live item. See `Trash`.
    public var deletedAt: Date?
    /// Files attached to the item (0.9). Only their description lives here; the encrypted files are stored apart.
    public var attachments: [AttachmentRef]
    /// Files deleted from the item, until they leave the trash (0.16). See `storedAttachments`.
    public var trashedAttachments: [TrashedAttachment] = []
    /// The "Cofre" this item belongs to (0.10); nil = "Sem cofre". Always nil for a `vaultGroup` itself.
    public var groupID: UUID?
    public var content: ItemContent

    public init(
        content: ItemContent, id: UUID = UUID(), createdAt: Date = .now, isFavorite: Bool = false,
        requiresConfirmation: Bool = false
    ) {
        self.id = id
        self.createdAt = createdAt
        self.modifiedAt = createdAt
        self.isFavorite = isFavorite
        self.requiresConfirmation = requiresConfirmation
        self.deletedAt = nil
        self.attachments = []
        self.groupID = nil
        self.content = content
    }

    public var title: String { content.title }
    public var isInTrash: Bool { deletedAt != nil }
    public var kind: ItemKind { content.kind }
    public var isVaultGroup: Bool { kind == .vaultGroup }
    /// Not something the user made as an item: a "Cofre", the browser's tabs and favorites, the menu lock.
    public var isInternal: Bool { kind == .vaultGroup || isSingleton }
    /// One per vault, with a fixed ID: never deleted, restored from a backup or shown.
    public var isSingleton: Bool { kind == .browser || kind == .menuLock }

    private enum CodingKeys: String, CodingKey {
        case id, createdAt, modifiedAt, isFavorite, requiresConfirmation, deletedAt, attachments, trashedAttachments, groupID, content
    }

    public func encode(to encoder: any Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(id, forKey: .id)
        try container.encode(createdAt, forKey: .createdAt)
        try container.encode(modifiedAt, forKey: .modifiedAt)
        try container.encode(isFavorite, forKey: .isFavorite)
        try container.encode(requiresConfirmation, forKey: .requiresConfirmation)
        try container.encodeIfPresent(deletedAt, forKey: .deletedAt)
        if !attachments.isEmpty { try container.encode(attachments, forKey: .attachments) }
        if !trashedAttachments.isEmpty { try container.encode(trashedAttachments, forKey: .trashedAttachments) }
        try container.encodeIfPresent(groupID, forKey: .groupID)
        try container.encode(content, forKey: .content)
    }

    /// `requiresConfirmation` came in 0.4.1, `deletedAt` in 0.6, `attachments` in 0.9, `groupID` in 0.10,
    /// `trashedAttachments` in 0.16: older items decode without them.
    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = try container.decode(UUID.self, forKey: .id)
        createdAt = try container.decode(Date.self, forKey: .createdAt)
        modifiedAt = try container.decode(Date.self, forKey: .modifiedAt)
        isFavorite = try container.decodeIfPresent(Bool.self, forKey: .isFavorite) ?? false
        requiresConfirmation = try container.decodeIfPresent(Bool.self, forKey: .requiresConfirmation) ?? false
        deletedAt = try container.decodeIfPresent(Date.self, forKey: .deletedAt)
        attachments = try container.decodeIfPresent([AttachmentRef].self, forKey: .attachments) ?? []
        trashedAttachments = try container.decodeIfPresent([TrashedAttachment].self, forKey: .trashedAttachments) ?? []
        groupID = try container.decodeIfPresent(UUID.self, forKey: .groupID)
        content = try container.decode(ItemContent.self, forKey: .content)
    }
}
