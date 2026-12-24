import FreedomCore
import SwiftUI

/// Closed tabs of one day, for "Fechadas".
struct ClosedDay: Identifiable, Equatable {
    let id: Date
    let title: String
    let tabs: [BrowserEntry]

    /// Newest day first; inside it, the last closed first. `tabs` come in that order.
    static func group(_ tabs: [BrowserEntry], now: Date = .now, calendar: Calendar = .current) -> [ClosedDay] {
        let days = Dictionary(grouping: tabs) { calendar.startOfDay(for: $0.removedAt ?? now) }
        return days.keys.sorted(by: >).map { day in
            let title = if calendar.isDate(day, inSameDayAs: now) {
                "Hoje"
            } else if let yesterday = calendar.date(byAdding: .day, value: -1, to: now), calendar.isDate(day, inSameDayAs: yesterday) {
                "Ontem"
            } else {
                day.formatted(.dateTime.day().month(.wide).locale(Locale(identifier: "pt_BR")))
            }
            return ClosedDay(id: day, title: title, tabs: days[day] ?? [])
        }
    }
}

/// "Fechadas" (docs/DESIGN.md §24): the trash of the browser. Closed tabs by day, like a history, and removed favorites.
struct ClosedTabsView: View {
    /// A tab was opened again: whatever covers the page can go.
    let opened: () -> Void
    @Environment(BrowserModel.self) private var browser
    @State private var search = ""

    var body: some View {
        let tabs = browser.closedTabs.filter(matches), favorites = browser.removedFavorites.filter(matches)
        VStack(spacing: 0) {
            if !browser.closedTabs.isEmpty || !browser.removedFavorites.isEmpty {
                searchField
            }
            if tabs.isEmpty && favorites.isEmpty {
                ContentUnavailableView(search.isEmpty ? "Nenhuma aba fechada" : "Nada encontrado",
                                       systemImage: search.isEmpty ? "clock.arrow.circlepath" : "magnifyingglass",
                                       description: Text(search.isEmpty
                                           ? "Abas fechadas e favoritos removidos ficam aqui por \(TrashText.days) dias. Abas privadas nunca aparecem."
                                           : "A busca olha o título e o endereço."))
                    .frame(maxHeight: .infinity)
            } else {
                List {
                    if !favorites.isEmpty {
                        Section("Favoritos removidos") { ForEach(favorites) { row($0, isFavorite: true) } }
                    }
                    ForEach(ClosedDay.group(tabs)) { day in
                        Section(day.title) { ForEach(day.tabs) { row($0, isFavorite: false) } }
                    }
                    Text("Somem depois de \(TrashText.days) dias. Abas privadas nunca aparecem aqui.")
                        .font(.footnote).foregroundStyle(.secondary)
                        .listRowBackground(Color.clear)
                }
                #if os(iOS)
                .listStyle(.insetGrouped)
                #else
                .listStyle(.inset)
                #endif
            }
        }
    }

    private var searchField: some View {
        HStack(spacing: Spacing.sm) {
            Image(systemName: "magnifyingglass").font(.footnote).foregroundStyle(.secondary).accessibilityHidden(true)
            TextField("Buscar nas fechadas", text: $search)
                .textFieldStyle(.plain)
                .autocorrectionDisabled()
                #if os(iOS)
                .textInputAutocapitalization(.never)
                #endif
        }
        .padding(.horizontal, Spacing.md)
        #if os(iOS)
        .frame(minHeight: 44)
        #else
        .frame(minHeight: 28)
        #endif
        .background(.quaternary.opacity(0.6), in: RoundedRectangle(cornerRadius: Radius.block))
        .padding(.horizontal, Spacing.lg)
        .padding(.vertical, Spacing.sm)
    }

    private func matches(_ entry: BrowserEntry) -> Bool {
        search.split(whereSeparator: \.isWhitespace).allSatisfy { term in
            [entry.title, entry.url].contains { $0.range(of: term, options: [.caseInsensitive, .diacriticInsensitive]) != nil }
        }
    }

    private func row(_ entry: BrowserEntry, isFavorite: Bool) -> some View {
        HStack(spacing: Spacing.md) {
            SiteTile(entry: entry, size: 28)
            VStack(alignment: .leading, spacing: 1) {
                HStack(spacing: Spacing.xs) {
                    if isFavorite {
                        Image(systemName: "star").font(.caption).foregroundStyle(.secondary).accessibilityLabel("Favorito")
                    }
                    Text(entry.displayTitle).lineLimit(1)
                }
                Text(detail(entry, isFavorite: isFavorite)).font(.footnote).foregroundStyle(.secondary).lineLimit(isFavorite ? 2 : 1)
            }
            .accessibilityElement(children: .combine)
            Spacer(minLength: Spacing.sm)
            Button { bringBack(entry, isFavorite: isFavorite) } label: { TouchLabel(title: isFavorite ? "Restaurar" : "Abrir") }
                .buttonStyle(.borderless)
                .accessibilityLabel("\(isFavorite ? "Restaurar" : "Abrir") \(entry.displayTitle)")
            #if os(macOS)
            Button { browser.forget(entry) } label: {
                Image(systemName: "xmark").frame(width: 24, height: 24).contentShape(Rectangle())
            }
                .buttonStyle(.borderless)
                .foregroundStyle(.secondary)
                .accessibilityLabel("Apagar \(entry.displayTitle) da lista")
                .help("Apagar da lista")
            #endif
        }
        #if os(iOS)
        .swipeActions { Button("Apagar", role: .destructive) { browser.forget(entry) }.tint(Color.fpDanger) }
        #endif
        .contextMenu {
            Button(isFavorite ? "Restaurar favorito" : "Abrir de novo") { bringBack(entry, isFavorite: isFavorite) }
            Button("Apagar da lista", role: .destructive) { browser.forget(entry) }
        }
    }

    /// "exemplo.com · 14:32"; a favorite says how long it still stays.
    private func detail(_ entry: BrowserEntry, isFavorite: Bool) -> String {
        guard let removedAt = entry.removedAt else { return entry.siteName }
        return "\(entry.siteName) · \(isFavorite ? TrashText.left(removedAt) : removedAt.formatted(date: .omitted, time: .shortened))"
    }

    private func bringBack(_ entry: BrowserEntry, isFavorite: Bool) {
        if isFavorite {
            browser.restoreFavorite(entry.id)
        } else {
            browser.reopen(entry.id)
            opened()
        }
    }
}

extension View {
    func forgetClosedDialog(isPresented: Binding<Bool>, browser: BrowserModel) -> some View {
        confirmationDialog("Limpar todas as fechadas?", isPresented: isPresented, titleVisibility: .visible) {
            Button("Limpar tudo", role: .destructive) { browser.forgetClosed() }
            Button("Cancelar", role: .cancel) {}
        } message: {
            Text("As abas fechadas e os favoritos removidos saem de todos os seus aparelhos e não dá para recuperar.")
        }
    }
}
