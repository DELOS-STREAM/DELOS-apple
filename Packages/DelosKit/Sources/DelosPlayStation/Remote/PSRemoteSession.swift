import DelosCore
import Foundation

/// Runs a blocking step of internet play on its own thread (never a Swift task's thread: the steps wait on sockets and
/// conditions for seconds).
func psBlocking<T: Sendable>(_ name: String, _ work: @escaping @Sendable () throws -> T) async throws -> T {
    try await withCheckedThrowingContinuation { continuation in
        let thread = Thread { continuation.resume(with: Result { try work() }) }
        thread.name = name
        thread.start()
    }
}

/// A PS5 reached over the internet (docs/research/ps-remote-play-internet.md of DELOS for Android; PsRemoteSession): PSN
/// session and start, the ctrl hole, and the registration over RUDP happen in ``open(progress:)``. Then
/// ``controlTransport()`` gives the ctrl channel, ``openData()`` punches the data hole once the session id is there, and
/// ``switchToStream()`` tells the console to stream on it (9.11). Everything after that is the LAN code, unchanged. Closing
/// the ctrl transport closes the whole session: RUDP, PSN membership, push socket. ``close()`` may come from another thread
/// while ``open(progress:)`` runs (Back): the step running ends at once. The PSN session id is kept in [record] until its
/// leave is confirmed, so a session a crash left behind is left at the next start.
final class PSRemoteSession: @unchecked Sendable {
    private static let psnMs = 30_000
    private static let pushTries = 3
    private static let closeWaitSeconds = 6.0
    private static let leaveMs = 3_000
    private static let switchMs = 10_000
    private static let noAddress = "0.0.0.0"
    private static let left: Set<String> = [PSNNotification.memberDeleted, PSNNotification.sessionDeleted]
    static let switchRequest: UInt16 = 0x000D
    static let switchToStreamType: UInt16 = 0x0034

    private let api: PSNApi
    private let consoleDUID: String
    private let record: (any PSNSessionRecord)?
    private let target: PSTarget
    private let ids = PSPunchIDs()
    private let data1 = SecureRandom.bytes(16)
    private let data2 = SecureRandom.bytes(16)
    private let lock = NSCondition()
    // Written by the opening thread, read by the push socket's and the RESULT replies' threads
    private var sessionID: String?
    private var accountID = ""
    private var notifications: PSNNotifications!
    private var push: PSNPush!
    private var stun: [PSEndpoint]?
    private var increment: Int? = 0
    private var lanAddress = PSRemoteSession.noAddress
    private var ctrlSocket: PSDatagramSocket?
    private var rudp: PSRudp?
    private var dataSocket: PSDatagramSocket?
    private var switchSeen = false
    private var closed = false
    /// The console's address and port the ctrl hole chose: they replace host and 9295 in the `Host` headers (9.8 step 9).
    private(set) var consoleAddress = PSEndpoint(address: "0.0.0.0", port: 0)
    /// The registration made over RUDP for this connection (9.9): its key and morning open the session.
    private(set) var registered: PSRegisteredConsole?

    init(api: PSNApi, consoleDUID: String, record: (any PSNSessionRecord)? = nil, target: PSTarget = .ps5v1) {
        self.api = api
        self.consoleDUID = consoleDUID.lowercased()
        self.record = record
        self.target = target
        notifications = PSNNotifications(sendMessage: { [weak self] m in
            guard let self else { throw PSRemoteError.failed("PSN: closed") }
            let (id, account) = lock.withLock { (sessionID, accountID) }
            guard let id else { throw PSRemoteError.failed("PSN: no session yet") }
            try api.sendMessage(sessionID: id, accountID: account, consoleDUID: self.consoleDUID, message: m)
        })
        push = PSNPush(notifications: notifications)
    }

    private var isClosed: Bool { lock.withLock { closed } }

    /// A step must not start once ``close()`` ran.
    private func live() throws { if isClosed { throw PSRemoteError.failed("internet play: closed") } }

