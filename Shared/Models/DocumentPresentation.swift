import Foundation
import FreedomCore

/// pt-BR names and dates for "Documentos" (docs/DESIGN.md §21).
nonisolated extension DocumentType {
    var title: String {
        switch self {
        case .identityCard: "RG / Identidade"
        case .driverLicense: "CNH"
        case .passport: "Passaporte"
        case .taxID: "CPF"
        case .voterCard: "Título de eleitor"
        case .certificate: "Certidão"
        case .workCard: "Carteira de trabalho"
        case .healthCard: "Plano de saúde / SUS"
        case .vehicle: "Documento do veículo"
        case .other: "Outro documento"
        }
    }

    /// Title suggested for a new document; none for "Outro".
    var suggestedTitle: String { self == .other ? "" : title }
}

/// Where a document stands today, with the words shown for it.
nonisolated enum DocumentValidity: Equatable {
    case none
    case valid(CalendarDay)
    case expiringSoon(CalendarDay, days: Int)
    case expired(CalendarDay)

    /// Renewing a passport or a license takes weeks: warn two months ahead.
    static let warningDays = 60

    init(expiresOn: CalendarDay?, today: CalendarDay = CalendarDay(.now)) {
        guard let expiresOn, let days = expiresOn.days(since: today) else {
            self = .none
            return
        }
        self = days < 0 ? .expired(expiresOn) : days <= Self.warningDays ? .expiringSoon(expiresOn, days: days) : .valid(expiresOn)
    }

    var needsAttention: Bool {
        switch self {
        case .expired, .expiringSoon: true
        case .none, .valid: false
        }
    }

    var isExpired: Bool { if case .expired = self { true } else { false } }

    /// "Vence em 12 dias", "Venceu em 03/05/2026", "Válido até 03/05/2031".
    var text: String? {
        switch self {
        case .none: nil
        case .valid(let day): "Válido até \(day.formatted)"
        case .expiringSoon(_, 0): "Vence hoje"
        case .expiringSoon(_, 1): "Vence amanhã"
        case .expiringSoon(_, let days): "Vence em \(days) dias"
        case .expired(let day): "Venceu em \(day.formatted)"
        }
    }
}

nonisolated extension CalendarDay {
    /// "03/05/2031", the way Brazilian documents print it.
    var formatted: String { String(format: "%02d/%02d/%04d", day, month, year) }
}

nonisolated extension VaultItem {
    var documentValidity: DocumentValidity {
        if case .document(let document) = content { DocumentValidity(expiresOn: document.expiresOn) } else { .none }
    }
}
