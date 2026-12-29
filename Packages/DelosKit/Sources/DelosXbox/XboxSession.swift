#if DELOS_XBOX
import Foundation
import Synchronization

/// The state of a session as the service reports it (5.2).
struct XboxStateAnswer: Sendable {
    let state: String
    let code: String?
    let message: String?
    let transfer: String?

    init(state: String, code: String? = nil, message: String? = nil, transfer: String? = nil) {
        (self.state, self.code, self.message, self.transfer) = (state, code, message, transfer)
    }

    init(_ o: JsonObject) {
        // An object whose fields are all null is no error
        let details = o.child("errorDetails")
        self.init(state: o.text("state") ?? "", code: details?.text("code"), message: details?.text("message"), transfer: o.text("transferUri"))
    }
}

/// What to do after a state was read.
enum XboxStep: Equatable, Sendable {
    case wait
    /// Send the transfer token, once.
    case connect
    /// The session is ready for the offer.
    case negotiate
    case fail(XboxFailure, code: String?)
}

/// The decisions of one session's start (5.2): pure, fed with every state answer and the time.
struct XboxStateMachine {
    private let startedAt: Int64
    private let limitMs: Int64
    /// The states in the order they came, each once per visit.
    private(set) var sequence: [String] = []
    private var connected = false
    private var queued: Int64 = 0
    private var queuedSince: Int64?

    init(_ startedAt: Int64, limitMs: Int64 = startLimitMs) { (self.startedAt, self.limitMs) = (startedAt, limitMs) }

    /// How long it waited in the queue, up to `now`.
    func queuedMs(_ now: Int64) -> Int64 { queued + (queuedSince.map { now - $0 } ?? 0) }

    mutating func next(_ answer: XboxStateAnswer, _ now: Int64) -> XboxStep {
        let state = XboxLog.code(answer.state) ?? "unreadable"
        if sequence.last != state { sequence.append(state) }
        if state == "WaitingForResources" {
            let since = queuedSince ?? now
            queuedSince = since
            return now - since >= Self.queueLimitMs ? .fail(.timedOut, code: state) : .wait
        }
        if let since = queuedSince { queued += now - since; queuedSince = nil }
        if state == "Provisioned" { return .negotiate }
        if state == "Failed" || state == "Error" || answer.code != nil { return .fail(Self.failureOf(answer.code, answer.message), code: XboxLog.code(answer.code)) }
        if now - startedAt - queued >= limitMs { return .fail(.timedOut, code: state) }
        if state == "ReadyToConnect", !connected { connected = true; return .connect }
        return .wait
    }

    /// The transfer token did not get there.
    mutating func connectAgain() { connected = false }

    static let startLimitMs: Int64 = 60_000
    /// A console that sleeps wakes first.
    static let wakeLimitMs: Int64 = 120_000
    /// A machine of the cloud has to be made ready first (a guess: one native client waits 300 s).
    static let cloudLimitMs: Int64 = 300_000
    static let queueLimitMs: Int64 = 30 * 60_000

    /// The table of session errors (5.5).
    static func failureOf(_ code: String?, _ message: String?) -> XboxFailure {
        let text = "\(code ?? "") \(message ?? "")"
        if text.contains("xboxstreaminghelper.cpp") { return .consoleServiceFailed }
        if text.contains("disabled streaming") { return .remoteFeaturesOff }
        if text.contains("WNSError") { return .consoleOffline }
        if text.contains("AgentCommandError") { return .consoleBusy }
        return .refused
    }
}

/// Where the start of a cloud session is: its `state`, and in a queue the whole wait the service expects, in seconds, when it says one.
struct XboxQueue: Equatable, Sendable {
    let state: String
    let waitSeconds: Int64?
}

/// One session on a console or in the cloud (5; XboxSession.kt): play, state, connect, the offer and candidate exchange, keepalive and delete.
/// ``close()`` must run on every way out. Blocking, from one thread; only the keepalive has its own.
final class XboxSession: @unchecked Sendable {
    private let api: XboxApi
    private let tokens: XboxTokens
    private let clock: any XboxClock
    private let log: XboxLog
    /// The service did not confirm the end: somebody has to try again.
    private let notEnded: @Sendable () -> Void
    /// The chosen server refused; the service's own plays.
    private let serverRefused: @Sendable (String) -> Void
    private let waiting: (XboxQueue) -> Void
    private let left: XboxLeftSessions
    private var kept: XboxLeftSessions.Left?
    private var title = ""
    /// A start of this session got no answer.
    private var lost = false
    var isCloud: Bool { api.offering.isCloud }

