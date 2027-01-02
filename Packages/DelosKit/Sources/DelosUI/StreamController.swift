import DelosCore
import DelosData
import DelosHost
import DelosInput
import DelosMedia
import Foundation
#if DELOS_XBOX_CLOUD
import DelosXbox
#endif
import Observation
import OSLog

/// The display a stream is shown on, in pixels.
struct DisplayInfo: Equatable, Sendable {
    var pixelWidth: Int
    var pixelHeight: Int
    /// The highest refresh rate (120 on ProMotion iPhones and iPads).
    var maxFramesPerSecond: Int
    /// An iPad, Apple TV or Mac (``DeviceHardware/largeScreen``): the default resolution is its shape at 1080 lines.
    var largeScreen = false

    /// The display without a camera cutout's band ([free], ``StreamDevice/cutoutFree``): the picture's room beside the cutout, whose shape
    /// the default resolution takes.
    func beside(_ free: StreamResolution?) -> DisplayInfo {
        guard let free else { return self }
        var info = self
        (info.pixelWidth, info.pixelHeight) = (free.width, free.height)
        return info
    }
}

/// The steps of one stream that talk to the PC and the streaming core. ``LiveStream`` is the real one; tests drive
/// the ``StreamController`` with a fake. Each instance is one attempt: Try again makes a new one.
@MainActor
protocol StreamSteps: AnyObject {
    var pcName: String { get }
    var appName: String { get }
    /// The core's reports of this attempt; must exist before ``connect()``.
    var events: AsyncStream<StreamEvent> { get }
    /// Where input goes once the stream runs; nil without a real session.
    var input: (any StreamInputSink)? { get }
    var statisticsSource: (any StreamReadings)? { get }
    /// The names of the PC's server commands (Vibepollo and Apollo configure them); a command's number is its position.
    var serverCommands: [String] { get }
    /// Asks the PC and launches the app, or resumes it when it already runs.
    func launch(display: DisplayInfo) async throws(LaunchFailure)
    /// Connects the streaming core; returns once video and audio flow.
    func connect() async throws(StreamError)
    /// Disconnects; the app keeps running on the PC.
    func stop() async
    /// Asks the PC to quit the app; false when it did not.
    func quitApp() async -> Bool
    /// Vibepollo's live bitrate change of the running stream; returns the bitrate the host applied (``StreamBitrate``).
    func setRuntimeBitrate(_ kbps: Int) async throws -> Int
    /// The clipboard sync with the PC once ``launch(display:)`` knows it; nil before and without one.
    var clipboard: ClipboardSync? { get }
    /// Called each time the PC did not answer the launch and is asked again (the loader's "unlocking" lines).
    var waiting: (@MainActor () -> Void)? { get set }
    /// The technical line of what ended or failed the stream, where the steps know more than the core's code; nil otherwise.
    var failureDetail: String? { get }
    /// What the launch warns about (``StreamWarnings``), known once ``launch(display:)`` returned.
    var warnings: [String] { get }
    /// The bitrate the stream was set up with, in kbps; nil before the launch.
    var bitrateKbps: Int? { get }
    /// The video format and size the PC set up, once ``connect()`` returned; nil before and without a real session.
    var negotiatedVideo: NegotiatedVideo? { get }
    /// Of a console that starts its video again right after the first pictures: the size asked of it, zero for its own choice; nil for every other
    /// stream (``LaunchFlow``).
    var askedPicture: LaunchVideo.Size? { get }
    /// The core's connection test of [ports] (``PortTest``).
    func testPorts(_ ports: UInt32) async -> PortTest.Result
    /// Calls `tell` once, on any thread, when the network turns out to pause again and again (``AudioStalls``).
    func whenNetworkPauses(_ tell: @escaping @Sendable () -> Void)
}

extension StreamSteps {
    func whenNetworkPauses(_ tell: @escaping @Sendable () -> Void) {}

    /// Attempts without a video renderer (including lifecycle tests) have no presentation telemetry.
    var statisticsSource: (any StreamReadings)? { nil }
    var serverCommands: [String] { [] }
    var failureDetail: String? { nil }
    /// Without a PC that answers, a bitrate change is a command the host does not have (``BitrateFailure/unsupported``).
    func setRuntimeBitrate(_ kbps: Int) async throws -> Int { throw HostError.httpStatus(404) }
    var clipboard: ClipboardSync? { nil }
    var waiting: (@MainActor () -> Void)? {
        get { nil }
        set {}
    }
    var warnings: [String] { [] }
    var bitrateKbps: Int? { nil }
    var negotiatedVideo: NegotiatedVideo? { nil }
    var askedPicture: LaunchVideo.Size? { nil }
    /// Without the network the test cannot tell anything.
    func testPorts(_ ports: UInt32) async -> PortTest.Result { .inconclusive }
}

/// One stream on the screen (`DelosStreamActivity` with `StreamLoader` of DELOS for Android): launch, the connecting
/// stages, the running stream with its input, the stream menu, leaving, and the result of a stream that failed.
@MainActor
@Observable
final class StreamController {
    enum Phase: Equatable {
        /// Waiting for the display, launching and connecting.
        case connecting
        case streaming
        /// Disconnecting or quitting; the text says which.
        case leaving(String)
        /// The stream failed or ended with an error: the result overlay.
        case failed(ResultText)
        /// Over: the screen goes back.
        case ended
    }

    private(set) var phase = Phase.connecting {
        // The keyboards belong to the running stream: not over the loader, the exit or the result overlay
        didSet {
            guard phase != .streaming else { return }
            systemKeyboardShown = false
            closeFullKeyboard()
            switch phase {
            case .leaving: test?.end(.left)
            case .ended: test?.end(.closed)
            case .failed: test?.end(.failed)
            case .connecting, .streaming: break
            }
        }
    }
    /// "Calling up <PC>" and the line of the current stage.
    private(set) var greeting = ""
    /// The game's name (the launch scene's title).
    var appName: String { steps.appName }
    /// The leaving that runs is Quit app (the exit scene's icon and text).
    private(set) var leavingQuit = false
    /// The leaving that runs comes from the stream menu: the exit scene plays, and the stream ends after ``leavingHold``.
    private(set) var leavingScene = false
    /// When the exit scene had nothing left to wait for: at once with Disconnect, once the PC has answered with Quit app
    /// (``quitWait`` at most); nil while it waits.
    private(set) var leavingOver: Date?
    /// An intentional client-side end is not a host-closed notification (Android StreamResult.kt).
    private(set) var endedByClient = false
    /// The PC's name (the exit scene's second line).
    var pcName: String { steps.pcName }
    /// How long a leaving from the stream menu keeps the exit scene up at least (`StreamExit`: 1.5 s, 0.7 s with reduced
    /// motion); the screen sets it. Zero: the stream ends at once.
    @ObservationIgnored var leavingHold: Duration = .zero
    /// How long the exit scene still fades after the PC has quit the game (``ExitLook/fade(reduced:)``); the screen sets it.
    @ObservationIgnored var leavingFade: Duration = .zero
    /// How long the exit scene waits for the PC to quit the game after ``leavingHold`` (Shell.kt:566, `waited < 25_000`).
    @ObservationIgnored var quitWait: Duration = .seconds(25)
    /// How long a new attempt waits for the stream before it, and when the loader says so (tests shorten them).
    @ObservationIgnored var previousStreamPatience = StreamStops.patience
    @ObservationIgnored var previousStreamToldAfter = StreamStops.toldAfter
    private(set) var line = ""
    /// The loader's progress, 0…1: each stage adds 8 % up to 92 %, the running stream fills it (Android's
    /// `StreamLoader`).
    private(set) var progress = 0.0
    /// The video format and size the PC set up for the running stream (the launch card's parameters); nil until then.
    private(set) var negotiatedVideo: NegotiatedVideo?
    private(set) var menuOpen = false
    private var menuLeaving = false
    var menuVariant: StreamMenuVariant = .pc
    var playStationActions: (any PlayStationStreamActions)?
    var playStationSettings = PlayStationSettings()
    /// What the statistics overlay shows: nothing, the full panel or the compact line (the Statistics page switches them).
    private(set) var statisticsOverlay = StatisticsOverlay.off
    /// The statistics overlay's size in percent (``StatsSize``), set live by the Statistics page.
    private(set) var statisticsSize = StatsSize.defaultPercent
    /// The mode the Statistics page turns the overlay back on in: the page's last Full or Compact while it is off (Android
    /// `PageRows` `offCompact`, StreamMenuRoot.kt:893-917). Set when the page opens.
    @ObservationIgnored private var statisticsOffCompact = false
    /// The PC's Remote Input (``HostApp/isInputOnly``): the stream takes input only and never has a picture. Nothing about a picture is
    /// offered, and no Quit, which would end the app it only joined on the PC.
    let inputOnly: Bool
    /// The popover of the stream menu: which page is open and what has the focus in it.
    let menu = StreamMenuState()
    let screenshot = StreamScreenshot()
    /// Takes the screenshot over the stream, set by the screen, which has the sound and the toasts.
    @ObservationIgnored var screenshotOverStream: (@MainActor () -> Void)?
    /// The stream's first-use hints and the stream menu's (``StreamFirstUseHints``).
    let firstUse = StreamFirstUseHints()
    /// The live bitrate of the stream (the Bitrate page's Apply, ``applyBitrate(_:)``).
    let bitrate = StreamBitrate()
    /// What this device can do for the menu's tiles and pages (the brightness needs a device to set it on).
    let capabilities: StreamMenuCapabilities
    /// The screen's brightness in percent, in steps of 5 (the Brightness page's slider).
    private(set) var brightnessPercent = 100
    /// The system keyboard is wanted over the stream (More's Open system keyboard): it is raised while the menu is closed.
    @ObservationIgnored var playCue: (@MainActor (Cue) -> Void)?
    private(set) var systemKeyboardShown = false
    /// The Delos full keyboard (the Keyboard tile): over the stream, it takes the controllers while it is up.
    let fullKeyboard: FullKeyboardState
    /// The profile's keyboard settings: sticky modifiers and vibration (`checkbox_enable_sticky_modifier_key_virtual_keyboard`,
    /// `checkbox_vibrate_keyboard`).
    @ObservationIgnored var keyboardOptions = FullKeyboardOptions()
    /// Plays the keyboard's vibrations (iPhone and iPad; the screen sets it).
    @ObservationIgnored var keyboardHaptic: (@MainActor (KeyHaptic) -> Void)?
    private(set) var statistics: StreamStatistics?
    /// "Poor connection" or "Slow connection" over the running stream while the core judges it so (``StreamWarnings``).
    private(set) var connectionNotice: String?
    /// The profile turned the stream's warnings off (`checkbox_disable_warnings`); the screen sets it.
    @ObservationIgnored var warningsDisabled = false
    /// The launch's warnings were shown for this stream.
    @ObservationIgnored private var warned = false
    /// The inputs the player was told the PC does not allow: once per stream, not again when it connects again after the background.
    @ObservationIgnored private var toldInputs: Set<HostInput> = []

    /// The stream's bitrate now: what the Bitrate page applied last, else what the stream was set up with.
    var currentBitrateKbps: Int { bitrate.appliedKbps ?? steps.bitrateKbps ?? 0 }

    @ObservationIgnored private let makeSteps: @MainActor () -> any StreamSteps
    @ObservationIgnored private var steps: any StreamSteps
    /// The Send keys page's combinations: the built-in ones unless the profile cleared them, then the profile's custom ones
    /// (`SpecialKeys.combinations` of DELOS for Android, ``StreamSpecialKeys``); the screen sets them.
    @ObservationIgnored var specialKeys: [SpecialKeys.Option] = SpecialKeys.all
    /// The profile's custom key file could not be read past some combination: the Send keys page says so when it opens.
    @ObservationIgnored var specialKeysFailed = false
    /// Shows a toast over the stream: its text, its kind and how long it stays (``ToastTiming/streamShortMs`` or
    /// ``ToastTiming/streamLongMs``, Android's `DelosToast.SHORT` and `LONG` of a stream).
    @ObservationIgnored var toast: (@MainActor (String, ToastKind?, Double) -> Void)?
    @ObservationIgnored private var display: DisplayInfo?
    @ObservationIgnored private var attempt: Task<Void, Never>?
    @ObservationIgnored private var listener: Task<Void, Never>?
    /// Identifies the current attempt: what an attempt reports or returns after it ended is ignored.
    @ObservationIgnored private var attemptID = 0
    /// Samples the reused renderer before each attempt connects, not after its first frame.
    @ObservationIgnored var presentedFrames: (@MainActor () async -> Int)?
    /// The guided stream test this stream runs (``StreamTestRun``); nil for every other stream.
    @ObservationIgnored var test: StreamTestRun?
    /// Called before each attempt contacts the PC, once the connection before it has stopped: the test changes its renderer
    /// then, when nothing draws with it.
    @ObservationIgnored var prepareAttempt: (@MainActor () -> Void)?
    private(set) var firstFrameBaseline = 0
    var askedPicture: LaunchVideo.Size? { steps.askedPicture }
    /// The stop of the attempts that ended. The core runs one connection at a time, so the next attempt launches only
    /// once this is over.
    @ObservationIgnored private var cleanup: Task<Void, Never>?
    /// The stop of the current ``steps``, once it began: an attempt stops once, whoever ends it first.
    @ObservationIgnored private var stopping: Task<Void, Never>?
    /// The running stops of every stream (``StreamStops/shared`` for the app's streams): a new attempt contacts the PC only once
    /// earlier streams' stops and Quit game are over (DelosStreamActivity.java:1643-1651, `stageStarting`).
    @ObservationIgnored private let stops: StreamStops
    /// How long after the connection started the first presented frame may take (``noFrameMs``; tests shorten it).
    @ObservationIgnored var noFrameDeadline = Duration.milliseconds(StreamController.noFrameMs)
    /// The connection's own first-frame budget (common-c's FIRST_FRAME_TIMEOUT_SEC), which already covers the network:
    /// `NO_FRAME_MS` of StreamResult.kt.
    static let noFrameMs = 10_000
    @ObservationIgnored private var statisticsTask: Task<Void, Never>?
    @ObservationIgnored private(set) var input: GameInput?
    var rumbleConfiguration = RumbleConfiguration() {
        didSet { input?.rumbleConfiguration = rumbleConfiguration }
    }
    /// The touch screen, the pencil and the local pointer while the input runs (StreamController+Touch.swift).
    @ObservationIgnored var touchScreen: TouchScreen?
    /// The profile's touch and pointer settings; the picture the touches are measured against; where the surface was laid
    /// out; whether the stream is on another screen than the touches (only the trackpad modes work then).
    @ObservationIgnored var touchOptions = TouchOptions()
    @ObservationIgnored var touchPicture: TouchPicture?
    @ObservationIgnored var touchArea: TouchArea?
    @ObservationIgnored var touchOnExternalDisplay = false
    /// Where the zoom and pan are kept between streams (nil: nowhere).
    @ObservationIgnored var zoomStore: ZoomPanStore?
    /// Called with a touch mode the menu chose when the profile remembers it; with the zoom mode turned on or off (the
    /// screen's notice); and by a four-finger tap, which toggles the full keyboard.
    @ObservationIgnored var touchModeChosen: (@MainActor (TouchMode) -> Void)?
    @ObservationIgnored var zoomNotice: (@MainActor (Bool) -> Void)?
    @ObservationIgnored var fullKeyboardToggle: (@MainActor () -> Void)?
    /// What the menu's touch rows show, and how the picture is zoomed.
    var touchMode = TouchMode.multiTouch
    var zoomOn = false
    var touchSensitivityOn = false
    var videoZoom = VideoZoom()
    @ObservationIgnored private var swipe = MenuSwipe()
    /// How the stream menu opens (the profile's `ui_stream_menu_buttons` and `ui_stream_menu_swipe`).
    @ObservationIgnored private let menuButtons: Set<ShortcutButton>
    @ObservationIgnored let menuSwipe: Bool
    /// The profile's controller, keyboard and mouse settings for the stream's input (the More page's gyro smoothing changes it).
    var controllerOptions = ControllerOptions()
    /// Called with what the input asks the screen to show (``GameInput/Event``: the mouse emulation, a controller
    /// announced as a generic one).
    @ObservationIgnored var inputNotice: (@MainActor (GameInput.Event) -> Void)?
    /// The keyboard and the mouse reach the PC (Control + Alt + Shift + Z releases them): the pointer is locked only then.
    private(set) var inputGrabbed = true
    /// The local pointer is shown over the stream (Control + Alt + Shift + C, `toggleMouseLocalCursor`): the pointer is
    /// then not locked.
    private(set) var localCursorVisible = false
    /// The app went to the background during the stream: the connection was closed and is opened again on return.
    @ObservationIgnored private(set) var suspended = false
    /// The leaving that runs (``leave(quit:)``).
    @ObservationIgnored private var leaving: Task<Void, Never>?
    /// The loader's phase and its one-shot cancel (B, Escape and the Cancel pill); a new one for each attempt.
    @ObservationIgnored private(set) var loader = LoaderCancel()

