import Foundation
import FreedomCore
import Testing
@testable import FreedomPassword

@MainActor
@Suite("Passkeys from the AutoFill extension")
struct PasskeyInboxTests {
    static let password = "senha mestra de teste longa"

    private func passkey(_ rp: String) throws -> PasskeyCredential {
        try PasskeyAuthenticator.register(relyingPartyID: rp, userName: "ana", userHandle: Data([1]),
                                          clientDataHash: Data(repeating: 7, count: 32)).credential
    }

    @Test func extensionInboxIsTakenIntoTheVault() async throws {
        let location = makeTemporaryLocation()
        let keys = InMemorySecretKeyStore()
        let app = makeSession(location: location, secretKeys: keys)
        await app.load()
        _ = try await app.createVault(password: Self.password)
        app.finishSetup()
        let login = VaultItem(content: .login(LoginItem(title: "GitHub", username: "ana", password: "x", urls: ["github.com"])))
        try app.save(login)

        // The extension (another session on the same folder) adds a passkey to the existing login and a new item.
        let extensionSession = makeSession(location: location, secretKeys: keys)
        await extensionSession.load()
        try await extensionSession.unlock(password: Self.password)
        var withPasskey = try #require(extensionSession.item(id: login.id))
        guard case .login(var content) = withPasskey.content else { Issue.record("not a login"); return }
        content.passkeys = [try passkey("github.com")]
        withPasskey.content = .login(content)
        try extensionSession.addToInbox(withPasskey)
        let onlyPasskey = VaultItem(content: .login(LoginItem(title: "GitLab", username: "ana", passkeys: [try passkey("gitlab.com")])))
        try extensionSession.addToInbox(onlyPasskey)
        #expect(PasskeyAuthenticator.passkeys(in: extensionSession.items, relyingPartyID: "gitlab.com").count == 1)

        // Meanwhile the app changed the password of the same login: both changes survive.
        var edited = try #require(app.item(id: login.id))
        edited.content = .login(LoginItem(title: "GitHub", username: "ana", password: "nova", urls: ["github.com"]))
        try app.save(edited)

        #expect(try app.absorbInbox() == 2)
        guard case .login(let merged) = app.item(id: login.id)?.content else { Issue.record("missing"); return }
        #expect(merged.password == "nova")
        #expect(merged.passkeys.count == 1)
        #expect(app.item(id: onlyPasskey.id) != nil)
        #expect(!FileManager.default.fileExists(atPath: location.inboxURL.path))
        #expect(try app.absorbInbox() == 0)
    }

    @Test func editingKeepsPasskeys() throws {
        let item = VaultItem(content: .login(LoginItem(title: "GitHub", passkeys: [try passkey("github.com")])))
        var draft = ItemDraft(item: item)
        draft.password = "nova"
        guard case .login(let saved) = draft.item(from: item).content else { Issue.record("not a login"); return }
        #expect(saved.passkeys.count == 1)
    }
}
