import Foundation
import FreedomCore
import Testing
@testable import FreedomPassword

@MainActor
@Suite("Documentos")
struct DocumentSessionTests {
    private let today = CalendarDay(year: 2026, month: 12, day: 20)

    @Test func validityWording() {
        func text(_ year: Int, _ month: Int, _ day: Int) -> String? {
            DocumentValidity(expiresOn: CalendarDay(year: year, month: month, day: day), today: today).text
        }
        #expect(text(2026, 12, 20) == "Vence hoje")
        #expect(text(2026, 12, 21) == "Vence amanhã")
        #expect(text(2027, 2, 18) == "Vence em 60 dias")
        #expect(text(2027, 2, 19) == "Válido até 19/02/2027")
        #expect(text(2026, 12, 19) == "Venceu em 19/12/2026")
        #expect(DocumentValidity(expiresOn: nil, today: today).text == nil)
    }

    @Test func draftRoundTripKeepsEverythingIncludingAnUnknownType() {
        var item = VaultItem(content: .document(DocumentItem(
            title: "Visto", type: "tipoDoFuturo", number: "123", holderName: "Ana", issuer: "Consulado",
            issuedOn: CalendarDay(year: 2025, month: 1, day: 2), expiresOn: CalendarDay(year: 2030, month: 1, day: 2), notes: "n")))
        item.attachments = [AttachmentRef(fileName: "visto.pdf", contentType: "com.adobe.pdf", size: 1)]
        #expect(ItemDraft(item: item).item(from: item) == item)
    }

    @Test func choosingATypeNamesTheItemUnlessTheUserDid() {
        var draft = ItemDraft(kind: .document)
        #expect(draft.requiresConfirmation) // sensitive from the start
        draft.chooseDocumentType(.driverLicense)
        #expect(draft.title == "CNH")
        draft.chooseDocumentType(.passport)
        #expect(draft.title == "Passaporte")
        draft.title = "Passaporte italiano"
        draft.chooseDocumentType(.other)
        #expect(draft.title == "Passaporte italiano")
        #expect(!ItemDraft(kind: .login).requiresConfirmation)
    }

    @Test func numberStaysOutOfListAndSearch() {
        let item = VaultItem(content: .document(DocumentItem(
            title: "Minha CNH", type: DocumentType.driverLicense.rawValue, number: "98765432100", holderName: "Ana")))
        #expect(!ItemFormatting.subtitle(of: item).contains("98765"))
        #expect(ItemQuery.results([item], selection: .kind(.document), search: "98765", order: .name).isEmpty)
        #expect(ItemQuery.results([item], selection: .kind(.document), search: "cnh ana", order: .name) == [item])
    }

    @Test func listShowsAWarningAlone() {
        func subtitle(_ days: Int) -> String {
            let date = CalendarDay.calendar.date(byAdding: .day, value: days, to: .now)
            return ItemFormatting.subtitle(of: VaultItem(content: .document(DocumentItem(
                title: "Carteirinha", type: DocumentType.healthCard.rawValue, expiresOn: date.map { CalendarDay($0) }))))
        }
        #expect(subtitle(10) == "Vence em 10 dias")
        #expect(subtitle(400).hasPrefix("Plano de saúde / SUS · Válido até"))
    }

    @Test func savesWithAttachments() async throws {
        let session = makeSession()
        await session.load()
        _ = try await session.createVault(password: "senha mestra de teste longa")
        session.finishSetup()
        let item = VaultItem(content: .document(DocumentItem(title: "RG")))
        try session.save(item)
        let data = Data("frente".utf8)
        let ref = try await session.addAttachment(to: item.id, fileName: "rg.jpg", contentType: "public.jpeg", data: data)
        // Attachments of documents are not "Mídias": they do not ask for the master password.
        #expect(!session.mediaIsOpen)
        #expect(try await session.attachmentData(ref) == data)
    }
}
