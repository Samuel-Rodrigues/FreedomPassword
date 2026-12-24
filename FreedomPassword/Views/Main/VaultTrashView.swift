import FreedomCore
import SwiftUI

/// The vault's trash in the list column (docs/DESIGN.md §24): items, cofres, attachments and passkeys together.
struct VaultTrashList: View {
    @Environment(VaultSession.self) private var session
    let search: String
    @Binding var selection: TrashEntry.ID?
    let restore: (TrashEntry) -> Void
    /// Asks, then deletes for good.
    let delete: ([TrashEntry]) -> Void
    @State private var filter = TrashFilter.all

    var body: some View {
        let all = session.vaultTrash
        let shown = all.filter { filter.includes($0) && $0.matches(search) }
        Group {
            if all.isEmpty {
                ContentUnavailableView("A lixeira está vazia", systemImage: "trash",
                                       description: Text("O que você apagar do cofre fica aqui por \(TrashText.days) dias, e dá para restaurar."))
            } else if shown.isEmpty {
                ContentUnavailableView("Nada encontrado", systemImage: "magnifyingglass",
                                       description: Text("A busca olha o título, o usuário, os sites e o nome dos arquivos."))
            } else {
                List(selection: $selection) {
                    ForEach(shown) { entry in
                        TrashEntryLabel(entry: entry, iconSize: 28)
                            .padding(.vertical, 3)
                            .tag(entry.id)
                            .contextMenu {
                                Button("Restaurar") { restore(entry) }
                                Divider()
                                Button("Apagar de vez…", role: .destructive) { delete([entry]) }
                            }
                    }
                }
                .listStyle(.inset)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .safeAreaInset(edge: .top, spacing: 0) {
            if !all.isEmpty {
                VStack(spacing: 0) {
                    TrashFilterBar(entries: all, filter: $filter)
                        .controlSize(.small)
                        .padding(.horizontal, Spacing.md)
                        .padding(.vertical, Spacing.sm)
                    Divider()
                }
                .background(.bar)
            }
        }
        .navigationTitle("Lixeira")
        .navigationSubtitle("")
        .toolbar {
            if !all.isEmpty {
                ToolbarItem {
                    Button("Esvaziar…", role: .destructive) { delete(all) }
                        .help("Apagar de vez tudo o que está na lixeira")
                }
            }
        }
    }
}

/// The detail column of the trash: the item as it was, or what is known of a file, a passkey or a cofre.
struct VaultTrashDetail: View {
    let entry: TrashEntry?
    let handler: ItemHandler
    let restore: (TrashEntry) -> Void
    let delete: ([TrashEntry]) -> Void

    var body: some View {
        if let entry {
            VStack(spacing: 0) {
                HStack(spacing: Spacing.md) {
                    Image(systemName: "trash").font(.title3).foregroundStyle(.secondary).accessibilityHidden(true)
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Na lixeira").font(.headline)
                        Text(TrashText.short(entry.deletedAt))
                            .font(.callout).foregroundStyle(.secondary)
                    }
                    Spacer()
                    Button("Apagar de vez…", role: .destructive) { delete([entry]) }
                    Button("Restaurar") { restore(entry) }
                        .buttonStyle(.borderedProminent)
                        .tint(Color.fpAccent)
                }
                .padding(.horizontal, Spacing.lg)
                .padding(.vertical, Spacing.md)
                .background(.bar)
                Divider()
                if entry.content == .item && !entry.item.isVaultGroup {
                    ItemDetailView(item: entry.item, handler: handler)
                } else {
                    VStack(spacing: Spacing.md) {
                        TrashEntryIcon(entry: entry, size: 56)
                        Text(entry.title).font(.title3.weight(.semibold)).multilineTextAlignment(.center)
                        Text(explanation(entry)).foregroundStyle(.secondary).multilineTextAlignment(.center)
                    }
                    .frame(maxWidth: 380)
                    .padding(Spacing.xl)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                }
            }
        } else {
            ContentUnavailableView("Nada selecionado", systemImage: "trash",
                                   description: Text("Escolha algo da lixeira para ver ou restaurar."))
        }
    }

    private func explanation(_ entry: TrashEntry) -> String {
        switch entry.content {
        case .item: "Restaurar traz o cofre de volta, com os itens apagados junto com ele."
        case .attachment(let ref): "\(entry.origin) · \(AttachmentFormatting.size(ref.size)). Restaurar o coloca de volta no item."
        case .passkey: "\(entry.origin). Enquanto estiver aqui, ela não serve para entrar no site. Restaurar a coloca de volta no login."
        }
    }
}
