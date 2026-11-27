import Foundation

/// One PlayStation streaming session: wake, ctrl, session id, then the Takion stream (PsConnection.openSession of DELOS for
/// Android). The stream itself (`stream`) takes controller input and keyframe requests; ctrl carries rest mode and the
/// microphone switch.
public actor PSSession {
    public enum Failure: Error, Sendable {
        /// The console did not open a ctrl session (asleep, off, another device streams, wrong network).
        case noSession(String)
        /// The ctrl session opened, but no session id came: a console just waking is tried again by the caller.
        case noSessionID
        case stream(String)
    }

    public let host: String
    public let console: PSRegisteredConsole
    private var control: PSControlSession?
    private var reader: Task<Void, Never>?
    public private(set) var stream: PSStream?

    public init(host: String, console: PSRegisteredConsole) {
        self.host = host
        self.console = console
    }

    /// Opens ctrl (retried `ctrlTries` times, 2 s apart, with a wake before each), waits for the session id and starts the
    /// stream with `request` (Senkusha's results already in it). `opened` runs once the session id is there (the loader's next
    /// line). Throws ``Failure``.
    public func start(request: PSStreamRequest, options: PSStream.Options, listener: any PSStreamListener, ctrlTries: Int = 15,
                      opened: @Sendable () async -> Void = {}) async throws {
        let discovery = PSDiscovery()
        var lastError = "no answer"
        var session: PSControlSession?
        for attempt in 0..<ctrlTries where session == nil {
            try Task.checkCancellation()
            try? await discovery.wake(host: host, ps5: console.target.isPS5, registKey: console.registKey)
            let candidate = PSControlSession(host: host, console: console, codec: request.codec)
            do {
                try await candidate.open()
                session = candidate
            } catch {
                lastError = "\(error)"
                await candidate.close()
                if attempt + 1 < ctrlTries { try await Task.sleep(for: .seconds(2)) }
            }
        }
        guard let session else { throw Failure.noSession(lastError) }
        control = session
        let id = try await sessionID(session)
        // The microphone switch twice and the display devices, as the console's own client does before the stream (4.5)
        try? await session.send(type: PSControlSession.micToggle, payload: [0, 1, 1, 0x59])
        try? await session.send(type: PSControlSession.micToggle, payload: [0, 1, 1, 0x59])
        try? await session.send(type: PSControlSession.displayDevices, payload: [0, 0, 0, 0])
        await opened()
        guard let crypt = await session.sessionCrypt else { throw Failure.noSession("ctrl closed") }
        // The network test (6.4) once per console while the app runs; a reconnect reuses it
        let network: PSNetworkMeasurement
        if let known = await PSNetworkCache.shared.result(for: console.mac) { network = known } else {
            network = await PSSenkusha.measure(address: host)
            await PSNetworkCache.shared.store(network, for: console.mac)
        }
        let measured = network.applying(to: request)
        let s = PSStream(host: host, target: console.target, sessionKey: id, rpCrypt: crypt, request: measured, listener: listener,
                         options: options)
        stream = s
        do {
            try await s.start()
        } catch {
            s.close()
            stream = nil
            throw Failure.stream("\(error)")
        }
    }

    /// Reads ctrl until the session id arrives (10 s), then keeps reading in the background (heartbeats are answered there).
    private func sessionID(_ session: PSControlSession) async throws -> String {
        let found = AsyncStream<String>.makeStream()
        reader = Task {
            while !Task.isCancelled {
                guard let m = try? await session.receiveMessage() else { break }
                if m.type == PSControlSession.sessionID { found.continuation.yield(PSControlSession.sessionID(payload: m.payload)) }
            }
            found.continuation.finish()
        }
        let timeout = Task { try? await Task.sleep(for: .seconds(10)); found.continuation.finish() }
        defer { timeout.cancel() }
        for await id in found.stream { return id }
        throw Failure.noSessionID
    }

    /// Puts the console into rest mode (the PS stream menu's Rest mode).
    public func restMode() async {
        try? await control?.send(type: PSControlSession.gotoBed)
    }

    /// Tells the console a microphone is connected (MIC_CONNECT); frames then go through `stream.sendMicrophone`.
    public func connectMicrophone() async {
        try? await control?.send(type: PSControlSession.micConnect, payload: [0, 0])
    }

    /// Mutes or unmutes this client's microphone at the console (MIC_TOGGLE, 4.5).
    public func setMicrophoneMuted(_ muted: Bool) async {
        try? await control?.send(type: PSControlSession.micToggle, payload: [0, 1, muted ? 0 : 1, 0x59])
    }

    /// Ends the stream and the session; the game keeps running on the console.
    public func close() async {
        stream?.close()
        stream = nil
        reader?.cancel()
        reader = nil
        await control?.close()
        control = nil
    }
}

extension PSControlSession {
    /// The session's RP crypt, which encrypts the stream's launch spec (BIG).
    var sessionCrypt: RPCrypt? { currentCrypt }
}

/// Senkusha's result per console (its MAC) for this process (PsConnection.NETWORK of DELOS for Android).
public actor PSNetworkCache {
    public static let shared = PSNetworkCache()
    private var results: [[UInt8]: PSNetworkMeasurement] = [:]
    func result(for console: [UInt8]) -> PSNetworkMeasurement? { results[console] }
    func store(_ m: PSNetworkMeasurement, for console: [UInt8]) { results[console] = m }
    /// A path that may have changed (a reconnect after silence): the next session measures again.
    public func forget(_ console: [UInt8]) { results[console] = nil }
}
