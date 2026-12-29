#if DELOS_XBOX
import Foundation
import Synchronization

/// The sessions the service was not yet told to end (5.6; XboxLeftSessions.kt), kept on the device so that a crash, a lost network or a killed
/// app leaves none open: the hours of the cloud are the player's. Each belongs to the account that started it: another one's token cannot end it.
/// A start whose answer never came may have made a session as well (``unanswered(_:_:)``).
struct XboxLeftSessions: Sendable {
    let store: any XboxStore
    let log: XboxLog
    let clock: any XboxClock
    var wall: @Sendable () -> Int64 = { Int64(Date().timeIntervalSince1970 * 1000) }
    let api: @Sendable (XboxOffering) -> XboxApi

    /// `address`: region host and session path; `account`: ``XboxStore/account`` of its start at `at`, nil when it was not known.
    struct Left: Hashable, Sendable {
        let offering: XboxOffering
        let address: String
        let account: String?
        let at: Int64
        var text: String { "\(offering.id) \(address) \(account ?? Self.nobody) \(at)" }

        private static let nobody = "-"

        static func read(_ line: Substring, now: Int64) -> Left? {
            let parts = line.split(separator: " ").map(String.init)
            guard parts.count >= 2, let offering = XboxOffering.of(parts[0]) else { return nil }
            return Left(offering: offering, address: parts[1], account: parts.count > 2 && parts[2] != nobody ? parts[2] : nil,
                        at: parts.count > 3 ? Int64(parts[3]) ?? now : now)
        }
    }

    func left(_ offering: XboxOffering, _ address: String) -> Left { Left(offering: offering, address: address, account: store.account, at: wall()) }

    func all() -> [Left] { (store.pendingSession ?? "").split(separator: "\n").compactMap { Left.read($0, now: wall()) } }

    /// Writes `left` down in place of `before`. It belongs to a session of this run until ``release(_:)``.
    func keep(_ left: Left, before: Left? = nil) {
        Self.shared.withLock { run in
            if let before { run.running.remove(before) }
            run.running.insert(left)
            write(all().filter { $0 != before && $0 != left } + [left])
        }
    }

    /// `left` is over on the service, or was never there.
    func drop(_ left: Left) {
        Self.shared.withLock { run in
            run.running.remove(left)
            write(all().filter { $0.address != left.address })
        }
    }

    /// The session that kept `left` is gone from this run; what is still written down is ended by the next ``endAll()``.
    func release(_ left: Left) { Self.shared.withLock { _ = $0.running.remove(left) } }

    private func write(_ entries: [Left]) { store.pendingSession = entries.isEmpty ? nil : entries.map(\.text).joined(separator: "\n") }

    private func plays(_ left: Left) -> Bool { Self.shared.withLock { $0.running.contains(left) } }

    /// Ends every session of the account that is left and that no session of this run plays.
    func endAll() {
        #if DELOS_XBOX_CLOUD
        endUnanswered(patient: false)
        #endif
        for left in all() where !plays(left) {
            let account = store.account
            if !(0..<Self.oldMs).contains(wall() - left.at) {
                // The service ends one without a player by itself, long before that
                log.line("a session from before is too old to be there")
                drop(left)
            } else if left.account == nil || left.account == account {
                log.line("a session from before was not ended: ending it")
                end(left)
            } else if account != nil {
                log.line("a session of another account is left to the service")
                drop(left)
            }
            // Else: whose sign-in this is will be known soon
        }
    }

    /// Whether a session is left that no session of this run plays.
    private var any: Bool { Self.shared.withLock { !$0.unanswered.isEmpty } || all().contains { !plays($0) } }

    /// Ends what is left as soon as the service can be reached, trying for some minutes. `rest` waits so many ms and says whether it was woken because there
    /// is a new reason to try: then the waits start over; nil: the thread was stopped. Blocking.
    func endInTime(_ rest: ((Int64) -> Bool?)? = nil) {
        var next = 0
        while next < Self.againMs.count {
            guard let woken = rest.map({ $0(Self.againMs[next]) }) ?? ((try? clock.sleep(Self.againMs[next])).map { false }) else { return }
            next = woken ? 0 : next + 1
            endAll()
            if !any { return }
        }
    }

