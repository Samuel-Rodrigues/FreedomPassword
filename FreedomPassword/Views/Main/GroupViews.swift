import FreedomCore
import SwiftUI

/// Top of the sidebar: the chosen cofre, and a menu with every cofre, "Novo cofre…" and "Gerenciar cofres…"
/// (docs/DESIGN.md §19.2).
struct ScopeSwitcher: View {
    @Environment(VaultSession.self) private var session
    @Binding var groupEditor: GroupEditorRequest?
    @Binding var showGroupManager: Bool

    var body: some View {
        @Bindable var session = session
        let current = ScopePresentation(session.effectiveScope, session: session)
        Menu {
            Picker("Cofre", selection: $session.scope) {
                scopeLabel(.all).tag(VaultScope.all)
                Divider()
                ForEach(session.groups) { group in
                    scopeLabel(.group(group.id)).tag(VaultScope.group(group.id))
                }
                if hasUngrouped { scopeLabel(.ungrouped).tag(VaultScope.ungrouped) }
            }
            .pickerStyle(.inline)
            .labelsHidden()
            Divider()
            Button("Novo cofre…") { groupEditor = .new }
            Button("Gerenciar cofres…") { showGroupManager = true }
                .disabled(session.groups.isEmpty && !hasUngrouped)
        } label: {
            HStack(spacing: Spacing.sm) {
                GroupBadge(systemName: current.systemName, color: current.color, size: 24)
                Text(current.title)
                    .fontWeight(.semibold)
                    .lineLimit(1)
                Spacer(minLength: 0)
                Image(systemName: "chevron.down")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.secondary)
                    .accessibilityHidden(true)
            }
            .padding(.horizontal, Spacing.sm)
            .frame(height: 36)
            .contentShape(Rectangle())
            .background(.background.opacity(0.7), in: RoundedRectangle(cornerRadius: 8))
            .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(.separator))
        }
        .menuStyle(.button)
        .buttonStyle(.plain)
        .menuIndicator(.hidden)
        .help("Escolher o cofre: a lista, as contagens e a Vigilância mostram só ele")
        .accessibilityLabel("Cofre: \(current.title)")
    }

    private var hasUngrouped: Bool {
        let known = Set(session.groups.map(\.id))
        return !session.groups.isEmpty && session.listedItems.contains { VaultScope.ungrouped.includes($0, knownGroups: known) }
    }

    private func scopeLabel(_ scope: VaultScope) -> some View {
        let look = ScopePresentation(scope, session: session)
        let known = Set(session.groups.map(\.id))
        let count = session.listedItems.count { scope.includes($0, knownGroups: known) }
        return Label("\(look.title)  \(count)", systemImage: look.systemName)
    }
}

/// Several items selected: how many, and moving them to a cofre.
struct MultipleSelectionView: View {
    @Environment(VaultSession.self) private var session
    let ids: [VaultItem.ID]
    let clear: () -> Void
    @State private var errorMessage: String?

    var body: some View {
        ContentUnavailableView {
            Label("\(ids.count) itens selecionados", systemImage: "square.stack.3d.up")
        } description: {
            Text(session.groups.isEmpty
                 ? "Crie um cofre (menu no topo da barra lateral) para separar itens, como Pessoal e Trabalho."
                 : "Mova os itens para um cofre. Eles continuam no mesmo cofre do iCloud.")
        } actions: {
            if !session.groups.isEmpty {
                Menu("Mover para o cofre") {
                    ForEach(session.groups) { group in
                        Button {
                            move(to: group.id)
                        } label: {
                            Label(group.title, systemImage: GroupSymbol(stored: group.vaultGroup?.symbol ?? "").systemName)
                        }
                    }
                    Divider()
                    Button("Sem cofre") { move(to: nil) }
                }
                .fixedSize()
            }
            Button("Limpar seleção", action: clear)
        }
        .alert("Não foi possível mover", isPresented: Binding(get: { errorMessage != nil }, set: { if !$0 { errorMessage = nil } })) {
            Button("OK") {}
        } message: { Text(errorMessage ?? "") }
    }

    private func move(to groupID: UUID?) {
        do { try session.moveItems(ids, toGroup: groupID) } catch { errorMessage = error.localizedDescription }
    }
}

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

