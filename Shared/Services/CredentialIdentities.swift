import AuthenticationServices
import FreedomCore
import Observation
import os

/// Keeps the system's list of AutoFill suggestions (shown above the keyboard) in step with the vault. Only the site,
/// the username and the item's ID go there (and, for passkeys, the credential ID); passwords, codes and passkey keys
/// stay in the vault and are given out by the extension after Face ID.
enum CredentialIdentities {
    static func update(from items: [VaultItem]) async {
        let store = ASCredentialIdentityStore.shared
        guard await store.state().isEnabled else { return }
        var identities: [any ASCredentialIdentity] = []
        for item in items {
            guard case .login(let login) = item.content else { continue }
            for passkey in login.passkeys {
                identities.append(ASPasskeyCredentialIdentity(
                    relyingPartyIdentifier: passkey.relyingPartyID, userName: passkey.userName,
                    credentialID: passkey.credentialID, userHandle: passkey.userHandle,
                    recordIdentifier: item.id.uuidString))
            }
            let hosts = Set(login.urls.compactMap(DomainMatcher.host(of:)))
            for host in hosts {
                let service = ASCredentialServiceIdentifier(identifier: host, type: .domain)
                if !login.password.isEmpty {
                    identities.append(ASPasswordCredentialIdentity(
                        serviceIdentifier: service, user: login.username, recordIdentifier: item.id.uuidString))
                }
                if #available(iOS 18.0, macOS 15.0, *), (try? TOTP(parsing: login.oneTimePassword)) != nil {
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

/// Refreshes the suggestions whenever the decrypted items change (unlock, edits, sync), a second after the last change.
@MainActor
final class CredentialIdentitySync {
    private let session: VaultSession
    private var pending: Task<Void, Never>?

    init(session: VaultSession) {
        self.session = session
    }

    func start() {
        withObservationTracking {
            _ = session.items
        } onChange: { [weak self] in
            Task { @MainActor in
                guard let self else { return }
                self.schedule()
                self.start()
            }
        }
    }

    private func schedule() {
        guard session.isUnlocked else { return }
        pending?.cancel()
        pending = Task { [weak self] in
            try? await Task.sleep(for: .seconds(1))
            guard !Task.isCancelled, let self, self.session.isUnlocked else { return }
            await CredentialIdentities.update(from: self.session.items)
        }
    }
}
