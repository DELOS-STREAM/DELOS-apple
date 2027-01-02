#if DELOS_XBOX
import DelosCore
import DelosData
import DelosInput
import DelosMedia
import DelosXbox
import Foundation
import Synchronization

/// A stream of an XBOX console, or of a title of its cloud, as ``StreamSteps``: ``DelosXbox/XboxConnection`` with the app's renderer, statistics,
/// controllers and stream menu (`Game.kt` around XboxConnection.kt).
@MainActor
final class XboxLiveStream: StreamSteps, PlayStationStreamActions {
    /// How many streams of this part run: the cloud's library waits with its own calls meanwhile.
    private(set) static var running = 0

    let pcName: String
    /// A console's stream has the console's name where a PC's has the game's (StreamLoader.kt:260).
    var appName: String { pcName }
    let events: AsyncStream<StreamEvent>
    var input: (any StreamInputSink)? { connection?.input }
    var statisticsSource: (any StreamReadings)? { readings }
    var bitrateKbps: Int? { nil }
    var askedPicture: LaunchVideo.Size? {
        connection?.wantedPicture.map { LaunchVideo.Size(width: $0.width, height: $0.height) } ?? LaunchVideo.Size()
    }

    private let target: XboxTarget
    private let mode: XboxVideoMode
    private let renderer: any VideoRenderer
    /// The console's settings, read again at each start.
    private let settings: PlayStationSettings
    private let audioSession: any StreamAudioSession
    private let open: Open
    private let soundOnDevice: Bool
    private let emit: AsyncStream<StreamEvent>.Continuation
    private let listener: Listener
    private var connection: XboxConnection?
    private var readings: StreamStatisticsSource?
    private var keepAlive: Task<Void, Never>?
    private var stopping: Task<Void, Never>?
    private var stopped = false

    /// Makes the connection: the target, the picture, whether the network is metered, the renderer, whether the sound leaves a DualSense, the listener.
    typealias Open = @MainActor (XboxTarget, XboxVideoMode, Bool, any VideoRenderer, Bool, any XboxConnectionListener)
        -> (connection: XboxConnection, readings: StreamStatisticsSource)

    /// `audioSession` and `open` are the app's own unless a test gives others.
    init(_ target: XboxTarget, name: String, mode: XboxVideoMode, settings: PlayStationSettings, renderer: any VideoRenderer,
         audioSession: (any StreamAudioSession)? = nil,
         open: @escaping Open = {
             XboxConnection.open($0, mode: $1, metered: $2, renderer: $3, managesAudioSession: false, avoidsDualSenseOutput: $4, listener: $5)
         }) {
        (self.target, self.mode, self.settings, self.renderer, self.open) = (target, mode, settings, renderer, open)
        pcName = name
        soundOnDevice = settings.bool("ps_sound_on_device")
        self.audioSession = audioSession ?? PlayStationAudioSession(soundOnDevice: soundOnDevice)
        (events, emit) = AsyncStream<StreamEvent>.makeStream()
        listener = Listener(emit)
    }

    func whenNetworkPauses(_ tell: @escaping @Sendable () -> Void) { listener.pauses.withLock { $0 = tell } }

    /// Nothing to do before the connect: the session is asked for there, so the loader tells the real steps.
    func launch(display: DisplayInfo) async throws(LaunchFailure) {}

    func connect() async throws(StreamError) {
        let metered = await NetworkPath.isMetered()
        // Left meanwhile: nobody would give the audio session back any more
        guard !stopped else { throw .cancelled }
        // During a phone call the device's sound is the call's: the stream starts silent, as a PC's does, and the audio output tries again
        try? await audioSession.prepare(microphone: false)
        // A failed prepare has waited for its restore
        guard !stopped else { throw .cancelled }
        let (connection, readings) = open(target, mode, metered, renderer, soundOnDevice, listener)
        self.connection = connection
        self.readings = readings
        connection.input.setGyroAim(mode: settings.gyroAim, horizontal: settings.gyroHorizontal, vertical: settings.gyroVertical)
        Self.running += 1
        connection.start()
        var outcome = Outcome.stopped
        for await next in listener.outcome {
            outcome = next
            break
        }
        switch outcome {
        case .started:
            guard !stopped else { throw .cancelled }
            if settings.bool(SettingKey.preventPacketLoss.rawValue) {
                keepAlive = Task.detached {
                    try? await Task.sleep(for: .seconds(1))
                    while !Task.isCancelled {
                        connection.sendKeepAlive()
                        try? await Task.sleep(for: .milliseconds(20))
                    }
                }
            }
        case .failed(let stage):
            if connection.problem == .unreachable, !target.isCloud { LiveXbox.shared.startFailed(target.id, .consoleOffline) }
            end()
            throw stage == .video ? .stageFailed(.videoStreamStart, errorCode: -1) : .consoleFailed(stage: stage.rawValue, detail: failureDetail ?? "")
        case .stopped: throw .cancelled
        }
    }

