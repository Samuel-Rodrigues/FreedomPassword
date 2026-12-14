import CryptoKit
import Foundation

/// Security review of the vault's logins: weak and reused passwords (local), breached ones (via `PwnedPasswords`).
public enum Watchtower {
    public struct Report: Sendable, Equatable {
        /// Logins whose password rates `.weak`.
        public var weak: Set<UUID> = []
        /// Item ID → how many logins share its password (2 or more).
        public var reused: [UUID: Int] = [:]

        public init(weak: Set<UUID> = [], reused: [UUID: Int] = [:]) {
            self.weak = weak
            self.reused = reused
        }
    }

    public static func analyze(_ items: [VaultItem]) -> Report {
        var report = Report()
        var byPassword: [String: [UUID]] = [:]
        for item in items {
            guard case .login(let login) = item.content, !login.password.isEmpty else { continue }
            if PasswordStrength.evaluate(login.password).level == .weak {
                report.weak.insert(item.id)
            }
            byPassword[login.password, default: []].append(item.id)
        }
        for ids in byPassword.values where ids.count > 1 {
            for id in ids { report.reused[id] = ids.count }
        }
        return report
    }
}

/// Have I Been Pwned "Pwned Passwords" range API with k-anonymity: only the first 5 hex characters of the
/// password's SHA-1 leave the device; the match against the returned suffixes happens locally.
public enum PwnedPasswords {
    public static let endpoint = URL(string: "https://api.pwnedpasswords.com/range/")!

    /// Uppercase hex SHA-1 split into the 5-character prefix sent to the API and the 35-character suffix kept here.
    public static func hashParts(of password: String) -> (prefix: String, suffix: String) {
        let digest = Insecure.SHA1.hash(data: Data(password.utf8))
        let hex = digest.map { String(format: "%02X", $0) }.joined()
        return (String(hex.prefix(5)), String(hex.dropFirst(5)))
    }

    public static func rangeURL(prefix: String) -> URL {
        endpoint.appending(path: prefix)
    }

    /// How many breaches list `suffix` in an API response ("SUFFIX:COUNT" per line). Padding lines count 0.
    public static func breachCount(suffix: String, in response: String) -> Int {
        for line in response.split(whereSeparator: \.isNewline) {
            let parts = line.split(separator: ":")
            guard parts.count == 2, parts[0].uppercased() == suffix.uppercased() else { continue }
            return Int(parts[1].trimmingCharacters(in: .whitespaces)) ?? 0
        }
        return 0
    }
}
