import CryptoKit
import Foundation
import Testing
@testable import FreedomCore

@Suite("Vault")
struct VaultTests {
    static let password = "Ônibus-lilás-42-guarda-chuva"
    static let iterations = Fixture.iterations

    let secretKey: SecretKey
    let vault: UnlockedVault

    init() throws {
        secretKey = try SecretKey.generate()
        vault = try UnlockedVault.create(password: Self.password, secretKey: secretKey, iterations: Self.iterations)
    }

    static let sampleItems: [VaultItem] = [
        VaultItem(content: .login(LoginItem(
            title: "Banco Exemplo", username: "samuel@example.com", password: "s3nh@-Sup3r-Secreta",
            urls: ["https://banco.example.com/login"], notes: "conta corrente"))),
        VaultItem(content: .secureNote(SecureNote(title: "Wi-Fi de casa", text: "rede: Casa / senha: abacaxi-azul"))),
        VaultItem(content: .card(CardItem(
            title: "Cartão Viagem", cardholderName: "SAMUEL R", number: "4111111111111111",
            expirationMonth: 7, expirationYear: 2031, securityCode: "987", pin: "2468"))),
    ]

    // MARK: - Round trips

    @Test func createThenUnlock() throws {
        let unlocked = try UnlockedVault.unlock(header: vault.header, password: Self.password, secretKey: secretKey)
        #expect(unlocked.vaultID == vault.vaultID)
        let sealed = try vault.seal(Self.sampleItems[0])
        #expect(try unlocked.open(sealed) == Self.sampleItems[0])
    }

    @Test func itemsRoundTrip() throws {
        for item in Self.sampleItems {
            let sealed = try vault.seal(item, version: 3)
            #expect(sealed.id == item.id)
            #expect(sealed.version == 3)
            #expect(sealed.modifiedAt == item.modifiedAt)
            #expect(try vault.open(sealed) == item)
        }
    }

    @Test func sameItemEncryptsDifferentlyEachTime() throws {
        let item = Self.sampleItems[0]
        #expect(try vault.seal(item).ciphertext != vault.seal(item).ciphertext)
    }

    @Test func fileRoundTrip() throws {
        let items = try Self.sampleItems.map { try vault.seal($0) }
        let data = try VaultFile(header: vault.header, items: items).encoded()
        let file = try VaultFile.decode(from: data)
        #expect(file.header == vault.header)
        let unlocked = try UnlockedVault.unlock(header: file.header, password: Self.password, secretKey: secretKey)
        #expect(try file.items.map { try unlocked.open($0) } == Self.sampleItems)
    }

    @Test func unlockWithStoredUnlockKey() throws {
        let unlockKey = try KeyDerivation.unlockKey(
            password: Self.password, secretKey: secretKey, parameters: vault.header.kdf, vaultID: vault.vaultID)
        let unlocked = try UnlockedVault.unlock(header: vault.header, unlockKey: unlockKey)
        #expect(try unlocked.open(vault.seal(Self.sampleItems[1])) == Self.sampleItems[1])
    }

    @Test func defaultIterationsWork() throws {
        let created = try UnlockedVault.create(password: Self.password, secretKey: secretKey)
        #expect(created.header.kdf.iterations == KDFParameters.defaultIterations)
        _ = try UnlockedVault.unlock(header: created.header, password: Self.password, secretKey: secretKey)
    }

    // MARK: - Wrong secrets

