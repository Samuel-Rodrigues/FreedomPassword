import FreedomCore
import SwiftUI

/// The "Navegador" on the Mac: address in the toolbar, then tabs, favorites and the page (docs/DESIGN.md §22.3).
struct BrowserView: View {
    @Environment(BrowserModel.self) private var browser
    @Environment(VaultSession.self) private var session
    @State private var showLogins = false
    @State private var address = ""
    @FocusState private var addressFocused: Bool
    @State private var organizing = false
    @State private var showProtection = false
    @State private var showDownloads = false
    @State private var confirmClear = false
    @State private var showClosed = false
    @State private var isFinding = false
    /// The toolbar does not shrink a field, it moves it to the "»" menu: the width is set from the space there is.
    @State private var width: CGFloat = 690

    private var page: BrowserPage? { browser.selectedPage }

    var body: some View {
        VStack(spacing: 0) {
            TabStrip(showClosed: $showClosed)
            Divider()
            if !browser.favorites.isEmpty && page != nil {
                favoritesBar
                Divider()
            }
            if isFinding, let page {
                FindBar(page: page) { isFinding = false }.id(page.id)
                Divider()
            }
            if let page {
                PageView(page: page).id(page.id)
            } else {
                BrowserStartView(organizing: $organizing)
            }
        }
        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { width = $0 }
        .navigationTitle("Navegador")
        .modifier(HiddenToolbarTitle())
        .toolbar { toolbar }
        .overlay(alignment: .bottom) { CopyFeedbackStrip() }
        .refreshesTabsWhileVisible()
        .sheet(isPresented: $organizing) { FavoritesOrganizer() }
        .clearWebsiteDataDialog(isPresented: $confirmClear, browser: browser)
        .focusedSceneValue(\.browserActions, actions)
        .onChange(of: browser.selectedID, initial: true) { _, selected in
            showAddress()
            isFinding = false
            showLogins = false
            addressFocused = selected == nil
        }
        .onChange(of: page?.url) { _, _ in if !addressFocused { showAddress() } }
        .onChange(of: addressFocused) { _, focused in if !focused { showAddress() } }
    }

    private func showAddress() { address = page?.url?.absoluteString ?? "" }

    private func go() {
        guard !address.trimmingCharacters(in: .whitespaces).isEmpty else { return }
        browser.go(to: address)
        addressFocused = false
    }

    @ToolbarContentBuilder
    private var toolbar: some ToolbarContent {
        ToolbarItemGroup(placement: .navigation) {
            Button { page?.goBack() } label: { Label("Voltar", systemImage: "chevron.left") }
                .disabled(page?.canGoBack != true).help("Voltar (⌘[)")
            Button { page?.goForward() } label: { Label("Avançar", systemImage: "chevron.right") }
                .disabled(page?.canGoForward != true).help("Avançar (⌘])")
            if page?.isLoading == true {
                Button { page?.stop() } label: { Label("Parar", systemImage: "xmark") }.help("Parar de carregar")
            } else {
                Button { page?.reload() } label: { Label("Recarregar", systemImage: "arrow.clockwise") }
                    .disabled(page == nil).help("Recarregar (⌘R)")
            }
        }
        ToolbarItem(placement: .principal) { addressField }
        ToolbarItemGroup(placement: .primaryAction) {
            if let page {
                let count = PageLogins.logins(for: page.url, in: session).count
                Button { showLogins = true } label: {
                    HStack(spacing: 3) {
                        Image(systemName: count > 0 && !page.fields.isEmpty ? "key.fill" : "key")
                        if count > 0 { Text("\(count)").monospacedDigit() }
                    }
                    .foregroundStyle(count > 0 && !page.fields.isEmpty ? AnyShapeStyle(Color.fpAccentText) : AnyShapeStyle(.primary))
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel(count == 0 ? "Logins deste site: nenhum" : "Logins deste site: \(count)")
                }
                .help("Logins deste site (⌘\\)")
                .popover(isPresented: $showLogins, arrowEdge: .bottom) {
                    SiteLoginsView(page: page) { showLogins = false }.padding(Spacing.lg).frame(width: 380).frame(maxHeight: 360)
                }
                Button { showProtection = true } label: {
                    let count = page.blockedTrackers.count
                    HStack(spacing: 3) {
                        Image(systemName: browser.isProtected(page.url) ? "checkmark.shield" : "shield.slash")
                        if count > 0 { Text("\(count)").monospacedDigit() }
                    }
                    .foregroundStyle(count > 0 ? AnyShapeStyle(Color.fpSuccess) : AnyShapeStyle(.primary))
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel(count > 0 ? "Proteção, \(count) rastreadores bloqueados" : "Proteção")
                }
                .help(page.blockedTrackers.isEmpty ? "Proteção deste site" : "Rastreadores bloqueados: \(page.blockedTrackers.count) ou mais")
                .popover(isPresented: $showProtection, arrowEdge: .bottom) {
                    ProtectionView(page: page).padding(Spacing.lg).frame(width: 320)
                }
            }
            Button { showDownloads = true } label: {
                Label("Downloads", systemImage: browser.downloads.isRunning ? "arrow.down.circle.fill" : "arrow.down.circle")
            }
            .help("Downloads")
            .popover(isPresented: $showDownloads, arrowEdge: .bottom) {
                DownloadsView(downloads: browser.downloads).frame(width: 340, height: 260)
            }
            Button { browser.lock() } label: { Label("Trancar Navegador", systemImage: "lock") }
                .help("Trancar o Navegador: abrir de novo pede a senha mestra")
            Menu {
                Button("Nova aba", systemImage: "plus") { browser.newTab() }
                Button("Nova aba privada", systemImage: "eye.slash") { browser.newTab(isPrivate: true) }
                Button("Reabrir aba fechada") { browser.reopenTab() }.disabled(!browser.canReopenTab)
                Button("Abas fechadas…") { showClosed = true }
                Divider()
                Button("Buscar na página…") { isFinding = true }.disabled(page == nil)
                Button("Organizar favoritos…") { organizing = true }.disabled(browser.favorites.isEmpty)
                Divider()
                BrowserSettingsMenu(confirmClear: $confirmClear)
            } label: {
                Label("Mais opções", systemImage: "ellipsis.circle")
            }
            .help("Mais opções")
        }
    }

