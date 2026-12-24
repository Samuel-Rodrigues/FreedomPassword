import Foundation
import FreedomCore

/// Conflict rule (docs/PLANO.md §3): the newer `modifiedAt` wins (a tie goes to the server); the losing login's
/// password goes to the winner's history, so nothing typed is lost.
nonisolated enum SyncMerge {
    struct Outcome: Equatable {
        var item: VaultItem
        /// The result differs from what the server has: send it back.
        var needsUpload: Bool
    }

    static func resolve(local: VaultItem, remote: VaultItem) -> Outcome {
        let localWins = local.modifiedAt > remote.modifiedAt
        var winner = localWins ? local : remote
        let loser = localWins ? remote : local
        if case .login(var kept) = winner.content, case .login(let lost) = loser.content {
            var candidates = lost.passwordHistory
            if !lost.password.isEmpty {
                candidates.append(PasswordHistoryEntry(password: lost.password, replacedAt: loser.modifiedAt))
            }
            var history = kept.passwordHistory
            for entry in candidates where entry.password != kept.password
                && !history.contains(where: { $0.password == entry.password }) {
                history.append(entry)
            }
            history.sort { $0.replacedAt > $1.replacedAt }
            kept.passwordHistory = Array(history.prefix(LoginItem.historyLimit))
            winner.content = .login(kept)
        }
        // Photos added to one album on two devices: keep both sets. A photo deleted for good on one side may come back,
        // which is better than losing one that was just added.
        if winner.kind == .mediaAlbum, loser.kind == .mediaAlbum {
            let known = Set(winner.storedAttachments.map(\.id))
            winner.attachments += loser.attachments.filter { !known.contains($0.id) }
        }
        // What one side sent to the item's trash stays there, unless the winner still uses it or restored it.
        let stored = Set(winner.storedAttachments.map(\.id))
        winner.trashedAttachments += loser.trashedAttachments.filter { !stored.contains($0.id) }
        if case .login(var kept) = winner.content, case .login(let lost) = loser.content {
            let known = Set(kept.passkeys.map(\.credentialID) + kept.trashedPasskeys.map(\.id))
            kept.trashedPasskeys += lost.trashedPasskeys.filter { !known.contains($0.id) }
            winner.content = .login(kept)
        }
        // Tabs and favorites: entry by entry, so a tab opened here and another closed there both count.
        if case .browser(let mine) = winner.content, case .browser(let theirs) = loser.content {
            winner.content = .browser(mine.merged(with: theirs))
        }
        return Outcome(item: winner, needsUpload: winner != remote)
    }
}