    /// The step and the codes of the failure; nil without one.
    var failureDetail: String? { connection?.failureText }

    /// What Try again starts.
    var again: XboxTarget { connection?.again ?? target }

    /// The page of the XBOX side that explains why the stream failed or ended; nil: the stream's own result.
    var explained: XboxProblemPage? { connection?.problem.flatMap(XboxProblemPage.init) }

    /// Ends the stream and its session, off the main thread: the service is told, which can take seconds.
    @discardableResult
    private func end() -> Task<Void, Never> {
        if let stopping { return stopping }
        keepAlive?.cancel()
        keepAlive = nil
        let connection = connection, audioSession = audioSession, ran = connection != nil
        let task = Task { @MainActor in
            await slowStopWarning(limitMs: stopWarnMs, warn: { DiagLog.w("Stream", $0) }) {
                await runOnCoreThread("DELOS console stop") { connection?.stop() }
                await audioSession.restore()
            }
            if ran { Self.running -= 1 }
        }
        stopping = task
        return task
    }

    func stop() async {
        stopped = true
        listener.stop()
        await end().value
        emit.finish()
    }

    /// Leaving a cloud stream quits its game with the session; a console's game goes on.
    func quitApp() async -> Bool { false }
    func setRuntimeBitrate(_ kbps: Int) async throws -> Int { kbps }
    func testPorts(_ ports: UInt32) async -> PortTest.Result { await PortTest.run(0) }

    // MARK: The stream menu

    var leavingQuits: Bool { target.isCloud }

    /// Puts the console to sleep; false: it stays on and the stream goes on. A cloud stream has none: leaving it is all there is.
    func restMode() async -> Bool { target.isCloud ? true : await connection?.rest() ?? true }
    let microphoneAvailable = false
    let microphoneMuted = true
    func setMicrophoneMuted(_ muted: Bool) {}
    /// Presses and releases the XBOX button on the console.
    func create() {
        guard let input = connection?.input else { return }
        func send(_ buttons: ControllerButtons) { try? input.sendController(number: 0, activeGamepadMask: 1, state: ControllerState(buttons: buttons)) }
        send(.special)
        Task {
            try? await Task.sleep(for: .milliseconds(120))
            send([])
        }
    }
    func setGyroAim(_ mode: String) {
        connection?.input.setGyroAim(mode: mode, horizontal: settings.gyroHorizontal, vertical: settings.gyroVertical)
        if mode != "off" { emit.yield(.motionEventState(controller: 0, motionType: 2, reportRateHz: GyroAim.rateHz)) }
    }
    /// A session does not wait for an app in the background: the stream ends there (``StreamController/enteredBackground()``).
    func park() {}
    func takeBack(_ streams: @escaping @MainActor () -> Void) { streams() }

    // MARK: What the connection tells

    private enum Outcome: Sendable { case started, failed(XboxConnectionStage), stopped }

    /// Called from the stream's threads, handed on at once.
    private final class Listener: XboxConnectionListener, Sendable {
        let outcome: AsyncStream<Outcome>
        private let tell: AsyncStream<Outcome>.Continuation
        private let emit: AsyncStream<StreamEvent>.Continuation

        init(_ emit: AsyncStream<StreamEvent>.Continuation) {
            self.emit = emit
            (outcome, tell) = AsyncStream<Outcome>.makeStream()
        }