    private var addressField: some View {
        HStack(spacing: 6) {
            Image(systemName: page == nil ? "magnifyingglass" : page?.isSecure == true ? "lock.fill" : "globe")
                .font(.caption).foregroundStyle(.secondary).accessibilityHidden(true)
            TextField("Buscar ou digitar um endereço", text: $address)
                .textFieldStyle(.plain)
                .focused($addressFocused)
                .onSubmit(go)
                .onExitCommand { addressFocused = false }
                .accessibilityLabel("Endereço")
            if let page {
                let isFavorite = browser.isFavorite(page.url)
                Button { browser.toggleFavorite(page) } label: {
                    Label(isFavorite ? "Remover dos favoritos" : "Adicionar aos favoritos", systemImage: isFavorite ? "star.fill" : "star")
                        .labelStyle(.iconOnly)
                }
                .buttonStyle(.borderless)
                .help(isFavorite ? "Remover dos favoritos (⌘D)" : "Adicionar aos favoritos (⌘D)")
            }
        }
        .padding(.horizontal, 10)
        .frame(height: 28)
        .frame(width: min(720, max(180, width - 500)))
        .background(.quaternary.opacity(0.6), in: RoundedRectangle(cornerRadius: 8))
        .overlay {
            if addressFocused { RoundedRectangle(cornerRadius: 8).strokeBorder(Color.fpAccentText, lineWidth: 2) }
        }
    }

    private var favoritesBar: some View {
        ScrollView(.horizontal) {
            HStack(spacing: Spacing.xs) {
                ForEach(browser.favorites) { favorite in
                    Button {
                        if let url = URL(string: favorite.url) { browser.open(url) }
                    } label: {
                        HStack(spacing: 6) {
                            SiteTile(entry: favorite, size: 14)
                            Text(favorite.displayTitle).font(.callout).lineLimit(1).frame(maxWidth: 140, alignment: .leading).fixedSize()
                        }
                        .padding(.horizontal, Spacing.sm)
                        .frame(height: 24)
                        .contentShape(.rect)
                    }
                    .buttonStyle(.plain)
                    .help(favorite.url)
                    .contextMenu {
                        Button("Abrir em nova aba") {
                            if let url = URL(string: favorite.url) { browser.openTab(url, isPrivate: browser.isPrivate) }
                        }
                        Button("Remover dos favoritos", role: .destructive) { browser.removeFavorite(favorite.id) }
                    }
                }
            }
            .padding(.horizontal, Spacing.sm)
        }
        .scrollIndicators(.never)
        .frame(height: 30)
    }

