import FreedomCore
import SwiftUI

enum GroupEditorRequest: Identifiable {
    case new
    case edit(VaultItem)

    var id: String {
        switch self {
        case .new: "new"
        case .edit(let group): group.id.uuidString
        }
    }
}

/// "Novo cofre" / "Editar cofre": preview, name, color, symbol (docs/DESIGN.md §19.2).
struct GroupEditorView: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(VaultSession.self) private var session
    let request: GroupEditorRequest
    @State private var name = ""
    @State private var color = GroupColor.blue
    @State private var symbol = GroupSymbol.person
    @State private var errorMessage: String?
    @FocusState private var nameFocused: Bool

    private var trimmedName: String { name.trimmingCharacters(in: .whitespacesAndNewlines) }
    private var isNew: Bool { if case .new = request { true } else { false } }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    HStack(spacing: Spacing.md) {
                        GroupBadge(systemName: symbol.systemName, color: color.color, size: 44)
                        Text(trimmedName.isEmpty ? "Nome do cofre" : trimmedName).font(.headline)
                    }
                    .padding(.vertical, Spacing.xs)
                    TextField("Nome (ex.: Pessoal, Trabalho)", text: $name)
                        .focused($nameFocused)
                        .submitLabel(.done)
                        .onSubmit(save)
                }
                Section("Cor") {
                    LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: Spacing.sm), count: 8), spacing: Spacing.sm) {
                        ForEach(GroupColor.allCases) { option in
                            Button { color = option } label: {
                                Circle()
                                    .fill(option.color)
                                    .frame(width: 28, height: 28)
                                    .padding(3)
                                    .overlay(Circle().strokeBorder(option == color ? option.color : .clear, lineWidth: 2))
                                    .frame(minWidth: 44, minHeight: 44)
                            }
                            .buttonStyle(.plain)
                            .accessibilityLabel(option.name)
                            .accessibilityAddTraits(option == color ? .isSelected : [])
                        }
                    }
                }
                Section {
                    LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: Spacing.sm), count: 6), spacing: Spacing.sm) {
                        ForEach(GroupSymbol.allCases) { option in
                            Button { symbol = option } label: {
                                Image(systemName: option.systemName)
                                    .font(.system(size: 18))
                                    .frame(width: 44, height: 44)
                                    .foregroundStyle(option == symbol ? color.color : .primary)
                                    .background(option == symbol ? color.color.opacity(0.14) : Color.secondary.opacity(0.08),
                                                in: RoundedRectangle(cornerRadius: 10))
                                    .overlay(RoundedRectangle(cornerRadius: 10)
                                        .strokeBorder(option == symbol ? color.color : .clear, lineWidth: 2))
                            }
                            .buttonStyle(.plain)
                            .accessibilityLabel(option.name)
                            .accessibilityAddTraits(option == symbol ? .isSelected : [])
                        }
                    }
                } header: {
                    Text("Ícone")
                } footer: {
                    Text("O nome, a cor e o ícone ficam criptografados no mesmo cofre do iCloud.")
                }
                if let errorMessage { Section { InlineError(message: errorMessage) } }
            }
            .navigationTitle(isNew ? "Novo cofre" : "Editar cofre")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancelar") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button(isNew ? "Criar" : "Salvar", action: save).disabled(trimmedName.isEmpty)
                }
            }
            .onAppear {
                if case .edit(let item) = request, let group = item.vaultGroup {
                    name = group.name
                    color = GroupColor(stored: group.color)
                    symbol = GroupSymbol(stored: group.symbol)
                } else {
                    nameFocused = true
                }
            }
        }
    }

    private func save() {
        guard !trimmedName.isEmpty else { return }
        do {
            switch request {
            case .new:
                let group = try session.createGroup(name: trimmedName, color: color.rawValue, symbol: symbol.rawValue)
                session.scope = .group(group.id)
            case .edit(let item):
                try session.updateGroup(id: item.id) { group in
                    group.name = trimmedName
                    group.color = color.rawValue
                    group.symbol = symbol.rawValue
                }
            }
            dismiss()
        } catch {
            errorMessage = error.localizedDescription
        }
    }
}

