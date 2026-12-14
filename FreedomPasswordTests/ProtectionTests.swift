import AppKit
import Foundation
import FreedomCore
import Testing
@testable import FreedomPassword

@MainActor
@Suite("Extra protections")
struct ProtectionTests {
    static let password = "cavalo correto bateria grampo"

    final class Counter {
        var asks = 0
        var runs = 0
    }

    @Test func ordinaryItemsRunWithoutAsking() async {
        let counter = Counter()
        let gate = ConfirmationGate { _ in counter.asks += 1; return true }
        gate.perform(for: .login("Comum"), reason: "x") { counter.runs += 1 }
        #expect(counter.runs == 1)
        #expect(counter.asks == 0)
    }

    @Test func sensitiveItemsAskOnceWithinTheGracePeriod() async throws {
        let counter = Counter()
        let gate = ConfirmationGate { _ in counter.asks += 1; return true }
        let item = VaultItem(content: .login(LoginItem(title: "Banco")), requiresConfirmation: true)
        gate.perform(for: item, reason: "mostrar") { counter.runs += 1 }
        try await Task.sleep(for: .milliseconds(50))
        #expect(counter.asks == 1)
        #expect(counter.runs == 1)

        gate.perform(for: item, reason: "copiar") { counter.runs += 1 } // within 30 s: no new prompt
        #expect(counter.asks == 1)
        #expect(counter.runs == 2)

        #expect(!gate.isConfirmed(item.id, now: .now.addingTimeInterval(ConfirmationGate.gracePeriod + 1)))
        let other = VaultItem(content: .login(LoginItem(title: "Outro")), requiresConfirmation: true)
        #expect(!gate.isConfirmed(other.id)) // the grace period is per item

        gate.reset() // locking
        #expect(!gate.isConfirmed(item.id))
    }

    @Test func refusedConfirmationDoesNothing() async throws {
        let counter = Counter()
        let gate = ConfirmationGate { _ in counter.asks += 1; return false }
        let item = VaultItem(content: .secureNote(SecureNote(title: "Seed")), requiresConfirmation: true)
        gate.perform(for: item, reason: "mostrar") { counter.runs += 1 }
        try await Task.sleep(for: .milliseconds(50))
        #expect(counter.asks == 1)
        #expect(counter.runs == 0)
        #expect(!gate.isConfirmed(item.id))
    }

    @Test func sensitiveNotesShowNothingInTheList() {
        let note = VaultItem(content: .secureNote(SecureNote(title: "Docs", text: "CPF 000")), requiresConfirmation: true)
        #expect(ItemFormatting.subtitle(of: note) == "Conteúdo oculto")
        #expect(!ItemFormatting.subtitle(of: note).contains("CPF"))
    }

    @Test func sensitiveFlagSurvivesEditing() {
        var draft = ItemDraft(kind: .secureNote)
        draft.title = "Documentos"
        draft.requiresConfirmation = true
        let item = draft.item(from: nil)
        #expect(item.requiresConfirmation)
        var edited = ItemDraft(item: item)
        #expect(edited.requiresConfirmation)
        edited.requiresConfirmation = false
        #expect(!edited.item(from: item).requiresConfirmation)
    }

    @Test func emergencyKitDrill() async throws {
        let session = makeSession()
        await session.load()
        let secretKey = try await session.createVault(password: Self.password)
        session.finishSetup()
        // Typed from paper: lower case, spaces instead of hyphens.
        let typed = secretKey.formatted.lowercased().replacingOccurrences(of: "-", with: " ")
        try await session.verifyRecovery(secretKeyText: typed, password: Self.password)
        await #expect(throws: VaultSession.SessionError.wrongPasswordOrSecretKey) {
            try await session.verifyRecovery(secretKeyText: typed, password: "outra senha")
        }
        await #expect(throws: VaultSession.SessionError.wrongPasswordOrSecretKey) {
            try await session.verifyRecovery(secretKeyText: try SecretKey.generate().formatted, password: Self.password)
        }
        await #expect(throws: FreedomCoreError.invalidSecretKey) {
            try await session.verifyRecovery(secretKeyText: "F1-errada", password: Self.password)
        }
    }

    @Test func masterPasswordNeedsGoodStrength() {
        #expect(PasswordStrength.evaluate("cavalo correto bateria").masterPasswordProblem != nil) // "Razoável"
        #expect(PasswordStrength.evaluate("cavalo correto bateria grampo").masterPasswordProblem == nil)
    }

    @Test func copiedSecretsAreTransientToo() {
        let pasteboard = NSPasteboard(name: NSPasteboard.Name("FreedomPasswordTests-\(UUID().uuidString)"))
        let clipboard = ClipboardManager(pasteboard: pasteboard, tick: .milliseconds(20))
        clipboard.copy("s3nha", message: "Senha copiada", isSecret: true, clearAfter: 60)
        #expect(pasteboard.types?.contains(ClipboardManager.transientType) == true)
        #expect(pasteboard.types?.contains(ClipboardManager.concealedType) == true)
    }
}