    private var actions: BrowserActions {
        BrowserActions(
            newTab: {
                browser.newTab()
                addressFocused = true
            },
            newPrivateTab: {
                browser.newTab(isPrivate: true)
                addressFocused = true
            },
            closeTab: browser.selectedID.map { id in { browser.close(id) } },
            reopenTab: browser.canReopenTab ? { browser.reopenTab() } : nil,
            showClosed: { showClosed = true },
            focusAddress: { addressFocused = true },
            reload: page.map { page in { page.reload() } },
            goBack: page?.canGoBack == true ? { page?.goBack() } : nil,
            goForward: page?.canGoForward == true ? { page?.goForward() } : nil,
            toggleFavorite: page.map { page in { browser.toggleFavorite(page) } },
            find: page.map { _ in { isFinding = true } },
            showLogins: page.map { _ in { showLogins = true } })
    }
}

/// The address takes the place of the window title (macOS 15+; before that both show).
private struct HiddenToolbarTitle: ViewModifier {
    func body(content: Content) -> some View {
        if #available(macOS 15, *) { content.toolbar(removing: .title) } else { content }
    }
}

/// Menu bar commands while the browser is on screen (see `AppCommands`).
struct BrowserActions {
    var newTab: () -> Void
    var newPrivateTab: () -> Void
    var closeTab: (() -> Void)?
    var reopenTab: (() -> Void)?
    var showClosed: () -> Void
    var focusAddress: () -> Void
    var reload: (() -> Void)?
    var goBack: (() -> Void)?
    var goForward: (() -> Void)?
    var toggleFavorite: (() -> Void)?
    var find: (() -> Void)?
    var showLogins: (() -> Void)?
}

extension FocusedValues {
    @Entry var browserActions: BrowserActions?
}

private struct TabStrip: View {
    @Environment(BrowserModel.self) private var browser
    @Binding var showClosed: Bool

    var body: some View {
        HStack(spacing: Spacing.xs) {
            if browser.isPrivate {
                Button { browser.newTab() } label: { Label("Privadas", systemImage: "eye.slash").font(.callout.weight(.medium)) }
                    .buttonStyle(.borderless)
                    .help("Voltar para as abas normais")
                    .padding(.horizontal, Spacing.xs)
            } else if !browser.privateTabs.isEmpty {
                Button { browser.isPrivate = true } label: { Label("Privadas (\(browser.privateTabs.count))", systemImage: "eye.slash") }
                    .labelStyle(.iconOnly)
                    .buttonStyle(.borderless)
                    .help("Ver as abas privadas (\(browser.privateTabs.count))")
                    .padding(.horizontal, Spacing.xs)
            }
            GeometryReader { space in
                let count = browser.visibleTabs.count + (browser.selectedID == nil ? 1 : 0)
                let width = min(220, max(110, (space.size.width - CGFloat(max(count - 1, 0)) * 4) / CGFloat(max(count, 1))))
                ScrollViewReader { scroll in
                    ScrollView(.horizontal) {
                        HStack(spacing: 4) {
                            ForEach(browser.visibleTabs) { tab in TabButton(tab: tab).frame(width: width).id(tab.id) }
                            if browser.selectedID == nil { startTab.frame(width: width).id("start") }
                        }
                    }
                    .scrollIndicators(.never)
                    .task(id: [browser.selectedID?.uuidString ?? "", "\(browser.visibleTabs.count)"]) {
                        // After the layout: a new tab is not there to scroll to yet.
                        try? await Task.sleep(for: .milliseconds(50))
                        if let id = browser.selectedID { scroll.scrollTo(id) } else { scroll.scrollTo("start") }
                    }
                }
            }
            .frame(height: 28)
            Button { browser.newTab(isPrivate: browser.isPrivate) } label: {
                Label("Nova aba", systemImage: "plus").labelStyle(.iconOnly).frame(width: 28, height: 28).contentShape(.rect)
            }
            .buttonStyle(.borderless)
            .help("Nova aba (⌘T)")
            Button { showClosed = true } label: {
                Label("Abas fechadas", systemImage: "clock.arrow.circlepath").labelStyle(.iconOnly).frame(width: 28, height: 28).contentShape(.rect)
            }
            .buttonStyle(.borderless)
            .help("Abas fechadas e favoritos removidos")
            .popover(isPresented: $showClosed, arrowEdge: .bottom) { ClosedTabsPopover { showClosed = false } }
        }
        .padding(.horizontal, Spacing.sm)
        .padding(.vertical, 5)
        .background(.bar)
    }

