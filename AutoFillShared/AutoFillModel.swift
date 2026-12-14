import AuthenticationServices
import FreedomCore
import Foundation
import Observation

/// State of one AutoFill request.
@Observable
final class AutoFillModel {
    enum Mode {
        case passwords
        case oneTimeCodes
    }

    /// A site asking to create a passkey, or to sign in with one (docs/DESIGN.md §17).
    struct PasskeyRequest: Equatable {
        enum Kind: Equatable {
            case assertion(allowed: [Data])
            case registration(userName: String, userHandle: Data)
        }
        var kind: Kind
        var relyingPartyID: String
        var clientDataHash: Data
        /// Sign-in started from a suggestion: that passkey, used as soon as the vault opens.
        var preselected: Data?
    }

    let session = VaultSession(storage: VaultStorage(location: .standard))
    private(set) var mode: Mode = .passwords
    private(set) var passkeyRequest: PasskeyRequest?
    private(set) var sites: [String] = []
    private(set) var preselected: UUID?

    @ObservationIgnored var finishWithPassword: (String, String) -> Void = { _, _ in }
    @ObservationIgnored var finishWithCode: (String) -> Void = { _ in }
    @ObservationIgnored var cancel: () -> Void = {}
    /// (relying party, client data hash, credential ID, attestation object)
    @ObservationIgnored var finishRegistration: (String, Data, Data, Data) -> Void = { _, _, _, _ in }
    /// (user handle, relying party, signature, client data hash, authenticator data, credential ID)
    @ObservationIgnored var finishAssertion: (Data, String, Data, Data, Data, Data) -> Void = { _, _, _, _, _, _ in }
    /// Error shown in the passkey sheet.
    private(set) var passkeyError: String?

    func begin(passkey request: PasskeyRequest) {
        passkeyRequest = request
        begin(.passwords, sites: [request.relyingPartyID])
    }

    func begin(_ mode: Mode, sites: [String], preselected: UUID? = nil) {
        self.mode = mode
        self.sites = sites
        self.preselected = preselected
        session.onPhaseChange = { [weak self] phase in
            guard phase == .unlocked, let self else { return }
            self.session.includeInbox()
            if self.passkeyRequest != nil { self.useSinglePasskeyIfAny() } else { self.fillPreselectedIfAny() }
        }
        Task {
            await session.load()
            if session.phase == .locked, session.touchIDEnabled, session.touchIDAvailable {
                try? await session.unlockWithTouchID()
            }
        }
    }

    /// "banco.com", for the section title.
    var siteName: String? { sites.lazy.compactMap(DomainMatcher.host(of:)).first }

    /// Logins for the page's site (and its subdomains); with 2FA only, when a code is asked.
    var suggestions: [VaultItem] {
        var found: [VaultItem] = []
        for site in sites {
            for item in DomainMatcher.logins(in: session.items, for: site) where !found.contains(where: { $0.id == item.id }) {
                found.append(item)
            }
        }
        return found.filter(isUsable).sorted { $0.title.localizedStandardCompare($1.title) == .orderedAscending }
    }

    func others(search: String) -> [VaultItem] {
        let suggested = Set(suggestions.map(\.id))
        return ItemQuery.results(session.items, selection: .kind(.login), search: search, order: .name)
            .filter { !suggested.contains($0.id) && isUsable($0) }
    }

    func isUsable(_ item: VaultItem) -> Bool {
        guard case .login(let login) = item.content else { return false }
        switch mode {
        case .passwords: return !login.password.isEmpty
        case .oneTimeCodes: return (try? TOTP(parsing: login.oneTimePassword)) != nil
        }
    }

    func fill(_ item: VaultItem) {
        guard case .login(let login) = item.content else { return }
        switch mode {
        case .passwords:
            finishWithPassword(login.username, login.password)
        case .oneTimeCodes:
            if let totp = try? TOTP(parsing: login.oneTimePassword) { finishWithCode(totp.code(at: .now)) }
        }
    }

    private func fillPreselectedIfAny() {
        guard let preselected, let item = session.item(id: preselected) else { return }
        fill(item)
    }

