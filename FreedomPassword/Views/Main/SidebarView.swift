import FreedomCore
import SwiftUI

struct SidebarView: View {
    @Environment(VaultSession.self) private var session
    @Environment(BrowserModel.self) private var browser
    @Binding var selection: SidebarSelection?
    @Binding var groupEditor: GroupEditorRequest?
    @Binding var showGroupManager: Bool

    var body: some View {
        List(selection: $selection) {
            Section {
                row(.all, title: "Todos", symbol: "square.stack")
                row(.favorites, title: "Favoritos", symbol: "star")
            }
            if !session.isHidden(.browser) {
                Section("Web") {
                    Label(SidebarSelection.browser.title, systemImage: ItemKind.browser.symbolName)
                        .badge(browser.openTabs.count)
                        .tag(SidebarSelection.browser)
                        .accessibilityValue(browser.openTabs.count == 1 ? "1 aba" : "\(browser.openTabs.count) abas")
                }
            }
            Section("Tipos") {
                ForEach(session.listedKinds, id: \.self) { kind in
                    row(.kind(kind), title: kind.pluralName, symbol: kind.symbolName)
                }
            }
            Section("Vigilância") {
                ForEach(WatchtowerIssue.allCases, id: \.self) { issue in
                    watchtowerRow(issue)
                }
            }
            Section {
                Label("Itens apagados", systemImage: "trash")
                    .badge(session.trashedItems.count)
                    .tag(SidebarSelection.trash)
            }
        }
        .listStyle(.sidebar)
        .safeAreaInset(edge: .top, spacing: 0) {
            ScopeSwitcher(groupEditor: $groupEditor, showGroupManager: $showGroupManager)
                .padding(.horizontal, Spacing.md)
                .padding(.vertical, Spacing.sm)
        }
        .safeAreaInset(edge: .bottom) {
            VStack(alignment: .leading, spacing: Spacing.sm) {
                SyncStatusButton()
                Button {
                    session.lock()
                } label: {
                    Label("Bloquear", systemImage: "lock")
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                .buttonStyle(.borderless)
                .help("Bloquear o cofre (⌘L)")
            }
            .padding(.horizontal, Spacing.lg)
            .padding(.vertical, Spacing.md)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(.bar) // the list scrolls under it in a short window
        }
    }

    private func watchtowerRow(_ issue: WatchtowerIssue) -> some View {
        let count = ItemQuery.count(session.scopedItems, in: .watchtower(issue), findings: session.findings)
        return Label(issue.title, systemImage: issue.symbolName)
            .badge(count)
            .tag(SidebarSelection.watchtower(issue))
            .accessibilityValue(count > 0 ? issue.countLabel(count) : "nenhum problema")
    }

    private func row(_ value: SidebarSelection, title: String, symbol: String) -> some View {
        Label(title, systemImage: symbol)
            .badge(ItemQuery.count(session.scopedItems, in: value))
            .tag(value)
    }
}

/// iCloud status in the sidebar footer; a click syncs now (docs/DESIGN.md §10.1).
private struct SyncStatusButton: View {
    @Environment(CloudSync.self) private var cloudSync

    var body: some View {
        let status = cloudSync.status
        if let warning = cloudSync.securityWarning {
            Label("Mudança recusada", systemImage: "exclamationmark.shield")
                .font(.caption)
                .foregroundStyle(Color.fpWarning)
                .help(warning)
                .accessibilityLabel("Aviso de segurança: \(warning)")
        }
        Button {
            Task { await cloudSync.syncNow() }
        } label: {
            Label(status.title, systemImage: status.symbolName)
                .font(.caption)
                .foregroundStyle(status.detail == nil ? Color.secondary : Color.fpWarning)
                .lineLimit(1)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
        .buttonStyle(.borderless)
        .disabled(!cloudSync.isRunning)
        .help(status.detail ?? (cloudSync.isRunning ? "Sincronizar agora" : "Ative a sincronização em Ajustes › Cofre"))
        .accessibilityLabel("iCloud: \(status.title)")
    }
}
