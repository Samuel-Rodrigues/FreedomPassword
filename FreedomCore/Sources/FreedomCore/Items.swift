import Foundation

public enum ItemKind: String, Codable, CaseIterable, Sendable {
    case login
    case secureNote
    case card
}

public struct LoginItem: Codable, Sendable, Equatable {
    public var title: String
    public var username: String
    public var password: String
    public var urls: [String]
    public var notes: String

    public init(title: String, username: String = "", password: String = "", urls: [String] = [], notes: String = "") {
        self.title = title
        self.username = username
        self.password = password
        self.urls = urls
        self.notes = notes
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

/// The type-specific part of an item, encoded as `{"type": "...", "data": {...}}`.
public enum ItemContent: Codable, Sendable, Equatable {
    case login(LoginItem)
    case secureNote(SecureNote)
    case card(CardItem)

    public var kind: ItemKind {
        switch self {
        case .login: .login
        case .secureNote: .secureNote
        case .card: .card
        }
    }

    public var title: String {
        switch self {
        case .login(let item): item.title
        case .secureNote(let item): item.title
        case .card(let item): item.title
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
        }
    }

    public func encode(to encoder: any Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(kind, forKey: .type)
        switch self {
        case .login(let item): try container.encode(item, forKey: .data)
        case .secureNote(let item): try container.encode(item, forKey: .data)
        case .card(let item): try container.encode(item, forKey: .data)
        }
    }
}

/// A decrypted vault item. Everything here, title and URLs included, is encrypted at rest.
public struct VaultItem: Codable, Sendable, Equatable, Identifiable {
    public var id: UUID
    public var createdAt: Date
    public var modifiedAt: Date
    public var isFavorite: Bool
    public var content: ItemContent

    public init(content: ItemContent, id: UUID = UUID(), createdAt: Date = .now, isFavorite: Bool = false) {
        self.id = id
        self.createdAt = createdAt
        self.modifiedAt = createdAt
        self.isFavorite = isFavorite
        self.content = content
    }

    public var title: String { content.title }
    public var kind: ItemKind { content.kind }
}