    private var startTab: some View {
        Label("Nova aba", systemImage: browser.isPrivate ? "eye.slash" : "globe")
            .fontWeight(.semibold)
            .lineLimit(1)
            .padding(.horizontal, 10)
            .frame(maxWidth: .infinity, alignment: .leading)
            .frame(height: 28)
            .background(.primary.opacity(0.14), in: RoundedRectangle(cornerRadius: 7))
            .accessibilityAddTraits(.isSelected)
    }
}

private struct ClosedTabsPopover: View {
    let close: () -> Void
    @Environment(BrowserModel.self) private var browser
    @State private var confirmForget = false

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Text("Fechadas").font(.headline)
                Spacer()
                Button("Limpar tudo…", role: .destructive) { confirmForget = true }
                    .disabled(browser.closedTabs.isEmpty && browser.removedFavorites.isEmpty)
            }
            .padding(.horizontal, Spacing.lg)
            .padding(.top, Spacing.md)
            ClosedTabsView(opened: close)
        }
        .frame(width: 420, height: 460)
        .forgetClosedDialog(isPresented: $confirmForget, browser: browser)
    }
}

private struct TabButton: View {
    @Environment(BrowserModel.self) private var browser
    let tab: BrowserEntry
    @State private var isHovering = false

    var body: some View {
        let isSelected = browser.selectedID == tab.id
        HStack(spacing: 2) {
            Button { browser.select(tab.id) } label: {
                HStack(spacing: 7) {
                    SiteTile(entry: tab)
                    Text(tab.displayTitle).fontWeight(isSelected ? .semibold : .regular).lineLimit(1)
                    Spacer(minLength: 0)
                    if !tab.device.isEmpty, tab.device != BrowserModel.deviceName {
                        Image(systemName: tab.deviceSymbol).font(.caption).foregroundStyle(.secondary)
                            .accessibilityLabel("Aberta no \(tab.device)")
                    }
                }
                .padding(.leading, 10)
                .frame(height: 28)
                .contentShape(.rect)
            }
            .buttonStyle(.plain)
            .accessibilityAddTraits(isSelected ? .isSelected : [])
            Button { browser.close(tab.id) } label: {
                Image(systemName: "xmark").font(.system(size: 9, weight: .bold)).frame(width: 22, height: 22).contentShape(.rect)
            }
            .buttonStyle(.borderless)
            .accessibilityLabel("Fechar aba \(tab.displayTitle)")
            .help("Fechar aba")
        }
        .background(.primary.opacity(isSelected ? 0.14 : isHovering ? 0.06 : 0),
                    in: RoundedRectangle(cornerRadius: 7))
        .onHover { isHovering = $0 }
        .help(tab.device.isEmpty || tab.device == BrowserModel.deviceName ? tab.url : "\(tab.url)\nAberta no \(tab.device)")
        .contextMenu {
            Button("Fechar aba") { browser.close(tab.id) }
            Button("Fechar as outras") { for other in browser.visibleTabs where other.id != tab.id { browser.close(other.id) } }
        }
    }
}

private struct FindBar: View {
    let page: BrowserPage
    let close: () -> Void
    @State private var text = ""
    @State private var notFound = false
    @FocusState private var isFocused: Bool

    var body: some View {
        HStack(spacing: Spacing.sm) {
            TextField("Buscar na página", text: $text)
                .textFieldStyle(.roundedBorder)
                .frame(maxWidth: 260)
                .focused($isFocused)
                .onSubmit { find(backwards: false) }
                .onExitCommand(perform: close)
            Button("Anterior", systemImage: "chevron.up") { find(backwards: true) }
            Button("Próximo", systemImage: "chevron.down") { find(backwards: false) }
            if notFound { Text("Nada encontrado").font(.callout).foregroundStyle(.secondary) }
            Spacer()
            Button("Fechar busca", systemImage: "xmark", action: close)
        }
        .labelStyle(.iconOnly)
        .buttonStyle(.borderless)
        .padding(.horizontal, Spacing.md)
        .padding(.vertical, 6)
        .onAppear { isFocused = true }
        .onChange(of: text) { notFound = false }
    }

    private func find(backwards: Bool) {
        guard !text.isEmpty else { return }
        Task { notFound = !(await page.find(text, backwards: backwards)) }
    }
}
