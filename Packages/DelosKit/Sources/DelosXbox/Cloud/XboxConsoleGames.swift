#if DELOS_XBOX && DELOS_XBOX_CLOUD
import Observation

/// Whether a game is on a console. `unknown`: no answer yet, or none to be had; it is never shown as "not installed".
package enum XboxInstalled: Sendable { case yes, no, unknown }

/// What is installed on the account's consoles, by product id, in memory only (XboxConsoleGames.kt). Nothing here waits.
@MainActor
package protocol XboxConsoleGames: AnyObject, Observable {
    /// By console id the product ids of its games. A console without an answer is missing.
    var installed: [String: Set<String>] { get }

    /// The start card or Game info opened: asks for each of `consoles` whose answer is missing or older than a minute.
    func look(_ consoles: [String])
}

extension [String: Set<String>] {
    package func on(_ console: String, _ product: String) -> XboxInstalled { self[console].map { $0.contains(product.uppercased()) ? .yes : .no } ?? .unknown }
}

/// The signed-in account's; `games` asks the service for one console, blocking.
@MainActor @Observable
package final class XboxLiveConsoleGames: XboxConsoleGames {
    package private(set) var installed: [String: Set<String>] = [:]
    @ObservationIgnored private var askedAt: [String: Int64] = [:]
    @ObservationIgnored private var asking: [String: XboxJob] = [:]
    @ObservationIgnored private let clock: any XboxClock
    @ObservationIgnored private let log: XboxLog
    @ObservationIgnored private let games: @Sendable (String) throws(XboxException) -> Set<String>

    init(_ clock: any XboxClock, _ log: XboxLog, games: @escaping @Sendable (String) throws(XboxException) -> Set<String>) {
        (self.clock, self.log, self.games) = (clock, log, games)
    }

    package func look(_ consoles: [String]) {
        for id in consoles {
            if asking[id]?.isActive == true || askedAt[id].map({ clock.now() - $0 < Self.freshMs }) == true { continue }
            asking[id] = XboxJob { [self] in
                do {
                    let games = games
                    let found = try await blocking { () throws(XboxException) in try games(id) }
                    try Task.checkCancellation()
                    askedAt[id] = clock.now()
                    installed[id] = found
                } catch let error as XboxException {
                    if Task.isCancelled { return }
                    // An older answer may be wrong by now, and nothing says so: not known. The next look asks again
                    askedAt[id] = nil
                    installed[id] = nil
                    log.line("installed: not known, \(error)")
                }
            }
        }
    }

    /// Waits until nothing is asked any more (tests).
    func settled() async { for job in asking.values { await job.join() } }

    /// The account signs out, or another one signs in.
    func forget() {
        asking.values.forEach { $0.cancel() }
        asking = [:]
        askedAt = [:]
        installed = [:]
    }

    static let freshMs: Int64 = 60_000
}
#endif
