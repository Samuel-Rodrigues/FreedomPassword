import FreedomCore
import SwiftUI

/// Sidebar + filterable list + detail (docs/DESIGN.md §7.3).
struct MainView: View {
    @Environment(AppModel.self) private var model
    @Environment(VaultSession.self) private var session
    @Environment(ClipboardManager.self) private var clipboard

    @State private var sidebar: SidebarSelection? = .all
    /// ⌘/⇧ click selects several items (to move them to a cofre); the detail shows one item at a time.
    @State private var selection: Set<VaultItem.ID> = []
    @State private var groupEditor: GroupEditorRequest?
    @State private var showGroupManager = false
    @State private var search = ""
    @State private var isSearchFocused = false
    @AppStorage(SettingsKey.sortOrder) private var order: ItemSortOrder = .name
    @AppStorage("mediaMode") private var mediaMode: MediaMode = .albums
    @State private var editor: EditorRequest?
    @State private var pendingDelete: VaultItem?
    @State private var confirmEmptyTrash = false
    @State private var pendingPasskeyDelete: (item: VaultItem, passkey: PasskeyCredential)?
    @State private var errorMessage: String?

    private var results: [VaultItem] {
        if sidebar == .trash {
            return ItemQuery.results(session.trashedItems, selection: .trash, search: search, order: .modified)
                .sorted { ($0.deletedAt ?? .distantPast) > ($1.deletedAt ?? .distantPast) }
        }
        return ItemQuery.results(session.scopedItems, selection: sidebar ?? .all, search: search, order: order,
                                 findings: session.findings)
    }

    /// Mídias chosen but closed: the master password screen takes the place of the list and the detail.
    private var mediaLocked: Bool { sidebar == .kind(.mediaAlbum) && !session.mediaIsOpen }
    /// The browser takes the place of the list and the detail too.
    private var showsBrowser: Bool { sidebar == .browser }
    private var showsGallery: Bool { sidebar == .kind(.mediaAlbum) && mediaMode == .gallery }
    /// Nothing is selected while the gallery hides the list, so menu commands cannot reach an album out of sight.
    private var selectedID: VaultItem.ID? { !showsGallery && !mediaLocked && !showsBrowser && selection.count == 1 ? selection.first : nil }
    private var selectedItem: VaultItem? { session.item(id: selectedID) }

    private func select(_ id: VaultItem.ID?) {
        selection = id.map { [$0] } ?? []
    }

