import Foundation

/// What a backup (a copy of `cofre.fpvault`) would bring back into the current vault. Only items that are no longer
/// in the vault come back; items still there keep their current version, and items in "Itens apagados" are
/// restored from the trash instead.
public struct BackupRestorePlan: Sendable, Equatable {
    /// Live in the backup and missing from the vault: these get restored.
    public var missing: [VaultItem]
    /// Still in the vault (possibly edited since): left as they are.
    public var stillInVault: Int
    /// In the vault's trash now: restore them from "Itens apagados".
    public var inTrash: Int

    public init(backup: [VaultItem], current: [VaultItem]) {
        let byID = Dictionary(current.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        var missing: [VaultItem] = []
        var still = 0
        var trash = 0
        for item in backup where !item.isInTrash && item.kind != .browser {
            if let here = byID[item.id] {
                if here.isInTrash { trash += 1 } else { still += 1 }
            } else {
                missing.append(item)
            }
        }
        self.missing = missing.sorted { $0.title.localizedStandardCompare($1.title) == .orderedAscending }
        stillInVault = still
        inTrash = trash
    }
}