    /// Region host and session path, and what the keepalive found; it runs on its own thread.
    private let shared = Mutex<(address: String?, ended: String?)>((nil, nil))
    private var address: String? {
        get { shared.withLock { $0.address } }
        set { shared.withLock { $0.address = newValue } }
    }
    private var keepalive: (any XboxCloseable)?

    /// Our own code: another device of the account plays.
    private static let otherSession = "other_session"

    /// Every state seen, over all tries; a new try starts with "play".
    private(set) var states: [String] = []

    /// How long the start took until the service wanted the offer, and how much of it the queue; nil before that.
    private(set) var startMs: Int64?
    private(set) var queueMs: Int64 = 0

    /// Set by the keepalive when the service no longer has the session, or says why it ended it.
    var ended: String? { shared.withLock { $0.ended } }

    init(_ api: XboxApi, _ tokens: XboxTokens, _ store: any XboxStore, _ clock: any XboxClock, _ log: XboxLog, notEnded: @escaping @Sendable () -> Void = {},
         serverRefused: @escaping @Sendable (String) -> Void = { _ in }, waiting: @escaping (XboxQueue) -> Void = { _ in }) {
        (self.api, self.tokens, self.clock, self.log, self.notEnded, self.serverRefused, self.waiting) = (api, tokens, clock, log, notEnded, serverRefused, waiting)
        left = XboxLeftSessions(store: store, log: log, clock: clock, api: { api.at($0) })
    }

    /// Starts a session with the console or the cloud title `target` and returns when the service wants the offer. A console that is still waking is
    /// asked again (4.2, 5.5): one that slept (`asleep`) also when the service did not find it yet, for ``XboxStateMachine/wakeLimitMs`` together.
    func start(_ target: XboxTarget, locale: String, timezoneOffsetMinutes: Int, asleep: Bool = false) throws(XboxException) {
        left.endAll()
        #if DELOS_XBOX_CLOUD
        if isCloud {
            title = target.id
            log.hide(title)
        }
        #endif
        let startedAt = clock.now()
        let limit = isCloud ? XboxStateMachine.cloudLimitMs : asleep ? XboxStateMachine.wakeLimitMs : XboxStateMachine.startLimitMs
        var attempt = 0, looked = !isCloud, refused: XboxRegion?
        while true {
            attempt += 1
            do throws(XboxException) {
                #if DELOS_XBOX_CLOUD
                if !looked {
                    // A second one would end what plays on another device of the account: the player decides that before (XboxCloud)
                    if try !left.active(api.offering).isEmpty { throw XboxException(.refused, "active sessions", 200, Self.otherSession) }
                    looked = true
                }
                #endif
                try play(target, locale, timezoneOffsetMinutes)
                try provision(limit)
                break
            } catch {
                if isCloud, Self.regionRefusals.contains(error.failure), error.code != Self.otherSession, let refusing = try api.leaveRegion() {
                    log.line("start: the chosen region refused (\(error)), now the service's default")
                    refused = refusing
                    delete()
                    continue
                }
                let again = asleep ? (error.failure == .consoleBusy || error.failure == .consoleOffline) && clock.now() - startedAt < limit
                    : error.failure == .consoleBusy && attempt < Self.startTries
                if isCloud || !again { throw error }
                log.line("start: try \(attempt) refused by the console, again in \(Self.retryMs / 1000) s")
                delete()
                try clock.sleep(Self.retryMs)
            }
        }
        // Only now it is known that it was the region, not the account or the game: it rests, and the player is told
        if let refused {
            tokens.refuse(refused)
            serverRefused(refused.name)
        }
        startMs = clock.now() - startedAt
        startKeepalive(Self.keepaliveMs)
    }

    private func play(_ target: XboxTarget, _ locale: String, _ timezoneOffsetMinutes: Int) throws(XboxException) {
        states.append("play")
        guard let base = api.base else { throw XboxException(.unreadable, Self.play) }
        #if DELOS_XBOX_CLOUD
        if isCloud { try left.starting() }
        #endif
        let answer: HttpsAnswer
        do {
            let api = api, url = "\(base)/v5/sessions/\(api.offering.sessions)/play", body = Self.playBody(target, api.identity, locale, timezoneOffsetMinutes)
            let start = { @Sendable () throws(XboxException) in try api.send(Self.play, "POST", url, body) }
            answer = isCloud ? try start() : try finished(base, start)
        } catch {
            #if DELOS_XBOX_CLOUD
            if isCloud { left.unanswered(api.offering, title); lost = true }
            #endif
            throw error
        }
        if !answer.ok {
            // A plain refusal: there is no session
            let code = errorCode(answer.body)
            log.line("\(Self.play): HTTP \(answer.code) \(code ?? "")")
            throw XboxException(code == "AgentCommandError" ? .consoleBusy : answer.code == 400 ? .cannotStart : .refused, Self.play, answer.code, code)
        }
        let o = try answer.objectOrFail(Self.play, log)
        log.hide(o.text("sessionId"))
        guard let path = o.text("sessionPath")?.trimmingCharacters(in: ["/"]), !path.isEmpty else { throw XboxException(.unreadable, Self.play, answer.code, "no_session_path") }
        address = keep("\(base)/\(path)")
        // It is this account's until its end, whoever signs out or in meanwhile
        try api.keepAccount()
    }

