import FreedomCore
import SwiftUI

/// The Cofre tab: search, filter, new item, swipe and long-press actions (docs/DESIGN.md §12.3).
struct VaultListView: View {
    @Environment(AppModel.self) private var model
    @Environment(VaultSession.self) private var session
    @State private var filter: SidebarSelection = .all
    @State private var search = ""
    @State private var path: [UUID] = []
    @State private var editor: EditorRequest?
    @State private var pendingDelete: VaultItem?
    @State private var errorMessage: String?
    @AppStorage(SettingsKey.sortOrder) private var order: ItemSortOrder = .name

    private var results: [VaultItem] {
        ItemQuery.results(session.items, selection: filter, search: search, order: order, findings: session.findings)
    }

    var body: some View {
        NavigationStack(path: $path) {
            Group {
                if results.isEmpty {
                    emptyState
                } else {
                    List(results) { item in
                        NavigationLink(value: item.id) { ItemRowView(item: item) }
                            .swipeActions(edge: .trailing) {
                                Button(role: .destructive) { pendingDelete = item } label: {
                                    Label("Excluir", systemImage: "trash")
                                }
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
                    .listStyle(.insetGrouped)
                }
            }
            .navigationTitle(filter == .all ? "Cofre" : filter.title)
            .searchable(text: $search, prompt: "Buscar")
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Menu {
                        Picker("Mostrar", selection: $filter) {
                            Label("Todos", systemImage: "square.stack").tag(SidebarSelection.all)
                            Label("Favoritos", systemImage: "star").tag(SidebarSelection.favorites)
                            ForEach(ItemKind.allCases, id: \.self) { kind in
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
                        ForEach(ItemKind.allCases, id: \.self) { kind in
                            Button { editor = .new(kind) } label: { Label(kind.newItemTitle, systemImage: kind.symbolName) }
                        }
                    } label: {
                        Label("Novo item", systemImage: "plus")
                    }
                }
            }
            .navigationDestination(for: UUID.self) { id in
                ItemDetailView(itemID: id)
            }
            .sheet(item: $editor) { request in
                ItemEditorView(request: request) { item in try session.save(item) }
            }
            .confirmationDialog("Excluir “\(pendingDelete?.title ?? "")”?",
                                isPresented: Binding(get: { pendingDelete != nil }, set: { if !$0 { pendingDelete = nil } }),
                                titleVisibility: .visible, presenting: pendingDelete) { item in
                Button("Excluir", role: .destructive) { delete(item) }
            } message: { _ in
                Text("O item sai do cofre em todos os aparelhos.")
            }
            .alert("Não foi possível salvar", isPresented: Binding(get: { errorMessage != nil }, set: { if !$0 { errorMessage = nil } })) {
                Button("OK") {}
            } message: { Text(errorMessage ?? "") }
            .copyToast()
        }
    }

    @ViewBuilder
    private var emptyState: some View {
        if !search.isEmpty {
            ContentUnavailableView.search(text: search)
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
            model.confirmationGate.perform(for: item, reason: "editar “\(item.title)”") { editor = .edit(item) }
        } label: { Label("Editar", systemImage: "pencil") }
        Button { toggleFavorite(item) } label: {
            Label(item.isFavorite ? "Desfavoritar" : "Favoritar", systemImage: item.isFavorite ? "star.slash" : "star")
        }
        Button(role: .destructive) { pendingDelete = item } label: { Label("Excluir", systemImage: "trash") }
    }

    private func copyPassword(_ item: VaultItem) {
        guard case .login(let login) = item.content else { return }
        model.confirmationGate.perform(for: item, reason: "copiar a senha de “\(item.title)”") {
            model.copy(login.password, message: "Senha copiada", isSecret: true)
        }
    }

    private func toggleFavorite(_ item: VaultItem) {
        do { try session.toggleFavorite(id: item.id) } catch { errorMessage = error.localizedDescription }
    }

    private func delete(_ item: VaultItem) {
        do { try session.delete(id: item.id) } catch { errorMessage = error.localizedDescription }
        path.removeAll { $0 == item.id }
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
            ItemIcon(kind: item.kind, size: 32)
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
