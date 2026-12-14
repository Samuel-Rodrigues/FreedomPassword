import FreedomCore
import SwiftUI

struct ItemListView: View {
    let items: [VaultItem]
    @Binding var selection: VaultItem.ID?
    let sidebar: SidebarSelection
    let search: String
    @Binding var order: ItemSortOrder
    let handler: ItemHandler

    var body: some View {
        Group {
            if items.isEmpty {
                emptyState
            } else {
                List(selection: $selection) {
                    ForEach(items) { item in
                        ItemRow(item: item)
                            .tag(item.id)
                            .contextMenu { contextMenu(for: item) }
                    }
                }
                .listStyle(.inset)
            }
        }
        .navigationTitle(sidebar.title)
        .toolbar {
            ToolbarItem {
                Menu {
                    Picker("Ordenar por", selection: $order) {
                        ForEach(ItemSortOrder.allCases, id: \.self) { Text($0.title).tag($0) }
                    }
                    .pickerStyle(.inline)
                } label: {
                    Label("Ordenar", systemImage: "arrow.up.arrow.down")
                }
                .help("Ordenar a lista")
            }
        }
    }

    @ViewBuilder
    private var emptyState: some View {
        if !search.isEmpty {
            ContentUnavailableView(
                "Nada encontrado para “\(search)”", systemImage: "magnifyingglass",
                description: Text("A busca olha o título, o usuário e os sites."))
        } else {
            switch sidebar {
            case .kind(let kind):
                ContentUnavailableView {
                    Label(kind.emptyTitle, systemImage: kind.symbolName)
                } actions: {
                    Button(kind.newItemTitle) { handler.new(kind) }
                }
            case .favorites:
                ContentUnavailableView(
                    "Nenhum favorito", systemImage: "star",
                    description: Text("Marque a estrela de um item para vê-lo aqui."))
            case .all:
                ContentUnavailableView {
                    Label("O cofre está vazio", systemImage: "lock.shield")
                } description: {
                    Text("Comece guardando um login.")
                } actions: {
                    Button(ItemKind.login.newItemTitle) { handler.new(.login) }
                }
            }
        }
    }

    @ViewBuilder
    private func contextMenu(for item: VaultItem) -> some View {
        Button("Editar") { handler.edit(item) }
        if case .login(let login) = item.content {
            if !login.username.isEmpty {
                Button("Copiar usuário") { handler.copyUsername(item) }
            }
            if !login.password.isEmpty {
                Button("Copiar senha") { handler.copyPassword(item) }
            }
        }
        Button(item.isFavorite ? "Remover dos favoritos" : "Adicionar aos favoritos") { handler.toggleFavorite(item) }
        Divider()
        Button("Excluir…", role: .destructive) { handler.delete(item) }
    }
}

struct ItemRow: View {
    let item: VaultItem

    var body: some View {
        HStack(spacing: Spacing.md) {
            ItemIcon(kind: item.kind)
            VStack(alignment: .leading, spacing: 2) {
                Text(item.title.isEmpty ? "Sem título" : item.title)
                    .lineLimit(1)
                let subtitle = ItemFormatting.subtitle(of: item)
                if !subtitle.isEmpty {
                    Text(subtitle)
                        .font(.callout)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
            }
            Spacer(minLength: 0)
            if item.isFavorite {
                Image(systemName: "star.fill")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .accessibilityLabel("Favorito")
            }
        }
        .padding(.vertical, 3)
        .accessibilityElement(children: .combine)
        .accessibilityHint(item.kind.singularName)
    }
}
