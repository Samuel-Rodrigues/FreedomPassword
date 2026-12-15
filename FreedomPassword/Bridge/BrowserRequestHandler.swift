import AppKit
import FreedomCore
import Foundation

/// Answers the Chrome extension (docs/DESIGN.md §16.1). Every decision is made here, in the app: which logins belong
/// to the tab's site, whether a password may leave the vault (only for the matching site, after Touch ID for
/// sensitive items), what gets saved. The extension and the helper only carry messages.
@MainActor
final class BrowserRequestHandler {
    typealias Request = BrowserBridge.Request
    typealias Response = BrowserBridge.Response

    private let session: VaultSession
    private let gate: ConfirmationGate
    private let copy: (String, String, Bool) -> Void
    private let showApp: () -> Void

    /// Results per list, so a huge vault does not make a huge message.
    static let listLimit = 60

    init(session: VaultSession, gate: ConfirmationGate,
         copy: @escaping (String, String, Bool) -> Void, showApp: @escaping () -> Void) {
        self.session = session
        self.gate = gate
        self.copy = copy
        self.showApp = showApp
    }

    func handle(_ request: Request) async -> Response {
        switch request.type {
        case .status:
            return status(request.id)
        case .openApp:
            showApp()
            return status(request.id)
        case .unlock:
            return await unlock(request.id)
        case .lock:
            session.lock()
            return status(request.id)
        case .copyText:
            // A generated password from the extension's generator: copied like any secret (hidden from clipboard
            // history apps, cleared after the time set in Settings).
            guard let text = request.password, !text.isEmpty, text.count <= 256 else {
                return .failure(request.id, "Nada para copiar.")
            }
            copy(text, "Senha copiada", true)
            return Response(id: request.id)
        case .generate:
            var response = Response(id: request.id)
            response.generated = try? PasswordGenerator.generate(PasswordRecipe())
            return response.generated == nil ? .failure(request.id, "Não foi possível gerar a senha.") : response
        default:
            guard session.isUnlocked else {
                var response = Response.failure(request.id, "O cofre está bloqueado.")
                response.state = session.phase == .needsSetup ? .noVault : .locked
                return response
            }
            return await handleUnlocked(request)
        }
    }

    private func handleUnlocked(_ request: Request) async -> Response {
        switch request.type {
        case .logins:
            return logins(request)
        case .item:
            guard let item = login(request.itemID) else { return .failure(request.id, "Login não encontrado.") }
            var response = Response(id: request.id)
            response.item = summary(item)
            if case .login(let login) = item.content {
                response.sites = Array(Set(login.urls.compactMap(DomainMatcher.host(of:)))).sorted()
            }
            return response
        case .fill:
            return await fill(request)
        case .copy:
            return await copyField(request)
        case .code:
            guard let item = login(request.itemID), let totp = Self.totp(of: item) else {
                return .failure(request.id, "Esse login não tem código 2FA.")
            }
            guard await gate.confirm(for: item, reason: "mostrar o código 2FA de “\(item.title)” no Chrome") else {
                return .failure(request.id, "Cancelado.")
            }
            var response = Response(id: request.id)
            response.code = .init(code: totp.code(at: .now), remaining: totp.secondsRemaining(at: .now), period: totp.period)
            return response
        case .checkSave:
            var response = Response(id: request.id)
            response.saveOutcome = saveOutcome(url: request.url ?? "", username: request.username ?? "",
                                               password: request.password ?? "")
            return response
        case .save:
            return save(request)
        case .status, .openApp, .unlock, .lock, .generate, .copyText:
            return status(request.id)
        }
    }

    // MARK: - Requests

    private func status(_ id: Int) -> Response {
        var response = Response(id: id)
        response.state = switch session.phase {
        case .unlocked: .unlocked
        case .needsSetup: .noVault
        default: .locked
        }
        response.touchID = session.touchIDEnabled && session.touchIDAvailable
        return response
    }

    private func unlock(_ id: Int) async -> Response {
        guard session.phase == .locked else { return status(id) }
        if session.touchIDEnabled && session.touchIDAvailable {
            do {
                try await session.unlockWithTouchID()
                return status(id)
            } catch BiometricError.cancelled {
                return .failure(id, "Cancelado.")
            } catch {
                showApp()
                return .failure(id, "Desbloqueie o cofre no app do Mac.")
            }
        }
        showApp()
        return .failure(id, "Desbloqueie o cofre no app do Mac (a senha mestra nunca é digitada no Chrome).")
    }

    private func logins(_ request: Request) -> Response {
        var response = Response(id: request.id)
        let query = request.query?.trimmingCharacters(in: .whitespaces) ?? ""
        var suggested: [VaultItem] = []
        if let url = request.url, query.isEmpty {
            response.site = DomainMatcher.host(of: url)
            suggested = DomainMatcher.logins(in: session.items, for: url)
                .sorted { $0.title.localizedStandardCompare($1.title) == .orderedAscending }
        }
        let suggestedIDs = Set(suggested.map(\.id))
        let others = ItemQuery.results(session.items, selection: .kind(.login), search: query, order: .name)
            .filter { !suggestedIDs.contains($0.id) }
        response.suggestions = suggested.prefix(Self.listLimit).map(summary)
        response.others = others.prefix(Self.listLimit).map(summary)
        return response
    }