    /// PSN session, start, ctrl hole and registration (9.4-9.9). Blocking for up to about a minute and a half.
    func open(progress: (PSRemoteStep) -> Void) throws {
        progress(.session)
        // Without IPv4 (an IPv6-only network without translation) the console cannot be reached: say so before PSN's time-outs
        let lan = PSRoutes.localAddress() ?? Self.noAddress
        lanAddress = lan
        if lan == Self.noAddress { throw PSRemoteError.remote(.noIPv4, "no IPv4 route") }
        // 9.4 push, 9.5 create
        try connectPush()
        try live()
        let pushContext = UUID().uuidString.lowercased()
        let (id, account) = try api.createSession(pushContextID: pushContext)
        lock.withLock {
            accountID = account
            sessionID = id
        }
        record?.pendingSession = id
        if isClosed { leaveInBackground(id); try live() }
        _ = try notifications.notification(PSNNotification.sessionCreated, timeoutMs: Self.psnMs, what: "session created")
        _ = try notifications.notification(PSNNotification.memberCreated, timeoutMs: Self.psnMs, what: "member created")
        // 9.7 the ctrl OFFER's candidates (STUN: how this network looks from outside), then 9.5 start
        progress(.nat)
        let socket = try holeSocket()
        lock.withLock { ctrlSocket = socket }
        try live()
        let ctrlCandidates = try candidates(socket, allocation: true)
        try live()
        progress(.wake)
        try api.startPS5(consoleDUID: consoleDUID, accountID: account, sessionID: id, data1: data1, data2: data2)
        let custom: [UInt8]
        do {
            let duid = consoleDUID
            _ = try notifications.notification(PSNNotification.memberCreated, timeoutMs: Self.psnMs,
                                               what: "console in the session (is it on, with Remote Play enabled?)") {
                let match = $0.text("/body/data/members/0/deviceUniqueId")?.lowercased() == duid
                DiagLog.i("PsRemote", "member joined, the console: \(match)")
                return match
            }
            guard let data = try notifications.notification(PSNNotification.customData1, timeoutMs: Self.psnMs, what: "customData1")
                .text("/body/data/customData1").flatMap(PSNApi.customData1) else { throw PSRemoteError.failed("PSN: unreadable customData1") }
            custom = data
        } catch PSRemoteError.timeout(let message) { throw PSRemoteError.remote(.consoleSilent, message) }
        // 9.8 ctrl hole
        progress(.ctrlHole)
        consoleAddress = try PSHolePunch(socket: socket, ids: ids, ours: ctrlCandidates, signal: notifications, accountID: account).run()
        try live()
        let r = PSRudp(socket: socket)
        lock.withLock { rudp = r }
        // 9.9 registration
        progress(.register)
        registered = try register(r, customData1: custom)
        DiagLog.i("PsRemote", "registered over the internet")
    }

    /// The push socket, tried ``pushTries`` times: a mobile link can lose the first handshake.
    private func connectPush() throws {
        var last: (any Error)?
        for attempt in 0..<Self.pushTries {
            try live()
            do {
                let started = DispatchTime.now().uptimeNanoseconds
                try push.connect(fqdn: try api.pushServer(), token: try api.token())
                DiagLog.i("PsRemote", "push connected in \((DispatchTime.now().uptimeNanoseconds - started) / 1_000_000) ms (try \(attempt + 1))")
                return
            } catch let e as PSRemoteError {
                if case .signInNeeded = e { throw e }
                last = e
                DiagLog.i("PsRemote", "push try \(attempt + 1)/\(Self.pushTries): \(e)")
            }
        }
        try live()
        throw PSRemoteError.remote(.psnUnreachable, last.map { "\($0)" } ?? "PSN push: no connection")
    }

    private func register(_ r: PSRudp, customData1: [UInt8]) throws -> PSRegisteredConsole {
        let request = PSRegistrationRequest(internet: target, accountID: try PSAccountID.fromUserID(lock.withLock { accountID }),
                                            customData1: customData1, data1: data1, data2: data2, clientAddress: lanAddress)
        let (response, body) = try Self.parseResponse(try r.exchange(request.bytes(), finish: true))
        guard response.status == 200 else {
            throw PSRemoteError.remote(.registration, "registration refused: \(PSRegistrationError.of(response.reason ?? 0))")
        }
        guard let length = response.header("Content-Length").flatMap(Int.init) else { throw PSRemoteError.failed("registration answer without a length") }
        if body.count < length { throw PSRemoteError.failed("registration answer cut short") }
        guard let console = request.parseBody(Array(body.prefix(length))) else { throw PSRemoteError.failed("registration answer is missing a key") }
        return console
    }

