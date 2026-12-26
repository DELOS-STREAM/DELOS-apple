import DelosCore
import DelosData
import DelosInput
import DelosMedia
import DelosPlayStation
import Foundation

/// A PlayStation console's stream as ``StreamSteps`` (PsConnection of DELOS for Android): the launch wakes the console and
/// opens its session, the connect starts the Takion stream, whose HEVC access units go to the same ``VideoOutput`` and whose
/// Opus units go to the same ``AudioOutput`` as a PC's stream. Input from the controllers becomes the console's controller
/// state (``PlayStationInput``).
@MainActor
final class PlayStationLiveStream: StreamSteps {
    let pcName: String
    let appName = ""
    let events: AsyncStream<StreamEvent>
    var input: (any StreamInputSink)? { controls }
    let serverCommands: [String] = []
    let statisticsSource: StreamStatisticsSource?
    var clipboard: ClipboardSync? { nil }
    var waiting: (@MainActor () -> Void)?
    let warnings: [String] = []
    var bitrateKbps: Int? { active.bitrateKbps }

    private let host: String
    private let console: PSRegisteredConsole
    private let request: PSStreamRequest
    /// The request and options of each session, from the network it starts on (metered or not).
    private let plan: PlayStationSessionPlan
    /// The console's id and names, for internet play.
    private let consoleID: String
    private let names: [String]
    /// `ps_internet_handover`.
    private let handover: Bool
    /// The request of the running session.
    private var active: PSStreamRequest
    private let session: PSSession
    private let receiver: Receiver
    private let controls: PlayStationInput
    private let emit: AsyncStream<StreamEvent>.Continuation

    /// The microphone for the console's voice chat (the PlayStation setting with the permission granted); nil without one.
    private var microphone: MicrophoneCapture?
    private let wantsMicrophone: Bool
    private let audioSession: PlayStationAudioSession
    /// `checkbox_prevent_packet_loss`: an empty datagram every 20 ms from 1 s after the start (DelosStreamActivity.java:290-295,
    /// 1952-1954); the task that sends them.
    private let preventPacketLoss: Bool
    private var keepAlive: Task<Void, Never>?
    /// Reconnects after silence (PsConnection.kt:188-229): the count of quiet ones, the running one, and whether the stream
    /// was stopped meanwhile.
    private var reconnect = PSReconnect()
    private var reconnecting: Task<Void, Never>?
    private var stopped = false
    /// The running session's stream for the microphone's audio thread: a reconnect replaces it (PsConnection's `stream?`).
    private let current = CurrentPSStream()

    init(host: String, console: PSRegisteredConsole, name: String, consoleID: String = "", names: [String] = [], request: PSStreamRequest,
         plan: PlayStationSessionPlan, handover: Bool = false, audioBufferFrames: (start: Int, max: Int), microphone: Bool,
         swapChannels: Bool = false, touchscreenTouchpad: Bool = true, soundOnDevice: Bool = true, preventPacketLoss: Bool = false,
         renderer: any VideoRenderer) {
        audioSession = PlayStationAudioSession(soundOnDevice: soundOnDevice)
        self.preventPacketLoss = preventPacketLoss
        #if os(tvOS)
        wantsMicrophone = false
        #else
        wantsMicrophone = microphone
        #endif
        self.host = host
        self.console = console
        self.request = request
        self.plan = plan
        self.consoleID = consoleID
        self.names = names
        self.handover = handover
        active = request
        pcName = name
        let (stream, continuation) = AsyncStream<StreamEvent>.makeStream()
        events = stream
        emit = continuation
        session = PSSession(host: host, console: console)
        let watchdog = WatchdogVideoRenderer(renderer: renderer)
        let video = VideoOutput(renderer: watchdog, supportedFormats: DecoderSupport.device)
        video.configure(bitrateKbps: request.bitrateKbps)
        let session = session
        let audio = AudioOutput(managesAudioSession: false, avoidsDualSenseOutput: soundOnDevice)
        let receiver = Receiver(video: video, audio: audio,
                                hdr: request.hdr, hevc: request.codec != .h264, fps: request.fps,
                                buffer: audioBufferFrames, swapChannels: swapChannels, events: continuation)
        self.receiver = receiver
        statisticsSource = StreamStatisticsSource(video: video.statistics, renderer: renderer, watchdog: watchdog,
                                                  roundTrip: { await session.stream?.estimatedRoundTrip() },
                                                  console: { [weak receiver] in
            // Android `PsConnection.consoleStats`
            guard let receiver, let counters = await session.stream?.counters() else { return nil }
            let own = receiver.consoleFigures
            return ConsoleStatistics(targetKbps: own.targetKbps, repairedFrames: counters.repaired, lostFrames: counters.lost,
                                     keyframeWaits: own.keyframeWaits)
        }, audio: { [weak audio] in audio?.playbackState })
        controls = PlayStationInput(touchscreenTouchpad: touchscreenTouchpad)
    }

