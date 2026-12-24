import FreedomCore
import SwiftUI

/// First letter of the site on a color of its own. No icon is downloaded: that would tell sites which favorites exist.
struct SiteTile: View {
    let entry: BrowserEntry
    var size: CGFloat = 16

    private static let colors: [Color] = [
        Color(red: 0.12, green: 0.44, blue: 0.36), Color(red: 0.70, green: 0.22, blue: 0.18), Color(red: 0.54, green: 0.29, blue: 0.03),
        Color(red: 0.29, green: 0.31, blue: 0.41), Color(red: 0.17, green: 0.43, blue: 0.56), Color(red: 0.48, green: 0.24, blue: 0.43),
        Color(red: 0.24, green: 0.42, blue: 0.62), Color(red: 0.37, green: 0.44, blue: 0.12),
    ]

    var body: some View {
        let host = entry.siteName
        let color = Self.colors[host.utf8.reduce(0) { ($0 &* 31 &+ Int($1)) & 0xFFFF } % Self.colors.count]
        Text(host.first.map { String($0).uppercased() } ?? "?")
            .font(.system(size: size * 0.6, weight: .bold))
            .foregroundStyle(.white)
            .frame(width: size, height: size)
            .background(color, in: RoundedRectangle(cornerRadius: size * 0.23))
            .accessibilityHidden(true)
    }
}

extension BrowserEntry {
    /// "banco.example.com" without "www.".
    var siteName: String { ItemFormatting.domain(of: url) ?? url }
    var displayTitle: String { title.isEmpty ? siteName : title }
    var deviceSymbol: String { device == "iPhone" ? "iphone" : "laptopcomputer" }
}

/// "Nova aba": favorites and the tabs open on every device (docs/DESIGN.md §22.3).
struct BrowserStartView: View {
    @Environment(BrowserModel.self) private var browser
    @Environment(CloudSync.self) private var cloudSync
    @Binding var organizing: Bool
    var tileSize: CGFloat = 52
    var showAllTabs: (() -> Void)?

