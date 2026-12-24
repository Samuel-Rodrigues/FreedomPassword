#if canImport(AppKit)
import AppKit
#endif
import FreedomCore
import SwiftUI

// Design tokens (docs/DESIGN.md §2, §4). Colors come from the asset catalog; no hex in views.
extension Color {
    // The asset itself, not `accentColor` (which follows the current `.tint`).
    static let fpAccent = Color("AccentColor")
}

enum Spacing {
    static let xs: CGFloat = 4
    static let sm: CGFloat = 8
    static let md: CGFloat = 12
    static let lg: CGFloat = 16
    static let xl: CGFloat = 24
    static let xxl: CGFloat = 32
}

enum Radius {
    static let field: CGFloat = 6
    static let block: CGFloat = 10
}

/// The app icon, for the wizard and unlock screens.
struct AppIconView: View {
    var size: CGFloat

    var body: some View {
        icon
            .resizable()
            .frame(width: size, height: size)
            .accessibilityHidden(true)
    }

    private var icon: Image {
        #if os(macOS)
        // The AutoFill extension has the artwork in its catalog; the app uses its own icon.
        Image(nsImage: NSImage(named: "AppIconImage") ?? NSApplication.shared.applicationIconImage)
        #else
        Image("AppIconImage") // same artwork as the app icon, in the iOS asset catalog
        #endif
    }
}

/// Secure field with a show/hide button. Paste and password-manager fill work as in any field.
struct PasswordField: View {
    let title: String
    @Binding var text: String
    var prompt: String? = nil
    /// iPhone only: draw its own rounded background (outside a Form). In a Form the row is the field.
    var boxed = false
    @State private var isRevealed = false

    var body: some View {
        HStack(spacing: Spacing.sm) {
            Group {
                if isRevealed {
                    TextField(title, text: $text, prompt: prompt.map { Text($0) })
                        .font(.body.monospaced())
                } else {
                    SecureField(title, text: $text, prompt: prompt.map { Text($0) })
                }
            }
            #if os(macOS)
            .textFieldStyle(.roundedBorder)
            #else
            .textFieldStyle(.plain)
            .textInputAutocapitalization(.never)
            #endif
            .labelsHidden()
            .accessibilityLabel(title)
            .autocorrectionDisabled()

            Button {
                isRevealed.toggle()
            } label: {
                Image(systemName: isRevealed ? "eye.slash" : "eye")
                    #if os(macOS)
                    .frame(width: 20)
                    #else
                    .frame(width: 44, height: 44)
                    .contentShape(Rectangle())
                    #endif
            }
            .buttonStyle(.borderless)
            .help(isRevealed ? "Ocultar senha" : "Mostrar senha")
            .accessibilityLabel(isRevealed ? "Ocultar senha" : "Mostrar senha")
        }
        #if os(iOS)
        .padding(.leading, boxed ? Spacing.md : 0)
        .background {
            if boxed {
                RoundedRectangle(cornerRadius: 10).fill(Color(uiColor: .secondarySystemBackground))
            }
        }
        #endif
    }
}

/// Four segments plus a text label; color is never the only signal.
struct StrengthMeter: View {
    let level: PasswordStrength.Level?
    var detail: String?

    init(strength: PasswordStrength) {
        level = strength.level
        detail = strength.hint
    }

    init(level: PasswordStrength.Level?, detail: String?) {
        self.level = level
        self.detail = detail
    }

    var body: some View {
        HStack(spacing: Spacing.sm) {
            HStack(spacing: 3) {
                ForEach(1...4, id: \.self) { segment in
                    Capsule()
                        .fill(segment <= (level?.rawValue ?? 0) ? color : Color.secondary.opacity(0.25))
                        .frame(width: 28, height: 5)
                }
            }
            .accessibilityHidden(true)
            if let level {
                Text(level.label).font(.callout.weight(.medium)).foregroundStyle(color)
                if let detail {
                    Text("· \(detail)").font(.callout).foregroundStyle(.secondary)
                }
            }
        }
        .accessibilityElement(children: .combine)
        .accessibilityLabel(level.map { "Força da senha: \($0.label)" } ?? "Força da senha")
    }