    /// Ends `left` and forgets it once the service confirmed; else it stays written down.
    @discardableResult
    func end(_ left: Left) -> Bool {
        // A stop ends this thread's waits; the session must be ended all the same
        XboxStop.uncancelled {
            do throws(XboxException) {
                let ended = if XboxTokens.isServiceHost(left.address) { try delete(left.offering, left.address) } else { true }
                if ended { drop(left) }
                return ended
            } catch {
                log.line("\(Self.delete): not confirmed (\(error.failure.rawValue)), kept for later")
                return false
            }
        }
    }

    private func delete(_ offering: XboxOffering, _ address: String) throws(XboxException) -> Bool {
        let answer = try api(offering).send(Self.delete, "DELETE", address, limitMs: Self.limitMs)
        log.line("\(Self.delete): HTTP \(answer.code)")
        let over = answer.ok || answer.code == 404 || answer.code == 410
        if over { Self.shared.withLock { _ = $0.ended.insert(address) } }
        return over
    }

    #if DELOS_XBOX_CLOUD
    /// The start of `title` got no answer: the service may have a session for it. It is looked for in the service's list, only in this run and only
    /// for half a minute, since by its title alone it could later be the player's game on another device.
    func unanswered(_ offering: XboxOffering, _ title: String) {
        let start = Unanswered(offering: offering, title: title, account: store.account, at: clock.now())
        Self.shared.withLock { $0.unanswered.append(start) }
    }

    /// A new start takes the place of an unanswered one, and its own session must not be taken for that one's.
    func starting() throws(XboxException) { try asking(patient: false) { Self.shared.withLock { $0.unanswered = [] } } }

    /// One at a time. Not `patient`: a stop of the thread ends the wait for another one's network calls.
    private func asking(patient: Bool, _ work: () -> Void) throws(XboxException) {
        while Self.asked.wait(timeout: .now() + .milliseconds(50)) == .timedOut { if !patient, XboxStop.isStopped { throw XboxException(.cancelled, Self.active) } }
        defer { Self.asked.signal() }
        work()
    }

    /// `patient`: the end of a start, which has to be done; else the player waits for what comes after it.
    func endUnanswered(patient: Bool = true) {
        try? asking(patient: patient) {
            for start in Self.shared.withLock({ $0.unanswered }) {
                func forget() { Self.shared.withLock { $0.unanswered.removeAll { $0 == start } } }
                if !(0..<Self.unansweredMs).contains(clock.now() - start.at) || start.account != nil && store.account != nil && store.account != start.account {
                    forget()
                    continue
                }
                // A stop ends this thread's waits
                XboxStop.uncancelled {
                    do throws(XboxException) {
                        // No session was there before the start, or it would not have been made; the list may lag behind, so an empty one is
                        // asked for again. One whose title the list does not say may be the player's on another device: it is never ended
                        let made = try activeSessions(start.offering).filter { $0.title == start.title }
                        var over = !made.isEmpty
                        for session in made { over = try delete(start.offering, session.address) && over }
                        if over { forget() }
                    } catch {
                        log.line("\(Self.active): not known whether the start made a session (\(error.failure.rawValue))")
                    }
                }
            }
        }
    }

    /// The addresses of the cloud sessions the service has for this account, also those of the player's other devices, without the ones that were
    /// ended already: the list may lag behind.
    func active(_ offering: XboxOffering) throws(XboxException) -> [String] { try activeSessions(offering).map(\.address) }

    /// A session of the service's list; `title`: what it plays, when the list says so. Personal: never logged.
    struct Active: Sendable {
        let address: String
        let title: String?
    }

    /// ``active(_:)`` with what plays. `lenient`: where the chosen server refuses, the list of the service's own counts alone, since a start would go there
    /// (``XboxSession/start(_:locale:timezoneOffsetMinutes:asleep:)``); else the refusal is thrown.
    func activeSessions(_ offering: XboxOffering, lenient: Bool = false) throws(XboxException) -> [Active] {
        let api = api(offering), bases = try api.cloudBases()
        var found: [Active]
        do throws(XboxException) { found = try listed(api, offering, bases[0]) } catch {
            guard lenient, bases.count > 1, XboxRegions.refusals.contains(error.failure) else { throw error }
            log.line("\(Self.active): the chosen region refused (\(error)), the service's default counts")
            return try listed(api, offering, bases[bases.count - 1])
        }
        // Both may list the same one
        func path(_ session: Active) -> Substring { session.address.range(of: "/v5/").map { session.address[$0.upperBound...] } ?? session.address[...] }
        // With a server the player chose: what a device started on the service's own is there. A look that fails keeps no start back
        for base in bases.dropFirst() {
            do throws(XboxException) {
                let here = found.map(path)
                found += try listed(api, offering, base).filter { !here.contains(path($0)) }
            } catch {
                if error.failure == .cancelled { throw error }
            }
        }
        return found
    }

