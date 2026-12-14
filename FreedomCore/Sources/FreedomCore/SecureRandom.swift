import Foundation
import Security

enum SecureRandom {
    /// Cryptographically secure random bytes from the system CSPRNG.
    static func bytes(_ count: Int) throws -> Data {
        var data = Data(count: count)
        let status = data.withUnsafeMutableBytes { buffer -> OSStatus in
            guard let base = buffer.baseAddress else { return errSecParam }
            return SecRandomCopyBytes(kSecRandomDefault, count, base)
        }
        guard status == errSecSuccess else { throw FreedomCoreError.randomGenerationFailed }
        return data
    }
}

extension Data {
    /// Best-effort wipe of sensitive bytes held in this buffer.
    mutating func wipe() {
        resetBytes(in: startIndex..<endIndex)
    }
}

extension UUID {
    var bytes: Data {
        withUnsafeBytes(of: uuid) { Data($0) }
    }
}
