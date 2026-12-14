import FreedomCore
import Foundation

/// pt-BR texts for the strength meter and master password rules (the estimate itself is in FreedomCore).
nonisolated extension PasswordStrength {
    var hint: String? {
        guard let level, level < .strong, wordCount < 4 else { return nil }
        return "Use 4 palavras ou mais"
    }

    /// Why this cannot be the master password, or nil if it can.
    var masterPasswordProblem: String? {
        guard let level else { return "Digite uma senha mestra." }
        if length < PasswordStrength.minimumMasterPasswordLength {
            return "Use pelo menos \(PasswordStrength.minimumMasterPasswordLength) caracteres."
        }
        // The master password guards everything: at least "Boa" (about 4 random words).
        if level < .good { return "Senha mestra fraca demais. Use 4 palavras ou mais, separadas por espaços." }
        return nil
    }
}

nonisolated extension PasswordStrength.Level {
    var label: String {
        switch self {
        case .weak: "Fraca"
        case .fair: "Razoável"
        case .good: "Boa"
        case .strong: "Forte"
        }
    }
}