    @Test func wrongPasswordFails() {
        #expect(throws: FreedomCoreError.wrongPasswordOrSecretKey) {
            try UnlockedVault.unlock(header: vault.header, password: Self.password + "x", secretKey: secretKey)
        }
    }

    @Test func wrongSecretKeyFails() throws {
        let otherKey = try SecretKey.generate()
        #expect(throws: FreedomCoreError.wrongPasswordOrSecretKey) {
            try UnlockedVault.unlock(header: vault.header, password: Self.password, secretKey: otherKey)
        }
    }

    @Test func itemsFromAnotherVaultDoNotOpen() throws {
        let other = try UnlockedVault.create(password: Self.password, secretKey: secretKey, iterations: Self.iterations)
        let sealed = try other.seal(Self.sampleItems[0])
        #expect(throws: FreedomCoreError.corruptedItem) { try vault.open(sealed) }
    }

    // MARK: - Tampering

    @Test func flippedCiphertextBitIsDetected() throws {
        let sealed = try vault.seal(Self.sampleItems[0])
        for position in [0, 12, sealed.ciphertext.count / 2, sealed.ciphertext.count - 1] {
            var tampered = sealed
            tampered.ciphertext[position] ^= 0x01
            #expect(throws: FreedomCoreError.corruptedItem) { try vault.open(tampered) }
        }
    }

    @Test func truncatedCiphertextIsDetected() throws {
        var tampered = try vault.seal(Self.sampleItems[0])
        tampered.ciphertext = tampered.ciphertext.dropLast()
        #expect(throws: FreedomCoreError.corruptedItem) { try vault.open(tampered) }
        tampered.ciphertext = Data()
        #expect(throws: FreedomCoreError.corruptedItem) { try vault.open(tampered) }
    }

    @Test func swappedRecordsAreDetected() throws {
        let first = try vault.seal(Self.sampleItems[0])
        let second = try vault.seal(Self.sampleItems[1])
        var swapped = first
        swapped.ciphertext = second.ciphertext
        #expect(throws: FreedomCoreError.corruptedItem) { try vault.open(swapped) }
    }

    @Test func tamperedWrappedKeyIsDetected() {
        var header = vault.header
        header.wrappedVaultKey[20] ^= 0x80
        #expect(throws: FreedomCoreError.wrongPasswordOrSecretKey) {
            try UnlockedVault.unlock(header: header, password: Self.password, secretKey: secretKey)
        }
    }

    @Test func tamperedHeaderFieldsAreDetected() throws {
        var otherID = vault.header
        otherID.vaultID = UUID()
        var otherSalt = vault.header
        otherSalt.kdf.salt[0] ^= 0x01
        var otherIterations = vault.header
        otherIterations.kdf.iterations += 1
        for header in [otherID, otherSalt, otherIterations] {
            #expect(throws: FreedomCoreError.wrongPasswordOrSecretKey) {
                try UnlockedVault.unlock(header: header, password: Self.password, secretKey: secretKey)
            }
        }
    }

    // MARK: - Re-keying

    @Test func changingPasswordKeepsItems() throws {
        let sealed = try Self.sampleItems.map { try vault.seal($0) }
        let newPassword = "outra senha bem comprida"
        let rekeyed = try vault.rewrapped(password: newPassword, secretKey: secretKey, iterations: Self.iterations)

        #expect(rekeyed.vaultID == vault.vaultID)
        #expect(rekeyed.header.createdAt == vault.header.createdAt)
        #expect(rekeyed.header.kdf.salt != vault.header.kdf.salt)
        #expect(throws: FreedomCoreError.wrongPasswordOrSecretKey) {
            try UnlockedVault.unlock(header: rekeyed.header, password: Self.password, secretKey: secretKey)
        }
        let reopened = try UnlockedVault.unlock(header: rekeyed.header, password: newPassword, secretKey: secretKey)
        // The same ciphertexts open: nothing was re-encrypted.
        #expect(try sealed.map { try reopened.open($0) } == Self.sampleItems)
    }

    @Test func changingSecretKeyKeepsItems() throws {
        let sealed = try vault.seal(Self.sampleItems[2])
        let newKey = try SecretKey.generate()
        let rekeyed = try vault.rewrapped(password: Self.password, secretKey: newKey, iterations: Self.iterations)
        #expect(throws: FreedomCoreError.wrongPasswordOrSecretKey) {
            try UnlockedVault.unlock(header: rekeyed.header, password: Self.password, secretKey: secretKey)
        }
        let reopened = try UnlockedVault.unlock(header: rekeyed.header, password: Self.password, secretKey: newKey)
        #expect(try reopened.open(sealed) == Self.sampleItems[2])
    }

    // MARK: - File format

    @Test func fileContainsNoSecretsInClear() throws {
        let items = try Self.sampleItems.map { try vault.seal($0) }
        let data = try VaultFile(header: vault.header, items: items).encoded()
        let text = String(decoding: data, as: UTF8.self)

        var secrets = [Self.password, secretKey.formatted, secretKey.formatted.replacingOccurrences(of: "-", with: "")]
        for item in Self.sampleItems {
            secrets.append(item.title)
            switch item.content {
            case .login(let login): secrets += [login.username, login.password, login.notes] + login.urls
            case .secureNote(let note): secrets.append(note.text)
            case .card(let card): secrets += [card.cardholderName, card.number, card.securityCode, card.pin]
            case .vaultGroup(let group): secrets.append(group.name)
            case .mediaAlbum(let album): secrets.append(album.notes)
            case .browser(let state): secrets += (state.tabs + state.favorites).flatMap { [$0.url, $0.title] }
            case .document(let document): secrets += [document.number, document.holderName]
            case .menuLock: break // `MenuLockTests` looks for its password
            }
        }
        for secret in secrets where !secret.isEmpty {
            // A card code of 3 digits shows up in random base64 by chance: look for it as the field it would be, also
            // inside the sealed bytes.
            let quoted = "\"\(secret)\""
            #expect(!text.contains(secret.count < 6 ? quoted : secret), "found \(secret) in clear")
            #expect(!text.contains(Data((secret.count < 6 ? quoted : secret).utf8).base64EncodedString()), "found \(secret) as base64")
            #expect(items.allSatisfy { $0.ciphertext.range(of: Data(quoted.utf8)) == nil }, "found \(secret) in the sealed bytes")
        }
        #expect(data.range(of: secretKey.bytes) == nil)
        #expect(!text.contains(secretKey.bytes.base64EncodedString()))
    }

    @Test func clearMetadataIsOnlyIDVersionAndDate() throws {
        let data = try VaultFile(header: vault.header, items: [vault.seal(Self.sampleItems[0])]).encoded()
        let json = try #require(JSONSerialization.jsonObject(with: data) as? [String: Any])
        let item = try #require((json["items"] as? [[String: Any]])?.first)
        #expect(Set(item.keys) == ["id", "version", "modifiedAt", "ciphertext"])
        #expect(Set(json.keys) == ["format", "header", "items"])
    }

    @Test func foreignFilesAreRejected() throws {
        #expect(throws: FreedomCoreError.unsupportedFormat) { try VaultFile.decode(from: Data("{}".utf8)) }
        #expect(throws: FreedomCoreError.unsupportedFormat) { try VaultFile.decode(from: Data("not json".utf8)) }

        var file = VaultFile(header: vault.header)
        file.format = "something.else"
        let foreign = try file.encoded()
        #expect(throws: FreedomCoreError.unsupportedFormat) { try VaultFile.decode(from: foreign) }
    }

    @Test func futureFormatVersionIsRejected() throws {
        var file = VaultFile(header: vault.header)
        file.header.formatVersion = 2
        let data = try file.encoded()
        #expect(throws: FreedomCoreError.unsupportedFormatVersion(2)) { try VaultFile.decode(from: data) }
    }

    @Test func decodedItemMustMatchRecordID() throws {
        // A record whose encrypted payload claims another ID is refused even if it authenticates.
        var item = Self.sampleItems[0]
        let realID = item.id
        item.id = UUID()
        var sealed = try vault.seal(item)
        sealed.id = realID
        #expect(throws: FreedomCoreError.corruptedItem) { try vault.open(sealed) }
    }
}

