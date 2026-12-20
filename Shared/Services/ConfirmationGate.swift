import Foundation
import FreedomCore
import LocalAuthentication

/// Asks for Touch ID (or the Mac's login password) before secrets of a sensitive item are shown, copied or edited.
/// One confirmation covers that item for a short grace period, so revealing and then copying asks once.
@MainActor
final class ConfirmationGate {
    static let gracePeriod: TimeInterval = 30

    private var confirmedItem: UUID?
    private var confirmedAt = Date.distantPast
    private let authenticate: @MainActor (String) async -> Bool

    init(authenticate: (@MainActor (String) async -> Bool)? = nil) {
        self.authenticate = authenticate ?? ConfirmationGate.systemAuthentication
    }

    /// Runs `action` right away for ordinary items; for sensitive ones, after a successful confirmation.
    func perform(for item: VaultItem, reason: String, now: Date = .now, _ action: @escaping @MainActor () -> Void) {
        guard item.requiresConfirmation, !isConfirmed(item.id, now: now) else {
            action()
            return
        }
        Task {
            guard await authenticate(reason) else { return }
            confirmedItem = item.id
            confirmedAt = .now
            action()
        }
    }

    /// The same check, awaited: true when the action may go ahead.
    func confirm(for item: VaultItem, reason: String, now: Date = .now) async -> Bool {
        guard item.requiresConfirmation, !isConfirmed(item.id, now: now) else { return true }
        guard await authenticate(reason) else { return false }
        confirmedItem = item.id
        confirmedAt = .now
        return true
    }

    /// One confirmation for something that covers several sensitive items (the gallery).
    func confirmOnce(reason: String) async -> Bool { await authenticate(reason) }

    func isConfirmed(_ id: UUID, now: Date = .now) -> Bool {
        confirmedItem == id && now.timeIntervalSince(confirmedAt) < Self.gracePeriod
    }

    /// Locking forgets the confirmation.
    func reset() {
        confirmedItem = nil
        confirmedAt = .distantPast
    }

    private static func systemAuthentication(_ reason: String) async -> Bool {
        let context = LAContext()
        do {
            return try await context.evaluatePolicy(.deviceOwnerAuthentication, localizedReason: reason)
        } catch {
            return false
        }
    }
}