    /// The answer of `start`, a console's. The service has no list to look its session up in, so a player who leaves meanwhile does not cut the request
    /// off: it goes on without him, and the session it made is ended.
    private func finished(_ base: String, _ start: @escaping @Sendable () throws(XboxException) -> HttpsAnswer) throws(XboxException) -> HttpsAnswer {
        let (left, log, offering, notEnded) = (left, log, api.offering, notEnded)
        let answer = BlockingQueue<Result<HttpsAnswer, XboxException>>(), gone = Mutex(false)
        _ = XboxThread("xbox-play") {
            let result: Result<HttpsAnswer, XboxException>
            do throws(XboxException) { result = .success(try start()) } catch { result = .failure(error) }
            // Handed over, or nobody waits any more
            if !gone.withLock({ gone in if !gone { answer.put(result) }; return gone }) { return }
            guard case .success(let late) = result, late.ok, let path = parseObject(late.body)?.text("sessionPath")?.trimmingCharacters(in: ["/"]), !path.isEmpty else { return }
            log.line("\(Self.play): answered after the player left, ending it")
            let made = left.left(offering, "\(base)/\(path)")
            left.keep(made)
            let ended = left.end(made)
            left.release(made)
            if !ended { notEnded() }
        }
        // The call has a limit of its own
        if let result = answer.poll(ms: .max / 2_000_000) { return try result.get() }
        if let result = gone.withLock({ gone in gone = true; return answer.poll() }) {
            // Answered in the last moment: the usual way on, which ends it
            return try result.get()
        }
        throw XboxException(.cancelled, Self.play)
    }

    private func keep(_ address: String) -> String {
        let now = left.left(api.offering, address)
        left.keep(now, before: kept)
        kept = now
        return address
    }

    private func provision(_ limitMs: Int64) throws(XboxException) {
        var machine = XboxStateMachine(clock.now(), limitMs: limitMs)
        var logged = 0
        var askedAt: Int64?
        while true {
            guard let read = try patiently({ () throws(XboxException) in try own(Self.state, "GET", "state") }) else {
                try clock.sleep(Self.stateEveryMs)
                continue
            }
            let o = try objectOrGone(read, Self.state)
            let answer = XboxStateAnswer(o)
            let step = machine.next(answer, clock.now())
            let news = machine.sequence.dropFirst(logged)
            for state in news {
                states.append(state)
                log.line("state: \(state)\(isCloud ? " \(XboxLog.fields(o, codes: false))" : "")")
            }
            logged = machine.sequence.count
            queueMs = machine.queuedMs(clock.now())
            if isCloud, step == .wait {
                let queued = answer.state == Self.queue
                if queued && askedAt.map({ clock.now() - $0 >= Self.waitEveryMs }) != false || !news.isEmpty {
                    askedAt = clock.now()
                    waiting(XboxQueue(state: XboxLog.code(answer.state) ?? "", waitSeconds: queued ? try waitSeconds() : nil))
                }
            }
            // The rest of the start happens on another host when the service says so; the token goes nowhere but to the service
            if let transfer = answer.transfer { moveTo(transfer) }
            switch step {
            case .wait: break
            case .connect: if try patiently({ () throws(XboxException) in try connect() }) == nil { machine.connectAgain() }
            case .negotiate: return
            case .fail(let failure, let code):
                let message = isCloud ? nil : answer.message.map { ": \(log.clean($0).prefix(200))" }
                log.line("state: failed with \(code ?? "no code")\(message ?? "")")
                throw XboxException(failure, Self.state, 200, code)
            }
            try clock.sleep(Self.stateEveryMs)
        }
    }

    private var silentSince: Int64?