    /// Nothing to do before the connect: the console is woken and its session opened there (Android's PsConnection starts
    /// with the wake too), so the loader tells the real steps instead of an instant platform step.
    func launch(display: DisplayInfo) async throws(LaunchFailure) {
        launched = true
    }

    static func connectionFailure(_ error: any Error) -> StreamError {
        if error is CancellationError { return .cancelled }
        if case let PSSession.Failure.controlRefused(status, reason, detail) = error {
            return .playStationRefused(status: status, reason: reason, detail: detail)
        }
        // Internet play names its step and the reason on the result screen (PsRoute.failedStage of DELOS for Android)
        if case let PSSession.Failure.internet(step, reason, detail) = error {
            return .playStationInternet(stage: L("ps_remote_failed", L(step.textKey), L(reason.textKey)), detail: detail)
        }
        return .stageFailed(.controlStreamStart, errorCode: -1)
    }

    /// What the player reads for a start's notice (PsConnection's displayMessage of DELOS for Android).
    nonisolated static func noticeText(_ notice: PSSessionNotice, name: String) -> String {
        switch notice {
        case .notSignedIn: L("ps_remote_not_signed_in", name)
        case .handover(let metered): L(metered ? "ps_remote_handover_metered" : "ps_remote_handover")
        }
    }

    /// The metered network's notice: the cap and the data an hour of it uses at most (`ps_metered_notice`).
    nonisolated static func meteredNotice(kbps: Int) -> String {
        L("ps_metered_notice", kbps / 1000, String(format: "%.1f", locale: .current, PlayStationSettings.gigabytesPerHour(kbps)))
    }

    private var launched = false

    /// Opens a session with the request and options of the network this device is on now, internet play allowed by
    /// [internet] (and continuing a home stream when [handover]); internet play's steps and notices go to the loader.
    private func startSession(ctrlTries: Int, internet: Bool, handover: Bool, metered: Bool, opened: @escaping @Sendable () async -> Void = {},
                              configure: @escaping @Sendable (PSStream) -> Void) async throws {
        let (request, options) = plan.session(metered: metered)
        receiver.configure(bitrateKbps: request.bitrateKbps)
        let emit = emit
        let name = pcName
        let route = PSRouteChoice(consoleID: consoleID, names: names, internet: internet, handover: handover, metered: metered)
        try await session.start(request: request, options: options, listener: receiver, ctrlTries: ctrlTries, route: route,
                                step: { emit.yield(.consoleStage(.internet($0.stage))) },
                                notice: { emit.yield(.notice(Self.noticeText($0, name: name))) },
                                opened: opened, configure: configure)
        active = request
        // Over the internet one more frame of sound is buffered (PsPrefs.audioBuffer of DELOS for Android)
        receiver.setInternet(await session.internet)
    }

