import Foundation
import Testing
@testable import FreedomCore

@Suite("Secret Key")
struct SecretKeyTests {
    @Test func formattedRoundTrip() throws {
        for _ in 0..<200 {
            let key = try SecretKey.generate()
            #expect(try SecretKey(string: key.formatted) == key)
        }
    }

    @Test func formatShape() throws {
        let formatted = try SecretKey.generate().formatted
        let groups = formatted.split(separator: "-")
        #expect(groups.count == 5)
        #expect(groups[0] == "F1")
        #expect(groups.dropFirst().allSatisfy { $0.count == 7 })
        let alphabet = Set(SecretKey.alphabet)
        #expect(groups.dropFirst().joined().allSatisfy { alphabet.contains($0) })
    }

    @Test func knownEncoding() throws {
        let zero = try SecretKey(bytes: Data(count: 16))
        #expect(zero.formatted.hasPrefix("F1-0000000-0000000-0000000-00000"))
        let ones = try SecretKey(bytes: Data(repeating: 0xFF, count: 16))
        // 128 one bits = 25 × "Z" + "W" (3 bits 111 padded with 00 → 11100 = 28).
        #expect(ones.formatted.hasPrefix("F1-ZZZZZZZ-ZZZZZZZ-ZZZZZZZ-ZZZZW"))
    }

    @Test func parsingIsForgiving() throws {
        let key = try SecretKey.generate()
        let messy = " " + key.formatted.lowercased().replacingOccurrences(of: "-", with: " ") + "\n"
        #expect(try SecretKey(string: messy) == key)
        let compact = key.formatted.replacingOccurrences(of: "-", with: "")
        #expect(try SecretKey(string: compact) == key)
    }

    @Test func ambiguousLettersAreRead() throws {
        let zero = try SecretKey(bytes: Data(count: 16))
        let withLetterO = zero.formatted.replacingOccurrences(of: "0", with: "O")
        #expect(try SecretKey(string: withLetterO) == zero)
    }

    /// Fixed keys: a 10-bit checksum lets about 1 in 1024 random typos through, so a random key made this flaky.
    @Test(arguments: [0x00, 0x5A, 0xFF])
    func typoIsCaught(fill: UInt8) throws {
        let key = try SecretKey(bytes: Data(repeating: fill, count: 16))
        for position in [3, 5, 12, 20, 28] {
            var characters = Array(key.formatted)
            guard characters[position] != "-" else { continue }
            characters[position] = SecretKey.alphabet.first { $0 != characters[position] }!
            #expect(throws: FreedomCoreError.invalidSecretKey) { try SecretKey(string: String(characters)) }
        }
    }

    @Test(arguments: ["", "F1", "F2-0000000-0000000-0000000-0000000", "F1-0000000-0000000-0000000-000000",
                      "F1-0000000-0000000-0000000-00000000", "F1-0000000-0000000-0000000-0000U00"])
    func invalidStringsAreRejected(text: String) {
        #expect(throws: FreedomCoreError.invalidSecretKey) { try SecretKey(string: text) }
    }

    @Test func nonZeroPaddingIsRejected() throws {
        let zero = try SecretKey(bytes: Data(count: 16))
        var characters = Array(zero.formatted.replacingOccurrences(of: "-", with: ""))
        characters[2 + 25] = "1"   // last key character carries 3 data bits + 2 padding bits
        #expect(throws: FreedomCoreError.invalidSecretKey) { try SecretKey(string: String(characters)) }
    }

    @Test func wrongByteCountIsRejected() {
        #expect(throws: FreedomCoreError.invalidSecretKey) { try SecretKey(bytes: Data(count: 15)) }
        #expect(throws: FreedomCoreError.invalidSecretKey) { try SecretKey(bytes: Data(count: 17)) }
    }

    @Test func descriptionDoesNotLeakTheKey() throws {
        let key = try SecretKey.generate()
        let printed = "\(key)"
        #expect(!printed.contains(key.formatted))
        #expect(!String(describing: [key]).contains(key.formatted.dropFirst(3).prefix(7)))
    }

    @Test func generatedKeysDiffer() throws {
        let keys = try (0..<100).map { _ in try SecretKey.generate().bytes }
        #expect(Set(keys).count == 100)
    }
}

@Suite("Secret Key transfer")
struct SecretKeyTransferTests {
    @Test func payloadRoundTrip() throws {
        let transfer = SecretKeyTransfer(vaultID: UUID(), secretKey: try .generate())
        #expect(transfer.payload.hasPrefix("freedompassword://secret-key?v=1&vault="))
        #expect(try SecretKeyTransfer(payload: transfer.payload) == transfer)
    }

    @Test(arguments: ["", "https://example.com", "freedompassword://secret-key?v=2&vault=X&key=Y",
                      "freedompassword://secret-key?v=1&vault=00000000-0000-0000-0000-000000000000&key=F1-0"])
    func invalidPayloadsAreRejected(payload: String) {
        #expect(throws: FreedomCoreError.invalidSecretKey) { try SecretKeyTransfer(payload: payload) }
    }
}