    private static let shortList = 6

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: Spacing.xl) {
                if browser.isPrivate { privateNotice }
                favorites
                if !browser.isPrivate { tabs }
                if let error = browser.saveError { InlineError(message: error) }
                Label(cloudSync.isSharingTabs
                      ? "Favoritos e abas são criptografados com a chave do seu cofre e vão para os seus outros aparelhos."
                      : "Favoritos e abas são criptografados com a chave do seu cofre. Com o iCloud desligado, ficam só neste aparelho.",
                      systemImage: "lock")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity)
            }
            .frame(maxWidth: 640)
            .padding(Spacing.lg)
            .frame(maxWidth: .infinity)
        }
    }

    private var privateNotice: some View {
        VStack(alignment: .leading, spacing: Spacing.xs) {
            Label("Aba privada", systemImage: "eye.slash").font(.headline)
            Text("Não aparece nos outros aparelhos, e os dados dos sites somem ao fechar a última aba privada. "
                 + "Os sites e a rede ainda podem ver o seu acesso.")
                .font(.callout)
                .foregroundStyle(.secondary)
        }
        .padding(Spacing.lg)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(.quaternary.opacity(0.5), in: RoundedRectangle(cornerRadius: Radius.block))
    }

    private var favorites: some View {
        VStack(alignment: .leading, spacing: Spacing.md) {
            HStack {
                Text("Favoritos").font(.title3.weight(.semibold)).accessibilityAddTraits(.isHeader)
                Spacer()
                if !browser.favorites.isEmpty {
                    Button("Organizar…") { organizing = true }.buttonStyle(.borderless)
                }
            }
            if browser.favorites.isEmpty {
                Text("Use a estrela, com um site aberto, para guardá-lo aqui.")
                    .font(.callout).foregroundStyle(.secondary)
            } else {
                LazyVGrid(columns: [GridItem(.adaptive(minimum: tileSize + 24), spacing: Spacing.sm, alignment: .top)], spacing: Spacing.lg) {
                    ForEach(browser.favorites) { favorite in
                        Button {
                            if let url = URL(string: favorite.url) { browser.open(url) }
                        } label: {
                            VStack(spacing: 6) {
                                SiteTile(entry: favorite, size: tileSize)
                                Text(favorite.displayTitle).font(.caption).lineLimit(2).multilineTextAlignment(.center)
                            }
                            .frame(maxWidth: .infinity)
                            .contentShape(.rect)
                        }
                        .buttonStyle(.plain)
                        .help(favorite.url)
                        .contextMenu {
                            Button("Remover dos favoritos", role: .destructive) { browser.removeFavorite(favorite.id) }
                        }
                    }
                }
            }
        }
    }

    @ViewBuilder
    private var tabs: some View {
        let recent = browser.openTabs.sorted { $0.changedAt > $1.changedAt }
        if !recent.isEmpty {
            VStack(alignment: .leading, spacing: Spacing.md) {
                HStack {
                    Text("Abas abertas").font(.title3.weight(.semibold)).accessibilityAddTraits(.isHeader)
                    Spacer()
                    if let showAllTabs, recent.count > Self.shortList {
                        Button("Ver as \(recent.count)", action: showAllTabs).buttonStyle(.borderless)
                    }
                }
                VStack(spacing: 0) {
                    ForEach(recent.prefix(Self.shortList)) { tab in
                        if tab.id != recent.first?.id { Divider().padding(.leading, 50) }
                        Button { browser.select(tab.id) } label: { row(tab) }
                            .buttonStyle(.plain)
                            .contextMenu { Button("Fechar aba", role: .destructive) { browser.close(tab.id) } }
                    }
                }
                .background(.background.secondary, in: RoundedRectangle(cornerRadius: Radius.block))
            }
        }
    }

    private func row(_ tab: BrowserEntry) -> some View {
        HStack(spacing: Spacing.md) {
            SiteTile(entry: tab, size: 26)
            VStack(alignment: .leading, spacing: 1) {
                Text(tab.displayTitle).fontWeight(.medium).lineLimit(1)
                Text(tab.siteName).font(.caption).foregroundStyle(.secondary).lineLimit(1)
            }
            Spacer(minLength: Spacing.sm)
            Label {
                Text("\(tab.device) · \(tab.changedAt.formatted(.relative(presentation: .numeric, unitsStyle: .abbreviated)))")
            } icon: {
                Image(systemName: tab.deviceSymbol)
            }
            .font(.caption)
            .foregroundStyle(.secondary)
            .lineLimit(1)
        }
        .padding(.horizontal, Spacing.md)
        .frame(minHeight: 48)
        .contentShape(.rect)
        .accessibilityElement(children: .combine)
    }
}

/// The page, or why it did not open.
struct PageView: View {
    let page: BrowserPage

    var body: some View {
        ZStack {
            WebViewContainer(page: page)
            if let failure = page.failure {
                ContentUnavailableView {
                    Label(failure.title, systemImage: "exclamationmark.triangle")
                } description: {
                    Text(failure.detail)
                } actions: {
                    Button("Tentar de novo") { page.reload() }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(.background)
            }
        }
        .overlay(alignment: .top) {
            if page.isLoading {
                ProgressView(value: page.progress)
                    .progressViewStyle(.linear)
                    .tint(Color.fpAccentText)
                    .accessibilityLabel("Carregando a página")
            }
        }
        .modifier(PagePrompts(page: page))
    }
}

/// Alerts of the page. Only the buttons answer: SwiftUI also clears the binding when one is pressed.
private struct PagePrompts: ViewModifier {
    let page: BrowserPage
    @State private var text = ""

