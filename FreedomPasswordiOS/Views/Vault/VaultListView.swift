import FreedomCore
import SwiftUI

/// The Cofre tab: search, filter, new item, swipe and long-press actions (docs/DESIGN.md §12.3).
struct VaultListView: View {
    @Environment(AppModel.self) private var model
    @Environment(VaultSession.self) private var session
    @State private var filter: SidebarSelection = .all
    @State private var search = ""
    @State private var isSearching = false
    @State private var path: [UUID] = []
    @State private var editor: EditorRequest?
    @State private var errorMessage: String?
    @AppStorage(SettingsKey.sortOrder) private var order: ItemSortOrder = .name

    @State private var showTrash = false
    @State private var groupEditor: GroupEditorRequest?
    @State private var showGroupManager = false
    @State private var showGenerator = false

    private var results: [VaultItem] {
        ItemQuery.results(session.scopedItems, selection: filter, search: search, order: order, findings: session.findings)
    }

    var body: some View {
        NavigationStack(path: $path) {
            Group {
                if results.isEmpty {
                    emptyState
                } else {
                    List(results) { liveRow($0) }
                    .listStyle(.insetGrouped)
                }
            }
            .navigationTitle(title)
            // Inline: iOS draws the title with a ▾ and opens this menu (a large title has no menu).
            .navigationBarTitleDisplayMode(.inline)
            .toolbarTitleMenu { scopeMenu }
            .searchable(text: $search, isPresented: $isSearching, placement: .navigationBarDrawer(displayMode: .always), prompt: "Buscar")
            .opensLockedMenus(from: $search, isPresented: $isSearching)
            .toolbar { toolbar }
            .navigationDestination(for: UUID.self) { id in
                ItemDetailView(itemID: id)
            }
            .sheet(item: $editor) { request in
                ItemEditorView(request: request) { item in
                    try session.save(item)
                    // New ones open at once: the photos and files are added there.
                    if case .new = request, item.kind == .document || item.kind == .mediaAlbum { path = [item.id] }
                }
            }
            .alert("Não foi possível salvar", isPresented: Binding(get: { errorMessage != nil }, set: { if !$0 { errorMessage = nil } })) {
                Button("OK") {}
            } message: { Text(errorMessage ?? "") }
            .copyToast()
            .undoToast()
            .sheet(isPresented: $showTrash) { VaultTrashView() }
            .menusVisibleNotice()
            .onChange(of: session.isHidden(.media)) { _, hidden in if hidden { leaveAlbums() } }
            .sheet(item: $groupEditor) { request in GroupEditorView(request: request) }
            .sheet(isPresented: $showGroupManager) { GroupManagerView() }
            .sheet(isPresented: $showGenerator) {
                NavigationStack {
                    GeneratorView(mode: .copy)
                        .navigationBarTitleDisplayMode(.inline)
                        .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Fechar") { showGenerator = false } } }
                }
            }
        }
    }

    /// "Trabalho", or "Trabalho · Logins" with a filter.
    private var title: String {
        let scope = session.groups.isEmpty ? "Cofre" : ScopePresentation(session.effectiveScope, session: session).title
        return filter == .all ? scope : "\(scope) · \(filter.title)"
    }

    /// Tap on the title: choose the cofre (docs/DESIGN.md §19.2).
    @ViewBuilder
    private var scopeMenu: some View {
        @Bindable var session = session
        let known = Set(session.groups.map(\.id))
        Picker("Cofre", selection: $session.scope) {
            scopeLabel(.all, known: known).tag(VaultScope.all)
            ForEach(session.groups) { group in scopeLabel(.group(group.id), known: known).tag(VaultScope.group(group.id)) }
            if !session.groups.isEmpty && session.listedItems.contains(where: { VaultScope.ungrouped.includes($0, knownGroups: known) }) {
                scopeLabel(.ungrouped, known: known).tag(VaultScope.ungrouped)
            }
        }
        Section {
            Button { groupEditor = .new } label: { Label("Novo cofre", systemImage: "plus") }
            if !session.groups.isEmpty {
                Button { showGroupManager = true } label: { Label("Gerenciar cofres", systemImage: "gearshape") }
            }
        }
    }