    // MARK: - Passkeys

    /// Passkeys this vault has for the request's site (only the site's allowed ones, when it lists them).
    var passkeyChoices: [(item: VaultItem, passkey: PasskeyCredential)] {
        guard let request = passkeyRequest, case .assertion(let allowed) = request.kind else { return [] }
        return PasskeyAuthenticator.passkeys(in: session.items, relyingPartyID: request.relyingPartyID, allowed: allowed)
            .sorted { $0.item.title.localizedStandardCompare($1.item.title) == .orderedAscending }
    }

    /// Logins of the site a new passkey can join; the one with the same username first.
    var registrationTargets: [VaultItem] {
        guard let request = passkeyRequest, case .registration(let userName, _) = request.kind else { return [] }
        return DomainMatcher.logins(in: session.items, for: request.relyingPartyID).sorted { first, second in
            func same(_ item: VaultItem) -> Bool {
                guard case .login(let login) = item.content else { return false }
                return login.username.caseInsensitiveCompare(userName) == .orderedSame
            }
            if same(first) != same(second) { return same(first) }
            return first.title.localizedStandardCompare(second.title) == .orderedAscending
        }
    }

    /// Signs in with `passkey`.
    func signIn(with passkey: PasskeyCredential) {
        guard let request = passkeyRequest else { return }
        do {
            let assertion = try PasskeyAuthenticator.assert(passkey, clientDataHash: request.clientDataHash)
            finishAssertion(passkey.userHandle, passkey.relyingPartyID, assertion.signature, request.clientDataHash,
                            assertion.authenticatorData, passkey.credentialID)
        } catch {
            passkeyError = "Não foi possível usar a passkey: \(error.localizedDescription)"
        }
    }

    /// Creates the passkey, keeps it in `target` (an existing login of the site) or in a new item, and answers.
    func register(into target: VaultItem?) {
        guard let request = passkeyRequest, case .registration(let userName, let userHandle) = request.kind else { return }
        do {
            let registration = try PasskeyAuthenticator.register(
                relyingPartyID: request.relyingPartyID, userName: userName, userHandle: userHandle,
                clientDataHash: request.clientDataHash)
            var item: VaultItem
            if var existing = target, case .login(var login) = existing.content {
                login.passkeys.append(registration.credential)
                existing.content = .login(login)
                item = existing
            } else {
                item = VaultItem(content: .login(LoginItem(
                    title: Self.title(for: request.relyingPartyID), username: userName, urls: [request.relyingPartyID],
                    passkeys: [registration.credential])))
            }
            item.modifiedAt = .now
            try session.addToInbox(item)
            let identity = ASPasskeyCredentialIdentity(
                relyingPartyIdentifier: request.relyingPartyID, userName: userName,
                credentialID: registration.credential.credentialID, userHandle: userHandle,
                recordIdentifier: item.id.uuidString)
            Task { try? await ASCredentialIdentityStore.shared.saveCredentialIdentities([identity]) }
            finishRegistration(request.relyingPartyID, request.clientDataHash, registration.credential.credentialID,
                               registration.attestationObject)
        } catch {
            passkeyError = "Não foi possível criar a passkey: \(error.localizedDescription)"
        }
    }

    /// Sign-in from a suggestion: no list, use that passkey right after the vault opens.
    private func useSinglePasskeyIfAny() {
        guard let request = passkeyRequest, let wanted = request.preselected,
              let choice = PasskeyAuthenticator.passkeys(in: session.items, relyingPartyID: request.relyingPartyID)
                .first(where: { $0.passkey.credentialID == wanted }) else { return }
        signIn(with: choice.passkey)
    }

    /// "github.com" → "Github", "accounts.google.com" → "Google".
    static func title(for host: String) -> String {
        let labels = host.split(separator: ".").map(String.init)
        let generic: Set<String> = ["com", "net", "org", "br", "gov", "edu", "co", "uk", "io", "app", "www", "login", "accounts", "conta", "auth", "id"]
        let name = labels.dropLast().last { !generic.contains($0) } ?? labels.first ?? host
        return name.prefix(1).uppercased() + name.dropFirst()
    }
}