    /// The connected time of the stream goes to the playtime store (nil: nothing is recorded).
    @ObservationIgnored private let playtime: PlaytimeTracker?
    @ObservationIgnored private let playtimeFlushInterval: Duration
    @ObservationIgnored private var playtimeTask: Task<Void, Never>?
    #if DELOS_XBOX_CLOUD
    @ObservationIgnored var makeCloudHours: (@MainActor (_ played: @escaping @MainActor () -> Int64) -> XboxHours)?
    /// A game of XBOX's cloud: the hours the plan has left, over the game's name in the stream menu; nil everywhere else.
    @ObservationIgnored private(set) var cloudHours: XboxHours?
    #endif

    @ObservationIgnored private let brightness: (any ScreenBrightness)?
    /// The brightness the player chose in this stream: it is set again when the app comes back from the background.
    @ObservationIgnored private var brightnessChosen: Int?
    /// DELOS Geranos, the touch controls (iPhone and iPad; nil where there is no touchscreen): controller 0 for the PC.
    let geranos: GeranosControls?
    /// The touch controls have a part of the window of their own (iPhone Duo, ``StreamDuo/controls``): a finger on the picture never
    /// reaches them, and theirs come through ``controlTouch(_:_:at:height:scale:time:)``.
    @ObservationIgnored private var controlsApart = false
    /// The picture reaches down to the window's edge, where the stream menu's swipe starts.
    @ObservationIgnored private var pictureSwipes = true
    /// The picture is shown whole whatever the player's scale mode (``StreamDuo/picture``).
    @ObservationIgnored private var wholePicture = false
    /// Gives the renderer the scale mode it draws with.
    @ObservationIgnored var scaleModeApplied: (@MainActor (VideoScaleMode) -> Void)?
    /// The upscaler of the stream's renderer (the Upscaler tile and page).
    let upscaler: any UpscalerControl
    let frameGeneration: StreamFrameGeneration
    /// The bitrate the Bitrate page's slider asks for, kbps.
    private(set) var bitrateRequested = 20_000
    static let bitrateRange = 1000...1_000_000
    /// The link test's recommendation for this stream (the Bitrate page's Fill row), nil without one.
    @ObservationIgnored var bitrateRecommendation: (@MainActor () -> BitrateRecommendation?)?
    /// Called with the rumble preset the Rumble feel page chose: the screen keeps it where its value comes from (MenuSaveRule).
    @ObservationIgnored var rumblePresetChosen: (@MainActor (RumblePreset) -> Void)?
    @ObservationIgnored var rumbleIntensityChosen: (@MainActor (Int) -> Void)?
    @ObservationIgnored var rumbleStrengthChosen: (@MainActor (Int) -> Void)?
    /// Camera cutout's Beside the cutout on a screen that has one (#166): the picture keeps out of the safe area at the sides,
    /// whose band stays black (Android: margins on the stream container).
    var besideCutout = false
    var videoScaleMode = VideoScaleMode.fit
    @ObservationIgnored var videoScaleModeChosen: (@MainActor (VideoScaleMode) -> Void)?
    /// Ambient mode (More → Visuals); the screen hands each change to the renderer.
    var ambient = AmbientSettings()
    @ObservationIgnored var ambientChosen: (@MainActor (AmbientSettings) -> Void)?
    /// Keeps what the menu changes on a PC where its value comes from (`MenuSaveRule`: the game's own value, else the profile):
    /// the debounced upscaler, frame generation and gyro smoothing, and the on-screen controls, touch sensitivity and local
    /// cursor switches (`keepPcSetting`, StreamMenu.kt:368-370). Nil for a PlayStation stream.
    @ObservationIgnored var saveMenuSettings: (@MainActor ([SettingKey: StoredSetting]) -> Void)?
    @ObservationIgnored private lazy var autoSave = MenuAutoSave(
        values: { [unowned self] setting in
            switch setting {
            case .upscaler: UpscalerSave.values(upscaler)
            case .frameGeneration: frameGeneration.saveValues
            case .gyroSmoothing: [.gyroSmoothing: .int(min(max(controllerOptions.gyroSmoothing, 0), 100))]
            case .ambient: Self.ambientValues(ambient)
            case .statisticsSize: [.statsSize: .int(statisticsSize)]
            }
        },
        write: { [unowned self] values in saveMenuSettings?(values) })
    @ObservationIgnored private var autoSaveTask: Task<Void, Never>?

    init(
        inputOnly: Bool = false, capabilities: StreamMenuCapabilities = .platform, brightness: (any ScreenBrightness)? = nil,
        statisticsOverlay: StatisticsOverlay = .off, statisticsSize: Int = StatsSize.defaultPercent,
        playtime: PlaytimeTracker? = nil, playtimeFlushInterval: Duration = .seconds(30),
        menuButtons: Set<ShortcutButton> = [], menuSwipe: Bool = true, geranos: GeranosControls? = nil,
        upscaler: (any UpscalerControl)? = nil, frameGeneration: StreamFrameGeneration = StreamFrameGeneration(),
        fullKeyboard: FullKeyboardState = FullKeyboardState(), stops: StreamStops = StreamStops(),
        makeSteps: @escaping @MainActor () -> any StreamSteps
    ) {
        self.inputOnly = inputOnly
        self.playtime = playtime
        self.playtimeFlushInterval = playtimeFlushInterval
        self.makeSteps = makeSteps
        self.stops = stops
        self.statisticsOverlay = statisticsOverlay
        self.statisticsSize = StatsSize.clamp(statisticsSize)
        self.menuButtons = menuButtons
        self.menuSwipe = menuSwipe
        self.brightness = brightness
        var capabilities = capabilities
        capabilities.brightness = capabilities.brightness && brightness != nil
        self.capabilities = capabilities
        self.fullKeyboard = fullKeyboard
        if let brightness { brightnessPercent = Self.rounded(brightness.percent) }
        self.geranos = geranos
        self.upscaler = upscaler ?? NoUpscaler()
        self.frameGeneration = frameGeneration
        steps = makeSteps()
        greeting = L("stream_loader_greeting", steps.pcName)
        geranos?.output.send = { [weak self] state in
            guard let self, self.geranos?.visible == true else { return }
            input?.setOnScreenControls(state)
        }
        geranos?.moved = { [weak self] in self?.syncTouchControls() }
        geranos?.output.touchpad = { [weak self] type, x, y in self?.input?.touchpadContact(type, x: x, y: y) }
        geranos?.output.mouse = { [weak self] dx, dy in self?.input?.moveMouse(deltaX: dx, deltaY: dy) }
        fullKeyboard.host = self
        // It has only some of the menu's tiles: the tour waits for a stream with all of them
        firstUse.held = inputOnly
    }

    /// The tiles of this stream's menu.
    var tiles: [BarItem] { capabilities.tiles(for: menuVariant, inputOnly: inputOnly, leavingQuits: leavingQuits) }
    /// Leaving this stream quits its game, as in a console's cloud.
    var leavingQuits: Bool { playStationActions?.leavingQuits == true }

    /// Starts the stream on `display`; the first call starts it, later ones (the view laid out again) do nothing.
    func start(display: DisplayInfo) {
        guard self.display == nil else { return }
        self.display = display
        run()
    }

    /// Try again: the same game on the same PC with a new attempt, once the failed one has stopped (after a lost
    /// connection the session stops itself, and the core stays taken until it has).
    func retry() {
        guard case .failed = phase, display != nil else { return }
        endAttempt()
        warned = false
        toldInputs = []
        steps = makeSteps()
        run()
    }

    private func run() {
        guard let display else { return }
        attemptID += 1
        let id = attemptID
        stopping = nil
        leavingScene = false
        endedByClient = false
        bitrate.reset()
        menuLeaving = false
        phase = .connecting
        loader = LoaderCancel()
        progress = 0
        negotiatedVideo = nil
        earlyMotion = []
        line = StageLines.line(.platform, pcName: steps.pcName)
        let steps = self.steps
        steps.waiting = { [weak self] in self?.waitingForPC(from: id) }
        listener = Task { [weak self] in
            for await event in steps.events {
                self?.handle(event, from: id)
            }
        }
        attempt = Task { [weak self] in
            // This stream's own earlier attempt, an earlier stream's stop and its Quit game must be over first, or a late quit
            // of that stream would quit the game launched now; cancelling the loader ends the wait
            // (DelosStreamActivity.java:1643-1651)
            guard await self?.previousStreamStopped(before: id) == true else { return }
            self?.prepareAttempt?()
            let baseline = await self?.presentedFrames?() ?? 0
            guard self?.isCurrent(id) == true else { return }
            self?.firstFrameBaseline = baseline
            do throws(LaunchFailure) {
                try await steps.launch(display: display)
            } catch {
                // An attempt that ended meanwhile was stopped by whoever ended it
                guard let self, self.isCurrent(id) else { return }
                self.fail(StreamText.launchFailure(error, pcName: steps.pcName, appName: steps.appName))
                await steps.stop()
                return
            }
            guard let self, self.isCurrent(id), self.phase == .connecting else { return }
            self.showWarnings(steps.warnings)
            do throws(StreamError) {
                try await steps.connect()
                if self.isCurrent(id) { self.connected() }
            } catch {
                // A failed stage may be a network that blocks its ports (DelosStreamActivity.java:1657-1683); a console's
                // stages have no PC ports to test (Android's PlayStation stage failures carry no port flags)
                var ports: UInt32 = 0
                if case let .stageFailed(stage, _) = error, self.menuVariant == .pc { ports = PortTest.ports(stage: stage) }
                let test = ports == 0 ? PortTest.Result.passed : await steps.testPorts(ports)
                if self.isCurrent(id), let text = StreamText.startFailure(error, ports: Self.describe(ports), blocked: test.blocked, pcName: steps.pcName, cloud: self.leavingQuits) {
                    self.fail(text)
                    // The console's session and the device's sound may be taken already: nobody else gives them back
                    if self.menuVariant.isConsole { self.endAttempt() }
                }
            }
        }
    }

    /// Waits for the streams before this attempt to stop. A wait the player notices is told in the loader, and one that does
    /// not end (a stop that hangs) ends the attempt with words instead of loading for ever; false then, and when the attempt
    /// was cancelled meanwhile.
    private func previousStreamStopped(before id: Int) async -> Bool {
        guard isCurrent(id) else { return false }
        guard stops.busy else { return true }
        DiagLog.i("Stream", "Waiting for the previous stream to stop")
        let telling = Task { [weak self, previousStreamToldAfter] in
            try? await Task.sleep(for: previousStreamToldAfter)
            guard !Task.isCancelled, let self, self.isCurrent(id), self.phase == .connecting else { return }
            self.line = StageLines.line(.previousStream, pcName: self.steps.pcName)
        }
        defer { telling.cancel() }
        switch await stops.awaitIdle(atMost: previousStreamPatience, keepWaiting: { isCurrent(id) }) {
        case .idle: return isCurrent(id)
        case .unwanted: return false
        case .tooLong:
            DiagLog.w("Stream", "The previous stream has not stopped, this one does not start")
            fail(StreamText.previousStream())
            await steps.stop()
            return false
        }
    }

    /// The ports of a failure as the result lists them; nil without any.
    private static func describe(_ ports: UInt32) -> String? {
        ports == 0 ? nil : PortTest.describe(ports)
    }

    /// The PC did not answer the launch and is asked again: the loader tells an "unlocking" line.
    private func waitingForPC(from id: Int) {
        guard isCurrent(id), phase == .connecting else { return }
        line = StageLines.line(.unlocking, pcName: steps.pcName)
        progress = min(progress + 0.08, 0.92)
    }

    /// The launch's warnings, long toasts (`DelosToast.LONG`, ``ToastTiming/streamLongMs``); once per stream, not again when
    /// it connects again after the background.
    private func showWarnings(_ warnings: [String]) {
        guard !warned else { return }
        warned = true
        for warning in warnings { toast?(warning, .warning, ToastTiming.streamLongMs) }
    }

    private func isCurrent(_ id: Int) -> Bool { id == attemptID }

    /// Ends the current attempt: its events and results are ignored from now on (a cancelled listener can still
    /// deliver what was queued, a cancelled launch can still return), and its stop joins ``cleanup``. Returns that.
    @discardableResult
    private func endAttempt() -> Task<Void, Never> {
        attemptID += 1
        stopPlaytime()
        listener?.cancel()
        attempt?.cancel()
        listener = nil
        attempt = nil
        return stopSteps()
    }

    /// Stops the current attempt's connection and gives back what it took of the device (its audio session); the next stream waits for it.
    @discardableResult
    private func stopSteps() -> Task<Void, Never> {
        if let stopping { return stopping }
        let steps = self.steps
        let previous = cleanup
        let running = stops.begin()
        let stop = Task {
            await steps.stop()
            await previous?.value
            running.end()
        }
        cleanup = stop
        stopping = stop
        return stop
    }

