import AVFAudio
import DelosCore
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
    var bitrateKbps: Int? { request.bitrateKbps }

    private let host: String
    private let console: PSRegisteredConsole
    private let request: PSStreamRequest
    private let options: PSStream.Options
    private let session: PSSession
    private let receiver: Receiver
    private let controls: PlayStationInput
    private let emit: AsyncStream<StreamEvent>.Continuation

    /// The microphone for the console's voice chat (the PlayStation setting with the permission granted); nil without one.
    private var microphone: MicrophoneCapture?
    private let wantsMicrophone: Bool
    private let audioSession = PlayStationAudioSession()

    init(host: String, console: PSRegisteredConsole, name: String, request: PSStreamRequest, options: PSStream.Options,
         audioBufferFrames: (start: Int, max: Int), microphone: Bool, swapChannels: Bool = false,
         touchscreenTouchpad: Bool = true, renderer: any VideoRenderer) {
        #if os(tvOS)
        wantsMicrophone = false
        #else
        wantsMicrophone = microphone
        #endif
        self.host = host
        self.console = console
        self.request = request
        self.options = options
        pcName = name
        let (stream, continuation) = AsyncStream<StreamEvent>.makeStream()
        events = stream
        emit = continuation
        session = PSSession(host: host, console: console)
        let watchdog = WatchdogVideoRenderer(renderer: renderer)
        let video = VideoOutput(renderer: watchdog, supportedFormats: DecoderSupport.device)
        let session = session
        statisticsSource = StreamStatisticsSource(video: video.statistics, renderer: renderer, watchdog: watchdog,
                                                  roundTrip: { await session.stream?.estimatedRoundTrip() })
        receiver = Receiver(video: video, audio: AudioOutput(managesAudioSession: false), hdr: request.hdr, hevc: request.codec != .h264,
                            fps: request.fps, buffer: audioBufferFrames, swapChannels: swapChannels, events: continuation)
        controls = PlayStationInput(touchscreenTouchpad: touchscreenTouchpad)
    }

    /// Nothing to do before the connect: the console is woken and its session opened there (Android's PsConnection starts
    /// with the wake too), so the loader tells the real steps instead of an instant platform step.
    func launch(display: DisplayInfo) async throws(LaunchFailure) {
        launched = true
    }

    private var launched = false

    /// Wakes the console and opens its session (loader: wake), then measures the network once per console and starts the
    /// Takion stream (loader: session), as Android's `STAGE_WAKE` and `STAGE_STREAM`.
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
        do {
            try audioSession.prepare(microphone: wantsMicrophone)
            try await session.start(request: request, options: options, listener: receiver, opened: opened,
                                    configure: { stream in receiver.keyframe = { stream.requestKeyframe(rewrittenPictureRejected: $0) } })
        } catch PSSession.Failure.noSessionID {
            // A console just waking: one more try with a fresh session (PsConnection's SESSION_ID_TRIES)
            await session.close()
            do {
                try await session.start(request: request, options: options, listener: receiver, ctrlTries: 3, opened: opened,
                                        configure: { stream in receiver.keyframe = { stream.requestKeyframe(rewrittenPictureRejected: $0) } })
            } catch {
                DiagLog.e("PlayStation", "Connection retry failed: \(error)")
                emit.yield(.stageFailed(.controlStreamStart, errorCode: -1))
                throw .stageFailed(.controlStreamStart, errorCode: -1)
            }
        } catch is CancellationError {
            throw .cancelled
        } catch {
            DiagLog.e("PlayStation", "Connection failed: \(error)")
            emit.yield(.stageFailed(.controlStreamStart, errorCode: -1))
            throw .stageFailed(.controlStreamStart, errorCode: -1)
        }
        guard let stream = await session.stream else { throw .stageFailed(.videoStreamStart, errorCode: -1) }
        DiagLog.i("PlayStation", "Stream started after \(Int(started.duration(to: .now) / .milliseconds(1))) ms")
        controls.stream = stream
        emit.yield(.connectionStarted)
        // The console always takes the controller's motion (its state packet carries gyro and acceleration): the input sends
        // the sensors at 200 Hz as a PC host asks for them (LI_MOTION_TYPE_ACCEL 1, LI_MOTION_TYPE_GYRO 2)
        emit.yield(.motionEventState(controller: 0, motionType: 1, reportRateHz: 200))
        emit.yield(.motionEventState(controller: 0, motionType: 2, reportRateHz: 200))
        if wantsMicrophone {
            let capture = MicrophoneCapture { frame in stream.sendMicrophone(frame) }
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

    func stop() async {
        microphone?.stop()
        microphone = nil
        controls.stream = nil
        await session.close()
        receiver.cleanup()
        audioSession.restore()
        emit.finish()
    }

    /// The console has no app to quit from here: the stream ends, the game keeps running.
    func quitApp() async -> Bool { false }

    func setRuntimeBitrate(_ kbps: Int) async throws -> Int { request.bitrateKbps }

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
}

