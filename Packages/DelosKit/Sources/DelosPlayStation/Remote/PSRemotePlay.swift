import DelosCore
import Foundation

/// Internet play (docs/research/ps-remote-play-internet.md of DELOS for Android; PsRemotePlay): opt-in, on while switched on
/// with a PSN sign-in kept (``PSNTokenStore``, which keeps the sign-in while it is off); the session for a paired PS5 that is not on this network, and the clean-ups
/// of the sign-in.
public enum PSRemotePlay {
    /// Whether internet play can be tried for a console of [target] now: a PS5 (a PS4 keeps the LAN path), and internet play on.
    public static func available(target: PSTarget, store: PSNTokenStore = .shared) -> Bool { target.isPS5 && store.isOn }

    /// The session with the paired console [consoleID], named [names] (DELOS name, console nickname) for finding it among
    /// the account's consoles: signed in, a session left behind left first, the console's PSN id known. Not opened yet
    /// (``PSRemoteSession/open(progress:)``); [cancelled] ends it between its steps. Blocking.
    static func prepare(store: PSNTokenStore, consoleID: String, names: [String], progress: (PSRemoteStep) -> Void,
                        cancelled: () -> Bool) throws -> PSRemoteSession {
        progress(.signIn)
        PSRemoteSession.awaitClosing()
        guard try store.validTokens() != nil else { throw PSRemoteError.signInNeeded("no PSN sign-in for internet play") }
        // Every call takes a fresh token: leaving the session after a long stream must not use one that expired meanwhile
        let api = PSNApi(token: {
            guard let t = try store.validTokens() else { throw PSRemoteError.signInNeeded("PSN sign-in gone") }
            return t.access
        })
        leaveLeftover(store, leave: api.leave)
        if cancelled() { throw PSRemoteError.failed("internet play: closed") }
        progress(.find)
        let duid: String
        if let known = store.consoleDUID(consoleID) { duid = known } else {
            let consoles = try api.consoles()
            guard let found = PSRemoteSession.match(consoles, names: names) else {
                throw PSRemoteError.remote(.noConsole, "PSN: no console with Remote Play on matches (\(consoles.count) listed)")
            }
            store.setConsoleDUID(consoleID, found.duid)
            duid = found.duid
        }
        if cancelled() { throw PSRemoteError.failed("internet play: closed") }
        DiagLog.i("PsRemote", "opening an internet session")
        return PSRemoteSession(api: api, consoleDUID: duid, record: store)
    }

    /// Leaves the PSN session [record] still holds (a crash, a kill by the system, or a leave that failed): PSN may refuse a
    /// new one while it exists. Forgotten once PSN answers the leave, also when the session no longer exists there; kept
    /// when PSN cannot be reached, for the next start.
    static func leaveLeftover(_ record: any PSNSessionRecord, leave: (String) throws -> Void) {
        guard let id = record.pendingSession else { return }
        if self.leave(record: record, id: id, what: "a session left behind", leave: leave) {
            DiagLog.i("PsRemote", "left a session an earlier start left behind")
        }
    }

    /// Leaves the PSN session [id] ([what] names it in the log); true when PSN confirmed it. An answer from PSN, a refusal too
    /// (HTTP 404: the console or PSN ended the session already), forgets it in [record]; without an answer it stays there,
    /// and the next start leaves it (``leaveLeftover(_:leave:)``).
    @discardableResult
    static func leave(record: (any PSNSessionRecord)?, id: String, what: String, leave: (String) throws -> Void) -> Bool {
        let left: Bool
        do {
            try leave(id)
            left = true
        } catch let e as PSRemoteError {
            guard let status = e.httpStatus else { DiagLog.i("PsRemote", "\(what) could not be left: \(e)"); return false }
            DiagLog.i("PsRemote", "\(what) is gone already (HTTP \(status))")
            left = false
        } catch {
            DiagLog.i("PsRemote", "\(what) could not be left: \(type(of: error))")
            return false
        }
        if let record, record.pendingSession == id { record.pendingSession = nil }
        return left
    }
}