    private func handle(_ event: StreamEvent, from id: Int) {
        guard isCurrent(id) else { return }
        switch event {
        case .stageStarting(let stage):
            guard phase == .connecting else { return }
            line = StageLines.line(StageLines.group(stage), pcName: steps.pcName)
            progress = min(progress + 0.08, 0.92)
        case .consoleStage(let stage):
            guard phase == .connecting else { return }
            line = StageLines.line(StageLines.group(stage), pcName: steps.pcName)
            progress = min(progress + 0.08, 0.92)
        case .notice(let text):
            // Android's displayMessage: a long toast over the loader or the stream
            toast?(text, .info, ToastTiming.streamLongMs)
        case .inputDenied(let input):
            // Android's displayTransientMessage: nothing while the profile hides the connection's warnings
            guard !warningsDisabled, toldInputs.insert(input).inserted else { return }
            toast?(StreamWarnings.denied(input), .warning, ToastTiming.streamLongMs)
        case .connectionStarted:
            connected()
        case .terminated(let termination):
            guard phase == .streaming || phase == .connecting else { return }
            // A parked console session the console ended: nothing is left to keep in the background
            unpark()?.end()
            // A PC's attempt stays the current one: its port test still has to say what it found
            if menuVariant.isConsole { endAttempt() } else { stopSteps() }
            stopPlaytime()
            stopStatistics()
            stopInput()
            connectionNotice = nil
            guard termination != .graceful else {
                DiagLog.i("Stream", "Stream ended: the PC closed it")
                phase = .ended
                return
            }
            // A lost video stream may be a network that blocks its ports (DelosStreamActivity.java:1700-1722)
            // Leave streaming immediately; the diagnostic may finish later (DelosStreamActivity.java:1700-1722).
            #if DELOS_XBOX
            if menuVariant == .xbox {
                if let text = StreamText.consoleTermination(termination, cloud: leavingQuits) { fail(text.adding(steps.failureDetail)) }
                return
            }
            #endif
            if let text = StreamText.termination(termination) { fail(text) }
            let ports = PortTest.ports(termination: termination)
            // The stream test may have started its next attempt already
            guard ports != 0, isCurrent(id) else { return }
            let steps = self.steps
            Task { [weak self] in
                let test = await steps.testPorts(ports)
                guard let self, self.isCurrent(id), case .failed = self.phase,
                      let text = StreamText.termination(termination, ports: Self.describe(ports), blocked: test.blocked)
                else { return }
                self.phase = .failed(text)
            }
        case .connectionStatus(let status):
            // Without a picture there is no bitrate to lower
            guard phase == .streaming, !inputOnly else { return }
            connectionNotice = StreamWarnings.connection(status, bitrateKbps: currentBitrateKbps, disabled: warningsDisabled, cloud: leavingQuits)
        case let .rumble(controller, low, high):
            input?.rumble(controller: controller, low: low, high: high)
        case let .hapticsRumble(controller, low, high):
            input?.rumble(controller: controller, low: low, high: high, fromWaveform: true)
        case let .hapticsWaveform(controller, pcm, sampleRate):
            input?.hapticsWaveform(controller: controller, pcm: pcm, sampleRate: sampleRate)
        case let .triggerRumble(controller, left, right):
            input?.rumbleTriggers(controller: controller, left: left, right: right)
        case let .adaptiveTriggers(controller, flags, typeLeft, typeRight, left, right):
            input?.adaptiveTriggers(controller: controller, flags: flags, typeLeft: typeLeft, typeRight: typeRight, left: left, right: right)
        case let .motionEventState(controller, motionType, reportRateHz):
            guard let input else {
                earlyMotion.append((controller, motionType, reportRateHz))
                return
            }
            input.motionEventState(controller: controller, motionType: motionType, reportRateHz: reportRateHz)
        case let .controllerLED(controller, red, green, blue):
            input?.controllerLED(controller: controller, red: red, green: green, blue: blue)
        default:
            break
        }
    }

    /// The motion the host asked for before the stream had its input: it asks once, as the control connection starts.
    @ObservationIgnored private var earlyMotion: [(controller: UInt16, motionType: UInt8, reportRateHz: UInt16)] = []

    /// iPhone and iPad look for AirDrop and Handoff devices on another Wi-Fi channel and leave the stream's for it, which only the
    /// player can change. Said once a stream, never on a cable or mobile data.
    func networkPauses(onWiFi: () async -> Bool = NetworkPath.isWiFi) async {
        guard !warningsDisabled, await onWiFi(), phase == .streaming else { return }
        toast?(L("stream_wifi_pauses"), .warning, ToastTiming.streamLongMs)
    }

    private func connected() {
        guard phase == .connecting else { return }
        phase = .streaming
        loader.connected()
        progress = 1
        // A failed stream's report offer still pending is out of date now (DelosStreamActivity.connectionStarted of Android)
        ProblemOffers.shared.streamStarted()
        // The launch card names the codec and size the PC set up (StreamLoader.kt:300, `launchStreamParameters`)
        negotiatedVideo = steps.negotiatedVideo
        #if os(iOS)
        steps.whenNetworkPauses { [weak self] in Task { @MainActor in await self?.networkPauses() } }
        #endif
        if let sink = steps.input, input == nil {
            var options = controllerOptions
            if menuVariant.isConsole { options.pcHost = false }
            let input = GameInput(sink: sink, menuButtons: menuButtons, options: options) { [weak self] in self?.openMenu() }
            input.onMenuShortcut = { [weak self] in self?.toggleMenuShortcut() }
            #if os(iOS) || os(macOS)
            // An Apple TV has nowhere to save a picture: Share stays the host's there
            input.onShare = { [weak self] in self?.takeStreamScreenshot() }
            #endif
            input.onGuideReleased = { [weak self] in self?.firstUse.finish(.guide) }
            input.rumbleConfiguration = rumbleConfiguration
            input.onEvent = { [weak self] event in self?.inputEvent(event) }
            inputGrabbed = true
            input.start()
            for asked in earlyMotion { input.motionEventState(controller: asked.controller, motionType: asked.motionType, reportRateHz: asked.reportRateHz) }
            // The scene is still opening over the picture: B, keys and touches are the loader's, not the game's
            input.paused = true
            self.input = input
            syncTouchControls()
            startTouch(sink: sink, input: input)
        }
        startStatistics()
        startPlaytime()
        // Smart Clipboard Sync sends this device's clipboard once the stream runs (DelosStreamActivity.java:1808-1809)
        steps.clipboard?.handleFocusChange(true, connected: true)
        watchFirstFrame(attemptID)
    }

    @ObservationIgnored private var firstFrameWatch: Task<Void, Never>?
    /// The system shows the video's window; a Mac's covered one shows no picture, however well the stream runs.
    @ObservationIgnored var videoInSight: () -> Bool = { true }

    /// The connection runs, but a decoder that rejects every frame would leave the player in front of a black stream: with no
    /// presented frame ``noFrameDeadline`` after the connection started, the start fails with the result of a video decoder that
    /// could not start and the attempt stops (`firstFrameDeadline`, DelosStreamActivity.java:246-261 of DELOS for Android). The
    /// connection's own watchdog only covers the network. After Lee's (@waspsoton) NO_VIDEO readiness rule. An input-only stream never
    /// shows a frame and stays; a lost connection still ends it on its own path. A parked console session shows nothing: its wait
    /// begins anew once it streams again. The Picture in Picture window has a counter of its own, so nothing is judged by it.
    private func watchFirstFrame(_ id: Int) {
        guard !inputOnly, let presentedFrames else { return }
        let deadline = noFrameDeadline
        firstFrameWatch?.cancel()
        firstFrameWatch = Task { [weak self] in
            guard (try? await Task.sleep(for: deadline)) != nil, let self, self.isCurrent(id), self.phase == .streaming, !self.suspended else { return }
            guard self.videoInSight() else { return self.watchFirstFrame(id) }
            let frames = await presentedFrames()
            guard !Task.isCancelled, self.isCurrent(id), self.phase == .streaming, !self.pictureInPictureShown, frames <= self.firstFrameBaseline else { return }
            DiagLog.e("Stream", "No video frame was shown \(StreamController.noFrameMs / 1000) s after the connection started")
            self.fail(StreamText.noVideoFrame())
            // The stream test may have started its next attempt already
            if self.isCurrent(id) { self.endAttempt() }
        }
    }

    /// What the input asks for: the keyboard's own combinations (`StreamKeyHandler.Host` of DELOS for Android) are the
    /// stream's, the rest the screen shows.
    private func inputEvent(_ event: GameInput.Event) {
        switch event {
        case .keyCombo(.quit):
            // Android's `quit()` finishes the stream activity: a disconnect, the game keeps running
            Task { await leave(quit: false) }
        case .keyCombo(.toggleInputGrab):
            inputGrabbed = input?.inputGrabbed ?? true
        case .keyCombo(.toggleLocalCursor):
            inputGrabbed = input?.inputGrabbed ?? true
            setLocalCursor(!localCursorVisible)
        case .mouseEmulation, .kishiHapticsDead:
            inputNotice?(event)
        }
    }

    /// The Mouse page's Local mouse cursor (`toggleMouseLocalCursor`): the input is grabbed again, and the local pointer shows
    /// or hides, as Control + Alt + Shift + C does; the menu's choice is kept (StreamMenu.kt:615-618).
    func toggleLocalCursor() {
        input?.grabInput()
        inputGrabbed = input?.inputGrabbed ?? true
        setLocalCursor(!localCursorVisible)
        saveMenuSettings?([.mouseLocalCursor: .bool(localCursorVisible)])
    }

    /// Shown, the system pointer over the picture is the PC's pointer and the mouse's own motion is not sent.
    func setLocalCursor(_ visible: Bool) {
        localCursorVisible = visible
        input?.localCursor = visible
    }

    /// The window lost the keyboard (another app or window): the keys down at the PC are released there and, with Smart
    /// Clipboard Sync, the PC's clipboard comes to this device for the other app (`handleFocusChange` of DELOS for Android,
    /// DelosStreamActivity.java:1536-1540).
    @discardableResult
    func focusLost() -> Task<Void, Never>? {
        input?.focusLost()
        // A latched LT, LB or L3 has no finger the system could take away
        geranos?.release()
        return steps.clipboard?.handleFocusChange(false, connected: phase == .streaming)
    }

    /// The window has the keyboard again: with Smart Clipboard Sync, what was copied meanwhile goes to the PC.
    @discardableResult
    func focusGained() -> Task<Void, Never>? {
        steps.clipboard?.handleFocusChange(true, connected: phase == .streaming)
    }

    /// Time counts from the moment the core is connected (video and audio flow), like Android's `connectionStarted`;
    /// nothing before it (the loader's waiting, a launch that was cancelled or failed) is counted.
    private func startPlaytime() {
        guard let playtime else { return }
        #if DELOS_XBOX_CLOUD
        let before = playtime.total
        cloudHours = makeCloudHours?({ Int64((playtime.total - before) * 1000) })
        #endif
        playtime.start()
        playtimeTask?.cancel()
        let interval = playtimeFlushInterval
        playtimeTask = Task { [weak playtime] in
            while !Task.isCancelled {
                try? await Task.sleep(for: interval)
                guard !Task.isCancelled else { return }
                playtime?.flush()
            }
        }
    }

    /// The connection ended, dropped or was closed: the rest is written; ending twice adds nothing.
    private func stopPlaytime() {
        playtimeTask?.cancel()
        playtimeTask = nil
        playtime?.end()
        #if DELOS_XBOX_CLOUD
        cloudHours?.end()
        #endif
    }

    private func fail(_ text: ResultText) {
        // Once the player leaves or the app goes to the background, what the interrupted attempt throws is no failure
        guard !suspended, phase == .connecting || phase == .streaming else { return }
        if let test, test.goesOn(afterFailure: text.details ?? text.title) {
            reconnect()
            return
        }
        endPictureInPicture()
        stopPlaytime()
        stopStatistics()
        stopInput()
        hideMenu()
        phase = .failed(text)
        // The result is in the log, and a failed stream is a problem the user may report: the card follows once the result has
        // been answered (`StreamResult.show` and `ProblemMonitor.streamFailed` of DELOS for Android)
        DiagLog.e("Stream", "Stream ended: FAILED \"\(text.title)\"" + (text.details.map { " (\($0))" } ?? ""))
        ProblemOffers.shared.streamFailed(title: text.title, details: text.details)
    }

    private func stopInput() {
        stopTouch()
        input?.stop()
        input = nil
    }

    // MARK: Menu

    /// How long after the menu opened its focus ignores commands: what the player still holds from the game (a
    /// direction, A, Return) is not a choice in the menu.
    static let menuGrace: TimeInterval = 0.5
    @ObservationIgnored private var menuOpenedAt = Date.distantPast
    /// Called when the menu opens: the screen cancels the repeats of the direction that is held.
    @ObservationIgnored var menuOpened: (@MainActor () -> Void)?
    /// Called with the overlay the Statistics page chose: the screen keeps it where its value comes from (MenuSaveRule).
    @ObservationIgnored var statisticsChosen: (@MainActor (StatisticsOverlay) -> Void)?

    /// Whether the menu has been open long enough for its commands to be the player's choices.
    func menuIsArmed(at now: Date = .now) -> Bool {
        now.timeIntervalSince(menuOpenedAt) >= Self.menuGrace
    }

    /// The stream menu buttons toggle the armed menu; Escape holds only open it (StreamMenu.kt:83-86).
    func toggleMenuShortcut(at now: Date = .now) {
        if menuOpen {
            guard menuIsArmed(at: now) else { return }
            playCue?(.back)
            closeMenu()
        } else {
            openMenu()
        }
    }

    /// The controller's Share: the camera's screenshot without the menu, of a picture that is there (`takeStreamScreenshot` of DELOS for Android).
    func takeStreamScreenshot() {
        guard phase == .streaming, !inputOnly, !menuOpen, !menuLeaving, !loader.cancellable, !fullKeyboard.open, !pictureInPictureShown else { return }
        screenshotOverStream?()
    }

    func openMenu() {
        guard phase == .streaming, !menuOpen, !menuLeaving else { return }
        menuOpen = true
        menuOpenedAt = .now
        menuOpened?()
        screenshot.menuOpens()
        input?.paused = true
        // What the fingers and the pencil hold comes up at the PC
        releaseTouches()
    }

    func closeMenu() {
        guard menuOpen else { return }
        hideMenu()
        input?.paused = false
    }

    /// The menu is gone, with the page that was open in it.
    private func hideMenu() {
        if menuOpen { menuClosedAt = .now }
        menuOpen = false
        picker = nil
        menu.close()
        // StreamMenu.kt:233-242: what the menu changed is written when it closes
        flushAutoSave()
    }

    /// How long the menu plays its exit after it closed (the screen sets it, ``StreamDockLayout/closeTotal(count:)``): taps
    /// in that time are still the menu's and do nothing (`outsideTapAction` with `closing`, StreamMenuLayout.kt:133-140).
    @ObservationIgnored var menuExitDuration: TimeInterval = 0
    @ObservationIgnored private var menuClosedAt = Date.distantPast

    /// The menu plays its exit.
    func menuClosing(at now: Date = .now) -> Bool {
        !menuOpen && now.timeIntervalSince(menuClosedAt) < menuExitDuration
    }

    /// Android's `close { host.leave(...) }`: keep input paused until the dock has finished exiting.
    func leaveFromMenu(quit: Bool) async {
        guard menuOpen, phase == .streaming else { return }
        menuLeaving = true
        hideMenu()
        try? await Task.sleep(for: .seconds(menuExitDuration))
        guard !Task.isCancelled, phase == .streaming else { return }
        await leave(quit: quit, scene: true)
    }

    // MARK: Touch popups of the rows

    /// The options list of a choice row or the popup of a slider row a tap opened (issue #92, StreamMenuRoot.kt:236-252).
    private(set) var picker: RowPopupState?

    /// A tap on the row [id] of the open page that already had the focus: its options or its slider come up.
    func openPicker(_ id: String) {
        guard menuOpen, case let .rows(rows) = menuContent(menu.page), let row = rows.first(where: { $0.id == id }),
              let setting = row.settingRow else { return }
        picker = RowPopupState.open(setting) { [weak self] value in self?.setRow(id, value) }
    }

