import DelosCore
import Foundation
import Network

/// The video the client asks for (6.2, 7.2).
public enum PSCodec: Int, Sendable, Codable, CaseIterable {
    case h264 = 1, hevc = 2, hevcHDR = 3
    public var streamingType: Int { rawValue }
    public var launchName: String { self == .h264 ? "avc" : "hevc" }
    public var hdr: Bool { self == .hevcHDR }
}

public struct PSStreamRequest: Sendable, Equatable {
    public var width: Int
    public var height: Int
    public var fps: Int
    public var bitrateKbps: Int
    public var codec: PSCodec
    /// Senkusha's results (6.4): the largest packet from and to the console, the round trip; the spec's fallback without it.
    public var mtuIn: Int
    public var mtuOut: Int
    public var rttMs: Int
    /// Don't fragment on the stream socket: only with measured MTUs (5.1).
    public var dontFragment: Bool
    public var hdr: Bool { codec.hdr }

    public init(width: Int = 1920, height: Int = 1080, fps: Int = 60, bitrateKbps: Int = 50_000, codec: PSCodec = .hevc,
                mtuIn: Int = 1454, mtuOut: Int = 1454, rttMs: Int = 1, dontFragment: Bool = false) {
        self.width = width
        self.height = height
        self.fps = fps
        self.bitrateKbps = bitrateKbps
        self.codec = codec
        self.mtuIn = mtuIn
        self.mtuOut = mtuOut
        self.rttMs = rttMs
        self.dontFragment = dontFragment
    }
}

public enum PSControlError: Error, Sendable, Equatable {
    case timedOut
    case closed
    case invalidResponse(String)
    /// A request DELOS builds lacks what it needs (a programming error caught before it reaches the console).
    case invalidRequest(String)
    case refused(String, status: Int, reason: UInt64?)
}

/// An HTTP-style response the console sends: status, headers (lower-case names), and whatever bytes followed the header.
struct PSHTTPResponse: Sendable {
    let status: Int
    let headers: [String: String]
    let rest: Data

    func header(_ name: String) -> String? { headers[name.lowercased()] }
    var reason: UInt64? {
        guard var text = header("RP-Application-Reason") else { return nil }
        if text.hasPrefix("0x") { text.removeFirst(2) }
        return UInt64(text, radix: 16)
    }

    /// Parses a complete header, retaining binary bytes after its blank line.
    static func parse(_ data: Data) throws -> Self? {
        guard let end = data.range(of: Data([13, 10, 13, 10])) else {
            if data.count > 16384 { throw PSControlError.invalidResponse("response header too long") }
            return nil
        }
        guard end.upperBound - data.startIndex <= 16384 else { throw PSControlError.invalidResponse("response header too long") }
        let lines = latin1(data[..<end.lowerBound]).components(separatedBy: "\r\n")
        let statusLine = Array((lines.first ?? "").utf8)
        guard statusLine.count >= 12, statusLine.starts(with: Array("HTTP/1.".utf8)),
              statusLine[7] == 48 || statusLine[7] == 49, statusLine[8] == 32,
              statusLine[9...11].allSatisfy({ (48...57).contains($0) }),
              let status = Int(String(decoding: statusLine[9...11], as: UTF8.self)) else {
            throw PSControlError.invalidResponse("bad HTTP status line")
        }
        return Self(status: status, headers: fields(lines.dropFirst()), rest: Data(data[end.upperBound...]))
    }

    static func fields(_ lines: some Sequence<String>, lowercase: Bool = true) -> [String: String] {
        var out: [String: String] = [:]
        for line in lines {
            guard let colon = line.firstIndex(of: ":"), colon != line.startIndex else { continue }
            let key = line[..<colon].trimmingCharacters(in: .whitespacesAndNewlines)
            out[lowercase ? key.lowercased() : key] = line[line.index(after: colon)...].trimmingCharacters(in: .whitespacesAndNewlines)
        }
        return out
    }