    private func scopeLabel(_ scope: VaultScope, known: Set<UUID>) -> some View {
        let look = ScopePresentation(scope, session: session)
        let count = session.listedItems.count { scope.includes($0, knownGroups: known) }
        return Label("\(look.title) (\(count))", systemImage: look.systemName)
    }

    @ToolbarContentBuilder
    private var toolbar: some ToolbarContent {
        ToolbarItem(placement: .topBarLeading) {
            Button { showTrash = true } label: { Label("Lixeira", systemImage: "trash") }
        }
        ToolbarItem(placement: .topBarTrailing) {
            Menu {
                Picker("Mostrar", selection: $filter) {
                    Label("Todos", systemImage: "square.stack").tag(SidebarSelection.all)
                    Label("Favoritos", systemImage: "star").tag(SidebarSelection.favorites)
                    ForEach(session.listedKinds, id: \.self) { kind in
                        Label(kind.pluralName, systemImage: kind.symbolName).tag(SidebarSelection.kind(kind))
                    }
                }
                Picker("Ordenar por", selection: $order) {
                    ForEach(ItemSortOrder.allCases, id: \.self) { Text($0.title).tag($0) }
                }
            } label: {
                Label("Filtrar", systemImage: "line.3.horizontal.decrease.circle")
            }
        }
        ToolbarItem(placement: .topBarTrailing) {
            Menu {
                ForEach(session.listedKinds, id: \.self) { kind in
                    Button { editor = .new(kind) } label: { Label(kind.newItemTitle, systemImage: kind.symbolName) }
                }
                Section {
                    Button { showGenerator = true } label: { Label("Gerar senha", systemImage: "wand.and.stars") }
                }
            } label: {
                Label("Novo item", systemImage: "plus")
            }
        }
    }

    private func liveRow(_ item: VaultItem) -> some View {
                        NavigationLink(value: item.id) { ItemRowView(item: item) }
                            .swipeActions(edge: .trailing) {
                                Button(role: .destructive) { moveToTrash(item) } label: {
                                    Label("Apagar", systemImage: "trash")
                                }
                                .tint(Color.fpDanger)
                                Button { toggleFavorite(item) } label: {
                                    Label(item.isFavorite ? "Desfavoritar" : "Favoritar",
                                          systemImage: item.isFavorite ? "star.slash" : "star")
                                }
                                .tint(.orange)
                            }
                            .swipeActions(edge: .leading) {
                                if case .login(let login) = item.content, !login.password.isEmpty {
                                    Button { copyPassword(item) } label: {
                                        Label("Copiar senha", systemImage: "key")
                                    }
                                    .tint(Color.fpAccent)
                                }
                            }
                            .contextMenu { contextMenu(item) }
    }

    @ViewBuilder
    private var emptyState: some View {
        if !search.isEmpty {
            // Without repeating the text: it may be a password (§23.1).
            ContentUnavailableView("Nada encontrado", systemImage: "magnifyingglass",
                                   description: Text("Confira a escrita ou busque por outra palavra."))
        } else if case .kind(let kind) = filter {
            ContentUnavailableView {
                Label(kind.emptyTitle, systemImage: kind.symbolName)
            } actions: {
                Button(kind.newItemTitle) { editor = .new(kind) }
            }
        } else {
            ContentUnavailableView {
                Label(filter == .favorites ? "Nenhum favorito" : "O cofre está vazio",
                      systemImage: filter == .favorites ? "star" : "lock.shield")
            } actions: {
                if filter != .favorites { Button(ItemKind.login.newItemTitle) { editor = .new(.login) } }
            }
        }
    }