    func body(content: Content) -> some View {
        content
            .alert(page.prompt?.title ?? "", isPresented: Binding(get: { page.prompt != nil }, set: { _ in }),
                   presenting: page.prompt) { prompt in
                switch prompt.kind {
                case .alert:
                    Button("OK") { page.answer(prompt.id, "") }
                case .confirm:
                    Button("OK") { page.answer(prompt.id, "") }
                    Button("Cancelar", role: .cancel) { page.answer(prompt.id, nil) }
                case .text:
                    TextField("Resposta", text: $text)
                    Button("OK") { page.answer(prompt.id, text) }
                    Button("Cancelar", role: .cancel) { page.answer(prompt.id, nil) }
                case .download:
                    Button("Baixar") { page.answer(prompt.id, "") }
                    Button("Cancelar", role: .cancel) { page.answer(prompt.id, nil) }
                case .externalApp:
                    Button("Abrir") { page.answer(prompt.id, "") }
                    Button("Cancelar", role: .cancel) { page.answer(prompt.id, nil) }
                }
                if page.canSilence {
                    Button("Bloquear avisos desta página", role: .destructive) { page.silence() }
                }
            } message: { prompt in
                Text(prompt.message.prefix(600))
            }
            .onChange(of: page.prompt?.id, initial: true) { _, _ in
                if case .text(let initial) = page.prompt?.kind { text = initial }
            }
    }
}

/// Rename, reorder and remove favorites.
struct FavoritesOrganizer: View {
    @Environment(BrowserModel.self) private var browser
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        #if os(macOS)
        VStack(spacing: 0) {
            Text("Organizar favoritos").font(.headline).padding(Spacing.lg)
            list
            Divider()
            HStack {
                Text("Arraste para mudar a ordem.").font(.callout).foregroundStyle(.secondary)
                Spacer()
                Button("Concluído") { dismiss() }.keyboardShortcut(.defaultAction)
            }
            .padding(Spacing.lg)
        }
        .frame(width: 440, height: 420)
        #else
        NavigationStack {
            list
                .environment(\.editMode, .constant(.active))
                .navigationTitle("Organizar favoritos")
                .navigationBarTitleDisplayMode(.inline)
                .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Concluído") { dismiss() } } }
        }
        #endif
    }

    private var list: some View {
        List {
            ForEach(browser.favorites) { FavoriteRow(favorite: $0) }
                .onMove { browser.moveFavorites(from: $0, to: $1) }
                .onDelete { offsets in
                    let favorites = browser.favorites
                    for offset in offsets { browser.removeFavorite(favorites[offset].id) }
                }
        }
    }
}

private struct FavoriteRow: View {
    @Environment(BrowserModel.self) private var browser
    let favorite: BrowserEntry
    @State private var title = ""
    @FocusState private var isFocused: Bool

    var body: some View {
        HStack(spacing: Spacing.md) {
            SiteTile(entry: favorite, size: 26)
            VStack(alignment: .leading, spacing: 1) {
                TextField("Nome", text: $title)
                    .textFieldStyle(.plain)
                    .focused($isFocused)
                    .onSubmit(save)
                Text(favorite.siteName).font(.caption).foregroundStyle(.secondary).lineLimit(1)
            }
            #if os(macOS)
            Button("Remover", systemImage: "trash", role: .destructive) { browser.removeFavorite(favorite.id) }
                .labelStyle(.iconOnly)
                .buttonStyle(.borderless)
                .help("Remover dos favoritos")
            #endif
        }
        .onChange(of: favorite.title, initial: true) { title = favorite.title }
        .onChange(of: isFocused) { _, focused in if !focused { save() } }
        .onDisappear(perform: save)
    }

    private func save() { browser.renameFavorite(favorite.id, to: title) }
}

/// Downloads of this session.
struct DownloadsView: View {
    let downloads: BrowserDownloads

    var body: some View {
        if downloads.entries.isEmpty {
            ContentUnavailableView("Nenhum download", systemImage: "arrow.down.circle",
                                   description: Text("Os arquivos baixados desde que o app abriu aparecem aqui."))
        } else {
            List(downloads.entries) { entry in
                HStack(spacing: Spacing.md) {
                    Image(systemName: symbol(entry.status)).foregroundStyle(.secondary).accessibilityHidden(true)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(entry.name).lineLimit(1).truncationMode(.middle)
                        switch entry.status {
                        case .running: ProgressView(entry.progress).labelsHidden()
                        case .done: Text("Concluído").font(.caption).foregroundStyle(.secondary)
                        case .failed(let reason): Text(reason).font(.caption).foregroundStyle(Color.fpDanger).lineLimit(2)
                        }
                    }
                    Spacer(minLength: 0)
                    action(entry)
                }
            }
        }
    }

    private func symbol(_ status: BrowserDownloads.Status) -> String {
        switch status {
        case .running: "arrow.down.circle"
        case .done: "checkmark.circle"
        case .failed: "exclamationmark.triangle"
        }
    }

    @ViewBuilder
    private func action(_ entry: BrowserDownloads.Entry) -> some View {
        switch entry.status {
        case .running:
            Button("Cancelar", systemImage: "xmark.circle") { downloads.cancel(entry.id) }
                .labelStyle(.iconOnly).buttonStyle(.borderless)
        case .done:
            #if os(macOS)
            Button("Mostrar no Finder", systemImage: "magnifyingglass.circle") {
                NSWorkspace.shared.activateFileViewerSelecting([entry.file])
            }
            .labelStyle(.iconOnly).buttonStyle(.borderless).help("Mostrar no Finder")
            #else
            ShareLink(item: entry.file) { Label("Salvar ou compartilhar", systemImage: "square.and.arrow.up") }
                .labelStyle(.iconOnly).buttonStyle(.borderless)
            #endif
        case .failed:
            EmptyView()
        }
    }
}

