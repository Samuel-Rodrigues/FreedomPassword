import FreedomCore
import Foundation
import Observation

/// State of one AutoFill request.
@Observable
final class AutoFillModel {
    enum Mode {
        case passwords
        case oneTimeCodes
    }

    let session = VaultSession(storage: VaultStorage(location: .standard))
    private(set) var mode: Mode = .passwords
    private(set) var sites: [String] = []
    private(set) var preselected: UUID?

    @ObservationIgnored var finishWithPassword: (String, String) -> Void = { _, _ in }
    @ObservationIgnored var finishWithCode: (String) -> Void = { _ in }
    @ObservationIgnored var cancel: () -> Void = {}

    func begin(_ mode: Mode, sites: [String], preselected: UUID? = nil) {
        self.mode = mode
        self.sites = sites
        self.preselected = preselected
        session.onPhaseChange = { [weak self] phase in
            if phase == .unlocked { self?.fillPreselectedIfAny() }
        }
        Task {
            await session.load()
            if session.phase == .locked, session.touchIDEnabled, session.touchIDAvailable {
                try? await session.unlockWithTouchID()
            }
        }
    }

    /// "banco.com", for the section title.
    var siteName: String? { sites.lazy.compactMap(DomainMatcher.host(of:)).first }

    /// Logins for the page's site (and its subdomains); with 2FA only, when a code is asked.
    var suggestions: [VaultItem] {
        var found: [VaultItem] = []
        for site in sites {
            for item in DomainMatcher.logins(in: session.items, for: site) where !found.contains(where: { $0.id == item.id }) {
                found.append(item)
            }
        }
        return found.filter(isUsable).sorted { $0.title.localizedStandardCompare($1.title) == .orderedAscending }
    }

    func others(search: String) -> [VaultItem] {
        let suggested = Set(suggestions.map(\.id))
        return ItemQuery.results(session.items, selection: .kind(.login), search: search, order: .name)
            .filter { !suggested.contains($0.id) && isUsable($0) }
    }

    func isUsable(_ item: VaultItem) -> Bool {
        guard case .login(let login) = item.content else { return false }
        switch mode {
        case .passwords: return !login.password.isEmpty
        case .oneTimeCodes: return (try? TOTP(parsing: login.oneTimePassword)) != nil
        }
    }

    func fill(_ item: VaultItem) {
        guard case .login(let login) = item.content else { return }
        switch mode {
        case .passwords:
            finishWithPassword(login.username, login.password)
        case .oneTimeCodes:
            if let totp = try? TOTP(parsing: login.oneTimePassword) { finishWithCode(totp.code(at: .now)) }
        }
    }

    private func fillPreselectedIfAny() {
        guard let preselected, let item = session.item(id: preselected) else { return }
        fill(item)
    }
}
