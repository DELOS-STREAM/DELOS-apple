import DelosCore
import Foundation
import Security

/// Where a PSN session id waits until its leave is confirmed: a crash or a failed leave leaves it for the next start (9.12).
protocol PSNSessionRecord: AnyObject, Sendable {
    var pendingSession: String? { get set }
}

/// Keeps the sealed token record (PsnSeal of DELOS for Android): [read] gives back what [write] stored; both throw when the
/// store cannot be used. Tests replace the Keychain.
protocol PSNSecretStore: Sendable {
    func read() throws -> Data?
    func write(_ data: Data) throws
    func delete()
}

/// The Keychain: a generic password of this device only (never synced, readable after the first unlock), as the paired
/// consoles' keys (PSConsoleStore). No user authentication: a stream start must not ask for Face ID.
struct PSNKeychain: PSNSecretStore {
    private static let service = "io.github.meitoncz.delos.psn"
    private var query: [CFString: Any] {
        [kSecClass: kSecClassGenericPassword, kSecAttrService: Self.service, kSecAttrAccount: "tokens", kSecAttrSynchronizable: false]
    }

    func read() throws -> Data? {
        var q = query
        q[kSecReturnData] = true
        q[kSecMatchLimit] = kSecMatchLimitOne
        var item: CFTypeRef?
        let status = SecItemCopyMatching(q as CFDictionary, &item)
        if status == errSecItemNotFound { return nil }
        guard status == errSecSuccess, let data = item as? Data else { throw PSRemoteError.failed("Keychain \(status)") }
        return data
    }

    func write(_ data: Data) throws {
        let status = SecItemUpdate(query as CFDictionary, [kSecValueData: data] as CFDictionary)
        if status == errSecItemNotFound {
            var item = query
            item[kSecValueData] = data
            item[kSecAttrAccessible] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
            let added = SecItemAdd(item as CFDictionary, nil)
            guard added == errSecSuccess else { throw PSRemoteError.failed("Keychain \(added)") }
        } else if status != errSecSuccess { throw PSRemoteError.failed("Keychain \(status)") }
    }

    func delete() { SecItemDelete(query as CFDictionary) }
}

/// What internet play keeps (opt-in; PsnTokenStore of DELOS for Android): the PSN tokens in the Keychain (a Keychain that
/// cannot be used counts as signed out, never plain text), and in the `ps_psn` preferences whether internet play is switched
/// on, which PSN console (duid) each paired console is, and a PSN session not yet left. The sign-in stays while internet
/// play is off (owner, 2026-12-12: sign in once), until the player signs out, PSN refuses it, a console is paired with
/// another PSN account, the last PlayStation is removed or the app is deleted. The Keychain outlives a deleted app, the
/// preferences do not: a Keychain record without
/// the account in the preferences was left by an earlier installation and goes at the first start.
public final class PSNTokenStore: PSNSessionRecord, @unchecked Sendable {
    /// Posted when internet play turns on or off, or its sign-in is kept, refused or signed out.
    public static let changed = Notification.Name("PSNTokenStore.changed")
    public static let shared = PSNTokenStore(defaults: UserDefaults(suiteName: "ps_psn")!, secret: PSNKeychain())

    private static let account = "account"
    private static let enabled = "enabled"
    private static let pending = "pending_session"
    private static let console = "console/"

    private let defaults: UserDefaults
    private let secret: any PSNSecretStore
    private let lock = NSRecursiveLock()
    private var signedInValue: Bool
    private var onValue: Bool
    /// How deep the lock is held, and a change to announce once it is let go.
    private var depth = 0
    private var announce = false
    /// One refresh at a time (a refresh token is used once), without the store's lock: the screens read the store while PSN
    /// answers, which may take its whole time-out.
    private let refreshing = NSLock()
    /// Counts the sign-ins kept and the sign-outs: a refresh begun before one of them does not undo it.
    private var generation = 0

