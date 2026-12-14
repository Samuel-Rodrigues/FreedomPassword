import Foundation
import Testing
@testable import FreedomCore

@Suite("Watchtower, history and strength")
struct WatchtowerTests {
    static func login(_ title: String, _ password: String) -> VaultItem {
        VaultItem(content: .login(LoginItem(title: title, password: password)))
    }

    @Test func weakAndReused() {
        let a = Self.login("A", "123456")
        let b = Self.login("B", "q7#Vt9!mZ2$wLp4&")
        let c = Self.login("C", "q7#Vt9!mZ2$wLp4&")
        let d = Self.login("D", "")
        let note = VaultItem(content: .secureNote(SecureNote(title: "N", text: "123456")))
        let report = Watchtower.analyze([a, b, c, d, note])
        #expect(report.weak == [a.id])
        #expect(report.reused == [b.id: 2, c.id: 2])
    }

    @Test func pwnedHashParts() {
        // SHA-1("password") = 5BAA61E4C9B93F3F0682250B6CF8331B7EE68FD8
        let parts = PwnedPasswords.hashParts(of: "password")
        #expect(parts.prefix == "5BAA6")
        #expect(parts.suffix == "1E4C9B93F3F0682250B6CF8331B7EE68FD8")
        #expect(PwnedPasswords.rangeURL(prefix: "5BAA6").absoluteString == "https://api.pwnedpasswords.com/range/5BAA6")
    }

    @Test func pwnedResponseParsing() {
        let response = "0018A45C4D1DEF81644B54AB7F969B88D65:1\r\n1E4C9B93F3F0682250B6CF8331B7EE68FD8:10434004\r\nFFF:0\r\n"
        #expect(PwnedPasswords.breachCount(suffix: "1e4c9b93f3f0682250b6cf8331b7ee68fd8", in: response) == 10_434_004)
        #expect(PwnedPasswords.breachCount(suffix: "ABC", in: response) == 0)
    }

    @Test func passwordChangeGoesToHistory() {
        let date = Date(timeIntervalSince1970: 1_800_000_000)
        let original = LoginItem(title: "Banco", password: "antiga")
        var edited = original
        edited.password = "nova"
        let saved = original.recordingPasswordChange(to: edited, at: date)
        #expect(saved.password == "nova")
        #expect(saved.passwordHistory == [PasswordHistoryEntry(password: "antiga", replacedAt: date)])

        var renamed = saved
        renamed.title = "Banco 2"
        #expect(saved.recordingPasswordChange(to: renamed, at: date).passwordHistory.count == 1) // same password

        var current = saved
        for index in 0..<30 {
            var next = current
            next.password = "senha-\(index)"
            current = current.recordingPasswordChange(to: next, at: date)
        }
        #expect(current.passwordHistory.count == LoginItem.historyLimit)
        #expect(current.passwordHistory.first?.password == "senha-28")
    }

    @Test func emptyPasswordIsNotKeptInHistory() {
        var edited = LoginItem(title: "X")
        edited.password = "primeira"
        #expect(LoginItem(title: "X").recordingPasswordChange(to: edited, at: .now).passwordHistory.isEmpty)
    }

    @Test func stageTwoLoginsStillDecode() throws {
        // A login as the stage 2 app wrote it: no oneTimePassword, no passwordHistory.
        let json = #"{"notes":"","password":"s","title":"Antigo","urls":[],"username":"u"}"#
        let login = try JSONDecoder().decode(LoginItem.self, from: Data(json.utf8))
        #expect(login == LoginItem(title: "Antigo", username: "u", password: "s"))
    }

    @Test func strengthLevels() {
        #expect(PasswordStrength.evaluate("").level == nil)
        #expect(PasswordStrength.evaluate("Senha123!").level == .weak)
        #expect(PasswordStrength.evaluate("cavalo correto bateria grampo").level == .good)
        #expect(PasswordStrength.evaluate("q7#Vt9!mZ2$wLp4&").level == .strong)
        #expect(PasswordStrength.effectiveLength(Array("1234")) == 1.75)
        #expect(PasswordStrength.effectiveLength(Array("a1b2")) == 4)
    }
}

@Suite("Item format compatibility")
struct ItemCompatibilityTests {
    @Test func itemsWithoutTheSensitiveFlagDecode() throws {
        let item = VaultItem(content: .secureNote(SecureNote(title: "N", text: "t")), isFavorite: true)
        var object = try JSONSerialization.jsonObject(with: JSONEncoder().encode(item)) as! [String: Any]
        #expect(object["requiresConfirmation"] as? Bool == false)
        object["requiresConfirmation"] = nil // as 0.4.0 wrote it
        let decoded = try JSONDecoder().decode(VaultItem.self, from: JSONSerialization.data(withJSONObject: object))
        #expect(decoded == item)
        #expect(!decoded.requiresConfirmation)
    }
}
