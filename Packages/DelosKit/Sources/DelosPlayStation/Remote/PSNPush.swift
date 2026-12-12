import DelosCore
import Foundation

/// One push notification (9.4): its `dataType` and the whole JSON.
struct PSNNotification: @unchecked Sendable {
    static let sessionCreated = "psn:sessionManager:sys:remotePlaySession:created"
    static let memberCreated = "psn:sessionManager:sys:rps:members:created"
    static let customData1 = "psn:sessionManager:sys:rps:customData1:updated"
    static let sessionMessage = "psn:sessionManager:sys:rps:sessionMessage:created"
    static let memberDeleted = "psn:sessionManager:sys:rps:members:deleted"
    static let sessionDeleted = "psn:sessionManager:sys:remotePlaySession:deleted"

    let dataType: String
    let json: [String: Any]

    /// The value at a JSON pointer such as `/body/data/customData1`, as text; nil when absent.
    func text(_ pointer: String) -> String? { PSJSON.string(at(pointer)) }

    func at(_ pointer: String) -> Any? {
        var e: Any = json
        for part in pointer.split(separator: "/") {
            if let o = e as? [String: Any] {
                guard let next = o[String(part)] else { return nil }
                e = next
            } else if let a = e as? [Any] {
                guard let i = Int(part), i < a.count else { return nil }
                e = a[i]
            } else { return nil }
        }
        return e
    }

    static func parse(_ text: String) -> PSNNotification? {
        guard let o = PSJSON.parse(text) as? [String: Any], let type = o["dataType"] as? String else { return nil }
        return PSNNotification(dataType: type, json: o)
    }
}

/// The signalling channel a hole punch talks through (PSN session messages, 9.6).
protocol PSNSignal: Sendable {
    func send(_ message: PSNSessionMessage) throws
    /// The first unconsumed console message [wanted] accepts, consumed; throws after [timeoutMs].
    func message(timeoutMs: Int, what: String, wanted: (PSNSessionMessage) -> Bool) throws -> PSNSessionMessage
}

/// Where the RESULT replies run: never on the push socket's reader, so a slow PSN call does not hold up what comes behind it.
protocol PSNReplies: Sendable {
    func execute(_ work: @escaping @Sendable () -> Void)
}

/// One serial queue with at most ``capacity`` replies waiting; more drop the oldest (the console sends its message again).
final class PSNReplyQueue: PSNReplies, @unchecked Sendable {
    static let capacity = 16
    private let lock = NSLock()
    private var waiting: [@Sendable () -> Void] = []
    private var running = false
    private let queue = DispatchQueue(label: "delos.psn.result")

    func execute(_ work: @escaping @Sendable () -> Void) {
        let start = lock.withLock { () -> Bool in
            if waiting.count >= Self.capacity { waiting.removeFirst() }
            waiting.append(work)
            defer { running = true }
            return !running
        }
        if start { queue.async { self.drain() } }
    }

    private func drain() {
        while let next = lock.withLock({ () -> (@Sendable () -> Void)? in
            if waiting.isEmpty { running = false; return nil }
            return waiting.removeFirst()
        }) { next() }
    }
}

/// The notifications queue behind the push WebSocket (9.4 step 5) and the signalling over it (9.6; PsnNotifications of
/// DELOS for Android): steps wait for the kinds they need; console OFFERs and ACCEPTs get their RESULT as they arrive,
/// re-sends included, and re-sends are not handed out twice. [sendMessage] sends a session message through PSN; the RESULTs
/// go out on [replies].
final class PSNNotifications: PSNSignal, @unchecked Sendable {
    /// Unread notifications or messages kept at most.
    static let maxQueued = 64
    private static let logLines = 40

    private let sendMessage: @Sendable (PSNSessionMessage) throws -> Void
    private let replies: any PSNReplies
    private let condition = NSCondition()
    private var queue: [PSNNotification] = []
    private var messages: [PSNSessionMessage] = []
    private var seen = Set<String>()
    private var failure: String?
    private var cancelled: String?
    private var logged = 0

    init(sendMessage: @escaping @Sendable (PSNSessionMessage) throws -> Void, replies: any PSNReplies = PSNReplyQueue()) {
        self.sendMessage = sendMessage
        self.replies = replies
    }

