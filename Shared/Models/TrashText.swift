import Foundation
import FreedomCore

/// Words about the time left in the trash.
nonisolated enum TrashText {
    /// "Apagado em 14 de dez. · faltam 29 dias".
    static func short(_ item: VaultItem) -> String {
        item.deletedAt.map(short) ?? "Apagado"
    }

    static func short(_ deletedAt: Date) -> String {
        "Apagado em \(deletedAt.formatted(.dateTime.day().month(.abbreviated))) · \(left(deletedAt))"
    }

    /// "faltam 12 dias", "falta 1 dia", "último dia".
    static func left(_ deletedAt: Date, now: Date = .now) -> String {
        switch Trash.daysLeft(since: deletedAt, now: now) {
        case 0: "último dia"
        case 1: "falta 1 dia"
        case let days: "faltam \(days) dias"
        }
    }

    /// "Lixeira por 60 dias".
    static let days = Int(Trash.retention / (24 * 60 * 60))
}