@Suite("Header authentication")
struct HeaderAuthenticationTests {
    @Test func onlyTheVaultKeyCanSignAHeader() throws {
        let secretKey = try SecretKey.generate()
        let vault = try UnlockedVault.create(password: "senha de teste longa", secretKey: secretKey, iterations: Fixture.iterations)
        let rewrapped = try vault.rewrapped(password: "outra senha de teste", secretKey: secretKey, iterations: Fixture.iterations)

        // A password change on another device: same vault key, so its MAC checks out here.
        let mac = try rewrapped.headerMAC(for: rewrapped.header)
        #expect(vault.isAuthentic(rewrapped.header, mac: mac))

        // Someone without the vault key builds a header for the same vault ID: rejected.
        let intruder = try UnlockedVault.create(password: "senha do invasor", secretKey: try .generate(),
                                                iterations: Fixture.iterations, vaultID: vault.vaultID)
        let forged = try intruder.headerMAC(for: intruder.header)
        #expect(!vault.isAuthentic(intruder.header, mac: forged))

        // Tampering with any field breaks the MAC.
        var tampered = rewrapped.header
        tampered.kdf.iterations = 1
        #expect(!vault.isAuthentic(tampered, mac: mac))
        #expect(!vault.isAuthentic(rewrapped.header, mac: Data(mac.reversed())))
    }
}