    /// The ctrl channel over RUDP with this connection's registration.
    func controlTransport() -> any PSControlTransport { RudpTransport(session: self) }

    /// 9.11 step 1: the data hole; the returned socket is connected to the console, for Senkusha and the stream.
    func openData() throws -> PSDatagramSocket {
        try live()
        let socket = try holeSocket()
        lock.withLock { dataSocket = socket }
        do {
            try live()
            let candidates = try candidates(socket, allocation: false)
            _ = try PSHolePunch(socket: socket, ids: ids, ours: candidates, signal: notifications, accountID: lock.withLock { accountID }).run()
            return socket
        } catch {
            socket.close()
            throw error
        }
    }

    /// A ctrl message reached the ctrl read loop: the switch waits for type 0x0034.
    func onCtrlMessage(_ type: UInt16) {
        if type == Self.switchToStreamType { lock.withLock { switchSeen = true; lock.broadcast() } }
    }

    /// 9.11 step 3: the unencrypted 0x000D message, then the console's 0x0034.
    func switchToStream() throws {
        let message: [UInt8] = [0, 0, 0, 16, 0, UInt8(Self.switchRequest), 0, 0] + SecureRandom.bytes(16)
        guard let r = lock.withLock({ rudp }) else { throw PSRemoteError.failed("no ctrl channel") }
        try r.sendCtrl(message)
        try lock.withLock {
            let until = Date().addingTimeInterval(Double(Self.switchMs) / 1000)
            while !switchSeen {
                if closed { throw PSRemoteError.failed("internet play: closed") }
                if Date() >= until { throw PSRemoteError.remote(.consoleSilent, "the console did not switch to the stream connection") }
                lock.wait(until: until)
            }
        }
    }

    private func holeSocket() throws -> PSDatagramSocket { try PSDatagramSocket(reuseAddress: true) }

    /// Our candidates for a hole on [socket]; no STUN answer within ``PSStun/totalMs`` means the network blocks UDP.
    private func candidates(_ socket: PSDatagramSocket, allocation: Bool) throws -> PSOurCandidates {
        let servers = lock.withLock { stun } ?? PSStun.resolve()
        lock.withLock { stun = servers }
        let found = PSStun.discover(socket, servers: servers, allocation: allocation)
        try live()
        guard let found else { throw PSRemoteError.remote(.udpBlocked, "no STUN answer") }
        if allocation { increment = found.increment }
        if allocation, found.increment == nil { DiagLog.i("PsRemote", "the NAT allocates ports at random: not handled, the mapped port is offered") }
        return PSOurCandidates.build(port: socket.localPort, lanAddress: lanAddress, mapped: found.mapped, increment: increment)
    }

    /// Ends everything at once (sockets, every wait of ``open(progress:)``) and leaves the PSN session in the background.
    /// Only the first call does anything.
    func close() {
        let (first, r, ctrl, data, id) = lock.withLock { () -> (Bool, PSRudp?, PSDatagramSocket?, PSDatagramSocket?, String?) in
            defer { closed = true; lock.broadcast() }
            return (!closed, rudp, ctrlSocket, dataSocket, sessionID)
        }
        guard first else { return }
        notifications.cancel("internet play: closed")
        r?.close()
        ctrl?.close()
        data?.close()
        if let id { leaveInBackground(id) } else { push.close() }
    }

