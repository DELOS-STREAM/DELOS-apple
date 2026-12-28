#if DELOS_XBOX
import DelosHost
import Foundation

/// What stays on the device between starts (2.5): the refresh token, in the Keychain. The profile has a store of its own (``XboxProfileCache``).
protocol XboxStore: AnyObject, Sendable {
    /// The kept refresh token; nil when signed out.
    var refreshToken: String? { get set }
    /// The sessions the service was not yet told to end (5.6, ``XboxLeftSessions``): ended at the next start.
    var pendingSession: String? { get set }
    /// Stands for the signed-in account where something of DELOS's own is kept per account: a hash, not its id. Nil when signed out or not
    /// known yet.
    var account: String? { get set }
    /// A random id of this installation, sent on the message channel (8.1).
    var installID: String { get }
}

/// ``XboxStore`` over the app's preferences and the Keychain, whose item stays on this device: it is in no backup and is not synchronized. A
/// record that cannot be read counts as signed out, never as plain text.
final class XboxTokenStore: XboxStore, @unchecked Sendable {
    /// The preferences and the Keychain service of everything that goes with the account.
    static let suite = "xbox"
    static let keychain = "io.github.meitoncz.delos.xbox"
    private static let item = "tokens"
    private static let kept = "signed_in"

    private let prefs: UserDefaults
    private let secret: any SecretStorage
    private let log: XboxLog
    private let lock = NSLock()

    init(prefs: UserDefaults, secret: any SecretStorage = KeychainStorage(service: XboxTokenStore.keychain), log: XboxLog) {
        (self.prefs, self.secret, self.log) = (prefs, secret, log)
    }

    /// Whether a sign-in is kept; does not open it.
    var signedIn: Bool { prefs.bool(forKey: Self.kept) }

    var refreshToken: String? {
        get {
            lock.withLock {
                // The Keychain outlives a deleted app: a record of an earlier installation goes
                guard signedIn else { try? secret.delete(account: Self.item); return nil }
                do {
                    let token = try secret.read(account: Self.item).map { String(decoding: $0, as: UTF8.self) }
                    if token == nil { forget() }
                    log.hide(token)
                    return token
                } catch {
                    // The record stays: the Keychain may open again
                    log.line("the kept sign-in cannot be read: signed out")
                    return nil
                }
            }
        }
        set {
            lock.withLock {
                guard let newValue else { forget(); return }
                log.hide(newValue)
                do {
                    try secret.write(Data(newValue.utf8), account: Self.item)
                    prefs.set(true, forKey: Self.kept)
                } catch {
                    log.line("the sign-in cannot be kept in the Keychain")
                    forget()
                }
            }
        }
    }

    private func forget() {
        try? secret.delete(account: Self.item)
        prefs.removeObject(forKey: Self.kept)
        prefs.removeObject(forKey: "account")
    }

    var account: String? {
        get { prefs.string(forKey: "account") }
        set { if newValue != account { prefs.set(newValue, forKey: "account") } }
    }

    var pendingSession: String? {
        get { prefs.string(forKey: "pending_session") }
        set { prefs.set(newValue, forKey: "pending_session") }
    }

    var installID: String {
        lock.withLock {
            if let id = prefs.string(forKey: "install_id") { return id }
            let id = UUID().uuidString.lowercased()
            prefs.set(id, forKey: "install_id")
            return id
        }
    }
}
#endif
