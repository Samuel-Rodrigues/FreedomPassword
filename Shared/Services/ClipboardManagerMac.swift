#if os(macOS)
import AppKit
import Observation

/// Copies values from the vault. Secrets are marked concealed (clipboard managers skip them) and cleared after
/// a delay, but only if the clipboard still holds what we put there.
@Observable
final class ClipboardManager {
    struct Feedback: Equatable {
        let message: String
        /// Seconds until the clipboard is cleared; nil when it will not be.
        let secondsLeft: Int?
    }

    /// Marker types from nspasteboard.org, honored by the system and by clipboard history apps.
    static let concealedType = NSPasteboard.PasteboardType("org.nspasteboard.ConcealedType")
    /// "Do not keep this in any clipboard history."
    static let transientType = NSPasteboard.PasteboardType("org.nspasteboard.TransientType")

    private(set) var feedback: Feedback?

    @ObservationIgnored private let pasteboard: NSPasteboard
    @ObservationIgnored private let tick: Duration
    @ObservationIgnored private var ownChangeCount: Int?
    @ObservationIgnored private var task: Task<Void, Never>?

    init(pasteboard: NSPasteboard = .general, tick: Duration = .seconds(1)) {
        self.pasteboard = pasteboard
        self.tick = tick
    }

    /// - Parameters:
    ///   - message: feedback such as "Senha copiada".
    ///   - clearAfter: seconds before clearing; 0 or nil keeps the value.
    func copy(_ value: String, message: String, isSecret: Bool, clearAfter: Int?) {
        pasteboard.clearContents()
        pasteboard.setString(value, forType: .string)
        if isSecret {
            pasteboard.setData(Data(), forType: Self.concealedType)
            pasteboard.setData(Data(), forType: Self.transientType)
        }
        ownChangeCount = pasteboard.changeCount

        task?.cancel()
        let seconds = isSecret ? (clearAfter ?? 0) : 0
        if seconds > 0 {
            feedback = Feedback(message: message, secondsLeft: seconds)
            task = Task { [weak self, tick] in
                for remaining in stride(from: seconds - 1, through: 0, by: -1) {
                    try? await Task.sleep(for: tick)
                    guard !Task.isCancelled, let self else { return }
                    if remaining == 0 {
                        self.clearIfOwned()
                        self.feedback = nil
                    } else {
                        self.feedback = Feedback(message: message, secondsLeft: remaining)
                    }
                }
            }
        } else {
            feedback = Feedback(message: message, secondsLeft: nil)
            task = Task { [weak self, tick] in
                try? await Task.sleep(for: tick * 2)
                guard !Task.isCancelled else { return }
                self?.feedback = nil
            }
        }
    }

    /// Clears the clipboard if nobody replaced our value since we copied it.
    func clearIfOwned() {
        guard let ownChangeCount, pasteboard.changeCount == ownChangeCount else { return }
        pasteboard.clearContents()
        self.ownChangeCount = nil
    }

    func dismissFeedback() {
        feedback = nil
    }
}
#endif
