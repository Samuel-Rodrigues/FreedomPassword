import FreedomCore
import SwiftUI

/// Sidebar + filterable list + detail (docs/DESIGN.md §7.3).
struct MainView: View {
    @Environment(AppModel.self) private var model
    @Environment(VaultSession.self) private var session
    @Environment(ClipboardManager.self) private var clipboard

    @State private var sidebar: SidebarSelection? = .all
    @State private var selectedID: VaultItem.ID?
    @State private var search = ""
    @State private var isSearchFocused = false
    @AppStorage(SettingsKey.sortOrder) private var order: ItemSortOrder = .name
    @State private var editor: EditorRequest?
    @State private var pendingDelete: VaultItem?
    @State private var errorMessage: String?

    private var results: [VaultItem] {
        ItemQuery.results(session.items, selection: sidebar ?? .all, search: search, order: order, findings: session.findings)
    }

    private var selectedItem: VaultItem? { session.item(id: selectedID) }

    var body: some View {
        NavigationSplitView {
            SidebarView(selection: $sidebar)
                .navigationSplitViewColumnWidth(min: 190, ideal: 210, max: 280)
        } content: {
            ItemListView(
                items: results,
                selection: $selectedID,
                sidebar: sidebar ?? .all,
                search: search,
                order: $order,
                handler: handler,
                findings: session.findings
            )
            .navigationSplitViewColumnWidth(min: 260, ideal: 300, max: 420)
        } detail: {
            Group {
                if let item = selectedItem {
                    ItemDetailView(item: item, handler: handler)
                } else {
                    ContentUnavailableView(
                        "Nenhum item selecionado", systemImage: "lock.shield",
                        description: Text("Escolha um item na lista ou crie um novo com ⌘N."))
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .overlay(alignment: .bottom) { CopyFeedbackStrip() }
        }
        .modifier(SearchModifier(text: $search, isFocused: $isSearchFocused))
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                Menu {
                    ForEach(ItemKind.allCases, id: \.self) { kind in
                        Button {
                            editor = .new(kind)
                        } label: {
                            Label(kind.newItemTitle, systemImage: kind.symbolName)
                        }
                    }
                } label: {
                    Label("Novo item", systemImage: "plus")
                }
                .help("Novo item (⌘N)")
            }
        }
        .sheet(item: $editor) { request in
            ItemEditorView(request: request) { item in
                try session.save(item)
                selectedID = item.id
            }
        }
        .confirmationDialog(
            "Excluir “\(pendingDelete?.title ?? "")”?",
            isPresented: Binding(get: { pendingDelete != nil }, set: { if !$0 { pendingDelete = nil } }),
            titleVisibility: .visible,
            presenting: pendingDelete
        ) { item in
            Button("Excluir", role: .destructive) { delete(item) }
            Button("Cancelar", role: .cancel) {}
        } message: { _ in
            Text("O item sai do cofre. Os backups anteriores ainda o têm.")
        }
        .alert("Não foi possível salvar", isPresented: Binding(get: { errorMessage != nil }, set: { if !$0 { errorMessage = nil } })) {
            Button("OK") {}
        } message: {
            Text(errorMessage ?? "")
        }
        .focusedSceneValue(\.itemActions, actions)
        .task {
            #if DEBUG
            // Screenshots: `-debugSelectItem <title>` selects that item (after the demo vault fills in).
            if let title = UserDefaults.standard.string(forKey: "debugSelectItem") {
                try? await Task.sleep(for: .seconds(1))
                selectedID = session.items.first { $0.title == title }?.id
            }
            #endif
        }
        .onChange(of: sidebar) { _, _ in
            if let selectedID, !results.contains(where: { $0.id == selectedID }) { self.selectedID = nil }
        }
        .onChange(of: session.items) { _, items in
            if let selectedID, !items.contains(where: { $0.id == selectedID }) { self.selectedID = nil }
        }
    }

    // MARK: - Actions

