import DelosCore
import DelosData
import DelosHost
import DelosInput
import DelosMedia
import Foundation

/// The real steps of a stream (`NvConnection.startApp` and the stream start of DELOS for Android): ask the PC again
/// over its pinned connection, launch the app (resume it when it already runs; another running app is never quit here), then connect
/// the streaming core with the video and audio outputs.
@MainActor
final class LiveStream: StreamSteps {
    let pcName: String
    private(set) var appName: String
    let events: AsyncStream<StreamEvent>
    var input: (any StreamInputSink)? { session }
    private(set) var serverCommands: [String] = []
    let statisticsSource: (any StreamReadings)?

    private let hosts: HostStore
    private let hostID: String
    private let appID: Int
    private let session: StreamSession
    private let video: VideoOutput
    /// The host's Remote Input: the video output is never set up, the host's one black picture is dropped (``NoPictureSink``).
    private let inputOnly: Bool
    private let formats: VideoFormats
    private let settings: StreamSettings
    private var client: (HostClient, HostPin)?
    private var plan: (server: ServerInformation, configuration: StreamConfiguration)?
    private let toast: @MainActor (String, ToastKind) -> Void
    private(set) var clipboard: ClipboardSync?
    /// The audio session that moves the sound off a USB DualSense (`checkbox_sound_on_device`); nil when the stream's
    /// sound follows the system's output and ``AudioOutput`` keeps its own session.
    private let audioSession: PlayStationAudioSession?
    private let audio: AudioOutput

    /// - Parameters:
    ///   - settings: the current profile's stream settings (Settings → Stream).
    ///   - inputOnly: the app is the host's Remote Input (``HostApp/isInputOnly``): no decoder, no key frame requests, no statistics.
    ///   - test: the phase of the stream test this connection is (nil: none).
    ///   - toast: shows a toast over the stream (the clipboard sync's reports).
    init(
        hosts: HostStore, hostID: String, appID: Int, settings: StreamSettings, renderer: any VideoRenderer,
        inputOnly: Bool = false, test: StreamTestRecorder? = nil,
        toast: @escaping @MainActor (String, ToastKind) -> Void = { _, _ in }
    ) {
        self.toast = toast
        self.hosts = hosts
        self.settings = settings
        self.hostID = hostID
        self.appID = appID
        self.inputOnly = inputOnly
        pcName = hosts.host(hostID)?.name ?? L("stream_result_default_pc")
        appName = hosts.apps[hostID]?.first { $0.id == appID }?.title ?? ""
        formats = DecoderSupport.device
        let watchdog = WatchdogVideoRenderer(renderer: renderer)
        let video = VideoOutput(renderer: watchdog, supportedFormats: formats, test: test)
        // `checkbox_sound_on_device` (DelosStreamActivity.java:1099-1102, AndroidAudioRenderer.java:158-166): the stream's
        // sound leaves a plugged-in DualSense for the device's speaker or headphones, as a console stream's does
        let soundOnDevice = Self.soundOnDevice(settings)
        audioSession = soundOnDevice ? PlayStationAudioSession(soundOnDevice: true) : nil
        let audio = soundOnDevice ? AudioOutput(managesAudioSession: false, avoidsDualSenseOutput: true) : AudioOutput()
        self.video = video
        self.audio = audio
        session = StreamSession(videoSink: inputOnly ? NoPictureSink() : video, audioSink: audio)
        // Debug builds: the throughput line reads the core's FEC and reordering counters of this stream (weakly: the line
        // is global and must not keep a finished stream's renderer alive)
        StreamPerf.standard?.setPacketSource { [weak session] in session?.videoStatistics() }
        statisticsSource = inputOnly ? nil : StreamStatisticsSource(video: video.statistics, renderer: renderer, session: session, watchdog: watchdog,
                                                  audio: { [weak audio] in audio?.playbackState }, test: test,
                                                  audioHealth: { [weak audio] in audio?.playbackHealth })
        events = session.events
    }

    func whenNetworkPauses(_ tell: @escaping @Sendable () -> Void) { audio.whenNetworkPauses(tell) }

