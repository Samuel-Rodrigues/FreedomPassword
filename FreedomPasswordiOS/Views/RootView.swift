import SwiftUI
import UIKit

/// Follows the vault: setup, unlock or the tabs. A cover hides everything when the app is not in front (so the
/// app switcher shows no secrets) and, if set, while the screen is being recorded or mirrored.
struct RootView: View {
    @Environment(VaultSession.self) private var session
    @Environment(\.scenePhase) private var scenePhase
    @AppStorage(SettingsKey.hideFromScreenCapture) private var hideWhenCaptured = true
    @State private var isCaptured = false

    var body: some View {
        content
            .overlay {
                if scenePhase != .active || (hideWhenCaptured && isCaptured) {
                    PrivacyCover(isCaptured: isCaptured && scenePhase == .active)
                }
            }
            .onReceive(NotificationCenter.default.publisher(for: UIScreen.capturedDidChangeNotification)) { _ in
                isCaptured = ScreenCapture.isActive
            }
            .onAppear { isCaptured = ScreenCapture.isActive }
    }

    @ViewBuilder
    private var content: some View {
        switch session.phase {
        case .loading:
            ProgressView()
        case .needsSetup:
            SetupFlow()
        case .locked:
            UnlockView()
        case .unlocked:
            MainTabView()
        case .failed(let message):
            ContentUnavailableView("Não foi possível abrir o cofre", systemImage: "exclamationmark.triangle",
                                   description: Text(message))
        }
    }
}

enum ScreenCapture {
    /// Recording, AirPlay mirroring or a capture app is showing this scene.
    static var isActive: Bool {
        UIApplication.shared.connectedScenes
            .compactMap { $0 as? UIWindowScene }
            .contains { $0.traitCollection.sceneCaptureState == .active }
    }
}

private struct PrivacyCover: View {
    let isCaptured: Bool

    var body: some View {
        ZStack {
            Color(uiColor: .systemBackground).ignoresSafeArea()
            VStack(spacing: Spacing.lg) {
                AppIconView(size: 80)
                if isCaptured {
                    Text("Oculto durante a gravação ou o espelhamento da tela")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.center)
                        .padding(.horizontal, Spacing.xxl)
                }
            }
        }
        .accessibilityElement(children: .combine)
        .accessibilityLabel(isCaptured ? "Freedom Password oculto durante a gravação da tela" : "Freedom Password")
    }
}
