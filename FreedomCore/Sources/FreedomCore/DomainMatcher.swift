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
        let shorter = requestedLabels.count <= itemLabels.count ? requested : itemHost
        // On shared hosting each subdomain belongs to someone else: only the exact site matches.
        guard !sharedParents.contains(shorter) else { return false }
        return requested.hasSuffix("." + itemHost) || itemHost.hasSuffix("." + requested)
    }

    /// Domains whose subdomains belong to different people or companies (public suffixes and shared hosting).
    /// A login for one of these never fills a subdomain, and a login for a subdomain never fills the parent.
    static let sharedParents: Set<String> = [
        // Country second-level domains
        "com.br", "net.br", "org.br", "gov.br", "edu.br", "app.br", "blog.br", "co.uk", "org.uk", "ac.uk", "gov.uk",
        "com.au", "net.au", "org.au", "co.nz", "co.jp", "ne.jp", "or.jp", "com.mx", "com.ar", "com.pt", "co.za",
        "com.cn", "com.tw", "com.hk", "co.kr", "co.in", "co.il", "com.sg", "com.tr", "eu.org",
        // Shared hosting and app platforms
        "github.io", "gitlab.io", "githubusercontent.com", "blogspot.com", "wordpress.com", "wixsite.com",
        "squarespace.com", "weebly.com", "herokuapp.com", "vercel.app", "netlify.app", "pages.dev", "workers.dev",
        "web.app", "firebaseapp.com", "appspot.com", "azurewebsites.net", "cloudfront.net", "amazonaws.com",
        "s3.amazonaws.com", "onrender.com", "fly.dev", "glitch.me", "repl.co", "replit.app", "ngrok.io",
        "ngrok-free.app", "myshopify.com", "notion.site", "carrd.co", "webflow.io", "framer.app", "surge.sh",
        "neocities.org", "000webhostapp.com", "duckdns.org", "no-ip.org", "dyndns.org",
    ]

    /// Logins with a site matching `site` (a URL or a domain).
    public static func logins(in items: [VaultItem], for site: String) -> [VaultItem] {
        guard let requested = host(of: site) else { return [] }
        return items.filter { item in
            guard case .login(let login) = item.content else { return false }
            return login.urls.contains { url in host(of: url).map { matches(siteHost: requested, itemHost: $0) } ?? false }
        }
    }
}
