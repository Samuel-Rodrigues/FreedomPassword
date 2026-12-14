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
        return Outcome(item: winner, needsUpload: winner != remote)
    }
}
