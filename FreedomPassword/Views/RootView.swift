import SwiftUI

/// One window whose content follows the vault: wizard, unlock, or the vault itself.
/// While locked nothing from the vault is drawn.
struct RootView: View {
    @Environment(VaultSession.self) private var session

    static let compactSize = CGSize(width: 560, height: 560)

    var body: some View {
        switch session.phase {
        case .loading:
            ProgressView()
                .frame(width: Self.compactSize.width, height: Self.compactSize.height)
        case .needsSetup:
            SetupWizardView()
                .frame(width: Self.compactSize.width, height: Self.compactSize.height)
        case .locked:
            UnlockView()
                .frame(width: Self.compactSize.width, height: Self.compactSize.height)
        case .unlocked:
            MainView()
                .frame(minWidth: 900, idealWidth: 1100, minHeight: 560, idealHeight: 700)
                #if DEBUG
                .modifier(DebugOpenImport())
                #endif
        case .failed(let message):
            ContentUnavailableView {
                Label("Não foi possível abrir o cofre", systemImage: "exclamationmark.triangle")
            } description: {
                Text(message)
            } actions: {
                Button("Mostrar no Finder") {
                    NSWorkspace.shared.activateFileViewerSelecting([session.storage.location.vaultURL])
                }
            }
            .frame(width: Self.compactSize.width, height: Self.compactSize.height)
        }
    }
}

#if DEBUG
/// Debug only: `-debugImportFile <path>` opens the import window on that file (for screenshots and checks).
private struct DebugOpenImport: ViewModifier {
    @Environment(\.openWindow) private var openWindow

    func body(content: Content) -> some View {
        content.task {
            if UserDefaults.standard.string(forKey: OnePasswordImportView.debugFileKey) != nil {
                openWindow(id: OnePasswordImportView.windowID)
            }
        }
    }
}
#endif
