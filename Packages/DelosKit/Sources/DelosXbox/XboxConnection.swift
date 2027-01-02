#if DELOS_XBOX
import DelosCore
import DelosInput
import DelosMedia
import Foundation
import Synchronization

/// Where the start of a stream is, for the loader's line (the `STAGE_…` names of XboxConnection.kt).
package enum XboxConnectionStage: String, Sendable {
    case session = "XBOX session"
    case wake = "XBOX wake"
    case connection = "XBOX connection"
    #if DELOS_XBOX_CLOUD
    case cloudSignIn = "XBOX cloud sign-in"
    case cloudQueue = "XBOX cloud queue"
    case cloudMachine = "XBOX cloud machine"
    case cloudConnection = "XBOX cloud connection"
    #endif
    /// The decoder.
    case video = "video stream"
}

/// What the player is to read while a stream starts or runs.
package enum XboxNotice: Equatable, Sendable {
    /// The network is metered: the stream asks for that many kbit/s at most.
    case metered(kbps: Int)
    /// The queue of the cloud takes that many minutes.
    case queue(minutes: Int)
    /// The service is about to end the stream because nobody plays.
    case idle
    /// The server the player chose refused, and the service's own plays.
    case serverRefused(String)
    /// The console did not take the game it was to open.
    case openRefused
}

/// The page of the XBOX side that explains why a stream did not start or ended.
package enum XboxProblem: Sendable {
    case unreachable, service, signIn, otherDevice
    /// Only of a game from the cloud; `running`: another session of the account has to end first.
    case idle, playtime, cloud, running
}

/// What the picture may be on this device.
package struct XboxVideoMode: Equatable, Sendable {
    package var width: Int
    package var height: Int
    package var framesPerSecond: Int

    package init(width: Int, height: Int, framesPerSecond: Int) { (self.width, self.height, self.framesPerSecond) = (width, height, framesPerSecond) }

    fileprivate var pixels: Int { width * height }
}

/// What a stream tells (NvConnectionListener of DELOS for Android). Called from the stream's threads; it must not wait for ``XboxConnection/stop()``.
package protocol XboxConnectionListener: AnyObject, Sendable {
    /// A step of the start began; the queue's comes again now and then, for another line.
    func stageStarting(_ stage: XboxConnectionStage)
    /// The start failed; ``XboxConnection/problem`` and ``XboxConnection/failureText`` say why.
    func stageFailed(_ stage: XboxConnectionStage)
    /// The first picture is there.
    func connectionStarted()
    /// The running stream ended by itself; `graceful`: the player quit the game in XBOX's own menu, or put the console to sleep.
    func connectionTerminated(graceful: Bool)
    func display(_ notice: XboxNotice)
    func connectionStatusUpdate(_ status: ConnectionStatus)
    /// The four motors of a controller, until the next call.
    func rumble(controller: UInt16, low: UInt16, high: UInt16, leftTrigger: UInt16, rightTrigger: UInt16)
    /// Gyro aiming is on: the first controller's gyroscope is wanted at that rate.
    func motionWanted(rateHz: UInt16)
    /// The decoder refused `mode`: the next smaller one to try, or nil.
    func lowerVideoMode(_ mode: XboxVideoMode) -> XboxVideoMode?
    /// The network pauses again and again (``AudioStalls``); called once, from the thread that decodes the sound.
    func networkPauses()
}

extension XboxConnectionListener {
    package func networkPauses() {}
}

