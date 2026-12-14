import Foundation

/// Random passwords from the system CSPRNG. Stage 3 adds options and passphrases; for now the editor's
/// "Gerar" button uses `random(length:)`.
public enum PasswordGenerator {
    public static let defaultLength = 20
    public static let minimumLength = 8

    static let lowercase = Array("abcdefghijkmnopqrstuvwxyz")   // no "l": easy to confuse with "1"
    static let uppercase = Array("ABCDEFGHJKLMNPQRSTUVWXYZ")    // no "I" or "O"
    static let digits = Array("23456789")                       // no "0" or "1"
    static let symbols = Array("-_.!@#$%&*+=?")

    /// A password with at least one lowercase letter, uppercase letter, digit and symbol.
    public static func random(length: Int = defaultLength) throws -> String {
        let length = max(length, minimumLength)
        let classes = [lowercase, uppercase, digits, symbols]
        let all = classes.flatMap { $0 }
        while true {
            var characters: [Character] = []
            characters.reserveCapacity(length)
            for _ in 0..<length {
                characters.append(all[try uniformIndex(below: all.count)])
            }
            // Rejection instead of forcing positions keeps every valid password equally likely.
            if classes.allSatisfy({ set in characters.contains(where: set.contains) }) {
                return String(characters)
            }
        }
    }

    /// Unbiased random index in `0..<upperBound` (rejection sampling over random bytes).
    static func uniformIndex(below upperBound: Int) throws -> Int {
        precondition(upperBound > 0 && upperBound <= 256)
        let limit = 256 - (256 % upperBound)
        while true {
            let byte = Int(try SecureRandom.bytes(1)[0])
            if byte < limit { return byte % upperBound }
        }
    }
}
