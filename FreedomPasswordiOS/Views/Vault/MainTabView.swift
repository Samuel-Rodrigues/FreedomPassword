import FreedomCore
import SwiftUI

/// Five tabs (docs/DESIGN.md §12.2, §20.2 and §22.1): the most that fits. The generator is in the vault's "+" menu.
struct MainTabView: View {
    @State private var selection = Self.initialTab

    private static var initialTab: String {
        #if DEBUG
        if UserDefaults.standard.bool(forKey: "debugShowBrowser") { return "browser" }
        #endif
        return "vault"
    }

    var body: some View {
        TabView(selection: $selection) {
            VaultListView()
                .tabItem { Label("Cofre", systemImage: "lock.shield") }
                .tag("vault")
            BrowserGate { BrowserView() }
                .tabItem { Label("Navegador", systemImage: ItemKind.browser.symbolName) }
                .tag("browser")
            MediaView()
                .tabItem { Label("Mídias", systemImage: ItemKind.mediaAlbum.symbolName) }
                .tag("media")
            WatchtowerView()
                .tabItem { Label("Vigilância", systemImage: "exclamationmark.shield") }
                .tag("watchtower")
            SettingsView()
                .tabItem { Label("Ajustes", systemImage: "gearshape") }
                .tag("settings")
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
