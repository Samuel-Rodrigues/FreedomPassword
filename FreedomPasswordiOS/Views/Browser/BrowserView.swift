import FreedomCore
import SwiftUI
import WebKit

/// The "Navegador" tab: the page, with address and buttons at the bottom (docs/DESIGN.md §22.3).
struct BrowserView: View {
    @Environment(BrowserModel.self) private var browser
    @Environment(VaultSession.self) private var session
    @State private var showLogins = false
    /// Page (tab, site and fields) whose login card was used or closed.
    @State private var hiddenCard: String?
    @State private var address = ""
    @FocusState private var addressFocused: Bool
    @State private var showTabs = false
    @State private var organizing = false
    @State private var showProtection = false
    @State private var showDownloads = false
    @State private var confirmClear = false

    private var page: BrowserPage? { browser.selectedPage }

    var body: some View {
        Group {
            if showTabs {
                BrowserTabsView { showTabs = false }
            } else {
                main
            }
        }
        .refreshesTabsWhileVisible()
    }

    private var main: some View {
        VStack(spacing: 0) {
            if let page {
                PageView(page: page).id(page.id)
            } else {
                BrowserStartView(organizing: $organizing) { showTabs = true }
                    .scrollDismissesKeyboard(.interactively)
            }
            if let page { loginCard(page) }
            Divider()
            bottomBar
        }
        // The page makes room for its own keyboard; only the address bar rides on top of one.
        .ignoresSafeArea(addressFocused ? [] : .keyboard, edges: .bottom)
        .sheet(isPresented: $organizing) { FavoritesOrganizer() }
        .sheet(isPresented: $showDownloads) {
            NavigationStack {
                DownloadsView(downloads: browser.downloads)
                    .navigationTitle("Downloads")
                    .navigationBarTitleDisplayMode(.inline)
                    .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Concluído") { showDownloads = false } } }
            }
        }
        .sheet(isPresented: $showProtection) {
            if let page {
                ProtectionView(page: page)
                    .padding(Spacing.xl)
                    .frame(maxHeight: .infinity, alignment: .top)
                    .presentationDetents([.medium])
                    .presentationDragIndicator(.visible)
            }
        }
        .sheet(isPresented: $showLogins) {
            if let page {
                SiteLoginsView(page: page) { showLogins = false }
                    .padding(Spacing.xl)
                    .frame(maxHeight: .infinity, alignment: .top)
                    .presentationDetents([.medium, .large])
                    .presentationDragIndicator(.visible)
            }
        }
        .clearWebsiteDataDialog(isPresented: $confirmClear, browser: browser)
    }

    /// "Login deste site": shows up when the page has a field for it, above the address.
    @ViewBuilder
    private func loginCard(_ page: BrowserPage) -> some View {
        let logins = page.fields.isEmpty || addressFocused ? [] : PageLogins.logins(for: page.url, in: session)
            .filter { page.fields.login || PageLogins.totp(of: $0) != nil }
        let key = "\(page.id) \(page.url?.host() ?? "") \(page.fields.login) \(page.fields.code)"
        if let first = logins.first, hiddenCard != key {
            LoginCard(first: first, count: logins.count, page: page, showAll: { showLogins = true }, close: { hiddenCard = key })
        }
    }

    private var bottomBar: some View {
        VStack(spacing: 2) {
            HStack(spacing: Spacing.sm) {
                addressField
                if addressFocused { Button("Cancelar") { addressFocused = false } }
            }
            .padding(.horizontal, Spacing.md)
            .padding(.top, Spacing.sm)
            if addressFocused {
                Color.clear.frame(height: Spacing.sm)
            } else {
                buttons
            }
        }
        .background(.bar)
    }

    private var addressField: some View {
        HStack(spacing: Spacing.sm) {
            Image(systemName: page == nil || addressFocused ? "magnifyingglass" : page?.isSecure == true ? "lock.fill" : "globe")
                .font(.footnote).foregroundStyle(.secondary).accessibilityHidden(true)
            if addressFocused || page == nil {
                TextField("Buscar ou digitar um endereço", text: $address)
                    .focused($addressFocused)
                    .keyboardType(.webSearch)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .submitLabel(.go)
                    .onSubmit(go)
                    .accessibilityLabel("Endereço")
                if addressFocused && !address.isEmpty {
                    icon("Apagar o texto", "xmark.circle.fill") { address = "" }.foregroundStyle(.secondary)
                }
            } else if let page {
                // The site alone: it is what tells a real bank from a fake one, and it must not be cut off.
                Button {
                    address = page.url?.absoluteString ?? ""
                    addressFocused = true
                } label: {
                    Text(page.url?.host() ?? "").lineLimit(1).truncationMode(.head)
                        .foregroundStyle(Color.primary)
                        .frame(maxWidth: .infinity, minHeight: 44)
                        .contentShape(.rect)
                }
                .accessibilityLabel("Endereço: \(page.url?.host() ?? "")")
                .accessibilityHint("Toque para mudar")
                if page.isLoading {
                    icon("Parar", "xmark") { page.stop() }
                } else {
                    icon("Recarregar", "arrow.clockwise") { page.reload() }
                }
            }
        }
        .padding(.leading, Spacing.md)
        .frame(minHeight: 44)
        .background(Color(uiColor: .secondarySystemFill), in: RoundedRectangle(cornerRadius: 12))
    }

