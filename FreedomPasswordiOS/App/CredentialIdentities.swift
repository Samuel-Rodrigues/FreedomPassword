import AuthenticationServices
import FreedomCore
import os

/// Keeps the system's list of AutoFill suggestions (shown above the keyboard) in step with the vault. Only the site,
/// the username and the item's ID go there; passwords and codes stay in the vault and are given out by the
/// extension after Face ID.
enum CredentialIdentities {
    static func update(from items: [VaultItem]) async {
        let store = ASCredentialIdentityStore.shared
        guard await store.state().isEnabled else { return }
        var identities: [any ASCredentialIdentity] = []
        for item in items {
            guard case .login(let login) = item.content else { continue }
            let hosts = Set(login.urls.compactMap(DomainMatcher.host(of:)))
            for host in hosts {
                let service = ASCredentialServiceIdentifier(identifier: host, type: .domain)
                if !login.password.isEmpty {
                    identities.append(ASPasswordCredentialIdentity(
                        serviceIdentifier: service, user: login.username, recordIdentifier: item.id.uuidString))
                }
                if #available(iOS 18.0, *), (try? TOTP(parsing: login.oneTimePassword)) != nil {
                    identities.append(ASOneTimeCodeCredentialIdentity(
                        serviceIdentifier: service, label: login.username.isEmpty ? item.title : login.username,
                        recordIdentifier: item.id.uuidString))
                }
            }
        }
        do {
            try await store.replaceCredentialIdentities(identities)
        } catch {
            Log.app.error("AutoFill suggestions not updated: \(error.localizedDescription, privacy: .public)")
        }
    }

    static var isEnabled: Bool {
        get async { await ASCredentialIdentityStore.shared.state().isEnabled }
    }
}
