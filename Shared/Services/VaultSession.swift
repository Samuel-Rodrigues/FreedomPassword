import CoreGraphics
import CryptoKit
import Foundation
import os
import FreedomCore
import Observation

/// The vault as the UI sees it: setup, lock state, decrypted items while unlocked, and every write to disk.
/// Locking drops the vault key, the unlock key and all decrypted items.
@Observable
final class VaultSession {
    enum Phase: Equatable {
        case loading
        case needsSetup
        case locked
        case unlocked
        case failed(String)
    }

    nonisolated enum SessionError: LocalizedError, Equatable {
        case notUnlocked
        case secretKeyMissing
        case wrongPassword
        case wrongPasswordOrSecretKey
        case mediaClosed
        case wrongMenuPassword
        case menuPasswordTooShort
        case menuPasswordIsMaster
        case menusHidden

        var errorDescription: String? {
            switch self {
            case .notUnlocked: "O cofre está bloqueado."
            case .secretKeyMissing: "Digite a Chave Secreta do Kit de Emergência."
            case .wrongPassword: "Senha mestra incorreta."
            case .wrongPasswordOrSecretKey: "Senha mestra ou Chave Secreta incorreta."
            case .mediaClosed: "As Mídias estão trancadas. Digite a senha mestra para abrir."
            case .wrongMenuPassword: "Senha incorreta."
            case .menuPasswordTooShort: "Use pelo menos \(MenuLock.minimumPasswordLength) caracteres."
            case .menuPasswordIsMaster: "A senha dos menus não pode ser igual à senha mestra."
            case .menusHidden: "Os menus foram trancados de novo. Digite a senha para continuar."
            }
        }
    }

    private(set) var phase: Phase = .loading {
        didSet { if phase != oldValue { onPhaseChange?(phase) } }
    }
    /// Every decrypted item, trash included; empty unless unlocked.
    private(set) var allItems: [VaultItem] = [] {
        didSet {
            watchtower = Watchtower.analyze(items)
            let lock = storedMenuLock
            if lock != menuLock { menuLock = lock }
        }
    }
    /// Live items of every "Cofre": what Watchtower, AutoFill and the Chrome extension see. Never the groups or the browser.
    var items: [VaultItem] { allItems.filter { !$0.isInTrash && !$0.isInternal } }
    /// Live items of the chosen `scope`: what lists, search and sidebar counts show.
    var scopedItems: [VaultItem] {
        let known = Set(groups.map(\.id))
        return listedItems.filter { effectiveScope.includes($0, knownGroups: known) }
    }
    /// `items` without the albums while Mídias are a hidden menu: what any list, count or search may show.
    var listedItems: [VaultItem] { items.filter { !isHidden($0) } }
    /// The vault's trash: items, cofres, files and passkeys. Albums and photos are in `mediaTrash`, tabs in `BrowserState`.
    var vaultTrash: [TrashEntry] { TrashEntry.all(in: allItems, media: false) }
    /// The trash of Mídias: albums and photos. Nothing while Mídias are locked.
    var mediaTrash: [TrashEntry] { mediaIsOpen ? TrashEntry.all(in: allItems, media: true) : [] }
    /// What was just sent to the trash, for "Desfazer". Gone after a few seconds.
    private(set) var undoOffer: UndoOffer?
    @ObservationIgnored private var undoTask: Task<Void, Never>?

    struct UndoOffer: Equatable {
        let id = UUID()
        let entry: TrashEntry
    }
    /// The live "Cofres", in menu order.
    var groups: [VaultItem] {
        allItems.filter { $0.isVaultGroup && !$0.isInTrash }.sorted { first, second in
            let a = first.vaultGroup?.order ?? 0, b = second.vaultGroup?.order ?? 0
            return a == b ? first.title.localizedStandardCompare(second.title) == .orderedAscending : a < b
        }
    }
    /// Which "Cofre" the lists show; remembered between launches. A scope whose group is gone shows everything.
    var scope: VaultScope = .all {
        didSet { defaults.set(scope.storedValue, forKey: SettingsKey.vaultScope) }
    }
    /// The scope in effect: `scope`, unless its group no longer exists.
    var effectiveScope: VaultScope {
        if case .group(let id) = scope, !groups.contains(where: { $0.id == id }) { return .all }
        return scope
    }
    /// Weak and reused passwords among `items`.
    private(set) var watchtower = Watchtower.Report()
    /// Breach counts from the last "Verificar agora" (memory only, cleared on lock); nil = not checked yet.
    private(set) var breaches: [UUID: Int]?
    private(set) var breachCheckedAt: Date?
    /// Locked, and this Mac has no Secret Key for the vault: the unlock screen asks for it.
    private(set) var secretKeyMissing = false
    private(set) var touchIDEnabled = false
    /// Records that failed to decrypt when the vault was opened (never silently dropped from the file).
    private(set) var unreadableItemCount = 0

    let storage: VaultStorage
    @ObservationIgnored let secretKeys: any SecretKeyStoring
    @ObservationIgnored let biometrics: any BiometricUnlocking
    @ObservationIgnored let breachFetcher: any BreachRangeFetching
    @ObservationIgnored private let iterations: Int
    @ObservationIgnored private let defaults: UserDefaults

    /// What changed locally, for iCloud sync.
    enum LocalChange: Equatable {
        case item(UUID)
        case deletion(UUID)
        case header
        /// An attachment file to send to iCloud, or to remove from it.
        case attachment(UUID)
        case attachmentDeletion(UUID)
    }

    /// Fetches an attachment's encrypted file from iCloud when it is not on this device (set by `CloudSync`).
    @ObservationIgnored var attachmentFetcher: ((UUID) async throws -> Data?)?
    /// Key of the other vault a backup was opened with (memory only, dropped on lock).
    @ObservationIgnored private var backupOpener: UnlockedVault?
    /// Mídias ask for the master password on top of the open vault (docs/DESIGN.md §20.3). While false, no album
    /// photo or preview is decrypted, whatever screen asks for it.
    private(set) var mediaIsOpen = false
    @ObservationIgnored private var mediaLastUsed = Date.distantPast { didSet { menusLastUsed = mediaLastUsed } }
    @ObservationIgnored private var mediaWatch: Task<Void, Never>?
    static let mediaIdleLimit: TimeInterval = 5 * 60
    /// "Menus trancados" (docs/DESIGN.md §23), as stored in the vault.
    private(set) var menuLock = MenuLock()
    /// The locked menus are on screen: their password (or the master password) was typed. Memory only.
    private(set) var menusAreVisible = false
    @ObservationIgnored private var menusLastUsed = Date.distantPast
    @ObservationIgnored private var menusWatch: Task<Void, Never>?
    /// The browser opens (true) or closes with the locked menus.
    @ObservationIgnored var onBrowserAccess: ((Bool) -> Void)?
    /// Decoded photo previews (memory only, dropped on lock).
    @ObservationIgnored private let thumbnails = NSCache<NSUUID, CGImage>()

    @ObservationIgnored var onPhaseChange: ((Phase) -> Void)?
    @ObservationIgnored var onLocalChange: ((LocalChange) -> Void)?
    /// Last chance to write to the vault before it locks (the browser saves its tabs).
    @ObservationIgnored var onWillLock: (() -> Void)?
    /// Tabs or favorites arrived from another device.
    @ObservationIgnored var onRemoteBrowserChange: (() -> Void)?

    /// Where the tabs and the videos were; empty while locked. Change it with `updateResume`.
    @ObservationIgnored private(set) var resume = ResumeState()
    @ObservationIgnored private var resumeTask: Task<Void, Never>?
    @ObservationIgnored private var resumeDeadline = Date.distantFuture

    @ObservationIgnored private var file: VaultFile?
    @ObservationIgnored private var vault: UnlockedVault?
    /// Kept while unlocked so Touch ID can be turned on from Settings without asking for the password again.
    @ObservationIgnored private var unlockKey: SymmetricKey?