    /// 9.12: leaves the session with a fresh token, then closes the push socket. The recorded id goes once PSN answered
    /// (``PSRemotePlay/leave(record:id:what:leave:)``: a session the console's end of the stream closed already answers
    /// HTTP 404); without an answer the next start leaves it.
    private func leaveInBackground(_ id: String) {
        let done = DispatchSemaphore(value: 0)
        Self.closing.withLock { $0 = done }
        let api = api, record = record, notifications = notifications!, push = push!
        let thread = Thread {
            defer { push.close(); done.signal() }
            // PSN confirms with "member deleted" or "session deleted"
            if PSRemotePlay.leave(record: record, id: id, what: "the session", leave: api.leave) {
                _ = try? notifications.notification(Self.left, timeoutMs: Self.leaveMs, what: "member or session deleted", afterCancel: true)
            }
        }
        thread.name = "ps-remote-close"
        thread.start()
    }

    /// The RUDP ctrl transport (9.10): the PS5 skips one local crypt counter step after the ctrl request.
    private final class RudpTransport: PSControlTransport {
        let session: PSRemoteSession
        init(session: PSRemoteSession) { self.session = session }

        var hostHeader: String { session.consoleAddress.description }
        var ctrlCounterSkip: UInt64 { session.target.isPS5 ? 1 : 0 }

        private func rudp() throws -> PSRudp {
            guard let r = session.lock.withLock({ session.rudp }) else { throw PSRemoteError.failed("no RUDP") }
            return r
        }

        func sessionInit(_ request: [UInt8]) async throws -> PSHTTPResponse {
            let r = try rudp()
            let response = try await psBlocking("ps-rudp") { try PSRemoteSession.parseResponse(try r.exchange(request, finish: true)).0 }
            DiagLog.i("PsRemote", "session init answer \(response.status), headers \(response.headers.keys.sorted())")
            return response
        }

        func openCtrl(_ request: [UInt8]) async throws -> PSHTTPResponse {
            let r = try rudp()
            let response = try await psBlocking("ps-rudp") { try PSRemoteSession.parseResponse(try r.exchange(request, finish: false)).0 }
            DiagLog.i("PsRemote", "ctrl answer \(response.status), headers \(response.headers.keys.sorted())")
            if response.status == 200 { r.startCtrl() }
            return response
        }

        func write(_ message: [UInt8]) async throws {
            let r = try rudp()
            try await psBlocking("ps-rudp") { try r.sendCtrl(message) }
        }

        func read() async throws -> [UInt8]? {
            let r = try rudp()
            return try await psBlocking("ps-rudp-read") { r.receiveCtrl() }
        }

        func close() async { session.close() }
    }

    /// The leave of the session closed last, so a retry waits for it (PSN may refuse a second push socket).
    private static let closing = PSLocked<DispatchSemaphore?>(nil)

    /// A session closed just before (a retry) leaves PSN and closes its push socket first.
    static func awaitClosing() {
        guard let done = closing.withLock({ $0 }) else { return }
        if done.wait(timeout: .now() + closeWaitSeconds) == .success { done.signal() }
    }

    /// An HTTP answer read from one RUDP payload: the header, and the bytes after it.
    static func parseResponse(_ bytes: [UInt8]) throws -> (PSHTTPResponse, [UInt8]) {
        guard let r = try PSHTTPResponse.parse(Data(bytes)) else { throw PSRemoteError.failed("RUDP: incomplete HTTP answer") }
        return (r, Array(r.rest))
    }

    /// Which PSN console a paired one is (9.3): the one of the same name with Remote Play on, else the only one with Remote
    /// Play on; nil when that is not clear.
    static func match(_ consoles: [PSNConsole], names: [String]) -> PSNConsole? {
        let playable = consoles.filter(\.remotePlay)
        let wanted = names.map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
        if let named = playable.first(where: { c in wanted.contains { $0.caseInsensitiveCompare(c.name.trimmingCharacters(in: .whitespaces)) == .orderedSame } }) {
            return named
        }
        return playable.count == 1 ? playable[0] : nil
    }
}

/// A value behind a lock, for statics shared across threads.
final class PSLocked<Value>: @unchecked Sendable {
    private let lock = NSLock()
    private var value: Value
    init(_ value: Value) { self.value = value }
    func withLock<T>(_ body: (inout Value) throws -> T) rethrows -> T { try lock.withLock { try body(&value) } }
}