    /// Options on the focused row of the open page: the popup a second tap opens, so a controller sees every value at once.
    /// nil: the row has no popup; false: it has one but is unavailable.
    func openFocusedPicker() -> Bool? {
        let focusedID = menu.focus.focused?.base as? String
        guard menuOpen, case let .rows(rows) = menuContent(menu.page),
              let row = rows.first(where: { StreamMenuState.rowID($0.id) == focusedID }), row.settingRow != nil else { return nil }
        switch row.tap(wasFocused: true) {
        case .popup:
            openPicker(row.id)
            return true
        case .refuse: return false
        case .focus, .activate: return nil
        }
    }

    func closePicker() {
        picker = nil
        playCue?(.menuClose)
    }

    /// The picker's choice or slider value for the row [id] of the open page.
    func setRow(_ id: String, _ value: Int) {
        guard case let .rows(rows) = menuContent(menu.page), let row = rows.first(where: { $0.id == id }), row.enabled else { return }
        row.set?(value)
    }

    /// The Statistics page's Enabled and Mode: the overlay shows [overlay] at once and it is kept for the next streams (Android
    /// switches through `toggleHUD`'s cycle, `setOverlay`; the outcome is the same).
    func setStatistics(_ overlay: StatisticsOverlay) {
        guard overlay != statisticsOverlay else { return }
        statisticsOverlay = overlay
        statisticsChosen?(overlay)
    }

    /// The Statistics page's Size: the overlay redraws at once and the size is kept where its value comes from, like the
    /// upscaler (MenuAutoSave; in the PlayStation settings on a console; StreamMenu.android.kt `setOverlaySize`).
    func setStatisticsSize(_ percent: Int) {
        statisticsSize = StatsSize.clamp(percent)
        if menuVariant.isConsole {
            playStationSettings.set(SettingKey.statsSize.rawValue, statisticsSize)
            return
        }
        menuSettingChanged(.statisticsSize)
    }

    /// The Statistics page (StreamMenuRoot.kt:893-917): Enabled, Mode (Full / Compact) and Size, the last two greyed out while
    /// the overlay is off.
    var statisticsRows: [StreamMenuRow] {
        let shown = statisticsOverlay.isShown
        let compact = shown ? statisticsOverlay == .compact : statisticsOffCompact
        let modes = [L("stream_menu_overlay_full"), L("stream_menu_overlay_compact")]
        func pick(_ toCompact: Bool) {
            statisticsOffCompact = toCompact
            setStatistics(toCompact ? .compact : .full)
        }
        return [
            StreamMenuRow(
                id: MenuRowID.statisticsEnabled.rawValue, icon: Symbols.overlay, label: L("stream_menu_row_enabled"), value: .toggle(shown),
                help: L("stream_help_overlay_on"),
                activate: { [self] in
                    statisticsOffCompact = compact
                    setStatistics(shown ? .off : compact ? .compact : .full)
                }),
            StreamMenuRow(
                id: MenuRowID.statisticsMode.rawValue, icon: Symbols.overlayCompact, label: L("stream_menu_row_mode"),
                value: .choice(label: modes[compact ? 1 : 0], options: modes, selected: compact ? 1 : 0), enabled: shown,
                help: L("stream_help_overlay_mode"),
                activate: { pick(!compact) }, set: { pick($0 == 1) }, step: { _ in pick(!compact) }),
            StreamMenuRow(
                id: MenuRowID.statisticsSize.rawValue, icon: Symbols.formatSize, label: L("stream_menu_row_size"),
                value: .slider(value: statisticsSize, range: StatsSize.min...StatsSize.max, step: StatsSize.step, unit: " %"), enabled: shown,
                // The text carries a literal percent sign: formatted so it reads once
                help: String(format: L("stream_help_overlay_size")), activate: {}, set: { [self] in setStatisticsSize($0) }),
        ]
    }

    // MARK: Pages of the menu

    /// What a page shows (`PageRows` of DELOS for Android's stream menu, StreamMenuRoot.kt:528-676), for the actions this device
    /// has.
    func menuContent(_ page: MenuPage) -> StreamMenuContent {
        switch page {
        case .main:
            return .rows([])
        case .more:
            let rows = menuVariant.isConsole ? playStationMoreRows : moreRows
            return .rows(StreamMoreSection.categories(rows, console: menuVariant.isConsole).map { category in
                let children = category.rows(in: rows, console: menuVariant.isConsole)
                return StreamMenuRow(
                    id: category.rowID.rawValue, icon: category == .console ? menuVariant.consoleIcon : category.icon, label: category.label, value: .action,
                    help: children.first?.help ?? "",
                    activate: { [self] in openMenuPage(.category(category)) })
            })
        case .category(let category):
            return .rows(category.rows(
                in: menuVariant.isConsole ? playStationMoreRows : moreRows,
                console: menuVariant.isConsole))
        case .overlay:
            return .rows(statisticsRows)
        case .brightness:
            return .rows([
                StreamMenuRow(
                    id: MenuRowID.brightness.rawValue, icon: Symbols.brightnessMedium, label: L("stream_menu_row_screen_brightness"),
                    value: .slider(value: brightnessPercent, range: Self.brightnessRange, step: Self.brightnessStep, unit: " %"),
                    help: L("stream_help_screen_brightness"), activate: {}, set: { [self] in setBrightness($0) })
            ])
        case .bitrate:
            return .rows(bitrateRows)
        case .upscaler:
            return .rows(upscalerRows)
        case .frameGeneration:
            return .rows(frameGenerationRows)
        case .touch:
            return .rows(touchControlRows)
        case .mouse:
            return .rows(mouseRows)
        case .rumble, .touchRumble:
            return .rows(rumbleRows)
        case .keys:
            let pills = specialKeys.enumerated().map { index, option in
                let label = StreamMenuText.specialKey(option.label)
                return StreamMenuPill(
                    id: "\(index)", label: label, help: L("stream_help_format_keys", label), run: { [self] in send(option.combo) })
            }
            return .pills(pills, empty: nil)
        case .commands:
            let commands = steps.serverCommands
            let pills = commands.enumerated().map { index, name in
                StreamMenuPill(
                    id: "\(index)", label: name,
                    help: L("stream_help_format_command", name.count > 36 ? String(name.prefix(35)) + "\u{2026}" : name),
                    run: { [self] in runServerCommand(index) })
            }
            return .pills(pills, empty: commands.isEmpty ? L("stream_menu_no_commands") : nil)
        }
    }

    private var playStationMoreRows: [StreamMenuRow] {
        var rows = moreRows
        let modes = VideoScaleMode.allCases
        let selected = modes.firstIndex(of: videoScaleMode) ?? 0
        let labels = modes.map { L("video_scale_mode_\($0.rawValue)") }
        rows.append(StreamMenuRow(
            id: SettingKey.videoScaleMode.rawValue, icon: Symbols.scaleMode, label: L("title_video_scale_mode"),
            value: .choice(label: labels[selected], options: labels, selected: selected),
            help: L("help_list_video_scale_mode"),
            activate: { [self] in setVideoScaleMode(modes[(selected + 1) % modes.count]) },
            set: { [self] in setVideoScaleMode(modes[min(max($0, 0), modes.count - 1)]) },
            step: { [self] in setVideoScaleMode(modes[((selected + $0) % modes.count + modes.count) % modes.count]) }))
        rows.append(StreamMenuRow(id: "ps-create", icon: menuVariant.extraButton.icon, label: menuVariant.extraButton.label, value: .action,
                          help: menuVariant.extraButton.help, activate: { [self] in closeMenu(); playStationActions?.create() }))
        #if !os(tvOS)
        if playStationActions?.microphoneAvailable == true {
            rows.append(StreamMenuRow(id: "ps-microphone", icon: Symbols.microphone, label: L("stream_menu_row_microphone"),
                                      value: .toggle(!(playStationActions?.microphoneMuted ?? true)), help: L("ps_settings_microphone_description"),
                                      activate: { [self] in
                                          // The current session owns mute state (StreamMenu.kt:429-430).
                                          guard let playStationActions else { return }
                                          playStationActions.setMicrophoneMuted(!playStationActions.microphoneMuted)
                                      }))
        }
        #endif
        rows.append(
            StreamMenuRow(id: "ps-gyro", icon: Symbols.gyroAim, label: L("ps_settings_gyro_aim_title"),
                          value: .choice(label: playStationSettings.gyroAim == "off" ? L("ps_settings_gyro_aim_off") : playStationSettings.gyroAim == "aim" ? menuVariant.gyroAimHeld : L("ps_settings_gyro_aim_always"),
                                         options: [L("ps_settings_gyro_aim_off"), menuVariant.gyroAimHeld, L("ps_settings_gyro_aim_always")],
                                         selected: ["off", "aim", "always"].firstIndex(of: playStationSettings.gyroAim) ?? 0),
                          help: menuVariant.gyroAimHelp, activate: { [self] in setPlayStationGyro(1) },
                          set: { [self] in
                              playStationSettings.gyroAim = ["off", "aim", "always"][min(max($0, 0), 2)]
                              playStationActions?.setGyroAim(playStationSettings.gyroAim)
                          }, step: { [self] in setPlayStationGyro($0) }))
        if playStationSettings.gyroAim != "off" {
            rows += [
            StreamMenuRow(id: "ps-gyro-h", icon: Symbols.gyroAimSensitivity, label: L("ps_settings_gyro_aim_h_title"),
                          value: .slider(value: playStationSettings.gyroHorizontal, range: 25...300, step: 5, unit: " %"),
                          help: L("ps_settings_gyro_aim_h_description"), activate: {},
                          set: { [self] in
                              playStationSettings.gyroHorizontal = $0
                              playStationActions?.setGyroAim(playStationSettings.gyroAim)
                          }),
            StreamMenuRow(id: "ps-gyro-v", icon: Symbols.gyroAimSensitivity, label: L("ps_settings_gyro_aim_v_title"),
                          value: .slider(value: playStationSettings.gyroVertical, range: 25...300, step: 5, unit: " %"),
                          help: L("ps_settings_gyro_aim_v_description"), activate: {},
                          set: { [self] in
                              playStationSettings.gyroVertical = $0
                              playStationActions?.setGyroAim(playStationSettings.gyroAim)
                          })
            ]
        }
        rows += gyroSmoothingRows
        return rows
    }

    private func setPlayStationGyro(_ direction: Int) {
        let modes = ["off", "aim", "always"]
        let index = modes.firstIndex(of: playStationSettings.gyroAim) ?? 0
        playStationSettings.gyroAim = modes[(index + direction + modes.count) % modes.count]
        playStationActions?.setGyroAim(playStationSettings.gyroAim)
    }

    /// The More page's rows in Android's order (StreamMenuRoot.kt:548-574): what this device does not have is left out (the
    /// touch rows without a touchscreen, the system keyboard without one to raise).
    private var moreRows: [StreamMenuRow] {
        var rows: [StreamMenuRow] = []
        if menuVariant == .pc {
            rows = [
            StreamMenuRow(
                id: MenuRowID.keys.rawValue, icon: Symbols.keyboardCommandKey, label: L("stream_menu_row_send_keys"), value: .action,
                help: L("stream_help_send_keys"), activate: { [self] in openMenuPage(.keys) }),
            StreamMenuRow(
                id: MenuRowID.sendClipboard.rawValue, icon: Symbols.send, label: L("stream_menu_row_send_clipboard"), value: .action,
                help: L("stream_help_send_clipboard"), activate: { [self] in closeMenu(); sendClipboard() }),
            StreamMenuRow(
                id: MenuRowID.getClipboard.rawValue, icon: Symbols.receive, label: L("stream_menu_row_get_clipboard"), value: .action,
                help: L("stream_help_get_clipboard"), activate: { [self] in closeMenu(); getClipboard() }),
            StreamMenuRow(
                id: MenuRowID.commands.rawValue, icon: Symbols.terminal, label: L("stream_menu_row_commands"), value: .action,
                help: L("stream_help_commands"), activate: { [self] in openMenuPage(.commands) }),
            StreamMenuRow(
                id: MenuRowID.taskManager.rawValue, icon: Symbols.taskManager, label: L("stream_menu_row_task_manager"), value: .action,
                help: L("stream_help_task_manager"), activate: { [self] in send(SpecialKeys.taskManager) }),
        ]
        }
        if capabilities.touchscreen, !inputOnly {
            rows.append(StreamMenuRow(
                id: MenuRowID.zoom.rawValue, icon: Symbols.zoomIn, label: L("stream_menu_row_zoom"), value: .toggle(zoomOn),
                help: L("stream_help_zoom"), activate: { [self] in toggleZoom() }))
        }
        if menuVariant == .pc && allowsTouchModeChange {
            rows.append(StreamMenuRow(
                id: MenuRowID.mouseMode.rawValue, icon: Symbols.mouse, label: L("stream_menu_row_mouse_mode"), value: .action,
                help: L("stream_help_mouse_mode"), activate: { [self] in openMenuPage(.mouse) }))
        }
        if menuVariant == .pc { rows += systemKeyboardRows }
        if capabilities.touchscreen {
            rows.append(StreamMenuRow(
                id: MenuRowID.touchSensitivity.rawValue, icon: Symbols.touchSensitivity, label: L("stream_menu_row_touch_sensitivity"),
                value: .toggle(touchSensitivityOn), help: L("stream_help_touch_sensitivity"), activate: { [self] in toggleTouchSensitivity() }))
        }
        // On a console stream a Kishi V3 Pro XL plays the DualSense haptics as Sensa HD frames, which the presets do not shape
        if !(menuVariant == .playStation && input?.hasSensaPad == true) {
            rows.append(StreamMenuRow(
                id: MenuRowID.rumble.rawValue, icon: Symbols.vibration, label: L("stream_menu_row_rumble_feel"),
                value: .text(L(rumbleConfiguration.profile.labelKey)), help: L("stream_help_rumble_feel", "B"),
                activate: { [self] in openMenuPage(.rumble) }))
        }
        rows.append(StreamMenuRow(
            id: "controller_rumble_intensity", icon: Symbols.strength, label: L("title_controller_rumble_intensity"),
            value: .slider(value: rumbleConfiguration.controllerIntensity, range: RumbleConfiguration.intensityRange, step: 5, unit: "%"),
            enabled: rumbleConfiguration.enabled, help: L("help_controller_rumble_intensity"), activate: {},
            set: { [self] in setRumbleIntensity($0) }))
        // Screen brightness left the dock for More, after Rumble (StreamMenuRoot.kt's SCREEN_BRIGHTNESS row)
        if menuVariant == .pc && capabilities.brightness {
            if case .rows(let brightnessRows) = menuContent(.brightness) { rows += brightnessRows }
        }
        if menuVariant == .pc { rows += gyroSmoothingRows }
        if !inputOnly { rows += visualsRows }
        return rows
    }