    init(defaults: UserDefaults, secret: any PSNSecretStore) {
        self.defaults = defaults
        self.secret = secret
        var kept = ((try? secret.read()) ?? nil) != nil
        // Every kept sign-in writes its account to the preferences, which a deleted app takes with it
        if kept, defaults.string(forKey: Self.account) == nil {
            DiagLog.i("PsRemote", "a PSN sign-in an earlier installation left in the Keychain: deleted")
            secret.delete()
            kept = false
        }
        signedInValue = kept
        onValue = kept && Self.switchedOn(defaults)
    }

    /// Whether a PSN sign-in is kept on this device, also while internet play is off.
    public var isSignedIn: Bool { lock.withLock { signedInValue } }

    /// Whether internet play is on: switched on, with a sign-in kept.
    public var isOn: Bool { lock.withLock { onValue } }

    // A sign-in kept by a build before the switch was its own counts as on: that build had it on while it was kept
    private static func switchedOn(_ defaults: UserDefaults) -> Bool { defaults.object(forKey: enabled) as? Bool ?? true }

    /// Runs [body] under the lock; a change it made is announced after the outermost hold lets go. Observers on the main
    /// queue read the store, and posting waits for them: posting under the lock from a background switch hangs the app.
    private func locked<T>(_ body: () throws -> T) rethrows -> T {
        lock.lock()
        depth += 1
        defer {
            depth -= 1
            let post = depth == 0 && announce
            if post { announce = false }
            lock.unlock()
            if post { NotificationCenter.default.post(name: Self.changed, object: self) }
        }
        return try body()
    }

    private func setSignedIn(_ value: Bool) {
        locked {
            let on = value && Self.switchedOn(defaults)
            if signedInValue != value || onValue != on { announce = true }
            signedInValue = value
            onValue = on
        }
    }

    private func setEnabled(_ value: Bool) {
        locked {
            defaults.set(value, forKey: Self.enabled)
            setSignedIn(signedInValue)
        }
    }

    /// The kept tokens; nil without a sign-in, or when the record cannot be read (then it is forgotten).
    public var tokens: PSNTokens? {
        get {
            locked {
                do {
                    guard let data = try secret.read() else { return nil }
                    return try JSONDecoder().decode(PSNTokens.self, from: data)
                } catch {
                    DiagLog.w("PsRemote", "the kept PSN sign-in cannot be read: signed out (\(type(of: error)))")
                    forget()
                    return nil
                }
            }
        }
        set {
            locked {
                guard let value = newValue else { forget(); return }
                do { try secret.write(try JSONEncoder().encode(value)) } catch {
                    DiagLog.w("PsRemote", "the PSN sign-in cannot be kept: not kept (\(type(of: error)))")
                    forget()
                    return
                }
                // Another PSN account has other consoles: the matches of the old one go (they would never work again)
                if let old = defaults.string(forKey: Self.account), old != value.account { consoleKeys().forEach(defaults.removeObject) }
                defaults.set(value.account, forKey: Self.account)
                setSignedIn(true)
            }
        }
    }

    /// Forgets the tokens only (PSN refused them); the console matches stay for a sign-in with the same account.
    private func forget() {
        secret.delete()
        setSignedIn(false)
    }

    /// A fresh access token, refreshed first through [refresh] when it is near its end (9.2 step 5); nil without a sign-in.
    /// A refusal by PSN forgets the tokens; any other failure (no network) keeps them for the next try. A sign-in or sign-out
    /// while PSN answers stands: the refresh's answer is dropped.
    func validTokens(refresh: (PSNTokens) throws -> PSNTokens = { try PSNAuth.refresh($0) }) throws -> PSNTokens? {
        try refreshing.withLock {
            let (kept, started) = locked { (tokens, generation) }
            guard let t = kept else { return nil }
            if t.fresh() { return t }
            do {
                let renewed = try refresh(t)
                return locked { () -> PSNTokens? in
                    guard generation == started else { return tokens }
                    tokens = renewed
                    return renewed
                }
            } catch PSRemoteError.signInNeeded(let message) {
                locked { if generation == started { tokens = nil } }
                throw PSRemoteError.signInNeeded(message)
            }
        }
    }