    func deliver(_ text: String) {
        guard let n = PSNNotification.parse(text) else { return }
        // Kinds only (no ids, no bodies), bounded: which notifications came is what a failed wait needs (rule K5)
        let log = condition.withLock { defer { logged += 1 }; return logged < Self.logLines }
        if log { DiagLog.i("PsnPush", "notification \(Self.kind(n.dataType))") }
        if n.dataType == PSNNotification.sessionMessage {
            guard let m = n.text("/body/data/sessionMessage/payload").flatMap(PSNSessionMessage.parse) else { return }
            if m.action == PSNSessionMessage.offer || m.action == PSNSessionMessage.accept {
                let first = condition.withLock { seen.insert("\(m.action)/\(m.reqID)/\(m.sid)").inserted }
                let result = PSNSessionMessage(action: PSNSessionMessage.result, reqID: m.reqID)
                let send = sendMessage
                replies.execute {
                    do { try send(result) } catch { DiagLog.w("PsnPush", "RESULT: \(error)") }
                }
                if !first { return }
            }
            condition.withLock { Self.add(&messages, m); condition.broadcast() }
            return
        }
        condition.withLock { Self.add(&queue, n); condition.broadcast() }
    }

    static func kind(_ dataType: String) -> String {
        dataType.range(of: "sys:").map { String(dataType[$0.upperBound...]) } ?? dataType
    }

    /// Keeps at most ``maxQueued`` unread entries: the oldest go first (a step waits only for recent ones).
    private static func add<T>(_ list: inout [T], _ item: T) {
        if list.count >= maxQueued { list.removeFirst() }
        list.append(item)
    }

    /// The push connection failed: every waiting step fails too.
    func fail(_ reason: String) { condition.withLock { failure = reason; condition.broadcast() } }

    /// A new push connection is being made: an earlier one's failure no longer counts.
    func reset() { condition.withLock { failure = nil } }

    /// The session is being closed: every wait fails now, except those made with `afterCancel` (leaving the session).
    func cancel(_ reason: String) { condition.withLock { cancelled = reason; condition.broadcast() } }

    private func take<T>(_ list: ReferenceWritableKeyPath<PSNNotifications, [T]>, timeoutMs: Int, what: String, afterCancel: Bool,
                         wanted: (T) -> Bool) throws -> T {
        condition.lock()
        defer { condition.unlock() }
        let until = Date().addingTimeInterval(Double(timeoutMs) / 1000)
        while true {
            if let i = self[keyPath: list].firstIndex(where: wanted) { return self[keyPath: list].remove(at: i) }
            if let failure { throw PSRemoteError.remote(.psnUnreachable, "PSN push: \(failure)") }
            if !afterCancel, let cancelled { throw PSRemoteError.failed(cancelled) }
            if Date() >= until {
                DiagLog.i("PsnPush", "waited \(timeoutMs / 1000) s for \(what); queued: \(queue.map { Self.kind($0.dataType) })")
                throw PSRemoteError.timeout("PSN: no \(what) in time")
            }
            condition.wait(until: until)
        }
    }

    /// The first notification of one of [dataTypes] that [wanted] accepts, taken out of the queue.
    func notification(_ dataTypes: Set<String>, timeoutMs: Int, what: String, afterCancel: Bool = false,
               wanted: (PSNNotification) -> Bool = { _ in true }) throws -> PSNNotification {
        try take(\.queue, timeoutMs: timeoutMs, what: what, afterCancel: afterCancel) { dataTypes.contains($0.dataType) && wanted($0) }
    }

    /// The first notification of [dataType] that [wanted] accepts, taken out of the queue.
    func notification(_ dataType: String, timeoutMs: Int, what: String, wanted: (PSNNotification) -> Bool = { _ in true }) throws -> PSNNotification {
        try notification([dataType], timeoutMs: timeoutMs, what: what, wanted: wanted)
    }

    func send(_ message: PSNSessionMessage) throws { try sendMessage(message) }

    func message(timeoutMs: Int, what: String, wanted: (PSNSessionMessage) -> Bool) throws -> PSNSessionMessage {
        try take(\.messages, timeoutMs: timeoutMs, what: what, afterCancel: false, wanted: wanted)
    }
}

/// The push WebSocket (9.4 step 2): every frame goes to [notifications].
final class PSNPush: NSObject, URLSessionWebSocketDelegate, @unchecked Sendable {
    private static let openSeconds = 20.0
    private let notifications: PSNNotifications
    private let opened = NSCondition()
    private var task: URLSessionWebSocketTask?
    private var session: URLSession?
    private var open = false
    private var error: String?