    /// More → Visuals (DELOS-android #174, the approved prototype): Ambient mode and, greyed while it is off, its style,
    /// opacity, blur and Remove letterboxing (#289). They apply at once and are kept like the other live values.
    private var visualsRows: [StreamMenuRow] {
        let styles = AmbientSettings.Style.allCases
        let labels = [L("ambient_style_blur"), L("ambient_style_glow")]
        let selected = styles.firstIndex(of: ambient.style) ?? 0
        let on = ambient.enabled
        func with(_ change: (inout AmbientSettings) -> Void) {
            var next = ambient
            change(&next)
            setAmbient(next)
        }
        return [
            StreamMenuRow(
                id: MenuRowID.ambient.rawValue, icon: Symbols.screenShare, label: L("title_ambient_mode"), value: .toggle(on),
                help: L("help_checkbox_ambient_mode"), activate: { with { $0.enabled.toggle() } }),
            StreamMenuRow(
                id: MenuRowID.ambientStyle.rawValue, icon: Symbols.magicWand, label: L("title_ambient_style"),
                value: .choice(label: labels[selected], options: labels, selected: selected), enabled: on,
                help: L("help_list_ambient_style"),
                activate: { with { $0.style = styles[(selected + 1) % styles.count] } },
                set: { index in with { $0.style = styles[min(max(index, 0), styles.count - 1)] } },
                step: { direction in with { $0.style = styles[((selected + direction) % styles.count + styles.count) % styles.count] } }),
            StreamMenuRow(
                id: MenuRowID.ambientOpacity.rawValue, icon: Symbols.opacity, label: L("title_ambient_opacity"),
                value: .slider(value: ambient.opacity, range: AmbientSettings.opacityRange, step: AmbientSettings.step, unit: " %"),
                enabled: on, help: L("help_seekbar_ambient_opacity"), activate: {}, set: { value in with { $0.opacity = value } }),
            StreamMenuRow(
                id: MenuRowID.ambientBlur.rawValue, icon: Symbols.blurOn, label: L("title_ambient_blur"),
                value: .slider(value: ambient.blur, range: AmbientSettings.blurRange, step: AmbientSettings.step, unit: " px"),
                enabled: on, help: L("help_seekbar_ambient_blur"), activate: {}, set: { value in with { $0.blur = value } }),
            StreamMenuRow(
                id: MenuRowID.ambientRemoveLetterbox.rawValue, icon: Symbols.aspectRatio, label: L("title_ambient_remove_letterbox"),
                value: .toggle(ambient.removeLetterbox), enabled: on, help: L("help_checkbox_ambient_remove_letterbox"),
                activate: { with { $0.removeLetterbox.toggle() } }),
        ]
    }

    /// The five stored values of Ambient mode.
    static func ambientValues(_ settings: AmbientSettings) -> [SettingKey: StoredSetting] {
        [.ambientMode: .bool(settings.enabled), .ambientStyle: .text(settings.style.rawValue),
         .ambientOpacity: .int(settings.opacity), .ambientBlur: .int(settings.blur),
         .ambientRemoveLetterbox: .bool(settings.removeLetterbox)]
    }

    /// Ambient mode as More → Visuals changed it: drawn from the next picture on and kept, on a PC once it settles
    /// (MenuAutoSave), on a console at once in its own settings (as gyro smoothing).
    func setAmbient(_ settings: AmbientSettings) {
        guard ambient != settings else { return }
        ambient = settings
        ambientChosen?(settings)
        guard menuVariant.isConsole else {
            menuSettingChanged(.ambient)
            return
        }
        for (key, value) in Self.ambientValues(settings) {
            switch value {
            case .bool(let on): playStationSettings.set(key.rawValue, on)
            case .int(let number): playStationSettings.set(key.rawValue, number)
            case .text(let text): playStationSettings.set(key.rawValue, text)
            }
        }
    }

    private var gyroSmoothingRows: [StreamMenuRow] {
        // Applies at once and is kept where its value comes from (MenuSaveRule); usable while a gyroscope source is on
        let gyroOn = controllerOptions.motionSensors || controllerOptions.deviceMotion != .off
        return [StreamMenuRow(
            id: MenuRowID.gyroSmoothing.rawValue, icon: Symbols.smoothing, label: L("stream_menu_row_gyro_smoothing"),
            value: .slider(value: controllerOptions.gyroSmoothing, range: 0...100, step: 5, unit: " %", minText: L("stream_menu_gyro_off", 0)),
            enabled: gyroOn, help: L(gyroOn ? "stream_help_gyro_smoothing" : "stream_help_gyro_smoothing_disabled"), activate: {},
            set: { [self] in setGyroSmoothing($0) })]
    }

    /// The Bitrate page (StreamMenuRoot.kt:580-600): the bitrate asked for, the link test's recommendation where there is one
    /// (its Fill puts it on the slider; nothing is sent before Apply), and Apply with the host's answer on its right.
    private var bitrateRows: [StreamMenuRow] {
        let busy = bitrate.busy
        var rows = [
            StreamMenuRow(
                id: MenuRowID.bitrate.rawValue, icon: Symbols.networkCheck, label: L("stream_menu_row_bitrate"),
                value: .slider(value: bitrateRequested, range: Self.bitrateRange, step: 1000, unit: " Mbps", divisor: 1000),
                enabled: !busy, help: L("stream_help_bitrate"), activate: {}, set: { [self] in bitrateRequested = $0 })
        ]
        if let recommendation = bitrateRecommendation?() {
            let kbps = min(max(recommendation.kbps, Self.bitrateRange.lowerBound), Self.bitrateRange.upperBound)
            rows.append(StreamMenuRow(
                id: "bitrate-recommended", icon: Symbols.recommend, label: recommendation.line, value: .text(L("stream_menu_bitrate_fill")),
                enabled: !busy, help: recommendation.help, activate: { [self] in bitrateRequested = kbps }))
        }
        let status = bitrate.statusText
        rows.append(StreamMenuRow(
            id: MenuRowID.applyBitrate.rawValue, icon: Symbols.check, label: L("stream_menu_row_apply"), value: status.map { .text($0) } ?? .action,
            enabled: !busy, help: bitrate.failureText ?? L("stream_help_apply_bitrate"), activate: { [self] in applyBitrate(bitrateRequested) }))
        return rows
    }

    /// What the stream would run with on this display, for this device's GPU verdict (set by the stream screen, PyroWave's too:
    /// it runs the same Metal passes); nil before it is set.
    @ObservationIgnored var gpuBase: (stream: GpuStream, display: GpuDisplay)?

    /// This device's GPU verdict for the stream as the menu would now run it (StreamMenuHost.kt:154-158 `gpuVerdict`, the same
    /// ``GpuFitStore`` Settings greys DELOS Pearl and DELOS Tide out by): its size and rate, the upscaler's live state and Tide's
    /// live or next multiplier. Nil before the stream screen set ``gpuBase``.
    var gpuVerdict: GpuVerdict? {
        guard let base = gpuBase else { return nil }
        var stream = base.stream
        stream.pearl = upscaler.requested && upscaler.mode == .pearl
        stream.supersamplingLevel = upscaler.supersamplingLevel
        stream.frameGenerationMultiplier = frameGeneration.settings.multiplier
        return GpuFitStore().verdict(stream, display: base.display)
    }

    /// The Upscaler page (StreamMenuRoot.kt:601-631): its rows can be used only where the upscaler can run; every change
    /// applies at once and is kept where its value comes from (MenuSaveRule). The Enabled row says what the upscaler makes of
    /// the stream on this display, and the supersampling levels name the size each renders at (``UpscalerSizeText``).
    private var upscalerRows: [StreamMenuRow] {
        let available = upscaler.available
        let status = upscaler.status
        let supersampling = upscaler.supersamplingMode
        let plan = upscaler.sizePlan
        let sizes = plan.flatMap { plan in
            upscaler.requested ? UpscalerSizeText.note(
                stream: plan.stream, sizes: plan.sizes(mode: upscaler.mode, level: upscaler.supersamplingLevel)) : nil
        }
        // A DELOS Pearl that does not fit this device's GPU is not turned on here either (Settings greys it out); on, it can go
        // off (StreamMenuRoot.kt:801-806)
        let gpu = gpuVerdict
        let pearlBlocked = upscaler.mode == .pearl && gpu?.pearlFits == false && !upscaler.requested
        let gpuNote = StreamSettingsForm.gpuFit(SettingKey.upscaler.rawValue, pearlMode: upscaler.mode == .pearl, gpu: gpu)
        var rows = [
            StreamMenuRow(
                id: MenuRowID.upscalerEnabled.rawValue, icon: Symbols.upscaler, label: L("stream_menu_row_enabled"),
                value: .toggle(upscaler.requested), enabled: available && !status.isChanging && !pearlBlocked,
                help: StreamMenuText.helpLine(
                    ([status.text] + (sizes.map { [$0] } ?? [])).joined(separator: "\n") + "\n\n"
                        + L(supersampling ? "stream_help_supersampling_on" : "stream_help_upscaling")
                        + (gpuNote.map { "\n\n" + $0.text } ?? "")),
                activate: { [self] in upscaler.setEnabled(!upscaler.requested); upscalerChanged() })
        ]
        let mode = upscaler.mode
        // Sharpen only on with a DELOS Pearl that does not fit: the Mode row cannot go back to Pearl until the upscaler is off
        // (StreamMenuRoot.kt:826); its help ends with Pearl's result in either mode (StreamMenuLayout.kt:899)
        let modeLocked = gpu?.pearlFits == false && upscaler.requested && mode != .pearl
        let modeNote = StreamSettingsForm.gpuFit(SettingKey.upscalerMode.rawValue, pearlMode: mode == .pearl, gpu: gpu)
        rows.append(StreamMenuRow(
            id: MenuRowID.upscalerMode.rawValue, icon: Symbols.upscalerMode, label: L("stream_menu_row_mode"),
            value: .choice(label: mode.label, options: UpscalerMode.allCases.map(\.label), selected: mode.index), enabled: available && !modeLocked,
            help: StreamMenuText.helpLine(mode.help + "\n\n" + L("stream_help_mode") + (modeNote.map { "\n\n" + $0.text } ?? "")),
            activate: { [self] in setUpscalerMode(upscaler.mode.next(1)) },
            set: { [self] in setUpscalerMode(UpscalerMode(index: $0)) }, step: { [self] in setUpscalerMode(upscaler.mode.next($0)) }))
        // DELOS Pearl's own rows follow Mode, in their inset group (``MenuRowID/inInset(_:)``; StreamMenuRoot.kt:963-990, owner's
        // variant D, 2026-12-14): the supersampling quality while the stream can be supersampled, then the neural model
        if supersampling, mode.scales {
            let level = min(max(upscaler.supersamplingLevel, 1), 2)
            let options = [1, 2].map { level in
                plan.map { UpscalerSizeText.levelLabel(level, plan: $0, mode: mode) }
                    ?? L(level == 2 ? "sgsr_supersampling_level_2_short" : "sgsr_supersampling_level_1_short")
            }
            let explanation = plan.flatMap { UpscalerSizeText.levelHelp(level, plan: $0, mode: mode) }
            rows.append(StreamMenuRow(
                id: MenuRowID.supersamplingQuality.rawValue, icon: Symbols.highQuality, label: L("stream_menu_row_supersampling_quality"),
                value: .choice(label: options[level - 1], options: options, selected: level - 1), enabled: available,
                help: StreamMenuText.helpLine(([explanation].compactMap { $0 } + [L("stream_help_supersampling")]).joined(separator: "\n\n")),
                activate: { [self] in setSupersampling(2) },
                set: { [self] in setSupersampling($0 + 1) }, step: { [self] in setSupersampling($0 < 0 ? 1 : 2) }))
        }
        // DELOS Pearl's neural model (Android StreamMenuRoot.kt, `MenuKey.NEURAL_MODEL`), live and kept like the other rows; only
        // in its DELOS Pearl mode (owner, 2026-12-14)
        if mode == .pearl {
            let net = upscaler.net
            let nets = PearlNet.allCases.map(\.label)
            rows.append(StreamMenuRow(
                id: MenuRowID.neuralModel.rawValue, icon: Symbols.neuralModel, label: L("stream_menu_row_neural_model"),
                value: .choice(label: net.label, options: nets, selected: net.index), enabled: available,
                help: StreamMenuText.helpLine(L("help_list_pearl_net")),
                activate: { [self] in setPearlNet(PearlNet(index: (upscaler.net.index + 1) % nets.count)) },
                set: { [self] in setPearlNet(PearlNet(index: $0)) },
                step: { [self] in setPearlNet(PearlNet(index: ((upscaler.net.index + $0) % nets.count + nets.count) % nets.count)) }))
        }
        rows.append(StreamMenuRow(
            id: MenuRowID.sharpness.rawValue, icon: Symbols.sharpness, label: L("stream_menu_row_sharpness"),
            value: .slider(value: upscaler.sharpness, range: 0...100, step: 5, unit: " %"), enabled: available,
            help: String(format: L("stream_help_sharpness")), activate: {}, set: { [self] in upscaler.setSharpness($0); upscalerChanged() }))
        return rows
    }

    /// The Mouse page (StreamMenuRoot.kt:632-641): the touchscreen mode, and the local pointer.
    private var mouseRows: [StreamMenuRow] {
        let modes = touchModeOptions
        let selected = max(modes.firstIndex { $0.value == selectedTouchMode } ?? 0, 0)
        var rows: [StreamMenuRow] = []
        if !modes.isEmpty {
            let applies = L("stream_menu_mouse_applies_saved")
            rows.append(StreamMenuRow(
                id: MenuRowID.touchscreenMode.rawValue, icon: Symbols.touchApp, label: L("stream_menu_row_touchscreen_mode"),
                value: .choice(label: modes[selected].label, options: modes.map(\.label), selected: selected),
                help: StreamMenuText.helpLine(modes[selected].help + "\n\n" + applies),
                activate: { [self] in setTouchMode(modes[(selected + 1) % modes.count].value) },
                set: { [self] in setTouchMode(modes[$0].value) },
                step: { [self] in setTouchMode(modes[((selected + $0) % modes.count + modes.count) % modes.count].value) }))
        }
        rows.append(StreamMenuRow(
            id: MenuRowID.localCursor.rawValue, icon: Symbols.cursor, label: L("stream_menu_row_local_cursor"), value: .toggle(localCursorVisible),
            help: L("stream_help_local_cursor_device"), activate: { [self] in toggleLocalCursor() }))
        return rows
    }

    /// The Rumble feel page (StreamMenuRoot.kt:658-674): the presets, switched live and saved; the menu stays open so they can
    /// be compared. The active one says so, one with a problem says that instead and its help tells it.
    private var rumbleRows: [StreamMenuRow] {
        let active = rumbleConfiguration.profile
        let problem = input?.rumbleProblem
        return RumblePreset.allCases.map { preset in
            var help = Self.rumbleHelp(preset)
            let hasProblem = preset == active && problem != nil
            if hasProblem, let problem { help += "\n" + L("stream_menu_rumble_problem", Self.rumbleProblemText(problem, preset: preset)) }
            return StreamMenuRow(
                id: Self.rumbleRowID(preset), icon: Self.rumbleIcon(preset), label: L(preset.labelKey), value: .action, help: help,
                activate: { [self] in selectRumblePreset(preset) },
                confirmation: hasProblem ? L("stream_menu_rumble_problem_word") : preset == active ? L("stream_menu_rumble_active") : nil)
        }
    }

    nonisolated static func rumbleRowID(_ preset: RumblePreset) -> String { "rumble-\(preset.rawValue)" }

    private static func rumbleIcon(_ preset: RumblePreset) -> String {
        switch preset {
        case .original: Symbols.presetOriginal
        case .soft: Symbols.presetSoft
        case .kickStart: Symbols.presetKick
        case .pulsing: Symbols.presetPulsing
        case .haptic: Symbols.vibration
        }
    }

