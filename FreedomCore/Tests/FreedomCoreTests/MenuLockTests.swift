import Foundation
import Testing
@testable import FreedomCore

@Suite("Menus trancados")
struct MenuLockTests {
    private func lock(_ password: String = "girassol42", _ menus: Set<MenuLock.Menu> = [.media, .browser]) throws -> MenuLock {
        try MenuLock(menus: menus, password: password, iterations: Fixture.iterations)
    }

    @Test func onlyItsPasswordMatches() throws {
        let lock = try lock()
        #expect(lock.isOn && lock.matches("girassol42"))
        #expect(lock.matches("girassol42 ")) // the keyboard's space
        #expect(!lock.matches("Girassol42") && !lock.matches("girassol4") && !lock.matches(""))
        #expect(!MenuLock().isOn && !MenuLock().matches("") && !MenuLock().matches("girassol42"))
        #expect(try lock != self.lock()) // a salt of its own
    }

    @Test func turningOffForgetsThePassword() throws {
        let one = try lock().locking([.media])
        #expect(one.menus == [.media] && one.matches("girassol42"))
        #expect(one.locking([]) == MenuLock())
    }

    @Test func storesNoPasswordAndIgnoresUnknownMenus() throws {
        let item = VaultItem(content: .menuLock(try lock()))
        let data = try JSONEncoder().encode(item)
        #expect(!String(decoding: data, as: UTF8.self).contains("girassol42"))
        #expect(try JSONDecoder().decode(VaultItem.self, from: data) == item)
        let newer = String(decoding: data, as: UTF8.self).replacingOccurrences(of: "\"browser\"", with: "\"futuro\"")
        guard case .menuLock(let decoded) = try JSONDecoder().decode(VaultItem.self, from: Data(newer.utf8)).content else {
            Issue.record("not a menu lock"); return
        }
        #expect(decoded.menus == [.media] && decoded.matches("girassol42"))
    }

    @Test func isInternalAndNeverRestored() throws {
        let vaultID = UUID()
        let item = VaultItem(content: .menuLock(try lock()), id: MenuLock.itemID(vaultID: vaultID))
        #expect(item.isInternal && !ItemKind.itemKinds.contains(.menuLock))
        #expect(BackupRestorePlan(backup: [item], current: []).missing.isEmpty)
        #expect(MenuLock.itemID(vaultID: vaultID) != BrowserState.itemID(vaultID: vaultID))
        // Vaults of 0.14 already use this ID: it can never change.
        #expect(BrowserState.itemID(vaultID: UUID(uuidString: "00000000-0000-0000-0000-000000000001")!).uuidString
            == "0C68D081-3F56-85DA-BEDE-2FE6F15DB60B")
    }
}
