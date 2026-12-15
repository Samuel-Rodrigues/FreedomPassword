import FreedomCore
import SwiftUI

/// Which items the lists show: every "Cofre", the items without one, or one "Cofre".
nonisolated enum VaultScope: Hashable, Sendable {
    case all
    case ungrouped
    case group(UUID)

    init(storedValue: String?) {
        switch storedValue {
        case "none": self = .ungrouped
        case let value?: self = UUID(uuidString: value).map(VaultScope.group) ?? .all
        case nil: self = .all
        }
    }

    var storedValue: String {
        switch self {
        case .all: ""
        case .ungrouped: "none"
        case .group(let id): id.uuidString
        }
    }

    /// `knownGroups`: live groups. An item whose group is gone counts as "Sem cofre".
    func includes(_ item: VaultItem, knownGroups: Set<UUID>) -> Bool {
        let group = item.groupID.flatMap { knownGroups.contains($0) ? $0 : nil }
        switch self {
        case .all: return true
        case .ungrouped: return group == nil
        case .group(let id): return group == id
        }
    }
}

extension VaultItem {
    /// The group's fields, for a `vaultGroup` item.
    nonisolated var vaultGroup: VaultGroup? {
        if case .vaultGroup(let group) = content { return group }
        return nil
    }
}

/// The 8 colors a "Cofre" can have. Each has a pt-BR name (VoiceOver, and the color is never the only cue: every
/// cofre also shows its symbol and name). Values from DESIGN.md §19, readable on light and dark backgrounds.
enum GroupColor: String, CaseIterable, Identifiable {
    case blue, green, orange, purple, pink, teal, yellow, gray

    var id: String { rawValue }

    init(stored: String) { self = GroupColor(rawValue: stored) ?? .blue }

    var name: String {
        switch self {
        case .blue: "Azul"
        case .green: "Verde"
        case .orange: "Laranja"
        case .purple: "Roxo"
        case .pink: "Rosa"
        case .teal: "Turquesa"
        case .yellow: "Amarelo"
        case .gray: "Cinza"
        }
    }

    var color: Color {
        switch self {
        case .blue: Color(light: 0x0A6CD6, dark: 0x4C9EFF)
        case .green: Color(light: 0x1F8A4C, dark: 0x4ADE80)
        case .orange: Color(light: 0xC2410C, dark: 0xFB923C)
        case .purple: Color(light: 0x7C3AED, dark: 0xA78BFA)
        case .pink: Color(light: 0xDB2777, dark: 0xF472B6)
        case .teal: Color(light: 0x0F766E, dark: 0x2DD4BF)
        case .yellow: Color(light: 0xB8860B, dark: 0xFACC15)
        case .gray: Color(light: 0x6C6C70, dark: 0xA1A1A6)
        }
    }
}

/// The 16 symbols a "Cofre" can have (stored by key, so a renamed SF Symbol never breaks a vault).
enum GroupSymbol: String, CaseIterable, Identifiable {
    case person, briefcase, house, family, bank, card, heart, star, school, airplane, cart, game, code, health, key, cloud

    var id: String { rawValue }

    init(stored: String) { self = GroupSymbol(rawValue: stored) ?? .person }

    var name: String {
        switch self {
        case .person: "Pessoa"
        case .briefcase: "Maleta"
        case .house: "Casa"
        case .family: "Família"
        case .bank: "Banco"
        case .card: "Cartão"
        case .heart: "Coração"
        case .star: "Estrela"
        case .school: "Escola"
        case .airplane: "Avião"
        case .cart: "Compras"
        case .game: "Jogos"
        case .code: "Código"
        case .health: "Saúde"
        case .key: "Chave"
        case .cloud: "Nuvem"
        }
    }

    var systemName: String {
        switch self {
        case .person: "person"
        case .briefcase: "briefcase"
        case .house: "house"
        case .family: "person.2"
        case .bank: "building.columns"
        case .card: "creditcard"
        case .heart: "heart"
        case .star: "star"
        case .school: "graduationcap"
        case .airplane: "airplane"
        case .cart: "cart"
        case .game: "gamecontroller"
        case .code: "chevron.left.forwardslash.chevron.right"
        case .health: "cross.case"
        case .key: "key"
        case .cloud: "cloud"
        }
    }
}

/// How a scope looks in menus and titles.
struct ScopePresentation {
    var title: String
    var systemName: String
    var color: Color

    @MainActor
    init(_ scope: VaultScope, session: VaultSession) {
        switch scope {
        case .all:
            self.init(title: "Todos os cofres", systemName: "square.stack", color: .fpAccentText)
        case .ungrouped:
            self.init(title: "Sem cofre", systemName: "tray", color: GroupColor.gray.color)
        case .group(let id):
            if let group = session.groups.first(where: { $0.id == id })?.vaultGroup {
                self.init(group)
            } else {
                self.init(.all, session: session)
            }
        }
    }

    init(_ group: VaultGroup) {
        self.init(title: group.name, systemName: GroupSymbol(stored: group.symbol).systemName,
                  color: GroupColor(stored: group.color).color)
    }

    init(title: String, systemName: String, color: Color) {
        self.title = title
        self.systemName = systemName
        self.color = color
    }
}

/// The cofre's symbol on a tinted rounded square (color + symbol, the name goes next to it).
struct GroupBadge: View {
    let systemName: String
    let color: Color
    var size: CGFloat = 24

    var body: some View {
        Image(systemName: systemName)
            .font(.system(size: size * 0.55, weight: .medium))
            .foregroundStyle(color)
            .frame(width: size, height: size)
            .background(color.opacity(0.14), in: RoundedRectangle(cornerRadius: size * 0.26, style: .continuous))
            .accessibilityHidden(true)
    }
}

extension Color {
    /// A token with light and dark variants (the cofre palette lives here, not in the asset catalog, because it is
    /// shared by name with the stored group).
    init(light: UInt32, dark: UInt32) {
        func components(_ hex: UInt32) -> (CGFloat, CGFloat, CGFloat) {
            (CGFloat((hex >> 16) & 0xFF) / 255, CGFloat((hex >> 8) & 0xFF) / 255, CGFloat(hex & 0xFF) / 255)
        }
        let (lr, lg, lb) = components(light)
        let (dr, dg, db) = components(dark)
        #if canImport(UIKit)
        self.init(uiColor: UIColor { traits in
            traits.userInterfaceStyle == .dark
                ? UIColor(red: dr, green: dg, blue: db, alpha: 1) : UIColor(red: lr, green: lg, blue: lb, alpha: 1)
        })
        #else
        self.init(nsColor: NSColor(name: nil) { appearance in
            appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
                ? NSColor(srgbRed: dr, green: dg, blue: db, alpha: 1) : NSColor(srgbRed: lr, green: lg, blue: lb, alpha: 1)
        })
        #endif
    }
}

/// "Cofre" field of the item editors: "Sem cofre" and every live cofre, each with its symbol.
struct GroupPicker: View {
    @Environment(VaultSession.self) private var session
    @Binding var selection: UUID?

    var body: some View {
        Picker("Cofre", selection: $selection) {
            Label("Sem cofre", systemImage: "tray").tag(UUID?.none)
            ForEach(session.groups) { group in
                Label(group.title, systemImage: GroupSymbol(stored: group.vaultGroup?.symbol ?? "").systemName)
                    .tag(UUID?.some(group.id))
            }
            // A group deleted on another device while editing: keep the tag valid.
            if let selection, !session.groups.contains(where: { $0.id == selection }) {
                Text("Cofre apagado").tag(UUID?.some(selection))
            }
        }
    }
}
