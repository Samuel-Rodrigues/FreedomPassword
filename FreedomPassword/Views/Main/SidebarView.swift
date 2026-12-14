import FreedomCore
import SwiftUI

struct SidebarView: View {
    @Environment(VaultSession.self) private var session
    @Binding var selection: SidebarSelection?

    var body: some View {
        List(selection: $selection) {
            Section("Cofre") {
                row(.all, title: "Todos", symbol: "square.stack")
                row(.favorites, title: "Favoritos", symbol: "star")
            }
            Section("Tipos") {
                ForEach(ItemKind.allCases, id: \.self) { kind in
                    row(.kind(kind), title: kind.pluralName, symbol: kind.symbolName)
                }
            }
        }
        .listStyle(.sidebar)
        .safeAreaInset(edge: .bottom) {
            Button {
                session.lock()
            } label: {
                Label("Bloquear", systemImage: "lock")
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            .buttonStyle(.borderless)
            .padding(.horizontal, Spacing.lg)
            .padding(.vertical, Spacing.md)
            .help("Bloquear o cofre (⌘L)")
        }
    }

    private func row(_ value: SidebarSelection, title: String, symbol: String) -> some View {
        Label(title, systemImage: symbol)
            .badge(ItemQuery.count(session.items, in: value))
            .tag(value)
    }
}
