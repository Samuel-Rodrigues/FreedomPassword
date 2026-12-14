import Foundation
import Testing
@testable import FreedomCore

@Suite("Restoring from a backup")
struct BackupRestoreTests {
    @Test func onlyMissingLiveItemsComeBack() {
        let kept = VaultItem(content: .secureNote(SecureNote(title: "Fica")))
        let gone = VaultItem(content: .secureNote(SecureNote(title: "Sumiu")))
        var trashedHere = VaultItem(content: .secureNote(SecureNote(title: "Na lixeira")))
        var trashedInBackup = VaultItem(content: .secureNote(SecureNote(title: "Já apagado")))
        trashedInBackup.deletedAt = .now
        let backup = [kept, gone, trashedHere, trashedInBackup]
        trashedHere.deletedAt = .now
        let plan = BackupRestorePlan(backup: backup, current: [kept, trashedHere])
        #expect(plan.missing.map(\.id) == [gone.id])
        #expect(plan.stillInVault == 1)
        #expect(plan.inTrash == 1)
    }
}