    /// The preset's explanation, the same as the setting's choice (StreamMenuHelp.kt:28-29).
    private static func rumbleHelp(_ preset: RumblePreset) -> String {
        switch preset {
        case .original: L("help_list_rumble_feel_original")
        case .soft: L("help_list_rumble_feel_gentle")
        case .kickStart: L("help_list_rumble_feel_kick_only")
        case .pulsing: L("help_list_rumble_feel_pulse_25")
        case .haptic: L("help_list_rumble_feel_haptic")
        }
    }

    /// Why the running rumble could not use its preset's technique (`RumbleProblem.text`): the technique's code name stays.
    private static func rumbleProblemText(_ problem: RumbleProblem, preset: RumblePreset) -> String {
        let technique = preset.profile.pulseMilliseconds > 0 ? "PULSE" : "AMPLITUDE"
        return switch problem {
        case .noAmplitudeControl: L("rumble_problem_no_amplitude")
        case .singleVibratorOnly: L("rumble_problem_single_vibrator", technique)
        case .failed(let reason): L("rumble_problem_failed", technique, reason)
        }
    }

    /// Where the focus starts on [page]: the row that opened the page above it is handled by ``go(_:)``; the Rumble page starts
    /// on the active preset (StreamMenuRoot.kt:663-664), the others on their first item.
    private func firstFocus(_ page: MenuPage) -> String {
        if page == .rumble || page == .touchRumble { return StreamMenuState.rowID(Self.rumbleRowID(rumbleConfiguration.profile)) }
        if page == .bitrate { bitrateRequested = min(max(currentBitrateKbps, Self.bitrateRange.lowerBound), Self.bitrateRange.upperBound) }
        return menuContent(page).ids.first ?? StreamMenuState.backID
    }

    /// The tile's page opens in the popover; its own tile again closes the popover, another tile's page replaces it.
    func openMenuPage(_ page: MenuPage) {
        guard menuOpen else { return }
        if menu.page == page {
            dismissPopover()
            return
        }
        picker = nil
        playCue?(page.parent == .main ? .menuOpen : .open)
        if page == .overlay {
            let kept = menuVariant.isConsole && !statisticsOverlay.isShown && playStationSettings.bool(StreamSettingsForm.perfOverlayLite)
            statisticsOffCompact = statisticsOverlay == .compact || kept
        }
        menu.open(page, focusing: firstFocus(page))
        // SpecialKeys.kt:33: a custom key file that could not be read
        if page == .keys, specialKeysFailed { toast?(L("wrong_import_format"), .warning, ToastTiming.streamShortMs) }
    }

    /// B (or the back circle): a picker closes first; then one level up, to the row that opened the page or to its tile; on the
    /// dock it resumes.
    func menuBack() {
        guard menuOpen else { return }
        if picker != nil {
            closePicker()
            return
        }
        guard let exit = StreamMenuNavigation.afterBack(menu.page) else {
            playCue?(.back)
            closeMenu()
            return
        }
        playCue?(exit.page == .main ? .menuClose : .back)
        go(exit)
    }

    /// A tap outside the popover closes it and never resumes the stream.
    func dismissPopover() {
        guard menuOpen, let exit = StreamMenuNavigation.afterDismiss(menu.page) else { return }
        playCue?(.menuClose)
        go(exit)
    }

    /// A tap outside the dock and the popover: the popover closes first, then the menu (it resumes the stream). The tap is the
    /// menu's alone: the game gets no click (the menu paused its input, and a release without a press is not sent).
    func tapOutside() {
        switch StreamMenuNavigation.afterOutsideTap(menu.page, closing: menuClosing() || !menuOpen) {
        case .dismissPopover(let exit): playCue?(.menuClose); go(exit)
        case .closeMenu: playCue?(.back); closeMenu()
        case .none: break
        }
    }

    private func go(_ exit: PageExit) {
        picker = nil
        menu.go(exit, focusing: exit.focusRow.map { StreamMenuState.rowID($0.rawValue) })
    }

    /// Left (-1) or right (+1) on the focused row of the popover: a slider steps (faster the longer the key is held), a choice
    /// goes to its next value. False when the focused item adjusts nothing, so the focus moves instead.
    @discardableResult
    func adjustFocusedRow(_ direction: Int, repeatCount: Int = 0) -> Bool {
        let focusedID = menu.focus.focused?.base as? String
        guard case let .rows(rows) = menuContent(menu.page),
            let row = rows.first(where: { StreamMenuState.rowID($0.id) == focusedID }), row.enabled
        else { return false }
        if case .choice = row.value, let step = row.step {
            step(direction)
            playCue?(.step)
            return true
        }
        guard let set = row.set, let next = row.stepped(direction, steps: row.acceleration(repeatCount: repeatCount)) else { return false }
        if row.sliderSpec?.value == next { return true }
        set(next)
        playCue?(.step)
        return true
    }

    // MARK: Actions of the menu pages

    static let brightnessRange = 5...100
    static let brightnessStep = 5

    private static func rounded(_ percent: Int) -> Int {
        min(max(Int((Double(percent) / Double(brightnessStep)).rounded()) * brightnessStep, brightnessRange.lowerBound), brightnessRange.upperBound)
    }

    func setBrightness(_ percent: Int) {
        guard let brightness else { return }
        let value = Self.rounded(percent)
        brightnessPercent = value
        brightnessChosen = value
        brightness.set(value)
    }

    /// Gives the screen's own brightness back (the stream is left or the app goes to the background).
    func restoreBrightness() {
        brightness?.restore()
    }

    /// A key combination to the PC; the menu closes first.
    func send(_ combo: KeyCombo) {
        closeMenu()
        input?.send(combo)
    }

    func runServerCommand(_ index: Int) {
        closeMenu()
        input?.runServerCommand(index)
    }

    // MARK: DELOS Geranos

    /// Tells the input whether the touch controls are controller 0 now, and whether its rumble plays on the device.
    private func syncTouchControls() {
        guard let input, let geranos else { return }
        input.onScreenRumble = geranos.values.bool(.geranosRumble)
        input.onScreenFollows = geranos.presence.on
        input.setOnScreenControls(geranos.visible ? geranos.state : nil)
    }

    /// The touch controls are over the stream now.
    var touchControlsOn: Bool { geranos?.visible == true }

    /// The Touch page (`MenuPage.TOUCH`): the rows of Settings → Controls → Touch controls, live.
    private var touchControlRows: [StreamMenuRow] {
        guard let geranos else { return [] }
        // A console has no mouse: its camera is the stick, whatever an older version stored
        var chosen = geranos.values
        if menuVariant.isConsole { chosen.set(.geranosCamera, SettingKey.geranosCamera.defaultValue) }
        var values = chosen
        values.set(.geranos, .bool(touchControlsOn))
        // All of them also while only a gamepad keeps the controls away
        return GeranosPrefs.rows(chosen, haptics: capabilities.haptics).compactMap { id in
            if menuVariant.isConsole, id == SettingKey.geranosCamera.rawValue { return nil }
            if GeranosPrefs.places[id] != nil { return touchRumbleRow(id) }
            guard let key = SettingKey(rawValue: id), let spec = SettingsCatalog.spec(id) else { return nil }
            @MainActor func set(_ value: StoredSetting) { setTouchControl(key, value) }
            switch spec.kind {
            case .toggle:
                let on = values.bool(key), main = key == .geranos
                return StreamMenuRow(
                    id: spec.id, icon: spec.icon, label: main ? L("stream_menu_row_enabled") : spec.label, value: .toggle(on),
                    enabled: key != .geranosRumble || rumbleConfiguration.enabled, help: main ? L("stream_help_touch_controls") : spec.help ?? "", activate: { set(.bool(!on)) })
            case .choice(let choices):
                let selected = choices.firstIndex { $0.value == values.text(key) } ?? 0
                @MainActor func pick(_ index: Int) { set(.text(choices[(index % choices.count + choices.count) % choices.count].value)) }
                return StreamMenuRow(
                    id: spec.id, icon: spec.icon, label: spec.label,
                    value: .choice(label: choices[selected].label, options: choices.map(\.label), selected: selected),
                    help: choices[selected].help ?? spec.help ?? "", activate: { pick(selected + 1) }, set: { pick($0) }, step: { pick(selected + $0) })
            case let .slider(range, step, _, unit):
                return StreamMenuRow(
                    id: spec.id, icon: spec.icon, label: spec.label, value: .slider(value: values.int(key), range: range, step: step, unit: unit),
                    help: spec.help ?? "", activate: {}, set: { set(.int($0)) })
            default: return nil
            }
        }
    }

    /// Rumble feel, which opens the presets, and Device rumble strength on the Touch page: the vibration section's own settings in a second place.
    private func touchRumbleRow(_ id: String) -> StreamMenuRow {
        let enabled = rumbleConfiguration.enabled
        guard id == GeranosPrefs.feelRow else {
            return StreamMenuRow(
                id: id, icon: Symbols.strength, label: L("title_seekbar_vibrate_fallback_strength"),
                value: .slider(value: rumbleConfiguration.deviceStrength, range: 1...200, step: 1, unit: "%"), enabled: enabled,
                help: L("help_seekbar_vibrate_fallback_strength"), activate: {}, set: { [self] in setRumbleStrength($0) })
        }
        return StreamMenuRow(
            id: id, icon: Symbols.preset, label: L("stream_menu_row_rumble_feel"),
            value: .text(L(rumbleConfiguration.activePreset?.labelKey ?? "debug_preset_custom")), enabled: enabled, help: L("help_list_rumble_feel"),
            activate: { [self] in openMenuPage(.touchRumble) })
    }

    /// A row of the Touch page: the running controls take it at once, and it is kept for the game, or in the PlayStation settings on a
    /// console (`setTouchControl`).
    func setTouchControl(_ key: SettingKey, _ value: StoredSetting) {
        guard let geranos else { return }
        let stored = geranos.set(key, value)
        if [.geranos, .geranosOnlyWithout, .geranosRumble].contains(key) { syncTouchControls() }
        // The switch may show the controls beside a gamepad for now, which is no setting
        guard stored else { return }
        guard menuVariant.isConsole else {
            saveMenuSettings?([key: value])
            return
        }
        switch value {
        case .bool(let on): playStationSettings.set(key.rawValue, on)
        case .int(let number): playStationSettings.set(key.rawValue, number)
        case .text(let text): playStationSettings.set(key.rawValue, text)
        }
    }

    /// Apply of the Bitrate page (`applyBitrate`, StreamMenu.kt:308-331): asks the PC for [kbps] while the stream runs.
    func applyBitrate(_ kbps: Int) {
        let steps = self.steps
        let id = attemptID
        let task = bitrate.apply(kbps, connected: { [weak self] in self?.phase == .streaming && self?.attemptID == id },
                                 change: { try await steps.setRuntimeBitrate($0) })
        // What the host applied goes onto the slider (`accepted`, StreamMenuRoot.kt:596)
        Task { [weak self] in
            await task?.value
            guard let self, self.attemptID == id else { return }
            switch self.bitrate.result {
            case .accepted(let applied)?, .limited(let applied)?: self.bitrateRequested = applied
            default: break
            }
        }
    }

    /// Frame generation of the menu: live, and kept like the upscaler (in the PlayStation settings on a console;
    /// StreamMenu.kt:535-539).
    func frameGenerationChanged() {
        if menuVariant.isConsole {
            playStationSettings.set(SettingKey.frameGeneration.rawValue, frameGeneration.settings.storedValue)
        } else {
            menuSettingChanged(.frameGeneration)
        }
        turnOffWhatDoesNotFit()
    }

    /// A DELOS Pearl or DELOS Tide that is on but too slow for the stream as it now runs (a higher supersampling, say) is turned
    /// off, as in Settings (StreamMenuRoot.kt:326-341, ``StreamSettingsForm/turnOffWhatDoesNotFit(_:)``; owner, 2026-12-14). The
    /// verdict changes only with the menu's own changes during a stream, so it is checked after each of them.
    private func turnOffWhatDoesNotFit() {
        guard let gpu = gpuVerdict else { return }
        if gpu.measured && !gpu.pearlFits && upscaler.requested && upscaler.mode == .pearl {
            upscaler.setEnabled(false)
            upscalerChanged()
        }
        if frameGeneration.settings.enabled && !gpu.tideFits && (gpu.measured || !gpu.tideRoom) {
            frameGeneration.set(enabled: false)
            frameGenerationChanged()
        }
    }

    // MARK: Upscaler, gyro smoothing and rumble feel of the menu

    /// An upscaler change of the page: kept where its value comes from (`upscalerChanged`, MenuSaveRule).
    private func upscalerChanged() {
        if menuVariant.isConsole {
            for (key, value) in UpscalerSave.values(upscaler) {
                switch value {
                case .bool(let value): playStationSettings.set(key.rawValue, value)
                case .int(let value): playStationSettings.set(key.rawValue, value)
                case .text(let value): playStationSettings.set(key.rawValue, value)
                }
            }
        } else {
            menuSettingChanged(.upscaler)
        }
        turnOffWhatDoesNotFit()
    }

    /// Picks DELOS Pearl's neural model; the renderer starts Pearl again with it, and it is kept like the other upscaler rows.
    private func setPearlNet(_ net: PearlNet) {
        upscaler.setNet(net)
        upscalerChanged()
    }

    func setUpscalerMode(_ mode: UpscalerMode) {
        upscaler.setMode(mode)
        upscalerChanged()
    }

    func setSupersampling(_ level: Int) {
        upscaler.setSupersamplingLevel(level)
        upscalerChanged()
    }

    /// The More page's gyro smoothing: the running input takes it at once (the next motion sample uses it), and it is kept
    /// where its value comes from like the upscaler (in the PlayStation settings on a console; MenuAutoSave, MenuSaveRule,
    /// StreamMenu.kt:375-377).
    func setGyroSmoothing(_ percent: Int) {
        let value = min(max(percent, 0), 100)
        controllerOptions.gyroSmoothing = value
        input?.gyroSmoothing = value
        if menuVariant.isConsole {
            playStationSettings.set(SettingKey.gyroSmoothing.rawValue, value)
            return
        }
        menuSettingChanged(.gyroSmoothing)
    }

    /// A preset of the Rumble feel page: the running stream rumbles with it from the next event and it is kept where its
    /// value comes from; no sample plays and the menu stays open (StreamMenu.kt:425-438).
    func selectRumblePreset(_ preset: RumblePreset) {
        rumbleConfiguration.applyPreset(preset)
        rumblePresetChosen?(preset)
    }

    func setRumbleIntensity(_ value: Int) {
        rumbleConfiguration.controllerIntensity = value / 5 * 5
        rumbleIntensityChosen?(rumbleConfiguration.controllerIntensity)
    }

    func setRumbleStrength(_ value: Int) {
        rumbleConfiguration.deviceStrength = value
        rumbleStrengthChosen?(rumbleConfiguration.deviceStrength)
    }

    func setVideoScaleMode(_ mode: VideoScaleMode) {
        guard videoScaleMode != mode else { return }
        videoScaleMode = mode
        touchPicture?.fit = PictureFit(shownScaleMode)
        videoScaleModeChosen?(mode)
    }

    /// The scale mode the picture is drawn with: the player's, or whole.
    var shownScaleMode: VideoScaleMode { wholePicture ? .fit : videoScaleMode }

