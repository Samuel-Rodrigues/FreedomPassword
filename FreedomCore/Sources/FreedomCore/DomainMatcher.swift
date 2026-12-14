import Foundation

/// Which logins belong to a site, for AutoFill. A login matches when its site's host is the same as the page's,
/// or one is a subdomain of the other ("login.banco.com" ↔ "banco.com"). Matching is on whole labels, so
/// "banco.com.golpe.net" or "falsobanco.com" never match "banco.com".
public enum DomainMatcher {
    /// "banco.com" from "https://www.Banco.com/entrar", "banco.com", "www.banco.com:443"…
    public static func host(of text: String) -> String? {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !trimmed.isEmpty else { return nil }
        let withScheme = trimmed.contains("://") ? trimmed : "https://" + trimmed
        guard var host = URLComponents(string: withScheme)?.host, !host.isEmpty else { return nil }
        if host.hasSuffix(".") { host.removeLast() }
        if host.hasPrefix("www.") { host.removeFirst(4) }
        // A bare word ("localhost", "banco") is not a site to match against.
        guard host.contains("."), !host.hasPrefix("."), !host.contains("..") else { return nil }
        return host
    }

    public static func matches(siteHost requested: String, itemHost: String) -> Bool {
        if requested == itemHost { return true }
        let requestedLabels = requested.split(separator: ".")
        let itemLabels = itemHost.split(separator: ".")
        // Both must be real domains (at least two labels), and the shorter one a whole-label suffix of the longer.
        guard requestedLabels.count >= 2, itemLabels.count >= 2 else { return false }
        return requested.hasSuffix("." + itemHost) || itemHost.hasSuffix("." + requested)
    }

    /// Logins with a site matching `site` (a URL or a domain).
    public static func logins(in items: [VaultItem], for site: String) -> [VaultItem] {
        guard let requested = host(of: site) else { return [] }
        return items.filter { item in
            guard case .login(let login) = item.content else { return false }
            return login.urls.contains { url in host(of: url).map { matches(siteHost: requested, itemHost: $0) } ?? false }
        }
    }
}
