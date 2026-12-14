import Foundation
import FreedomCore

/// Fetches one Pwned Passwords range (the hashes starting with a 5-character SHA-1 prefix).
nonisolated protocol BreachRangeFetching: Sendable {
    func range(prefix: String) async throws -> String
}

nonisolated enum BreachCheckError: LocalizedError {
    case network(String)
    case badResponse(Int)

    var errorDescription: String? {
        switch self {
        case .network(let message): "Não foi possível consultar o Have I Been Pwned: \(message)"
        case .badResponse(let status): "O Have I Been Pwned respondeu com erro (\(status)). Tente mais tarde."
        }
    }
}

/// api.pwnedpasswords.com, with response padding so the size of the answer reveals nothing either.
nonisolated struct PwnedPasswordsClient: BreachRangeFetching {
    func range(prefix: String) async throws -> String {
        var request = URLRequest(url: PwnedPasswords.rangeURL(prefix: prefix), timeoutInterval: 20)
        request.setValue("true", forHTTPHeaderField: "Add-Padding")
        request.setValue("FreedomPassword", forHTTPHeaderField: "User-Agent")
        let data: Data
        let response: URLResponse
        do {
            (data, response) = try await URLSession.shared.data(for: request)
        } catch {
            throw BreachCheckError.network(error.localizedDescription)
        }
        guard let http = response as? HTTPURLResponse, http.statusCode == 200 else {
            throw BreachCheckError.badResponse((response as? HTTPURLResponse)?.statusCode ?? 0)
        }
        return String(decoding: data, as: UTF8.self)
    }
}

nonisolated enum BreachCheck {
    /// Breach count per login (only those found). Each distinct password is hashed here; only hash prefixes
    /// are sent, a few requests at a time.
    static func run(items: [VaultItem], fetcher: any BreachRangeFetching) async throws -> [UUID: Int] {
        var idsBySuffix: [String: [UUID]] = [:]
        var suffixesByPrefix: [String: Set<String>] = [:]
        for item in items {
            guard case .login(let login) = item.content, !login.password.isEmpty else { continue }
            let parts = PwnedPasswords.hashParts(of: login.password)
            idsBySuffix[parts.prefix + parts.suffix, default: []].append(item.id)
            suffixesByPrefix[parts.prefix, default: []].insert(parts.suffix)
        }

        var results: [UUID: Int] = [:]
        let prefixes = Array(suffixesByPrefix.keys)
        for batch in stride(from: 0, to: prefixes.count, by: 6).map({ Array(prefixes[$0..<min($0 + 6, prefixes.count)]) }) {
            let responses = try await withThrowingTaskGroup(of: (String, String).self) { group in
                for prefix in batch {
                    group.addTask { (prefix, try await fetcher.range(prefix: prefix)) }
                }
                var collected: [(String, String)] = []
                for try await pair in group { collected.append(pair) }
                return collected
            }
            for (prefix, response) in responses {
                for suffix in suffixesByPrefix[prefix] ?? [] {
                    let count = PwnedPasswords.breachCount(suffix: suffix, in: response)
                    guard count > 0 else { continue }
                    for id in idsBySuffix[prefix + suffix] ?? [] { results[id] = count }
                }
            }
        }
        return results
    }
}