    /// Runs a question that is asked again and again: nil when no answer came, or the service had a fault, and that has not lasted for
    /// ``patienceMs`` yet. A place in the queue is not given away for one lost answer.
    private func patiently<T>(_ ask: () throws(XboxException) -> T) throws(XboxException) -> T? {
        let from = clock.now()
        do {
            let answer = try ask()
            silentSince = nil
            return answer
        } catch {
            guard error.failure == .noNetwork || error.failure == .serviceDown else { throw error }
            let since = silentSince ?? from
            silentSince = since
            if clock.now() - since >= Self.patienceMs { throw error }
            return nil
        }
    }

    /// The service's estimate of the whole wait for the title (4.3), nil without one: it is only told, nothing depends on it.
    private func waitSeconds() throws(XboxException) -> Int64? {
        #if DELOS_XBOX_CLOUD
        do {
            return try XboxCloud.wait(api, title, log)
        } catch {
            if error.failure == .cancelled { throw error }
        }
        #endif
        return nil
    }

    private func moveTo(_ host: String) {
        guard XboxTokens.isServiceHost(host), let moved = URLComponents(string: host), var now = address.flatMap(URLComponents.init(string:)) else { return }
        if moved.encodedHost == now.encodedHost, moved.port == now.port { return }
        now.encodedHost = moved.encodedHost
        now.port = moved.port
        guard let place = now.string else { return }
        address = keep(place)
        log.line("state: the service moved the session to another host")
    }

    private func connect() throws(XboxException) {
        let answer = try own(Self.connect, "POST", "connect", ["userToken": .text(tokens.transferToken())])
        if !answer.ok { throw refusal(Self.connect, answer) }
        log.line("\(Self.connect): HTTP \(answer.code)")
    }

    /// Sends the offer and waits for the answer; returns its `exchangeResponse`.
    func exchangeOffer(_ sdp: String) throws(XboxException) -> JsonObject {
        let sent = try own(Self.offer, "POST", "sdp", XboxExchange.offerBody(sdp))
        if !sent.ok { throw refusal(Self.offer, sent) }
        log.line("\(Self.offer): HTTP \(sent.code)")
        let until = clock.now() + Self.answerLimitMs
        while clock.now() < until {
            try clock.sleep(Self.answerEveryMs)
            guard let response = try poll(Self.answer, "sdp") else { continue }
            guard let exchange = parseObject(response) else { throw XboxException(.unreadable, Self.answer, 200) }
            if exchange.text("sdp")?.contains(where: { !$0.isWhitespace }) != true {
                let code = errorCode(response)
                log.line("\(Self.answer): no description \(code ?? "") \(XboxLog.fields(exchange))")
                throw XboxException(.refused, Self.answer, 200, code ?? "no_sdp")
            }
            return exchange
        }
        throw XboxException(.timedOut, Self.answer)
    }

    func sendCandidates(_ candidates: [XboxCandidate], _ usernameFragment: String) throws(XboxException) {
        let sent = try own(Self.candidates, "POST", "ice", XboxCandidates.body(candidates, usernameFragment))
        if !sent.ok { throw refusal(Self.candidates, sent) }
        log.line("\(Self.candidates): \(candidates.count) sent, HTTP \(sent.code)")
    }

    /// The console's candidates, or nil while there are none.
    func candidates() throws(XboxException) -> XboxCandidates.Batch? {
        guard let response = try poll(Self.candidates, "ice") else { return nil }
        guard let batch = XboxCandidates.read(response) else { throw XboxException(.unreadable, Self.candidates, 200) }
        return batch
    }

    /// The session's configuration, whose addresses are a further way to the console (5.4, step 4); nil without one: it is optional.
    func configuration() throws(XboxException) -> JsonObject? {
        do {
            let answer = try own(Self.configuration, "GET", "configuration")
            log.line("\(Self.configuration): HTTP \(answer.code)")
            guard answer.ok, let o = parseObject(answer.body) else { return nil }
            if isCloud { log.line("\(Self.configuration): \(XboxLog.fields(o, codes: false))") }
            // The service may want its pulse more often
            if let seconds = o.long("keepAlivePulseInSeconds"), seconds < Self.keepaliveMs / 1000 { startKeepalive(max(5, seconds) * 1000) }
            return o
        } catch {
            if error.failure == .cancelled { throw error }
            return nil
        }
    }

    /// The `exchangeResponse` under `part`; nil while it is not ready (204).
    private func poll(_ step: String, _ part: String) throws(XboxException) -> String? {
        guard let answer = try patiently({ () throws(XboxException) in try own(step, "GET", part) }), answer.code != 204 else { return nil }
        if !answer.ok { throw refusal(step, answer) }
        if let response = XboxExchange.response(answer.body) { return response }
        if let code = errorCode(answer.body) { throw XboxException(.refused, step, answer.code, code) }
        return nil
    }

