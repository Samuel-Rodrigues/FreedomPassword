import AppKit
import Foundation
import FreedomCore
import Testing
@testable import FreedomPassword

@Suite("Item draft")
struct ItemDraftTests {
    @Test func newLoginDropsEmptySitesAndAddsScheme() {
        var draft = ItemDraft(kind: .login)
        draft.title = "  Loja  "
        draft.urls = ["loja.example", "", "  "]
        let item = draft.item(from: nil)
        guard case .login(let login) = item.content else {
            Issue.record("expected a login")
            return
        }
        #expect(login.title == "Loja")
        #expect(login.urls == ["https://loja.example"])
    }

    @Test func editingKeepsIdentityAndFavorite() {
        var original = VaultItem.login("Banco", username: "samuel")
        original.isFavorite = true
        var draft = ItemDraft(item: original)
        draft.username = "outro"
        let edited = draft.item(from: original)
        #expect(edited.id == original.id)
        #expect(edited.createdAt == original.createdAt)
        #expect(edited.isFavorite)
        #expect(ItemDraft(item: edited).username == "outro")
    }

    @Test func cardNumberIsStoredAsDigits() {
        var draft = ItemDraft(kind: .card)
        draft.title = "Cartão"
        draft.cardNumber = "4111 1111 1111 1111"
        draft.expirationMonth = 7
        draft.expirationYear = 2031
        guard case .card(let card) = draft.content else {
            Issue.record("expected a card")
            return
        }
        #expect(card.number == "4111111111111111")
        #expect(ItemDraft(item: draft.item(from: nil)).cardNumber == "4111 1111 1111 1111")
    }
}

@MainActor
@Suite("Clipboard")
struct ClipboardTests {
    let pasteboard = NSPasteboard(name: NSPasteboard.Name("FreedomPasswordTests-\(UUID().uuidString)"))

    @Test func secretIsConcealedAndClearedAfterTheDelay() async throws {
        let clipboard = ClipboardManager(pasteboard: pasteboard, tick: .milliseconds(20))
        clipboard.copy("s3nha", message: "Senha copiada", isSecret: true, clearAfter: 3)
        #expect(pasteboard.string(forType: .string) == "s3nha")
        #expect(pasteboard.types?.contains(ClipboardManager.concealedType) == true)
        #expect(clipboard.feedback == .init(message: "Senha copiada", secondsLeft: 3))
        // Three 20 ms ticks; wait for them (up to 2 s) instead of a fixed time, so a busy test run does not fail it.
        for _ in 0..<100 where pasteboard.string(forType: .string) != nil || clipboard.feedback != nil {
            try await Task.sleep(for: .milliseconds(20))
        }
        #expect(pasteboard.string(forType: .string) == nil)
        #expect(clipboard.feedback == nil)
    }

    @Test func doesNotClearWhatSomeoneElseCopied() async throws {
        let clipboard = ClipboardManager(pasteboard: pasteboard, tick: .milliseconds(20))
        clipboard.copy("s3nha", message: "Senha copiada", isSecret: true, clearAfter: 2)
        pasteboard.clearContents()
        pasteboard.setString("texto do usuário", forType: .string)
        try await Task.sleep(for: .milliseconds(300))
        #expect(pasteboard.string(forType: .string) == "texto do usuário")
    }

    @Test func plainValuesAreNotConcealedOrCleared() async throws {
        let clipboard = ClipboardManager(pasteboard: pasteboard, tick: .milliseconds(20))
        clipboard.copy("samuel", message: "Usuário copiado", isSecret: false, clearAfter: 1)
        #expect(pasteboard.types?.contains(ClipboardManager.concealedType) == false)
        #expect(clipboard.feedback?.secondsLeft == nil)
        try await Task.sleep(for: .milliseconds(200))
        #expect(pasteboard.string(forType: .string) == "samuel")
    }

    @Test func neverMeansNoClearing() async throws {
        let clipboard = ClipboardManager(pasteboard: pasteboard, tick: .milliseconds(20))
        clipboard.copy("s3nha", message: "Senha copiada", isSecret: true, clearAfter: 0)
        try await Task.sleep(for: .milliseconds(200))
        #expect(pasteboard.string(forType: .string) == "s3nha")
    }

    @Test func feedbackText() {
        #expect(CopyFeedbackStrip.text(for: .init(message: "Senha copiada", secondsLeft: 42))
                == "Senha copiada — limpa em 42 s")
        #expect(CopyFeedbackStrip.text(for: .init(message: "Usuário copiado", secondsLeft: nil)) == "Usuário copiado")
    }
}

@Suite("Auto-lock")
struct AutoLockTests {
    @Test func inactivityThreshold() {
        #expect(!AutoLockMonitor.shouldLock(idleSeconds: 899, limitMinutes: 15))
        #expect(AutoLockMonitor.shouldLock(idleSeconds: 900, limitMinutes: 15))
        #expect(!AutoLockMonitor.shouldLock(idleSeconds: 99_999, limitMinutes: 0)) // "Nunca"
    }

    @Test func idleTimeIsReadable() {
        #expect(AutoLockMonitor.systemIdleSeconds() >= 0)
    }
}