    static func latin1(_ bytes: some Sequence<UInt8>) -> String {
        String(String.UnicodeScalarView(bytes.map { UnicodeScalar($0) }))
    }
}

/// A single raw TCP or unicast UDP connection. Cancellation and deadlines cancel the underlying connection, waking pending reads.
actor PSNetworkConnection {
    private let connection: NWConnection
    private let queue = DispatchQueue(label: "org.delos.playstation.connection")
    private var buffered = Data()

    init(host: String, port: UInt16, udp: Bool, localPort: UInt16? = nil) {
        let parameters: NWParameters
        if udp {
            parameters = .udp
        } else {
            let options = NWProtocolTCP.Options()
            options.noDelay = true
            parameters = NWParameters(tls: nil, tcp: options)
        }
        if let localPort {
            parameters.requiredLocalEndpoint = .hostPort(host: .ipv4(.any), port: NWEndpoint.Port(rawValue: localPort)!)
        }
        connection = NWConnection(host: NWEndpoint.Host(host), port: NWEndpoint.Port(rawValue: port)!, using: parameters)
    }

    func connect(timeout: Double) async throws {
        let connection = connection
        let queue = queue
        try await Self.withTimeout(timeout) {
            let states = AsyncThrowingStream<Void, Error> { continuation in
                connection.stateUpdateHandler = { state in
                    switch state {
                    case .ready: continuation.yield(()); continuation.finish()
                    case .failed(let error), .waiting(let error): continuation.finish(throwing: error)
                    case .cancelled: continuation.finish(throwing: PSControlError.closed)
                    default: break
                    }
                }
                connection.start(queue: queue)
            }
            try await withTaskCancellationHandler {
                for try await _ in states { return }
                try Task.checkCancellation()
            } onCancel: { connection.cancel() }
        }
    }

    func send(_ data: Data, timeout: Double = 5) async throws {
        let connection = connection
        try await Self.withTimeout(timeout) {
            try await withTaskCancellationHandler {
                try Task.checkCancellation()
                try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
                    connection.send(content: data, completion: .contentProcessed { error in
                        if let error { continuation.resume(throwing: error) } else { continuation.resume() }
                    })
                }
            } onCancel: { connection.cancel() }
        }
    }

    func receiveDatagram(timeout: Double) async throws -> Data {
        let connection = connection
        return try await Self.withTimeout(timeout) {
            try await withTaskCancellationHandler {
                try Task.checkCancellation()
                return try await withCheckedThrowingContinuation { continuation in
                    connection.receiveMessage { data, _, _, error in
                        if let error { continuation.resume(throwing: error) }
                        else { continuation.resume(returning: data ?? Data()) }
                    }
                }
            } onCancel: { connection.cancel() }
        }
    }

    private func receiveTCP(timeout: Double?) async throws -> Data {
        let connection = connection
        return try await Self.withTimeout(timeout) {
            try await withTaskCancellationHandler {
                try Task.checkCancellation()
                return try await withCheckedThrowingContinuation { continuation in
                    connection.receive(minimumIncompleteLength: 1, maximumLength: 65536) { data, _, _, error in
                        if let data, !data.isEmpty { continuation.resume(returning: data) }
                        else { continuation.resume(throwing: error.map { $0 as any Error } ?? PSControlError.closed) }
                    }
                }
            } onCancel: { connection.cancel() }
        }
    }

    func readResponse(timeout: Double) async throws -> PSHTTPResponse {
        let until = ContinuousClock.now.advanced(by: .seconds(timeout))
        while true {
            if let response = try PSHTTPResponse.parse(buffered) {
                buffered = response.rest
                return response
            }
            buffered.append(try await receiveTCP(timeout: Self.seconds(until - .now)))
        }
    }

    func readExactly(_ length: Int, timeout: Double? = nil) async throws -> Data {
        guard length >= 0 else { throw PSControlError.invalidResponse("negative body length") }
        let until = timeout.map { ContinuousClock.now.advanced(by: .seconds($0)) }
        while buffered.count < length {
            buffered.append(try await receiveTCP(timeout: until.map { Self.seconds($0 - .now) }))
        }
        let result = Data(buffered.prefix(length))
        buffered = Data(buffered.dropFirst(length))
        return result
    }

    func close() { connection.cancel(); buffered.removeAll(keepingCapacity: false) }

    static func seconds(_ duration: Duration) -> Double {
        Double(duration.components.seconds) + Double(duration.components.attoseconds) / 1e18
    }

    private static func withTimeout<T: Sendable>(_ seconds: Double?, operation: @escaping @Sendable () async throws -> T) async throws -> T {
        guard let seconds else { return try await operation() }
        guard seconds > 0 else { throw PSControlError.timedOut }
        return try await withThrowingTaskGroup(of: T.self) { group in
            group.addTask(operation: operation)
            group.addTask {
                try await Task.sleep(for: .seconds(seconds))
                throw PSControlError.timedOut
            }
            defer { group.cancelAll() }
            guard let result = try await group.next() else { throw PSControlError.closed }
            return result
        }
    }
}