/// "Novo cofre" / "Editar cofre" sheet: live preview, name, color, symbol (docs/DESIGN.md §19.2).
struct GroupEditorView: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(VaultSession.self) private var session
    let request: GroupEditorRequest
    @State private var name = ""
    @State private var color = GroupColor.blue
    @State private var symbol = GroupSymbol.person
    @State private var nameTouched = false
    @State private var errorMessage: String?
    @FocusState private var nameFocused: Bool

    private var trimmedName: String { name.trimmingCharacters(in: .whitespacesAndNewlines) }
    private var isNew: Bool { if case .new = request { true } else { false } }

    var body: some View {
        VStack(alignment: .leading, spacing: Spacing.lg) {
            Text(isNew ? "Novo cofre" : "Editar cofre").font(.title3.weight(.semibold))
            HStack(spacing: Spacing.md) {
                GroupBadge(systemName: symbol.systemName, color: color.color, size: 44)
                VStack(alignment: .leading, spacing: 2) {
                    Text(trimmedName.isEmpty ? "Nome do cofre" : trimmedName).font(.headline)
                    Text("Assim ele aparece no menu e nos itens").font(.callout).foregroundStyle(.secondary)
                }
            }
            .padding(Spacing.md)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(.quaternary.opacity(0.5), in: RoundedRectangle(cornerRadius: Radius.block))

            VStack(alignment: .leading, spacing: Spacing.xs) {
                Text("Nome").font(.caption).foregroundStyle(.secondary)
                TextField("Nome", text: $name, prompt: Text("Ex.: Pessoal, Trabalho, Família"))
                    .labelsHidden()
                    .focused($nameFocused)
                    .onSubmit(save)
                if nameTouched && trimmedName.isEmpty { InlineError(message: "Dê um nome ao cofre.") }
            }
            VStack(alignment: .leading, spacing: Spacing.sm) {
                Text("Cor").font(.caption).foregroundStyle(.secondary)
                HStack(spacing: Spacing.sm) {
                    ForEach(GroupColor.allCases) { option in
                        Button {
                            color = option
                        } label: {
                            Circle()
                                .fill(option.color)
                                .frame(width: 24, height: 24)
                                .padding(3)
                                .overlay(Circle().strokeBorder(option == color ? option.color : .clear, lineWidth: 2))
                        }
                        .buttonStyle(.plain)
                        .help(option.name)
                        .accessibilityLabel(option.name)
                        .accessibilityAddTraits(option == color ? .isSelected : [])
                    }
                }
            }
            VStack(alignment: .leading, spacing: Spacing.sm) {
                Text("Ícone").font(.caption).foregroundStyle(.secondary)
                LazyVGrid(columns: Array(repeating: GridItem(.fixed(40), spacing: Spacing.sm), count: 8),
                          alignment: .leading, spacing: Spacing.sm) {
                    ForEach(GroupSymbol.allCases) { option in
                        Button {
                            symbol = option
                        } label: {
                            Image(systemName: option.systemName)
                                .font(.system(size: 16))
                                .frame(width: 40, height: 40)
                                .foregroundStyle(option == symbol ? color.color : .primary)
                                .background(option == symbol ? color.color.opacity(0.14) : Color.secondary.opacity(0.08),
                                            in: RoundedRectangle(cornerRadius: 8))
                                .overlay(RoundedRectangle(cornerRadius: 8)
                                    .strokeBorder(option == symbol ? color.color : .clear, lineWidth: 2))
                        }
                        .buttonStyle(.plain)
                        .help(option.name)
                        .accessibilityLabel(option.name)
                        .accessibilityAddTraits(option == symbol ? .isSelected : [])
                    }
                }
            }
            if let errorMessage { InlineError(message: errorMessage) }
            Label("O nome, a cor e o ícone ficam criptografados no mesmo cofre do iCloud.", systemImage: "lock")
                .font(.callout)
                .foregroundStyle(.secondary)
            HStack {
                Spacer()
                Button("Cancelar", role: .cancel) { dismiss() }
                    .keyboardShortcut(.cancelAction)
                Button(isNew ? "Criar cofre" : "Salvar", action: save)
                    .keyboardShortcut(.defaultAction)
                    .buttonStyle(.borderedProminent)
                    .disabled(trimmedName.isEmpty)
            }
        }
        .padding(Spacing.xl)
        .frame(width: 480)
        .onAppear {
            if case .edit(let item) = request, let group = item.vaultGroup {
                name = group.name
                color = GroupColor(stored: group.color)
                symbol = GroupSymbol(stored: group.symbol)
            }
            nameFocused = true
        }
        .onChange(of: nameFocused) { old, _ in if old { nameTouched = true } }
    }

    private func save() {
        nameTouched = true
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

/// "Gerenciar cofres…": edit, reorder (drag), delete, and move the items that have no cofre.
struct GroupManagerView: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(VaultSession.self) private var session
    @State private var editor: GroupEditorRequest?
    @State private var pendingDelete: VaultItem?
    @State private var errorMessage: String?

    var body: some View {
        VStack(alignment: .leading, spacing: Spacing.md) {
            Text("Cofres").font(.title3.weight(.semibold))
            List {
                Section {
                    ForEach(session.groups) { group in
                        row(group)
                    }
                    .onMove(perform: move)
                } footer: {
                    Text("Arraste para mudar a ordem do menu. Tudo fica no mesmo cofre do iCloud.")
                        .foregroundStyle(.secondary)
                }
                if ungroupedCount > 0 && !session.groups.isEmpty {
                    Section("Sem cofre") {
                        HStack {
                            Text(ungroupedCount == 1 ? "1 item sem cofre" : "\(ungroupedCount) itens sem cofre")
                            Spacer()
                            Menu("Mover para…") {
                                ForEach(session.groups) { group in
                                    Button(group.title) { moveUngrouped(to: group.id) }
                                }
                            }
                            .fixedSize()
                        }
                    }
                }
            }
            .listStyle(.inset(alternatesRowBackgrounds: false))
            .frame(minHeight: 260)
            if let errorMessage { InlineError(message: errorMessage) }
            HStack {
                Button {
                    editor = .new
                } label: {
                    Label("Novo cofre…", systemImage: "plus")
                }
                Spacer()
                Button("OK") { dismiss() }
                    .keyboardShortcut(.defaultAction)
            }
        }
        .padding(Spacing.xl)
        .frame(width: 480, height: 460)
        .sheet(item: $editor) { request in GroupEditorView(request: request) }
        .sheet(item: $pendingDelete) { group in GroupDeleteView(group: group) }
    }

    private func row(_ group: VaultItem) -> some View {
        let look = group.vaultGroup.map(ScopePresentation.init)
        let count = session.listedItems.count { $0.groupID == group.id }
        return HStack(spacing: Spacing.md) {
            GroupBadge(systemName: look?.systemName ?? "square.stack", color: look?.color ?? .secondary, size: 28)
            Text(group.title)
            Spacer()
            Text(count == 1 ? "1 item" : "\(count) itens").foregroundStyle(.secondary)
            Button("Editar…") { editor = .edit(group) }
            Button {
                pendingDelete = group
            } label: {
                Image(systemName: "trash")
            }
            .buttonStyle(.borderless)
            .help("Apagar o cofre")
            .accessibilityLabel("Apagar o cofre \(group.title)")
        }
        .padding(.vertical, 2)
    }

    private var ungroupedCount: Int {
        let known = Set(session.groups.map(\.id))
        return session.listedItems.count { VaultScope.ungrouped.includes($0, knownGroups: known) }
    }

    private func move(from source: IndexSet, to destination: Int) {
        var ids = session.groups.map(\.id)
        ids.move(fromOffsets: source, toOffset: destination)
        perform { try session.reorderGroups(ids) }
    }

    private func moveUngrouped(to groupID: UUID) {
        let known = Set(session.groups.map(\.id))
        let ids = session.listedItems.filter { VaultScope.ungrouped.includes($0, knownGroups: known) }.map(\.id)
        perform { try session.moveItems(ids, toGroup: groupID) }
    }

    private func perform(_ action: () throws -> Void) {
        do { try action() } catch { errorMessage = error.localizedDescription }
    }
}