    func launch(display: DisplayInfo) async throws(LaunchFailure) {
        // A fresh answer: whether the PC is there, still knows this device, and what it runs
        await hosts.refresh(hostID)
        guard let record = hosts.host(hostID), record.reachability != .offline else { throw .offline }
        guard record.lastReplyVerified else { throw .notPaired }
        let client: HostClient, pin: HostPin
        do {
            (client, _, pin) = try hosts.pairedClient(hostID)
        } catch {
            throw .offline
        }
        var app = hosts.apps[hostID]?.first { $0.id == appID }
        if app == nil { app = try? await hosts.loadApps(hostID).first { $0.id == appID } }
        guard let app else { throw .appNotFound }
        appName = app.title

        // A metered network (NWPathMonitor: expensive or constrained) streams at the metered bitrate
        let metered = await NetworkPath.isMetered()
        // Asked at every start, a reconnect's too: a VPN may have come or gone
        let location = await HostRoute.location(of: client.address.host)
        let plan = StreamPlan(
            app: app, settings: settings, display: StreamResolution(width: display.pixelWidth, height: display.pixelHeight),
            decodable: formats, refreshRate: display.maxFramesPerSecond,
            displaySupportsHDR: HDRDisplay.isSupported, hostSupportsHDR: record.streamsHDR,
            virtualDisplayReady: record.virtualDisplay?.capable == true && record.virtualDisplay?.driverReady == true,
            metered: metered, audioRoute: .current, largeScreen: display.largeScreen, location: location)
        let nvidia = record.isNvidiaServer
        // What goes out (GeForce Experience gets 0 above 60 fps in the launch query): the throughput lines start from it.
        // The upscaler and Picture in Picture are what the stream starts with (the app's own settings over the profile's)
        StreamPerf.standard?.note(String(
            format: "launch mode=%dx%dx%g fps=%d refresh=%d pacing=%@ %@ bitrate=%d nvidia=%d %@ pip=%d", plan.request.width,
            plan.request.height, plan.request.frameRate, plan.configuration.fps, display.maxFramesPerSecond,
            settings.framePacing.rawValue, StreamPerf.launchText(settings.framePacing), plan.configuration.bitrateKbps,
            nvidia ? 1 : 0, StreamPerf.launchText(settings.upscalerSettings), settings.bool(.enablePip) ? 1 : 0))
        var sessionURL: String?
        let choice = LaunchChoice.of(app: appID, running: record.runningAppID, inputOnly: app.isInputOnly)
        // Never quit another app unasked: the library's game menu is the confirmed way to quit it and start this one
        if choice == .otherAppRunning { throw .otherAppRunning }
        // A PC that is unlocking or whose server is still starting does not answer at first: it is asked again
        // (NvConnection.java:413-458, DelosStreamActivity.java:1657-1664)
        for attempt in 0... {
            do {
                switch choice {
                case .resume: sessionURL = try await client.resume(plan.request, nvidiaServer: nvidia, pin: pin)
                default: sessionURL = try await client.launch(plan.request, nvidiaServer: nvidia, pin: pin)
                }
                break
            } catch where LaunchRetry.isUnanswered(error) {
                let test = await PortTest.run(PortTest.launchPorts)
                if let failure = LaunchRetry.after(attempt: attempt, test: test) { throw failure }
                waiting?()
                try? await Task.sleep(for: LaunchRetry.pause)
                if Task.isCancelled { throw .offline }
            } catch {
                throw choice == .resume ? Self.resumeFailure(error) : Self.launchFailure(error)
            }
        }
        self.client = (client, pin)
        clipboard = ClipboardSync(options: ClipboardSync.Options(settings), host: PairedClipboardHost(client: client, pin: pin), toast: toast)
        // The PC's commands for the menu's Commands page and what it lets this device do: asked in the background, the stream does not
        // wait for them
        Task { [weak self] in
            guard let reply = try? await client.serverInfo(pin: pin), reply.source == .pinnedHTTPS else { return }
            self?.serverCommands = reply.info.serverCommands
            self?.inputPermission.answered(reply.info.permission)
        }
        self.plan = (StreamPlan.serverInformation(record, address: client.address, sessionURL: sessionURL), plan.configuration)
        warnings = StreamWarnings.of(settings: settings, decodable: formats, displaySupportsHDR: HDRDisplay.isSupported, metered: metered,
                                     hdrUnsupportedByHost: plan.hdrUnsupportedByHost)
    }

    /// Called each time the PC did not answer the launch and is asked again (the loader's "unlocking" lines).
    var waiting: (@MainActor () -> Void)?
    /// The warnings of this launch (``StreamWarnings``); empty before ``launch(display:)``.
    private(set) var warnings: [String] = []
    /// The bitrate the stream was set up with.
    var bitrateKbps: Int? { plan?.configuration.bitrateKbps }
    /// The video the PC set up, once ``connect()`` returned.
    private(set) var negotiatedVideo: NegotiatedVideo?

    func testPorts(_ ports: UInt32) async -> PortTest.Result {
        await PortTest.run(ports)
    }

