import DelosCore
import Foundation

/// Internet play as a route of ``PSSession`` (PsInternetRoute of DELOS for Android): the PSN session, the holes and the
/// registration are made when it opens; ctrl, the data hole and the switch follow the session's steps. Each step gives the
/// loader its stage name (a funny line of its own), and a failure names the step it stopped at (``failure(_:)``).
/// ``close()`` works at any time, also while ``open()`` runs.
final class PSInternetRoute: @unchecked Sendable {
    private static let logLines = 20

    private let store: PSNTokenStore
    private let consoleID: String
    private let names: [String]
    private let stage: @Sendable (PSRemoteStep) -> Void
    private let lock = NSLock()
    private var session: PSRemoteSession?
    private var closed = false
    /// The step running now, for the failure screen.
    private var step: PSRemoteStep?
    private var logged = 0

    init(store: PSNTokenStore, consoleID: String, names: [String], stage: @escaping @Sendable (PSRemoteStep) -> Void) {
        self.store = store
        self.consoleID = consoleID
        self.names = names
        self.stage = stage
    }

    private func opened() throws -> PSRemoteSession {
        guard let s = lock.withLock({ session }) else { throw PSRemoteError.failed("internet play: not open") }
        return s
    }

    var address: PSEndpoint { lock.withLock { session?.consoleAddress } ?? PSEndpoint(address: "0.0.0.0", port: 0) }
    var registered: PSRegisteredConsole? { lock.withLock { session?.registered } }

    private func progress(_ s: PSRemoteStep) {
        lock.withLock { step = s }
        DiagLog.i("PsRemote", "internet step: \(s.rawValue)")
        stage(s)
    }

    /// Prepares and opens the PSN session (blocking, up to about a minute and a half).
    func open() throws {
        let s = try PSRemotePlay.prepare(store: store, consoleID: consoleID, names: names, progress: progress) { lock.withLock { closed } }
        let closedMeanwhile = lock.withLock { () -> Bool in
            session = s
            return closed
        }
        // close() may have come between: it saw no session, so this one closes here
        if closedMeanwhile { s.close(); throw PSRemoteError.failed("internet play: closed") }
        do { try s.open(progress: progress) } catch PSRemoteError.remote(.consoleSilent, let message) {
            // The console did not join: a stale match (another console of that name, another account) is looked up again next time
            store.forgetConsoleDUID(consoleID)
            throw PSRemoteError.remote(.consoleSilent, message)
        }
    }

    /// The ctrl session's transport over RUDP.
    func controlTransport() throws -> any PSControlTransport {
        progress(.ctrl)
        return try opened().controlTransport()
    }

    func onCtrlMessage(type: UInt16, payload: [UInt8]) {
        let log = lock.withLock { defer { logged += 1 }; return logged < Self.logLines }
        if log { DiagLog.i("PsRemote", String(format: "internet ctrl message 0x%04x, %d bytes", type, payload.count)) }
        if type == PSControlSession.login { DiagLog.i("PsRemote", "internet login result \(payload.first.map(String.init) ?? "none")") }
        (try? opened())?.onCtrlMessage(type)
    }

    func openData() throws -> PSDatagramSocket {
        progress(.dataHole)
        return try opened().openData()
    }

    func beforeStream() throws {
        progress(.switch)
        try opened().switchToStream()
    }

    /// The step and the reason a failure stopped internet play at; nil before the first step.
    func failure(_ error: any Error) -> (step: PSRemoteStep, reason: PSRemoteFailure)? {
        lock.withLock { step }.map { ($0, PSRemoteFailure.of(error)) }
    }

    func close() {
        let s = lock.withLock { () -> PSRemoteSession? in
            closed = true
            return session
        }
        s?.close()
    }
}