/// How the ctrl channel reaches the console (PsCtrlTransport of DELOS for Android): TCP on the LAN
/// (``PSTCPControlTransport``), RUDP over the internet (Remote/). Session init is one request and its answer; the ctrl
/// request's answer opens a channel that carries the binary ctrl messages (header ‖ body).
protocol PSControlTransport: Sendable {
    /// host:port for the `Host` headers.
    var hostHeader: String { get }
    /// Extra steps of the local crypt counter right after the ctrl request is built (internet play on a PS5, 9.10).
    var ctrlCounterSkip: UInt64 { get }
    /// Sends the session init request; returns the console's answer (its header).
    func sessionInit(_ request: [UInt8]) async throws -> PSHTTPResponse
    /// Sends the ctrl request; returns the answer, after which the channel stays open.
    func openCtrl(_ request: [UInt8]) async throws -> PSHTTPResponse
    /// Sends one ctrl message.
    func write(_ message: [UInt8]) async throws
    /// The next ctrl message (header ‖ body), or nil when the channel ended.
    func read() async throws -> [UInt8]?
    /// Ends the channel and wakes a pending call.
    func close() async
}

/// The LAN ctrl transport: a TCP connection per request to [port] (9295); the ctrl one is held for the whole session.
actor PSTCPControlTransport: PSControlTransport {
    private let host: String
    private let port: UInt16
    private var connection: PSNetworkConnection?
    private var opening: PSNetworkConnection?
    private var closed = false
    nonisolated let hostHeader: String
    nonisolated var ctrlCounterSkip: UInt64 { 0 }

    init(host: String, port: UInt16) {
        self.host = host
        self.port = port
        hostHeader = "\(host):\(port)"
    }

    private func connect() async throws -> PSNetworkConnection {
        guard !closed else { throw PSControlError.closed }
        let c = PSNetworkConnection(host: host, port: port, udp: false)
        opening = c
        try await c.connect(timeout: 5)
        guard !closed else { await c.close(); throw PSControlError.closed }
        return c
    }

    func sessionInit(_ request: [UInt8]) async throws -> PSHTTPResponse {
        let c = try await connect()
        do {
            try await c.send(Data(request))
            let r = try await c.readResponse(timeout: 5)
            await c.close()
            opening = nil
            return r
        } catch {
            await c.close()
            throw error
        }
    }

    func openCtrl(_ request: [UInt8]) async throws -> PSHTTPResponse {
        let c = try await connect()
        do {
            try await c.send(Data(request))
            let r = try await c.readResponse(timeout: 5)
            opening = nil
            guard !closed else { throw PSControlError.closed }
            if r.status == 200 { connection = c } else { await c.close() }
            return r
        } catch {
            await c.close()
            throw error
        }
    }

    func write(_ message: [UInt8]) async throws {
        guard let connection else { throw PSControlError.closed }
        try await connection.send(Data(message))
    }

    func read() async throws -> [UInt8]? {
        guard let connection else { return nil }
        let header = try await connection.readExactly(8)
        let (_, length) = try PSControlSession.frameHeader(Array(header))
        return Array(header) + Array(try await connection.readExactly(length))
    }

    func close() async {
        closed = true
        let active = connection
        let pending = opening
        connection = nil
        opening = nil
        await active?.close()
        await pending?.close()
    }
}

