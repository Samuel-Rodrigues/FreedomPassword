import Foundation
import FreedomCore
import Testing
@testable import FreedomPassword

@Suite("Menus trancados")
@MainActor
struct MenuLockSessionTests {
    private nonisolated static let master = "senha mestra de teste longa"
    private nonisolated static let menus = "girassol42"
    private let keys = InMemorySecretKeyStore()

    private func open() async throws -> (VaultSession, BrowserModel) {
        let session = makeSession(secretKeys: keys)
        _ = try await session.createVault(password: Self.master)
        session.finishSetup()
        let browser = BrowserModel(session: session, defaults: UserDefaults(suiteName: "FreedomPasswordTests-\(UUID().uuidString)")!,
                                   inMemoryOnly: true)
        browser.vaultUnlocked()
        return (session, browser)
    }

    private func locked(_ menus: Set<MenuLock.Menu> = [.media, .browser]) async throws -> (VaultSession, BrowserModel) {
        let (session, browser) = try await open()
        try await session.lockMenus(menus, password: Self.menus, masterPassword: Self.master)
        return (session, browser)
    }

    private func album(_ title: String = "Viagem") -> VaultItem { VaultItem(content: .mediaAlbum(MediaAlbum(title: title))) }

    @Test func turningOnTakesTheMasterPassword() async throws {
        let (session, _) = try await open()
        await #expect(throws: VaultSession.SessionError.wrongPassword) {
            try await session.lockMenus([.media], password: Self.menus, masterPassword: "outra senha")
        }
        await #expect(throws: VaultSession.SessionError.menuPasswordIsMaster) {
            try await session.lockMenus([.media], password: Self.master, masterPassword: Self.master)
        }
        await #expect(throws: VaultSession.SessionError.menuPasswordTooShort) {
            try await session.lockMenus([.media], password: "12345 ", masterPassword: Self.master)
        }
        #expect(!session.menuLock.isOn && !session.isHidden(.media))
        try await session.lockMenus([.media], password: Self.menus, masterPassword: Self.master)
        #expect(session.isHidden(.media) && !session.isHidden(.browser))
    }

    @Test func turningOnClosesWhatWasOpen() async throws {
        let (session, browser) = try await open()
        try await session.openMedia(password: Self.master)
        try await browser.unlock(password: Self.master)
        try await session.lockMenus([.media, .browser], password: Self.menus, masterPassword: Self.master)
        #expect(!session.mediaIsOpen && !browser.isOpen && !session.menusAreVisible)
    }

    @Test(arguments: [menus, master]) func eitherPasswordShowsAndOpensThem(_ password: String) async throws {
        let (session, browser) = try await locked()
        await #expect(throws: VaultSession.SessionError.wrongMenuPassword) { try await session.openMenus(password: "banco") }
        #expect(!session.menusAreVisible && !session.mediaIsOpen && !browser.isOpen)
        try await session.openMenus(password: password)
        #expect(session.menusAreVisible && !session.isHidden(.media) && !session.isHidden(.browser))
        #expect(session.mediaIsOpen && browser.isOpen)
    }

    @Test func aMenuLeftOutStillTakesTheMasterPassword() async throws {
        let (session, browser) = try await locked([.media])
        try await session.openMenus(password: Self.menus)
        #expect(session.mediaIsOpen && !browser.isOpen)
        await #expect(throws: VaultSession.SessionError.wrongPassword) { try await browser.unlock(password: Self.menus) }
        // Nor can the menus' password bring it in.
        await #expect(throws: VaultSession.SessionError.wrongPassword) { try await session.setLockedMenus([.media, .browser]) }
        await #expect(throws: VaultSession.SessionError.wrongPassword) {
            try await session.setLockedMenus([.media, .browser], masterPassword: Self.menus)
        }
        #expect(session.menuLock.menus == [.media] && !browser.isOpen)
        // Closing it does not take the others along.
        try await browser.unlock(password: Self.master)
        browser.lock()
        #expect(session.menusAreVisible && session.mediaIsOpen)
    }

    @Test func hidesAlbumsEverywhere() async throws {
        let (session, _) = try await open()
        let group = try session.createGroup(name: "Pessoal", color: "blue", symbol: "person")
        var inGroup = album("Escondido"); inGroup.groupID = group.id
        let trashed = album("Na lixeira"), login = VaultItem.login("Banco"), old = VaultItem.login("Antigo")
        for item in [inGroup, trashed, login, old] { try session.save(item) }
        try session.moveToTrash(id: trashed.id)
        try session.moveToTrash(id: old.id)
        #expect(session.scopedItems.count == 2 && session.vaultTrash.map(\.item.id) == [old.id])

        try await session.lockMenus([.media], password: Self.menus, masterPassword: Self.master)
        #expect(session.scopedItems.map(\.id) == [login.id] && session.listedItems.map(\.id) == [login.id])
        #expect(session.mediaTrash.isEmpty && !session.listedKinds.contains(.mediaAlbum))
        // Actions on what the user sees do not destroy what they do not.
        try session.deleteForGood(session.vaultTrash)
        #expect(session.item(id: old.id) == nil && session.item(id: trashed.id) != nil)
        try session.deleteGroup(id: group.id, items: .trashItems)
        #expect(session.item(id: inGroup.id)?.isInTrash == false)

        try await session.openMenus(password: Self.menus)
        #expect(session.scopedItems.contains { $0.id == inGroup.id } && session.mediaTrash.contains { $0.item.id == trashed.id })
        #expect(session.listedKinds == ItemKind.itemKinds)
    }

    @Test func closingOneClosesAll() async throws {
        let (session, browser) = try await locked()
        try await session.openMenus(password: Self.menus)
        session.closeMedia() // "Trancar Mídias"
        #expect(!session.menusAreVisible && !browser.isOpen)
        try await session.openMenus(password: Self.menus)
        browser.lock() // "Trancar Navegador"
        #expect(!session.menusAreVisible && !session.mediaIsOpen)
        try await session.openMenus(password: Self.menus)
        session.hideMenus() // "Trancar agora"
        #expect(session.isHidden(.media) && session.isHidden(.browser) && !session.mediaIsOpen && !browser.isOpen)
    }

    @Test func useOfOneKeepsTheOthers() async throws {
        let (session, browser) = try await locked()
        try await session.openMenus(password: Self.menus)
        let later = Date.now.addingTimeInterval(VaultSession.mediaIdleLimit + 1)
        session.closeMediaIfIdle(now: later) // decided together, not one by one
        browser.lockIfIdle(now: later)
        #expect(session.menusAreVisible && session.mediaIsOpen && browser.isOpen)
        session.hideMenusIfIdle(now: .now.addingTimeInterval(VaultSession.mediaIdleLimit - 30))
        #expect(session.menusAreVisible)
        session.hideMenusIfIdle(now: later)
        #expect(!session.menusAreVisible && !session.mediaIsOpen && !browser.isOpen)
    }

    @Test func staysOnAcrossLocks() async throws {
        let (session, browser) = try await locked()
        try await session.openMenus(password: Self.menus)
        session.lock()
        #expect(!session.menusAreVisible && !browser.isOpen)
        await #expect(throws: VaultSession.SessionError.notUnlocked) { try await session.openMenus(password: Self.menus) }
        try await session.unlock(password: Self.master)
        #expect(session.isHidden(.media) && session.isHidden(.browser))
    }

    @Test func optionsTakeThePasswordFirst() async throws {
        let (session, browser) = try await locked()
        await #expect(throws: VaultSession.SessionError.menusHidden) { try await session.setLockedMenus([]) }
        await #expect(throws: VaultSession.SessionError.menusHidden) { try await session.changeMenuPassword(to: "margarida7") }
        try await session.openMenus(password: Self.menus)
        await #expect(throws: VaultSession.SessionError.menuPasswordIsMaster) { try await session.changeMenuPassword(to: Self.master) }
        try await session.changeMenuPassword(to: "margarida7")
        session.hideMenus()
        await #expect(throws: VaultSession.SessionError.wrongMenuPassword) { try await session.openMenus(password: Self.menus) }
        try await session.openMenus(password: "margarida7")
        // Out of the lock: on screen again, but closed.
        try await session.setLockedMenus([.media])
        #expect(!browser.isOpen && session.mediaIsOpen && session.menusAreVisible)
        try await session.setLockedMenus([.media, .browser], masterPassword: Self.master)
        #expect(browser.isOpen)
        try await session.setLockedMenus([])
        #expect(!session.menuLock.isOn && !session.isHidden(.media) && !session.mediaIsOpen && !browser.isOpen)
    }

    @Test func masterPasswordCannotBecomeTheMenusPassword() async throws {
        let (session, _) = try await locked()
        await #expect(throws: VaultSession.SessionError.menuPasswordIsMaster) {
            try await session.changeMasterPassword(current: Self.master, new: Self.menus)
        }
    }

    /// The lock as another device would send it.
    private func receive(_ lock: MenuLock, in session: VaultSession) throws {
        let vaultID = try #require(session.vaultID)
        var item = session.item(id: MenuLock.itemID(vaultID: vaultID)) ?? VaultItem(content: .menuLock(lock), id: MenuLock.itemID(vaultID: vaultID))
        item.content = .menuLock(lock)
        item.modifiedAt = .now.addingTimeInterval(1)
        let header = try #require(try session.storage.load()).header
        let vault = try UnlockedVault.unlock(header: header, password: Self.master, secretKey: try #require(try keys.load(vaultID: vaultID)))
        _ = try session.applyRemote(vault.seal(item, version: 99), localPending: false)
    }

    @Test func followsTheOtherDevice() async throws {
        let (session, browser) = try await open()
        try await session.openMedia(password: Self.master)
        try await browser.unlock(password: Self.master)
        try receive(try MenuLock(menus: [.media, .browser], password: "de outro lugar", iterations: testIterations), in: session)
        #expect(session.isHidden(.media) && session.isHidden(.browser) && !session.mediaIsOpen && !browser.isOpen)
        try await session.openMenus(password: "de outro lugar")
        try receive(try MenuLock(menus: [.media], password: "trocada lá", iterations: testIterations), in: session)
        #expect(!session.menusAreVisible && !session.mediaIsOpen && !browser.isOpen && !session.isHidden(.browser))
    }

    @Test func deletionInICloudPutsItBack() async throws {
        let (session, _) = try await locked()
        let id = MenuLock.itemID(vaultID: try #require(session.vaultID))
        var changes: [VaultSession.LocalChange] = []
        session.onLocalChange = { changes.append($0) }
        try session.applyRemoteDeletion(id: id)
        #expect(session.menuLock.isOn && changes == [.item(id)])
    }
}
