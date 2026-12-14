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
        let password = try PasswordGenerator.random(length: 200)
        #expect(!password.contains(where: { "lIO01".contains($0) }))
    }

    @Test func enforcesMinimumLength() throws {
        #expect(try PasswordGenerator.random(length: 3).count == PasswordGenerator.minimumLength)
    }

    @Test func passwordsDiffer() throws {
        let passwords = try Set((0..<100).map { _ in try PasswordGenerator.random() })
        #expect(passwords.count == 100)
    }

    @Test func uniformIndexStaysInRange() throws {
        for bound in [1, 7, 10, 57, 255, 256] {
            for _ in 0..<200 {
                let index = try PasswordGenerator.uniformIndex(below: bound)
                #expect((0..<bound).contains(index))
            }
        }
    }
}