    /// iPhone Duo's window is divided anew ([duo]; nil: not divided). The PC is not asked for anything, the stream goes on.
    func divide(_ duo: StreamDuo?) {
        controlsApart = duo?.controls != nil
        pictureSwipes = duo?.pictureSwipes ?? true
        guard wholePicture != (duo?.picture != nil) else { return }
        wholePicture.toggle()
        scaleModeApplied?(shownScaleMode)
        touchPicture?.fit = PictureFit(shownScaleMode)
        if let touchArea { surfaceLaidOut(touchArea) }
    }

    /// The device folds or turns: what the fingers hold comes up at the PC, once, before the controls stand elsewhere.
    func releaseTouches() {
        geranos?.release()
        fullKeyboard.releaseInput()
        touchScreen?.cancelAll(time: Self.milliseconds(ProcessInfo.processInfo.systemUptime))
    }

    /// Called only by a player's change of a menu row, never while the menu opens: written once it settles.
    private func menuSettingChanged(_ setting: MenuSavedSetting) {
        guard saveMenuSettings != nil else { return }
        autoSave.changed(setting)
        scheduleAutoSave()
    }

    private func scheduleAutoSave() {
        autoSaveTask?.cancel()
        guard let delay = autoSave.nextDelay() else { return }
        autoSaveTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(delay))
            guard !Task.isCancelled, let self else { return }
            self.autoSave.tick()
            self.scheduleAutoSave()
        }
    }

    /// Writes the pending menu changes now: the menu closed or the stream ends (`flushAutoSave`).
    func flushAutoSave() {
        autoSaveTask?.cancel()
        autoSaveTask = nil
        autoSave.flush()
    }

    /// Send clipboard of the More page (StreamMenu.kt:453): this device's clipboard to the PC, also a clip DELOS marked.
    func sendClipboard() {
        steps.clipboard?.send(force: true)
    }

    /// Get clipboard of the More page (StreamMenu.kt:454): the PC's clipboard to this device.
    func getClipboard() {
        steps.clipboard?.get()
    }

    /// The Keyboard tile (`toggleFullKeyboard`): the menu closes, then the Delos full keyboard comes up (it takes the
    /// controllers and the pointer) or goes away.
    func toggleFullKeyboard() {
        closeMenu()
        guard phase == .streaming else { return }
        if fullKeyboard.open {
            closeFullKeyboard()
        } else {
            fullKeyboard.show()
            input?.padCapture = { [weak self] old, new in self?.fullKeyboard.controller(old, new) }
            input?.mouseSuspended = true
            #if os(tvOS)
            remoteKeyboard.start()
            #endif
        }
    }

    #if os(tvOS)
    /// The Siri Remote drives the full keyboard while it is up.
    @ObservationIgnored private lazy var remoteKeyboard = SiriRemoteKeyboard { [weak self] old, new in
        self?.fullKeyboard.controller(old, new)
    }
    #endif

    /// The full keyboard goes away (its Hide key, B, the tile): what it held comes up at the PC, the controllers and the
    /// pointer are the game's again.
    func closeFullKeyboard() {
        fullKeyboard.hide()
        input?.padCapture = nil
        input?.mouseSuspended = false
        #if os(tvOS)
        remoteKeyboard.stop()
        #endif
    }

    /// More's Open system keyboard (`toggleSystemKeyboard`): the menu closes, then the system keyboard comes up or goes away.
    func toggleSystemKeyboard() {
        KeyboardTileLog.note("row: system keyboard; offered \(capabilities.systemKeyboard), shown \(systemKeyboardShown), menu open \(menuOpen)")
        guard capabilities.systemKeyboard else { return }
        closeMenu()
        systemKeyboardShown.toggle()
    }

    /// The system took the keyboard away (its own hide button).
    func keyboardDismissed() {
        KeyboardTileLog.note("row: the system keyboard went away")
        systemKeyboardShown = false
    }

    /// More's row that raises the system keyboard (Android's Open Android keyboard), where there is one.
    private var systemKeyboardRows: [StreamMenuRow] {
        guard capabilities.systemKeyboard else { return [] }
        return [
            StreamMenuRow(
                id: MenuRowID.systemKeyboard.rawValue, icon: Symbols.androidKeyboard, label: L("stream_menu_row_system_keyboard"),
                value: .action, help: L("stream_help_open_system_keyboard"), activate: { [self] in toggleSystemKeyboard() })
        ]
    }

    func typed(_ text: String) {
        input?.type(text, asText: keyboardOptions.commitText)
    }

    func typedBackspace() {
        input?.backspace()
    }

    private func startStatistics() {
        guard let source = steps.statisticsSource else { return }
        // Debug builds: an A/B run (`ab_seconds`, StreamAb) ends its stream itself, as Disconnect does
        let abSeconds = StreamAb.current.armed ? StreamAb.current.seconds : 0
        if let after = StreamAb.opensMenuAfter {
            Task { [weak self] in
                try? await Task.sleep(for: .seconds(after))
                self?.openMenu()
            }
        }
        statisticsTask = Task { [weak self] in
            do {
                var elapsed = 0
                while !Task.isCancelled {
                    try await Task.sleep(for: .seconds(1))
                    var reading = await source.sample()
                    guard !Task.isCancelled else { return }
                    guard let self else { return }
                    // The bitrate asked for (Android `diagBitrateKbps`): the menu's live change, else the launch's
                    let target = self.currentBitrateKbps
                    reading?.targetKbps = target > 0 ? target : nil
                    self.statistics = reading
                    elapsed += 1
                    if abSeconds > 0, elapsed == abSeconds {
                        Task { @MainActor [weak self] in await self?.leave(quit: false) }
                    }
                }
            } catch is CancellationError {
                // Leaving, termination and suspension cancel the sampler before the core stops.
            } catch {
                Logger(subsystem: "io.github.meitoncz.delos", category: "StreamStatistics")
                    .error("Statistics sampling clock failed: \(error.localizedDescription, privacy: .public)")
            }
        }
    }

    private func stopStatistics() {
        if statisticsTask != nil, let source = steps.statisticsSource {
            Task { await source.finishAB() }
        }
        statisticsTask?.cancel()
        statisticsTask = nil
        statistics = nil
        connectionNotice = nil
    }

    // MARK: Background

    /// The app goes to the background. iOS suspends it and the connection would break while it is away (the owner
    /// came back to a black screen and a failure), so the stream is closed now, as Disconnect does: the game keeps
    /// running on the PC. The loader shows until ``returnedToForeground()`` connects again. Synchronous, so a return
    /// right after it finds the stream suspended; the returned task ends when the connection is closed.
    ///
    /// With Picture in Picture the stream stays: shown in its window, it is watched (``pictureInPicture(_:)``); while the
    /// window may still come (it starts as the app leaves), the stream is closed only after ``pictureInPictureGrace`` without
    /// it, and the returned task ends then.
    ///
    /// On iPhone and iPad a short absence (``shortAbsence``) keeps the stream too: the Notification Center pulled over the
    /// whole screen is the background for the system, and a look at it must not cost a new connection. An Apple-only rule:
    /// Android's notification shade does not stop the activity.
    @discardableResult
    func enteredBackground() -> Task<Void, Never>? {
        inBackground = true
        guard phase == .connecting || phase == .streaming, !suspended, !pictureInPictureShown else { return nil }
        let wait = max(pictureInPictureMayStart ? pictureInPictureGrace : .zero, absenceKept())
        guard wait > .zero else { return closeForBackground() }
        let task = Task { [weak self] in
            try? await Task.sleep(for: wait)
            guard !Task.isCancelled, let self, self.inBackground, !self.pictureInPictureShown else { return }
            // The stop takes background time of its own (StreamStops)
            let closed = self.closeForBackground()
            self.endBackgroundWait()
            await closed?.value
        }
        backgroundWait = task
        return task
    }

    /// Nothing keeps the stream in the background: a PC's is closed until the return, a console's session is parked or ends.
    @discardableResult
    private func closeForBackground() -> Task<Void, Never>? {
        guard menuVariant.isConsole else { return suspend() }
        // Before the park, which takes the same background time
        endBackgroundWait()
        guard phase == .connecting || phase == .streaming, !suspended, !consoleParked else { return nil }
        if phase == .streaming, parkConsole() { return nil }
        return endConsoleForBackground()
    }

    /// How long the running stream stays while the app is away; zero where the system grants no time for it, and during a
    /// stream test, whose readings would be wrong.
    private func absenceKept() -> Duration {
        guard shortAbsence > .zero, phase == .streaming, test?.active != true, let grace = backgroundGrace,
              let granted = grace.begin(expired: { [weak self] in self?.absenceExpired() }) else { return .zero }
        let keep = min(shortAbsence, granted - Self.parkMargin)
        guard keep > .zero else {
            grace.end()
            return .zero
        }
        return keep
    }

    /// The system wants its time back before the wait is over: the stream is closed now.
    private func absenceExpired() {
        if inBackground, !pictureInPictureShown { closeForBackground() }
        endBackgroundWait()
    }

    /// The wait in the background is over, whichever way: its time goes back to the system.
    private func endBackgroundWait() {
        guard backgroundWait != nil else { return }
        backgroundWait?.cancel()
        backgroundWait = nil
        backgroundGrace?.end()
    }

    /// A console stream that cannot wait in the background ends, as Disconnect does: the game keeps running on the console,
    /// and the end shows on return.
    private func endConsoleForBackground() -> Task<Void, Never> {
        endedByClient = true
        hideMenu()
        stopPlaytime()
        stopStatistics()
        stopInput()
        endPictureInPicture()
        restoreBrightness()
        phase = .ended
        return endAttempt()
    }

    /// Closes the stream for the background (``enteredBackground()``), which also ends a stream test.
    @discardableResult
    private func suspend() -> Task<Void, Never>? {
        test?.end(.background)
        guard let closed = close() else { return nil }
        DiagLog.i("Stream", "In the background: the stream is closed until the app is back")
        Task {
            await closed.value
            DiagLog.i("Stream", "The stream closed for the background has stopped")
        }
        return closed
    }

    /// Closes the connection and shows the loader until ``resume()``; the game keeps running on the PC.
    @discardableResult
    private func close() -> Task<Void, Never>? {
        guard phase == .connecting || phase == .streaming, !suspended else { return nil }
        endPictureInPicture()
        stopStatistics()
        suspended = true
        hideMenu()
        systemKeyboardShown = false
        closeFullKeyboard()
        restoreBrightness()
        stopInput()
        phase = .connecting
        progress = 0
        negotiatedVideo = nil
        return endAttempt()
    }

    /// Resumes the same game on the PC with a new connection, launched once the closed one has stopped.
    private func resume() {
        suspended = false
        if let brightnessChosen { brightness?.set(brightnessChosen) }
        steps = makeSteps()
        run()
    }

    /// The app is back: the same game is resumed on the PC with a new connection, launched once the closed one has
    /// stopped. A stream that Picture in Picture kept is the player's again.
    func returnedToForeground() {
        inBackground = false
        endBackgroundWait()
        leavePictureInPicture()
        if consoleParked {
            takeBackConsole()
            return
        }
        // Back from the app switcher or Control Center without a suspension: the stream ran on, the window has the keyboard
        // again. A suspended stream starts over and sends the clipboard once it runs.
        guard suspended else {
            focusGained()
            return
        }
        resume()
    }

    // MARK: Stream test

    /// The stream test's next phase: the connection is closed and made again, as the background and the return do.
    private func reconnect() {
        guard close() != nil else { return }
        resume()
    }

    /// The picture is the player's: the test's phase begins, or the player hears that the test stopped meanwhile.
    private func beginTestPhase() {
        guard phase == .streaming, let test else { return }
        if test.takeNotice() { toast?(L("stream_test_stopped"), .info, ToastTiming.streamLongMs) }
        guard test.begin(video: negotiatedVideo, bitrateKbps: currentBitrateKbps, over: { [weak self] in self?.testPhaseOver() })
        else { return }
        toast?(L("stream_test_phase", Int32(test.index + 1), Int32(test.phases.count)), .info, ToastTiming.streamShortMs)
    }

    private func testPhaseOver() {
        guard phase == .streaming, let test, test.active else { return }
        if test.next() {
            reconnect()
        } else {
            toast?(L("stream_test_finished"), .success, ToastTiming.streamLongMs)
        }
    }

    // MARK: Console session park

    /// How long a console session waits in the background at most (PsSessionPark.KEEP_MS of DELOS for Android).
    static let parkKeep: Duration = .seconds(5 * 60)
    /// Kept back from the time the system grants, so the session is closed cleanly before the app is suspended.
    static let parkMargin: Duration = .seconds(5)
    /// The system's time in the background (``SystemBackgroundGrace`` on iPhone, iPad and Apple TV), for a parked console
    /// session or a short absence; nil: neither is kept.
    @ObservationIgnored var backgroundGrace: (any BackgroundGrace)?
    /// A console session waits in the background (``parkConsole()``).
    @ObservationIgnored private(set) var consoleParked = false
    @ObservationIgnored private var parkTimer: Task<Void, Never>?
    /// The parked session is about to play again.
    @ObservationIgnored var onTakeBack: (() -> Void)?

    /// Keeps the running console session while the app is away (PsSessionPark, DelosStreamActivity.java:1501): its
    /// heartbeats and controller state go on, pictures and sound are dropped. Android keeps it for 5 minutes; iOS suspends
    /// the app, so here it lasts only as long as the system's background time allows, less ``parkMargin``. False where the
    /// system grants none.
    private func parkConsole() -> Bool {
        // Only a PlayStation session can be parked
        guard menuVariant == .playStation, let actions = playStationActions, let grace = backgroundGrace,
              let granted = grace.begin(expired: { [weak self] in self?.parkExpired() }) else { return false }
        let keep = min(Self.parkKeep, granted - Self.parkMargin)
        guard keep > .zero else {
            grace.end()
            return false
        }
        consoleParked = true
        firstFrameWatch?.cancel()
        hideMenu()
        // Nothing stays held in the game while nobody plays
        input?.paused = true
        releaseTouches()
        restoreBrightness()
        actions.park()
        DiagLog.i("PlayStation", "Session parked for \(Int(keep / .seconds(1))) s")
        parkTimer = Task { [weak self] in
            try? await Task.sleep(for: keep)
            guard !Task.isCancelled else { return }
            self?.parkExpired()
        }
        return true
    }

    /// The park's time ran out while the app is still away: the session is closed, as without a park, and the system's
    /// time is given back once it is.
    @discardableResult
    func parkExpired() -> Task<Void, Never>? {
        guard let grace = unpark() else { return nil }
        guard phase == .streaming else {
            grace.end()
            return nil
        }
        DiagLog.i("PlayStation", "Parked session closed: the background time ran out")
        let closed = endConsoleForBackground()
        return Task {
            await closed.value
            grace.end()
        }
    }

    /// The app is back within the park: the same session plays again (PsSessionPark.take). A session the console ended
    /// meanwhile shows its end.
    private func takeBackConsole() {
        unpark()?.end()
        guard phase == .streaming else { return }
        DiagLog.i("PlayStation", "Parked session taken back")
        if let brightnessChosen { brightness?.set(brightnessChosen) }
        // A session opened anew never ends what the old one let rumble
        input?.forgetRumble()
        if !loader.cancellable { input?.paused = false }
        onTakeBack?()
        let id = attemptID
        // A session opened anew may take longer than the first picture may
        playStationActions?.takeBack { [weak self] in
            guard let self, !self.consoleParked else { return }
            self.watchFirstFrame(id)
        }
        focusGained()
    }

    /// Ends the park and returns the system's time to give back; nil when no session was parked.
    private func unpark() -> (any BackgroundGrace)? {
        guard consoleParked else { return nil }
        consoleParked = false
        parkTimer?.cancel()
        parkTimer = nil
        return backgroundGrace
    }

    // MARK: Picture in Picture

    /// The profile turned Picture in Picture on (`checkbox_enable_pip`) and the stream can be shown in it
    /// (``PictureInPictureVideo``); the screen sets it.
    var pictureInPictureEnabled = false
    /// The system may take the stream into its Picture in Picture window when the app leaves (AVKit's automatic start):
    /// the stream runs (Android's `pipAutoEnter`: connected). Not during a stream test, whose phases cannot go on there.
    var pictureInPictureMayStart: Bool { pictureInPictureEnabled && phase == .streaming && test?.active != true }
    /// The window shows the stream: Android's observer mode. Nothing reaches the PC, what was held came up there, the
    /// menu and the keyboards are closed, and the connection stays while the app is in the background.
    @ObservationIgnored private(set) var pictureInPictureShown = false
    /// How long the background waits for the window before the stream is closed as without it.
    @ObservationIgnored var pictureInPictureGrace: Duration = .seconds(2)
    /// How long a running PC or XBOX stream stays while the app is away; the screen sets ``shortAbsenceKeep`` on iPhone and iPad.
    @ObservationIgnored var shortAbsence: Duration = .zero
    /// Long enough for a look at the notifications, short enough that the sound of a game left with Home soon ends.
    static let shortAbsenceKeep: Duration = .seconds(5)
    /// The background waits before it closes the stream (``enteredBackground()``).
    @ObservationIgnored private var backgroundWait: Task<Void, Never>?
    @ObservationIgnored private var inBackground = false

    /// What AVKit's Picture in Picture window did (``PictureInPictureEvent``).
    func pictureInPicture(_ event: PictureInPictureEvent) {
        switch event {
        case .starting:
            guard pictureInPictureMayStart, !pictureInPictureShown else { return }
            pictureInPictureShown = true
            endBackgroundWait()
            hideMenu()
            systemKeyboardShown = false
            closeFullKeyboard()
            restoreBrightness()
            input?.paused = true
            geranos?.release()
            touchScreen?.cancelAll(time: Self.milliseconds(ProcessInfo.processInfo.systemUptime))
        case .failed:
            guard inBackground else { return leavePictureInPicture() }
            // The window did not come: the stream is closed as without it
            endBackgroundWait()
            closeForBackground()
        case .stopped(let restored):
            guard pictureInPictureShown else { return }
            // Closed from its own button while the app is away: the stream is closed as without it
            if inBackground, !restored {
                suspend()
            } else {
                leavePictureInPicture()
            }
        }
    }

    /// The stream is the player's again after its window: the input (unless the menu or the launch scene has it) and the
    /// chosen brightness.
    private func leavePictureInPicture() {
        guard pictureInPictureShown else { return }
        pictureInPictureShown = false
        if let brightnessChosen { brightness?.set(brightnessChosen) }
        if phase == .streaming, !menuOpen, !loader.cancellable { input?.paused = false }
        if phase == .streaming { watchFirstFrame(attemptID) }
    }

    /// The stream ends or is closed: whatever the window did, nothing is resumed.
    private func endPictureInPicture() {
        pictureInPictureShown = false
        endBackgroundWait()
    }

    // MARK: Leaving

    /// An XBOX was told to sleep and has not answered yet.
    @ObservationIgnored private var askingToSleep = false

    /// Leaves the stream: Disconnect (`quit` false) keeps the app running on the PC, Quit app ends it there too. As on
    /// Android the player does not wait for the stop, which goes on behind the library and holds back the next stream
    /// (``StreamStops``, DelosStreamActivity.java:1741-1835): Disconnect ends with its exit scene (``leavingHold``), Quit app
    /// once the PC has answered, at most ``quitWait`` later (Shell.kt:554-570); its result is a toast in the library. A
    /// call while the stream is already leaving returns when it has left the screen.
    func leave(quit: Bool, scene: Bool = false) async {
        switch phase {
        case .leaving:
            await leaving?.value
            return
        case .ended: return
        case .failed:
            phase = .ended
            return
        case .connecting, .streaming:
            break
        }
        #if DELOS_XBOX
        // This console may refuse to sleep: it is asked first, and the stream ends only once it took the command (`StreamMenu.android.kt:716-722`)
        if quit, menuVariant == .xbox, !leavingQuits, let actions = playStationActions {
            // Also after the menu's exit, which had kept the input
            hideMenu()
            menuLeaving = false
            input?.paused = false
            // Chosen again while it is still being asked
            guard !askingToSleep else { return }
            askingToSleep = true
            let sleeps = await actions.restMode()
            askingToSleep = false
            if sleeps {
                await leave(quit: false, scene: scene)
            } else {
                toast?(L("xbox_menu_sleep_failed"), .error, ToastTiming.streamLongMs)
            }
            return
        }
        #endif
        // Disconnect brings the PC's clipboard along with Smart Clipboard Sync (DelosStreamActivity.java:2086-2091)
        if !quit, phase == .streaming { steps.clipboard?.disconnecting() }
        stopStatistics()
        hideMenu()
        // No return from the background starts another attempt now; the one that ran is the one the PC quits
        suspended = false
        endPictureInPicture()
        let steps = self.steps
        leavingQuit = quit
        leavingScene = scene
        leavingOver = quit ? nil : .distantPast
        phase = .leaving(quit ? StreamText.quitting(appName: steps.appName) : L("stream_exit_disconnecting"))
        stopInput()
        let psRest = quit && menuVariant.isConsole
        let psActions = playStationActions
        let hold = scene ? leavingHold : .zero
        let fade = scene ? leavingFade : .zero
        let quitWait = quitWait
        let began = ContinuousClock.now
        // Each step with its time since the leaving began, so a leaving that hangs shows the last step that finished
        @MainActor func logStep(_ step: String) {
            DiagLog.i("Stream", "Leaving: \(step) after \(Int(began.duration(to: .now) / .milliseconds(1))) ms")
        }
        DiagLog.i("Stream", quit ? "Leaving: Quit app" : "Leaving: Disconnect")
        // A new stream waits until this stop and Quit game's request are over (StreamStops; DelosStreamActivity.java:1710-1722)
        let running = stops.begin()
        let stopped = psRest ? nil : endAttempt()
        // The screen may be gone before this is over: it holds what it still needs
        let toast = toast
        let finished = Task { @MainActor in
            defer { running.end() }
            if let stopped {
                await stopped.value
            } else {
                _ = await psActions?.restMode()
                logStep("rest mode asked")
                await self.endAttempt().value
            }
            logStep("stream stopped")
            guard quit, !psRest else { return }
            // DelosStreamActivity.java:1822-1831: a long toast either way
            if await steps.quitApp() {
                logStep("the PC quit the app")
                toast?(StreamText.quitSuccess(appName: steps.appName), .success, ToastTiming.streamLongMs)
            } else {
                logStep("the PC did not quit the app")
                toast?(StreamText.quitFailure(appName: steps.appName), .error, ToastTiming.streamLongMs)
            }
        }
        let task = Task { @MainActor [weak self] in
            var end = began.advanced(by: hold)
            if quit {
                if await !finishes(finished, within: hold + quitWait) { logStep("no longer waiting for the PC") }
                self?.leavingOver = Date()
                end = max(end, .now.advanced(by: fade))
            }
            // The exit scene plays out before the library comes back
            try? await ContinuousClock().sleep(until: end)
            self?.phase = .ended
            logStep("back to the library")
        }
        leaving = task
        await task.value
    }

    /// Back to library on the result overlay.
    func dismiss() {
        if case .failed = phase { phase = .ended }
    }

    // MARK: Touch

    enum TouchPhase { case began, moved, ended, cancelled }

    /// The surface the touches arrive on, in pixels: its size and the pixels per point.
    struct TouchArea: Equatable {
        var width: CGFloat
        var height: CGFloat
        var scale: CGFloat = 1
    }

    // MARK: Loader

    /// The loader can be cancelled now: its scene is up, while it connects and while it opens over the picture.
    var loaderCancellable: Bool { loader.cancellable && (phase == .connecting || phase == .streaming) }

    /// Cancels the loader in any phase (B, Escape, the Cancel pill): this client's attempt ends and the library comes back.
    /// The game is never quit on the PC and no result overlay is shown (``LoaderCancel/plan``). One cancel per attempt.
    func cancelLoader() async {
        guard loaderCancellable, loader.request() else { return }
        await leave(quit: LoaderCancel.plan.quitGame)
    }

    /// The launch scene is over: the stream is the player's.
    func loaderEnded() {
        loader.ended()
        if phase == .streaming, !menuOpen, !pictureInPictureShown, !consoleParked { input?.paused = false }
        beginTestPhase()
    }

    /// One touch on the stream (``touches(_:_:area:time:)``).
    func touch(_ id: Int, _ touchPhase: TouchPhase, at point: CGPoint, area: TouchArea, time: TimeInterval) {
        touches(touchPhase, [TouchSample(id: id, x: point.x, y: point.y)], area: area, time: time)
    }

    /// Touches on the stream that changed together, in pixels of [area]: the on-screen controls take the touches that land on
    /// them, the swipe up from the bottom edge opens the menu (unless the profile turned it off), the other
    /// touches go to the touch screen in its mode (``TouchScreen``). While the controls are moved or resized, the stream
    /// gets no touch. DELOS Geranos takes every finger the menu's swipe leaves, and beside it that swipe begins only in its free middle
    /// (``GeranosLayout/beginsMenuSwipe(_:_:shown:)``).
    func touches(_ touchPhase: TouchPhase, _ samples: [TouchSample], area: TouchArea, time: TimeInterval) {
        let screenPhase: TouchScreen.Phase = switch touchPhase {
        case .began: .began
        case .moved: .moved
        case .ended: .ended
        case .cancelled: .cancelled
        }
        // A touch that ends after the menu opened (its own swipe opened it) is forgotten all the same
        if touchPhase == .ended || touchPhase == .cancelled, phase != .streaming || menuOpen || loader.cancellable {
            for sample in samples {
                _ = swipe.ended(sample.id)
                geranos?.touch(sample.id, .cancelled, at: .zero, time: time * 1000)
            }
            touchScreen?.touches(.cancelled, samples, time: Self.milliseconds(time))
            return
        }
        guard phase == .streaming, !menuOpen, !loader.cancellable else { return }
        // A tap while the menu plays its exit is still the menu's: it never reaches the game (StreamMenuLayout.kt:133-140)
        if touchPhase == .began, menuClosing() { return }
        if area != touchArea { surfaceLaidOut(area) }
        var rest: [TouchSample] = []
        for sample in samples {
            let id = sample.id, point = CGPoint(x: sample.x, y: sample.y)
            // Where the finger is on the touch controls, nil where they do not lie on the picture
            let at = geranos.flatMap { !controlsApart && area.width > 0 && area.height > 0
                ? CGPoint(x: point.x / area.width * $0.size.width, y: point.y / area.height * $0.size.height) : nil }
            // StreamMenu.kt (#159): the touch reaches the game until it is recognized as the menu swipe
            let decision: MenuSwipe.Decision = switch touchPhase {
            case .began: sample.tool == .finger && menuSwipe && pictureSwipes ? swipe.began(id, at: point, height: area.height) { at.flatMap { geranos?.beginsMenuSwipe(id, at: $0) } } : .pass
            case .moved: swipe.moved(id, to: point, height: area.height)
            case .ended, .cancelled: swipe.ended(id)
            }
            switch decision {
            case .pass:
                if let geranos, let at, sample.tool == .finger {
                    let phase: GeranosControls.Phase = switch touchPhase {
                    case .began: .began
                    case .moved: .moved
                    case .ended: .ended
                    case .cancelled: .cancelled
                    }
                    if geranos.touch(id, phase, at: at, time: time * 1000) { continue }
                }
                rest.append(sample)
            case .consume: continue
            case .capture:
                // The menu opens; the touch is cancelled at the game with the others below
                openMenu()
                rest.append(sample)
            }
        }
        guard !rest.isEmpty else { return }
        // The swipe opened the menu: the other touches are over for the PC
        touchScreen?.touches(menuOpen ? .cancelled : screenPhase, rest, time: Self.milliseconds(time))
    }

    /// A finger on the touch controls' own part of the window (iPhone Duo), at [point] of it in points: the controls take it, or the
    /// swipe up from the part's bottom edge, [height] points down, opens the menu. It never reaches the picture.
    func controlTouch(_ id: Int, _ touchPhase: TouchPhase, at point: CGPoint, height: CGFloat, scale: CGFloat, time: TimeInterval) {
        let milliseconds = time * 1000, over = touchPhase == .ended || touchPhase == .cancelled
        guard phase == .streaming, !menuOpen, !loader.cancellable else {
            if over {
                _ = swipe.ended(id)
                geranos?.touch(id, .cancelled, at: .zero, time: milliseconds)
            }
            return
        }
        if touchPhase == .began, menuClosing() { return }
        let decision: MenuSwipe.Decision = switch touchPhase {
        case .began: menuSwipe ? swipe.began(id, at: point, height: height) { geranos?.beginsMenuSwipe(id, at: point) } : .pass
        case .moved: swipe.moved(id, to: point, height: height)
        case .ended, .cancelled: swipe.ended(id)
        }
        switch decision {
        case .pass:
            let phase: GeranosControls.Phase = switch touchPhase {
            case .began: .began
            case .moved: .moved
            case .ended: .ended
            case .cancelled: .cancelled
            }
            geranos?.touch(id, phase, at: point, time: milliseconds)
        case .consume: break
        case .capture: openMenu()
        }
    }

    /// Whether a mouse is connected, whose pointer touches are already the PC's mouse.
    var hasMouse: Bool { input?.hasMouse ?? false }
}

