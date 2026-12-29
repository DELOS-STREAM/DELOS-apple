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
    /// The cloud's server that account chose, by the service's name for it; nil: the service's default.
    var server: String? { get set }
    /// A random id of this installation, sent on the message channel (8.1).
    var installID: String { get }
}

/// ``XboxStore`` over ``XboxRecords`` and the Keychain, whose item stays on this device: neither is in a backup or synchronized. A
/// record that cannot be read counts as signed out, never as plain text.
final class XboxTokenStore: XboxStore, @unchecked Sendable {
    /// The Keychain service of everything that goes with the account.
    static let keychain = "io.github.meitoncz.delos.xbox"
    private static let item = "tokens"
    private static let kept = "signed_in"

    private let records: XboxRecords
    private let secret: any SecretStorage
    private let log: XboxLog
    private let lock = NSLock()

    init(records: XboxRecords, secret: any SecretStorage = KeychainStorage(service: XboxTokenStore.keychain), log: XboxLog) {
        (self.records, self.secret, self.log) = (records, secret, log)
    }

    /// Whether a sign-in is kept; does not open it.
    var signedIn: Bool { records[Self.kept] == .flag(true) }

    var refreshToken: String? {
        get {
            lock.withLock {
                guard records.readable else { return nil }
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
                    records[Self.kept] = true
                } catch {
                    log.line("the sign-in cannot be kept in the Keychain")
                    forget()
                }
            }
        }
    }

    private func forget() {
        try? secret.delete(account: Self.item)
        records[Self.kept] = nil
        records["account"] = nil
    }

    var account: String? {
        get { records["account"]?.string }
        set { records["account"] = newValue.map(Json.text) }
    }

    var server: String? {
        get { XboxPrefs.server(XboxPrefs.prefs(), account) }
        set { XboxPrefs.setServer(XboxPrefs.prefs(), account, newValue) }
    }

    var pendingSession: String? {
        get { records["pending_session"]?.string }
        set { records["pending_session"] = newValue.map(Json.text) }
    }

    var installID: String {
        lock.withLock {
            if let id = records["install_id"]?.string { return id }
            let id = UUID().uuidString.lowercased()
            records["install_id"] = .text(id)
            return id
        }
    }
}
#endif