    private var handler: ItemHandler {
        let gate = model.confirmationGate
        return ItemHandler(
            new: { editor = .new($0) },
            edit: { item in gate.perform(for: item, reason: "editar “\(item.title)”") { editor = .edit(item) } },
            delete: { pendingDelete = $0 },
            toggleFavorite: { item in perform { try session.toggleFavorite(id: item.id) } },
            copyPassword: { item in
                if case .login(let login) = item.content, !login.password.isEmpty {
                    gate.perform(for: item, reason: "copiar a senha de “\(item.title)”") {
                        copy(login.password, message: "Senha copiada", isSecret: true)
                    }
                }
            },
            copyUsername: { item in
                if case .login(let login) = item.content, !login.username.isEmpty {
                    copy(login.username, message: "Usuário copiado", isSecret: false)
                }
            },
            copyField: { value, message, isSecret in copy(value, message: message, isSecret: isSecret) },
            copyOneTimeCode: { item in
                if let totp = Self.oneTimePassword(of: item) {
                    gate.perform(for: item, reason: "copiar o código 2FA de “\(item.title)”") {
                        copy(totp.code(at: .now), message: "Código copiado", isSecret: true)
                    }
                }
            },
            guarded: { item, reason, action in gate.perform(for: item, reason: reason, action) }
        )
    }

    /// Menu bar commands for the selected item.
    private var actions: ItemActions {
        let handler = handler
        let item = selectedItem
        let login: LoginItem? = if case .login(let login) = item?.content { login } else { nil }
        return ItemActions(
            newItem: handler.new,
            focusSearch: { isSearchFocused = true },
            edit: item.map { item in { handler.edit(item) } },
            delete: item.map { item in { handler.delete(item) } },
            toggleFavorite: item.map { item in { handler.toggleFavorite(item) } },
            copyPassword: login?.password.isEmpty == false ? item.map { item in { handler.copyPassword(item) } } : nil,
            copyUsername: login?.username.isEmpty == false ? item.map { item in { handler.copyUsername(item) } } : nil,
            copyOneTimeCode: item.flatMap { Self.oneTimePassword(of: $0) == nil ? nil : $0 }.map { item in
                { handler.copyOneTimeCode(item) }
            }
        )
    }

    static func oneTimePassword(of item: VaultItem) -> TOTP? {
        guard case .login(let login) = item.content, !login.oneTimePassword.isEmpty else { return nil }
        return try? TOTP(parsing: login.oneTimePassword)
    }

    private func copy(_ value: String, message: String, isSecret: Bool) {
        let seconds = UserDefaults.standard.integer(forKey: SettingsKey.clipboardClearSeconds)
        clipboard.copy(value, message: message, isSecret: isSecret, clearAfter: seconds)
    }

    private func delete(_ item: VaultItem) {
        perform { try session.delete(id: item.id) }
        if selectedID == item.id { selectedID = nil }
    }

    private func perform(_ action: () throws -> Void) {
        do {
            try action()
        } catch {
            errorMessage = error.localizedDescription
        }
    }
}

/// What the list, the detail pane and the menus can do to an item.
struct ItemHandler {
    var new: (ItemKind) -> Void
    var edit: (VaultItem) -> Void
    var delete: (VaultItem) -> Void
    var toggleFavorite: (VaultItem) -> Void
    var copyPassword: (VaultItem) -> Void
    var copyUsername: (VaultItem) -> Void
    /// Any field: value, feedback message, whether it is secret (concealed and cleared later).
    var copyField: (String, String, Bool) -> Void
    var copyOneTimeCode: (VaultItem) -> Void
    /// Runs the action, after Touch ID / Mac password if the item is sensitive. (item, reason, action)
    var guarded: (VaultItem, String, @escaping @MainActor () -> Void) -> Void
}

enum EditorRequest: Identifiable {
    case new(ItemKind)
    case edit(VaultItem)

    var id: String {
        switch self {
        case .new(let kind): "new-\(kind.rawValue)"
        case .edit(let item): item.id.uuidString
        }
    }
}

/// `.searchable` in the sidebar; `isPresented` lets ⌘F put the cursor in it.
private struct SearchModifier: ViewModifier {
    @Binding var text: String
    @Binding var isFocused: Bool

    func body(content: Content) -> some View {
        content.searchable(text: $text, isPresented: $isFocused, placement: .sidebar, prompt: "Buscar")
    }
}