    /// The PSN duid of the paired console [consoleID], once matched.
    func consoleDUID(_ consoleID: String) -> String? { defaults.string(forKey: Self.console + consoleID) }

    func setConsoleDUID(_ consoleID: String, _ duid: String) { defaults.set(duid, forKey: Self.console + consoleID) }

    /// Forgets the match of [consoleID]: the next start looks the console up on PSN again.
    func forgetConsoleDUID(_ consoleID: String) { defaults.removeObject(forKey: Self.console + consoleID) }

    var pendingSession: String? {
        get { defaults.string(forKey: Self.pending) }
        set { if let newValue { defaults.set(newValue, forKey: Self.pending) } else { defaults.removeObject(forKey: Self.pending) } }
    }

    /// Takes Sony's sign-in for the account [accountID]: the tokens of internet play's sign-in (also pairing's, which asks for
    /// them only while it is on) are kept and turn it on; false when there are none or they cannot be kept. A sign-in with
    /// another PSN account whose tokens are not kept (internet play not asked for, or PSN gave none to keep) signs the old
    /// account out (``signOut()``): internet play must never come back on with the sign-in of an account this device no
    /// longer pairs with (PsnTokenStore.signIn of DELOS for Android).
    @discardableResult
    public func signedIn(_ fresh: PSNTokens?, accountID: [UInt8]) -> Bool {
        locked {
            guard let fresh else {
                if let kept = defaults.string(forKey: Self.account).flatMap({ try? PSAccountID.fromUserID($0) }), kept != accountID {
                    DiagLog.i("PsRemote", "a console was paired with another PSN account: the kept sign-in of the old one goes")
                    signOut()
                }
                return false
            }
            generation += 1
            tokens = fresh
            guard tokens != nil else { return false }
            setEnabled(true)
            return true
        }
    }

    /// Turns internet play on with the kept sign-in, refreshed first when near its end (``validTokens(refresh:)``): true when
    /// it is on, false when a new sign-in is needed (none kept, or PSN refused it, which forgets it). Without an answer from
    /// PSN (no network) the kept sign-in is trusted and internet play goes on: the next start refreshes it. Blocking.
    public func turnOn() -> Bool { turnOn(refresh: { try PSNAuth.refresh($0) }) }

    func turnOn(refresh: (PSNTokens) throws -> PSNTokens) -> Bool {
        let kept: PSNTokens?
        do {
            kept = try validTokens(refresh: refresh)
        } catch PSRemoteError.signInNeeded {
            DiagLog.i("PsRemote", "the kept PSN sign-in was refused: a new sign-in is needed")
            kept = nil
        } catch {
            DiagLog.i("PsRemote", "the kept PSN sign-in could not be refreshed now (\(type(of: error))): kept for the next start")
            kept = tokens
        }
        guard kept != nil else { return false }
        setEnabled(true)
        return true
    }

    /// Turns internet play off: the sign-in, the console matches and a session id not left yet stay for turning it on again.
    public func turnOff() { setEnabled(false) }

    /// Signs this device out of PSN (and so turns internet play off): the tokens, the account, every console match and a
    /// session id not left yet.
    public func signOut() {
        locked {
            generation += 1
            secret.delete()
            for key in defaults.dictionaryRepresentation().keys
            where key == Self.account || key == Self.enabled || key == Self.pending || key.hasPrefix(Self.console) {
                defaults.removeObject(forKey: key)
            }
            setSignedIn(false)
        }
    }

    /// The console [consoleID] was removed: its match goes, and the sign-in too when no PlayStation is left ([anyLeft]).
    public func consoleRemoved(_ consoleID: String, anyLeft: Bool) {
        if anyLeft { forgetConsoleDUID(consoleID) } else { signOut() }
    }

    private func consoleKeys() -> [String] { defaults.dictionaryRepresentation().keys.filter { $0.hasPrefix(Self.console) } }
}
