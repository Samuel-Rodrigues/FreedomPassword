#if DEBUG
import Foundation
import FreedomCore

/// Debug only: `-debugDemoVault YES` opens a throwaway vault with sample items (for screenshots). It lives in a
/// temporary folder, keeps its Secret Key in memory (no Keychain) and never syncs. Release builds do not have it.
enum DemoVault {
    static var isOn: Bool { UserDefaults.standard.bool(forKey: "debugDemoVault") }

    static func makeSession() -> VaultSession {
        let directory = FileManager.default.temporaryDirectory
            .appending(path: "FreedomPasswordDemo-\(UUID().uuidString)", directoryHint: .isDirectory)
        return VaultSession(storage: VaultStorage(location: VaultLocation(directory: directory)),
                            secretKeys: MemorySecretKeyStore(), iterations: 1_000)
    }

    /// Creates the vault with a random password nobody needs to know and fills it in.
    static func fill(_ session: VaultSession) async throws {
        _ = try await session.createVault(password: try PasswordGenerator.random(length: 32))
        session.finishSetup()
        let now = Date.now
        let items: [(VaultItem, TimeInterval)] = [
            (VaultItem(content: .login(LoginItem(
                title: "Banco Exemplo", username: "ana@example.com", password: "Vj9PN$nf#zo&h+8Y9Aeb",
                urls: ["https://banco.example.com"], notes: "Conta corrente",
                oneTimePassword: "JBSWY3DPEHPK3PXP")), isFavorite: true), -3_600),
            (VaultItem(content: .login(LoginItem(
                title: "E-mail", username: "ana@example.com", password: "rosa-aninhado-compadre-cochichar-gema-tatu",
                urls: ["https://mail.example.com"]))), -86_400),
            (VaultItem(content: .login(LoginItem(
                title: "Loja Online", username: "ana", password: "123456", urls: ["https://loja.example.com"]))), -172_800),
            (VaultItem(content: .login(LoginItem(
                title: "Streaming", username: "ana@example.com", password: "123456", urls: ["https://tv.example.com"]))), -259_200),
            (VaultItem(content: .secureNote(SecureNote(
                title: "Wi-Fi de casa", text: "Rede: CasaDaAna\nSenha: abacaxi-azul-42"))), -400_000),
            (VaultItem(content: .secureNote(SecureNote(
                title: "Documentos", text: "CPF: 000.000.000-00\nPassaporte: XX000000")), requiresConfirmation: true), -450_000),
            (VaultItem(content: .card(CardItem(
                title: "Cartão de crédito", cardholderName: "ANA EXEMPLO", number: "4111111111111111",
                expirationMonth: 7, expirationYear: 2031, securityCode: "987"))), -500_000),
        ]
        for (item, offset) in items {
            let date = now.addingTimeInterval(offset)
            try session.save(VaultItem(content: item.content, createdAt: date, isFavorite: item.isFavorite,
                                       requiresConfirmation: item.requiresConfirmation), now: date)
        }
    }
}

/// Keychain stand-in for the demo vault.
final class MemorySecretKeyStore: SecretKeyStoring, @unchecked Sendable {
    private let lock = NSLock()
    private var keys: [UUID: SecretKey] = [:]

    func contains(vaultID: UUID) -> Bool { lock.withLock { keys[vaultID] != nil } }
    func load(vaultID: UUID) throws -> SecretKey? { lock.withLock { keys[vaultID] } }
    func save(_ key: SecretKey, vaultID: UUID) throws { lock.withLock { keys[vaultID] = key } }
    func delete(vaultID: UUID) throws { lock.withLock { keys[vaultID] = nil } }
}
#endif
