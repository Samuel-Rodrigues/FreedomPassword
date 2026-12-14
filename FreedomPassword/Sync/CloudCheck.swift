import CloudKit
import Foundation

/// `Freedom Password --cloud-check`: prints whether the iCloud account and the container respond, then exits
/// (0 = ok). No window, no vault, no Keychain.
nonisolated enum CloudCheck {
    static func check() async -> (ok: Bool, message: String) {
        let container = CKContainer(identifier: CloudRecords.containerIdentifier)
        do {
            let status = try await container.accountStatus()
            guard status == .available else { return (false, "Conta do iCloud indisponível (status \(status.rawValue))") }
            let zones = try await container.privateCloudDatabase.allRecordZones()
            let vaults = zones.filter { $0.zoneID.zoneName.contains(CloudRecords.zonePrefix) }
            return (true, "CloudKit ok (\(CloudEnvironment.current.rawValue)): container responde, \(vaults.count) zona(s) de cofre")
        } catch {
            return (false, "CloudKit falhou: \(error.localizedDescription)")
        }
    }

    static func runFromCommandLine() -> Never {
        let semaphore = DispatchSemaphore(value: 0)
        nonisolated(unsafe) var result = (ok: false, message: "")
        Task.detached {
            result = await check()
            semaphore.signal()
        }
        semaphore.wait()
        print(result.message)
        exit(result.ok ? 0 : 1)
    }
}
