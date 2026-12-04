import DelosCore
import Foundation

/// One PlayStation streaming session: wake, ctrl, session id, then the Takion stream (PsConnection.openSession of DELOS for
/// Android). The stream itself (`stream`) takes controller input and keyframe requests; ctrl carries rest mode and the
/// microphone switch.
public actor PSSession {
    public enum Failure: Error, Sendable {
        /// The console did not open a ctrl session (asleep, off, another device streams, wrong network).
        case noSession(String)
        case controlRefused(status: Int, reason: UInt64?, detail: String)
        /// The ctrl session opened, but no session id came: a console just waking is tried again by the caller.
        case noSessionID
        case stream(String)
    }

    /// The console's address: the paired one, or where the search found it last (``locate(discovery:)``).
    public private(set) var host: String
    public let console: PSRegisteredConsole
    private var control: PSControlSession?
    private var reader: Task<Void, Never>?
    public private(set) var stream: PSStream?
    private var generation: UInt64 = 0
    private var controlFailure: String?

    public init(host: String, console: PSRegisteredConsole) {
        self.host = host
        self.console = console
    }

    /// Opens ctrl (retried `ctrlTries` times, 2 s apart, with a wake before each), waits for the session id and starts the
    /// stream with `request` (Senkusha's results already in it). `opened` runs once the session id is there (the loader's next
    /// line). Throws ``Failure``.
    public func start(request: PSStreamRequest, options: PSStream.Options, listener: any PSStreamListener, ctrlTries: Int = 15,
                      opened: @Sendable () async -> Void = {},
                      configure: @Sendable (PSStream) -> Void = { _ in }) async throws {
        generation &+= 1
        let token = generation
        controlFailure = nil
        let discovery = PSDiscovery()
        // PsConnection.kt:139 openSession: locate the console first; a console that took another address (DHCP after rest
        // mode) was woken and asked at its old one for the whole start, and the start timed out after about 100 s
        host = await locate(discovery: discovery)
        var lastFailure = Failure.noSession("no answer")
        var session: PSControlSession?
        for attempt in 0..<ctrlTries where session == nil {
            try Task.checkCancellation()
            try? await discovery.wake(host: host, ps5: console.target.isPS5, registKey: console.registKey)
            let candidate = PSControlSession(host: host, console: console, codec: request.codec)
            control = candidate
            do {
                try await candidate.open()
                guard token == generation else { await candidate.close(); throw CancellationError() }
                session = candidate
            } catch {
                guard token == generation, !Task.isCancelled else { await candidate.close(); throw CancellationError() }
                lastFailure = Self.controlFailure(error)
                await candidate.close()
                if attempt + 1 < ctrlTries { try await Task.sleep(for: .seconds(2)) }
            }
        }
        guard let session else { throw lastFailure }
        control = session
        let id = try await sessionID(session, token: token)
        // The microphone switch twice and the display devices, as the console's own client does before the stream (4.5)
        try? await session.send(type: PSControlSession.micToggle, payload: [0, 1, 1, 0x59])
        try? await session.send(type: PSControlSession.micToggle, payload: [0, 1, 1, 0x59])
        try? await session.send(type: PSControlSession.displayDevices, payload: [0, 0, 0, 0])
        await opened()
        guard let crypt = await session.sessionCrypt else { throw Failure.noSession("ctrl closed") }
        guard token == generation, controlFailure == nil else { throw Failure.noSession(controlFailure ?? "ctrl closed") }
        // The network test (6.4) once per console while the app runs; a reconnect reuses it
        let network: PSNetworkMeasurement
        if let known = await PSNetworkCache.shared.result(for: console.mac) { network = known } else {
            network = await PSSenkusha.measure(address: host)
            await PSNetworkCache.shared.store(network, for: console.mac)
        }
        guard token == generation, controlFailure == nil else { throw Failure.noSession(controlFailure ?? "ctrl closed") }
        let measured = network.applying(to: request)
        let s = PSStream(host: host, target: console.target, sessionKey: id, rpCrypt: crypt, request: measured, listener: listener,
                         options: options)
        stream = s
        configure(s)
        do {
            try await s.start()
        } catch {
            await s.close()
            stream = nil
            throw Failure.stream("\(error)")
        }
    }

    /// Preserve the console's structured refusal instead of burying its application reason in a debug string.
    static func controlFailure(_ error: any Error) -> Failure {
        if case let PSControlError.refused(_, status, reason) = error {
            return .controlRefused(status: status, reason: reason, detail: String(describing: error))
        }
        return .noSession(String(describing: error))
    }

    /// PsConnection.kt:231-236 locate and :1039-1054 search: where the console answered a search in the last minute, else a
    /// 1.5 s search for its host id (its MAC), else the paired address.
    private func locate(discovery: PSDiscovery) async -> String {
        let id = consoleID
        if let known = await PSFoundAddresses.shared.address(for: id) { return known }
        let answers = (try? await discovery.searchLocalNetwork(timeout: .milliseconds(1500)) {
            $0.hostID?.caseInsensitiveCompare(id) == .orderedSame
        }) ?? []
        guard let found = answers.first(where: { $0.hostID?.caseInsensitiveCompare(id) == .orderedSame }) else {
            DiagLog.i("PlayStation", "console not found by search (\(answers.count) answers), using the paired address")
            return host
        }
        if found.address != host { DiagLog.i("PlayStation", "console found at a new address") }
        await PSFoundAddresses.shared.store(found.address, for: id)
        return found.address
    }

    private var consoleID: String { console.mac.map { String(format: "%02X", $0) }.joined() }

    /// The path may have changed (a reconnect after silence, another access point): the next start searches for the
    /// console again and Senkusha measures again (PsConnection.kt:196-198).
    public func forgetPath() async {
        await PSNetworkCache.shared.forget(console.mac)
        await PSFoundAddresses.shared.forget(consoleID)
    }

    /// Reads ctrl until the session id arrives (10 s), then keeps reading in the background (heartbeats are answered there).
    private func sessionID(_ session: PSControlSession, token: UInt64) async throws -> String {
        let found = AsyncThrowingStream<String, Error>.makeStream()
        reader = Task {
            do {
                while !Task.isCancelled {
                    let message = try await session.receiveMessage()
                    guard token == generation else { break }
                    switch Self.controlAction(message.type) {
                    case .sessionID:
                        found.continuation.yield(PSControlSession.sessionID(payload: message.payload))
                    case .loginPIN:
                        throw PSStreamError("The console requires a login PIN; unlock the console before connecting")
                    case .ignore:
                        continue
                    }
                }
                found.continuation.finish()
            } catch {
                guard token == generation, !Task.isCancelled else { found.continuation.finish(); return }
                let reason = "Console control session ended: \(error)"
                controlFailure = reason
                stream?.terminate(reason: reason)
                found.continuation.finish(throwing: Failure.noSession(reason))
            }
        }
        let timeout = Task {
            do { try await Task.sleep(for: .seconds(10)) } catch { return }
            found.continuation.finish(throwing: Failure.noSessionID)
        }
        defer { timeout.cancel() }
        for try await id in found.stream { return id }
        throw Failure.noSessionID
    }

    /// What a ctrl message means to the session.
    enum ControlAction: Equatable { case sessionID, loginPIN, ignore }

    /// The session id and the console's login PIN request matter; anything else the console says on ctrl (its login
    /// result, keyboard or DualSense messages, types not documented) is no reason to end the session. Android's
    /// PsCtrl.readLoop passes them on to nobody, and a PS5 sends LOGIN (5) right after connecting.
    static func controlAction(_ type: UInt16) -> ControlAction {
        switch type {
        case PSControlSession.sessionID: .sessionID
        case PSControlSession.loginPINRequest: .loginPIN
        default: .ignore
        }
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
        generation &+= 1
        let active = stream
        let ctrl = control
        let reading = reader
        stream = nil
        control = nil
        reader = nil
        reading?.cancel()
        await ctrl?.close()
        await active?.close()
        await reading?.value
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

/// Where a console (its host id) answered a search, for a minute (PsConnection.FOUND and FOUND_MS of DELOS for Android).
actor PSFoundAddresses {
    static let shared = PSFoundAddresses()
    static let keepSeconds = 60.0
    private var found: [String: (address: String, at: ContinuousClock.Instant)] = [:]

    func address(for id: String) -> String? {
        guard let entry = found[id], entry.at.duration(to: .now) < .seconds(Self.keepSeconds) else { return nil }
        return entry.address
    }

    func store(_ address: String, for id: String) { found[id] = (address, .now) }
    func forget(_ id: String) { found[id] = nil }
}