    /// Finds the console (or takes internet play), wakes it and opens its session (loader: wake), then measures the network
    /// and starts the Takion stream (loader: session), as Android's `STAGE_WAKE` and `STAGE_STREAM`.
    func connect() async throws(StreamError) {
        guard launched else { throw .cancelled }
        let started = ContinuousClock.now
        emit.yield(.consoleStage(.wake))
        let receiver = receiver
        let emit = emit
        let opened: @Sendable () async -> Void = {
            DiagLog.i("PlayStation", "Console session open after \(Int(started.duration(to: .now) / .milliseconds(1))) ms")
            emit.yield(.consoleStage(.session))
        }
        let configure: @Sendable (PSStream) -> Void = { stream in
            receiver.keyframe = { stream.requestKeyframe(rewrittenPictureRejected: $0) }
        }
        // Mobile data: the stream keeps to the metered bitrate, and the player sees what an hour of it uses
        let metered = await NetworkPath.isMetered()
        if metered { emit.yield(.notice(Self.meteredNotice(kbps: plan.meteredBitrateKbps))) }
        do {
            try await audioSession.prepare(microphone: wantsMicrophone)
            try await startSession(ctrlTries: 15, internet: true, handover: false, metered: metered, opened: opened, configure: configure)
        } catch PSSession.Failure.noSessionID {
            // A console just waking: one more try with a fresh session (PsConnection's SESSION_ID_TRIES)
            await session.close()
            do {
                try await startSession(ctrlTries: 3, internet: true, handover: false, metered: metered, opened: opened, configure: configure)
            } catch {
                DiagLog.e("PlayStation", "Connection retry failed: \(error)")
                throw Self.connectionFailure(error)
            }
        } catch is CancellationError {
            throw .cancelled
        } catch {
            DiagLog.e("PlayStation", "Connection failed: \(error)")
            throw Self.connectionFailure(error)
        }
        guard let stream = await session.stream else { throw .stageFailed(.videoStreamStart, errorCode: -1) }
        DiagLog.i("PlayStation", "Stream started after \(Int(started.duration(to: .now) / .milliseconds(1))) ms")
        controls.stream = stream
        current.stream = stream
        receiver.silent = { [weak self] in Task { @MainActor in self?.silenceReached() } }
        emit.yield(.connectionStarted)
        if preventPacketLoss {
            let current = current
            keepAlive = Task.detached {
                try? await Task.sleep(for: .seconds(1))
                while !Task.isCancelled {
                    current.stream?.ping()
                    try? await Task.sleep(for: .milliseconds(20))
                }
            }
        }
        // The console always takes the controller's motion (its state packet carries gyro and acceleration): the input sends
        // the sensors at 200 Hz as a PC host asks for them (LI_MOTION_TYPE_ACCEL 1, LI_MOTION_TYPE_GYRO 2)
        emit.yield(.motionEventState(controller: 0, motionType: 1, reportRateHz: 200))
        emit.yield(.motionEventState(controller: 0, motionType: 2, reportRateHz: 200))
        if wantsMicrophone {
            let current = current
            let capture = MicrophoneCapture { frame in current.stream?.sendMicrophone(frame) }
            do {
                guard try capture.start() else { throw NSError(domain: "PlayStationMicrophone", code: -1) }
                microphone = capture
                await session.connectMicrophone()
            } catch {
                DiagLog.e("PlayStation", "Microphone capture failed: \(error)")
                await session.close()
                throw .stageFailed(.audioStreamStart, errorCode: -1)
            }
        }
    }

    /// Ends the stream (PsConnection.stop of DELOS for Android, which its stop thread runs): the blocking steps (the
    /// microphone's engine; the decoder and the audio output, whose stop waits for a restart of its engine in progress)
    /// run off the main thread, and each step is logged with its time, so a stop that hangs shows the last one that
    /// finished. A stop that takes longer than ``stopWarnMs`` is logged while it hangs, as a PC stream's.
    func stop() async {
        stopped = true
        reconnecting?.cancel()
        reconnecting = nil
        DiagLog.i("PlayStation", "Stopping the stream")
        await slowStopWarning(limitMs: stopWarnMs, warn: { DiagLog.w("Stream", $0) }) {
            var steps = StopSteps()
            if let microphone {
                self.microphone = nil
                await runOnCoreThread("DELOS PlayStation microphone stop") { microphone.stop() }
                steps.done("microphone stopped")
            }
            keepAlive?.cancel()
            keepAlive = nil
            controls.stream = nil
            current.stream = nil
            await session.close()
            steps.done("console session closed")
            let receiver = receiver
            await runOnCoreThread("DELOS PlayStation stop") { receiver.cleanup() }
            steps.done("video and audio released")
            await audioSession.restore()
            steps.done("audio session restored")
        }
        emit.finish()
    }

    /// The console sent nothing for 10 s (Wi-Fi gone for a while, a roam): a new session in the background, and only when
    /// that fails the stream ends (PsConnection.kt:351-352).
    private func silenceReached() {
        guard !stopped, reconnecting == nil else { return }
        reconnecting = Task { [weak self] in
            guard let self else { return }
            let reconnected = await reconnectSession()
            reconnecting = nil
            if !reconnected, !stopped { emit.yield(.terminated(.error(-1))) }
        }
    }