    private var color: Color {
        switch level {
        case .weak: .fpDanger
        case .fair: .fpWarning
        case .good, .strong: .fpSuccess
        case nil: .secondary
        }
    }
}

/// Error next to the field that caused it; it stays until fixed.
struct InlineError: View {
    let message: String

    var body: some View {
        Label(message, systemImage: "exclamationmark.triangle")
            .font(.callout)
            .foregroundStyle(Color.fpDanger)
            .lineLimit(4)
    }
}

/// Field label above its control (labels are always visible, never placeholder-only).
struct FieldLabel: View {
    let text: String

    var body: some View {
        Text(text).font(.caption).foregroundStyle(.secondary)
    }
}

/// Revealed secret in SF Mono: digits and symbols in their own colors so 0/O and l/1 read apart.
struct SecretText: View {
    let value: String

    var body: some View {
        Text(Self.styled(value))
            .font(.body.monospaced())
            .textSelection(.enabled)
    }

    static func styled(_ value: String) -> AttributedString {
        var result = AttributedString()
        for character in value {
            var piece = AttributedString(String(character))
            if character.isNumber {
                piece.foregroundColor = .fpAccentText
            } else if !character.isLetter {
                piece.foregroundColor = .fpWarning
            }
            result += piece
        }
        return result
    }
}

/// Item kind icon: SF Symbol inside a tinted rounded square.
struct ItemIcon: View {
    let kind: ItemKind
    var size: CGFloat = 28

    var body: some View {
        Image(systemName: kind.symbolName)
            .font(.system(size: size * 0.5))
            .foregroundStyle(tint)
            .frame(width: size, height: size)
            .background(tint.opacity(0.15), in: RoundedRectangle(cornerRadius: size * 0.22))
            .accessibilityHidden(true)
    }

    private var tint: Color {
        switch kind {
        case .login: .blue
        case .secureNote: .yellow
        case .card: .green
        case .vaultGroup: .gray
        case .mediaAlbum: .pink
        case .document: .teal
        case .browser: .blue
        case .menuLock: .gray
        }
    }
}

/// "✓ Senha copiada — limpa em 60 s" at the bottom of the detail pane.
struct CopyFeedbackStrip: View {
    @Environment(ClipboardManager.self) private var clipboard
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        VStack {
            if let feedback = clipboard.feedback {
                HStack(spacing: Spacing.sm) {
                    Image(systemName: "checkmark.circle.fill").foregroundStyle(Color.fpSuccess)
                    Text(Self.text(for: feedback))
                        .monospacedDigit()
                }
                .font(.callout)
                .padding(.horizontal, Spacing.lg)
                .padding(.vertical, Spacing.sm)
                .background(.regularMaterial, in: Capsule())
                .overlay(Capsule().strokeBorder(.separator))
                .padding(.bottom, Spacing.lg)
                .transition(reduceMotion ? .opacity : .move(edge: .bottom).combined(with: .opacity))
                .accessibilityElement(children: .combine)
            }
        }
        .animation(.easeOut(duration: 0.2), value: clipboard.feedback?.message)
    }

    static func text(for feedback: ClipboardManager.Feedback) -> String {
        guard let seconds = feedback.secondsLeft else { return feedback.message }
        return "\(feedback.message) — limpa em \(seconds) s"
    }
}

/// Passkey icon (docs/DESIGN.md §17): person with a key, violet, distinct from the blue of logins.
struct PasskeyBadge: View {
    var size: CGFloat = 28

    var body: some View {
        Image(systemName: "person.badge.key.fill")
            .font(.system(size: size * 0.5))
            .foregroundStyle(Self.tint)
            .frame(width: size, height: size)
            .background(Self.tint.opacity(0.14), in: RoundedRectangle(cornerRadius: size * 0.25))
            .accessibilityHidden(true)
    }

    static let tint = Color(red: 0.49, green: 0.30, blue: 0.93)
}

extension VaultItem {
    /// Login with at least one passkey (list marker).
    var hasPasskey: Bool {
        if case .login(let login) = content { !login.passkeys.isEmpty } else { false }
    }
}