/// The ctrl channel (4.1–4.5): session init for the nonce, then the ctrl request and its binary messages, over its
/// [transport] (TCP on the LAN, RUDP over the internet). Owns both encryption counters; receiveMessage answers heartbeats
/// and reports other messages.
public actor PSControlSession {
    public struct Message: Sendable, Equatable {
        public let type: UInt16
        public let payload: [UInt8]
    }

    public static let sessionID: UInt16 = 0x0033
    public static let heartbeatRequest: UInt16 = 0x00fe
    public static let heartbeatReply: UInt16 = 0x01fe
    public static let loginPINRequest: UInt16 = 0x0004
    /// The console's login result (byte 0: 0 when it succeeded); a PS5 sends it right after connecting.
    public static let login: UInt16 = 0x0005
    public static let gotoBed: UInt16 = 0x0050
    public static let micToggle: UInt16 = 0x0036
    public static let micConnect: UInt16 = 0x0030
    public static let displayDevices: UInt16 = 0x0910
    public static let enableDualSense: UInt16 = 0x0013
    public static let dualSenseConnect: UInt16 = 0x0011

    private let transport: any PSControlTransport
    public let console: PSRegisteredConsole
    private let codec: PSCodec
    private var crypt: RPCrypt?
    private var localCounter: UInt64 = 0
    private var remoteCounter: UInt64 = 0
    private var receiving = false
    private var started = false
    private var generation: UInt64 = 0
    public private(set) var serverType = -1
    /// The session's RP crypt once ctrl is open (PSSession hands it to the stream).
    var currentCrypt: RPCrypt? { crypt }

    public init(host: String, port: UInt16 = 9295, console: PSRegisteredConsole, codec: PSCodec = .hevc) {
        self.init(transport: PSTCPControlTransport(host: host, port: port), console: console, codec: codec)
    }

    init(transport: any PSControlTransport, console: PSRegisteredConsole, codec: PSCodec = .hevc) {
        self.transport = transport
        self.console = console
        self.codec = codec
    }

    /// Session init then ctrl; returns after the console accepted the ctrl request.
    public func open(did: [UInt8] = PSControlSession.newDID()) async throws {
        guard !started else { throw PSControlError.invalidResponse("session already open") }
        guard did.count == 32, console.morning.count == 16 else { throw PSControlError.invalidResponse("invalid session credentials") }
        started = true
        generation &+= 1
        let current = generation
        let target = console.target
        let host = transport.hostHeader
        do {
            let response = try await transport.sessionInit(Array(Self.initialRequest(hostHeader: host, console: console).utf8))
            guard response.status == 200 else { throw PSControlError.refused("session", status: response.status, reason: response.reason) }
            guard let text = response.header("RP-Nonce"), let nonce = Data(base64Encoded: text), nonce.count == 16 else {
                throw PSControlError.invalidResponse("missing or invalid nonce")
            }
            guard generation == current else { throw PSControlError.closed }
            let crypt = RPCrypt.session(target: target, nonce: Array(nonce), morning: console.morning)
            try await Task.sleep(for: .milliseconds(10))
            guard generation == current else { throw PSControlError.closed }
            let headers = Self.ctrlHeaders(crypt: crypt, registKey: console.registKey, did: did, codec: codec)
            let answer = try await transport.openCtrl(Array(try Self.controlRequest(hostHeader: host, target: target, headers: headers.values).utf8))
            guard answer.status == 200 else { throw PSControlError.refused("ctrl", status: answer.status, reason: answer.reason) }
            guard answer.header("RP-Prohibit") != "1" else { throw PSControlError.invalidResponse("this content cannot be streamed") }
            guard generation == current else { throw PSControlError.closed }
            var remote: UInt64 = 0
            var type = -1
            if let text = answer.header("RP-Server-Type") {
                guard let bytes = Data(base64Encoded: text), let first = crypt.decrypt(0, Array(bytes)).first else {
                    throw PSControlError.invalidResponse("invalid server type")
                }
                type = Int(first)
                remote = 1
            }
            self.crypt = crypt
            localCounter = headers.nextCounter + transport.ctrlCounterSkip
            remoteCounter = remote
            serverType = type
        } catch {
            if generation == current { await transport.close() }
            throw error
        }
    }

    public func send(type: UInt16, payload: [UInt8] = []) async throws {
        guard let crypt else { throw PSControlError.closed }
        let body: [UInt8]
        if payload.isEmpty { body = [] } else {
            body = crypt.encrypt(localCounter, payload)
            localCounter &+= 1
        }
        try await transport.write(Self.frame(type: type, payload: body))
    }

    /// Tells the console that a microphone is connected (MIC_CONNECT) and whether it is muted: a session starts with it muted.
    func connectMicrophone(muted: Bool) async throws {
        try await send(type: Self.micConnect, payload: [0, 0])
        try await setMicrophoneMuted(muted)
    }

    /// Mutes or unmutes this client's microphone at the console (MIC_TOGGLE, 4.5), as chiaki-ng sends it: 1 is muted, 0 is not.
    func setMicrophoneMuted(_ muted: Bool) async throws {
        try await send(type: Self.micToggle, payload: [0, 1, muted ? 1 : 0, 0x59])
    }

    /// Reads one non-heartbeat message. Only one reader may be active; writes can proceed while it awaits the network.
    public func receiveMessage() async throws -> Message {
        guard !receiving else { throw PSControlError.invalidResponse("ctrl already has a reader") }
        guard let crypt else { throw PSControlError.closed }
        let current = generation
        receiving = true
        defer { receiving = false }
        while true {
            guard let message = try await transport.read(), message.count >= 8 else { throw PSControlError.closed }
            let (type, _) = try Self.frameHeader(Array(message.prefix(8)))
            guard generation == current, self.crypt != nil else { throw PSControlError.closed }
            let bytes = Array(message.dropFirst(8))
            let payload: [UInt8]
            if bytes.isEmpty { payload = [] } else {
                payload = crypt.decrypt(remoteCounter, bytes)
                remoteCounter &+= 1
            }
            if type == Self.heartbeatRequest { try await send(type: Self.heartbeatReply) }
            else { return Message(type: type, payload: payload) }
        }
    }

    public func close() async {
        generation &+= 1
        crypt = nil
        serverType = -1
        await transport.close()
    }

    /// A fresh device id: a fixed 10-byte prefix, 16 random bytes, 6 zero bytes (4.3).
    public static func newDID(random: [UInt8] = SecureRandom.bytes(16)) -> [UInt8] {
        precondition(random.count == 16)
        return [0x00, 0x18, 0x00, 0x00, 0x00, 0x07, 0x00, 0x40, 0x00, 0x80] + random + [UInt8](repeating: 0, count: 6)
    }

    /// The registration key NUL-padded to 16 bytes.
    static func registKey16(_ registKey: [UInt8]) -> [UInt8] {
        var result = Array(registKey.prefix(16))
        result.append(contentsOf: repeatElement(0, count: 16 - result.count))
        return result
    }

    /// The hex form of the registration key up to its first NUL, for RP-Registkey (4.1).
    static func registKeyHeader(_ registKey: [UInt8]) -> String { Hex.string(registKey.prefix { $0 != 0 }) }

    /// The encrypted ctrl header values (4.4), in local-counter order; also returns the next counter.
    static func ctrlHeaders(crypt: RPCrypt, registKey: [UInt8], did: [UInt8], codec: PSCodec) -> (values: [(String, String)], nextCounter: UInt64) {
        var out: [(String, String)] = []
        var counter: UInt64 = 0
        func add(_ name: String, _ plain: [UInt8]) {
            out.append((name, Data(crypt.encrypt(counter, plain)).base64EncodedString()))
            counter += 1
        }
        add("RP-Auth", registKey16(registKey))
        add("RP-Did", did)
        add("RP-OSType", Array("Win10.0.0\0".utf8))
        if crypt.target == .ps4v10 || crypt.target.isPS5 { add("RP-StartBitrate", [0, 0, 0, 0]) }
        if crypt.target.isPS5 { add("RP-StreamingType", [UInt8(codec.streamingType), 0, 0, 0]) }
        return (out, counter)
    }

    static func initialRequest(hostHeader host: String, console: PSRegisteredConsole) -> String {
        let target = console.target
        let path = target.isPre10 ? "/sce/rp/session" : target.sessionPrefix + "init"
        return "GET \(path) HTTP/1.1\r\nHost: \(host)\r\nUser-Agent: remoteplay Windows\r\nConnection: close\r\nContent-Length: 0\r\n" +
            "RP-Registkey: \(registKeyHeader(console.registKey))\r\nRp-Version: \(target.rpVersion)\r\n\r\n"
    }

    /// The ctrl request with the encrypted values of ``ctrlHeaders(crypt:registKey:did:codec:)``. Throws
    /// ``PSControlError/invalidRequest(_:)`` when RP-Auth, RP-Did or RP-OSType is missing or a header comes twice.
    static func controlRequest(hostHeader host: String, target: PSTarget, headers: [(String, String)]) throws -> String {
        var values: [String: String] = [:]
        for (name, value) in headers {
            guard values.updateValue(value, forKey: name) == nil else { throw PSControlError.invalidRequest("\(name) twice") }
        }
        func required(_ name: String) throws -> String {
            guard let value = values[name] else { throw PSControlError.invalidRequest("missing \(name)") }
            return value
        }
        let path = target.isPre10 ? "/sce/rp/session/ctrl" : target.sessionPrefix + "ctrl"
        var head = "GET \(path) HTTP/1.1\r\nHost: \(host)\r\nUser-Agent: remoteplay Windows\r\nConnection: keep-alive\r\nContent-Length: 0\r\n"
        head += "RP-Auth: \(try required("RP-Auth"))\r\nRP-Version: \(target.rpVersion)\r\nRP-Did: \(try required("RP-Did"))\r\nRP-ControllerType: 3\r\nRP-ClientType: 11\r\n"
        head += "RP-OSType: \(try required("RP-OSType"))\r\nRP-ConPath: 1\r\n"
        if target.isPS5 { head += "RP-PadProcNo: 3\r\n" }
        for name in ["RP-StartBitrate", "RP-StreamingType"] {
            if let value = values[name] { head += "\(name): \(value)\r\n" }
        }
        return head + "\r\n"
    }

    static func launchSpecJSON(target: PSTarget, request: PSStreamRequest, handshakeKey: [UInt8]) -> String {
        let gameSpec = "{\"model\":\"bravia_tv\",\"platform\":\"android\",\"audioChannels\":\"5.1\",\"language\":\"sp\",\"acceptButton\":\"X\"," +
            "\"connectedControllers\":[\"xinput\",\"ds3\",\"ds4\"],\"yuvCoefficient\":\"bt601\",\"videoEncoderProfile\":\"hw4.1\"," +
            "\"audioEncoderProfile\":\"audio1\"" + (target.isPS5 ? ",\"adaptiveStreamMode\": \"resize\"" : "") + "}"
        var json = "{\"sessionId\":\"sessionId4321\","
        json += "\"streamResolutions\":[{\"resolution\":{\"width\":\(request.width),\"height\":\(request.height)},\"maxFps\":\(request.fps),\"score\":10}],"
        json += "\"network\":{\"bwKbpsSent\":\(request.bitrateKbps),\"bwLoss\":0.001000,\"mtu\":\(request.mtuIn),\"rtt\":\(request.rttMs),\"ports\":[53,2053]},"
        json += "\"slotId\":1,"
        json += "\"appSpecification\":{\"minFps\":30,\"minBandwidth\":0,\"extTitleId\":\"ps3\",\"version\":1,\"timeLimit\":1,\"startTimeout\":100,\"afkTimeout\":100,\"afkTimeoutDisconnect\":100},"
        json += "\"konan\":{\"ps3AccessToken\":\"accessToken\",\"ps3RefreshToken\":\"refreshToken\"},"
        json += "\"requestGameSpecification\":\(gameSpec),"
        json += "\"userProfile\":{\"onlineId\":\"psnId\",\"npId\":\"npId\",\"region\":\"US\",\"languagesUsed\":[\"en\",\"jp\"]},"
        if target.isPS5 { json += "\"videoCodec\":\"\(request.codec.launchName)\",\"dynamicRange\":\"\(request.hdr ? "HDR" : "SDR")\"," }
        return json + "\"handshakeKey\":\"\(Data(handshakeKey).base64EncodedString())\"}"
    }

    /// The launch spec as BIG carries it (6.2): JSON ‖ NUL XOR the RP-crypt keystream of zeros at counter 0, base64.
    static func launchSpecEncrypted(crypt: RPCrypt, json: String) -> String {
        var plain = Array(json.utf8) + [0]
        let keystream = crypt.encrypt(0, [UInt8](repeating: 0, count: plain.count))
        for i in plain.indices { plain[i] ^= keystream[i] }
        return Data(plain).base64EncodedString()
    }

    static func big(target: PSTarget, sessionKey: String, launchSpec: String, ecdh: PSECDH, handshakeKey: [UInt8]) -> [UInt8] {
        let payload = PSProtoWriter().uint(1, UInt64(target.takionVersion)).string(2, sessionKey).string(3, launchSpec)
            .bytes(4, [0, 0, 0, 0]).bytes(5, ecdh.publicKey).bytes(6, ecdh.signature(handshakeKey: handshakeKey))
        return PSProtoWriter().uint(1, PSMsg.big).message(2, payload).toByteArray()
    }

    static func frame(type: UInt16, payload: [UInt8]) -> [UInt8] {
        let length = UInt32(payload.count)
        return [UInt8(truncatingIfNeeded: length >> 24), UInt8(truncatingIfNeeded: length >> 16),
                UInt8(truncatingIfNeeded: length >> 8), UInt8(truncatingIfNeeded: length),
                UInt8(truncatingIfNeeded: type >> 8), UInt8(truncatingIfNeeded: type), 0, 0] + payload
    }

    static func frameHeader(_ header: [UInt8]) throws -> (type: UInt16, length: Int) {
        guard header.count == 8 else { throw PSControlError.invalidResponse("truncated ctrl header") }
        let length = header.prefix(4).reduce(UInt32(0)) { ($0 << 8) | UInt32($1) }
        guard length <= Int32.max else { throw PSControlError.invalidResponse("negative ctrl length") }
        return (UInt16(header[4]) << 8 | UInt16(header[5]), Int(length))
    }

    /// The session id payload: byte 0 is a marker, then the ASCII id (4.5).
    public static func sessionID(payload: [UInt8]) -> String {
        String(decoding: payload.dropFirst().reversed().drop(while: { $0 == 0 }).reversed(), as: UTF8.self)
    }
}
