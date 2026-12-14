import Observation
import UIKit
import UniformTypeIdentifiers

/// iOS clipboard: secrets are local to this iPhone (no Universal Clipboard) and expire by themselves, so they are
/// cleared even if the app is closed. Same interface as the Mac version.
@Observable
final class ClipboardManager {
    struct Feedback: Equatable {
        let message: String
        let secondsLeft: Int?
    }

    private(set) var feedback: Feedback?
    @ObservationIgnored private var task: Task<Void, Never>?

    func copy(_ value: String, message: String, isSecret: Bool, clearAfter: Int?) {
        let seconds = isSecret ? (clearAfter ?? 0) : 0
        var options: [UIPasteboard.OptionsKey: Any] = [.localOnly: isSecret]
        if seconds > 0 {
            options[.expirationDate] = Date.now.addingTimeInterval(TimeInterval(seconds))
        }
        UIPasteboard.general.setItems([[UTType.utf8PlainText.identifier: value]], options: options)

        task?.cancel()
        feedback = Feedback(message: message, secondsLeft: seconds > 0 ? seconds : nil)
        task = Task { [weak self] in
            if seconds > 0 {
                for remaining in stride(from: seconds - 1, through: 0, by: -1) {
                    try? await Task.sleep(for: .seconds(1))
                    guard !Task.isCancelled, let self else { return }
                    self.feedback = remaining == 0 ? nil : Feedback(message: message, secondsLeft: remaining)
                }
            } else {
                try? await Task.sleep(for: .seconds(2))
                guard !Task.isCancelled else { return }
                self?.feedback = nil
            }
        }
    }

    func dismissFeedback() {
        feedback = nil
    }
}
