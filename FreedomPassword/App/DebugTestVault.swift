#if DEBUG
import AppKit
import FreedomCore

/// Debug only: `--debug-test-vault <folder>` creates (or reopens) a throwaway vault with two logins in `<folder>`, its
/// Secret Key in the Keychain like the real app does, prints the vault ID and quits. For trying the AutoFill extension
/// without the real vault. `--debug-remove-test-vault <folder>` deletes its Keychain item and the folder.
enum DebugTestVault {
    static let password = "teste-autofill-cavalo-azul-9"

    static func runFromCommandLine() {
        let arguments = CommandLine.arguments
        guard let index = arguments.firstIndex(where: { $0 == "--debug-test-vault" || $0 == "--debug-remove-test-vault" }),
              index + 1 < arguments.count else {
            print("uso: --debug-test-vault <pasta>")
            exit(2)
        }
        let directory = URL(filePath: arguments[index + 1], directoryHint: .isDirectory)
        Task { @MainActor in
            do {
                let session = VaultSession(storage: VaultStorage(location: VaultLocation(directory: directory)))
                await session.load()
                if arguments.contains("--debug-remove-test-vault") {
                    if let id = session.vaultID { try KeychainSecretKeyStore().delete(vaultID: id) }
                    try FileManager.default.removeItem(at: directory)
                    print("removido")
                    exit(0)
                }
                if session.phase == .needsSetup {
                    _ = try await session.createVault(password: password)
                }
                if !session.isUnlocked { try await session.unlock(password: password) }
                guard session.items.isEmpty else {
                    print("vault \(session.vaultID?.uuidString ?? "?") (já tinha itens)")
                    exit(0)
                }
                try session.save(VaultItem(content: .login(LoginItem(
                    title: "GitHub (teste)", username: "ana.teste", password: "Senha-De-Teste-123", urls: ["github.com"]))))
                try session.save(VaultItem(content: .login(LoginItem(
                    title: "Exemplo", username: "ana@exemplo.com", password: "Outra-Senha-456", urls: ["exemplo.com"]))))
                print("vault \(session.vaultID?.uuidString ?? "?")")
                exit(0)
            } catch {
                print("erro: \(error.localizedDescription)")
                exit(1)
            }
        }
        NSApplication.shared.setActivationPolicy(.prohibited)
        NSApplication.shared.run()
    }
}
#endif