/// A stream from an XBOX console, or of a title of XBOX's cloud (XboxConnection.kt): the same decoder, upscalers, pacing, overlay and controller
/// handling as a PC's or PlayStation's stream. It starts a session of the account (``XboxSession``), connects (``XboxRun``) and turns the
/// transport's pictures, sound and rumble into the outputs' and the listener's calls. The session ends with ``stop()``, whatever happened.
package final class XboxConnection: @unchecked Sendable {
    /// What the connection needs of the app.
    struct Parts: Sendable {
        let http: any XboxHttp
        let tokens: @Sendable () -> XboxTokens
        let store: any XboxStore
        let clock: any XboxClock
        let log: XboxLog
        let transports: XboxTransportFactory
        let decoder: any XboxDecoder
        let speaker: any XboxSpeaker
        /// The pictures decoded and shown since the start, and the decoder's average time in ms; nil while the renderer cannot tell.
        let counters: @Sendable () -> (decoded: Int, shown: Int, decodeMs: Int)?
        /// The service did not confirm the end of the session (``XboxLeftSessions/endLater(_:)``).
        var sessionLeft: @Sendable () -> Void = {}
    }

    private struct State {
        var running = false
        /// The first picture came.
        var started = false
        var stage = XboxConnectionStage.session
        var mode: XboxVideoMode
        /// The picture asked for, nil for the console's own choice.
        var wanted: XboxWantedPicture?
        var refusalTold = false
        /// The command to open the game went out, or may have.
        var opened = false
        /// Set from the command to sleep until its refusal: a stream that ends meanwhile ends because of it.
        var resting = false
        var last: XboxSecond?
        var failure: XboxException?
        var run: XboxRun?
        var worker: XboxThread?
        var video: XboxVideo?
        /// Seconds since the connection stands without a first picture.
        var waited = 0
    }

    package let target: XboxTarget
    /// Where the controllers' input goes.
    package let input = XboxInput()
    private let parts: Parts
    private let prefs: UserDefaults
    private let metered: Bool
    private let listener: any XboxConnectionListener
    private let state: Mutex<State>
    private var log: XboxLog { parts.log }

    // The stream's thread's alone
    private var flow = XboxFlow()
    private var toldMinutes: Int64 = -1
    private var poor = false
    private var quiet = 0
    private var still = XboxStandstill()

    /// `mode`: the picture this device may get, which may be less than the player's setting. `metered`: the network costs by the byte
    /// (``DelosCore/NetworkPath``).
    init(_ target: XboxTarget, mode: XboxVideoMode, prefs: UserDefaults, metered: Bool, parts: Parts, listener: any XboxConnectionListener) {
        (self.target, self.prefs, self.metered, self.parts, self.listener) = (target, prefs, metered, parts, listener)
        state = Mutex(State(mode: mode))
    }

    /// The size of the picture asked for; nil: the console's own choice.
    package var wantedPicture: (width: Int, height: Int)? { state.withLock { $0.wanted.map { ($0.width, $0.height) } } }

    package func start() {
        state.withLock {
            $0.running = true
            $0.worker = XboxThread("xbox-stream", qos: .userInteractive) { [self] in stream() }
        }
    }

    private func stream() {
        if let lines = XboxQuality.trialLines { state.withLock { $0.mode.width = lines * 16 / 9; $0.mode.height = lines } }
        let mode = state.withLock { $0.mode }
        // The mode may be less than the player's settings: what this device's decoder runs
        let size = XboxPrefs.sizeWithin(prefs, mode.height)
        let lowered = XboxQuality.trial == nil && size != XboxPrefs.size(prefs)
        let settings = XboxQuality.tried(.of(prefs, metered: metered, size: size, framesPerSecond: mode.framesPerSecond), metered: metered)
        #if DELOS_XBOX_CLOUD
        let first = target.isCloud ? XboxConnectionStage.cloudSignIn : .session
        #else
        let first = XboxConnectionStage.session
        #endif
        state.withLock { $0.wanted = settings.picture; $0.stage = first }
        if metered { listener.display(.metered(kbps: settings.bitsPerSecond / 1000)) }
        let report = XboxReport(target.isCloud ? "cloud \(target.offering.id)" : "stream", settings)
        listener.stageStarting(first)
        do {
            try stream(settings, lowered, report)
        } catch {
            ended(state.withLock { $0.failure } ?? error)
        }
        // The player's own end is none, wherever he chose it
        report.failure = state.withLock { state in state.failure.flatMap { $0.quitByPlayer || state.started && $0.failure == .cancelled ? nil : $0 } }
        let lines = report.lines() + flow.lines()
        lines.forEach { log.line("result: \($0)") }
        Self.last.withLock { $0 = lines }
    }

    private func stream(_ settings: XboxStreamSettings, _ lowered: Bool, _ report: XboxReport) throws(XboxException) {
        let rumbles = XboxRumblePlayer(parts.clock) { [listener] pad, left, right, leftTrigger, rightTrigger in
            listener.rumble(controller: UInt16(pad), low: left, high: right, leftTrigger: leftTrigger, rightTrigger: rightTrigger)
        }
        let pictures = XboxVideo(parts.decoder, framesPerSecond: { [self] in state.withLock { $0.mode.framesPerSecond } }, log: log,
                                 most: lowered ? state.withLock { $0.mode.pixels } : .max, refused: { [self] in refused($0, $1) }, started: { [self] in pictureStarted() })
        state.withLock { $0.video = pictures }
        let sounds = XboxSound(parts.speaker, prefs, log, internet: target.isCloud)
        let api = XboxApi(parts.http, parts.tokens(), settings.identity, log, target.offering)
        let session = XboxSession(api, parts.tokens(), parts.store, parts.clock, log, notEnded: parts.sessionLeft,
                                  serverRefused: { [listener] in listener.display(.serverRefused($0)) }, waiting: { [self] in queued($0) })
        // From here on nothing cuts a wait short: the decoder may go only once the threads that use it are gone, and the service has to be told
        defer {
            XboxStop.uncancelled {
                report.states = session.states
                report.region = api.region
                report.startMs = session.startMs
                report.queueMs = session.queueMs
                state.withLock { $0.run = nil }
                input.connect(nil)
                // The player's stop takes the picture away; the decoder goes before the service is told, which can take seconds
                if !state.withLock({ $0.running }) { pictures.close() }
                rumbles.close()
                sounds.close()
                session.close()
            }
        }
        // The region that knows the console is the one that starts it. Starting a session wakes a sleeping console, which takes a while
        let asleep = target.isCloud ? false : try api.consoles().contains { $0.id == target.id && XboxStatus.of($0.power) == .asleep }
        if asleep { next(.wake) }
        try session.start(target, locale: Locale.preferredLanguages.first ?? "en-US", timezoneOffsetMinutes: TimeZone.current.secondsFromGMT() / 60, asleep: asleep)
        if let region = api.region { log.line("server: \(region.name)\(region.isDefault ? ", Microsoft's choice" : ", the player's")") }
        #if DELOS_XBOX_CLOUD
        next(target.isCloud ? .cloudConnection : .connection)
        #else
        next(.connection)
        #endif
        let progress = XboxRun.Listener(stage: { [self] in if $0 == .streaming { openGame() } }, second: { [self] second throws(XboxException) in try everySecond(second) }, rumble: { rumbles.rumble($0) },
                                        idle: { [self] in listener.display(.idle) })
        let run = XboxRun(session: session, settings: settings, transports: parts.transports, media: Media(self, pictures, sounds), store: parts.store,
                          clock: parts.clock, log: log, report: report, listener: progress)
        state.withLock { $0.run = run }
        input.connect(run)
        try run.run()
    }

    /// The transport's pictures and sound into the outputs.
    private final class Media: XboxMedia, @unchecked Sendable {
        private unowned let connection: XboxConnection
        private let pictures: XboxVideo
        private let sounds: XboxSound

        init(_ connection: XboxConnection, _ pictures: XboxVideo, _ sounds: XboxSound) { (self.connection, self.pictures, self.sounds) = (connection, pictures, sounds) }

        func picture(_ frame: XboxVideoFrame) -> Bool {
            guard connection.state.withLock({ $0.running }) else { return false }
            do {
                return try pictures.picture(frame)
            } catch {
                // The video thread cannot end the stream; its own thread does
                connection.state.withLock { state -> XboxThread? in
                    guard state.running else { return nil }
                    state.failure = error
                    return state.worker
                }?.stop.stop()
                return false
            }
        }

        func audio(_ packet: UnsafeBufferPointer<UInt8>, _ sequence: Int) { sounds.offer(packet, sequence) }
    }

    private func next(_ stage: XboxConnectionStage) {
        state.withLock { $0.stage = stage }
        listener.stageStarting(stage)
    }

    /// The cloud's start: a place in the queue, then a machine. A long queue says so again now and then, and the loader has another line.
    private func queued(_ queue: XboxQueue) {
        #if DELOS_XBOX_CLOUD
        let now: XboxConnectionStage
        switch queue.state {
        case XboxSession.queue: now = .cloudQueue
        case XboxSession.machine: now = .cloudMachine
        default: return
        }
        if now == .cloudQueue || now != state.withLock({ $0.stage }) { next(now) }
        guard let seconds = queue.waitSeconds else { return }
        let minutes = (seconds + 59) / 60
        if minutes == toldMinutes { return }
        toldMinutes = minutes
        listener.display(.queue(minutes: Int(minutes)))
        #endif
    }

    private func ended(_ e: XboxException) {
        let now = state.withLock { state in
            state.failure = e
            return state
        }
        if !now.running || e.failure == .cancelled { return }
        log.line(e.quitByPlayer ? "ended: the game was quit in XBOX's own menu" : "ended: \(e)")
        if now.started { listener.connectionTerminated(graceful: now.resting || e.quitByPlayer) }
        // The decoder's refusal was told when it happened
        else if !now.refusalTold { listener.stageFailed(e.failure == .decoder ? .video : now.stage) }
    }

    /// The decoder refused a picture of this size, on the thread of the pictures. The console changes its size while it streams, so the same session
    /// goes on: it is asked for less, and the decoder waits for that picture. Returns the most pixels it is to get; nil at the end.
    private func refused(_ width: Int, _ height: Int) -> Int? {
        let mode = state.withLock { $0.mode }
        // The console starts larger than what was asked: that says nothing of the size that will come
        if width * height > mode.pixels { return mode.pixels }
        guard let lower = listener.lowerVideoMode(XboxVideoMode(width: width, height: height, framesPerSecond: mode.framesPerSecond)) else {
            state.withLock { $0.refusalTold = true }
            listener.stageFailed(.video)
            return nil
        }
        let picture = XboxWantedPicture.of(XboxPrefs.sizeWithin(prefs, lower.height), lower.framesPerSecond)
        let run = state.withLock { state in
            defer { state.wanted = picture }
            state.mode = lower
            state.waited = 0
            return picture != state.wanted ? state.run : nil
        }
        if let picture { run?.ask(picture) }
        return lower.pixels
    }

    private func pictureStarted() {
        state.withLock { $0.started = true }
        listener.connectionStarted()
        if input.gyroAimMode != "off" { listener.motionWanted(rateHz: GyroAim.rateHz) }
    }

    private func everySecond(_ second: XboxSecond) throws(XboxException) {
        let (before, started, run, video) = state.withLock { state in
            defer { state.last = second }
            return (state.last.map { $0.packetsTotal + $0.audioPacketsTotal }, state.started, state.run, state.video)
        }
        quiet = before == second.packetsTotal + second.audioPacketsTotal ? quiet + 1 : 0
        let counters = parts.counters()
        if let counters {
            run?.decodeTime(counters.decodeMs)
            if let line = flow.add(second, decoded: counters.decoded, shown: counters.shown, decodeMs: counters.decodeMs) { log.line(line) }
        }
        if !started {
            // Sound alone is no stream, and the cloud's hours run
            let waited = state.withLock { $0.waited += 1; return $0.waited }
            if waited >= Self.firstPictureSeconds { throw XboxException(.timedOut, "first picture") }
        } else if let counters {
            let (given, busy) = video?.progress ?? (0, false)
            if let failure = still.second(frames: second.frames, given: given, busy: busy, decoded: counters.decoded) {
                throw XboxException(failure, XboxVideo.stage, nil, "stands_still")
            }
        }
        if started, (quiet >= Self.poorSeconds) != poor {
            poor.toggle()
            listener.connectionStatusUpdate(poor ? .poor : .okay)
        }
    }

    /// What Try again starts: after a stream that ran the game is there, and what the command does to a running one is not known, so it only connects.
    package var again: XboxTarget { state.withLock { $0.opened || $0.started } ? XboxTarget(target.offering, target.id) : target }

    /// Has the console open the game it was started for: now that the connection stands, and before its first picture. The stream's own start has woken the
    /// console by then, the loader still covers the change, and a start that failed or was cancelled before has sent nothing. The stream goes on whatever
    /// comes of it.
    private func openGame() {
        guard let product = target.open else { return }
        _ = XboxThread("xbox-open") { [self] in
            do throws(XboxException) {
                try XboxCommands(http: parts.http, tokens: parts.tokens(), log: log).open(target.id, product) {
                    state.withLock { state in
                        if state.running { state.opened = true }
                        return state.running
                    }
                }
            } catch {
                log.line("the game was not opened: \(error)")
                if state.withLock({ $0.running }), error.failure != .cancelled { listener.display(.openRefused) }
            }
        }
    }

    /// Whether leaving the stream quits the game: the cloud has no console that goes on, nor one to put to sleep.
    package var leavingQuits: Bool { target.isCloud }

    /// Puts the console to sleep. True when it took the command: the stream is to be left now. A console that will not sleep keeps playing.
    package func rest() async -> Bool {
        guard state.withLock({ state in
            guard !state.resting, !target.isCloud else { return false }
            state.resting = true
            return true
        }) else { return false }
        // The command goes out while the session is still there
        return await runOnCoreThread("xbox-rest") { [self] in
            do throws(XboxException) {
                try XboxCommands(http: parts.http, tokens: parts.tokens(), log: log).turnOff(target.id)
                return true
            } catch {
                log.line("the console stays on: \(error)")
                state.withLock { $0.resting = false }
                return false
            }
        }
    }

    /// Ends the stream and its session. Blocks until the session is ended on the service, but no longer than that may take
    /// (``XboxLeftSessions/limitMs``): off the main thread (``DelosCore/runOnCoreThread(_:_:)``).
    package func stop() {
        let worker = state.withLock { state in
            state.running = false
            return state.worker
        }
        worker?.stop.stop()
        worker?.join(ms: Int(XboxLeftSessions.limitMs) + 2_000)
        // It holds this stream, and with it the decoder and the renderer
        state.withLock { state in
            defer { state.video = nil }
            return state.video
        }?.close()
    }

    /// The page that explains why the stream failed or ended; nil: the general one.
    package var problem: XboxProblem? {
        let (failure, started) = state.withLock { ($0.failure, $0.started) }
        return failure.flatMap { Self.problem(of: $0, started: started, cloud: target.isCloud) }
    }

    /// The step and the codes of the failure, for the details of the result; nil without one. Holds nothing personal.
    package var failureText: String? { state.withLock { $0.failure }?.description }

    /// The console's own figures for the statistics overlay.
    package var statistics: ConsoleStatistics {
        let s = state.withLock { $0.last }
        return ConsoleStatistics(targetKbps: (s?.bitsAsked ?? 0) / 1000, repairedFrames: s?.packetsRecoveredTotal ?? 0, lostFrames: s?.framesDamagedTotal ?? 0,
                                 keyframeWaits: s?.waitsTotal ?? 0)
    }

    /// Nil while it is unknown.
    package var estimatedRoundTrip: (rtt: Duration, variance: Duration)? {
        guard let ms = state.withLock({ $0.last })?.rttMs, ms >= 0 else { return nil }
        return (.milliseconds(ms), .zero)
    }

    /// One small packet: sent often, it keeps a sleepy Wi-Fi radio awake (`checkbox_prevent_packet_loss`).
    package func sendKeepAlive() { state.withLock { $0.run }?.keepAwake() }

    private static let last = Mutex<[String]>([])
    /// What the last stream of this run of the app found out, for a debug page (`XboxCloud.lastRun` of DELOS for Android). Holds nothing secret.
    package static var lastRun: [String] { last.withLock { $0 } }

    /// Seconds without a packet that show the poor-connection notice.
    private static let poorSeconds = 3
    /// Protocol, 10.
    private static let firstPictureSeconds = 15

    /// The page of the XBOX side that explains `e`; nil: the general one of a stream that failed.
    static func problem(of e: XboxException, started: Bool, cloud: Bool) -> XboxProblem? {
        let page: XboxProblem? = switch e.failure {
        case .signedOut: .signIn
        // A game of the cloud has no console to look at
        case .consoleOffline, .remoteFeaturesOff, .consoleBusy: cloud ? nil : .unreachable
        case .noNetwork, .serviceDown: started ? nil : .service
        case .refused where cloud && !started && e.code == "other_session": .running
        case .endedByService:
            switch e.code {
            case "KickByNewSession": .otherDevice
            case "KickForBeingIdle": cloud ? .idle : nil
            case "KickForOutOfStreamingTime": cloud ? .playtime : nil
            default: nil
            }
        default: nil
        }
        // One that did not start is the cloud's, whatever the reason; only the decoder's is this device's
        return page ?? (cloud && !started && e.failure != .decoder && e.failure != .cancelled ? .cloud : nil)
    }
}
#endif