    /// PsConnection.kt reconnect: the old session is closed and a new one opened for up to ``PSReconnect/seconds``
    /// (``PSReconnect/internetSeconds`` when it may go over the internet: a PSN session takes longer to set up), keeping the
    /// stream screen, the decoder and the audio; the console's first frame of the new session is a keyframe. A LAN session
    /// stays on the LAN (a Wi-Fi drop must not become a PSN connection over mobile data) unless the player turned on the
    /// handover to internet play (`ps_internet_handover`); a found console still takes the LAN first.
    private func reconnectSession() async -> Bool {
        guard reconnect.begin(packetSinceLast: receiver.takePacketSinceReconnect()) else {
            DiagLog.i("PlayStation", "No packet after \(PSReconnect.maxQuietReconnects) reconnects")
            return false
        }
        DiagLog.i("PlayStation", "No packet for \(PSReconnect.silenceMs / 1000) s: reconnecting")
        let internetSession = await session.internet
        let handover = !internetSession && self.handover
        let internet = internetSession || handover
        controls.stream = nil
        current.stream = nil
        await session.close()
        // The path may have changed (another access point): Senkusha measures it again, the console is searched for again
        await session.forgetPath()
        let receiver = receiver
        let configure: @Sendable (PSStream) -> Void = { stream in
            receiver.keyframe = { stream.requestKeyframe(rewrittenPictureRejected: $0) }
        }
        let until = ContinuousClock.now + .seconds(internet ? PSReconnect.internetSeconds : PSReconnect.seconds)
        while !stopped, ContinuousClock.now < until {
            do {
                // The resolution is always the player's choice (owner, 2026-12-12): a reconnect never lowers it; the
                // metered state is read again (a handover to mobile data)
                let metered = await NetworkPath.isMetered()
                try await startSession(ctrlTries: 3, internet: internet, handover: handover, metered: metered, configure: configure)
                guard !stopped else { await session.close(); return false }
                guard let stream = await session.stream else { throw PSSession.Failure.stream("no stream") }
                controls.stream = stream
                current.stream = stream
                emit.yield(.connectionStatus(.okay))
                // The new ctrl session has no microphone until it is told again (8.5 step 1)
                if let microphone {
                    await session.connectMicrophone()
                    await session.setMicrophoneMuted(microphone.muted)
                }
                DiagLog.i("PlayStation", "Reconnected")
                return true
            } catch {
                if stopped || error is CancellationError { return false }
                DiagLog.e("PlayStation", "Reconnect: \(error)")
                await session.close()
                try? await Task.sleep(for: .seconds(1))
            }
        }
        return false
    }

    /// The console has no app to quit from here: the stream ends, the game keeps running.
    func quitApp() async -> Bool { false }

    func setRuntimeBitrate(_ kbps: Int) async throws -> Int { active.bitrateKbps }

    func testPorts(_ ports: UInt32) async -> PortTest.Result { await PortTest.run(0) }

    /// Rest mode of the PlayStation stream menu.
    func restMode() async { await session.restMode() }
    /// A press of Create from the stream menu (a handheld's controls may not have it): down, then up 120 ms later.
    func tapCreate() { controls.tap(.share) }

    var microphoneAvailable: Bool { microphone != nil }
    var microphoneMuted: Bool { microphone?.muted ?? true }
    func setMicrophoneMuted(_ muted: Bool) async {
        guard let microphone else { return }
        microphone.muted = muted
        await session.setMicrophoneMuted(muted)
    }
    func setGyroAim(mode: String, horizontal: Int, vertical: Int) { controls.setGyroAim(mode: mode, horizontal: horizontal, vertical: vertical) }

    /// The microphone was muted for the park and is turned on again when the session is taken back.
    private var mutedForPark = false

    /// The app went to the background (``StreamController``'s park, PsSessionPark of DELOS for Android): the session keeps
    /// its heartbeats, acks and controller state, pictures and sound are dropped, and the microphone is muted.
    func park() {
        receiver.park()
        if let microphone, !microphone.muted {
            mutedForPark = true
            Task { await setMicrophoneMuted(true) }
        }
    }

    /// The app is back within the park: sound plays again and the picture from the next keyframe, which is asked for now.
    /// When this device is on another network than when the session opened (a hotspot left for home Wi-Fi), or no packet
    /// arrives within ``resumePacketMs``, the session's path is gone: a new one opens at once, LAN first, instead of waiting
    /// for the silence (PsConnection.resumeParked and PsSessionPark.take of DELOS for Android).
    func takeBack() {
        receiver.takeBack()
        if mutedForPark {
            mutedForPark = false
            Task { await setMicrophoneMuted(false) }
        }
        let session = session
        let current = current
        Task { [weak self] in
            let parked = await session.network
            let now = await Task.detached { PSRoutes.localAddress() }.value
            guard let why = await Self.notTakenBack(parkedNetwork: parked, network: now, quietMs: { current.stream?.quietMs }),
                  let self else { return }
            DiagLog.i("PlayStation", "kept session not taken back: \(why)")
            silenceReached()
        }
    }

    /// A kept session silent for longer than this is closed instead of taken back.
    nonisolated static let parkQuietMs: UInt64 = 5_000
    /// A kept session taken back must show it still streams: a packet at most ``freshPacketMs`` old within this long.
    nonisolated static let resumePacketMs = 2_000
    nonisolated static let freshPacketMs: UInt64 = 1_000

