import FreedomCore
import SwiftUI

struct FreedomPasswordApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate
    @State private var model = AppModel()

    var body: some Scene {
        Window("Freedom Password", id: "main") {
            RootView()
                .environment(model)
                .environment(model.session)
                .environment(model.clipboard)
                .environment(model.cloudSync)
                .environment(model.browser)
                .task { await model.start() }
        }
        .windowResizability(.contentSize)
        .commands { AppCommands(session: model.session, cloudSync: model.cloudSync) }

        Window("Gerador de senhas", id: PasswordGeneratorView.windowID) {
            PasswordGeneratorView(mode: .copy)
                .environment(model.clipboard)
                .overlay(alignment: .bottom) { CopyFeedbackStrip().environment(model.clipboard) }
        }
        .windowResizability(.contentSize)

        Window("Backup do cofre", id: BackupView.windowID) {
            BackupView()
                .environment(model.session)
        }
        .windowResizability(.contentSize)

        Window("Importar do 1Password", id: OnePasswordImportView.windowID) {
            OnePasswordImportView()
                .environment(model.session)
        }
        .windowResizability(.contentSize)

        Settings {
            SettingsView()
                .environment(model)
                .environment(model.session)
                .environment(model.clipboard)
                .environment(model.cloudSync)
        }
    }
}

/// Item actions published by the main window for the menu bar (see `MainView`).
struct ItemActions {
    var newItem: (ItemKind) -> Void
    var focusSearch: () -> Void
    var edit: (() -> Void)?
    var delete: (() -> Void)?
    var toggleFavorite: (() -> Void)?
    var copyPassword: (() -> Void)?
    var copyUsername: (() -> Void)?
    var copyOneTimeCode: (() -> Void)?
}

extension FocusedValues {
    @Entry var itemActions: ItemActions?
}

struct AppCommands: Commands {
    let session: VaultSession
    let cloudSync: CloudSync
    @FocusedValue(\.itemActions) private var actions
    @FocusedValue(\.browserActions) private var browser

    var body: some Commands {
        CommandGroup(replacing: .newItem) {
            ForEach(session.listedKinds, id: \.self) { kind in
                Button(kind.newItemTitle) { actions?.newItem(kind) }
                    .keyboardShortcut(kind == .login ? KeyboardShortcut("n") : nil)
                    .disabled(actions == nil)
            }
        }
        CommandGroup(after: .textEditing) {
            if let browser {
                Button("Buscar na página") { browser.find?() }
                    .keyboardShortcut("f")
                    .disabled(browser.find == nil)
                Button("Buscar no cofre") { actions?.focusSearch() }
                    .keyboardShortcut("f", modifiers: [.command, .shift])
            } else {
                Button("Buscar no cofre") { actions?.focusSearch() }
                    .keyboardShortcut("f")
                    .disabled(actions == nil)
            }
        }
        CommandMenu("Item") {
            Button("Editar") { actions?.edit?() }
                .keyboardShortcut("e")
                .disabled(actions?.edit == nil)
            Button("Favorito") { actions?.toggleFavorite?() }
                .disabled(actions?.toggleFavorite == nil)
            Divider()
            Button("Copiar senha") { actions?.copyPassword?() }
                .keyboardShortcut("c", modifiers: [.command, .shift])
                .disabled(actions?.copyPassword == nil)
            Button("Copiar usuário") { actions?.copyUsername?() }
                .keyboardShortcut("b")
                .disabled(actions?.copyUsername == nil)
            Button("Copiar código 2FA") { actions?.copyOneTimeCode?() }
                .keyboardShortcut("c", modifiers: [.command, .option])
                .disabled(actions?.copyOneTimeCode == nil)
            Divider()
            Button("Mover para a lixeira") { actions?.delete?() }
                .keyboardShortcut(.delete)
                .disabled(actions?.delete == nil)
        }
        // ⌘W closes the tab on screen, and the window when there is none.
        CommandGroup(replacing: .saveItem) {
            Button(browser?.closeTab == nil ? "Fechar" : "Fechar aba") {
                if let closeTab = browser?.closeTab { closeTab() } else { NSApp.keyWindow?.performClose(nil) }
            }
            .keyboardShortcut("w")
        }
        if !session.isHidden(.browser) {
            CommandMenu("Navegador") {
                Button("Nova aba") { browser?.newTab() }.keyboardShortcut("t").disabled(browser == nil)
                Button("Nova aba privada") { browser?.newPrivateTab() }
                    .keyboardShortcut("n", modifiers: [.command, .shift]).disabled(browser == nil)
                Button("Reabrir aba fechada") { browser?.reopenTab?() }
                    .keyboardShortcut("t", modifiers: [.command, .shift]).disabled(browser?.reopenTab == nil)
                Button("Abas fechadas…") { browser?.showClosed() }.disabled(browser == nil)
                Divider()
                Button("Ir para o endereço") { browser?.focusAddress() }
                    .keyboardShortcut("l", modifiers: [.command, .shift]).disabled(browser == nil)
                Button("Recarregar") { browser?.reload?() }.keyboardShortcut("r").disabled(browser?.reload == nil)
                Button("Voltar") { browser?.goBack?() }.keyboardShortcut("[").disabled(browser?.goBack == nil)
                Button("Avançar") { browser?.goForward?() }.keyboardShortcut("]").disabled(browser?.goForward == nil)
                Divider()
                Button("Logins deste site") { browser?.showLogins?() }
                    .keyboardShortcut("\\").disabled(browser?.showLogins == nil)
                Button("Adicionar ou remover favorito") { browser?.toggleFavorite?() }
                    .keyboardShortcut("d").disabled(browser?.toggleFavorite == nil)
            }
        }
        CommandMenu("Cofre") {
            Button("Bloquear") { session.lock() }
                .keyboardShortcut("l")
                .disabled(!session.isUnlocked)
            Button("Sincronizar agora") { Task { await cloudSync.syncNow() } }
                .disabled(!cloudSync.isRunning)
            Divider()
            OpenGeneratorButton()
        }
        CommandGroup(replacing: .importExport) {
            OpenImportButton(session: session)
            OpenBackupButton(session: session)
        }
    }
}

/// Opens the standalone generator window (works locked too: it does not touch the vault).
private struct OpenGeneratorButton: View {
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        Button("Gerador de senhas…") { openWindow(id: PasswordGeneratorView.windowID) }
            .keyboardShortcut("g", modifiers: [.command, .shift])
    }
}

/// Opens the 1Password import window (only with the vault unlocked).
private struct OpenImportButton: View {
    let session: VaultSession
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        Button("Importar do 1Password…") { openWindow(id: OnePasswordImportView.windowID) }
            .disabled(!session.isUnlocked)
    }
}

/// Opens the "Backup do cofre" window (export or restore; only with the vault unlocked).
private struct OpenBackupButton: View {
    let session: VaultSession
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        Button("Backup do cofre…") { openWindow(id: BackupView.windowID) }
            .disabled(!session.isUnlocked)
    }
}
