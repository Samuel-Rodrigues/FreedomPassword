import CoreImage
import CoreImage.CIFilterBuiltins
import Foundation
import FreedomCore
import Testing
@testable import FreedomPassword

/// Breach API stand-in: answers from a fixed table and records the prefixes it was asked for.
final class FakeBreachFetcher: BreachRangeFetching, @unchecked Sendable {
    private let lock = NSLock()
    private var asked: [String] = []
    let breached: [String: Int]

    init(breached: [String: Int]) {
        self.breached = breached
    }

    var prefixesAsked: [String] { lock.withLock { asked } }

    func range(prefix: String) async throws -> String {
        lock.withLock { asked.append(prefix) }
        var lines = ["0000000000000000000000000000000000A:0"] // padding line
        for (password, count) in breached {
            let parts = PwnedPasswords.hashParts(of: password)
            if parts.prefix == prefix { lines.append("\(parts.suffix):\(count)") }
        }
        return lines.joined(separator: "\r\n")
    }
}

@MainActor
@Suite("Stage 3 in the app")
struct StageThreeTests {
    static let password = "cavalo correto bateria grampo"

    func unlockedSession(fetcher: FakeBreachFetcher = FakeBreachFetcher(breached: [:])) async throws -> VaultSession {
        let defaults = UserDefaults(suiteName: "FreedomPasswordTests-\(UUID().uuidString)")!
        let session = VaultSession(
            storage: VaultStorage(location: makeTemporaryLocation()), secretKeys: InMemorySecretKeyStore(),
            biometrics: FakeBiometrics(), breachFetcher: fetcher, iterations: testIterations, defaults: defaults)
        await session.load()
        _ = try await session.createVault(password: Self.password)
        session.finishSetup()
        return session
    }

    @Test func savingANewPasswordKeepsTheOldOneInHistory() async throws {
        let session = try await unlockedSession()
        var item = VaultItem.login("Banco", password: "antiga-1")
        try session.save(item)
        item.content = .login(LoginItem(title: "Banco", password: "nova-2"))
        try session.save(item)
        guard case .login(let login) = session.items.first?.content else {
            Issue.record("expected a login")
            return
        }
        #expect(login.password == "nova-2")
        #expect(login.passwordHistory.map(\.password) == ["antiga-1"])

        // Favoriting does not touch the history.
        try session.toggleFavorite(id: item.id)
        guard case .login(let again) = session.items.first?.content else { return }
        #expect(again.passwordHistory.count == 1)
    }

    @Test func watchtowerFollowsTheItems() async throws {
        let session = try await unlockedSession()
        let weak = VaultItem.login("Fraca", password: "123456")
        let a = VaultItem.login("A", password: "q7#Vt9!mZ2$wLp4&")
        let b = VaultItem.login("B", password: "q7#Vt9!mZ2$wLp4&")
        for item in [weak, a, b] { try session.save(item) }
        #expect(session.watchtower.weak == [weak.id])
        #expect(Set(session.watchtower.reused.keys) == [a.id, b.id])
        #expect(ItemQuery.results(session.items, selection: .watchtower(.reused), search: "", order: .name,
                                  findings: session.findings).map(\.title) == ["A", "B"])
        #expect(session.findings.reason(for: .reused, item: a.id) == "Repetida em 2 itens")

        try session.moveToTrash(id: b.id)
        #expect(session.watchtower.reused.isEmpty)
    }

    @Test func breachCheckSendsOnlyPrefixesAndIsClearedOnLock() async throws {
        let fetcher = FakeBreachFetcher(breached: ["123456": 37_359_195])
        let session = try await unlockedSession(fetcher: fetcher)
        let leaked = VaultItem.login("Vazada", password: "123456")
        let leakedToo = VaultItem.login("Vazada 2", password: "123456")
        let safe = VaultItem.login("Segura", password: "q7#Vt9!mZ2$wLp4&")
        for item in [leaked, leakedToo, safe] { try session.save(item) }

        #expect(session.breaches == nil)
        try await session.checkBreaches()
        #expect(session.breaches == [leaked.id: 37_359_195, leakedToo.id: 37_359_195])
        #expect(session.findings.reason(for: .breached, item: leaked.id)?.hasPrefix("Em 37") == true)
        // One request per distinct prefix, each exactly 5 hex characters.
        #expect(Set(fetcher.prefixesAsked).count == fetcher.prefixesAsked.count)
        #expect(fetcher.prefixesAsked.allSatisfy { $0.count == 5 && $0.allSatisfy(\.isHexDigit) })

        // Changing a password forgets its old result.
        try session.save(VaultItem(content: .login(LoginItem(title: "Vazada", password: "outra-senha-boa!")),
                               id: leaked.id, createdAt: leaked.createdAt))
        #expect(session.breaches?[leaked.id] == nil)

        session.lock()
        #expect(session.breaches == nil)
        #expect(session.breachCheckedAt == nil)
    }

    @Test func draftValidatesTheTwoFactorKey() {
        var draft = ItemDraft(kind: .login)
        draft.title = "Banco"
        #expect(draft.oneTimePasswordProblem == nil)
        draft.oneTimePassword = "isto não é base32"
        #expect(draft.oneTimePasswordProblem != nil)
        draft.oneTimePassword = " JBSWY3DPEHPK3PXP "
        #expect(draft.oneTimePasswordProblem == nil)
        guard case .login(let login) = draft.content else { return }
        #expect(login.oneTimePassword == "JBSWY3DPEHPK3PXP")
    }

    @Test func readsTheTwoFactorLinkFromAQRImage() throws {
        let link = "otpauth://totp/Banco:samuel?secret=JBSWY3DPEHPK3PXP&issuer=Banco"
        #expect(try QRCodeReader.oneTimePasswordLink(in: Self.qrImage(link)) == link)
        #expect(throws: QRCodeReader.ReadError.notTwoFactor) {
            try QRCodeReader.oneTimePasswordLink(in: Self.qrImage("https://example.com"))
        }
        let blank = CIImage(color: .white).cropped(to: CGRect(x: 0, y: 0, width: 200, height: 200))
        #expect(throws: QRCodeReader.ReadError.noCode) { try QRCodeReader.oneTimePasswordLink(in: blank) }
    }

    static func qrImage(_ text: String) -> CIImage {
        let filter = CIFilter.qrCodeGenerator()
        filter.message = Data(text.utf8)
        filter.correctionLevel = "M"
        // Scale up with a white margin so the detector sees clean modules.
        let code = filter.outputImage!.transformed(by: CGAffineTransform(scaleX: 8, y: 8))
        let background = CIImage(color: .white).cropped(to: code.extent.insetBy(dx: -40, dy: -40))
        return code.composited(over: background)
    }

    @Test func generatorRecipeRoundTrips() throws {
        let recipe = PasswordRecipe(kind: .passphrase, wordCount: 7, separator: " ", capitalizeWords: true)
        let data = try JSONEncoder().encode(recipe)
        #expect(try JSONDecoder().decode(PasswordRecipe.self, from: data) == recipe)
    }
}