        func stop() { tell.yield(.stopped) }
        let pauses = Mutex<(@Sendable () -> Void)?>(nil)
        func networkPauses() { pauses.withLock { $0 }?() }

        func stageStarting(_ stage: XboxConnectionStage) { emit.yield(.consoleStage(.named(stage.rawValue))) }
        func stageFailed(_ stage: XboxConnectionStage) { tell.yield(.failed(stage)) }
        func connectionStarted() {
            tell.yield(.started)
            emit.yield(.connectionStarted)
        }
        func connectionTerminated(graceful: Bool) { emit.yield(.terminated(graceful ? .graceful : .error(-1))) }
        func display(_ notice: XboxNotice) {
            let text: String? = switch notice {
            case .metered(let kbps): PlayStationLiveStream.meteredNotice(kbps: kbps)
            #if DELOS_XBOX_CLOUD
            case .queue(let minutes): L("xbox_cloud_wait", minutes)
            case .idle: L("xbox_idle_warning")
            case .openRefused: L("xbox_open_refused")
            case .serverRefused(let name): L("xbox_server_refused", XboxServerNames.name(name))
            #else
            case .queue, .idle, .openRefused, .serverRefused: nil
            #endif
            }
            if let text { emit.yield(.notice(text)) }
        }
        func connectionStatusUpdate(_ status: ConnectionStatus) { emit.yield(.connectionStatus(status)) }
        func rumble(controller: UInt16, low: UInt16, high: UInt16, leftTrigger: UInt16, rightTrigger: UInt16) {
            emit.yield(.rumble(controller: controller, lowFrequency: low, highFrequency: high))
            emit.yield(.triggerRumble(controller: controller, left: leftTrigger, right: rightTrigger))
        }
        func motionWanted(rateHz: UInt16) { emit.yield(.motionEventState(controller: 0, motionType: 2, reportRateHz: rateHz)) }
        /// Every decoder here takes the largest picture; one that still refuses gets the next smaller size.
        func lowerVideoMode(_ mode: XboxVideoMode) -> XboxVideoMode? {
            [1440, 1080, 720].first { $0 < mode.height }.map { XboxVideoMode(width: $0 * 16 / 9, height: $0, framesPerSecond: mode.framesPerSecond) }
        }
    }
}

/// The XBOX side's Connect: its stream screen.
@MainActor struct NavigatorXboxLauncher: XboxLauncher {
    let navigator: Navigator
    func start(target: String, name: String) { navigator.push(.xboxStream(target: target, name: name)) }
}

extension ConsoleStreamTarget {
    /// The stream of [target], from the XBOX settings as they are now.
    @MainActor static func xbox(_ target: XboxTarget, name: String) -> ConsoleStreamTarget {
        let settings = PlayStationSettings(defaults: XboxPrefs.prefs())
        var stream = settings.streamSettings
        stream.codec = .h264
        stream.hdr = false
        // Every decoder here takes the largest picture there is
        let size = stream.resolution ?? StreamResolution(width: 1920, height: 1080)
        let mode = XboxVideoMode(width: size.width, height: size.height, framesPerSecond: settings.framesPerSecond)
        #if DELOS_XBOX_CLOUD
        let game = LiveXbox.shared.library.state.games.first { $0.target == target }?.id
        let played = XboxPlayed.shared.ofStream(target, game)
        let hours: (@MainActor (@escaping @MainActor () -> Int64) -> XboxHours)? = played == nil ? nil : { @MainActor in LiveXbox.shared.library.hours(played: $0) }
        #else
        let played: (@MainActor (Double) -> Void)? = nil
        #endif
        var made = ConsoleStreamTarget(name: name, side: .xbox, settings: stream, store: settings, played: played) { renderer in
            let steps = XboxLiveStream(target, name: name, mode: mode, settings: settings, renderer: renderer)
            return Steps(steps: steps, actions: steps) { [weak steps] in
                steps?.explained.map { .xbox(.problem($0, console: name, details: steps?.failureDetail, target: (steps?.again ?? target).text)) }
            }
        }
        #if DELOS_XBOX_CLOUD
        made.hours = hours
        #endif
        return made
    }
}
#endif
