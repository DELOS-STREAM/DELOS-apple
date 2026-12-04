import Darwin
import Foundation
import Security

/// One nearby browser may submit a SteamGridDB key (`PhoneKeyReceiver` of DELOS for Android, PhoneKeyReceiver.kt). The
/// screen owns and closes this session: a plain HTTP server on one site-local IPv4 address and a port the system picks.
/// Only the exact path with its random token is served, the Host must match, a cross-site form post is refused, and it
/// stops on ``close()``, after five minutes, or after the first key SteamGridDB accepts.
final class PhoneKeyReceiver: @unchecked Sendable {
    enum State: Equatable, Sendable { case checking, rejected, saved, expired }
    enum Page: Equatable, Sendable { case form, rejected, saved }

    /// How long the page lives (LIFETIME_MS).
    static let lifetimeMs: UInt64 = 300_000
    /// Connections served at once; a phone browser opens several (speculative ones stay idle), each on its own thread.
    static let maxClients = 8
    static let maxKeyBytes = 256
    static let maxFormBytes = 4 + maxKeyBytes * 3
    /// 48 random bits: eight URL characters, so the address fits on one line of the TV screen. A guess costs one LAN
    /// request and the page lives five minutes, far too short to try a meaningful share of 2^48 tokens.
    static let tokenBytes = 6

    typealias Clock = @Sendable () -> UInt64
    /// Runs the second argument after the first (milliseconds); returns what cancels it.
    typealias Schedule = @Sendable (UInt64, @escaping @Sendable () -> Void) -> @Sendable () -> Void

    static let monotonicMs: Clock = { DispatchTime.now().uptimeNanoseconds / 1_000_000 }

    let url: String
    /// When the page closes (``Clock`` milliseconds).
    let endsAt: UInt64
    private let listener: Int32
    private let path: String
    private let host: String
    private let origin: String
    private let page: @Sendable (Page) -> String
    private let validate: @Sendable (String) async -> Bool
    private let save: @Sendable (String) -> Void
    private let onState: @Sendable (State) -> Void
    private let clock: Clock
    private let lock = NSLock()
    /// Connections being served.
    private var clients = Set<Int32>()
    private var closed = false
    private var successful = false
    private var cancelTimeout: (@Sendable () -> Void)?

    private init(listener: Int32, host: String, path: String, page: @escaping @Sendable (Page) -> String,
                 validate: @escaping @Sendable (String) async -> Bool, save: @escaping @Sendable (String) -> Void,
                 onState: @escaping @Sendable (State) -> Void, clock: @escaping Clock) {
        self.listener = listener
        self.host = host
        self.path = path
        self.page = page
        self.validate = validate
        self.save = save
        self.onState = onState
        self.clock = clock
        url = "http://\(host)\(path)"
        origin = "http://\(host)"
        endsAt = clock() + Self.lifetimeMs
    }

    func close() { finish(expired: false) }

    private func finish(expired: Bool) {
        lock.withLock {
            guard !closed else { return }
            closed = true
            // The accept loop closes the listener on its next turn; a client waiting for its request is woken here
            for client in clients { shutdown(client, SHUT_RDWR) }
            cancelTimeout?()
            if expired && !successful { onState(.expired) }
        }
    }

    // MARK: Serving

    /// Accepts connections until the session closes or a key is saved, then closes the listener.
    private func serve() {
        var failed = false
        var poller = pollfd(fd: listener, events: Int16(POLLIN), revents: 0)
        while true {
            let ready = poll(&poller, 1, 100)
            // After a saved key the listener is closed on purpose: the connection that sent it still gets its reply
            if lock.withLock({ closed || successful }) { break }
            if ready < 0 {
                if errno == EINTR { continue }
                failed = true
                break
            }
            if ready == 0 { continue }
            let client = accept(listener, nil, nil)
            if client < 0 {
                if errno == EAGAIN || errno == EWOULDBLOCK || errno == EINTR || errno == ECONNABORTED { continue }
                failed = true
                break
            }
            let admitted = lock.withLock { () -> Bool in
                guard !closed, clients.count < Self.maxClients else { return false }
                clients.insert(client)
                return true
            }
            guard admitted else { Darwin.close(client); continue }
            let thread = Thread { [self] in
                handle(client)
                lock.withLock { _ = clients.remove(client) }
                Darwin.close(client)
            }
            thread.name = "PhoneKeyClient"
            thread.start()
        }
        Darwin.close(listener)
        if failed { finish(expired: true) }
    }