    init(
        storage: VaultStorage = VaultStorage(location: .standard),
        secretKeys: any SecretKeyStoring = KeychainSecretKeyStore(),
        biometrics: (any BiometricUnlocking)? = nil,
        breachFetcher: any BreachRangeFetching = PwnedPasswordsClient(),
        iterations: Int = KDFParameters.defaultIterations,
        defaults: UserDefaults = .standard
    ) {
        self.storage = storage
        self.secretKeys = secretKeys
        self.biometrics = biometrics ?? SecureEnclaveBiometricUnlock(fileURL: storage.location.biometricURL)
        self.breachFetcher = breachFetcher
        self.iterations = iterations
        self.defaults = defaults
        self.scope = VaultScope(storedValue: defaults.string(forKey: SettingsKey.vaultScope))
    }

    var findings: WatchtowerFindings { WatchtowerFindings(report: watchtower, breaches: breaches) }
    var vaultID: UUID? { file?.header.vaultID }
    var createdAt: Date? { file?.header.createdAt }
    var isUnlocked: Bool { phase == .unlocked }
    var touchIDAvailable: Bool { biometrics.isAvailable }

    // MARK: - Loading

    func load() async {
        let storage = storage
        do {
            let loaded = try await Task.detached { try storage.load() }.value
            file = loaded
            guard let loaded else {
                phase = .needsSetup
                return
            }
            let vaultID = loaded.header.vaultID
            let secretKeys = secretKeys
            secretKeyMissing = !(await Task.detached { secretKeys.contains(vaultID: vaultID) }.value)
            touchIDEnabled = biometrics.isEnabled(vaultID: vaultID)
            phase = .locked
        } catch {
            phase = .failed(
                "Não foi possível ler o cofre em \(storage.location.vaultURL.path): \(error.localizedDescription)")
        }
    }

    // MARK: - Setup

    /// Creates the vault and stores its Secret Key in the Keychain. The session stays in `.needsSetup`
    /// (with the vault open) until `finishSetup()`, so the wizard can show the key and the Emergency Kit.
    func createVault(password: String) async throws -> SecretKey {
        let iterations = iterations
        let secretKey = try SecretKey.generate()
        let (created, key) = try await Task.detached(priority: .userInitiated) {
            let vault = try UnlockedVault.create(password: password, secretKey: secretKey, iterations: iterations)
            let key = try KeyDerivation.unlockKey(
                password: password, secretKey: secretKey, parameters: vault.header.kdf, vaultID: vault.vaultID)
            return (vault, key)
        }.value

        let secretKeys = secretKeys
        try await Task.detached { try secretKeys.save(secretKey, vaultID: created.vaultID) }.value
        let newFile = VaultFile(header: created.header)
        do {
            try storage.save(newFile, keepingBackups: backupsToKeep)
        } catch {
            try? secretKeys.delete(vaultID: created.vaultID)
            throw error
        }
        file = newFile
        vault = created
        unlockKey = key
        secretKeyMissing = false
        return secretKey
    }

    func finishSetup() {
        guard vault != nil else { return }
        allItems = []
        phase = .unlocked
    }

    // MARK: - Unlock and lock

    /// - Parameter secretKeyText: typed by the user when this Mac has no Secret Key stored; saved on success.
    func unlock(password: String, secretKeyText: String? = nil, enableTouchID: Bool = false) async throws {
        guard let file else { throw SessionError.notUnlocked }
        let header = file.header
        let typedKey = try secretKeyText.map { try SecretKey(string: $0) }
        let secretKeys = secretKeys
        let secretKey: SecretKey
        if let typedKey {
            secretKey = typedKey
        } else if let stored = try await Task.detached(operation: { try secretKeys.load(vaultID: header.vaultID) }).value {
            secretKey = stored
        } else {
            secretKeyMissing = true
            throw SessionError.secretKeyMissing
        }

        let key = try await Task.detached(priority: .userInitiated) {
            try KeyDerivation.unlockKey(
                password: password, secretKey: secretKey, parameters: header.kdf, vaultID: header.vaultID)
        }.value
        let opened: UnlockedVault
        do {
            opened = try UnlockedVault.unlock(header: header, unlockKey: key)
        } catch FreedomCoreError.wrongPasswordOrSecretKey {
            throw typedKey == nil ? SessionError.wrongPassword : SessionError.wrongPasswordOrSecretKey
        }

        if let typedKey {
            try await Task.detached { try secretKeys.save(typedKey, vaultID: header.vaultID) }.value
            secretKeyMissing = false
        }
        open(opened, unlockKey: key)
        if enableTouchID {
            try? setTouchID(enabled: true)
        }
    }

    func unlockWithTouchID() async throws {
        guard let file else { throw SessionError.notUnlocked }
        let key = try await biometrics.unlockKey(vaultID: file.header.vaultID, reason: "desbloquear o cofre")
        do {
            open(try UnlockedVault.unlock(header: file.header, unlockKey: key), unlockKey: key)
        } catch {
            // The stored key no longer matches (the master password changed): forget it.
            biometrics.disable()
            touchIDEnabled = false
            throw BiometricError.invalidated
        }
    }

    func lock() {
        backupOpener = nil
        withdrawUndo()
        hideMenus()
        closeMedia()
        guard phase == .unlocked else { return }
        onWillLock?()
        flushResume()
        resume = ResumeState()
        vault = nil
        unlockKey = nil
        allItems = []
        breaches = nil
        breachCheckedAt = nil
        unreadableItemCount = 0
        phase = .locked
    }

    private func open(_ opened: UnlockedVault, unlockKey key: SymmetricKey) {
        guard let file else { return }
        var decrypted: [VaultItem] = []
        var failures = 0
        for record in file.items {
            if let item = try? opened.open(record) {
                decrypted.append(item)
            } else {
                failures += 1
            }
        }
        vault = opened
        unlockKey = key
        allItems = decrypted
        // Damaged, or of another vault: there is just nothing to go back to.
        resume = storage.readResume().flatMap { try? opened.openResumeState($0) } ?? ResumeState()
        unreadableItemCount = failures
        phase = .unlocked
    }

    // MARK: - Items

    /// Adds or updates an item (matched by ID) and writes the vault.
    func save(_ item: VaultItem, now: Date = .now) throws {
        guard let vault, var newFile = file, phase == .unlocked else { throw SessionError.notUnlocked }
        var item = item
        item.modifiedAt = now
        // A changed login password goes to the item's history.
        if case .login(let newLogin) = item.content,
           let existing = allItems.first(where: { $0.id == item.id }),
           case .login(let oldLogin) = existing.content {
            item.content = .login(oldLogin.recordingPasswordChange(to: newLogin, at: now))
        }
        let index = newFile.items.firstIndex { $0.id == item.id }
        let version = (index.map { newFile.items[$0].version } ?? 0) + 1
        let record = try vault.seal(item, version: version)
        if let index {
            newFile.items[index] = record
        } else {
            newFile.items.append(record)
        }
        try write(newFile)
        onLocalChange?(.item(item.id))
        if let position = allItems.firstIndex(where: { $0.id == item.id }) {
            if case .login(let old) = allItems[position].content, case .login(let new) = item.content,
               old.password != new.password {
                breaches?[item.id] = nil // the old result no longer applies
            }
            allItems[position] = item
        } else {
            allItems.append(item)
        }
    }

    /// Adds many new allItems (an import) with a single write of the vault.
    func addImported(_ newItems: [VaultItem], now: Date = .now) throws {
        guard let vault, var newFile = file, phase == .unlocked else { throw SessionError.notUnlocked }
        var added: [VaultItem] = []
        for var item in newItems where !newFile.items.contains(where: { $0.id == item.id }) {
            item.modifiedAt = now
            newFile.items.append(try vault.seal(item, version: 1))
            added.append(item)
        }
        guard !added.isEmpty else { return }
        try write(newFile)
        allItems.append(contentsOf: added)
        for item in added { onLocalChange?(.item(item.id)) }
    }