/// The profile's settings of the Delos full keyboard that are not its size.
struct FullKeyboardOptions: Equatable, Sendable {
    /// `checkbox_enable_sticky_modifier_key_virtual_keyboard`: a modifier held 300 ms stays down.
    var stickyModifiers = true
    /// `checkbox_vibrate_keyboard`.
    var vibrate = false
    /// `checkbox_enable_commit_text`: what the system keyboard types goes as text, not as key presses.
    var commitText = false
}

extension FullKeyboardOptions {
    init(_ settings: StreamSettings) {
        self.init(
            stickyModifiers: settings.bool(.enableStickyModifierKeyVirtualKeyboard), vibrate: settings.bool(.vibrateKeyboard),
            commitText: settings.bool(.enableCommitText))
    }
}

/// The keyboard's keys go to the PC through the stream's input, with the modifiers that are down (``GameInput/sendVirtualKey(_:pressed:)``).
extension StreamController: FullKeyboardHost {
    var stickyModifiers: Bool { keyboardOptions.stickyModifiers }

    func sendKey(_ code: Int, down: Bool) {
        guard let key = UInt8(exactly: code) else { return }
        input?.sendVirtualKey(key, pressed: down)
    }

    func haptic(_ haptic: KeyHaptic) {
        guard keyboardOptions.vibrate else { return }
        keyboardHaptic?(haptic)
    }
}
