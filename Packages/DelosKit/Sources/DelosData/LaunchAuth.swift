import CryptoKit
import DelosHost
import Foundation

/// Tells a launch link DELOS made itself (a Top Shelf game) from one another app or a web page supplied
/// (`LaunchAuth` of DELOS for Android, LaunchAuth.java:22-127). `art://` links reach the app from anywhere and the app
/// cannot see who opened one, so DELOS signs its own: an HMAC-SHA256 over the PC and game the link names, keyed with a
/// secret that never leaves this device (a Keychain item, this device only, where Android keeps a no-backup file). A link
/// without a valid signature is outside input and has to pass the security prompt first.
@MainActor
public final class LaunchAuth {
    /// The link's query item with the signature (`EXTRA_TOKEN`).
    public nonisolated static let tokenName = "DelosLaunchToken"
    public nonisolated static let keychainService = "io.github.meitoncz.delos.launch-auth"
    nonisolated static let account = "launch-auth.key"
    nonisolated static let keyBytes = 32

    public static let shared = LaunchAuth()

    private let storage: any SecretStorage
    private var cachedKey: Data?

    public init(storage: any SecretStorage = KeychainStorage(service: LaunchAuth.keychainService)) {
        self.storage = storage
    }

    /// The signature of the link's [fields]: host uuid, host name, app uuid, app id and app name, in this order
    /// (`token(byte[], Intent)`, LaunchAuth.java:55-62).
    public func sign(_ fields: [String?]) -> String {
        Self.token(key: key(), fields: fields)
    }

    /// True when [token] is the signature DELOS gave to exactly these [fields] (compared in constant time, as
    /// `MessageDigest.isEqual` does).
    public func isTrusted(token: String?, fields: [String?]) -> Bool {
        guard let token else { return false }
        let expected = Array(sign(fields).utf8), given = Array(token.utf8)
        guard expected.count == given.count else { return false }
        return zip(expected, given).reduce(UInt8(0)) { $0 | ($1.0 ^ $1.1) } == 0
    }

    /// Each field is written with its length (in UTF-16 units, as Java's `String.length()`), a missing one as `-`, so no
    /// two different field lists share one message; the digest in lowercase hex (LaunchAuth.java:64-86).
    nonisolated static func token(key: Data, fields: [String?]) -> String {
        var message = ""
        for field in fields {
            if let field {
                message += "\(field.utf16.count):\(field);"
            } else {
                message += "-;"
            }
        }
        let digest = HMAC<SHA256>.authenticationCode(for: Data(message.utf8), using: SymmetricKey(data: key))
        return digest.map { String(format: "%02x", $0) }.joined()
    }

    /// The stored secret, or a new one when there is none or it is unreadable (links signed with a lost secret then simply
    /// ask first). A secret that cannot be stored still works for as long as the app runs (`loadOrCreateKey`).
    private func key() -> Data {
        if let cachedKey { return cachedKey }
        let key: Data
        if let stored = try? storage.read(account: Self.account), stored.count == Self.keyBytes {
            key = stored
        } else {
            key = Data(SymmetricKey(size: .bits256).withUnsafeBytes { Array($0) })
            try? storage.write(key, account: Self.account)
        }
        cachedKey = key
        return key
    }
}
