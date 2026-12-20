import FreedomCore
import SwiftUI

/// Five tabs (docs/DESIGN.md §12.2 and §20.2), each with its own navigation stack.
struct MainTabView: View {
    var body: some View {
        TabView {
            VaultListView()
                .tabItem { Label("Cofre", systemImage: "lock.shield") }
            MediaView()
                .tabItem { Label("Mídias", systemImage: ItemKind.mediaAlbum.symbolName) }
            NavigationStack { GeneratorView(mode: .copy) }
                .tabItem { Label("Gerador", systemImage: "wand.and.stars") }
            WatchtowerView()
                .tabItem { Label("Vigilância", systemImage: "exclamationmark.shield") }
            SettingsView()
                .tabItem { Label("Ajustes", systemImage: "gearshape") }
        }
    }
}

/// "Senha copiada — limpa em 58 s" above the tab bar, with a success haptic.
struct CopyToast: ViewModifier {
    @Environment(ClipboardManager.self) private var clipboard

    func body(content: Content) -> some View {
        content
            .overlay(alignment: .bottom) {
                if let feedback = clipboard.feedback {
                    HStack(spacing: Spacing.sm) {
                        Image(systemName: "checkmark.circle.fill").foregroundStyle(Color.fpSuccess)
                        Text(CopyFeedbackStrip.text(for: feedback))
                    }
                        .font(.subheadline)
                        .monospacedDigit()
                        .padding(.horizontal, Spacing.lg)
                        .frame(minHeight: 40)
                        .background(.regularMaterial, in: Capsule())
                        .padding(.bottom, Spacing.md)
                        .transition(.opacity)
                        .accessibilityElement(children: .combine)
                }
            }
            .animation(.easeOut(duration: 0.2), value: clipboard.feedback?.message)
            .sensoryFeedback(.success, trigger: clipboard.feedback?.message) { _, new in new != nil }
    }
}

extension View {
    func copyToast() -> some View { modifier(CopyToast()) }
}

/// 2FA code helpers shared by the list and the detail.
enum OneTimeCode {
    static func totp(of item: VaultItem) -> TOTP? {
        guard case .login(let login) = item.content, !login.oneTimePassword.isEmpty else { return nil }
        return try? TOTP(parsing: login.oneTimePassword)
    }

    /// "123456" → "123 456"; "12345678" → "1234 5678".
    static func grouped(_ code: String) -> String {
        let size = code.count == 8 ? 4 : 3
        var groups: [String] = []
        var rest = Substring(code)
        while !rest.isEmpty {
            groups.append(String(rest.prefix(size)))
            rest = rest.dropFirst(size)
        }
        return groups.joined(separator: " ")
    }
}
