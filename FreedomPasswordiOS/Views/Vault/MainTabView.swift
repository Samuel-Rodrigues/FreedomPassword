import FreedomCore
import SwiftUI

/// Five tabs (docs/DESIGN.md §12.2, §20.2 and §22.1): the most that fits. The generator is in the vault's "+" menu.
/// Locked menus have no tab until their password is typed in Buscar (§23).
struct MainTabView: View {
    @Environment(VaultSession.self) private var session
    @State private var selection = Self.initialTab

    private static var initialTab: MainTab {
        #if DEBUG
        if UserDefaults.standard.bool(forKey: "debugShowBrowser") { return .browser }
        #endif
        return .vault
    }

    private var tabs: [MainTab] {
        MainTab.allCases.filter { tab in
            switch tab {
            case .browser: !session.isHidden(.browser)
            case .media: !session.isHidden(.media)
            case .vault, .watchtower, .settings: true
            }
        }
    }

    var body: some View {
        TabBar(tabs: tabs, selection: $selection).ignoresSafeArea()
    }
}

enum MainTab: CaseIterable {
    case vault, browser, media, watchtower, settings

    var title: String {
        switch self {
        case .vault: "Cofre"
        case .browser: "Navegador"
        case .media: "Mídias"
        case .watchtower: "Vigilância"
        case .settings: "Ajustes"
        }
    }

    var symbolName: String {
        switch self {
        case .vault: "lock.shield.fill"
        case .browser: ItemKind.browser.symbolName
        case .media: "photo.fill.on.rectangle.fill" // the angled one has no filled version before iOS 18
        case .watchtower: "exclamationmark.shield.fill"
        case .settings: "gearshape.fill"
        }
    }

    @ViewBuilder var content: some View {
        switch self {
        case .vault: VaultListView()
        case .browser: BrowserGate { BrowserView() }
        case .media: MediaView()
        case .watchtower: WatchtowerView()
        case .settings: SettingsView()
        }
    }
}

/// The system's tab bar, with one screen kept per tab. SwiftUI's `TabView` reuses them by position (iOS 17), so a tab that
/// comes or goes left another one blank; here an edit in progress in the vault also survives the menus closing.
private struct TabBar: UIViewControllerRepresentable {
    let tabs: [MainTab]
    @Binding var selection: MainTab
    @Environment(AppModel.self) private var model

    func makeCoordinator() -> Coordinator { Coordinator(selection: $selection) }

    func makeUIViewController(context: Context) -> UITabBarController {
        let controller = UITabBarController()
        controller.delegate = context.coordinator
        controller.tabBar.tintColor = UIColor(Color.fpAccentText)
        return controller
    }

    func updateUIViewController(_ controller: UITabBarController, context: Context) {
        let coordinator = context.coordinator
        coordinator.selection = $selection
        let current = coordinator.shown.contains(selection) ? selection : .vault
        if !tabs.contains(current), controller.presentedViewController != nil {
            controller.dismiss(animated: false) // a photo or a sheet over the tab that goes away
        }
        // A hidden menu keeps nothing: it starts over when it comes back.
        coordinator.screens = coordinator.screens.filter { tabs.contains($0.key) }
        for tab in tabs {
            // One by one: copying the whole environment (`\.self`) leaves the screens out of VoiceOver on iOS 27.
            let root = AnyView(tab.content
                .environment(model)
                .environment(model.session)
                .environment(model.clipboard)
                .environment(model.cloudSync)
                .environment(model.browser)
                .environment(\.scenePhase, context.environment.scenePhase)
                .tint(Color.fpAccentText))
            if let screen = coordinator.screens[tab] {
                screen.rootView = root
            } else {
                let screen = UIHostingController(rootView: root)
                screen.tabBarItem = UITabBarItem(title: tab.title, image: UIImage(systemName: tab.symbolName), selectedImage: nil)
                coordinator.screens[tab] = screen
            }
        }
        if coordinator.shown != tabs {
            coordinator.shown = tabs
            controller.setViewControllers(tabs.compactMap { coordinator.screens[$0] }, animated: false)
        }
        let target = tabs.contains(selection) ? selection : .vault
        if controller.selectedViewController !== coordinator.screens[target] {
            controller.selectedViewController = coordinator.screens[target]
        }
        if target != selection {
            Task { @MainActor in coordinator.selection.wrappedValue = target }
        }
    }

    final class Coordinator: NSObject, UITabBarControllerDelegate {
        var selection: Binding<MainTab>
        var screens: [MainTab: UIHostingController<AnyView>] = [:]
        var shown: [MainTab] = []

        init(selection: Binding<MainTab>) { self.selection = selection }

        func tabBarController(_ controller: UITabBarController, didSelect screen: UIViewController) {
            if let tab = screens.first(where: { $0.value === screen })?.key { selection.wrappedValue = tab }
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