/// Deleting a cofre asks what happens to its items (docs/DESIGN.md §19.1).
struct GroupDeleteView: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(VaultSession.self) private var session
    let group: VaultItem
    @State private var choice = Choice.ungroup
    @State private var target: UUID?
    @State private var errorMessage: String?

    enum Choice: Hashable { case move, ungroup, trash }

    private var count: Int { session.listedItems.count { $0.groupID == group.id } }
    private var others: [VaultItem] { session.groups.filter { $0.id != group.id } }

    var body: some View {
        VStack(alignment: .leading, spacing: Spacing.lg) {
            Text("Apagar o cofre “\(group.title)”?").font(.title3.weight(.semibold))
            if count == 0 {
                Text("Ele não tem itens.").foregroundStyle(.secondary)
            } else {
                Text(count == 1 ? "Ele tem 1 item. O que fazer com ele?" : "Ele tem \(count) itens. O que fazer com eles?")
                    .foregroundStyle(.secondary)
                Picker("Itens", selection: $choice) {
                    if !others.isEmpty { Text("Mover para outro cofre").tag(Choice.move) }
                    Text("Deixar sem cofre").tag(Choice.ungroup)
                    Text("Apagar junto (vão para a lixeira por \(TrashText.days) dias)").tag(Choice.trash)
                }
                .pickerStyle(.radioGroup)
                .labelsHidden()
                if choice == .move {
                    Picker("Cofre", selection: $target) {
                        ForEach(others) { other in Text(other.title).tag(UUID?.some(other.id)) }
                    }
                    .frame(maxWidth: 280)
                }
            }
            if let errorMessage { InlineError(message: errorMessage) }
            HStack {
                Spacer()
                Button("Cancelar", role: .cancel) { dismiss() }
                    .keyboardShortcut(.cancelAction)
                Button("Apagar cofre", role: .destructive, action: delete)
                    .keyboardShortcut(.defaultAction)
                    .disabled(choice == .move && target == nil)
            }
        }
        .padding(Spacing.xl)
        .frame(width: 440)
        .onAppear { target = others.first?.id }
    }

    private func delete() {
        let handling: VaultSession.GroupDeletion = switch choice {
        case .move: .moveItems(to: target)
        case .ungroup: .moveItems(to: nil)
        case .trash: .trashItems
        }
        do {
            try session.deleteGroup(id: group.id, items: handling)
            dismiss()
        } catch {
            errorMessage = error.localizedDescription
        }
    }
}