    private func handle(_ socket: Int32) {
        var timeout = timeval(tv_sec: 2, tv_usec: 0)
        setsockopt(socket, SOL_SOCKET, SO_RCVTIMEO, &timeout, socklen_t(MemoryLayout<timeval>.size))
        var on: Int32 = 1
        setsockopt(socket, SOL_SOCKET, SO_NOSIGPIPE, &on, socklen_t(MemoryLayout<Int32>.size))
        // Blocking reads: the listener is non-blocking and an accepted socket inherits that
        _ = fcntl(socket, F_SETFL, fcntl(socket, F_GETFL) & ~O_NONBLOCK)
        var input = RequestInput(socket: socket, deadline: clock() + 3_000, clock: clock)
        guard let request = input.line()?.split(separator: " ", omittingEmptySubsequences: false).map(String.init) else { return }
        guard request.count == 3, request[1] == path, request[0] == "GET" || request[0] == "POST" else {
            reply(socket, "404 Not Found")
            return
        }
        var headers: [String: String] = [:]
        while true {
            guard let text = input.line() else { return }
            if text.isEmpty { break }
            guard let colon = text.firstIndex(of: ":"), colon > text.startIndex else { return }
            let name = text[..<colon].lowercased()
            let value = text[text.index(after: colon)...].trimmingCharacters(in: .whitespaces)
            if headers.updateValue(value, forKey: name) != nil { return }
        }
        if headers["host"] != host || headers["origin"].map({ $0 != origin }) == true || headers["sec-fetch-site"] == "cross-site" {
            reply(socket, "404 Not Found")
            return
        }
        if request[0] == "GET" {
            reply(socket, "200 OK", page(.form))
            return
        }
        let statusOnly = headers["accept"] == "application/json"
        let type = headers["content-type"].map { String($0.split(separator: ";", maxSplits: 1, omittingEmptySubsequences: false)[0]) }
        guard let length = headers["content-length"].flatMap({ Int($0) }), (1...Self.maxFormBytes).contains(length),
              headers["transfer-encoding"] == nil, type == "application/x-www-form-urlencoded" else {
            reject(socket, statusOnly: statusOnly)
            return
        }
        guard let body = input.bytes(length) else { return }
        guard let key = Self.decodeKey(body) else {
            reject(socket, statusOnly: statusOnly)
            return
        }
        let checking = lock.withLock { () -> Bool in
            guard !closed, !successful, clock() < endsAt else { return false }
            onState(.checking)
            return true
        }
        guard checking else { return }
        let valid = Self.wait(for: validate, key)
        let outcome = lock.withLock { () -> Bool? in
            // Two phones (or two taps) may send at once: only the first valid key is kept
            guard !closed, !successful, clock() < endsAt else { return nil }
            if valid {
                save(key)
                successful = true
                onState(.saved)
            }
            return valid
        }
        guard let outcome else { return }
        if outcome { reply(socket, "200 OK", statusOnly ? "" : page(.saved)) } else { reject(socket, statusOnly: statusOnly) }
    }

    private func reject(_ socket: Int32, statusOnly: Bool) {
        lock.withLock { if !closed { onState(.rejected) } }
        reply(socket, "400 Bad Request", statusOnly ? "" : page(.rejected))
    }

    private func reply(_ socket: Int32, _ status: String, _ html: String = "") {
        let body = Array(html.utf8)
        let head = "HTTP/1.1 \(status)\r\nContent-Type: text/html; charset=utf-8\r\n" +
            "Content-Length: \(body.count)\r\nConnection: close\r\nCache-Control: no-store\r\n" +
            "Referrer-Policy: no-referrer\r\nX-Content-Type-Options: nosniff\r\n" +
            "Content-Security-Policy: default-src 'none'; script-src \(PhoneKeyScript.cspSource); connect-src 'self'; font-src data:; " +
            "style-src 'unsafe-inline'; form-action 'self'; base-uri 'none'; frame-ancestors 'none'\r\n\r\n"
        Self.send(socket, Array(head.utf8) + body)
    }

    private static func send(_ socket: Int32, _ bytes: [UInt8]) {
        var sent = 0
        while sent < bytes.count {
            let count = bytes[sent...].withUnsafeBytes { Darwin.send(socket, $0.baseAddress, $0.count, 0) }
            if count <= 0 { return }
            sent += count
        }
    }

    /// The validation is asynchronous (SteamGridDB over HTTPS); the client's own thread waits for it.
    private static func wait(for validate: @escaping @Sendable (String) async -> Bool, _ key: String) -> Bool {
        final class Result: @unchecked Sendable { var valid = false }
        let result = Result()
        let done = DispatchSemaphore(value: 0)
        Task.detached {
            result.valid = await validate(key)
            done.signal()
        }
        done.wait()
        return result.valid
    }

    // MARK: Form

    /// The key of a form body `key=…`: URL-decoded, at most ``maxKeyBytes``, trimmed, letters and digits only; nil for
    /// anything else.
    static func decodeKey(_ body: [UInt8]) -> String? {
        guard let form = String(bytes: body, encoding: .ascii), form.hasPrefix("key="), !form.contains("&"),
              form.utf8.count <= maxFormBytes,
              let decoded = form.dropFirst(4).replacingOccurrences(of: "+", with: " ").removingPercentEncoding,
              decoded.utf8.count <= maxKeyBytes else { return nil }
        // Java's String.trim: every character up to the space
        let key = decoded.trimmingCharacters(in: CharacterSet(charactersIn: "\u{0}"..."\u{20}"))
        guard !key.isEmpty, key.unicodeScalars.allSatisfy({ ("A"..."Z").contains($0) || ("a"..."z").contains($0) || ("0"..."9").contains($0) })
        else { return nil }
        return key
    }

    // MARK: Opening