    private func own(_ step: String, _ method: String, _ part: String, _ body: JsonObject? = nil) throws(XboxException) -> HttpsAnswer {
        guard let address else { throw XboxException(.sessionGone, step) }
        return try api.send(step, method, "\(address)/\(part)", body)
    }

    private static func gone(_ answer: HttpsAnswer) -> Bool { answer.code == 404 || answer.code == 410 }

    private func refusal(_ step: String, _ answer: HttpsAnswer) -> XboxException {
        let code = errorCode(answer.body)
        log.line("\(step): HTTP \(answer.code) \(code ?? "")")
        return XboxException(Self.gone(answer) ? .sessionGone : .refused, step, answer.code, code)
    }

    private func objectOrGone(_ answer: HttpsAnswer, _ step: String) throws(XboxException) -> JsonObject {
        if !answer.ok { throw refusal(step, answer) }
        guard let o = parseObject(answer.body) else { throw XboxException(.unreadable, step, answer.code) }
        return o
    }

    private func startKeepalive(_ everyMs: Int64) {
        keepalive?.close()
        let misses = Mutex(0)
        keepalive = clock.every(everyMs) { [self] in
            do throws(XboxException) {
                let answer = try own(Self.keepalive, "POST", "keepalive", [:])
                let reason = parseObject(answer.body)?.text("reason")
                if Self.gone(answer) { shared.withLock { $0.ended = "HTTP \(answer.code)" } }
                else if let reason, reason != "None" { shared.withLock { $0.ended = XboxLog.code(reason) ?? "unknown" } }
                log.line("\(Self.keepalive): HTTP \(answer.code)\(ended.map { ", ended: \($0)" } ?? "")")
                misses.withLock { $0 = 0 }
            } catch {
                // One missed pulse is nothing; the stream itself tells when the connection is gone
                log.line("\(Self.keepalive): missed \(misses.withLock { $0 += 1; return $0 }) (\(error.failure.rawValue))")
            }
        }
    }

    /// Ends the session on the service. One that could not be ended is remembered and ended at the next start.
    func close() {
        keepalive?.close()
        keepalive = nil
        delete()
    }

    private func delete() {
        address = nil
        #if DELOS_XBOX_CLOUD
        if lost {
            lost = false
            left.endUnanswered()
            notEnded()
        }
        #endif
        guard let mine = kept else { return }
        kept = nil
        let ended = left.end(mine)
        left.release(mine)
        if !ended { notEnded() }
    }

    /// What may only be true of a region that was chosen: the service's default gets a try.
    private static let regionRefusals: Set<XboxFailure> = [.refused, .cannotStart, .serviceDown, .unreadable]
    private static let play = "session start"
    private static let state = "session state"
    private static let connect = "session connect"
    private static let offer = "offer"
    private static let answer = "answer"
    private static let candidates = "candidates"
    private static let configuration = "session configuration"
    private static let keepalive = "keepalive"
    /// Waiting for a machine of the cloud, and one that is being made ready.
    static let queue = "WaitingForResources"
    static let machine = "Provisioning"

    /// How often the expected wait is asked for (5.2).
    static let waitEveryMs: Int64 = 15_000
    static let stateEveryMs: Int64 = 1_000
    static let answerEveryMs: Int64 = 500
    static let answerLimitMs: Int64 = 60_000
    static let keepaliveMs: Int64 = 20_000
    /// How long the answers of a start may fail to come: a Wi-Fi that changes, a server that restarts.
    static let patienceMs: Int64 = 30_000
    /// Of a console that is on.
    static let startTries = 6
    static let retryMs: Int64 = 5_000

    /// The body of a play request (5.1).
    static func playBody(_ target: XboxTarget, _ identity: XboxIdentity, _ locale: String, _ timezoneOffsetMinutes: Int) -> JsonObject {
        ["titleId": .text(target.isCloud ? target.id : ""), "serverId": .text(target.isCloud ? "" : target.id), "clientSessionId": "", "systemUpdateGroup": "",
         "fallbackRegionNames": [],
         "settings": [
            "nanoVersion": "V3;WebrtcTransport.dll", "enableOptionalDataCollection": false, "enableTextToSpeech": false, "highContrast": 0,
            "locale": .text(locale), "useIceConnection": false, "timezoneOffsetMinutes": .number(timezoneOffsetMinutes), "sdkType": "web", "osName": .text(identity.os)]]
    }
}
#endif