    var body: some View {
        Group {
            if showsBrowser {
                NavigationSplitView {
                    sidebarColumn
                } detail: {
                    BrowserGate { BrowserView() }.navigationTitle("Navegador")
                }
            } else if showsGallery || mediaLocked {
                // Two columns: the gallery takes the place of the list and the detail (docs/DESIGN.md §20.2).
                NavigationSplitView {
                    sidebarColumn
                } detail: {
                    if mediaLocked {
                        MediaLockView().navigationTitle("Mídias")
                    } else {
                        MediaGalleryView(search: search)
                    }
                }
            } else {
                threeColumns
            }
        }
        .modifier(SearchModifier(text: $search, isFocused: $isSearchFocused))
        .toolbar {
            if sidebar == .kind(.mediaAlbum) && !mediaLocked {
                ToolbarItem {
                    Button { session.closeMedia() } label: { Label("Trancar Mídias", systemImage: "lock") }
                        .help("Trancar as Mídias: abrir de novo pede a senha mestra")
                }
                ToolbarItem {
                    Picker("Ver como", selection: $mediaMode) {
                        ForEach(MediaMode.allCases, id: \.self) { Text($0.title).tag($0) }
                    }
                    .pickerStyle(.segmented)
                    .help("Ver as mídias por álbum ou todas juntas")
                }
            }
            if !showsBrowser {
                ToolbarItem(placement: .primaryAction) {
                    Menu {
                        ForEach(session.listedKinds, id: \.self) { kind in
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
        }
        .sheet(item: $editor) { request in
            ItemEditorView(request: request) { item in
                try session.save(item)
                if item.kind == .mediaAlbum { mediaMode = .albums } // show the new album, not the gallery
                select(item.id)
            }
        }
        .confirmationDialog(
            "Apagar “\(pendingDelete?.title ?? "")” de vez?",
            isPresented: Binding(get: { pendingDelete != nil }, set: { if !$0 { pendingDelete = nil } }),
            titleVisibility: .visible,
            presenting: pendingDelete
        ) { item in
            Button("Apagar de vez", role: .destructive) { deletePermanently(item) }
            Button("Cancelar", role: .cancel) {}
        } message: { _ in
            Text("O item sai do cofre em todos os aparelhos e não pode ser restaurado. Os backups anteriores ainda o têm.")
        }
        .confirmationDialog(
            "Apagar a passkey de \(pendingPasskeyDelete?.passkey.relyingPartyID ?? "")?",
            isPresented: Binding(get: { pendingPasskeyDelete != nil }, set: { if !$0 { pendingPasskeyDelete = nil } }),
            titleVisibility: .visible
        ) {
            Button("Apagar passkey", role: .destructive) {
                if let pending = pendingPasskeyDelete {
                    perform { try session.deletePasskey(itemID: pending.item.id, credentialID: pending.passkey.credentialID) }
                }
            }
            Button("Cancelar", role: .cancel) {}
        } message: {
            Text("Você não vai mais conseguir entrar com ela. Remova a passkey também na sua conta do site.")
        }
        .confirmationDialog(
            "Esvaziar Itens apagados?",
            isPresented: $confirmEmptyTrash,
            titleVisibility: .visible
        ) {
            Button("Apagar \(session.trashedItems.count) \(session.trashedItems.count == 1 ? "item" : "itens") de vez", role: .destructive) {
                perform { try session.emptyTrash() }
                select(nil)
            }
            Button("Cancelar", role: .cancel) {}
        } message: {
            Text("Os itens saem do cofre em todos os aparelhos e não podem ser restaurados.")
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
            if UserDefaults.standard.bool(forKey: "debugShowMedia") { sidebar = .kind(.mediaAlbum) }
            if UserDefaults.standard.bool(forKey: "debugShowBrowser") { sidebar = .browser }
            if UserDefaults.standard.bool(forKey: "debugShowDocuments") { sidebar = .kind(.document) }
            if UserDefaults.standard.bool(forKey: "debugNewDocument") { editor = .new(.document) }
            if let title = UserDefaults.standard.string(forKey: "debugSelectItem") {
                try? await Task.sleep(for: .seconds(1))
                select(session.items.first { $0.title == title }?.id)
            }
            #endif
        }
        .onChange(of: sidebar) { _, _ in dropHiddenSelection() }
        // Searching the vault from the browser shows the results.
        .onChange(of: search) { _, text in if showsBrowser && !text.isEmpty { sidebar = .all } }
        .onChange(of: session.allItems) { _, _ in dropHiddenSelection() }
        .onChange(of: session.isHidden(.media)) { _, hidden in if hidden { leaveAlbums() } }
        .onChange(of: session.isHidden(.browser)) { _, hidden in if hidden && showsBrowser { sidebar = .all } }
        .menusVisibleNotice()
        .onChange(of: session.scope) { _, _ in dropHiddenSelection() }
        .sheet(item: $groupEditor) { request in GroupEditorView(request: request) }
        .sheet(isPresented: $showGroupManager) { GroupManagerView() }
    }

    private var sidebarColumn: some View {
        SidebarView(selection: $sidebar, groupEditor: $groupEditor, showGroupManager: $showGroupManager)
            .navigationSplitViewColumnWidth(min: 190, ideal: 210, max: 280)
    }

    private var threeColumns: some View {
        NavigationSplitView {
            sidebarColumn
        } content: {
            ItemListView(
                items: results,
                selection: $selection,
                sidebar: sidebar ?? .all,
                search: search,
                order: $order,
                handler: handler,
                findings: session.findings
            )
            .navigationSplitViewColumnWidth(min: 260, ideal: 300, max: 420)
        } detail: {
            Group {
                if let item = selectedItem, item.isInTrash {
                    VStack(spacing: 0) {
                        TrashedItemBanner(item: item, handler: handler)
                        Divider()
                        ItemDetailView(item: item, handler: handler)
                    }
                } else if let item = selectedItem {
                    ItemDetailView(item: item, handler: handler)
                } else if selection.count > 1 {
                    MultipleSelectionView(ids: Array(selection)) { selection = [] }
                } else {
                    ContentUnavailableView(
                        "Nenhum item selecionado", systemImage: "lock.shield",
                        description: Text("Escolha um item na lista ou crie um novo com ⌘N."))
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .overlay(alignment: .bottom) { CopyFeedbackStrip() }
            // Without a minimum, a 900 pt window gives the list its maximum and squeezes the detail.
            .navigationSplitViewColumnWidth(min: 420, ideal: 590)
        }
    }

    // MARK: - Actions

    private var handler: ItemHandler {
        let gate = model.confirmationGate
        return ItemHandler(
            new: { editor = .new($0) },
            edit: { item in
                guard !item.isInTrash else { return } // restore first
                if item.kind == .mediaAlbum && !session.mediaIsOpen { // its notes are behind the password too
                    sidebar = .kind(.mediaAlbum)
                    return
                }
                gate.perform(for: item, reason: "editar “\(item.title)”") { editor = .edit(item) }
            },
            delete: { item in
                if item.isInTrash {
                    pendingDelete = item
                } else {
                    moveToTrash(item)
                }
            },
            restore: { item in perform { try session.restore(id: item.id) } },
            emptyTrash: { confirmEmptyTrash = true },
            deletePasskey: { item, passkey in pendingPasskeyDelete = (item, passkey) },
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
            guarded: { item, reason, action in gate.perform(for: item, reason: reason, action) },
            moveToGroup: { item, groupID in
                // A right click on one of several selected items moves them all.
                let ids = selection.contains(item.id) ? Array(selection) : [item.id]
                perform { try session.moveItems(ids, toGroup: groupID) }
            }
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
            edit: item.flatMap { $0.isInTrash ? nil : $0 }.map { item in { handler.edit(item) } },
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

    private func moveToTrash(_ item: VaultItem) {
        perform { try session.moveToTrash(id: item.id) }
        selection.remove(item.id)
    }

    private func deletePermanently(_ item: VaultItem) {
        perform { try session.deletePermanently(id: item.id) }
        selection.remove(item.id)
    }

    /// Items no longer in the list (other filter, other cofre, deleted) leave the selection.
    private func dropHiddenSelection() {
        let visible = Set(results.map(\.id))
        if !selection.isSubset(of: visible) { selection.formIntersection(visible) }
    }

    /// Mídias became a hidden menu: nothing of an album stays on screen.
    private func leaveAlbums() {
        if sidebar == .kind(.mediaAlbum) { sidebar = .all }
        switch editor {
        case .new(.mediaAlbum): editor = nil
        case .edit(let item) where item.kind == .mediaAlbum: editor = nil
        default: break
        }
        if pendingDelete?.kind == .mediaAlbum { pendingDelete = nil }
        dropHiddenSelection()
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
    /// Live item: to the trash. Trashed item: asks, then deletes for good.
    var delete: (VaultItem) -> Void
    var restore: (VaultItem) -> Void
    var emptyTrash: () -> Void
    /// Asks, then removes one passkey from a login.
    var deletePasskey: (VaultItem, PasskeyCredential) -> Void
    var toggleFavorite: (VaultItem) -> Void
    var copyPassword: (VaultItem) -> Void
    var copyUsername: (VaultItem) -> Void
    /// Any field: value, feedback message, whether it is secret (concealed and cleared later).
    var copyField: (String, String, Bool) -> Void
    var copyOneTimeCode: (VaultItem) -> Void
    /// Runs the action, after Touch ID / Mac password if the item is sensitive. (item, reason, action)
    var guarded: (VaultItem, String, @escaping @MainActor () -> Void) -> Void
    /// To a cofre (nil = "Sem cofre"); the whole selection when the item is part of it.
    var moveToGroup: (VaultItem, UUID?) -> Void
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
            .opensLockedMenus(from: $text, isPresented: $isFocused)
    }
}

/// On top of a trashed item's detail: when it was deleted, when it leaves, restore or delete now.
private struct TrashedItemBanner: View {
    let item: VaultItem
    let handler: ItemHandler

    var body: some View {
        HStack(spacing: Spacing.md) {
            Image(systemName: "trash")
                .font(.title3)
                .foregroundStyle(.secondary)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text("Em Itens apagados").font(.headline)
                Text(Self.detail(item)).font(.callout).foregroundStyle(.secondary)
            }
            Spacer()
            Button("Apagar de vez…", role: .destructive) { handler.delete(item) }
            Button("Restaurar") { handler.restore(item) }
                .buttonStyle(.borderedProminent)
                .tint(Color.fpAccent)
        }
        .padding(.horizontal, Spacing.lg)
        .padding(.vertical, Spacing.md)
        .background(.bar)
    }

    static func detail(_ item: VaultItem) -> String {
        let deleted = item.deletedAt.map { "Apagado em \($0.formatted(date: .abbreviated, time: .omitted))" } ?? "Apagado"
        guard let days = Trash.daysLeft(for: item) else { return deleted }
        let left = switch days {
        case 0: "sai do cofre hoje"
        case 1: "sai do cofre amanhã"
        default: "sai do cofre em \(days) dias"
        }
        return "\(deleted) · \(left)"
    }
}
