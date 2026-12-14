import Foundation
import Testing
@testable import FreedomCore

@Suite("Password generator")
struct PasswordGeneratorTests {
    @Test func defaultLengthAndClasses() throws {
        for _ in 0..<50 {
            let password = try PasswordGenerator.random()
            #expect(password.count == PasswordGenerator.defaultLength)
            #expect(password.contains(where: PasswordGenerator.lowercase.contains))
            #expect(password.contains(where: PasswordGenerator.uppercase.contains))
            #expect(password.contains(where: PasswordGenerator.digits.contains))
            #expect(password.contains(where: PasswordGenerator.symbols.contains))
        }
    }

    @Test func avoidsAmbiguousCharacters() throws {
        let password = try PasswordGenerator.random(length: 64)
        #expect(!password.contains(where: PasswordGenerator.ambiguous.contains))
    }

    @Test func optionsAreHonored() throws {
        let recipe = PasswordRecipe(length: 40, includeUppercase: false, includeDigits: true, includeSymbols: false)
        for _ in 0..<20 {
            let password = try PasswordGenerator.generate(recipe)
            #expect(password.count == 40)
            #expect(password.allSatisfy { $0.isLowercase || $0.isNumber })
            #expect(password.contains { $0.isNumber })
        }
    }

    @Test func lengthIsClamped() throws {
        #expect(try PasswordGenerator.random(length: 3).count == PasswordRecipe.lengthRange.lowerBound)
        #expect(try PasswordGenerator.random(length: 500).count == PasswordRecipe.lengthRange.upperBound)
    }

    @Test func passwordsDiffer() throws {
        let passwords = try Set((0..<100).map { _ in try PasswordGenerator.random() })
        #expect(passwords.count == 100)
    }

    @Test func passphraseShape() throws {
        let recipe = PasswordRecipe(kind: .passphrase, wordCount: 6, separator: ".", capitalizeWords: true, includeNumber: true)
        let words = Set(Wordlist.portuguese)
        for _ in 0..<30 {
            let parts = try PasswordGenerator.generate(recipe).split(separator: ".").map(String.init)
            #expect(parts.count == 6)
            #expect(parts.allSatisfy { $0.first?.isUppercase == true })
            #expect(parts.filter { $0.last?.isNumber == true }.count == 1)
            for part in parts {
                #expect(words.contains(part.lowercased().filter(\.isLetter)))
            }
        }
    }

    @Test func entropy() {
        let random = PasswordRecipe(length: 20)
        // 25 lowercase + 24 uppercase + 8 digits + 13 symbols = 70.
        #expect(abs(PasswordGenerator.entropyBits(random) - 20 * log2(70)) < 0.001)
        let phrase = PasswordRecipe(kind: .passphrase, wordCount: 5)
        #expect(abs(PasswordGenerator.entropyBits(phrase) - 5 * log2(Double(Wordlist.portuguese.count))) < 0.001)
    }

    @Test func wordlistIsClean() {
        let words = Wordlist.portuguese
        #expect(words.count >= 2048)
        #expect(Set(words).count == words.count)
        #expect(words.allSatisfy { word in (3...12).contains(word.count) && word.allSatisfy { $0.isASCII && $0.isLowercase } })
    }

    @Test func uniformIndexStaysInRange() throws {
        for bound in [1, 7, 10, 57, 256, 2_138, 100_000] {
            for _ in 0..<200 {
                #expect((0..<bound).contains(try PasswordGenerator.uniformIndex(below: bound)))
            }
        }
    }
}