    private func icon(_ title: String, _ symbol: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Label(title, systemImage: symbol).labelStyle(.iconOnly).frame(width: 44, height: 44).contentShape(.rect)
        }
    }

    private func go() {
        guard !address.trimmingCharacters(in: .whitespaces).isEmpty else { return }
        browser.go(to: address)
        address = ""
        addressFocused = false
    }

    private var buttons: some View {
        HStack {
            icon("Voltar", "chevron.left") { page?.goBack() }.disabled(page?.canGoBack != true)
            Spacer()
            icon("Avançar", "chevron.right") { page?.goForward() }.disabled(page?.canGoForward != true)
            Spacer()
            let isFavorite = browser.isFavorite(page?.url)
            icon(isFavorite ? "Remover dos favoritos" : "Adicionar aos favoritos", isFavorite ? "star.fill" : "star") {
                if let page { browser.toggleFavorite(page) }
            }
            .disabled(page == nil)
            Spacer()
            Button(action: openTabs) {
                Text("\(browser.visibleTabs.count)")
                    .font(.caption.weight(.bold)).monospacedDigit()
                    .frame(minWidth: 22, minHeight: 22)
                    .overlay(RoundedRectangle(cornerRadius: 6).strokeBorder(lineWidth: 1.8))
                    .frame(width: 44, height: 44)
                    .contentShape(.rect)
            }
            .accessibilityLabel("Abas abertas: \(browser.visibleTabs.count)")
            Spacer()
            moreMenu
        }
        .padding(.horizontal, Spacing.md)
    }

    private func openTabs() {
        Task {
            await page?.updateSnapshot()
            showTabs = true
        }
    }

    private var moreMenu: some View {
        Menu {
            Section {
                Button("Nova aba", systemImage: "plus") { browser.newTab() }
                Button("Nova aba privada", systemImage: "eye.slash") { browser.newTab(isPrivate: true) }
                Button("Reabrir aba fechada", systemImage: "arrow.uturn.backward") { browser.reopenTab() }.disabled(!browser.canReopenTab)
            }
            if let page {
                Section {
                    let count = page.blockedTrackers.count
                    Button(count > 0 ? "Proteção deste site (\(count))" : "Proteção deste site", systemImage: "checkmark.shield") { showProtection = true }
                    Button("Logins deste site", systemImage: "key") { showLogins = true }
                    Button("Buscar na página", systemImage: "magnifyingglass") {
                        page.webView.findInteraction?.presentFindNavigator(showingReplace: false)
                    }
                    if let url = page.url { ShareLink(item: url) { Label("Compartilhar", systemImage: "square.and.arrow.up") } }
                }
            }
            Section {
                Button("Downloads", systemImage: "arrow.down.circle") { showDownloads = true }
                Button("Organizar favoritos", systemImage: "star") { organizing = true }.disabled(browser.favorites.isEmpty)
                BrowserSettingsMenu(confirmClear: $confirmClear)
            }
            Section { Button("Trancar Navegador", systemImage: "lock") { browser.lock() } }
        } label: {
            Label("Mais opções", systemImage: "ellipsis").labelStyle(.iconOnly).frame(width: 44, height: 44).contentShape(.rect)
        }
    }
}

private struct LoginCard: View {
    let first: VaultItem
    let count: Int
    let page: BrowserPage
    let showAll: () -> Void
    let close: () -> Void
    @State private var error: String?

    var body: some View {
        VStack(alignment: .leading, spacing: Spacing.xs) {
            HStack {
                Text(count == 1 ? "Login deste site" : "\(count) logins deste site").font(.footnote.weight(.semibold)).foregroundStyle(.secondary)
                Spacer()
                if count > 1 { Button("Ver todos", action: showAll).font(.footnote).frame(minHeight: 32) }
                Button(action: close) {
                    Image(systemName: "xmark").font(.footnote.weight(.semibold)).foregroundStyle(.secondary).frame(width: 44, height: 32)
                }
                .accessibilityLabel("Fechar")
            }
            SiteLoginRow(item: first, page: page, done: close, error: $error)
            if let error { InlineError(message: error) }
        }
        .padding(.leading, Spacing.lg)
        .padding(.trailing, Spacing.sm)
        .padding(.vertical, Spacing.sm)
        .background(.bar)
        .overlay(alignment: .top) { Divider() }
    }
}

/// Every tab as a card: synced ones and, apart, the private ones of this iPhone.
private struct BrowserTabsView: View {
    @Environment(BrowserModel.self) private var browser
    @Environment(CloudSync.self) private var cloudSync
    @State private var confirmCloseAll = false
    @State private var confirmForget = false
    @State private var showsClosed = false
    let done: () -> Void

    private enum Side { case tabs, isPrivate, closed }
    private var side: Binding<Side> {
        Binding(get: { showsClosed ? .closed : browser.isPrivate ? .isPrivate : .tabs }, set: { side in
            showsClosed = side == .closed
            browser.isPrivate = side == .isPrivate
        })
    }