    @ViewBuilder
    private func contextMenu(_ item: VaultItem) -> some View {
        if case .login(let login) = item.content {
            if !login.username.isEmpty {
                Button { model.copy(login.username, message: "Usuário copiado", isSecret: false) } label: {
                    Label("Copiar usuário", systemImage: "person")
                }
            }
            if !login.password.isEmpty {
                Button { copyPassword(item) } label: { Label("Copiar senha", systemImage: "key") }
            }
            if let totp = OneTimeCode.totp(of: item) {
                Button {
                    model.confirmationGate.perform(for: item, reason: "copiar o código 2FA de “\(item.title)”") {
                        model.copy(totp.code(at: .now), message: "Código copiado", isSecret: true)
                    }
                } label: { Label("Copiar código 2FA", systemImage: "number") }
            }
        }
        Button {
            if item.kind == .mediaAlbum && !session.mediaIsOpen { // its notes are behind the password too
                path = [item.id]
                return
            }
            model.confirmationGate.perform(for: item, reason: "editar “\(item.title)”") { editor = .edit(item) }
        } label: { Label("Editar", systemImage: "pencil") }
        Button { toggleFavorite(item) } label: {
            Label(item.isFavorite ? "Desfavoritar" : "Favoritar", systemImage: item.isFavorite ? "star.slash" : "star")
        }
        if !session.groups.isEmpty {
            Menu {
                ForEach(session.groups) { group in
                    Button { move(item, to: group.id) } label: {
                        Label(group.title, systemImage: GroupSymbol(stored: group.vaultGroup?.symbol ?? "").systemName)
                    }
                    .disabled(item.groupID == group.id)
                }
                Button { move(item, to: nil) } label: { Label("Sem cofre", systemImage: "tray") }
            } label: {
                Label("Mover para o cofre", systemImage: "square.stack")
            }
        }
        Button(role: .destructive) { moveToTrash(item) } label: { Label("Apagar", systemImage: "trash") }
    }

    private func copyPassword(_ item: VaultItem) {
        guard case .login(let login) = item.content else { return }
        model.confirmationGate.perform(for: item, reason: "copiar a senha de “\(item.title)”") {
            model.copy(login.password, message: "Senha copiada", isSecret: true)
        }
    }

    private func move(_ item: VaultItem, to groupID: UUID?) {
        do { try session.moveItems([item.id], toGroup: groupID) } catch { errorMessage = error.localizedDescription }
    }

    private func toggleFavorite(_ item: VaultItem) {
        do { try session.toggleFavorite(id: item.id) } catch { errorMessage = error.localizedDescription }
    }

    private func moveToTrash(_ item: VaultItem) {
        do { try session.moveToTrash(id: item.id) } catch { errorMessage = error.localizedDescription }
        path.removeAll { $0 == item.id }
    }

    /// Mídias became a hidden menu: nothing of an album stays on screen.
    private func leaveAlbums() {
        path.removeAll { session.item(id: $0)?.kind == .mediaAlbum }
        if filter == .kind(.mediaAlbum) { filter = .all }
        switch editor {
        case .new(.mediaAlbum): editor = nil
        case .edit(let item) where item.kind == .mediaAlbum: editor = nil
        default: break
        }
    }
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

struct ItemRowView: View {
    let item: VaultItem
    var reason: String?

    var body: some View {
        HStack(spacing: Spacing.md) {
            if item.kind == .mediaAlbum { AlbumCover(album: item, size: 40) } else { ItemIcon(kind: item.kind, size: 32) }
            VStack(alignment: .leading, spacing: 2) {
                Text(item.title.isEmpty ? "Sem título" : item.title).lineLimit(1)
                if let reason {
                    Label(reason, systemImage: "exclamationmark.triangle")
                        .font(.subheadline).foregroundStyle(Color.fpWarning).lineLimit(1)
                } else {
                    let subtitle = ItemFormatting.subtitle(of: item)
                    if !subtitle.isEmpty {
                        Text(subtitle).font(.subheadline).foregroundStyle(.secondary).lineLimit(1)
                    }
                }
            }
            Spacer(minLength: 0)
            if item.hasPasskey {
                Image(systemName: "person.badge.key.fill").font(.caption).foregroundStyle(PasskeyBadge.tint)
                    .accessibilityLabel("Tem passkey")
            }
            if item.requiresConfirmation {
                Image(systemName: "lock.fill").font(.caption).foregroundStyle(.secondary).accessibilityLabel("Sensível")
            }
            if item.isFavorite {
                Image(systemName: "star.fill").font(.caption).foregroundStyle(Color.fpWarning).accessibilityLabel("Favorito")
            }
        }
        .frame(minHeight: 52)
        .accessibilityElement(children: .combine)
    }
}
