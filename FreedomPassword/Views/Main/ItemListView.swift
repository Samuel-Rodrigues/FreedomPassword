import FreedomCore
import SwiftUI

struct ItemListView: View {
    @Environment(VaultSession.self) private var session
    let items: [VaultItem]
    @Binding var selection: Set<VaultItem.ID>
    let sidebar: SidebarSelection
    let search: String
    @Binding var order: ItemSortOrder
    let handler: ItemHandler
    var findings = WatchtowerFindings()

    private var issue: WatchtowerIssue? {
        if case .watchtower(let issue) = sidebar { issue } else { nil }
    }

    var body: some View {
        Group {
            if items.isEmpty {
                emptyState
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                List(selection: $selection) {
                    ForEach(items) { item in
                        ItemRow(item: item, reason: sidebar == .trash
                                    ? TrashText.short(item)
                                    : issue.flatMap { findings.reason(for: $0, item: item.id) })
                            .tag(item.id)
                            .contextMenu { contextMenu(for: item) }
                    }
                }
                .listStyle(.inset)
            }
        }
        // An inset, not a VStack sibling: the header must not add to the column's minimum height.
        .safeAreaInset(edge: .top, spacing: 0) {
            if let issue {
                VStack(spacing: 0) {
                    WatchtowerHeader(issue: issue, findings: findings)
                    Divider()
                }
                .background(.bar)
            }
        }
        .navigationTitle(sidebar.title)
        .navigationSubtitle(sidebar == .trash ? "" : ScopePresentation(session.effectiveScope, session: session).title)
        .toolbar {
            if sidebar == .trash && !items.isEmpty {
                ToolbarItem {
                    Button("Esvaziar…", role: .destructive) { handler.emptyTrash() }
                        .help("Apagar de vez todos os itens apagados")
                }
            }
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
            // Without repeating the text: it may be a password (docs/DESIGN.md §23.1).
            ContentUnavailableView(
                "Nada encontrado", systemImage: "magnifyingglass",
                description: Text("A busca olha o título, o usuário e os sites."))
        } else {
            switch sidebar {
            case .kind(let kind):
                ContentUnavailableView {
                    Label(kind.emptyTitle, systemImage: kind.symbolName)
                } actions: {
                    Button(kind.newItemTitle) { handler.new(kind) }
                }
            case .watchtower(let issue):
                watchtowerEmptyState(issue)
            case .trash:
                ContentUnavailableView(
                    "Nenhum item apagado", systemImage: "trash",
                    description: Text("Itens apagados ficam aqui por 30 dias, e dá para restaurá-los. Depois saem do cofre."))
            case .favorites:
                ContentUnavailableView(
                    "Nenhum favorito", systemImage: "star",
                    description: Text("Marque a estrela de um item para vê-lo aqui."))
            case .browser:
                EmptyView() // has a screen of its own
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
    private func watchtowerEmptyState(_ issue: WatchtowerIssue) -> some View {
        if issue == .breached && findings.breaches == nil {
            ContentUnavailableView(
                "Ainda não verificado", systemImage: "magnifyingglass",
                description: Text("Use “Verificar agora” acima para consultar o Have I Been Pwned."))
        } else {
            ContentUnavailableView {
                Label {
                    Text(Self.allClearTitle(issue))
                } icon: {
                    Image(systemName: "checkmark.shield").foregroundStyle(Color.fpSuccess)
                }
            } description: {
                Text("Nada a corrigir aqui.")
            }
        }
    }

    static func allClearTitle(_ issue: WatchtowerIssue) -> String {
        switch issue {
        case .weak: "Nenhuma senha fraca"
        case .reused: "Nenhuma senha repetida"
        case .breached: "Nenhuma senha vazada"
        }
    }

    @ViewBuilder
    private func contextMenu(for item: VaultItem) -> some View {
        if item.isInTrash {
            Button("Restaurar") { handler.restore(item) }
            Divider()
            Button("Apagar de vez…", role: .destructive) { handler.delete(item) }
        } else {
            liveContextMenu(for: item)
        }
    }

    @ViewBuilder
    private func liveContextMenu(for item: VaultItem) -> some View {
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
        if !session.groups.isEmpty {
            let count = selection.contains(item.id) ? selection.count : 1
            Menu(count > 1 ? "Mover \(count) itens para o cofre" : "Mover para o cofre") {
                ForEach(session.groups) { group in
                    Button {
                        handler.moveToGroup(item, group.id)
                    } label: {
                        Label(group.title, systemImage: GroupSymbol(stored: group.vaultGroup?.symbol ?? "").systemName)
                    }
                }
                Divider()
                Button("Sem cofre") { handler.moveToGroup(item, nil) }
            }
        }
        Divider()
        Button("Mover para Itens apagados", role: .destructive) { handler.delete(item) }
    }
}


struct ItemRow: View {
    let item: VaultItem
    /// Watchtower reason shown instead of the subtitle ("Repetida em 3 itens").
    var reason: String?

    var body: some View {
        HStack(spacing: Spacing.md) {
            if item.kind == .mediaAlbum {
                AlbumCover(album: item, size: 40)
            } else {
                ItemIcon(kind: item.kind)
            }
            VStack(alignment: .leading, spacing: 2) {
                Text(item.title.isEmpty ? "Sem título" : item.title)
                    .lineLimit(1)
                if let reason {
                    Label(reason, systemImage: "exclamationmark.triangle")
                        .font(.callout)
                        .foregroundStyle(Color.fpWarning)
                        .lineLimit(1)
                } else {
                    let subtitle = ItemFormatting.subtitle(of: item)
                    if !subtitle.isEmpty {
                        Text(subtitle)
                            .font(.callout)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }
                }
            }
            Spacer(minLength: 0)
            if item.hasPasskey {
                Image(systemName: "person.badge.key.fill")
                    .font(.caption)
                    .foregroundStyle(PasskeyBadge.tint)
                    .accessibilityLabel("Tem passkey")
            }
            if item.requiresConfirmation {
                Image(systemName: "lock.fill")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .accessibilityLabel("Sensível")
            }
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

/// What the issue means and what to do; for breaches, the opt-in check.
private struct WatchtowerHeader: View {
    @Environment(VaultSession.self) private var session
    let issue: WatchtowerIssue
    let findings: WatchtowerFindings
    @State private var isChecking = false
    @State private var error: String?

    var body: some View {
        VStack(alignment: .leading, spacing: Spacing.sm) {
            Text(explanation)
                .font(.callout)
                .foregroundStyle(.secondary)
                .lineLimit(6)
            if issue == .breached {
                HStack(spacing: Spacing.sm) {
                    Button {
                        check()
                    } label: {
                        HStack(spacing: Spacing.xs) {
                            if isChecking { ProgressView().controlSize(.small) }
                            Text(findings.breaches == nil ? "Verificar agora" : "Verificar de novo")
                        }
                    }
                    .disabled(isChecking)
                    if let checked = session.breachCheckedAt {
                        Text("Verificado às \(checked.formatted(date: .omitted, time: .shortened))")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
                if let error { InlineError(message: error) }
            }
        }
        .padding(Spacing.lg)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var explanation: String {
        switch issue {
        case .weak:
            "Senhas fáceis de adivinhar. Troque-as no site e use o gerador (⌘⇧G) para criar senhas novas."
        case .reused:
            "A mesma senha em mais de um site: se um deles vazar, todos ficam expostos. Use uma senha diferente em cada um."
        case .breached:
            "Confere se as senhas aparecem em vazamentos conhecidos (Have I Been Pwned). Só os 5 primeiros "
                + "caracteres do SHA-1 de cada senha saem do Mac; a comparação é feita aqui. O resultado fica só "
                + "na memória e some ao bloquear."
        }
    }

    private func check() {
        isChecking = true
        error = nil
        Task {
            do {
                try await session.checkBreaches()
            } catch {
                self.error = error.localizedDescription
            }
            isChecking = false
        }
    }
}
