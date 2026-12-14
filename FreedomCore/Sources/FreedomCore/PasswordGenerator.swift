import Foundation

/// Options for a generated password. Codable so the app can remember the last choice.
public struct PasswordRecipe: Codable, Sendable, Equatable {
    public enum Kind: String, Codable, Sendable, CaseIterable {
        case random
        case passphrase
    }

    public static let lengthRange = 8...64
    public static let wordCountRange = 3...10
    public static let separators = ["-", " ", ".", "_"]

    public var kind: Kind
    // Random
    public var length: Int
    public var includeUppercase: Bool
    public var includeDigits: Bool
    public var includeSymbols: Bool
    public var avoidAmbiguous: Bool
    // Passphrase
    public var wordCount: Int
    public var separator: String
    public var capitalizeWords: Bool
    public var includeNumber: Bool

    public init(
        kind: Kind = .random,
        length: Int = PasswordGenerator.defaultLength,
        includeUppercase: Bool = true,
        includeDigits: Bool = true,
        includeSymbols: Bool = true,
        avoidAmbiguous: Bool = true,
        wordCount: Int = 6,
        separator: String = "-",
        capitalizeWords: Bool = false,
        includeNumber: Bool = false
    ) {
        self.kind = kind
        self.length = length
        self.includeUppercase = includeUppercase
        self.includeDigits = includeDigits
        self.includeSymbols = includeSymbols
        self.avoidAmbiguous = avoidAmbiguous
        self.wordCount = wordCount
        self.separator = separator
        self.capitalizeWords = capitalizeWords
        self.includeNumber = includeNumber
    }

    /// Out-of-range values pulled back into range.
    public var clamped: PasswordRecipe {
        var recipe = self
        recipe.length = min(max(length, Self.lengthRange.lowerBound), Self.lengthRange.upperBound)
        recipe.wordCount = min(max(wordCount, Self.wordCountRange.lowerBound), Self.wordCountRange.upperBound)
        return recipe
    }
}

/// Random passwords and passphrases from the system CSPRNG (`SecRandomCopyBytes`), with unbiased choices.
public enum PasswordGenerator {
    public static let defaultLength = 20
    public static let minimumLength = PasswordRecipe.lengthRange.lowerBound

    static let lowercase = Array("abcdefghijkmnopqrstuvwxyz")   // no "l": easy to confuse with "1"
    static let uppercase = Array("ABCDEFGHJKLMNPQRSTUVWXYZ")    // no "I" or "O"
    static let digits = Array("23456789")                       // no "0" or "1"
    static let symbols = Array("-_.!@#$%&*+=?")
    static let ambiguous = Array("lIO01")

    /// A random password with lowercase, uppercase, digits and symbols (the editor's quick "Gerar").
    public static func random(length: Int = defaultLength) throws -> String {
        try generate(PasswordRecipe(length: length))
    }

    public static func generate(_ recipe: PasswordRecipe) throws -> String {
        let recipe = recipe.clamped
        switch recipe.kind {
        case .random: return try randomPassword(recipe)
        case .passphrase: return try passphrase(recipe)
        }
    }

    /// Entropy of what `generate` produces, in bits (exact for passphrases, a close upper bound for random).
    public static func entropyBits(_ recipe: PasswordRecipe) -> Double {
        let recipe = recipe.clamped
        switch recipe.kind {
        case .random:
            return Double(recipe.length) * log2(Double(characterClasses(recipe).joined().count))
        case .passphrase:
            var bits = Double(recipe.wordCount) * log2(Double(Wordlist.portuguese.count))
            if recipe.includeNumber { bits += log2(10) + log2(Double(recipe.wordCount)) }
            return bits
        }
    }

    // MARK: - Random

    static func characterClasses(_ recipe: PasswordRecipe) -> [[Character]] {
        func set(_ base: [Character], extra: String) -> [Character] {
            recipe.avoidAmbiguous ? base : base + Array(extra)
        }
        var classes = [set(lowercase, extra: "l")]
        if recipe.includeUppercase { classes.append(set(uppercase, extra: "IO")) }
        if recipe.includeDigits { classes.append(set(digits, extra: "01")) }
        if recipe.includeSymbols { classes.append(symbols) }
        return classes
    }

    private static func randomPassword(_ recipe: PasswordRecipe) throws -> String {
        let classes = characterClasses(recipe)
        let all = classes.flatMap { $0 }
        while true {
            var characters: [Character] = []
            characters.reserveCapacity(recipe.length)
            for _ in 0..<recipe.length {
                characters.append(all[try uniformIndex(below: all.count)])
            }
            // Rejection instead of forcing positions keeps every valid password equally likely.
            if classes.allSatisfy({ set in characters.contains(where: set.contains) }) {
                return String(characters)
            }
        }
    }

    // MARK: - Passphrase

    private static func passphrase(_ recipe: PasswordRecipe) throws -> String {
        let words = Wordlist.portuguese
        var chosen = try (0..<recipe.wordCount).map { _ in words[try uniformIndex(below: words.count)] }
        if recipe.capitalizeWords {
            chosen = chosen.map { $0.prefix(1).uppercased() + $0.dropFirst() }
        }
        if recipe.includeNumber {
            let position = try uniformIndex(below: chosen.count)
            chosen[position] += String(try uniformIndex(below: 10))
        }
        return chosen.joined(separator: recipe.separator)
    }

    // MARK: - Randomness

    /// Unbiased random index in `0..<upperBound` (rejection sampling over 32-bit random values).
    static func uniformIndex(below upperBound: Int) throws -> Int {
        precondition(upperBound > 0 && upperBound <= Int(UInt32.max))
        let bound = UInt64(upperBound)
        let range = UInt64(UInt32.max) + 1
        let limit = range - (range % bound)
        while true {
            let bytes = try SecureRandom.bytes(4)
            let value = bytes.reduce(UInt64(0)) { ($0 << 8) | UInt64($1) }
            if value < limit { return Int(value % bound) }
        }
    }
}