    private func fill(_ request: Request) async -> Response {
        guard let item = login(request.itemID), case .login(let login) = item.content else {
            return .failure(request.id, "Login não encontrado.")
        }
        guard let url = request.url, let host = DomainMatcher.host(of: url),
              login.urls.compactMap(DomainMatcher.host(of:)).contains(where: { DomainMatcher.matches(siteHost: host, itemHost: $0) })
        else {
            return .failure(request.id, "Esse login não é deste site, então não é preenchido aqui. Use Copiar, se tiver certeza.")
        }
        guard await gate.confirm(for: item, reason: "preencher “\(item.title)” no Chrome") else {
            return .failure(request.id, "Cancelado.")
        }
        var response = Response(id: request.id)
        response.credentials = .init(username: login.username, password: login.password)
        return response
    }

    private func copyField(_ request: Request) async -> Response {
        guard let item = login(request.itemID), case .login(let login) = item.content, let field = request.field else {
            return .failure(request.id, "Login não encontrado.")
        }
        switch field {
        case .username:
            guard !login.username.isEmpty else { return .failure(request.id, "Esse login não tem usuário.") }
            copy(login.username, "Usuário copiado", false)
        case .password:
            guard !login.password.isEmpty else { return .failure(request.id, "Esse login não tem senha.") }
            guard await gate.confirm(for: item, reason: "copiar a senha de “\(item.title)”") else {
                return .failure(request.id, "Cancelado.")
            }
            copy(login.password, "Senha copiada", true)
        case .code:
            guard let totp = Self.totp(of: item) else { return .failure(request.id, "Esse login não tem código 2FA.") }
            guard await gate.confirm(for: item, reason: "copiar o código 2FA de “\(item.title)”") else {
                return .failure(request.id, "Cancelado.")
            }
            copy(totp.code(at: .now), "Código copiado", true)
        }
        return Response(id: request.id)
    }

    /// Saves a login typed on a page: new for this site and username, an updated password, or nothing to do.
    private func save(_ request: Request) -> Response {
        guard let url = request.url, let host = DomainMatcher.host(of: url),
              let password = request.password, !password.isEmpty else {
            return .failure(request.id, "Não há senha para salvar.")
        }
        let username = request.username ?? ""
        let existing = DomainMatcher.logins(in: session.items, for: url).first { item in
            guard case .login(let login) = item.content else { return false }
            return login.username.caseInsensitiveCompare(username) == .orderedSame
        }
        var response = Response(id: request.id)
        do {
            if var item = existing, case .login(var login) = item.content {
                guard login.password != password else {
                    response.saveOutcome = .unchanged
                    return response
                }
                login.password = password
                item.content = .login(login)
                try session.save(item)
                response.saveOutcome = .updated
            } else {
                let item = VaultItem(content: .login(LoginItem(title: Self.title(for: host), username: username,
                                                               password: password, urls: [host])))
                try session.save(item)
                response.saveOutcome = .saved
            }
        } catch {
            return .failure(request.id, "Não foi possível salvar: \(error.localizedDescription)")
        }
        return response
    }

    /// For "save": whether the page's login is new, a password change, or already in the vault (no question needed).
    func saveOutcome(url: String, username: String, password: String) -> Response.SaveOutcome? {
        guard session.isUnlocked else { return nil }
        let existing = DomainMatcher.logins(in: session.items, for: url).compactMap { item -> LoginItem? in
            guard case .login(let login) = item.content else { return nil }
            return login.username.caseInsensitiveCompare(username) == .orderedSame ? login : nil
        }.first
        guard let existing else { return .saved }
        return existing.password == password ? .unchanged : .updated
    }

    // MARK: - Helpers

    private func login(_ id: String?) -> VaultItem? {
        guard let id, let uuid = UUID(uuidString: id), let item = session.item(id: uuid), !item.isInTrash,
              item.kind == .login else { return nil }
        return item
    }

    private func summary(_ item: VaultItem) -> BrowserBridge.Summary {
        guard case .login(let login) = item.content else {
            return .init(id: item.id.uuidString, title: item.title, username: "", hasPassword: false, hasCode: false,
                         sensitive: item.requiresConfirmation)
        }
        return .init(id: item.id.uuidString, title: item.title.isEmpty ? "Sem título" : item.title,
                     username: login.username, hasPassword: !login.password.isEmpty,
                     hasCode: Self.totp(of: item) != nil, sensitive: item.requiresConfirmation)
    }

    private static func totp(of item: VaultItem) -> TOTP? {
        guard case .login(let login) = item.content, !login.oneTimePassword.isEmpty else { return nil }
        return try? TOTP(parsing: login.oneTimePassword)
    }

    /// "github.com" → "Github", "app.banco.com.br" → "Banco".
    static func title(for host: String) -> String {
        let labels = host.split(separator: ".").map(String.init)
        let generic: Set<String> = ["com", "net", "org", "br", "gov", "edu", "co", "uk", "io", "app", "www", "login", "accounts", "conta", "auth"]
        let name = labels.dropLast().last { !generic.contains($0) } ?? labels.first ?? host
        return name.prefix(1).uppercased() + name.dropFirst()
    }
}