    /// Why a kept session is not taken back, nil when it is (PsSessionPark.take and PsConnection.resumeParked of DELOS for
    /// Android): this device is on another network than when it opened ([parkedNetwork], [network]), it went quiet while it
    /// waited ([quietMs] above ``parkQuietMs``, or nil: the stream is gone), or no packet comes within ``resumePacketMs``.
    nonisolated static func notTakenBack(parkedNetwork: String?, network: String?, quietMs: @Sendable () -> UInt64?,
                                         resumePacketMs: Int = resumePacketMs) async -> String? {
        if !sameNetwork(parkedNetwork, network) { return "this device is on another network now" }
        guard let quiet = quietMs(), quiet <= parkQuietMs else { return "quiet for \(quietMs().map(String.init) ?? "ever") ms" }
        let until = ContinuousClock.now + .milliseconds(resumePacketMs)
        while (quietMs() ?? .max) > freshPacketMs {
            if ContinuousClock.now > until { return "no packet within \(resumePacketMs) ms" }
            try? await Task.sleep(for: .milliseconds(50))
        }
        return nil
    }

    /// Whether a session opened at the address [parked] still has its path at [now]: the same address, and one at all.
    nonisolated static func sameNetwork(_ parked: String?, _ now: String?) -> Bool { parked != nil && parked == now }
}

/// A stream reference that threads off the main actor read (the microphone's audio thread, the keep-alive pings).
final class CurrentPSStream: @unchecked Sendable {
    private let lock = NSLock()
    private var value: PSStream?
    var stream: PSStream? {
        get { lock.withLock { value } }
        set { lock.withLock { value = newValue } }
    }
}

/// What the console sends, on the stream's queue: video into the decoder; audio on its own queue (Android's
/// `PsConnection.AudioSource` thread) through a jitter buffer into the audio output, so neither waits for the other's work.
final class Receiver: PSStreamListener, @unchecked Sendable {
    private let video: VideoOutput
    private let audio: AudioOutput
    private let hdr: Bool
    private let swapChannels: Bool
    private let hevc: Bool
    private let fps: Int
    private let events: AsyncStream<StreamEvent>.Continuation
    /// The audio units' queue: the jitter buffer, Opus decoding and the ring's writer. `jitter`, `audioLogAt` and
    /// `playbackBefore` belong to it.
    private let audioQueue = DispatchQueue(label: "delos.ps.audio", qos: .userInteractive)
    private var jitter: PSAudioJitter
    /// The audio diagnostic's last line and the ring's counts then.
    private var audioLogAt: ContinuousClock.Instant?
    private var playbackBefore = (underruns: 0, staleFrames: 0, overflowFrames: 0)
    /// Set with the audio output, before the first unit.
    private var audioSampleRate = 48_000
    private var audioUnitMs = 10
    private var audioReady = false
    private var videoReady = false
    /// The console's frames on an even clock (it sends no capture time), for phase lock and Tide's pacer.
    private var clock: PSFrameClock
    var keyframe: (@Sendable (Bool) -> Void)?
    /// Set once the stream runs: the console went silent and the stream closed itself (PSStream's watchdog).
    var silent: (@Sendable () -> Void)?
    /// Whether a video or audio packet came since the last reconnect (PsConnection.kt:229 packetSinceReconnect).
    private let packetLock = NSLock()
    private var packetSinceReconnect = true
    /// The bitrate the console aims at (its connection quality message, kilobits per second; nil before the first) and how
    /// often the picture waited for a keyframe (Android `PsConnection.consoleTargetKbps/keyframeWaits`).
    private var targetKbps: Int?
    private var keyframeWaits = 0

    /// The console's own figures for the statistics overlay.
    var consoleFigures: (targetKbps: Int?, keyframeWaits: Int) { packetLock.withLock { (targetKbps, keyframeWaits) } }

    /// Whether a packet came since the last call, and starts the next count.
    func takePacketSinceReconnect() -> Bool {
        packetLock.withLock {
            defer { packetSinceReconnect = false }
            return packetSinceReconnect
        }
    }

    private func packetArrived() { packetLock.withLock { packetSinceReconnect = true } }

    /// While parked, what the console sends is dropped; once taken back, pictures wait for a keyframe (the decoder saw none
    /// of the frames in between), which is asked for again every second until it comes.
    private enum Playback { case playing, parked, awaitingKeyframe(dropped: Int) }
    private var playback = Playback.playing

    func park() {
        packetLock.withLock { playback = .parked }
        if audioReady { audio.stop() }
    }

    func takeBack() {
        packetLock.withLock {
            playback = .awaitingKeyframe(dropped: 0)
            keyframeWaits += 1
        }
        if audioReady { audio.start() }
        keyframe?(false)
    }

    /// Whether a video unit plays: none while parked, and after the park only from a keyframe on. True when it asks for
    /// one more keyframe.
    private func admitVideo(keyFrame: Bool) -> (play: Bool, askKeyframe: Bool) {
        packetLock.withLock {
            switch playback {
            case .playing: return (true, false)
            case .parked: return (false, false)
            case .awaitingKeyframe(let dropped):
                if keyFrame {
                    playback = .playing
                    return (true, false)
                }
                playback = .awaitingKeyframe(dropped: dropped + 1)
                return (false, (dropped + 1) % max(1, fps) == 0)
            }
        }
    }