    private func listed(_ api: XboxApi, _ offering: XboxOffering, _ base: String) throws(XboxException) -> [Active] {
        let answer = try api.send(Self.active, "GET", "\(base)/v5/sessions/\(offering.sessions)/active")
        if !answer.ok {
            log.line("\(Self.active): HTTP \(answer.code) \(errorCode(answer.body) ?? "")")
            // Without a list there is nothing to end
            if answer.code == 404 { return [] }
            throw XboxException(.refused, Self.active, answer.code, errorCode(answer.body))
        }
        var found: [Active] = []
        func look(_ element: Json) {
            switch element {
            case .list(let list): list.forEach(look)
            case .object(let object):
                for field in object.fields {
                    let path = field.value.string?.trimmingCharacters(in: ["/"])
                    if ["sessionPath", "path"].contains(field.name), let path, path.range(of: #"^v\d+/sessions/[A-Za-z0-9_\-./]+$"#, options: .regularExpression) != nil {
                        found.removeAll { $0.address == "\(base)/\(path)" }
                        found.append(Active(address: "\(base)/\(path)", title: object.text("titleId")))
                    } else {
                        look(field.value)
                    }
                }
            default: break
            }
        }
        if let list = Json(parsing: answer.body) { look(list) }
        let ended = Self.shared.withLock { $0.ended }
        let open = found.filter { !ended.contains($0.address) }
        log.line("\(Self.active): HTTP \(answer.code), \(found.count) listed, \(open.count) open")
        return open
    }

    private struct Unanswered: Equatable {
        let offering: XboxOffering
        let title: String
        let account: String?
        let at: Int64
    }
    private static let asked = DispatchSemaphore(value: 1)
    private static let active = "active sessions"
    private static let unansweredMs: Int64 = 30_000
    #else
    private typealias Unanswered = Never
    #endif

    /// What this run of the app knows, for all of them.
    private struct Run {
        /// What it plays now.
        var running: Set<Left> = []
        /// What it ended.
        var ended: Set<String> = []
        var unanswered: [Unanswered] = []
        /// A thread of ``endLater(_:)`` runs.
        var later = false
    }
    private static let shared = Mutex(Run())

    private static let wake = BlockingQueue<Void>()
    private static let againMs: [Int64] = [3_000, 5_000, 10_000, 20_000, 40_000, 80_000, 160_000]
    private static let oldMs: Int64 = 24 * 60 * 60_000
    private static let delete = "session end"
    /// How long the service may take to end a session.
    static let limitMs: Int64 = 5_000

    /// At the start of the app: a crash may have left a session open. Asks nobody anything when none is written down.
    static func endAtStart(_ service: XboxService) {
        if service.store.pendingSession == nil { return }
        _ = XboxThread("xbox-left", qos: .utility) {
            let left = of(service)
            left.endAll()
            // The network may not be there yet
            if left.any { endLater(service) }
        }
    }

    private static func of(_ service: XboxService) -> XboxLeftSessions {
        XboxLeftSessions(store: service.store, log: service.log, clock: SystemXboxClock()) { XboxApi(service.http, service.tokens, .windows, service.log, $0) }
    }

    /// The end of a session was not confirmed, mostly because the network is gone, which ended the stream as well: tried again until it is back.
    static func endLater(_ service: XboxService) {
        // One that sleeps between its tries wakes: another session was left, or the network may be there again
        wake.put(())
        guard shared.withLock({ run in
            defer { run.later = true }
            return !run.later
        }) else { return }
        _ = XboxThread("xbox-left", qos: .utility) {
            while wake.poll() != nil {}
            of(service).endInTime { wait in
                let woken = wake.poll(ms: wait) != nil
                if woken { while wake.poll() != nil {} }
                return XboxStop.isStopped ? nil : woken
            }
            shared.withLock { $0.later = false }
        }
    }
}
#endif