/// What the console sends, on the stream's queue: video into the decoder, audio through a jitter buffer into the audio output.
final class Receiver: PSStreamListener, @unchecked Sendable {
    private let video: VideoOutput
    private let audio: AudioOutput
    private let hdr: Bool
    private let swapChannels: Bool
    private let hevc: Bool
    private let fps: Int
    private let events: AsyncStream<StreamEvent>.Continuation
    private var jitter: PSAudioJitter
    private var audioReady = false
    private var videoReady = false
    /// The console's frames on an even clock (it sends no capture time), for phase lock and Tide's pacer.
    private var clock: PSFrameClock
    var keyframe: (@Sendable (Bool) -> Void)?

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
        clock = PSFrameClock(fps: fps)
    }

    func psStreamStatus(_ text: String) {}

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
        if video.submit(annexB: unit.data, frameNumber: unit.frameNumber, keyFrame: unit.isIDRFrame, receiveTimeUs: unit.receiveTimeUs,
                        hostTimeUs: clock.sourceTimeUs(index: unit.frameNumber, receivedUs: unit.receiveTimeUs), hdr: hdr) == .needIDRFrame {
            keyframe?(unit.referenceRewritten)
        }
    }

    func psStreamVideoLost() {}

    func psStreamAudio(opus: [UInt8], frameIndex: Int) {
        guard audioReady else { return }
        audio.receiveAudioUnit()
        for packet in jitter.offer(opus, index: frameIndex) {
            if let packet { packet.withUnsafeBytes { audio.decodeAndPlay($0, countUnit: false) } }
            else { audio.decodeAndPlay(nil, countUnit: false) }
        }
    }

    func psStreamRumble(left: Int, right: Int) {
        events.yield(.rumble(controller: 0, lowFrequency: UInt16(left) << 8 | UInt16(left), highFrequency: UInt16(right) << 8 | UInt16(right)))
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

    func psStreamEnded(reason: String) {
        DiagLog.e("PlayStation", reason)
        events.yield(.terminated(.error(-1)))
    }

    func cleanup() {
        video.cleanup()
        audio.stop()
        audio.cleanup()
    }
}

/// One owner prepares the category before the first STREAMINFO starts playback, and restores it after both engines stop.
@MainActor private final class PlayStationAudioSession {
    #if !os(macOS)
    private var previous: (AVAudioSession.Category, AVAudioSession.Mode, AVAudioSession.CategoryOptions)?
    #endif

    func prepare(microphone: Bool) throws {
        #if !os(macOS)
        guard previous == nil else { return }
        let session = AVAudioSession.sharedInstance()
        previous = (session.category, session.mode, session.categoryOptions)
        do {
            #if os(iOS)
            if microphone {
                try session.setCategory(.playAndRecord, mode: .voiceChat, options: [.defaultToSpeaker, .allowBluetoothA2DP, .mixWithOthers])
                try session.setAllowHapticsAndSystemSoundsDuringRecording(true)
            } else {
                try session.setCategory(.playback, mode: .moviePlayback)
            }
            #else
            try session.setCategory(.playback, mode: .moviePlayback)
            #endif
            try session.setPreferredIOBufferDuration(0.005)
            try session.setActive(true)
        } catch {
            DiagLog.e("Audio", "PlayStation audio session setup failed: \(error)")
            restore()
            throw error
        }
        DiagLog.i("Audio", "PlayStation audio session active (microphone=\(microphone))")
        #endif
    }

    func restore() {
        #if !os(macOS)
        guard let previous else { return }
        self.previous = nil
        let session = AVAudioSession.sharedInstance()
        do {
            try session.setActive(false, options: .notifyOthersOnDeactivation)
            try session.setCategory(previous.0, mode: previous.1, options: previous.2)
        } catch { DiagLog.e("Audio", "PlayStation audio session restore failed: \(error)") }
        #endif
    }
}

/// The console's Opus units in order (PsConnection.AudioSource of DELOS for Android, without its own thread: the audio output's
/// ring paces the playback): filled to `startFrames` once, then each unit in index order; one missing unit in front of later ones
/// is concealed (nil = Opus PLC), more than one is jumped over; the deepest units go when it holds more than `maxFrames`.
/// After a real gap it refills from scratch, including when the console's index restarted behind the last played unit.
struct PSAudioJitter: Sendable {
    let startFrames: Int
    let maxFrames: Int
    private var queue: [Int: [UInt8]] = [:]
    private var next = -1
    private var lastAcceptedAt: ContinuousClock.Instant?

    init(startFrames: Int, maxFrames: Int) {
        self.startFrames = max(1, startFrames)
        self.maxFrames = max(self.startFrames, maxFrames)
    }

    private func distance(_ index: Int) -> Int { (index - next) & 0xFFFF }

    /// Takes one unit and returns what can play now, in order (nil: conceal one lost unit).
    mutating func offer(_ packet: [UInt8], index raw: Int, now: ContinuousClock.Instant = .now) -> [[UInt8]?] {
        let index = raw & 0xFFFF
        // PsConnection.kt:945-947,1018: a 200 ms gap starts the buffer over, rather than concealing stale indices.
        // Check before rejecting late units; otherwise a backwards index discontinuity stays silent until wrap-around.
        if let lastAcceptedAt, lastAcceptedAt.duration(to: now) > .milliseconds(200) {
            let gapMs = Int(lastAcceptedAt.duration(to: now) / .milliseconds(1))
            DiagLog.i("Audio", "PS jitter reset after \(gapMs) ms gap (next=\(next), received=\(index), depth=\(queue.count))")
            queue.removeAll(keepingCapacity: true)
            next = -1
        }
        if next >= 0, distance(index) > 0x8000 { return [] }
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
            if distance(first) == 1 { out.append(nil); next = (next + 1) & 0xFFFF } else { next = first }
        }
        return out
    }
}
