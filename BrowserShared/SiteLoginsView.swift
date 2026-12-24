import FreedomCore
import SwiftUI

/// "Logins deste site": fill or copy, for the site on screen (popover on the Mac, sheet on the iPhone).
struct SiteLoginsView: View {
    @Environment(VaultSession.self) private var session
    let page: BrowserPage
    let done: () -> Void
    @State private var error: String?

    var body: some View {
        let logins = PageLogins.logins(for: page.url, in: session)
        VStack(alignment: .leading, spacing: Spacing.md) {
            VStack(alignment: .leading, spacing: 2) {
                Text("Logins deste site").font(.headline).accessibilityAddTraits(.isHeader)
                Text(page.url?.host() ?? "").font(.callout).foregroundStyle(.secondary).lineLimit(1).truncationMode(.head)
            }
            if logins.isEmpty {
                Text("Nenhum login salvo para este site. Confira se o endereço está no campo “site” do login, no seu cofre.")
                    .font(.callout).foregroundStyle(.secondary)
            }
            ScrollView {
                VStack(spacing: Spacing.sm) {
                    ForEach(logins) { SiteLoginRow(item: $0, page: page, done: done, error: $error) }
                }
            }
            .scrollBounceBehavior(.basedOnSize)
            if let error { InlineError(message: error) }
        }
    }
}

/// One login: who it is, "Preencher", and the copies in a menu.
struct SiteLoginRow: View {
    @Environment(AppModel.self) private var model
    let item: VaultItem
    let page: BrowserPage
    let done: () -> Void
    @Binding var error: String?
    @State private var isFilling = false

    var body: some View {
        let hasCode = PageLogins.totp(of: item) != nil
        // A page that only asks for the code gets the code.
        let part: PageLogins.Part = hasCode && page.fields.code && !page.fields.login ? .code : .login
        HStack(spacing: Spacing.md) {
            ItemIcon(kind: .login, size: 32)
            VStack(alignment: .leading, spacing: 1) {
                HStack(spacing: 4) {
                    Text(item.title.isEmpty ? "Sem título" : item.title).fontWeight(.medium).lineLimit(1)
                    if item.requiresConfirmation {
                        Image(systemName: "hand.raised").font(.caption).foregroundStyle(.secondary).accessibilityLabel("Sensível")
                    }
                }
                Text(part == .code ? "Código de verificação" : ItemFormatting.subtitle(of: item))
                    .font(.callout).foregroundStyle(.secondary).lineLimit(1)
            }
            Spacer(minLength: Spacing.sm)
            Button(part == .code ? "Preencher código" : "Preencher") { fill(part) }
                .buttonStyle(.borderedProminent)
                .disabled(isFilling)
                .fixedSize()
            Menu {
                if part == .login && hasCode { Button("Preencher código") { fill(.code) } }
                if case .login(let login) = item.content {
                    if !login.username.isEmpty {
                        Button("Copiar usuário") { copy(login.username, "Usuário copiado", isSecret: false) }
                    }
                    if !login.password.isEmpty {
                        Button("Copiar senha") { copySecret("a senha", "Senha copiada") { $0.password } }
                    }
                    if hasCode {
                        Button("Copiar código") {
                            copySecret("o código", "Código copiado") { (try? TOTP(parsing: $0.oneTimePassword))?.code(at: .now) ?? "" }
                        }
                    }
                }
            } label: {
                Label("Mais opções de \(item.title)", systemImage: "ellipsis.circle").labelStyle(.iconOnly)
                    #if os(iOS)
                    .frame(width: 44, height: 44)
                    #endif
            }
            .menuStyle(.button)
            .buttonStyle(.borderless)
            .menuIndicator(.hidden)
            .fixedSize()
        }
        .frame(minHeight: 44)
    }

    private func fill(_ part: PageLogins.Part) {
        error = nil
        isFilling = true
        Task {
            defer { isFilling = false }
            do throws(PageLogins.Failure) {
                try await PageLogins.fill(part, of: item.id, in: page, session: model.session, gate: model.confirmationGate)
                done()
            } catch {
                self.error = error.errorDescription
            }
        }
    }

    private func copySecret(_ what: String, _ message: String, value: @escaping (LoginItem) -> String) {
        let id = item.id
        Task {
            guard await model.confirmationGate.confirm(for: item, reason: "copiar \(what) de “\(item.title)”"),
                  case .login(let login)? = model.session.item(id: id)?.content else { return }
            copy(value(login), message, isSecret: true)
        }
    }

    private func copy(_ value: String, _ message: String, isSecret: Bool) {
        guard !value.isEmpty, model.session.isUnlocked else { return }
        model.clipboard.copy(value, message: message, isSecret: isSecret,
                             clearAfter: UserDefaults.standard.integer(forKey: SettingsKey.clipboardClearSeconds))
    }
}