    var body: some View {
        let tabs = browser.visibleTabs
        let nothingClosed = browser.closedTabs.isEmpty && browser.removedFavorites.isEmpty
        VStack(spacing: 0) {
            HStack {
                Text(showsClosed ? "Fechadas" : tabs.count == 1 ? "1 aba" : "\(tabs.count) abas").font(.title.bold()).accessibilityAddTraits(.isHeader)
                Spacer()
                let isShared = !browser.isPrivate && cloudSync.isSharingTabs
                Label(isShared ? "Sincronizadas" : "Só neste iPhone",
                      systemImage: browser.isPrivate ? "eye.slash" : isShared ? "checkmark.icloud" : "icloud.slash")
                    .font(.footnote).foregroundStyle(.secondary)
            }
            .padding(.horizontal, Spacing.lg)
            .padding(.vertical, Spacing.sm)
            Picker("Tipo de aba", selection: side) {
                Text("Abas").tag(Side.tabs)
                Text("Privadas").tag(Side.isPrivate)
                Text("Fechadas").tag(Side.closed)
            }
            .pickerStyle(.segmented)
            .padding(.horizontal, Spacing.lg)
            if showsClosed {
                ClosedTabsView(opened: done)
            } else {
                ScrollView {
                    if tabs.isEmpty {
                        ContentUnavailableView(browser.isPrivate ? "Nenhuma aba privada" : "Nenhuma aba aberta", systemImage: "square.on.square")
                            .padding(.top, 80)
                    }
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 150), spacing: 14)], spacing: 14) {
                        ForEach(tabs) { card($0) }
                    }
                    .padding(Spacing.lg)
                }
            }
            Divider()
            HStack {
                if showsClosed {
                    Button("Limpar tudo", role: .destructive) { confirmForget = true }.disabled(nothingClosed)
                } else {
                    Button("Fechar todas", role: .destructive) { confirmCloseAll = true }.disabled(tabs.isEmpty)
                }
                Spacer()
                Button {
                    browser.newTab(isPrivate: browser.isPrivate)
                    done()
                } label: {
                    Label("Nova aba", systemImage: "plus").labelStyle(.iconOnly).font(.title3).frame(width: 44, height: 44)
                }
                Spacer()
                Button("Concluído", action: done).fontWeight(.semibold)
            }
            .frame(minHeight: 52)
            .padding(.horizontal, Spacing.lg)
            .background(.bar)
        }
        .background(Color(uiColor: .systemGroupedBackground))
        .forgetClosedDialog(isPresented: $confirmForget, browser: browser)
        .confirmationDialog("Fechar todas as abas?", isPresented: $confirmCloseAll, titleVisibility: .visible) {
            Button("Fechar \(tabs.count) \(tabs.count == 1 ? "aba" : "abas")", role: .destructive) { browser.closeAll() }
        } message: {
            Text(browser.isPrivate ? "Os dados dos sites dessas abas também somem." : cloudSync.isSharingTabs ? "Elas fecham em todos os seus aparelhos e ficam em “Fechadas”." : "Elas ficam em “Fechadas” por \(TrashText.days) dias.")
        }
    }

    private func card(_ tab: BrowserEntry) -> some View {
        let isSelected = browser.selectedID == tab.id
        return VStack(spacing: 0) {
            HStack(spacing: 7) {
                SiteTile(entry: tab, size: 20)
                Text(tab.displayTitle).font(.subheadline.weight(.semibold)).lineLimit(1)
                Spacer(minLength: 0)
                Button { browser.close(tab.id) } label: {
                    Image(systemName: "xmark").font(.footnote.weight(.semibold)).foregroundStyle(.secondary).frame(width: 44, height: 44)
                }
                .accessibilityLabel("Fechar aba \(tab.displayTitle)")
            }
            .padding(.leading, 10)
            Button {
                browser.select(tab.id)
                done()
            } label: {
                VStack(spacing: 0) {
                    Color(uiColor: .secondarySystemBackground)
                        .frame(height: 110)
                        .overlay(alignment: .top) {
                            if let snapshot = browser.pages[tab.id]?.snapshot {
                                Image(uiImage: snapshot).resizable().scaledToFill()
                            } else {
                                SiteTile(entry: tab, size: 44).frame(maxHeight: .infinity)
                            }
                        }
                        .clipped()
                    Label("Aberta no \(tab.device)", systemImage: tab.deviceSymbol)
                        .font(.caption).foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity, minHeight: 30, alignment: .leading)
                        .padding(.horizontal, 10)
                }
                .contentShape(.rect)
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Abrir \(tab.displayTitle), \(tab.siteName)")
            .accessibilityAddTraits(isSelected ? .isSelected : [])
        }
        .background(Color(uiColor: .systemBackground))
        .clipShape(RoundedRectangle(cornerRadius: 14))
        .overlay(RoundedRectangle(cornerRadius: 14).strokeBorder(isSelected ? AnyShapeStyle(Color.fpAccentText) : AnyShapeStyle(.separator),
                                                                 lineWidth: isSelected ? 3 : 1))
    }
}
