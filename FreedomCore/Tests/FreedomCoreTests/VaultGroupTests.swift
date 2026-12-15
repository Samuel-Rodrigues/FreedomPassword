import Foundation
import Testing
@testable import FreedomCore

@Suite("Cofres (vault groups)")
struct VaultGroupTests {
    private func vault() throws -> UnlockedVault {
        try UnlockedVault.create(password: "senha de teste longa", secretKey: .generate(), iterations: 1_000)
    }

    @Test func groupRoundTripsSealed() throws {
        let vault = try vault()
        let group = VaultItem(content: .vaultGroup(VaultGroup(name: "Trabalho", color: "orange", symbol: "briefcase", order: 2)))
        let opened = try vault.open(vault.seal(group))
        #expect(opened == group)
        #expect(opened.isVaultGroup)
        #expect(opened.title == "Trabalho")
        #expect(!ItemKind.itemKinds.contains(.vaultGroup))
    }

    @Test func groupNameIsNotInClear() throws {
        let vault = try vault()
        let record = try vault.seal(VaultItem(content: .vaultGroup(VaultGroup(name: "CofreSecretoXYZ"))))
        let file = try VaultFile(header: vault.header, items: [record]).encoded()
        #expect(file.range(of: Data("CofreSecretoXYZ".utf8)) == nil)
    }

    @Test func itemsWithoutGroupEncodeAsBeforeAndOldItemsDecode() throws {
        var item = VaultItem(content: .secureNote(SecureNote(title: "x")))
        #expect(!String(decoding: try JSONEncoder().encode(item), as: UTF8.self).contains("groupID"))
        // An item written by 0.9 (no groupID) decodes with none.
        let old = try JSONDecoder().decode(VaultItem.self, from: JSONEncoder().encode(item))
        #expect(old.groupID == nil)
        item.groupID = UUID()
        let decoded = try JSONDecoder().decode(VaultItem.self, from: JSONEncoder().encode(item))
        #expect(decoded.groupID == item.groupID)
    }

    @Test func groupFieldsHaveDefaults() throws {
        let json = #"{"type":"vaultGroup","data":{"name":"Casa"}}"#
        let content = try JSONDecoder().decode(ItemContent.self, from: Data(json.utf8))
        #expect(content == .vaultGroup(VaultGroup(name: "Casa", color: "blue", symbol: "person", order: 0)))
    }
}
