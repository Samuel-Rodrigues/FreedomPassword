import Foundation

/// Rough strength estimate for the master password meter: character-pool entropy with penalties for repeats,
/// sequences and very common passwords, capped by word count for passphrases.
nonisolated struct PasswordStrength: Equatable, Sendable {
    enum Level: Int, Comparable, Sendable {
        case weak = 1, fair, good, strong

        static func < (lhs: Level, rhs: Level) -> Bool { lhs.rawValue < rhs.rawValue }

        var label: String {
            switch self {
            case .weak: "Fraca"
            case .fair: "Razoável"
            case .good: "Boa"
            case .strong: "Forte"
            }
        }
    }

    static let minimumMasterPasswordLength = 10
    /// Bits credited per word of a passphrase (people pick words that are not truly random).
    static let bitsPerWord = 15.0

    /// nil for an empty password.
    let level: Level?
    let bits: Double
    let wordCount: Int
    let length: Int

    var hint: String? {
        guard let level, level < .strong, wordCount < 4 else { return nil }
        return "Use 4 palavras ou mais"
    }

    /// Why this cannot be the master password, or nil if it can.
    var masterPasswordProblem: String? {
        guard let level else { return "Digite uma senha mestra." }
        if length < Self.minimumMasterPasswordLength {
            return "Use pelo menos \(Self.minimumMasterPasswordLength) caracteres."
        }
        if level == .weak { return "Senha fraca demais. Use 4 palavras ou mais, separadas por espaços." }
        return nil
    }

    static func evaluate(_ password: String) -> PasswordStrength {
        let characters = Array(password)
        guard !characters.isEmpty else { return PasswordStrength(level: nil, bits: 0, wordCount: 0, length: 0) }

        let words = password
            .split(whereSeparator: { $0.isWhitespace || "-_.,;".contains($0) })
            .filter { $0.count >= 3 && $0.contains(where: \.isLetter) }
        var bits = effectiveLength(characters) * log2(Double(poolSize(characters)))
        if words.count >= 3 {
            bits = min(bits, Double(words.count) * bitsPerWord + 10)
        }
        if isCommon(password) || characters.count < minimumMasterPasswordLength {
            bits = min(bits, 30)
        }
        let level: Level = switch bits {
        case ..<45: .weak
        case ..<60: .fair
        case ..<80: .good
        default: .strong
        }
        return PasswordStrength(level: level, bits: bits, wordCount: words.count, length: characters.count)
    }

    static func poolSize(_ characters: [Character]) -> Int {
        var pool = 0
        if characters.contains(where: { $0.isASCII && $0.isLowercase }) { pool += 26 }
        if characters.contains(where: { $0.isASCII && $0.isUppercase }) { pool += 26 }
        if characters.contains(where: { $0.isASCII && $0.isNumber }) { pool += 10 }
        if characters.contains(where: { $0.isASCII && !$0.isLetter && !$0.isNumber }) { pool += 33 }
        if characters.contains(where: { !$0.isASCII }) { pool += 60 }
        return max(pool, 2)
    }

    /// Repeated and sequential characters ("aaaa", "1234", "abcd") count a quarter each.
    static func effectiveLength(_ characters: [Character]) -> Double {
        var length = 0.0
        for (index, character) in characters.enumerated() {
            guard index > 0,
                  let previous = characters[index - 1].unicodeScalars.first?.value,
                  let current = character.unicodeScalars.first?.value
            else {
                length += 1
                continue
            }
            let step = Int64(current) - Int64(previous)
            length += abs(step) <= 1 ? 0.25 : 1
        }
        return length
    }

    private static let commonPasswords: Set<String> = [
        "password", "senha", "123456", "12345678", "123456789", "1234567890", "qwerty", "qwertyuiop",
        "abc123", "iloveyou", "admin", "letmein", "welcome", "monkey", "dragon", "football", "princess",
        "sunshine", "master", "trustno1", "passw0rd", "senha123", "mudar123", "brasil", "flamengo",
        "corinthians", "palmeiras", "minhasenha", "teste", "amor", "deus", "jesus",
    ]

    /// Common password, ignoring case and trailing digits/symbols ("Senha123!" counts).
    static func isCommon(_ password: String) -> Bool {
        let lowered = password.lowercased()
        let trimmed = String(lowered.reversed().drop(while: { !$0.isLetter }).reversed())
        return commonPasswords.contains(lowered) || commonPasswords.contains(trimmed)
    }
}
