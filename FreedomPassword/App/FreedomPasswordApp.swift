import FreedomCore
import SwiftUI

struct FreedomPasswordApp: App {
    @State private var model = AppModel()

    var body: some Scene {
        Window("Freedom Password", id: "main") {
            RootView()
                .environment(model.session)
                .environment(model.clipboard)
                .task { await model.start() }
        }
        .windowResizability(.contentSize)
        .commands { AppCommands(session: model.session) }

        Settings {
            SettingsView()
                .environment(model.session)
                .environment(model.clipboard)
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
}

extension FocusedValues {
    @Entry var itemActions: ItemActions?
}

struct AppCommands: Commands {
    let session: VaultSession
    @FocusedValue(\.itemActions) private var actions

    var body: some Commands {
        CommandGroup(replacing: .newItem) {
            ForEach(ItemKind.allCases, id: \.self) { kind in
                Button(kind.newItemTitle) { actions?.newItem(kind) }
                    .keyboardShortcut(kind == .login ? KeyboardShortcut("n") : nil)
                    .disabled(actions == nil)
            }
        }
        CommandGroup(after: .textEditing) {
            Button("Buscar no cofre") { actions?.focusSearch() }
                .keyboardShortcut("f")
                .disabled(actions == nil)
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
            Divider()
            Button("Excluir…") { actions?.delete?() }
                .keyboardShortcut(.delete)
                .disabled(actions?.delete == nil)
        }
        CommandMenu("Cofre") {
            Button("Bloquear") { session.lock() }
                .keyboardShortcut("l")
                .disabled(!session.isUnlocked)
        }
    }
}
