import DelosCore
import Foundation

/// How a start may reach the console (PsConnection.openSession's `internet` and `handover` of DELOS for Android).
public struct PSRouteChoice: Sendable {
    /// The paired console's id (its MAC as hex, PSConsoleRecord.id) and the names PSN may know it by (DELOS name, nickname).
    public var consoleID: String
    public var names: [String]
    /// Internet play may be tried when the console is not found on this network ([PSRoutes.plan]'s `allowed`): a start, or a
    /// reconnect of an internet session or with the handover on.
    public var internet: Bool
    /// A LAN stream's reconnect that may continue over the internet (`ps_internet_handover`).
    public var handover: Bool
    /// The network is metered now (the handover's notice says mobile data).
    public var metered: Bool

    public init(consoleID: String, names: [String], internet: Bool = true, handover: Bool = false, metered: Bool = false) {
        self.consoleID = consoleID
        self.names = names
        self.internet = internet
        self.handover = handover
        self.metered = metered
    }
}

/// What a start tells the player besides the loader's lines (PsConnection's `displayMessage` of DELOS for Android).
public enum PSSessionNotice: Sendable, Equatable {
    /// A PS5 away from home without internet play: where to turn it on.
    case notSignedIn
    /// A LAN stream lost its network and continues over internet play ([metered]: on mobile data).
    case handover(metered: Bool)
}