    init(notifications: PSNNotifications) { self.notifications = notifications }

    /// Opens `wss://[fqdn]/np/pushNotification` and waits for the handshake. No pings: PSN's push server answers late on a
    /// mobile link, and the socket stays open, idle, for the whole stream (leaving the session at its end waits for PSN's
    /// notification on it); the server keeps it alive itself (X-PSN-KEEP-ALIVE-STATUS-TYPE).
    func connect(fqdn: String, token: String, url: URL? = nil) throws {
        var request = URLRequest(url: url ?? URL(string: "wss://\(fqdn)/np/pushNotification")!)
        for (name, value) in [("Authorization", "Bearer \(token)"), ("Sec-WebSocket-Protocol", "np-pushpacket"),
                              ("User-Agent", "WebSocket++/0.8.2"), ("X-PSN-APP-TYPE", "REMOTE_PLAY"), ("X-PSN-APP-VER", "RemotePlay/1.0"),
                              ("X-PSN-KEEP-ALIVE-STATUS-TYPE", "3"), ("X-PSN-OS-VER", "Windows/10.0"), ("X-PSN-PROTOCOL-VERSION", "2.1"),
                              ("X-PSN-RECONNECTION", "false")] {
            request.setValue(value, forHTTPHeaderField: name)
        }
        notifications.reset()
        let configuration = URLSessionConfiguration.ephemeral
        configuration.timeoutIntervalForRequest = Self.openSeconds
        configuration.timeoutIntervalForResource = 7 * 24 * 3600
        let session = URLSession(configuration: configuration, delegate: self, delegateQueue: nil)
        let task = session.webSocketTask(with: request)
        opened.withLock {
            open = false
            error = nil
            self.session = session
            self.task = task
        }
        task.resume()
        receive(task)
        let isOpen = opened.withLock { () -> Bool in
            let until = Date().addingTimeInterval(Self.openSeconds)
            while !open, error == nil, self.task != nil, Date() < until { opened.wait(until: until) }
            return open
        }
        if !isOpen {
            let reason = opened.withLock { error } ?? "no answer in \(Int(Self.openSeconds)) s"
            close()
            throw PSRemoteError.failed("PSN push: \(reason)")
        }
    }

    private func receive(_ task: URLSessionWebSocketTask) {
        task.receive { [weak self] result in
            guard let self else { return }
            switch result {
            case .success(.string(let text)): notifications.deliver(text)
            case .success(.data(let data)): notifications.deliver(String(decoding: data, as: UTF8.self))
            case .success: break
            case .failure(let e):
                if opened.withLock({ self.task === task }) { notifications.fail("failure (\((e as NSError).code))") }
                return
            }
            receive(task)
        }
    }

    func urlSession(_ session: URLSession, webSocketTask: URLSessionWebSocketTask, didOpenWithProtocol protocol: String?) {
        DiagLog.i("PsnPush", "push open (protocol \(`protocol` ?? "none"))")
        opened.withLock { open = true; opened.broadcast() }
    }

    func urlSession(_ session: URLSession, webSocketTask: URLSessionWebSocketTask, didCloseWith closeCode: URLSessionWebSocketTask.CloseCode,
                    reason: Data?) {
        if opened.withLock({ task === webSocketTask }) { notifications.fail("closed (\(closeCode.rawValue))") }
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: (any Error)?) {
        guard let error else { return }
        let status = (task.response as? HTTPURLResponse)?.statusCode
        DiagLog.w("PsnPush", "push failure (HTTP \(status.map(String.init) ?? "none")): \((error as NSError).code)")
        let current = opened.withLock { () -> Bool in
            self.error = [status.map { "HTTP \($0)" }, "\((error as NSError).domain) \((error as NSError).code)"].compactMap { $0 }.joined(separator: " ")
            opened.broadcast()
            return self.task === task
        }
        if current { notifications.fail("failure") }
    }

    /// Closes the socket; one still in its handshake is cancelled and its ``connect(fqdn:token:url:)`` returns at once.
    func close() {
        let (task, session, wasOpen) = opened.withLock { () -> (URLSessionWebSocketTask?, URLSession?, Bool) in
            defer { self.task = nil; self.session = nil; opened.broadcast() }
            return (self.task, self.session, open)
        }
        if wasOpen { task?.cancel(with: .normalClosure, reason: nil) } else { task?.cancel() }
        session?.invalidateAndCancel()
    }
}