    private var audioParked: Bool {
        packetLock.withLock { if case .parked = playback { true } else { false } }
    }

    init(video: VideoOutput, audio: AudioOutput, hdr: Bool, hevc: Bool, fps: Int, buffer: (start: Int, max: Int),
         swapChannels: Bool = false, events: AsyncStream<StreamEvent>.Continuation) {
        self.video = video
        self.audio = audio
        self.hdr = hdr
        self.hevc = hevc
        self.fps = fps
        self.events = events
        self.swapChannels = swapChannels
        jitter = PSAudioJitter(startFrames: buffer.start, maxFrames: buffer.max)
        self.buffer = buffer
        clock = PSFrameClock(fps: fps)
    }

    func psStreamStatus(_ text: String) {}

    /// The bitrate the next session asks the console for: DELOS Pearl's bit-rate input until its first frame.
    func configure(bitrateKbps: Int) { video.configure(bitrateKbps: bitrateKbps) }

    /// The chosen audio buffer, and whether the session runs over the internet: one more frame of each then.
    private let buffer: (start: Int, max: Int)
    private var internet = false

    /// A session opened on the LAN or over the internet: the jitter buffer takes the size for it, from the next units on.
    func setInternet(_ internet: Bool) {
        audioQueue.async { [self] in
            guard internet != self.internet else { return }
            self.internet = internet
            let frames = PlayStationSettings.audioBuffer((buffer.start, buffer.max), internet: internet)
            jitter = PSAudioJitter(startFrames: frames.initial, maxFrames: frames.maximum)
        }
    }

    /// Android `PsConnection.onConnectionQuality`: the field carries bits per second.
    func psStreamConnectionQuality(rtt: Double, targetKbps: Int) {
        packetLock.withLock { self.targetKbps = targetKbps / 1000 }
    }

    func psStreamInfo(width: Int, height: Int, videoHeader: [UInt8], audioHeader: [UInt8]?) {
        let format: VideoFormats = hevc ? (hdr ? .hevcMain10 : .hevc) : .h264
        videoReady = video.setup(format: format, width: width, height: height, frameRate: fps)
        if !videoReady { events.yield(.terminated(.error(-1))) }
        if let h = audioHeader, h.count >= 10, !audioReady {
            let channels = max(1, Int(h[0]))
            let rate = Int(h[2]) << 24 | Int(h[3]) << 16 | Int(h[4]) << 8 | Int(h[5])
            let frame = Int(h[6]) << 24 | Int(h[7]) << 16 | Int(h[8]) << 8 | Int(h[9])
            let opus = OpusMultistreamConfiguration(sampleRate: rate, channelCount: channels, streams: 1,
                                                     coupledStreams: channels > 1 ? 1 : 0,
                                                     samplesPerFrame: frame > 0 ? frame : 480, mapping: channels > 1 ? (swapChannels ? [1, 0] : [0, 1]) : [0])
            audioReady = audio.setup(configuration: .stereo, opus: opus)
            audioSampleRate = max(1, rate)
            audioUnitMs = max(1, opus.samplesPerFrame * 1000 / audioSampleRate)
            if audioReady { audio.start() }
        }
    }

    func psStreamProfile(width: Int, height: Int, videoHeader: [UInt8]) {
        let format: VideoFormats = hevc ? (hdr ? .hevcMain10 : .hevc) : .h264
        videoReady = video.setup(format: format, width: width, height: height, frameRate: fps)
        if !videoReady { events.yield(.terminated(.error(-1))) }
    }

    func psStreamVideo(_ unit: PSVideoAccessUnit) {
        guard videoReady else { return }
        packetArrived()
        let admitted = admitVideo(keyFrame: unit.isIDRFrame)
        if admitted.askKeyframe { keyframe?(false) }
        guard admitted.play else { return }
        if video.submit(annexB: unit.data, frameNumber: unit.frameNumber, keyFrame: unit.isIDRFrame, receiveTimeUs: unit.receiveTimeUs,
                        hostTimeUs: clock.sourceTimeUs(index: unit.frameNumber, receivedUs: unit.receiveTimeUs), hdr: hdr) == .needIDRFrame {
            packetLock.withLock { keyframeWaits += 1 }
            keyframe?(unit.referenceRewritten)
        }
    }

    func psStreamVideoLost() {}

    func psStreamAudio(opus: [UInt8], frameIndex: Int) {
        guard audioReady else { return }
        packetArrived()
        guard !audioParked else { return }
        audioQueue.async { [self] in play(opus, frameIndex: frameIndex) }
    }

