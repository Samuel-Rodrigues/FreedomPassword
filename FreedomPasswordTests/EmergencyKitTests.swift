import Foundation
import FreedomCore
import PDFKit
import Testing
@testable import FreedomPassword

@MainActor
@Suite("Emergency Kit")
struct EmergencyKitTests {
    @Test func pdfIsOneA4PageWithTheSecretKey() throws {
        let key = try SecretKey.generate()
        let data = EmergencyKit.pdfData(secretKey: key, createdAt: .now, vaultPath: "/tmp/cofre.fpvault")
        let document = try #require(PDFDocument(data: data))
        #expect(document.pageCount == 1)
        let page = try #require(document.page(at: 0))
        let bounds = page.bounds(for: .mediaBox)
        #expect(bounds.width == EmergencyKit.pageSize.width && bounds.height == EmergencyKit.pageSize.height)
        let text = try #require(document.string)
        #expect(text.contains(key.formatted))
        #expect(text.contains("Kit de Emergência"))
    }
}
