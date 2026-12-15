import FreedomCore
import SwiftUI

/// Summary of weak, reused and breached passwords, each leading to its list (docs/DESIGN.md §12.3).
struct WatchtowerView: View {
    @Environment(VaultSession.self) private var session

    var body: some View {
        NavigationStack {
            List {
                Section {
                    ForEach(WatchtowerIssue.allCases, id: \.self) { issue in
                        NavigationLink(value: issue) { summaryRow(issue) }
                    }
                } header: {
                    if !session.groups.isEmpty {
                        Text("Cofre: \(ScopePresentation(session.effectiveScope, session: session).title)")
                    }
                } footer: {
                    Text("A verificação de vazamentos consulta o Have I Been Pwned só quando você pede. Só os 5 primeiros caracteres do SHA-1 de cada senha saem do iPhone; a comparação é feita aqui.")
                }
            }
            .listStyle(.insetGrouped)
            .navigationTitle("Vigilância")
            .navigationDestination(for: WatchtowerIssue.self) { WatchtowerIssueView(issue: $0) }
            .navigationDestination(for: UUID.self) { ItemDetailView(itemID: $0) }
        }
    }

    private func summaryRow(_ issue: WatchtowerIssue) -> some View {
        let count = ItemQuery.count(session.scopedItems, in: .watchtower(issue), findings: session.findings)
        let unchecked = issue == .breached && session.breaches == nil
        return HStack(spacing: Spacing.md) {
            Image(systemName: issue.symbolName).font(.title2)
                .foregroundStyle(count > 0 ? Color.fpWarning : (unchecked ? Color.secondary : Color.fpSuccess))
                .frame(width: 32)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text(issue.title).font(.body.weight(.semibold))
                Text(unchecked ? "Ainda não verificado" : (count > 0 ? issue.countLabel(count) : "Nada a corrigir"))
                    .font(.subheadline).foregroundStyle(.secondary)
            }
            Spacer()
            if count > 0 { Text("\(count)").font(.headline).foregroundStyle(Color.fpWarning).accessibilityHidden(true) }
        }
        .frame(minHeight: 60)
        .accessibilityElement(children: .combine)
    }
}

private struct WatchtowerIssueView: View {
    @Environment(VaultSession.self) private var session
    let issue: WatchtowerIssue
    @State private var isChecking = false
    @State private var error: String?

    private var items: [VaultItem] {
        ItemQuery.results(session.scopedItems, selection: .watchtower(issue), search: "", order: .name, findings: session.findings)
    }

    var body: some View {
        List {
            if issue == .breached {
                Section {
                    Button(action: check) {
                        HStack {
                            if isChecking { ProgressView() }
                            Text(session.breaches == nil ? "Verificar vazamentos agora" : "Verificar de novo")
                        }
                        .frame(minHeight: 44)
                    }
                    .disabled(isChecking)
                    if let error { InlineError(message: error) }
                } footer: {
                    if let checked = session.breachCheckedAt {
                        Text("Verificado às \(checked.formatted(date: .omitted, time: .shortened)). O resultado fica só na memória.")
                    }
                }
            }
            if items.isEmpty && !(issue == .breached && session.breaches == nil) {
                Section {
                    Label("Nada a corrigir aqui", systemImage: "checkmark.shield").foregroundStyle(Color.fpSuccess)
                }
            } else {
                Section {
                    ForEach(items) { item in
                        NavigationLink(value: item.id) {
                            ItemRowView(item: item, reason: session.findings.reason(for: issue, item: item.id))
                        }
                    }
                }
            }
        }
        .listStyle(.insetGrouped)
        .navigationTitle(issue.title)
    }

    private func check() {
        isChecking = true
        error = nil
        Task {
            do { try await session.checkBreaches() } catch { self.error = error.localizedDescription }
            isChecking = false
        }
    }
}
