import Foundation
import Testing
@testable import FreedomCore

@Suite("Documents")
struct DocumentTests {
    @Test func sealsAndOpensWithEveryField() throws {
        let vault = try UnlockedVault.create(password: "senha de teste longa", secretKey: .generate(), iterations: 1_000)
        let item = VaultItem(content: .document(DocumentItem(
            title: "Passaporte", type: DocumentType.passport.rawValue, number: "XX123SECRETO", holderName: "Ana",
            issuer: "PF", issuedOn: CalendarDay(year: 2024, month: 2, day: 29), expiresOn: CalendarDay(year: 2034, month: 2, day: 28))))
        let record = try vault.seal(item)
        #expect(!String(decoding: try JSONEncoder().encode(record), as: UTF8.self).contains("XX123SECRETO"))
        #expect(try vault.open(record).content == item.content)
        #expect(ItemKind.itemKinds.contains(.document))
    }

    @Test func unknownTypeIsKept() throws {
        let document = DocumentItem(title: "Novo", type: "tipoDoFuturo")
        let decoded = try JSONDecoder().decode(DocumentItem.self, from: JSONEncoder().encode(document))
        #expect(decoded.type == "tipoDoFuturo")
        #expect(decoded.documentType == .other)
    }

    @Test func daysDoNotDependOnTheHourOrTimeZone() throws {
        var tokyo = Calendar(identifier: .gregorian), saoPaulo = tokyo
        tokyo.timeZone = try #require(TimeZone(identifier: "Asia/Tokyo"))
        saoPaulo.timeZone = try #require(TimeZone(identifier: "America/Sao_Paulo"))
        let day = CalendarDay(year: 2026, month: 12, day: 31)
        for calendar in [tokyo, saoPaulo] {
            #expect(CalendarDay(try #require(day.date(calendar: calendar)), calendar: calendar) == day)
            #expect(day.days(since: CalendarDay(year: 2026, month: 12, day: 1), calendar: calendar) == 30)
            #expect(CalendarDay(year: 2026, month: 11, day: 30).days(since: day, calendar: calendar) == -31)
        }
        #expect(CalendarDay(year: 2026, month: 2, day: 1) < CalendarDay(year: 2026, month: 12, day: 1))
    }
}