/// What the shield button shows for the site on screen.
struct ProtectionView: View {
    @Environment(BrowserModel.self) private var browser
    let page: BrowserPage

    var body: some View {
        VStack(alignment: .leading, spacing: Spacing.md) {
            Label(page.isSecure ? "Conexão segura (HTTPS)" : "Conexão ainda não confirmada", systemImage: page.isSecure ? "lock" : "lock.slash")
                .foregroundStyle(page.isSecure ? Color.fpSuccess : .secondary)
            Toggle("Bloquear rastreadores neste site", isOn: Binding(
                get: { browser.isProtected(page.url) }, set: { browser.setProtection($0, for: page) }))
            Text(summary).font(.callout).foregroundStyle(.secondary)
            Text("Se algo do site não funcionar, desligue para ele. Volta a ligar quando o app for aberto de novo.")
                .font(.caption).foregroundStyle(.secondary)
        }
        .fixedSize(horizontal: false, vertical: true)
    }

    private var summary: String {
        let names = page.blockedTrackers.sorted()
        if names.isEmpty { return "Nenhum rastreador notado nesta página." }
        return (names.count == 1 ? "Pelo menos 1 bloqueado: " : "Pelo menos \(names.count) bloqueados: ") + names.joined(separator: ", ")
    }
}

/// Search engine and data, for the "Mais opções" menus.
struct BrowserSettingsMenu: View {
    @Environment(BrowserModel.self) private var browser
    @Binding var confirmClear: Bool

    var body: some View {
        @Bindable var browser = browser
        Picker("Buscar com", selection: $browser.searchEngine) {
            ForEach(BrowserAddress.SearchEngine.allCases, id: \.self) { Text($0.name).tag($0) }
        }
        .pickerStyle(.menu)
        Button("Limpar dados dos sites…", systemImage: "trash", role: .destructive) { confirmClear = true }
    }
}

/// The browser, or its master password screen. While locked the browser's view does not exist: its sheets, pop-overs
/// and menu commands go with it.
struct BrowserGate<Content: View>: View {
    @Environment(BrowserModel.self) private var browser
    @ViewBuilder let content: Content

    var body: some View {
        if browser.isOpen {
            content
        } else {
            AreaLockView(title: "Navegador trancado", message: "Digite a senha mestra para ver suas abas e favoritos, mesmo com o cofre aberto.",
                         action: "Abrir Navegador") { try await browser.unlock(password: $0) }
        }
    }
}

extension CloudSync {
    /// Tabs reach the other devices (now or when the connection is back).
    var isSharingTabs: Bool { status != .off && status != .noAccount }
}

/// While the browser is on screen, looks for tabs of other devices now and then: iCloud's notifications do not always come.
private struct BrowserRefresh: ViewModifier {
    @Environment(CloudSync.self) private var cloudSync
    @Environment(\.scenePhase) private var scenePhase

    func body(content: Content) -> some View {
        content.task(id: scenePhase) {
            guard scenePhase == .active else { return }
            while !Task.isCancelled {
                await cloudSync.refresh(ifOlderThan: 15)
                try? await Task.sleep(for: .seconds(60))
            }
        }
    }
}

extension View {
    func refreshesTabsWhileVisible() -> some View { modifier(BrowserRefresh()) }

    func clearWebsiteDataDialog(isPresented: Binding<Bool>, browser: BrowserModel) -> some View {
        confirmationDialog("Limpar os dados dos sites?", isPresented: isPresented, titleVisibility: .visible) {
            Button("Limpar dados", role: .destructive) { Task { await browser.clearWebsiteData() } }
            Button("Cancelar", role: .cancel) {}
        } message: {
            Text("Apaga cookies, cache e o ponto em que você parou nas páginas, só deste aparelho: você sai da sua conta em todos os sites. Abas, favoritos, a lista de fechadas e senhas ficam.")
        }
    }
}
