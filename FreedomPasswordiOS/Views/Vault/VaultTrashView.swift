import FreedomCore
import SwiftUI

/// The vault's trash (docs/DESIGN.md §24): items, cofres, attachments and passkeys in one list, with a filter by type.
struct VaultTrashView: View {
    @Environment(VaultSession.self) private var session
    @Environment(\.dismiss) private var dismiss
    @State private var filter = TrashFilter.all
    @State private var search = ""
    @State private var pending: [TrashEntry] = []
    @State private var errorMessage: String?

    var body: some View {
        let all = session.vaultTrash
        let shown = all.filter { filter.includes($0) && $0.matches(search) }
        NavigationStack {
            Group {
                if all.isEmpty {
                    ContentUnavailableView("A lixeira está vazia", systemImage: "trash",
                                           description: Text("O que você apagar do cofre fica aqui por \(TrashText.days) dias, e dá para restaurar."))
                } else {
                    List {
                        Section {
                            ForEach(shown) { row($0) }
                        } header: {
                            TrashFilterBar(entries: all, filter: $filter).textCase(nil)
                        } footer: {
                            Text(shown.isEmpty ? "Nada encontrado." : "Depois de \(TrashText.days) dias na lixeira, cada item sai do cofre de vez.")
                        }
                    }
                    .listStyle(.insetGrouped)
                    .searchable(text: $search, placement: .navigationBarDrawer(displayMode: .always), prompt: "Buscar na lixeira")
                }
            }
            .navigationTitle("Lixeira")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Fechar") { dismiss() } }
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Esvaziar", role: .destructive) { pending = all }
                        .tint(Color.fpDanger)
                        .disabled(all.isEmpty)
                }
            }
            .navigationDestination(for: UUID.self) { ItemDetailView(itemID: $0) }
            .confirmationDialog(pending.count == 1 ? "Apagar “\(pending[0].title)” de vez?" : "Esvaziar a lixeira?",
                                isPresented: Binding(get: { !pending.isEmpty }, set: { if !$0 { pending = [] } }),
                                titleVisibility: .visible, presenting: pending.isEmpty ? nil : pending) { entries in
                Button(entries.count == 1 ? "Apagar de vez" : "Apagar \(entries.count) itens de vez", role: .destructive) {
                    perform { try session.deleteForGood(entries) }
                }
            } message: { _ in
                Text("Sai do cofre em todos os aparelhos e não dá para recuperar.")
            }
            .alert("Não foi possível salvar", isPresented: Binding(get: { errorMessage != nil }, set: { if !$0 { errorMessage = nil } })) {
                Button("OK") {}
            } message: { Text(errorMessage ?? "") }
        }
    }

    private func row(_ entry: TrashEntry) -> some View {
        HStack(spacing: Spacing.sm) {
            if entry.content == .item && !entry.item.isVaultGroup {
                // Opens to look before restoring; the link's own arrow would sit after the button.
                TrashEntryLabel(entry: entry)
                    .background { NavigationLink("", value: entry.item.id).opacity(0).accessibilityHidden(true) }
                    .accessibilityHint("Abre o item")
            } else {
                TrashEntryLabel(entry: entry)
            }
            Spacer(minLength: 0)
            Button { restore(entry) } label: { TouchLabel(title: "Restaurar").font(.subheadline) }
                .buttonStyle(.borderless)
                .accessibilityLabel("Restaurar \(entry.title)")
        }
        .frame(minHeight: 52)
        .swipeActions(edge: .trailing) {
            Button(role: .destructive) { pending = [entry] } label: { Label("Apagar de vez", systemImage: "trash") }
                .tint(Color.fpDanger)
        }
        .contextMenu {
            Button { restore(entry) } label: { Label("Restaurar", systemImage: "arrow.uturn.backward") }
            Button(role: .destructive) { pending = [entry] } label: { Label("Apagar de vez", systemImage: "trash") }
        }
    }

    private func restore(_ entry: TrashEntry) { perform { try session.restore(entry) } }

    private func perform(_ action: () throws -> Void) {
        do { try action() } catch { errorMessage = error.localizedDescription }
    }
}