    // MARK: - Trash

    /// Sends an item to the trash (synced like any edit). It leaves for good after `Trash.retention`.
    func moveToTrash(id: VaultItem.ID, now: Date = .now, offeringUndo: Bool = true) throws {
        guard var item = allItems.first(where: { $0.id == id }), !item.isInTrash, !item.isSingleton else { return }
        item.deletedAt = now
        try save(item, now: now)
        breaches?[id] = nil
        if offeringUndo { offerUndo(TrashEntry(item: item, content: .item, deletedAt: now)) }
    }

    /// Sends a file, or an album's photo, to the trash. The encrypted file stays, here and in iCloud, until it leaves it.
    func trashAttachment(_ attachmentID: UUID, from itemID: VaultItem.ID, now: Date = .now) throws {
        guard var item = item(id: itemID), let ref = item.attachments.first(where: { $0.id == attachmentID }),
              item.trashAttachment(attachmentID, at: now) else { return }
        try save(item, now: now)
        offerUndo(TrashEntry(item: item, content: .attachment(ref), deletedAt: now))
    }

    /// Sends one passkey of a login to the trash (the site still has its public key: the user removes it there too).
    func trashPasskey(itemID: VaultItem.ID, credentialID: Data, now: Date = .now) throws {
        guard var item = item(id: itemID), case .login(let login) = item.content,
              let passkey = login.passkeys.first(where: { $0.credentialID == credentialID }),
              item.trashPasskey(credentialID, at: now) else { return }
        try save(item, now: now)
        offerUndo(TrashEntry(item: item, content: .passkey(passkey), deletedAt: now))
    }

    /// Brings an item back from the trash. A cofre comes back with the items deleted together with it.
    func restore(id: VaultItem.ID, now: Date = .now) throws {
        guard let item = allItems.first(where: { $0.id == id }), let deletedAt = item.deletedAt else { return }
        let together = item.isVaultGroup
            ? allItems.filter { $0.groupID == id && $0.deletedAt.map { abs($0.timeIntervalSince(deletedAt)) < 0.01 } ?? false } : []
        try saveAll(([item] + together).map { item in
            var item = item
            item.deletedAt = nil
            return item
        }, now: now)
    }

    /// Puts something back where it was.
    func restore(_ entry: TrashEntry, now: Date = .now) throws {
        if undoOffer?.entry.id == entry.id { withdrawUndo() }
        guard var item = item(id: entry.item.id) else { return }
        switch entry.content {
        case .item:
            try restore(id: item.id, now: now)
            return
        case .attachment(let ref):
            guard item.restoreAttachment(ref.id) else { return }
        case .passkey(let passkey):
            guard item.restorePasskey(passkey.credentialID) else { return }
        }
        try save(item, now: now)
    }

    /// Deletes for good, here and in iCloud, with one write per item.
    func deleteForGood(_ entries: [TrashEntry], now: Date = .now) throws {
        if let offer = undoOffer, entries.contains(where: { $0.id == offer.entry.id }) { withdrawUndo() }
        for (itemID, group) in Dictionary(grouping: entries, by: \.item.id) {
            if group.contains(where: { $0.content == .item }) {
                // Restored meanwhile, here or on another device: it is not in the trash any more.
                if item(id: itemID)?.isInTrash == true { try deletePermanently(id: itemID) }
                continue
            }
            let ids = Set(group.map(\.id))
            try emptyOwnTrash(of: itemID, now: now, attachments: { ids.contains(.attachment($0.id, of: itemID)) },
                              passkeys: { ids.contains(.passkey($0.id, of: itemID)) })
        }
    }

    /// Deletes for good what has been in the trash for `Trash.retention`. Run after sync starts, so the deletions go out.
    func purgeExpiredTrash(now: Date = .now) throws {
        for item in Trash.expired(allItems, now: now) where !item.isSingleton { try deletePermanently(id: item.id) }
        for item in allItems {
            // The date of the item stays: cleaning up must not win over an edit made on another device.
            try emptyOwnTrash(of: item.id, now: item.modifiedAt, attachments: { Trash.isExpired($0.deletedAt, now: now) },
                              passkeys: { Trash.isExpired($0.deletedAt, now: now) })
        }
        // Closed tabs too, even if the browser is not used any more.
        if vaultID.flatMap({ item(id: BrowserState.itemID(vaultID: $0)) }) != nil { try saveBrowserState(browserState, now: now) }
    }

    private func emptyOwnTrash(of itemID: VaultItem.ID, now: Date, attachments: (TrashedAttachment) -> Bool,
                               passkeys: (TrashedPasskey) -> Bool) throws {
        guard let old = item(id: itemID) else { return }
        var item = old
        let files = item.emptyOwnTrash(attachments: attachments, passkeys: passkeys)
        guard item != old else { return }
        try save(item, now: now)
        for fileID in files.reversed() { // the original last
            storage.deleteAttachment(fileID)
            onLocalChange?(.attachmentDeletion(fileID))
        }
    }

