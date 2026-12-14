import Testing
@testable import FreedomPassword

@Suite("Password strength")
struct PasswordStrengthTests {
    @Test func emptyHasNoLevel() {
        let strength = PasswordStrength.evaluate("")
        #expect(strength.level == nil)
        #expect(strength.masterPasswordProblem == "Digite uma senha mestra.")
    }

    @Test(arguments: ["123456", "password", "Senha123!", "aaaaaaaaaaaaaaaa", "abcdefghijklmnop", "qwertyuiop"])
    func weakPasswords(password: String) {
        #expect(PasswordStrength.evaluate(password).level == .weak)
    }

    @Test func shortPasswordIsRejectedWithLengthHint() {
        #expect(PasswordStrength.evaluate("Xk9#q2").masterPasswordProblem == "Use pelo menos 10 caracteres.")
    }

    @Test func fourWordPassphraseIsGood() {
        let strength = PasswordStrength.evaluate("cavalo correto bateria grampo")
        #expect(strength.level == .good)
        #expect(strength.masterPasswordProblem == nil)
        #expect(strength.hint == nil)
    }

    @Test func threeWordsAskForMore() {
        let strength = PasswordStrength.evaluate("cavalo correto bateria")
        #expect(strength.level == .fair)
        #expect(strength.hint == "Use 4 palavras ou mais")
    }

    @Test func longPassphraseIsStrong() {
        #expect(PasswordStrength.evaluate("ônibus lilás guarda chuva pimenta cometa").level == .strong)
    }

    @Test func randomMixedPasswordIsStrong() {
        #expect(PasswordStrength.evaluate("q7#Vt9!mZ2$wLp4&").level == .strong)
    }

    @Test func sequencesCountLess() {
        #expect(PasswordStrength.effectiveLength(Array("1234")) == 1.75)
        #expect(PasswordStrength.effectiveLength(Array("a1b2")) == 4)
    }
}
