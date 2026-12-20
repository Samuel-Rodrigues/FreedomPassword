import Foundation

/// A personal document ("Documentos", 0.12): driver's license, passport… Scans and photos are the item's attachments.
public struct DocumentItem: Codable, Sendable, Equatable {
    public var title: String
    /// `DocumentType` raw value. Kept as text, so a type from a newer version survives an edit here.
    public var type: String
    public var number: String
    public var holderName: String
    public var issuer: String
    public var issuedOn: CalendarDay?
    public var expiresOn: CalendarDay?
    public var notes: String

    public init(title: String, type: String = DocumentType.other.rawValue, number: String = "", holderName: String = "",
                issuer: String = "", issuedOn: CalendarDay? = nil, expiresOn: CalendarDay? = nil, notes: String = "") {
        self.title = title
        self.type = type
        self.number = number
        self.holderName = holderName
        self.issuer = issuer
        self.issuedOn = issuedOn
        self.expiresOn = expiresOn
        self.notes = notes
    }

    public var documentType: DocumentType { DocumentType(rawValue: type) ?? .other }
}

public enum DocumentType: String, CaseIterable, Sendable {
    case identityCard, driverLicense, passport, taxID, voterCard, certificate, workCard, healthCard, vehicle, other
}

/// A day on the calendar with no time or time zone: a passport expires on the same day wherever the device is.
public struct CalendarDay: Codable, Sendable, Equatable, Hashable, Comparable {
    public var year: Int
    public var month: Int
    public var day: Int

    public init(year: Int, month: Int, day: Int) {
        self.year = year
        self.month = month
        self.day = day
    }

    public init(_ date: Date, calendar: Calendar = CalendarDay.calendar) {
        let parts = calendar.dateComponents([.year, .month, .day], from: date)
        self.init(year: parts.year ?? 1, month: parts.month ?? 1, day: parts.day ?? 1)
    }

    /// Gregorian in the device's time zone, whatever calendar the system shows.
    public static var calendar: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = .current
        return calendar
    }

    /// Noon of that day, so a daylight saving change cannot move it to another day.
    public func date(calendar: Calendar = CalendarDay.calendar) -> Date? {
        calendar.date(from: DateComponents(year: year, month: month, day: day, hour: 12))
    }

    /// Whole days from `other` to this day (negative when this one is earlier).
    public func days(since other: CalendarDay, calendar: Calendar = CalendarDay.calendar) -> Int? {
        guard let from = other.date(calendar: calendar), let to = date(calendar: calendar) else { return nil }
        return calendar.dateComponents([.day], from: calendar.startOfDay(for: from), to: calendar.startOfDay(for: to)).day
    }

    public static func < (first: CalendarDay, second: CalendarDay) -> Bool {
        (first.year, first.month, first.day) < (second.year, second.month, second.day)
    }
}