    private func offerUndo(_ entry: TrashEntry) {
        let offer = UndoOffer(entry: entry)
        undoOffer = offer
        undoTask?.cancel()
        undoTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(8))
            guard !Task.isCancelled else { return }
            if self?.undoOffer == offer { self?.undoOffer = nil }
        }
    }

    func withdrawUndo() {
        undoTask?.cancel()
        if undoOffer != nil { undoOffer = nil }
    }

    // MARK: - Inbox (passkeys made by the AutoFill extension)

    /// Extension side: seals `item` and adds it to the inbox. Its passkeys also work here at once.
    func addToInbox(_ item: VaultItem) throws {
        guard let vault, phase == .unlocked else { throw SessionError.notUnlocked }
        let url = storage.location.inboxURL
        var records = (try? JSONDecoder().decode([EncryptedItem].self, from: Data(contentsOf: url))) ?? []
        records.removeAll { $0.id == item.id }
        records.append(try vault.seal(item, version: 1))
        #if os(iOS)
        try JSONEncoder().encode(records).write(to: url, options: [.atomic, .completeFileProtection])
        #else
        try JSONEncoder().encode(records).write(to: url, options: .atomic)
        #endif
        try? FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)
        mergeIntoMemory(item)
    }

    /// Extension side: shows inbox items (not yet in the vault) together with the vault's.
    func includeInbox() {
        guard let vault, phase == .unlocked,
              let data = try? Data(contentsOf: storage.location.inboxURL),
              let records = try? JSONDecoder().decode([EncryptedItem].self, from: data) else { return }
        for record in records { if let item = try? vault.open(record) { mergeIntoMemory(item) } }
    }

    /// App side: takes the inbox into the vault (new items are added; passkeys for an existing login are added to
    /// it, whatever else changed meanwhile) and removes it. Returns how many items changed.
    @discardableResult
    func absorbInbox(now: Date = .now) throws -> Int {
        guard let vault, phase == .unlocked else { return 0 }
        let url = storage.location.inboxURL
        guard FileManager.default.fileExists(atPath: url.path) else { return 0 }
        // Move it aside first, so a passkey the extension adds meanwhile lands in a new inbox, not lost.
        let taken = url.deletingLastPathComponent().appending(path: "entrada-\(UUID().uuidString).json")
        try FileManager.default.moveItem(at: url, to: taken)
        defer { try? FileManager.default.removeItem(at: taken) }
        let records = (try? JSONDecoder().decode([EncryptedItem].self, from: Data(contentsOf: taken))) ?? []
        var changed = 0
        var newItems: [VaultItem] = []
        for record in records {
            guard let incoming = try? vault.open(record) else { continue }
            if var current = allItems.first(where: { $0.id == incoming.id }) {
                guard case .login(var login) = current.content, case .login(let other) = incoming.content else { continue }
                let missing = other.passkeys.filter { new in !login.passkeys.contains { $0.credentialID == new.credentialID } }
                guard !missing.isEmpty else { continue }
                login.passkeys.append(contentsOf: missing)
                current.content = .login(login)
                current.deletedAt = nil
                try save(current, now: now)
                changed += 1
            } else {
                newItems.append(incoming)
            }
        }
        if !newItems.isEmpty {
            try addImported(newItems, now: now)
            changed += newItems.count
        }
        return changed
    }

    private func mergeIntoMemory(_ item: VaultItem) {
        if let position = allItems.firstIndex(where: { $0.id == item.id }) {
            guard case .login(var login) = allItems[position].content, case .login(let other) = item.content else { return }
            for passkey in other.passkeys where !login.passkeys.contains(where: { $0.credentialID == passkey.credentialID }) {
                login.passkeys.append(passkey)
            }
            allItems[position].content = .login(login)
        } else {
            allItems.append(item)
        }
    }

    // MARK: - Backups

    /// The vault file as it is on disk (everything encrypted): an exported backup.
    func backupData() throws -> Data {
        guard let file, phase == .unlocked else { throw SessionError.notUnlocked }
        return try file.encoded()
    }

    /// Opens the items of a backup. A backup of this vault opens with the vault key already in memory (it does not
    /// change with the master password); a backup of another vault needs its master password and Secret Key.
    func items(inBackup backup: VaultFile, password: String? = nil, secretKeyText: String? = nil) async throws -> [VaultItem] {
        guard phase == .unlocked else { throw SessionError.notUnlocked }
        let opener: UnlockedVault
        if backup.header.vaultID == file?.header.vaultID, let vault {
            opener = vault
        } else {
            guard let password, let secretKeyText else { throw SessionError.secretKeyMissing }
            let secretKey = try SecretKey(string: secretKeyText)
            let header = backup.header
            try header.validate()
            do {
                opener = try await Task.detached(priority: .userInitiated) {
                    try UnlockedVault.unlock(header: header, password: password, secretKey: secretKey)
                }.value
            } catch FreedomCoreError.wrongPasswordOrSecretKey {
                throw SessionError.wrongPasswordOrSecretKey
            }
        }
        backupOpener = backup.header.vaultID == file?.header.vaultID ? nil : opener
        return backup.items.compactMap { try? opener.open($0) }
    }

    /// Restores items from a backup together with their attachment files (`folder` holds `<id>.fpanexo` files
    /// from a `.fpbackup`; files already here, or kept aside, are reused). Files from another vault are re-encrypted
    /// with this vault's key.
    func addRestored(_ restored: [VaultItem], attachmentsFolder folder: URL?, backupVaultID: UUID) throws {
        guard let vault, phase == .unlocked else { throw SessionError.notUnlocked }
        var brought: [UUID] = []
        /// Puts one encrypted file in place (already here, kept aside, or from the backup).
        func bring(_ id: UUID) -> Bool {
            if storage.hasAttachment(id) { return true }
            let fromBackup = folder.flatMap { try? Data(contentsOf: $0.appending(path: "\(id.uuidString).fpanexo")) }
            guard var sealed = fromBackup ?? storage.readAttachment(id) else { return false }
            if backupVaultID != file?.header.vaultID {
                guard let opener = backupOpener, let plain = try? opener.openAttachment(sealed, id: id),
                      let resealed = try? vault.sealAttachment(plain, id: id) else { return false }
                sealed = resealed
            }
            guard (try? storage.writeAttachment(sealed, id: id)) != nil else { return false }
            brought.append(id)
            return true
        }
        func bringFiles(_ ref: AttachmentRef) -> AttachmentRef? {
            guard bring(ref.id) else { return nil }
            var ref = ref
            if let thumbnail = ref.thumbnailID, !bring(thumbnail) { ref.thumbnailID = nil }
            return ref
        }
        var items = restored
        for index in items.indices {
            items[index].attachments = items[index].attachments.compactMap(bringFiles)
            items[index].trashedAttachments = items[index].trashedAttachments.compactMap { trashed in
                bringFiles(trashed.ref).map { TrashedAttachment(ref: $0, deletedAt: trashed.deletedAt) }
            }
        }
        try addImported(items)
        for id in brought { onLocalChange?(.attachment(id)) }
    }

    /// Encrypted attachment files of the live and trashed items that are on this device, for an exported backup.
    func attachmentFilesForBackup() -> [(id: UUID, url: URL)] {
        allItems.flatMap(\.storedAttachments).flatMap(\.fileIDs).compactMap { id in storage.attachmentFile(id).map { (id, $0) } }
    }

    /// Before a backup: brings from iCloud the attachment files that are not on this device (each device only
    /// downloads what it opens). Returns the names of the files that could not be brought.
    func downloadMissingAttachments(progress: (_ done: Int, _ total: Int) -> Void = { _, _ in }) async -> [String] {
        let missing = allItems.flatMap(\.storedAttachments).flatMap { ref in
            ref.fileIDs.map { (id: $0, name: ref.fileName, isOriginal: $0 == ref.id) }
        }.filter { storage.attachmentFile($0.id) == nil }
        var failed: [String] = []
        for (index, file) in missing.enumerated() {
            progress(index, missing.count)
            // A missing preview is no loss: it is made again from the photo.
            if (try? await sealedFile(file.id)) == nil, file.isOriginal { failed.append(file.name) }
        }
        return failed
    }

    func deletePermanently(id: VaultItem.ID) throws {
        guard var newFile = file, phase == .unlocked else { throw SessionError.notUnlocked }
        let attachments = allItems.first { $0.id == id }?.storedAttachments ?? []
        newFile.items.removeAll { $0.id == id }
        try write(newFile)
        onLocalChange?(.deletion(id))
        for fileID in attachments.flatMap(\.fileIDs) {
            storage.deleteAttachment(fileID)
            onLocalChange?(.attachmentDeletion(fileID))
        }
        allItems.removeAll { $0.id == id }
        breaches?[id] = nil
    }

    // MARK: - Mídias lock

    /// Opens Mídias with the master password (never Touch ID). They close again on `closeMedia()`.
    func openMedia(password: String) async throws {
        try await verifyMasterPassword(password)
        guard phase == .unlocked else { throw SessionError.notUnlocked } // locked while checking
        openMediaNow()
    }

    private func openMediaNow() {
        mediaLastUsed = .now
        mediaIsOpen = true
        mediaWatch?.cancel()
        mediaWatch = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(10))
                guard let self, self.mediaIsOpen else { return }
                self.closeMediaIfIdle()
            }
        }
    }

    /// On lock, on leaving the app (iPhone), by the button, or after `mediaIdleLimit` without opening a photo.
    func closeMedia() {
        mediaWatch?.cancel()
        mediaWatch = nil
        thumbnails.removeAllObjects()
        if undoOffer?.entry.item.kind == .mediaAlbum { withdrawUndo() }
        if mediaIsOpen { mediaIsOpen = false }
        menuClosed(.media)
    }

    func closeMediaIfIdle(now: Date = .now) {
        guard !opensWithMenus(.media) else { return } // `hideMenusIfIdle` decides, for all of them
        if now.timeIntervalSince(mediaLastUsed) >= Self.mediaIdleLimit { closeMedia() }
    }

    /// Something is being watched: do not close for lack of use.
    func keepMediaOpen() { mediaLastUsed = .now }

    /// True for an album's photo while Mídias are closed. Files attached to logins, notes and cards are not affected.
    private func isClosedMedia(_ ref: AttachmentRef) -> Bool {
        if mediaIsOpen { return false }
        return allItems.contains { $0.kind == .mediaAlbum && $0.storedAttachments.contains { $0.id == ref.id } }
    }

    // MARK: - Menus trancados

    private var storedMenuLock: MenuLock {
        guard let vaultID, case .menuLock(let lock) = item(id: MenuLock.itemID(vaultID: vaultID))?.content else { return MenuLock() }
        return lock
    }

    /// The menu must not be on screen, nor anything that shows it exists.
    func isHidden(_ menu: MenuLock.Menu) -> Bool { menuLock.menus.contains(menu) && !menusAreVisible }

    private func isHidden(_ item: VaultItem) -> Bool { item.kind == .mediaAlbum && isHidden(.media) }

    /// Kinds to offer in "new item" menus, filters and the sidebar.
    var listedKinds: [ItemKind] { ItemKind.itemKinds.filter { $0 != .mediaAlbum || !isHidden(.media) } }

    /// Opened by the menus' password, so it closes together with the others.
    func opensWithMenus(_ menu: MenuLock.Menu) -> Bool { menusAreVisible && menuLock.menus.contains(menu) }

    /// Shows the locked menus, already open, with their password or the master password.
    func openMenus(password: String) async throws {
        let lock = menuLock
        guard phase == .unlocked else { throw SessionError.notUnlocked }
        guard lock.isOn else { throw SessionError.wrongMenuPassword }
        if !(await Task.detached(priority: .userInitiated, operation: { lock.matches(password) }).value),
           !(try await isMasterPassword(password)) {
            throw SessionError.wrongMenuPassword
        }
        guard phase == .unlocked, menuLock == lock else { throw SessionError.notUnlocked } // changed while checking
        showMenus()
    }

    /// Turns the lock on and hides the menus. It takes the master password, because the new one will open Mídias and the
    /// browser, which until now only the master password did.
    func lockMenus(_ menus: Set<MenuLock.Menu>, password: String, masterPassword: String) async throws {
        try await verifyMasterPassword(masterPassword)
        let lock = try await newMenuLock(menus, password: password)
        try saveMenuLock(lock)
        closeAll(menus)
    }

    /// Changes which menus are locked; none turns the lock off. Adding one takes the master password, for the same
    /// reason as `lockMenus`.
    func setLockedMenus(_ menus: Set<MenuLock.Menu>, masterPassword: String? = nil) async throws {
        guard menusAreVisible else { throw SessionError.menusHidden }
        let before = menuLock.menus
        if !menus.isSubset(of: before) {
            guard let masterPassword else { throw SessionError.wrongPassword }
            try await verifyMasterPassword(masterPassword)
            guard menusAreVisible, menuLock.menus == before else { throw SessionError.menusHidden }
        }
        try saveMenuLock(menuLock.locking(menus))
        // The ones that left the lock ask for the master password again.
        let removed = before.subtracting(menus)
        if removed.contains(.media) { closeMedia() }
        if removed.contains(.browser) { onBrowserAccess?(false) }
        if menus.isEmpty { closeAll([]) } else { showMenus() }
    }

    func changeMenuPassword(to password: String) async throws {
        guard menusAreVisible else { throw SessionError.menusHidden }
        let lock = try await newMenuLock(menuLock.menus, password: password)
        guard menusAreVisible, menuLock.menus == lock.menus else { throw SessionError.menusHidden }
        try saveMenuLock(lock)
    }

    private func newMenuLock(_ menus: Set<MenuLock.Menu>, password: String) async throws -> MenuLock {
        guard MenuLock.isLongEnough(password) else { throw SessionError.menuPasswordTooShort }
        // It is typed in plain sight, in the search field.
        if try await isMasterPassword(password) { throw SessionError.menuPasswordIsMaster }
        let iterations = iterations
        return try await Task.detached(priority: .userInitiated) {
            try MenuLock(menus: menus, password: password, iterations: iterations)
        }.value
    }

    private func isMasterPassword(_ password: String) async throws -> Bool {
        do {
            try await verifyMasterPassword(password)
            return true
        } catch SessionError.wrongPassword {
            return false
        }
    }

    private func saveMenuLock(_ lock: MenuLock) throws {
        guard let vaultID, phase == .unlocked else { throw SessionError.notUnlocked }
        let id = MenuLock.itemID(vaultID: vaultID)
        var item = item(id: id) ?? VaultItem(content: .menuLock(lock), id: id)
        item.content = .menuLock(lock)
        item.deletedAt = nil
        try save(item)
    }

    private func showMenus() {
        menusLastUsed = .now
        menusAreVisible = true
        if menuLock.menus.contains(.media) { openMediaNow() }
        if menuLock.menus.contains(.browser) { onBrowserAccess?(true) }
        menusWatch?.cancel()
        menusWatch = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(10))
                guard let self, self.menusAreVisible else { return }
                self.hideMenusIfIdle()
            }
        }
    }

    /// On lock, on leaving the app (iPhone), by a button, or after `mediaIdleLimit` without use of any of them.
    func hideMenus() {
        if menusAreVisible { closeAll(menuLock.menus) }
    }

    func hideMenusIfIdle(now: Date = .now) {
        if now.timeIntervalSince(menusLastUsed) >= Self.mediaIdleLimit { hideMenus() }
    }

    /// One of the locked menus is in use: none of them closes for lack of use.
    func noteMenuUse() { menusLastUsed = .now }

    /// Mídias or the browser closed: if the menus' password had opened it, all of them go.
    func menuClosed(_ menu: MenuLock.Menu) {
        if opensWithMenus(menu) { hideMenus() }
    }

    private func closeAll(_ menus: Set<MenuLock.Menu>) {
        menusWatch?.cancel()
        menusWatch = nil
        if menusAreVisible { menusAreVisible = false } // first: closing a menu comes back here
        if menus.contains(.media) { closeMedia() }
        if menus.contains(.browser) { onBrowserAccess?(false) }
    }

    // MARK: - Attachments

    /// Encrypts `data` (off the main thread), stores it next to the vault and adds it to the item. `preview` is the
    /// small version of a photo, stored as an encrypted file of its own.
    @discardableResult
    func addAttachment(to itemID: VaultItem.ID, fileName: String, contentType: String, data: Data,
                       preview: MediaImage.Preview? = nil, now: Date = .now) async throws -> AttachmentRef {
        guard let vault, phase == .unlocked else { throw SessionError.notUnlocked }
        guard data.count <= AttachmentRef.maximumSize else { throw FreedomCoreError.attachmentTooLarge }
        mediaLastUsed = .now // a long import does not close Mídias
        let ref = AttachmentRef(fileName: fileName, contentType: contentType, size: data.count, createdAt: now,
                                thumbnailID: preview.map { _ in UUID() }, capturedAt: preview?.capturedAt, duration: preview?.duration)
        let (sealed, sealedPreview) = try await Task.detached(priority: .userInitiated) {
            let small: Data? = if let id = ref.thumbnailID, let preview { try vault.sealAttachment(preview.jpeg, id: id) } else { nil }
            return (try vault.sealAttachment(data, id: ref.id), small)
        }.value
        try storage.writeAttachment(sealed, id: ref.id)
        if let id = ref.thumbnailID, let sealedPreview { try storage.writeAttachment(sealedPreview, id: id) }
        guard var item = allItems.first(where: { $0.id == itemID }) else {
            ref.fileIDs.forEach(storage.deleteAttachment)
            throw SessionError.notUnlocked
        }
        item.attachments.append(ref)
        try save(item, now: now)
        for fileID in ref.fileIDs { onLocalChange?(.attachment(fileID)) }
        return ref
    }

    /// The decrypted file, from this device or, if needed, downloaded from iCloud first. Kept only in memory.
    func attachmentData(_ ref: AttachmentRef) async throws -> Data {
        guard !isClosedMedia(ref) else { throw SessionError.mediaClosed }
        mediaLastUsed = .now
        let data = try await openFile(ref.id)
        guard !isClosedMedia(ref) else { throw SessionError.mediaClosed } // closed meanwhile
        return data
    }

    /// Preview of a photo, decoded. Without a stored one (or if it has not reached iCloud yet) it is made from the
    /// original, but only if that is already here: a grid never downloads originals.
    func thumbnail(for ref: AttachmentRef) async -> CGImage? {
        guard !isClosedMedia(ref) else { return nil }
        mediaLastUsed = .now
        if let cached = thumbnails.object(forKey: ref.id as NSUUID) { return cached }
        var data: Data?
        if let id = ref.thumbnailID { data = try? await openFile(id) }
        if data == nil, !ref.isVideo, storage.hasAttachment(ref.id) { data = try? await openFile(ref.id) }
        guard let data else { return nil }
        let image = await Task.detached(priority: .userInitiated) {
            MediaImage.decode(data, maximumSide: MediaImage.previewSide)
        }.value
        // Locked or closed meanwhile: nothing from the vault stays in memory.
        guard let image, phase == .unlocked, !isClosedMedia(ref) else { return nil }
        thumbnails.setObject(image, forKey: ref.id as NSUUID)
        return image
    }

    private func openFile(_ id: UUID) async throws -> Data {
        let sealed = try await sealedFile(id)
        guard let vault, phase == .unlocked else { throw SessionError.notUnlocked }
        return try await Task.detached(priority: .userInitiated) { try vault.openAttachment(sealed, id: id) }.value
    }

    /// The encrypted bytes, from this device or from iCloud (then kept here).
    private func sealedFile(_ id: UUID) async throws -> Data {
        guard phase == .unlocked else { throw SessionError.notUnlocked }
        if let sealed = storage.readAttachment(id) { return sealed }
        guard let fetcher = attachmentFetcher, let downloaded = try await fetcher(id) else { throw AttachmentError.notAvailable }
        try storage.writeAttachment(downloaded, id: id)
        return downloaded
    }

    /// Files on this device that no item (trash included) mentions any more, e.g. removed on another device.
    func removeOrphanAttachments() {
        guard phase == .unlocked else { return }
        let referenced = Set(allItems.flatMap { $0.storedAttachments.flatMap(\.fileIDs) })
        for id in storage.storedAttachmentIDs() where !referenced.contains(id) { storage.deleteAttachment(id) }
    }

    nonisolated enum AttachmentError: LocalizedError {
        case notAvailable

        var errorDescription: String? {
            "O arquivo ainda não chegou a este aparelho. Confira a conexão e a sincronização com o iCloud."
        }
    }

    func toggleFavorite(id: VaultItem.ID) throws {
        guard var item = allItems.first(where: { $0.id == id }) else { return }
        item.isFavorite.toggle()
        try save(item, now: item.modifiedAt)
    }

    // MARK: - Cofres (groups)

    /// Creates a "Cofre" at the end of the menu and returns it.
    @discardableResult
    func createGroup(name: String, color: String, symbol: String, now: Date = .now) throws -> VaultItem {
        let order = (groups.compactMap { $0.vaultGroup?.order }.max() ?? -1) + 1
        let group = VaultItem(content: .vaultGroup(VaultGroup(name: name, color: color, symbol: symbol, order: order)),
                              createdAt: now)
        try save(group, now: now)
        return group
    }

    /// Saves name, color, symbol or order of a "Cofre".
    func updateGroup(id: VaultItem.ID, _ change: (inout VaultGroup) -> Void, now: Date = .now) throws {
        guard var item = allItems.first(where: { $0.id == id }), case .vaultGroup(var group) = item.content else { return }
        change(&group)
        item.content = .vaultGroup(group)
        try save(item, now: now)
    }

    /// New menu order of the "Cofres" (the IDs in the order wanted). Only groups whose position changed are saved.
    func reorderGroups(_ ids: [VaultItem.ID], now: Date = .now) throws {
        var changed: [VaultItem] = []
        for (position, id) in ids.enumerated() {
            guard var item = allItems.first(where: { $0.id == id }), case .vaultGroup(var group) = item.content,
                  group.order != position else { continue }
            group.order = position
            item.content = .vaultGroup(group)
            changed.append(item)
        }
        try saveAll(changed, now: now)
    }

    /// Puts items in a "Cofre" (nil = "Sem cofre") with one write of the vault.
    func moveItems(_ ids: [VaultItem.ID], toGroup groupID: VaultItem.ID?, now: Date = .now) throws {
        let wanted = Set(ids)
        let moved = allItems.filter { wanted.contains($0.id) && !$0.isInternal && $0.groupID != groupID }.map { item in
            var item = item
            item.groupID = groupID
            return item
        }
        try saveAll(moved, now: now)
    }

    /// What happens to the items of a "Cofre" that is deleted.
    enum GroupDeletion: Equatable {
        /// To another "Cofre", or to "Sem cofre" with nil.
        case moveItems(to: VaultItem.ID?)
        /// To the trash with the group.
        case trashItems
    }

    /// Deletes a "Cofre": the group goes to the trash (so a deletion synced from elsewhere can be undone like an
    /// item's) and its items are moved or trashed, all in one write.
    func deleteGroup(id: VaultItem.ID, items handling: GroupDeletion, now: Date = .now) throws {
        guard var group = allItems.first(where: { $0.id == id && $0.isVaultGroup }) else { return }
        var changed: [VaultItem] = []
        for var item in allItems where !item.isVaultGroup && item.groupID == id {
            switch handling {
            case .moveItems(let target):
                item.groupID = target
            case .trashItems:
                // A hidden album was not in the count the user saw: it stays, without a cofre.
                if isHidden(item) { item.groupID = nil } else if item.deletedAt == nil { item.deletedAt = now }
            }
            changed.append(item)
        }
        group.deletedAt = now
        changed.append(group)
        try saveAll(changed, now: now)
        if scope == .group(id) { scope = .all }
    }

    /// Puts items without a cofre into cofres by name (1Password import: one cofre per 1Password vault), creating
    /// the cofres that do not exist yet (same name, case and accents ignored). Items already in a cofre stay put.
    /// Returns how many items were moved.
    @discardableResult
    func organize(byGroupName names: [VaultItem.ID: String], now: Date = .now) throws -> Int {
        let known = Set(groups.map(\.id))
        let ungrouped = items.filter { VaultScope.ungrouped.includes($0, knownGroups: known) && names[$0.id] != nil }
        guard !ungrouped.isEmpty else { return 0 }
        func key(_ name: String) -> String { name.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil) }
        var groupByName: [String: VaultItem.ID] = [:]
        for group in groups { groupByName[key(group.title)] = groupByName[key(group.title)] ?? group.id }
        var palette = ["blue", "orange", "green", "purple", "pink", "teal", "yellow", "gray"].makeIterator()
        for name in Set(ungrouped.compactMap { names[$0.id] }).sorted() where groupByName[key(name)] == nil {
            let symbol = key(name).contains("trabalho") || key(name).contains("work") ? "briefcase"
                : key(name).contains("famil") ? "family" : "person"
            groupByName[key(name)] = try createGroup(name: name, color: palette.next() ?? "blue", symbol: symbol, now: now).id
        }
        let moved = ungrouped.compactMap { item -> VaultItem? in
            guard let name = names[item.id], let groupID = groupByName[key(name)] else { return nil }
            var item = item
            item.groupID = groupID
            return item
        }
        try saveAll(moved, now: now)
        return moved.count
    }

    /// The live "Cofre" an item is in (nil for "Sem cofre", or a group that no longer exists).
    func group(of item: VaultItem) -> VaultItem? {
        guard let groupID = item.groupID else { return nil }
        return groups.first { $0.id == groupID }
    }

    /// Group for a new item: the chosen "Cofre", if any.
    var groupForNewItems: VaultItem.ID? {
        if case .group(let id) = effectiveScope { return id }
        return nil
    }

    /// Saves many items with a single write of the vault (moving hundreds of items one by one would rewrite the
    /// file hundreds of times). Same rules as `save`, except the password history (no password changes here).
    func saveAll(_ changed: [VaultItem], now: Date = .now) throws {
        guard !changed.isEmpty else { return }
        guard let vault, var newFile = file, phase == .unlocked else { throw SessionError.notUnlocked }
        var saved: [VaultItem] = []
        for var item in changed {
            item.modifiedAt = now
            let index = newFile.items.firstIndex { $0.id == item.id }
            let record = try vault.seal(item, version: (index.map { newFile.items[$0].version } ?? 0) + 1)
            if let index { newFile.items[index] = record } else { newFile.items.append(record) }
            saved.append(item)
        }
        try write(newFile)
        // One assignment: every change of `allItems` re-runs the Watchtower analysis.
        var updated = allItems
        for item in saved {
            if let position = updated.firstIndex(where: { $0.id == item.id }) {
                updated[position] = item
            } else {
                updated.append(item)
            }
        }
        allItems = updated
        for item in saved { onLocalChange?(.item(item.id)) }
    }

    func item(id: VaultItem.ID?) -> VaultItem? {
        guard let id else { return nil }
        return allItems.first { $0.id == id }
    }

    // MARK: - Browser

    /// Tabs and favorites as stored. Read even if the record is marked deleted: only `BrowserState` says what is gone.
    var browserState: BrowserState {
        guard let vaultID, case .browser(let state) = item(id: BrowserState.itemID(vaultID: vaultID))?.content else { return BrowserState() }
        return state
    }

    /// Merges `state` into the stored one and writes it if something changed. No backup is made: tabs change all the
    /// time and would push the useful backups out. Returns what is stored now.
    @discardableResult
    func saveBrowserState(_ state: BrowserState, now: Date = .now) throws -> BrowserState {
        guard let vaultID, let vault, var newFile = file, phase == .unlocked else { throw SessionError.notUnlocked }
        let id = BrowserState.itemID(vaultID: vaultID)
        let existing = item(id: id)
        let merged = browserState.merged(with: state).pruned(now: now)
        guard merged != browserState || existing?.isInTrash == true else { return merged }
        var item = existing ?? VaultItem(content: .browser(merged), id: id, createdAt: now)
        item.content = .browser(merged)
        item.deletedAt = nil
        item.modifiedAt = now
        let index = newFile.items.firstIndex { $0.id == id }
        let record = try vault.seal(item, version: (index.map { newFile.items[$0].version } ?? 0) + 1)
        if let index { newFile.items[index] = record } else { newFile.items.append(record) }
        try write(newFile, makingBackup: false)
        replaceDecrypted(item)
        onLocalChange?(.item(id))
        return merged
    }

    // MARK: - Where the tabs and videos were

    /// Writes are grouped: a video moves all the time.
    func updateResume(within seconds: TimeInterval = 10, _ change: (inout ResumeState) -> Void) {
        guard phase == .unlocked else { return }
        var new = resume
        change(&new)
        guard new != resume else { return }
        resume = new
        let deadline = Date.now.addingTimeInterval(seconds)
        guard deadline < resumeDeadline else { return }
        resumeDeadline = deadline
        resumeTask?.cancel()
        resumeTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(seconds))
            guard !Task.isCancelled else { return }
            self?.flushResume()
        }
    }

    /// Writes pending changes now: before locking, and when the app leaves the screen or closes.
    func flushResume() {
        guard resumeDeadline != .distantFuture else { return }
        resumeTask?.cancel()
        resumeDeadline = .distantFuture
        guard let vault, phase == .unlocked else { return }
        let files = Set(allItems.flatMap { $0.storedAttachments.map(\.id) })
        resume.media = resume.media.filter { files.contains($0.key) }
        do {
            try storage.writeResume(vault.seal(resume))
        } catch {
            Log.app.error("Place in tabs and videos not saved: \(error.localizedDescription, privacy: .public)")
        }
    }

    /// Where a video of an album stopped. Near the start or the end, it is forgotten.
    func noteMediaPosition(_ id: UUID, seconds: Double, duration: Double) {
        guard mediaIsOpen else { return }
        updateResume { $0.media[id] = ResumeState.Position(seconds: seconds, duration: duration) }
    }

    // MARK: - Watchtower

    /// Checks every login password against Have I Been Pwned (k-anonymity). Only runs when the user asks.
    func checkBreaches(now: Date = .now) async throws {
        guard phase == .unlocked else { throw SessionError.notUnlocked }
        let found = try await BreachCheck.run(items: items, fetcher: breachFetcher)
        guard phase == .unlocked else { return } // locked meanwhile: drop the result
        breaches = found
        breachCheckedAt = now
    }

    // MARK: - Settings actions

    func setTouchID(enabled: Bool) throws {
        guard let vaultID else { return }
        if enabled {
            guard let unlockKey, phase == .unlocked || phase == .needsSetup else { throw SessionError.notUnlocked }
            try biometrics.enable(unlockKey: unlockKey, vaultID: vaultID)
        } else {
            biometrics.disable()
        }
        touchIDEnabled = biometrics.isEnabled(vaultID: vaultID)
    }

    /// Re-wraps the vault key for a new master password; the allItems are not re-encrypted.
    func changeMasterPassword(current: String, new: String) async throws {
        guard let vault, let file, phase == .unlocked else { throw SessionError.notUnlocked }
        let header = file.header
        let iterations = iterations
        let secretKeys = secretKeys
        let menuLock = menuLock
        if await Task.detached(priority: .userInitiated, operation: { menuLock.matches(new) }).value {
            throw SessionError.menuPasswordIsMaster
        }
        guard let secretKey = try await Task.detached(operation: { try secretKeys.load(vaultID: header.vaultID) }).value
        else { throw SessionError.secretKeyMissing }

        let (rewrapped, newKey) = try await Task.detached(priority: .userInitiated) {
            let currentKey = try KeyDerivation.unlockKey(
                password: current, secretKey: secretKey, parameters: header.kdf, vaultID: header.vaultID)
            guard (try? UnlockedVault.unlock(header: header, unlockKey: currentKey)) != nil else {
                throw SessionError.wrongPassword
            }
            let rewrapped = try vault.rewrapped(password: new, secretKey: secretKey, iterations: iterations)
            let newKey = try KeyDerivation.unlockKey(
                password: new, secretKey: secretKey, parameters: rewrapped.header.kdf, vaultID: header.vaultID)
            return (rewrapped, newKey)
        }.value

        var newFile = file
        newFile.header = rewrapped.header
        try write(newFile)
        onLocalChange?(.header)
        self.vault = rewrapped
        unlockKey = newKey
        if touchIDEnabled {
            try? biometrics.enable(unlockKey: newKey, vaultID: header.vaultID)
        }
    }

    /// Checks the master password again (before showing the Secret Key to another device).
    func verifyMasterPassword(_ password: String) async throws {
        guard let header = file?.header, phase == .unlocked else { throw SessionError.notUnlocked }
        let secretKeys = secretKeys
        guard let secretKey = try await Task.detached(operation: { try secretKeys.load(vaultID: header.vaultID) }).value
        else { throw SessionError.secretKeyMissing }
        let key = try await Task.detached(priority: .userInitiated) {
            try KeyDerivation.unlockKey(
                password: password, secretKey: secretKey, parameters: header.kdf, vaultID: header.vaultID)
        }.value
        guard (try? UnlockedVault.unlock(header: header, unlockKey: key)) != nil else { throw SessionError.wrongPassword }
    }

    /// Recovery drill: checks that the Secret Key as written on the Emergency Kit, plus the master password, open
    /// this vault on their own (as on a new device). Changes nothing.
    func verifyRecovery(secretKeyText: String, password: String) async throws {
        guard let header = file?.header, phase == .unlocked else { throw SessionError.notUnlocked }
        let secretKey = try SecretKey(string: secretKeyText)
        let key = try await Task.detached(priority: .userInitiated) {
            try KeyDerivation.unlockKey(
                password: password, secretKey: secretKey, parameters: header.kdf, vaultID: header.vaultID)
        }.value
        guard (try? UnlockedVault.unlock(header: header, unlockKey: key)) != nil else {
            throw SessionError.wrongPasswordOrSecretKey
        }
    }

    /// The Secret Key, for a new Emergency Kit. Only while unlocked.
    func secretKeyForEmergencyKit() async throws -> SecretKey {
        guard let vaultID, phase == .unlocked || phase == .needsSetup, vault != nil else { throw SessionError.notUnlocked }
        let secretKeys = secretKeys
        guard let key = try await Task.detached(operation: { try secretKeys.load(vaultID: vaultID) }).value
        else { throw SessionError.secretKeyMissing }
        return key
    }

    // MARK: - iCloud sync

    var currentHeader: VaultHeader? { file?.header }
    var encryptedItemIDs: [UUID] { file?.items.map(\.id) ?? [] }

    func encryptedItem(id: UUID) -> EncryptedItem? {
        file?.items.first { $0.id == id }
    }

    /// Applies an item that came from iCloud. With a pending local edit of the same item the two are merged
    /// (`SyncMerge`). Returns true when the result must be sent back.
    @discardableResult
    func applyRemote(_ record: EncryptedItem, localPending: Bool) throws -> Bool {
        guard let vault, var newFile = file, phase == .unlocked else { throw SessionError.notUnlocked }
        let index = newFile.items.firstIndex { $0.id == record.id }
        if let index, newFile.items[index] == record { return false }
        // Only records sealed with this vault key (and this item ID) are accepted; anything else is not ours.
        guard let remote = try? vault.open(record) else {
            Log.sync.error("Rejected an item from iCloud that does not open with this vault key")
            return false
        }
        // Replay of an older, genuine version (e.g. a password already changed): the date inside the ciphertext
        // cannot be forged, so refuse anything older than what this Mac has, and send ours back.
        if let local = allItems.first(where: { $0.id == record.id }), remote.modifiedAt < local.modifiedAt, !localPending {
            Log.sync.notice("Rejected an older version of an item from iCloud")
            return true
        }

        if let index, localPending, let local = allItems.first(where: { $0.id == record.id }) {
            let outcome = SyncMerge.resolve(local: local, remote: remote)
            if outcome.needsUpload {
                let version = max(newFile.items[index].version, record.version) + 1
                newFile.items[index] = try vault.seal(outcome.item, version: version)
            } else {
                newFile.items[index] = record
            }
            try write(newFile, makingBackup: remote.kind != .browser)
            replaceDecrypted(outcome.item)
            if remote.kind == .browser { onRemoteBrowserChange?() }
            // Photos only this side still had: make sure iCloud has their files too.
            let onServer = Set(remote.storedAttachments.map(\.id))
            for ref in outcome.item.storedAttachments where !onServer.contains(ref.id) {
                for fileID in ref.fileIDs where storage.hasAttachment(fileID) { onLocalChange?(.attachment(fileID)) }
            }
            return outcome.needsUpload
        }

        if let index {
            newFile.items[index] = record
        } else {
            newFile.items.append(record)
        }
        try write(newFile, makingBackup: remote.kind != .browser)
        replaceDecrypted(remote)
        if remote.kind == .browser { onRemoteBrowserChange?() }
        return false
    }

    /// A record deleted in iCloud. A live item goes to the trash here (and back to iCloud as a trashed item), so a
    /// deletion from another device, or from someone with access to the iCloud account, can be undone for 60
    /// days. An item already in the trash is deleted for good (another device emptied the trash or purged it).
    func applyRemoteDeletion(id: UUID, now: Date = .now) throws {
        guard var newFile = file, phase == .unlocked else { throw SessionError.notUnlocked }
        guard newFile.items.contains(where: { $0.id == id }) else { return }
        // Tabs and favorites are closed one by one, never as a whole, and the menu lock is turned off by an edit: put
        // the record back.
        if item(id: id)?.isSingleton == true {
            onLocalChange?(.item(id))
            return
        }
        if let item = allItems.first(where: { $0.id == id }), !item.isInTrash {
            try moveToTrash(id: id, now: now, offeringUndo: false)
            return
        }
        // Gone for good: keep a copy first (someone with the iCloud account could delete twice).
        try storage.backUpBeforeRemoteDeletion(now: now)
        for fileID in (allItems.first(where: { $0.id == id })?.storedAttachments ?? []).flatMap(\.fileIDs) {
            storage.setAsideAttachment(fileID, now: now)
        }
        newFile.items.removeAll { $0.id == id }
        try write(newFile)
        allItems.removeAll { $0.id == id }
        breaches?[id] = nil
    }

    /// MAC for sending the header to iCloud (needs the open vault).
    func headerMAC(for header: VaultHeader) -> Data? {
        try? vault?.headerMAC(for: header)
    }

    /// Whether a header from iCloud was signed with this vault's key.
    func isAuthenticHeader(_ header: VaultHeader, mac: Data?) -> Bool {
        guard let vault, let mac else { return false }
        return vault.isAuthentic(header, mac: mac)
    }

    /// A newer header from another device (the master password changed there). The vault key is the same, so the
    /// open vault keeps working; the next unlock needs the new password.
    func applyRemoteHeader(_ header: VaultHeader) throws {
        guard var newFile = file, header.vaultID == newFile.header.vaultID, header != newFile.header else { return }
        try header.validate()
        newFile.header = header
        try write(newFile)
        // The unlock key behind Touch ID belonged to the old password: it no longer opens the vault.
        unlockKey = nil
        if touchIDEnabled {
            biometrics.disable()
            touchIDEnabled = false
        }
    }

    private func replaceDecrypted(_ item: VaultItem) {
        let lockBefore = menuLock
        // Changed on another device: the new password or choice counts from now on.
        defer { if menuLock != lockBefore { closeAll(lockBefore.menus.union(menuLock.menus)) } }
        if let position = allItems.firstIndex(where: { $0.id == item.id }) {
            if case .login(let old) = allItems[position].content, case .login(let new) = item.content,
               old.password != new.password {
                breaches?[item.id] = nil
            }
            allItems[position] = item
        } else {
            allItems.append(item)
        }
    }

    /// Opens a vault downloaded from iCloud on this Mac: checks the Secret Key and password, then stores the key in
    /// the Keychain and writes the file. Ends unlocked.
    func adoptCloudVault(_ downloaded: VaultFile, password: String, secretKeyText: String) async throws {
        let header = downloaded.header
        let secretKey = try SecretKey(string: secretKeyText)
        let key = try await Task.detached(priority: .userInitiated) {
            try KeyDerivation.unlockKey(
                password: password, secretKey: secretKey, parameters: header.kdf, vaultID: header.vaultID)
        }.value
        let opened: UnlockedVault
        do {
            opened = try UnlockedVault.unlock(header: header, unlockKey: key)
        } catch FreedomCoreError.wrongPasswordOrSecretKey {
            throw SessionError.wrongPasswordOrSecretKey
        }
        let secretKeys = secretKeys
        try await Task.detached { try secretKeys.save(secretKey, vaultID: header.vaultID) }.value
        try storage.save(downloaded, keepingBackups: backupsToKeep)
        file = downloaded
        secretKeyMissing = false
        touchIDEnabled = biometrics.isEnabled(vaultID: header.vaultID)
        open(opened, unlockKey: key)
    }

    // MARK: - Disk

    private var backupsToKeep: Int {
        let value = defaults.integer(forKey: SettingsKey.backupsToKeep)
        return value > 0 ? value : VaultStorage.defaultBackupsToKeep
    }

    private func write(_ newFile: VaultFile, makingBackup: Bool = true) throws {
        try storage.save(newFile, keepingBackups: makingBackup ? backupsToKeep : 0)
        file = newFile
    }
}