/// One PlayStation streaming session: the route (LAN or internet play), wake, ctrl, session id, then the Takion stream
/// (PsConnection.openSession of DELOS for Android). The stream itself (`stream`) takes controller input and keyframe
/// requests; ctrl carries rest mode and the microphone switch.
public actor PSSession {
    public enum Failure: Error, Sendable {
        /// The console did not open a ctrl session (asleep, off, another device streams, wrong network).
        case noSession(String)
        case controlRefused(status: Int, reason: UInt64?, detail: String)
        /// The ctrl session opened, but no session id came: a console just waking is tried again by the caller.
        case noSessionID
        case stream(String)
        /// Internet play stopped at [step] for [reason] (PsInternetRoute.failedStage of DELOS for Android).
        case internet(step: PSRemoteStep, reason: PSRemoteFailure, detail: String)
    }

    /// Ctrl tries at the stored address when internet play follows (the console was not found by the search).
    static let onLinkTries = 5
    static let sessionIDMs = 10_000
    static let lateSessionIDMs = 5_000

    /// The console's address: the paired one, or where the search found it last (``find(discovery:)``).
    public private(set) var host: String
    /// The paired address (PsConsole.address of DELOS for Android).
    private let storedHost: String
    public let console: PSRegisteredConsole
    private let tokens: PSNTokenStore
    private var control: PSControlSession?
    private var reader: Task<Void, Never>?
    private var ids: PSSessionIDWait?
    public internal(set) var stream: PSStream?
    private var generation: UInt64 = 0
    private var controlFailure: String?
    /// The internet route of the session being opened, for the failure detail and for ``close()``; nil once the stream runs.
    private var internetRoute: PSInternetRoute?
    /// Whether the running stream came over the internet: only then may a reconnect take the internet route.
    public private(set) var internet = false
    /// This device's address when the running session opened (``PSRoutes/localAddress()``): a session kept in the background
    /// is taken back only on the same network.
    public private(set) var network: String?

    public init(host: String, console: PSRegisteredConsole) {
        self.init(host: host, console: console, tokens: .shared)
    }

    init(host: String, console: PSRegisteredConsole, tokens: PSNTokenStore) {
        self.host = host
        storedHost = host
        self.console = console
        self.tokens = tokens
    }

    /// Finds the console (or takes internet play, ``PSRoutes/plan(found:storedOnLink:allowed:available:)``), opens ctrl
    /// (retried `ctrlTries` times, 2 s apart, with a wake before each on the LAN), waits for the session id and starts the
    /// stream with `request` (Senkusha's results go into it). `opened` runs once the session id is there (the loader's next
    /// line); [route] says whether internet play may be tried, [step] gets internet play's steps and [notice] what the player
    /// is told. Throws ``Failure``.
    public func start(request: PSStreamRequest, options: PSStream.Options, listener: any PSStreamListener, ctrlTries: Int = 15,
                      route: PSRouteChoice? = nil, step: @escaping @Sendable (PSRemoteStep) -> Void = { _ in },
                      notice: @Sendable (PSSessionNotice) -> Void = { _ in },
                      opened: @Sendable () async -> Void = {},
                      configure: @Sendable (PSStream) -> Void = { _ in }) async throws {
        generation &+= 1
        let token = generation
        controlFailure = nil
        let discovery = PSDiscovery()
        // PsConnection.kt openSession: locate the console first; a console that took another address (DHCP after rest mode)
        // was woken and asked at its old one for the whole start
        let found = await find(discovery: discovery)
        let storedOnLink = found == nil && PSRoutes.onLink(storedHost)
        let allowed = route?.internet ?? false
        let available = route != nil && PSRemotePlay.available(target: console.target, store: tokens)
        let plan = PSRoutes.plan(found: found != nil, storedOnLink: storedOnLink, allowed: allowed, available: available)
        // A PS5 away from home without internet play: the notice says where to turn it on; at home (its subnet) a console that
        // is off is just off, and a LAN reconnect never shows it
        if let route, found == nil, route.internet, !route.handover, !storedOnLink, !available, console.target.isPS5 { notice(.notSignedIn) }
        var session: PSControlSession?
        var remote: PSInternetRoute?
        for (i, kind) in plan.enumerated() {
            let last = i == plan.count - 1
            do {
                switch kind {
                case .found, .stored:
                    host = kind == .found ? found! : storedHost
                    let tries = kind == .found || last ? ctrlTries : min(ctrlTries, Self.onLinkTries)
                    session = try await openLAN(request: request, tries: tries, token: token, discovery: discovery)
                case .internet:
                    let choice = route!
                    if choice.handover { notice(.handover(metered: choice.metered)) }
                    let r = PSInternetRoute(store: tokens, consoleID: choice.consoleID, names: choice.names, stage: step)
                    internetRoute = r
                    remote = r
                    session = try await openInternet(r, request: request, token: token)
                }
                break
            } catch {
                remote?.close()
                let refused = if case Failure.controlRefused(403, _, _) = error { true } else { false }
                guard !last, token == generation, !Task.isCancelled, !refused else { throw failure(error, remote) }
                DiagLog.i("PlayStation", "no answer at the stored address (\(error)): trying internet play")
            }
        }
        guard let session else { throw Failure.noSession("no session") }
        control = session
        do {
            try await openStream(session, remote: remote, request: request, options: options, listener: listener, token: token,
                                 opened: opened, configure: configure)
        } catch {
            throw failure(error, remote)
        }
        internetRoute = nil
    }

    /// The error a failed start throws: internet play's step and reason while its route runs, the error itself otherwise.
    private func failure(_ error: any Error, _ remote: PSInternetRoute?) -> any Error {
        if error is CancellationError { return error }
        if let remote, let f = remote.failure(error) {
            return Failure.internet(step: f.step, reason: f.reason, detail: String(describing: error))
        }
        return error
    }

    /// The LAN: a wake, then ctrl over TCP 9295, retried 2 s apart while a console in rest mode wakes (PsLanRoute).
    private func openLAN(request: PSStreamRequest, tries: Int, token: UInt64, discovery: PSDiscovery) async throws -> PSControlSession {
        var lastFailure = Failure.noSession("no answer")
        for attempt in 0..<tries {
            try Task.checkCancellation()
            try? await discovery.wake(host: host, ps5: console.target.isPS5, registKey: console.registKey)
            let candidate = PSControlSession(host: host, console: console, codec: request.codec)
            control = candidate
            do {
                try await candidate.open()
                guard token == generation else { await candidate.close(); throw CancellationError() }
                return candidate
            } catch {
                guard token == generation, !Task.isCancelled else { await candidate.close(); throw CancellationError() }
                lastFailure = Self.controlFailure(error)
                await candidate.close()
                if case .controlRefused(403, _, _) = lastFailure { throw lastFailure }
                if attempt + 1 < tries { try await Task.sleep(for: .seconds(2)) }
            }
        }
        throw lastFailure
    }

    /// Internet play: the PSN session, the ctrl hole and the registration, then ctrl over RUDP once (PsInternetRoute).
    private func openInternet(_ route: PSInternetRoute, request: PSStreamRequest, token: UInt64) async throws -> PSControlSession {
        try await withTaskCancellationHandler {
            try await psBlocking("ps-remote-open") { try route.open() }
        } onCancel: { route.close() }
        guard token == generation, !Task.isCancelled else { throw CancellationError() }
        guard let registered = route.registered else { throw PSRemoteError.failed("internet play: not open") }
        let candidate = PSControlSession(transport: try route.controlTransport(), console: registered, codec: request.codec)
        control = candidate
        do {
            try await candidate.open()
        } catch {
            await candidate.close()
            throw Self.controlFailure(error)
        }
        guard token == generation else { await candidate.close(); throw CancellationError() }
        host = route.address.address
        return candidate
    }

    /// The session id, the network test and the Takion stream, on the LAN or over the internet's data hole.
    private func openStream(_ session: PSControlSession, remote: PSInternetRoute?, request: PSStreamRequest, options: PSStream.Options,
                            listener: any PSStreamListener, token: UInt64, opened: @Sendable () async -> Void,
                            configure: @Sendable (PSStream) -> Void) async throws {
        let ids = PSSessionIDWait(internet: remote != nil)
        self.ids = ids
        read(session, ids: ids, remote: remote, token: token)
        // Over the internet the console sends its session id only once the data hole exists (spec 9.11): the wait ends without it
        let early = try await waitForID(ids, ms: Self.sessionIDMs, shortenOnLogin: true)
        if early == nil, remote == nil { throw controlFailure.map(Failure.noSession) ?? Failure.noSessionID }
        if early != nil { await sendSessionFeatures(session) }
        await opened()
        guard token == generation, controlFailure == nil else { throw Failure.noSession(controlFailure ?? "ctrl closed") }
        // Internet play: the data hole replaces UDP 9297 and 9296 (spec 9.11); Senkusha measures that path at every connection
        var data: Int32?
        if let remote {
            let socket = try await withTaskCancellationHandler {
                try await psBlocking("ps-remote-data") { try remote.openData() }
            } onCancel: { remote.close() }
            data = try socket.detach()
        }
        var dataOwned = data
        defer { if let fd = dataOwned { Darwin.close(fd) } }
        let id: String
        if let early { id = early } else {
            if let late = try await waitForID(ids, ms: Self.lateSessionIDMs, shortenOnLogin: false) { id = late } else {
                DiagLog.i("PlayStation", "no session id from the console: using our own")
                id = PSSessionIDWait.ownSessionID()
            }
            await sendSessionFeatures(session)
        }
        guard let crypt = await session.sessionCrypt else { throw Failure.noSession("ctrl closed") }
        guard token == generation, controlFailure == nil else { throw Failure.noSession(controlFailure ?? "ctrl closed") }
        // The network test (6.4) once per console while the app runs; a reconnect reuses it. Over the internet at every
        // connection, on the data hole
        let network: PSNetworkMeasurement
        if let data {
            network = await PSSenkusha.measure(address: host, connected: data)
        } else if let known = await PSNetworkCache.shared.result(for: console.mac) { network = known } else {
            network = await PSSenkusha.measure(address: host)
            await PSNetworkCache.shared.store(network, for: console.mac)
        }
        guard token == generation, controlFailure == nil else { throw Failure.noSession(controlFailure ?? "ctrl closed") }
        if let remote {
            try await withTaskCancellationHandler {
                try await psBlocking("ps-remote-switch") { try remote.beforeStream() }
            } onCancel: { remote.close() }
        }
        let measured = network.applying(to: request)
        var tuned = options
        // Over the internet a round trip of 100-200 ms makes waiting for a repair cost more than a keyframe (PsPrefs.keyframeOnLoss)
        tuned.keyframeOnLoss = options.keyframeOnLoss || remote != nil
        let s = PSStream(host: host, target: console.target, sessionKey: id, rpCrypt: crypt, request: measured, listener: listener,
                         options: tuned, connected: data)
        dataOwned = nil
        stream = s
        configure(s)
        do {
            try await s.start()
        } catch {
            await s.close()
            stream = nil
            throw Failure.stream("\(error)")
        }
        internet = remote != nil
        self.network = PSRoutes.localAddress()
    }

    /// Reads ctrl in the background for the whole session: the session id and the login go to [ids], every message to the
    /// internet route (its switch), heartbeats are answered by the session. A connection that ends fails a start; a stream
    /// that runs goes on without it (PsConnection's `ps-ctrl` thread of DELOS for Android): the same break of the network
    /// reaches the stream as silence, which opens a new session, and a console that is done says so on the stream.
    func read(_ session: PSControlSession, ids: PSSessionIDWait, remote: PSInternetRoute?, token: UInt64) {
        reader = Task {
            do {
                while !Task.isCancelled {
                    let message = try await session.receiveMessage()
                    guard token == generation else { break }
                    remote?.onCtrlMessage(type: message.type, payload: message.payload)
                    ids.onMessage(type: message.type, payload: message.payload)
                    if Self.controlAction(message.type) == .loginPIN {
                        let reason = "The console requires a login PIN; unlock the console before connecting"
                        controlFailure = reason
                        stream?.terminate(reason: reason)
                        break
                    }
                }
            } catch {
                guard token == generation, !Task.isCancelled else { ids.end(); return }
                let reason = "Console control session ended: \(error)"
                controlFailure = reason
                if stream != nil { DiagLog.w("PlayStation", reason) }
            }
            ids.end()
        }
    }

    private func waitForID(_ ids: PSSessionIDWait, ms: Int, shortenOnLogin: Bool) async throws -> String? {
        let id = try await withTaskCancellationHandler {
            try await psBlocking("ps-session-id") { ids.wait(ms: ms, shortenOnLogin: shortenOnLogin) }
        } onCancel: { ids.end() }
        try Task.checkCancellation()
        return id
    }

    /// What follows the session id on ctrl (protocol 4.5, "After SESSION_ID"): the microphone, muted until it is connected, twice and
    /// the display devices, as the console's own client does before the stream.
    private func sendSessionFeatures(_ session: PSControlSession) async {
        try? await session.setMicrophoneMuted(true)
        try? await session.setMicrophoneMuted(true)
        try? await session.send(type: PSControlSession.displayDevices, payload: [0, 0, 0, 0])
    }

    /// Preserve the console's structured refusal instead of burying its application reason in a debug string.
    static func controlFailure(_ error: any Error) -> Failure {
        if let failure = error as? Failure { return failure }
        if case let PSControlError.refused(_, status, reason) = error {
            return .controlRefused(status: status, reason: reason, detail: String(describing: error))
        }
        return .noSession(String(describing: error))
    }

    /// PsConnection.find: where the console answered a search in the last minute while this device is still on its network,
    /// else a 1.5 s search for its host id (its MAC); nil without an answer (the caller then tries internet play, or the
    /// stored address).
    private func find(discovery: PSDiscovery) async -> String? {
        let id = consoleID
        if let known = await PSFoundAddresses.shared.address(for: id), PSRoutes.onLink(known) { return known }
        let answers = (try? await discovery.searchLocalNetwork(timeout: .milliseconds(1500)) {
            $0.hostID?.caseInsensitiveCompare(id) == .orderedSame
        }) ?? []
        guard let found = answers.first(where: { $0.hostID?.caseInsensitiveCompare(id) == .orderedSame }) else {
            DiagLog.i("PlayStation", "console not found by search (\(answers.count) answers)")
            return nil
        }
        if found.address != storedHost { DiagLog.i("PlayStation", "console found at a new address") }
        await PSFoundAddresses.shared.store(found.address, for: id)
        return found.address
    }

    private var consoleID: String { console.mac.map { String(format: "%02X", $0) }.joined() }

    /// The path may have changed (a reconnect after silence, another access point): the next start searches for the
    /// console again and Senkusha measures again (PsConnection.kt reconnect).
    public func forgetPath() async {
        await PSNetworkCache.shared.forget(console.mac)
        await PSFoundAddresses.shared.forget(consoleID)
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

    /// Tells the console that a microphone is connected and whether it is muted; frames then go through `stream.sendMicrophone`.
    public func connectMicrophone(muted: Bool) async {
        try? await control?.connectMicrophone(muted: muted)
    }

    /// Mutes or unmutes this client's microphone at the console.
    public func setMicrophoneMuted(_ muted: Bool) async {
        try? await control?.setMicrophoneMuted(muted)
    }

    /// Ends the stream and the session; the game keeps running on the console. A start still on its way (internet play:
    /// PSN, STUN, holes) ends now, not after its own time-outs.
    public func close() async {
        generation &+= 1
        let active = stream
        let ctrl = control
        let reading = reader
        let remote = internetRoute
        stream = nil
        control = nil
        reader = nil
        internetRoute = nil
        ids?.end()
        ids = nil
        remote?.close()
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
