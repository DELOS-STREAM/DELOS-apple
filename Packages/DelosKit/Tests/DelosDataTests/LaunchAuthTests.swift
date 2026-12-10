import DelosHost
import Foundation
import Testing
@testable import DelosData

/// A secret store in memory that keeps what is written (so a second ``LaunchAuth`` reads the first one's secret).
private final class MemorySecrets: SecretStorage, @unchecked Sendable {
    private let lock = NSLock()
    private var items: [String: Data] = [:]
    var writes = 0

    func read(account: String) throws -> Data? { lock.withLock { items[account] } }
    func write(_ data: Data, account: String) throws { lock.withLock { items[account] = data; writes += 1 } }
    func delete(account: String) throws { _ = lock.withLock { items.removeValue(forKey: account) } }
}

/// The signatures of DELOS's own launch links (`LaunchAuth` of DELOS for Android, LaunchAuthTest).
@MainActor @Suite struct LaunchAuthTests {
    private let key = Data(1...32)
    private let pc = "6A8F2C1E-3B4D-4E5F-8A9B-0C1D2E3F4A5B"

    @Test func theTokenIsTheHMACOfTheLengthPrefixedFieldsAsAndroidWritesIt() {
        // Reference digests from Python's hmac over "36:<uuid>;4:Desk;-;1:7;5:Hades;"
        #expect(LaunchAuth.token(key: key, fields: [pc, "Desk", nil, "7", "Hades"])
            == "2125a09c896a1c32971b60149fdc17e360af23efed6e9e654db81421693f41b4")
        // Lengths count UTF-16 units as Java's String.length(): the emoji counts twice ("11:Herní PC 🎮;")
        #expect(LaunchAuth.token(key: key, fields: [pc, "Herní PC 🎮", nil, "12", "Pokémon"])
            == "f521ad355e4000fbe7e16ccca2e708360e7bb76c70a923765385461a31374052")
    }

    @Test func aMissingFieldAndAnEmptyOneSignDifferently() {
        #expect(LaunchAuth.token(key: key, fields: [pc, nil]) != LaunchAuth.token(key: key, fields: [pc, ""]))
        // The length prefix keeps "ab" + "c" apart from "a" + "bc"
        #expect(LaunchAuth.token(key: key, fields: ["ab", "c"]) != LaunchAuth.token(key: key, fields: ["a", "bc"]))
    }

    @Test func onlyTheSignatureOfExactlyTheseFieldsIsTrusted() {
        let auth = LaunchAuth(storage: MemorySecrets())
        let fields: [String?] = [pc, "Desk", nil, "7", "Hades"]
        let token = auth.sign(fields)
        #expect(auth.isTrusted(token: token, fields: fields))
        #expect(!auth.isTrusted(token: token, fields: [pc, "Desk", nil, "8", "Hades"]))
        #expect(!auth.isTrusted(token: nil, fields: fields))
        #expect(!auth.isTrusted(token: String(token.dropLast()), fields: fields))
        #expect(!auth.isTrusted(token: token.uppercased(), fields: fields))
    }

    @Test func theSecretIsKeptSoAnotherLaunchStillTrustsTheLink() {
        let secrets = MemorySecrets()
        let fields: [String?] = [pc, "Desk", nil, "7", "Hades"]
        let token = LaunchAuth(storage: secrets).sign(fields)
        #expect(LaunchAuth(storage: secrets).isTrusted(token: token, fields: fields))
        #expect(secrets.writes == 1)
        // Another device (another secret) does not trust it
        #expect(!LaunchAuth(storage: MemorySecrets()).isTrusted(token: token, fields: fields))
    }

    @Test func aSecretOfTheWrongSizeIsReplaced() throws {
        let secrets = MemorySecrets()
        try secrets.write(Data([1, 2, 3]), account: LaunchAuth.account)
        _ = LaunchAuth(storage: secrets).sign([pc])
        #expect(try secrets.read(account: LaunchAuth.account)?.count == LaunchAuth.keyBytes)
    }
}
