import Foundation
import FreedomCore
import Testing
@testable import FreedomPassword

@MainActor
@Suite("Cofres")
struct VaultGroupSessionTests {
    static let password = "senha mestra de teste longa"

    private func unlocked() async throws -> VaultSession {
        let session = makeSession()
        await session.load()
        _ = try await session.createVault(password: Self.password)
        session.finishSetup()
        return session
    }

    @Test func groupsAreNotItemsAndScopeFilters() async throws {
        let session = try await unlocked()
        let work = try session.createGroup(name: "Trabalho", color: "orange", symbol: "briefcase")
        let home = try session.createGroup(name: "Pessoal", color: "blue", symbol: "person")
        #expect(session.groups.map(\.title) == ["Trabalho", "Pessoal"]) // creation order
        #expect(session.items.isEmpty) // groups never show up as items (lists, Watchtower, AutoFill)

        let email = VaultItem.login("E-mail da empresa", password: "a-1")
        let bank = VaultItem.login("Banco", password: "b-2")
        let loose = VaultItem.login("Solto")
        try session.save(email)
        try session.save(bank)
        try session.save(loose)
        try session.moveItems([email.id], toGroup: work.id)
        try session.moveItems([bank.id], toGroup: home.id)

        #expect(session.scopedItems.count == 3) // "Todos os cofres"
        session.scope = .group(work.id)
        #expect(session.scopedItems.map(\.title) == ["E-mail da empresa"])
        session.scope = .ungrouped
        #expect(session.scopedItems.map(\.title) == ["Solto"])
        #expect(session.items.count == 3)
        #expect(session.groupForNewItems == nil)
        session.scope = .group(home.id)
        #expect(session.groupForNewItems == home.id)
    }

    @Test func groupsAndMembershipSurviveLock() async throws {
        let session = try await unlocked()
        let work = try session.createGroup(name: "Trabalho", color: "orange", symbol: "briefcase")
        let item = VaultItem.login("Jira")
        try session.save(item)
        try session.moveItems([item.id], toGroup: work.id)
        session.scope = .group(work.id)
        session.lock()
        try await session.unlock(password: Self.password)
        #expect(session.groups.map(\.id) == [work.id])
        #expect(session.scopedItems.map(\.id) == [item.id])
        #expect(session.item(id: item.id)?.groupID == work.id)
    }

    @Test func deletingAGroupMovesOrTrashesItsItems() async throws {
        let session = try await unlocked()
        let a = try session.createGroup(name: "A", color: "blue", symbol: "person")
        let b = try session.createGroup(name: "B", color: "green", symbol: "house")
        let one = VaultItem.login("Um")
        let two = VaultItem.login("Dois")
        try session.save(one)
        try session.save(two)
        try session.moveItems([one.id, two.id], toGroup: a.id)

        session.scope = .group(a.id)
        try session.deleteGroup(id: a.id, items: .moveItems(to: b.id))
        #expect(session.scope == .all)
        #expect(session.groups.map(\.id) == [b.id])
        #expect(session.items.allSatisfy { $0.groupID == b.id })
        #expect(session.trashedItems.isEmpty) // the trashed group is not listed

        try session.deleteGroup(id: b.id, items: .trashItems)
        #expect(session.groups.isEmpty)
        #expect(session.items.isEmpty)
        #expect(session.trashedItems.count == 2)

        try session.emptyTrash() // takes the trashed groups too
        #expect(session.encryptedItemIDs.isEmpty)
    }

    @Test func itemOfAMissingGroupCountsAsUngrouped() async throws {
        let session = try await unlocked()
        var item = VaultItem.login("Órfão")
        item.groupID = UUID() // its group was deleted on a device that did not move it
        try session.save(item)
        session.scope = .ungrouped
        #expect(session.scopedItems.map(\.id) == [item.id])
        session.scope = .group(item.groupID!)
        #expect(session.effectiveScope == .all)
    }

    @Test func moveSendsOneChangePerItemWithOneWrite() async throws {
        let session = try await unlocked()
        let group = try session.createGroup(name: "Pessoal", color: "blue", symbol: "person")
        let items = (0..<50).map { VaultItem.login("Item \($0)") }
        try session.addImported(items)
        var changes: [VaultSession.LocalChange] = []
        session.onLocalChange = { changes.append($0) }
        try session.moveItems(items.map(\.id), toGroup: group.id)
        #expect(changes.count == 50)
        #expect(session.items.allSatisfy { $0.groupID == group.id })
    }

    @Test func organizeByNameCreatesGroupsAndLeavesSortedItemsAlone() async throws {
        let session = try await unlocked()
        let existing = try session.createGroup(name: "pessoal", color: "blue", symbol: "person")
        let personal = VaultItem.login("Banco")
        let work = VaultItem.login("Jira")
        var already = VaultItem.login("Já num cofre")
        already.groupID = existing.id
        try session.addImported([personal, work, already])
        let moved = try session.organize(byGroupName: [personal.id: "Pessoal", work.id: "Trabalho", already.id: "Trabalho"])
        #expect(moved == 2)
        #expect(session.groups.map(\.title) == ["pessoal", "Trabalho"]) // reuses "pessoal" (case ignored)
        let trabalho = try #require(session.groups.first { $0.title == "Trabalho" })
        #expect(trabalho.vaultGroup?.symbol == "briefcase")
        #expect(session.item(id: personal.id)?.groupID == existing.id)
        #expect(session.item(id: work.id)?.groupID == trabalho.id)
        #expect(session.item(id: already.id)?.groupID == existing.id)
    }

    @Test func reorderAndRenameAreSaved() async throws {
        let session = try await unlocked()
        let a = try session.createGroup(name: "A", color: "blue", symbol: "person")
        let b = try session.createGroup(name: "B", color: "blue", symbol: "person")
        try session.reorderGroups([b.id, a.id])
        #expect(session.groups.map(\.id) == [b.id, a.id])
        try session.updateGroup(id: a.id) { $0.name = "Casa"; $0.symbol = "house" }
        #expect(session.groups.last?.title == "Casa")
        #expect(session.groups.last?.vaultGroup?.symbol == "house")
    }

    @Test func groupFromICloudDeletionGoesToTrashLikeAnItem() async throws {
        let session = try await unlocked()
        let group = try session.createGroup(name: "Trabalho", color: "orange", symbol: "briefcase")
        try session.applyRemoteDeletion(id: group.id)
        #expect(session.groups.isEmpty)
        #expect(session.encryptedItemIDs.contains(group.id)) // kept (trashed) and sent back
    }

    @Test func draftKeepsTheGroup() throws {
        let groupID = UUID()
        var draft = ItemDraft(kind: .login, groupID: groupID)
        draft.title = "Novo"
        #expect(draft.item(from: nil).groupID == groupID)
        var existing = VaultItem.login("Velho")
        existing.groupID = groupID
        var edit = ItemDraft(item: existing)
        #expect(edit.groupID == groupID)
        edit.groupID = nil
        #expect(edit.item(from: existing).groupID == nil)
    }

    @Test func scopeIsRemembered() {
        let id = UUID()
        #expect(VaultScope(storedValue: VaultScope.group(id).storedValue) == .group(id))
        #expect(VaultScope(storedValue: VaultScope.ungrouped.storedValue) == .ungrouped)
        #expect(VaultScope(storedValue: "") == .all)
        #expect(VaultScope(storedValue: nil) == .all)
    }
}