/// "Gerenciar cofres": tap edits, swipe deletes (asking what to do with the items), drag reorders, and the items
/// without a cofre can be moved at once.
struct GroupManagerView: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(VaultSession.self) private var session
    @State private var editor: GroupEditorRequest?
    @State private var pendingDelete: VaultItem?
    @State private var choosingTarget: VaultItem?
    @State private var errorMessage: String?

    var body: some View {
        NavigationStack {
            List {
                Section {
                    ForEach(session.groups) { group in
                        Button { editor = .edit(group) } label: { row(group) }
                            .tint(.primary)
                            .swipeActions(edge: .trailing) {
                                Button(role: .destructive) { pendingDelete = group } label: { Label("Apagar", systemImage: "trash") }
                                    .tint(Color.fpDanger)
                            }
                            .contextMenu {
                                Button { editor = .edit(group) } label: { Label("Editar", systemImage: "pencil") }
                                Button(role: .destructive) { pendingDelete = group } label: { Label("Apagar", systemImage: "trash") }
                            }
                    }
                    .onMove(perform: move)
                    Button { editor = .new } label: { Label("Novo cofre", systemImage: "plus.circle") }
                        .frame(minHeight: 44)
                } header: {
                    Text("Seus cofres")
                } footer: {
                    Text("Toque para mudar nome, cor e ícone. Deslize para a esquerda para apagar.")
                }
                if ungroupedIDs.count > 0 && !session.groups.isEmpty {
                    Section {
                        Menu {
                            ForEach(session.groups) { group in
                                Button(group.title) { perform { try session.moveItems(ungroupedIDs, toGroup: group.id) } }
                            }
                        } label: {
                            Text(ungroupedIDs.count == 1 ? "Mover o item sem cofre…" : "Mover os \(ungroupedIDs.count) itens sem cofre…")
                                .frame(minHeight: 44)
                        }
                    } header: {
                        Text("Sem cofre")
                    } footer: {
                        Text("Itens sem cofre aparecem em “Todos os cofres”. Tudo fica no mesmo cofre do iCloud.")
                    }
                }
                if let errorMessage { Section { InlineError(message: errorMessage) } }
            }
            .listStyle(.insetGrouped)
            .navigationTitle("Cofres")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) { EditButton() }
                ToolbarItem(placement: .confirmationAction) { Button("OK") { dismiss() } }
            }
            .sheet(item: $editor) { request in GroupEditorView(request: request) }
            .confirmationDialog("Apagar o cofre “\(pendingDelete?.title ?? "")”?",
                                isPresented: Binding(get: { pendingDelete != nil }, set: { if !$0 { pendingDelete = nil } }),
                                titleVisibility: .visible, presenting: pendingDelete) { group in
                let others = session.groups.filter { $0.id != group.id }
                if count(of: group) > 0 && !others.isEmpty {
                    Button("Mover os itens para…") { choosingTarget = group }
                }
                Button(count(of: group) > 0 ? "Deixar os itens sem cofre" : "Apagar o cofre") {
                    perform { try session.deleteGroup(id: group.id, items: .moveItems(to: nil)) }
                }
                if count(of: group) > 0 {
                    Button("Apagar o cofre e os itens", role: .destructive) {
                        perform { try session.deleteGroup(id: group.id, items: .trashItems) }
                    }
                }
            } message: { group in
                let count = count(of: group)
                Text(count == 0 ? "Ele não tem itens."
                     : "Ele tem \(count == 1 ? "1 item" : "\(count) itens"). O que você apagar fica \(TrashText.days) dias na lixeira.")
            }
            .confirmationDialog("Mover os itens de “\(choosingTarget?.title ?? "")” para:",
                                isPresented: Binding(get: { choosingTarget != nil }, set: { if !$0 { choosingTarget = nil } }),
                                titleVisibility: .visible, presenting: choosingTarget) { group in
                ForEach(session.groups.filter { $0.id != group.id }) { other in
                    Button(other.title) {
                        perform { try session.deleteGroup(id: group.id, items: .moveItems(to: other.id)) }
                    }
                }
            }
        }
    }

    private func row(_ group: VaultItem) -> some View {
        let look = group.vaultGroup.map(ScopePresentation.init)
        let count = count(of: group)
        return HStack(spacing: Spacing.md) {
            GroupBadge(systemName: look?.systemName ?? "square.stack", color: look?.color ?? .secondary, size: 32)
            Text(group.title).foregroundStyle(.primary)
            Spacer()
            Text("\(count)").foregroundStyle(.secondary)
                .accessibilityLabel(count == 1 ? "1 item" : "\(count) itens")
        }
        .frame(minHeight: 44)
    }

    private func count(of group: VaultItem) -> Int { session.listedItems.count { $0.groupID == group.id } }

    private var ungroupedIDs: [UUID] {
        let known = Set(session.groups.map(\.id))
        return session.listedItems.filter { VaultScope.ungrouped.includes($0, knownGroups: known) }.map(\.id)
    }

    private func move(from source: IndexSet, to destination: Int) {
        var ids = session.groups.map(\.id)
        ids.move(fromOffsets: source, toOffset: destination)
        perform { try session.reorderGroups(ids) }
    }

    private func perform(_ action: () throws -> Void) {
        do { try action() } catch { errorMessage = error.localizedDescription }
    }
}