    enum OpenError: Error { case socket(Int32) }

    /// A session on the site-local IPv4 address [address] ("192.168.1.20"), on a port the system picks.
    static func open(address: String, page: @escaping @Sendable (Page) -> String, validate: @escaping @Sendable (String) async -> Bool,
                     save: @escaping @Sendable (String) -> Void, onState: @escaping @Sendable (State) -> Void) throws -> PhoneKeyReceiver {
        guard PhoneKeyNetwork.isSiteLocal(address) else { throw OpenError.socket(EADDRNOTAVAIL) }
        return try start(address: address, page: page, validate: validate, save: save, onState: onState)
    }

    /// Binds [address] and starts serving; production binds a site-local address through ``open``, tests use loopback.
    static func start(address: String, page: @escaping @Sendable (Page) -> String, validate: @escaping @Sendable (String) async -> Bool,
                      save: @escaping @Sendable (String) -> Void, onState: @escaping @Sendable (State) -> Void,
                      clock: @escaping Clock = monotonicMs, schedule: Schedule = scheduleTimeout) throws -> PhoneKeyReceiver {
        let socket = Darwin.socket(AF_INET, SOCK_STREAM, 0)
        guard socket >= 0 else { throw OpenError.socket(errno) }
        var bound = sockaddr_in()
        bound.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
        bound.sin_family = sa_family_t(AF_INET)
        bound.sin_port = 0
        guard inet_pton(AF_INET, address, &bound.sin_addr) == 1 else { Darwin.close(socket); throw OpenError.socket(EINVAL) }
        let ok = withUnsafePointer(to: &bound) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { bind(socket, $0, socklen_t(MemoryLayout<sockaddr_in>.size)) }
        } == 0 && listen(socket, 4) == 0
        var local = sockaddr_in()
        var length = socklen_t(MemoryLayout<sockaddr_in>.size)
        let named = withUnsafeMutablePointer(to: &local) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { getsockname(socket, $0, &length) }
        } == 0
        guard ok, named else {
            let error = errno
            Darwin.close(socket)
            throw OpenError.socket(error)
        }
        _ = fcntl(socket, F_SETFL, fcntl(socket, F_GETFL) | O_NONBLOCK)
        var token = [UInt8](repeating: 0, count: tokenBytes)
        guard SecRandomCopyBytes(kSecRandomDefault, token.count, &token) == errSecSuccess else {
            Darwin.close(socket)
            throw OpenError.socket(EIO)
        }
        let receiver = PhoneKeyReceiver(
            listener: socket, host: "\(address):\(UInt16(bigEndian: local.sin_port))", path: "/" + base64URL(token),
            page: page, validate: validate, save: save, onState: onState, clock: clock)
        receiver.lock.withLock { receiver.cancelTimeout = schedule(lifetimeMs) { [weak receiver] in receiver?.finish(expired: true) } }
        let thread = Thread { receiver.serve() }
        thread.name = "PhoneKeyReceiver"
        thread.start()
        return receiver
    }

    static func base64URL(_ bytes: [UInt8]) -> String {
        Data(bytes).base64EncodedString().replacingOccurrences(of: "+", with: "-").replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: "=", with: "")
    }

    static let scheduleTimeout: Schedule = { delay, expire in
        let timer = DispatchSource.makeTimerSource(queue: .global())
        timer.setEventHandler(handler: expire)
        timer.schedule(deadline: .now() + .milliseconds(Int(delay)))
        timer.resume()
        return { timer.cancel() }
    }
}

/// A request's bytes, read in chunks: lines up to a budget of 8192 bytes and the body, all within the deadline.
private struct RequestInput {
    let socket: Int32
    let deadline: UInt64
    let clock: PhoneKeyReceiver.Clock
    private var budget = 8192
    private var buffer: [UInt8] = []
    private var index = 0

    init(socket: Int32, deadline: UInt64, clock: @escaping PhoneKeyReceiver.Clock) {
        self.socket = socket
        self.deadline = deadline
        self.clock = clock
    }

    private mutating func byte() -> UInt8? {
        if index == buffer.count {
            guard clock() < deadline else { return nil }
            var chunk = [UInt8](repeating: 0, count: 1024)
            let count = recv(socket, &chunk, chunk.count, 0)
            guard count > 0 else { return nil }
            buffer = Array(chunk[0..<count])
            index = 0
        }
        defer { index += 1 }
        return buffer[index]
    }

    /// One line without its CR LF (Latin-1, as the bytes come); nil past the budget, the deadline or the end.
    mutating func line() -> String? {
        var out: [UInt8] = []
        while budget > 0, clock() < deadline {
            budget -= 1
            guard let b = byte() else { return nil }
            if b == 10 {
                if out.last == 13 { out.removeLast() }
                return String(bytes: out, encoding: .isoLatin1)
            }
            out.append(b)
        }
        return nil
    }

    mutating func bytes(_ count: Int) -> [UInt8]? {
        var out: [UInt8] = []
        out.reserveCapacity(count)
        while out.count < count, clock() < deadline {
            guard let b = byte() else { return nil }
            out.append(b)
        }
        return out.count == count ? out : nil
    }
}