    func psStreamAudioRepeat(opus: [UInt8], frameIndex: Int) {
        guard audioReady, !audioParked else { return }
        audioQueue.async { [self] in play(jitter.offerRepeat(opus, index: frameIndex)) }
    }

    /// On the audio queue: one unit through the jitter buffer into the output.
    private func play(_ opus: [UInt8], frameIndex: Int) {
        audio.receiveAudioUnit()
        play(jitter.offer(opus, index: frameIndex))
        logAudio()
    }

    private func play(_ units: [[UInt8]?]) {
        // The chosen start depth stays in the output's ring, which this buffer fills at once
        audio.keepSound(ms: jitter.startFrames * audioUnitMs)
        for packet in units {
            if let packet { packet.withUnsafeBytes { audio.decodeAndPlay($0, countUnit: false) } }
            else { audio.decodeAndPlay(nil, countUnit: false) }
        }
    }

    /// Every 5 s while sound comes: the units received, those that came too late to play, concealed or jumped over, the
    /// restarts, then the output's underruns and the sound it dropped, as stale (a late burst over its 60 ms) or for a full
    /// ring.
    private func logAudio(now: ContinuousClock.Instant = .now) {
        guard let since = audioLogAt else { audioLogAt = now; return }
        guard since.duration(to: now) >= .seconds(5) else { return }
        audioLogAt = now
        let units = jitter.takeCounters()
        let health = audio.playbackHealth ?? playbackBefore
        let ms = { (frames: Int) in frames * 1000 / self.audioSampleRate }
        DiagLog.i("Audio", "PS audio 5 s: packets=\(units.received) late=\(units.late) repaired=\(units.repaired) concealed=\(units.concealed) skipped=\(units.skipped) resets=\(units.resets) underruns=\(health.underruns - playbackBefore.underruns) dropped-stale-ms=\(ms(health.staleFrames - playbackBefore.staleFrames)) dropped-full-ms=\(ms(health.overflowFrames - playbackBefore.overflowFrames))")
        playbackBefore = health
    }

    func psStreamRumble(left: Int, right: Int) {
        events.yield(.rumble(controller: 0, lowFrequency: UInt16(left) << 8 | UInt16(left), highFrequency: UInt16(right) << 8 | UInt16(right)))
    }

    func psStreamHapticsRumble(left: Int, right: Int) {
        events.yield(.hapticsRumble(controller: 0, lowFrequency: UInt16(left) << 8 | UInt16(left), highFrequency: UInt16(right) << 8 | UInt16(right)))
    }

    func psStreamHapticsWaveform(_ pcm: [UInt8]) {
        events.yield(.hapticsWaveform(controller: 0, pcm: pcm, sampleRate: 6000))
    }

    func psStreamTriggerEffects(leftMode: Int, rightMode: Int, left: [UInt8], right: [UInt8]) {
        events.yield(.adaptiveTriggers(controller: 0, eventFlags: 0x0C, typeLeft: UInt8(clamping: leftMode),
                                       typeRight: UInt8(clamping: rightMode), left: left, right: right))
    }

    func psStreamPadInfo(red: Int, green: Int, blue: Int, motionReset: Bool) {
        events.yield(.controllerLED(controller: 0, red: UInt8(clamping: red), green: UInt8(clamping: green), blue: UInt8(clamping: blue)))
    }

    func psStreamRtt(ms: Int, varianceMs: Int) {}

    func psStreamConnectionStatus(poor: Bool) { events.yield(.connectionStatus(poor ? .poor : .okay)) }

    func psStreamSilent() {
        if let silent { silent() } else { psStreamEnded(reason: "No packets from the console for \(PSReconnect.silenceMs / 1000) seconds") }
    }

    func psStreamEnded(reason: String) {
        DiagLog.e("PlayStation", reason)
        events.yield(.terminated(.error(-1)))
    }

    /// Off the main thread (``PlayStationLiveStream/stop()``): the audio output's stop waits for a restart of its engine in
    /// progress.
    func cleanup() {
        var steps = StopSteps()
        video.cleanup()
        steps.done("video output released")
        audio.stop()
        steps.done("audio output stopped")
        // The stream is closed: no unit comes any more, and the ones waiting finish before the decoder goes
        audioQueue.sync {}
        steps.done("audio units drained")
        audio.cleanup()
        steps.done("audio output released")
    }
}

/// Logs the steps of a console stream's stop with the time each took, so a stop that hangs shows the last one that finished
/// (the Disconnect that hung on the owner's iPad, 2026-12-12, logged nothing after its start).
private struct StopSteps {
    private var last = ContinuousClock.now

