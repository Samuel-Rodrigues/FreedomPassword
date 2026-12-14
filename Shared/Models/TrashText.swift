import Foundation
import FreedomCore

/// "Apagado em 14 de dez. · sai em 29 dias" for trash rows.
nonisolated enum TrashText {
    static func short(_ item: VaultItem) -> String {
        let date = item.deletedAt?.formatted(.dateTime.day().month(.abbreviated)) ?? ""
        guard let days = Trash.daysLeft(for: item) else { return "Apagado em \(date)" }
        return "Apagado em \(date) · sai em \(days == 1 ? "1 dia" : "\(days) dias")"
    }
}