    func connect() async throws(StreamError) {
        guard let plan else { throw .cancelled }
        // The session is set up before the core sets up the audio output, as a console stream's (PlayStationLiveStream)
        try? await audioSession?.prepare(microphone: false)
        video.configure(
            bitrateKbps: plan.configuration.bitrateKbps, colorSpace: plan.configuration.colorSpace,
            colorRange: plan.configuration.colorRange)
        do {
            try await session.start(server: plan.server, configuration: plan.configuration)
        } catch {
            await audioSession?.restore()
            throw error
        }
        negotiatedVideo = await session.negotiatedVideo
        inputPermission.connected()
        // `checkbox_prevent_packet_loss`: empty payloads keep the device's Wi-Fi awake between frames
        if settings.bool(.preventPacketLoss) { await session.keepWiFiAwake() }
    }

    private lazy var inputPermission = InputPermissionLink { [session] in session.inputPermission($0) }

    /// Tells the session what the PC lets this device do once the stream runs and the PC has said it, whichever comes last.
    struct InputPermissionLink {
        let tell: (Int) -> Void
        private var runs = false
        /// `Permission` of this launch's own serverinfo; nil before it answered. Never the stored PC's: the player may have changed it since.
        private var permission: Int?

        init(tell: @escaping (Int) -> Void) { self.tell = tell }

        mutating func connected() {
            runs = true
            if let permission { tell(permission) }
        }

        mutating func answered(_ permission: Int?) {
            self.permission = permission
            if runs, let permission { tell(permission) }
        }
    }

    func stop() async {
        await session.stop()
        await audioSession?.restore()
    }

    /// Whether the stream's sound leaves a USB DualSense for the device (`checkbox_sound_on_device`, on by default as on
    /// Android, PreferenceConfiguration.java:909): only where the device can move it ([device],
    /// ``DeviceHardware/dualSenseAudio``); elsewhere the setting is hidden and the sound follows the system's output.
    static func soundOnDevice(_ settings: StreamSettings, device: Bool = DeviceHardware.dualSenseAudio) -> Bool {
        device && settings.bool(.soundOnDevice)
    }

    func quitApp() async -> Bool {
        guard let (client, pin) = client else {
            DiagLog.w("Quit", "Quit from the stream menu: the stream has no PC to ask")
            return false
        }
        DiagLog.i("Quit", "Quit from the stream menu")
        return await QuitRequest.send { try await client.cancel(pin: pin) }
    }

    /// Vibepollo's paired HTTPS command (`NvConnection.setRuntimeBitrate`, NvConnection.java:508-513) to the PC this
    /// stream was launched on.
    func setRuntimeBitrate(_ kbps: Int) async throws -> Int {
        guard let (client, pin) = client else { throw HostError.unreachable("not launched") }
        return try await client.setRuntimeBitrate(kbps, pin: pin)
    }

    // MARK: The PC's answers (NvConnection.startApp)

    /// A launch the PC refused (`NvConnection.java` hands the status to `stageFailed`, StreamResult.kt:112-180).
    static func launchFailure(_ error: any Error) -> LaunchFailure {
        switch error {
        case HostError.hostStatus(403, _): .denied
        case HostError.hostStatus(401, _), HostError.httpStatus(401): .unauthorized
        default: .launchFailed(detail: detail(error))
        }
    }

    static func resumeFailure(_ error: any Error) -> LaunchFailure {
        switch error {
        case HostError.hostStatus(470, _): .resumeForeign(code: 470)
        case HostError.hostStatus(525, _): .appMinimized
        case HostError.hostStatus(403, _): .denied
        case HostError.hostStatus(401, _), HostError.httpStatus(401): .unauthorized
        default: .resumeFailed(detail: detail(error))
        }
    }

    /// The technical text behind Details: the host's own message and status, or the error.
    static func detail(_ error: any Error) -> String {
        switch error {
        case let HostError.hostStatus(code, message?): "\(message) (\(code))"
        default: String(describing: error)
        }
    }
}

/// The device's sound while a stream has it (``PlayStationAudioSession``).
@MainActor
protocol StreamAudioSession: AnyObject {
    func prepare(microphone: Bool) async throws
    func restore() async
}

extension PlayStationAudioSession: StreamAudioSession {}

/// What a launch does with what the PC runs. Quitting another app is the player's choice, made in the library's game
/// menu before the stream opens; a launch, a retry and the return from the background never make it.
enum LaunchChoice: Equatable {
    case launch, resume, otherAppRunning

    /// [running]: the app id the PC reports (0: none). [inputOnly]: the app is the host's Remote Input, which starts beside the running
    /// one (`NvConnection.launchStep`).
    static func of(app: Int, running: Int, inputOnly: Bool = false) -> LaunchChoice {
        running == 0 ? .launch : running == app ? .resume : inputOnly ? .launch : .otherAppRunning
    }
}