    mutating func done(_ step: String) {
        let now = ContinuousClock.now
        DiagLog.i("PlayStation", "Stop: \(step) in \(Int(last.duration(to: now) / .milliseconds(1))) ms")
        last = now
    }
}

/// The console's Opus units in order (PsConnection.AudioSource of DELOS for Android; it runs on the receiver's audio queue,
/// and the audio output's ring paces the playback): filled to `startFrames` once, then each unit in index order; one missing
/// unit in front of later ones is concealed (nil = Opus PLC), more than one is jumped over; the deepest units go when it holds
/// more than `maxFrames`. After a real gap it refills from scratch, including when the console's index restarted behind the
/// last played unit.
struct PSAudioJitter: Sendable {
    let startFrames: Int
    let maxFrames: Int
    private var queue: [Int: [UInt8]] = [:]
    private var next = -1
    private var lastAcceptedAt: ContinuousClock.Instant?
    private var counters = Counters()

    /// What the buffer did with the units since the last ``takeCounters()``, for the audio diagnostic.
    struct Counters: Equatable {
        var received = 0
        /// Came after their turn to play and were thrown away.
        var late = 0
        /// Missing single units played as Opus concealment.
        var concealed = 0
        /// Missing units jumped over.
        var skipped = 0
        /// Starts from scratch after a gap of more than 200 ms.
        var resets = 0
        /// Lost units that a later packet's copy replaced in time.
        var repaired = 0
    }

    mutating func takeCounters() -> Counters {
        defer { counters = Counters() }
        return counters
    }

    init(startFrames: Int, maxFrames: Int) {
        self.startFrames = max(1, startFrames)
        self.maxFrames = max(self.startFrames, maxFrames)
    }

    private func distance(_ index: Int) -> Int { (index - next) & 0xFFFF }

    /// A copy of an earlier unit: taken only for a unit that is missing and still to be played. Before playback starts a copy
    /// would fill the start depth with older sound and keep the stream late.
    mutating func offerRepeat(_ packet: [UInt8], index raw: Int, now: ContinuousClock.Instant = .now) -> [[UInt8]?] {
        guard next >= 0, distance(raw & 0xFFFF) < 0x8000, queue[raw & 0xFFFF] == nil,
              let lastAcceptedAt, lastAcceptedAt.duration(to: now) <= .milliseconds(200) else { return [] }
        let received = counters.received
        defer {
            counters.received = received
            counters.repaired += 1
        }
        return offer(packet, index: raw, now: now)
    }

    /// Takes one unit and returns what can play now, in order (nil: conceal one lost unit).
    mutating func offer(_ packet: [UInt8], index raw: Int, now: ContinuousClock.Instant = .now) -> [[UInt8]?] {
        let index = raw & 0xFFFF
        counters.received += 1
        // PsConnection.kt:945-947,1018: a 200 ms gap starts the buffer over, rather than concealing stale indices.
        // Check before rejecting late units; otherwise a backwards index discontinuity stays silent until wrap-around.
        if let lastAcceptedAt, lastAcceptedAt.duration(to: now) > .milliseconds(200) {
            let gapMs = Int(lastAcceptedAt.duration(to: now) / .milliseconds(1))
            DiagLog.i("Audio", "PS jitter reset after \(gapMs) ms gap (next=\(next), received=\(index), depth=\(queue.count))")
            queue.removeAll(keepingCapacity: true)
            next = -1
            counters.resets += 1
        }
        if next >= 0, distance(index) > 0x8000 {
            counters.late += 1
            return []
        }
        lastAcceptedAt = now
        if queue[index] == nil { queue[index] = packet }
        while queue.count > maxFrames {
            let oldest = next >= 0 ? queue.keys.min(by: { distance($0) < distance($1) })! : queue.keys.first!
            queue[oldest] = nil
            if next >= 0, oldest == next { next = (next + 1) & 0xFFFF }
        }
        if next < 0 {
            guard queue.count >= startFrames else { return [] }
            // The oldest unit: the one the others are least far ahead of the wrong way (their distances from it stay small)
            func spread(_ k: Int) -> Int { queue.keys.map { ($0 - k) & 0xFFFF }.max()! }
            next = queue.keys.min(by: { spread($0) < spread($1) })!
        }
        var out: [[UInt8]?] = []
        while !queue.isEmpty {
            if let p = queue.removeValue(forKey: next) {
                out.append(p)
                next = (next + 1) & 0xFFFF
                continue
            }
            let first = queue.keys.min(by: { distance($0) < distance($1) })!
            if distance(first) == 1 {
                out.append(nil)
                next = (next + 1) & 0xFFFF
                counters.concealed += 1
            } else {
                counters.skipped += distance(first)
                next = first
            }
        }
        return out
    }
}
