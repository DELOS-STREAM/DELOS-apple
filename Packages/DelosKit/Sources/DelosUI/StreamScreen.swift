import DelosData
import DelosInput
import DelosMedia
import SwiftUI
#if canImport(UIKit)
import UIKit
#endif

/// A stream of one app of one PC (`DelosStreamActivity` of DELOS for Android, as far as P4 goes): the loader while it
/// connects, the video full screen with the controllers, keyboard, mouse and touch going to the PC, a minimal stream
/// menu (Resume, Overlay, Disconnect, Quit app), the statistics panel and the result overlay when the stream failed.
///
/// The stream menu opens with Select + Start pressed together and with the profile's own buttons beside them (``MenuShortcuts``; Home is
/// Guide and Task View on the PC, ``HomeGesture``), and with a swipe up from the band above the bottom
/// edge of the touch screen (``StreamMenuSwipe``, unless the profile turned it off).
struct StreamScreen: View {
    let hostID: String
    let appID: Int
    /// The profile the streaming time is recorded for (nil: none).
    let profileID: String?
    /// The current profile's stream settings, with the app's own laid over them (``ShellActions/streamSettings(hostID:appID:)``);
    /// a console's PlayStation settings on a console (``streamSettings(profile:console:)``).
    let settings: StreamSettings
    /// Keeps what the stream menu changed (by Android's key) where its value comes from (``MenuSaveRule``: the app's own
    /// value, else the profile); nil for a PlayStation stream, which keeps its PlayStation settings.
    let keepSettings: (@MainActor ([String: StoredSetting]) -> Void)?
    /// A PlayStation console's stream instead of a PC app's (nil: a PC).
    let playStation: PlayStationStreamTarget?
    /// Another console's stream, whose steps are a part of their own.
    let console: ConsoleStreamTarget?
    @Environment(HostStore.self) private var hosts
    @Environment(Navigator.self) private var navigator
    @Environment(Layers.self) private var layers: Layers?
    @Environment(Toasts.self) private var toasts: Toasts?
    @Environment(\.reducedMotion) private var reducedMotion
    @State private var controller: StreamController?
    @State private var renderer: (any VideoRenderer)?
    @State private var shutdownID: UUID?
    /// This stream's hold on the GPU benchmark (``GpuBenchmarkGate``): none runs while the stream screen is shown.
    @State private var benchmarkHold: UUID?
    /// This stream's hold on the screen's sleep (``IdleTimer``).
    @State private var awake: UUID?
    @State private var explained: (@MainActor () -> Screen?)?
    private var isConsole: Bool { playStation != nil || console != nil }
    /// The PlayStation stream menu's actions on the running console stream.
    @State private var bridge = PlayStationActionsBridge()
    @State private var consoleActions = ConsoleStreamActions()
    #if !os(macOS)
    @Environment(\.scenePhase) private var scenePhase
    #else
    @Environment(\.controlActiveState) private var controlActiveState
    #endif

    init(
        hostID: String, appID: Int, profileID: String? = nil, settings: StreamSettings,
        playStation: PlayStationStreamTarget? = nil, console: ConsoleStreamTarget? = nil, keepSettings: @escaping @MainActor ([String: StoredSetting]) -> Void = { _ in }
    ) {
        self.hostID = hostID
        self.appID = appID
        self.profileID = profileID
        let chosen = Self.streamSettings(profile: settings, console: playStation?.settings ?? console?.settings)
        #if DEBUG
        self.settings = DemoStreamSteps.settings(chosen)
        #else
        self.settings = chosen
        #endif
        self.playStation = playStation
        self.console = console
        self.keepSettings = playStation == nil && console == nil ? keepSettings : nil
    }

    /// The settings a stream plays with: the profile's for a PC, the console's own PlayStation settings for a console (they
    /// never inherit a PC profile). How the stream menu opens (its recorded buttons and the swipe) is app-wide
    /// (``GameSettingsModel/appWide``) and stays the profile's on a console too, as DELOS for Android's `StreamMenu` reads it
    /// from the profile on every stream (StreamMenu.android.kt:80-91, StreamMenuSettings.kt:41-43): a console's settings
    /// have no such rows, and their defaults left a recorded back paddle without its menu on a console.
    static func streamSettings(profile: StreamSettings, console: StreamSettings?) -> StreamSettings {
        guard var console else { return profile }
        console.streamMenuButtons = profile.streamMenuButtons
        console.streamMenuSwipe = profile.streamMenuSwipe
        return console
    }

    var body: some View {
        ZStack {
            if let controller, let renderer {
                StreamContent(
                    controller: controller, renderer: renderer, focus: navigator.focus, hostID: hostID, appID: appID, settings: settings,
                    sentFPS: Double(playStation?.request.fps ?? console?.settings.fps ?? settings.streamFPS(refreshRate: StreamDevice.current.maxFramesPerSecond)))
            }
        }
        .onAppear(perform: begin)
        .onDisappear(perform: end)
        .onReceive(NotificationCenter.default.publisher(for: StreamSettingsStore.didSave)) { notification in
            guard let profileID, notification.object as? String == profileID else { return }
            guard !isConsole else { return }
            // The rumble settings of this game: the profile's with the app's own laid over them, as at the start
            let profile = StreamSettingsStore().load(profile: profileID)
            controller?.rumbleConfiguration = GameSettingsStore().load(profile: profileID, hostID: hostID, appID: appID).merged(onto: profile).rumble
        }
        .onChange(of: controller?.phase) { old, phase in
            if phase == .ended {
                // The PC ended the session on its own (a stream that was leaving or failed is not "closed by the PC")
                if (old == .streaming || old == .connecting), controller?.endedByClient != true {
                    let name = StreamEndMessage.name(playStation?.name ?? console?.name ?? hosts.host(hostID)?.name, fallback: L("stream_result_default_pc"))
                    toasts?.show(L("stream_result_host_closed", name), icon: Symbols.info)
                }
                navigator.back()
            }
            // What a console's stream ended with may have a page of its own, with what to do about it
            if case .failed = phase, let page = explained?() {
                return go { navigator.toStart(then: page, focus: ResultFocus.retry) }
            }
            // The result overlay shows: OPEN, and the hint bar says Select and Back to library while it is up
            if case .failed = phase { layers?.feedback?.play(.open) }
            if let controller, phase != .ended {
                var failed = false
                if case .failed = phase { failed = true }
                navigator.setHints(ScreenHints(streamResult: failed), from: controller)
            }
        }
        // The stream menu opens (the shortcut, a swipe, the remote): OPEN; it closes with BACK, played where it is closed
        .onChange(of: controller?.menuOpen) { _, open in
            if open == true { layers?.feedback?.play(.open) }
        }
        #if !os(macOS)
        // iOS suspends an app that goes to the background; the Mac keeps streaming behind other windows
        .onChange(of: scenePhase) { _, now in
            guard let controller else { return }
            switch now {
            case .background: controller.enteredBackground()
            case .active: controller.returnedToForeground()
            // The keyboard went elsewhere (the app switcher, Control Center): what is held comes up at the PC
            case .inactive: controller.focusLost()
            @unknown default: break
            }
        }
        #else
        // The stream's window is no longer the key one (another app or window): what is held comes up at the PC; key again,
        // the clipboard goes along (Smart Clipboard Sync)
        .onChange(of: controlActiveState) { old, now in
            let key = { (state: ControlActiveState) in state == .key || state == .active }
            if !key(now) { controller?.focusLost() } else if !key(old) { controller?.focusGained() }
        }
        #endif
        #if os(iOS)
        // Works at the bottom edge only while the home indicator does not hide itself (``StreamEdgeGestures``)
        .defersSystemGestures(on: .all)
        #endif
    }

    private func begin() {
        guard controller == nil else { return }
        // The GPU benchmark's full load would slow DELOS Pearl and DELOS Tide: a running one stops, the next waits for the end
        benchmarkHold = GpuFitRunner.shared.gate.streamStarted()
        // Debug builds: the A/B measurement may ask for another pacing mode for this stream (StreamAb, `ab_frame_pacing`)
        var settings = self.settings
        settings.framePacing = StreamAb.framePacing(stored: settings.framePacing)
        // The PC's Remote Input: the stream takes input only and never has a picture
        let inputOnly = !isConsole && hosts.apps[hostID]?.first { $0.id == appID }?.isInputOnly == true
        if inputOnly { settings = settings.withoutPicture }
        // A console has no host-side frame timing for Phase lock: an A/B Phase lock streams with the console's default
        if isConsole { settings.framePacing = PlayStationSettings.framePacing(settings.framePacing) }
        // The Metal renderer unless Debug info's override asks for the display layer (RendererChoice); the Display settings
        // (scale mode, upscaler, refresh rate) go with it
        let device = StreamDevice.current
        // The screen's own size: beside a camera cutout, the panel without its band (Camera cutout, #166)
        let screen = device.screen(settings)
        var options = settings.videoRenderOptions(
            displayWidth: screen.width, displayHeight: screen.height, decodable: device.decodable,
            displaySupportsHDR: device.hdrDisplay, hostSupportsHDR: hosts.host(hostID)?.mayStreamHDR ?? true, largeScreen: device.largeScreen)
        options.reducedMotion = reducedMotion
        options.followsArrivalRate = isConsole
        // This console model's PlayStation settings (#180): a PS4 and a PS5 keep their own
        let consoleSettings = console?.store ?? PlayStationSettings(ps5: playStation?.console.target.isPS5 ?? true)
        if isConsole {
            options.frameGeneration = FrameGenerationSettings(value: consoleSettings.string(SettingKey.frameGeneration.rawValue))
        }
        // DELOS Pearl or DELOS Tide that Settings shows greyed out for this device's GPU does not run (GpuFitStore), unless the
        // benchmark's limits are ignored (GpuFitStore.kt:41 `GpuStream.of(config)`)
        let ignoreGpuFit = settings.bool(.ignoreGpuFit)
        GpuFitStore().apply(
            to: &options, display: GpuDisplay(width: screen.width, height: screen.height, refreshHz: Double(device.maxFramesPerSecond)),
            ignoreLimits: ignoreGpuFit)
        // Debug info's Stream test: this PC stream runs its phases, each with a renderer of its own (StreamTestRun)
        let test = StreamTest.shared.take(console: isConsole || inputOnly)
            ? StreamTestRun(settings: settings, refreshRate: device.maxFramesPerSecond) : nil
        func make(_ settings: StreamSettings, _ choice: RendererChoice, _ recorder: StreamTestRecorder?) -> any VideoRenderer {
            var options = options
            options.asyncDecode = settings.bool(.asyncDecode)
            return choice.makeRenderer(
                pacing: settings.framePacing, fps: settings.streamFPS(refreshRate: device.maxFramesPerSecond), options: options,
                test: recorder)
        }
        let first = make(settings, .current, test?.recorder)
        let switchable = test.map { _ in SwitchableVideoRenderer(first) }
        let made: any VideoRenderer = switchable ?? first
        // Picture in Picture (`checkbox_enable_pip`) where the device has it: the renderer with the layer it shows
        let pictureInPicture = settings.bool(.enablePip) && DeviceHardware.pictureInPicture
        let renderer: any VideoRenderer = pictureInPicture ? PictureInPictureVideo(wrapping: made, options: options) : made
        let playtime = profileID.map { profile in
            let store = PlaytimeStore()
            return PlaytimeTracker(sink: { [hostID, appID] in store.add($0, profile: profile, hostID: hostID, appID: appID) })
        } ?? console?.played.map { PlaytimeTracker(sink: $0) }
        // The stream fills this display's panel (beside a camera cutout, the panel without its band): the Upscaler page names
        // the sizes the upscaler uses on it
        let sizePlan = UpscalerSizePlan(
            stream: StreamResolution(width: options.streamWidth, height: options.streamHeight),
            displayWidth: screen.width, displayHeight: screen.height, scaleMode: options.scaleMode)
        let controller = StreamController(
            inputOnly: inputOnly, brightness: Self.deviceBrightness, statisticsOverlay: settings.statisticsOverlay, statisticsSize: settings.int(.statsSize),
            playtime: playtime,
            menuButtons: MenuShortcuts.additional(settings.streamMenuButtons), menuSwipe: settings.streamMenuSwipe,
            geranos: makeGeranos(), upscaler: RendererUpscaler(renderer: renderer, sizePlan: sizePlan),
            frameGeneration: StreamFrameGeneration(renderer: renderer), stops: .shared
        ) { [hosts, hostID, appID, settings, toasts, playStation, console, bridge, test, consoleActions] in
            if let console {
                let made = console.make(renderer)
                consoleActions.current = made
                return made.steps
            }
            if let ps = playStation {
                let steps = PlayStationLiveStream(
                    host: ps.host, console: ps.console, name: ps.name, consoleID: ps.consoleID, names: ps.names, request: ps.request,
                    plan: ps.plan, handover: ps.internetHandover,
                    audioBufferFrames: ps.audioBuffer, microphone: ps.microphone, swapChannels: ps.swapChannels,
                    touchscreenTouchpad: ps.touchscreenTouchpad, soundOnDevice: ps.soundOnDevice,
                    preventPacketLoss: ps.settings.bool(.preventPacketLoss), renderer: renderer)
                steps.setGyroAim(mode: ps.gyroAim.mode, horizontal: ps.gyroAim.horizontal, vertical: ps.gyroAim.vertical)
                bridge.stream = steps
                bridge.settings = PlayStationSettings(ps5: ps.console.target.isPS5)
                return steps
            }
            #if DEBUG
            if DemoHarness.on {
                return DemoStreamSteps(appID: appID, renderer: renderer, width: options.streamWidth, height: options.streamHeight, inputOnly: inputOnly)
            }
            #endif
            return LiveStream(
                hosts: hosts, hostID: hostID, appID: appID, settings: test?.settings ?? settings, renderer: renderer, inputOnly: inputOnly,
                test: test?.recorder
            ) { text, kind in
                toasts?.show(text, durationMs: ToastTiming.streamShortMs, kind: kind)
            }
        }
        #if DELOS_XBOX_CLOUD
        controller.makeCloudHours = console?.hours
        #endif
        if let test, let switchable {
            controller.test = test
            controller.prepareAttempt = {
                test.prepareRenderer { switchable.replace(with: make($0, $1, $2)) }
            }
            test.facts = {
                "display=\(switchable.displayText ?? "-") tvhdr=\(device.hdrDisplay ? "on" : "off") renderer=\"\(switchable.name)\" "
                    + "upscaler=\(switchable.upscalerSettings.enabled ? "on" : "off") "
                    + "tide=\(switchable.frameGenerationSettings.enabled ? "on" : "off")"
            }
        }
        // The stream menu does not turn on what this device's GPU does not fit (StreamMenu.android.kt:552-557)
        controller.gpuBase = (
            GpuStream(width: options.streamWidth, height: options.streamHeight, fps: Double(options.frameRate), hdr: options.hdr,
                      pearl: false, supersamplingLevel: 1, frameGenerationMultiplier: 1, ignoreLimits: ignoreGpuFit),
            GpuDisplay(width: screen.width, height: screen.height, refreshHz: Double(device.maxFramesPerSecond)))
        if let console {
            controller.menuVariant = console.side.menuVariant
            controller.playStationActions = consoleActions
            #if os(iOS)
            controller.backgroundGrace = SystemBackgroundGrace(name: "Short absence")
            controller.shortAbsence = StreamController.shortAbsenceKeep
            #endif
            explained = { [consoleActions] in consoleActions.current?.explained() }
        } else if playStation != nil {
            controller.menuVariant = .playStation
            controller.playStationActions = bridge
            #if canImport(UIKit)
            controller.backgroundGrace = SystemBackgroundGrace(name: "PlayStation session park")
            #endif
        } else {
            #if os(iOS)
            controller.backgroundGrace = SystemBackgroundGrace(name: "Short absence")
            controller.shortAbsence = StreamController.shortAbsenceKeep
            #endif
        }
        #if os(macOS)
        controller.videoInSight = { NSApplication.shared.occlusionState.contains(.visible) }
        #endif
        controller.presentedFrames = { await renderer.cumulativeCounters()?.shown ?? 0 }
        // The Release log's video readings every 10 s (DELOS-apple#103), without closing the overlay's windows
        if !inputOnly { StreamVideoLog.standard.start { await renderer.cumulativeCounters() } }
        controller.playCue = { [layers] cue in layers?.feedback?.play(cue) }
        controller.rumbleConfiguration = settings.rumble
        controller.videoScaleMode = options.scaleMode
        controller.scaleModeApplied = { renderer.setScaleMode($0) }
        // iPhone Duo has the cutout beside the picture in one pose only, which the stream may reach later
        controller.besideCutout = CameraCutout.isBeside(settings) && (device.cutoutFree != nil || DuoDevice.shared.window != nil)
        controller.ambient = options.ambient
        controller.ambientChosen = { renderer.setAmbient($0) }
        controller.pictureInPictureEnabled = pictureInPicture
        controller.controllerOptions = ControllerOptions(settings: settings)
        controller.keyboardOptions = FullKeyboardOptions(settings)
        controller.fullKeyboard.opacityPercent = settings.int(.keyboardOpacity)
        #if os(iOS)
        let keyboardHaptics = KeyboardHaptics()
        controller.keyboardHaptic = { keyboardHaptics.play($0) }
        #elseif os(tvOS)
        // The Siri Remote is the controller of Apple TV: the keyboard opens with its focus and hints
        controller.fullKeyboard.hasController = { true }
        #endif
        controller.touchOptions = TouchOptions(settings: settings)
        controller.zoomStore = ZoomPanStore()
        // The Mouse page's touch mode is kept like the other menu settings (`setStreamMouseMode`, MenuSaveRule)
        if let keepSettings {
            controller.touchModeChosen = { keepSettings([SettingKey.touchMode.rawValue: .text(String($0.rawValue))]) }
        }
        // A four-finger tap toggles the Delos full keyboard (`checkbox_multi_touch_gestures`)
        controller.fullKeyboardToggle = { [weak controller] in controller?.toggleFullKeyboard() }
        controller.zoomNotice = { [toasts] on in
            // DelosToast.SHORT of a stream
            toasts?.show(L(on ? "pan_zoom_mode_enabled" : "pan_zoom_mode_disabled"), icon: Symbols.info, durationMs: ToastTiming.streamShortMs)
        }
        controller.leavingHold = .seconds(ExitLook.handoff(reduced: reducedMotion))
        controller.leavingFade = .seconds(ExitLook.fade(reduced: reducedMotion))
        controller.warningsDisabled = settings.bool(.disableWarnings)
        // The Bitrate page's recommendation: the last link test of this PC on this kind of network (StreamMenu.kt:420-436)
        controller.bitrateRecommendation = { [hostID, settings] in
            let device = StreamDevice.current
            guard let guidance = LinkGuidance.forStream(
                hostID: hostID, settings: settings, resolution: settings.resolution(displayWidth: device.screen(settings).width, displayHeight: device.screen(settings).height, large: device.largeScreen))
            else { return nil }
            return BitrateRecommendation(line: guidance.line, kbps: guidance.recommendation.kbps, help: guidance.streamHelp())
        }
        controller.menuExitDuration = StreamDockLayout.closeTotal(count: controller.tiles.count) / 1000
        // What the menu changes is kept where its value comes from: the app's own value, else the profile (MenuSaveRule,
        // StreamMenu.kt:356-378); the upscaler, frame generation and gyro smoothing once they settle (MenuAutoSave)
        if let keepSettings {
            controller.saveMenuSettings = { values in
                keepSettings(Dictionary(uniqueKeysWithValues: values.map { ($0.key.rawValue, $0.value) }))
            }
            controller.statisticsChosen = { keepSettings(MenuSaveRule.values($0)) }
            // The Rumble feel page's whole preset (`RumblePreferences.applyPreset` on `MenuSaveRule.target`)
            controller.rumblePresetChosen = { keepSettings([GameSettingsOverride.Key.rumbleFeel.rawValue: .text($0.rawValue)]) }
            controller.rumbleIntensityChosen = { keepSettings([SettingKey.controllerRumbleIntensity.rawValue: .int($0)]) }
            controller.rumbleStrengthChosen = { keepSettings([GameSettingsOverride.Key.rumbleStrength.rawValue: .int($0)]) }
        }
        if isConsole {
            controller.playStationSettings = consoleSettings
            controller.statisticsChosen = { consoleSettings.keepStatisticsOverlay($0) }
            controller.rumblePresetChosen = { consoleSettings.set("list_rumble_feel", $0.rawValue) }
            controller.rumbleIntensityChosen = { consoleSettings.set("controller_rumble_intensity", $0) }
            controller.rumbleStrengthChosen = { consoleSettings.set("seekbar_vibrate_fallback_strength", $0) }
            controller.videoScaleModeChosen = { [weak controller] mode in
                renderer.setScaleMode(controller?.shownScaleMode ?? mode)
                consoleSettings.set(SettingKey.videoScaleMode.rawValue, mode.rawValue)
            }
        }
        controller.menuOpened = { [navigator] in navigator.cancelRepeats?() }
        controller.inputNotice = { [toasts] event in
            switch event {
            // DelosToast.SHORT and LONG of a stream (`ToastTiming.STREAM_SHORT_MS`, `STREAM_LONG_MS`)
            case .mouseEmulation(let on):
                toasts?.show(on ? L("stream_mouse_emulation_on") : L("stream_mouse_emulation_off"), icon: Symbols.info, durationMs: ToastTiming.streamShortMs)
            case .kishiHapticsDead:
                toasts?.show(L("razer_haptics_dead_toast"), durationMs: ToastTiming.streamLongMs, kind: .warning)
            case .keyCombo:
                break
            }
        }
        controller.toast = { [toasts] text, kind, duration in toasts?.show(text, durationMs: duration, kind: kind) }
        controller.screenshotOverStream = { [weak controller, toasts, layers] in
            controller?.screenshot.capture(feedback: layers?.feedback, overStream: true, onSaved: {
                toasts?.show(L("stream_screenshot_saved"), kind: .success)
            }, failure: { toasts?.show(L("stream_screenshot_failed"), icon: Symbols.error, kind: .error) })
        }
        #if DEBUG
        DemoHarness.share = { [weak controller] in controller?.takeStreamScreenshot() }
        #endif
        let keys = StreamSpecialKeys.options(
            clearDefaults: settings.bool(.enableClearDefaultSpecialButton), custom: profileID.flatMap { CustomSpecialKeys().load(profile: $0) })
        controller.specialKeys = keys.options
        controller.specialKeysFailed = keys.failed
        // Fully External Display Mode: the window goes to a monitor or TV before the video surface is laid out
        ExternalDisplays.shared.streamBegan(controller, fullExternal: settings.bool(.externalDisplayFullscreen))
        self.renderer = renderer
        controller.screenshot.renderer = renderer
        self.controller = controller
        navigator.takeInput(controller) { [navigator] command in
            // A row's popup takes the commands first; B closes it before the page goes back (StreamMenuRoot.kt:250-253)
            if controller.menuOpen, let picker = controller.picker {
                picker.capture(command, navigator: navigator, feedback: layers?.feedback, close: { controller.closePicker() })
                return true
            }
            // A first-use hint: B closes it first and does nothing else, not the menu's Back, never the game's B (`StreamHints.onKey`,
            // StreamMenuRoot.kt:539)
            if controller.menuOpen, !controller.menu.isOpen, let step = controller.firstUse.tourStep {
                let key = StreamMenuTour.key(command, step: step)
                switch key {
                case .next, .back, .end:
                    if navigator.commandRepeat == 0 {
                        controller.firstUse.tourMove(key, focus: navigator.focus)
                        layers?.feedback?.play(key == .end ? .back : .move)
                    }
                    return true
                case .try, .act, .pass: break
                }
            }
            if navigator.commandRepeat == 0, controller.phase == .streaming {
                if !controller.menuOpen, controller.firstUse.close(on: command, fromRemote: navigator.commandFromRemote) { return true }
            }
            return Self.capture(command, controller: controller, focus: navigator.focus, fromRemote: navigator.commandFromRemote, feedback: layers?.feedback,
                repeatCount: navigator.commandRepeat)
        }
        awake = IdleTimer.hold()
        // Quitting the app (the Mac: Command-Q, closing the window) leaves the stream first
        shutdownID = StreamShutdown.shared.register { await controller.leave(quit: false) }
    }

    private func end() {
        // Invalidate a pending Try again immediately, before asynchronous stream cleanup.
        controller?.dismiss()
        if let controller { navigator.releaseInput(controller) }
        controller?.restoreBrightness()
        if let controller { ExternalDisplays.shared.streamEnded(controller) }
        if let awake { IdleTimer.release(awake) }
        awake = nil
        StreamVideoLog.standard.stop()
        if let shutdownID { StreamShutdown.shared.unregister(shutdownID) }
        shutdownID = nil
        if let benchmarkHold { GpuFitRunner.shared.gate.streamEnded(benchmarkHold) }
        benchmarkHold = nil
        // The frame budget of each combination measured long enough becomes the device's result, which the Settings note reads
        // (Android `MediaCodecDecoderRenderer.recordFrameBudget`); nothing was shown during the stream
        if let renderer { FrameBudgetStore().record(renderer.frameBudget.verdicts) }
        // Leaving the screen any other way than through the menu disconnects (the app keeps running on the PC)
        if let controller { Task { await controller.leave(quit: false) } }
    }

    /// Who gets a controller or keyboard command: the PC while the stream runs (``GameInput`` sends it), the stream
    /// menu or the result overlay while they are shown (through the screen's focus); B closes the menu, leaves the
    /// result overlay (Back to library) and stops a stream that is still connecting.
    ///
    /// The Siri Remote (Apple TV, [fromRemote]) has no Home button for the stream (its TV button is the system's). Its Back
    /// button is the device's Back: a press opens the stream menu when no game controller is connected (a controller's Menu
    /// button is Start for the PC, and the system also reports it as Menu). SwiftUI reports that button only as the exit
    /// command, without how long it was held, so its hold cannot be Guide. Play/Pause opens the menu too; either closes it.
    static func capture(
        _ command: MenuCommand, controller: StreamController, focus: FocusModel, fromRemote: Bool = false,
        feedback: Feedback? = nil, repeatCount: Int = 0, at now: Date = .now,
        hasGamepad: @autoclosure () -> Bool = ConnectedControllers.hasGamepad
    ) -> Bool {
        switch controller.phase {
        case .streaming:
            // The launch scene still opens over the picture: B and Escape cancel it, nothing else reaches the game or the menu
            if controller.loaderCancellable {
                if command == .back {
                    feedback?.play(.back)
                    Task { await controller.cancelLoader() }
                }
                return true
            }
            // The Siri Remote's Back closes the full keyboard; a gamepad uses Start.
            if fromRemote, command == .back, !controller.menuOpen, controller.fullKeyboard.open, !hasGamepad() {
                feedback?.play(.back)
                controller.closeFullKeyboard()
                return true
            }
            let remoteMenu = fromRemote && (command == .options || (command == .back && !hasGamepad()))
            guard controller.menuOpen else {
                if remoteMenu { controller.openMenu() }
                return true
            }
            if command == .back {
                // One level up: a page goes back to its row or tile, the dock resumes
                controller.menuBack()
                return true
            }
            if remoteMenu {
                feedback?.play(.back)
                controller.closeMenu()
                return true
            }
            // A page of the popover has the commands: its own focus, and a slider takes left and right
            if controller.menu.isOpen {
                capturePopover(command, controller: controller, feedback: feedback, repeatCount: repeatCount, at: now)
                return true
            }
            // A direction or A still held from the game is not a choice: nothing reaches the menu's focus until the
            // menu has been open a moment, and a repeat of a held direction never does
            return !controller.menuIsArmed(at: now) || repeatCount > 0
        case .failed:
            if command == .back {
                feedback?.play(.back)
                controller.dismiss()
                return true
            }
            return false
        case .connecting:
            if command == .back {
                feedback?.play(.back)
                Task { await controller.cancelLoader() }
            }
            return true
        case .leaving, .ended:
            return true
        }
    }

    /// A command while a page of the stream menu is open: A, the directions and left / right on a slider go to the popover's
    /// focus (the dock keeps its own; the focus cannot leave the popover). A repeat of a held direction moves the focus
    /// within the page and steps a slider faster; the page's rows do not wrap.
    private static func capturePopover(
        _ command: MenuCommand, controller: StreamController, feedback: Feedback?, repeatCount: Int, at now: Date
    ) {
        let menu = controller.menu
        switch command {
        case .accept:
            guard repeatCount == 0, !menu.swallowsAccept(at: now) else { return }
            if let feedback { feedback.activate(menu.focus.acceptCue) { menu.focus.handle(.accept) } } else { menu.focus.handle(.accept) }
        case .up, .down:
            if menu.focus.handle(command) { feedback?.play(.move) }
        case .left, .right:
            if !controller.adjustFocusedRow(command == .right ? 1 : -1, repeatCount: repeatCount), menu.focus.handle(command) {
                feedback?.play(.move)
            }
        case .options:
            // The focused choice or slider row's popup, as a second tap opens it
            switch controller.openFocusedPicker() {
            case true?: feedback?.play(.menuOpen)
            case false?: feedback?.play(.error)
            case nil: break
            }
        default:
            break
        }
    }

    /// The screen's brightness, where the device has it to change.
    private static var deviceBrightness: (any ScreenBrightness)? {
        #if os(iOS)
        DeviceBrightness()
        #else
        nil
        #endif
    }
}

extension StreamScreen {
    /// DELOS Geranos on iPhone and iPad: up when the settings turn it on, or from the stream menu's Touch tile.
    private func makeGeranos() -> GeranosControls? {
        #if os(iOS)
        let haptics = GeranosHaptics()
        return GeranosControls(values: settings, playStation: playStation != nil, console: console != nil, gamepads: ControllerGlyphs.shared.gamepads,
                               output: GeranosOutput(tick: { haptics.tick() }))
        #else
        nil
        #endif
    }
}

/// What the stream screen shows in each phase: the launch scene while it connects and opens (`StreamLoader` and
/// `LaunchOverlay` of DELOS for Android), the video with the menu and the statistics, the exit scene while it is left
/// from the menu (`StreamExit`) and the result overlay when it failed.
struct StreamContent: View {
    let controller: StreamController
    let renderer: any VideoRenderer
    let focus: FocusModel
    let hostID: String
    let appID: Int
    let settings: StreamSettings
    var sentFPS: Double = 0
    @Environment(\.delosColors) private var colors
    @Environment(\.stage) private var stage
    @Environment(\.duo) private var window
    @Environment(\.reducedMotion) private var reducedMotion
    @Environment(\.displayScale) private var displayScale
    @Environment(HomeArt.self) private var art: HomeArt?
    @Environment(Layers.self) private var layers: Layers?
    @Environment(HostStore.self) private var hosts: HostStore?
    @Environment(Navigator.self) private var navigator: Navigator?
    @Environment(Toasts.self) private var toasts: Toasts?
    /// The dock shows while the menu is open and for its exit after it closed.
    @State private var dockShown = false
    @State private var guidePending = false
    @State private var unmount: Task<Void, Never>?
    /// The statistics overlay's motions, its form and Compact's row (#162); it appears once the stream has arrived
    /// (the launch scene handed over to the picture).
    @State private var statsMotion = StatsMotion(shown: false)
    @State private var statsCompact = false
    @State private var statsTicker = StatsTicker()
    @State private var statsArrived = false
    /// This stream's first-use hints were offered.
    @State private var hintsOffered = false
    /// The launch scene's clock and choreography; a new one for each attempt.
    @State private var director: LaunchDirector?
    @State private var display: DisplayInfo?
    @State private var logo: CGImage?
    /// When the exit scene began, and what it says.
    @State private var leavingSince: Date?
    @State private var exitPortal: Portal?
    /// The screen's entrance (the shared screen transition, up to 0.56 s) has finished, so the launch scene covers the
    /// screen and the start screen's background can stop drawing.
    @State private var entered = false

    /// How the stream divides iPhone Duo's window now; nil on every other device.
    private var duo: StreamDuo? {
        guard let window else { return nil }
        let size = controller.negotiatedVideo.map { CGSize(width: $0.width, height: $0.height) } ?? display.map { info in
            let size = settings.resolution(displayWidth: info.pixelWidth, displayHeight: info.pixelHeight, large: info.largeScreen)
            return CGSize(width: size.width, height: size.height)
        } ?? CGSize(width: 16, height: 9)
        return StreamDuo(window, aspect: size.height > 0 ? size.width / size.height : 0, touch: touchShown,
                         topAligned: settings.bool(.enableViewTopCenter), beside: controller.besideCutout, camera: DuoDevice.shared.window?.cameraBottom ?? 0)
    }

    private var clamshell: Bool { window?.pose == .clamshell }
    private var touchShown: Bool { controller.touchControlsOn }

    /// The clamshell without touch controls: the statistics and the menu's tiles stay on its lower half.
    private var menuStays: Bool { clamshell && !touchShown && controller.phase == .streaming && statsArrived }

    var body: some View {
        let duo = duo
        content(duo)
            .erased()
            .environment(\.streamDuo, duo)
            .environment(\.stage, duo.map { $0.stage(in: $0.duo.window) } ?? stage)
            // Before the first picture and at every fold: what the fingers hold comes up, then the window is divided anew
            .onChange(of: window?.pose) { old, now in
                if old != nil, now != nil { controller.releaseTouches() }
            }
            .onChange(of: duo, initial: true) { _, now in controller.divide(now) }
            .onAppear { DuoDevice.shared.stream = true }
            .onDisappear { DuoDevice.shared.stream = false }
            // Full is rolled up only where the menu lies over the picture
            .onChange(of: clamshell) { _, now in
                if controller.menuOpen { statsMotion.roll(now, reduced: reducedMotion) }
            }
            // A pose that is there at once: no view of the stream takes a way of its own
            .transaction { if duo != nil, DuoMotion.cuts { $0.animation = nil } }
            .onChange(of: menuStays) { _, now in
                controller.firstUse.menuStands(now)
                // The clamshell opens or a controller leaves: the menu that stood there is the one that goes, as a closed one does
                if now {
                    unmount?.cancel()
                    dockShown = true
                } else if !controller.menuOpen {
                    if DuoMotion.cuts { dockShown = false } else { unmountDock() }
                }
            }
    }

    private func content(_ duo: StreamDuo?) -> some View {
        ZStack {
            // Black under the video and the exit; the loader and the result overlay lie on DELOS's background. In the exit
            // scene the picture blurs, zooms in a little and gives way to the background.
            StreamExitMotion(since: exitScene ? leavingSince : nil, reducedMotion: reducedMotion) { cover in
                ZStack {
                    Color.black.ignoresSafeArea().opacity(pictureOpacity(cover))
                        .preference(key: VideoCoversBackdrop.self, value: showsBlack)
                    VideoSurface(
                        renderer: renderer,
                        onDisplay: { whole in
                            let info = controller.besideCutout && duo == nil ? whole.beside(StreamDevice.current.cutoutFree) : whole
                            display = info
                            let size = settings.resolution(displayWidth: info.pixelWidth, displayHeight: info.pixelHeight, large: info.largeScreen)
                            controller.touchPicture = TouchPicture(
                                width: size.width, height: size.height, fit: PictureFit(controller.shownScaleMode),
                                topAligned: settings.bool(.enableViewTopCenter))
                            controller.start(display: info)
                        },
                        onTouches: { phase, samples, area, time in
                            controller.touches(phase, samples, area: area, time: time)
                        },
                        onPenHover: { point, distance, azimuth, altitude, area, time in
                            controller.penHover(at: point, distance: distance, azimuth: azimuth, altitude: altitude, area: area, time: time)
                        },
                        onPointer: { point, area in controller.pointerMoved(to: point, area: area) },
                        onScroll: { dx, dy, precise in controller.scrollWheel(dx: dx, dy: dy, precise: precise) },
                        onLayout: { controller.surfaceLaidOut($0) },
                        zoom: controller.videoZoom,
                        ignoresPointer: { controller.hasMouse },
                        capturesPointer: capturesPointer,
                        keyboard: controller.systemKeyboardShown && !controller.menuOpen,
                        onText: { controller.typed($0) },
                        onBackspace: { controller.typedBackspace() },
                        onKeyboardHidden: { controller.keyboardDismissed() },
                        pictureInPicture: controller.pictureInPictureMayStart,
                        onPictureInPicture: { controller.pictureInPicture($0) },
                        clips: duo != nil,
                        switchesDisplay: !controller.inputOnly,
                        // Ambient mode draws around the picture: it needs the whole view
                        picture: controller.ambient.enabled ? nil : duo.flatMap { duo in duo.picture?.offsetBy(dx: -duo.surface.minX, dy: -duo.surface.minY) }
                    )
                    // Beside a camera cutout the picture keeps out of its band at the sides (#166); the black lies under it
                    .streamRoom(besideCutout: controller.besideCutout, divided: duo != nil)
                    .modifier(StreamSurfacePlace(duo: duo, grows: !controller.ambient.enabled))
                    .erased()
                    .opacity(pictureOpacity(cover))
                    // The stream behind the menu is blurred (it follows the gradient behind the tiles)
                    // Sharp while the Upscaler or Visuals page is open, so its changes can be judged (StreamMenuRoot.kt:167-170,298-300)
                    // and in iPhone Duo's clamshell, where the menu is on the other half
                    .softBlur(radius: blursPicture(duo) ? stage.px(StreamDockLayout.videoBlur) : 0)
                    .onChange(of: blursPicture(duo) && !LightLook.on) { _, blurred in renderer.setBlurred(blurred) }
                    .animation(.timingCurve(0.25, 0.1, 0.25, 1, duration: StreamDockLayout.gradientIn / 1000), value: controller.menu.page.showsVideoSharp)
                    .animation(
                        .timingCurve(0.25, 0.1, 0.25, 1, duration: (controller.menuOpen ? StreamDockLayout.gradientIn : StreamDockLayout.gradientOut) / 1000),
                        value: controller.menuOpen)
                }
            }
            .erased()
            // In place of the picture that never comes, under everything else that is drawn on it, the on-screen controls first of all
            if controller.inputOnly { inputOnlyMessage(duo).erased() }
            #if os(iOS)
            // The clamshell's lower half: a calm dark ground from the fold down
            if let duo, duo.clamshell, controller.phase == .streaming {
                StreamDuoGround()
                    .streamPart(CGRect(x: 0, y: duo.surface.maxY, width: duo.duo.window.width, height: duo.duo.window.height - duo.surface.maxY), of: duo)
                    .overVideoColors()
                    .transition(.opacity)
            }
            if let duo, let touches = duo.touches, touchShown, controller.phase == .streaming {
                StreamControlsSurface(controller: controller)
                    .streamPart(touches, of: duo)
                    .allowsHitTesting(!(duo.clamshell && controller.fullKeyboard.open))
            }
            // The on-screen controls over the picture, under the launch scene and the menu; blurred with the picture behind
            // the menu. Their touches come from the video surface (``StreamController/touch(_:_:at:area:time:)``)
            if let geranos = controller.geranos, controller.phase == .streaming {
                GeranosCanvas(controls: geranos, besideCutout: controller.besideCutout && duo == nil,
                              apart: duo?.canvas != nil, fold: duo?.foldX)
                    .streamPart(duo?.canvas, of: duo)
                    .blur(radius: blursPicture(duo) ? stage.px(StreamDockLayout.videoBlur) : 0)
                    // In the clamshell the menu and the keyboard take their place, and leave it before they come back
                    .animation(.easeOut(duration: Motion.fade / 1000).delay(geranosAway ? 0 : 0.14)) { $0.opacity(geranosAway ? 0 : 1) }
                    .onDisappear { geranos.stop() }
            }
            #endif
            // The Delos full keyboard over the picture and the on-screen controls, under the launch scene and the menu
            if controller.fullKeyboard.present, controller.phase == .streaming {
                FullKeyboardLayer(state: controller.fullKeyboard, fold: duo?.duo.fold.flatMap { fold in
                    duo?.clamshell == true ? nil : (fold.minX / stage.scale)...(fold.maxX / stage.scale)
                })
                    .overVideoColors()
                    .ignoresSafeArea()
                    .streamPart(duo?.bottom, of: duo)
                    .softBlur(radius: controller.menuOpen ? stage.px(StreamDockLayout.videoBlur) : 0)
                    // In the clamshell the menu's tiles stand on the same half
                    .animation(.easeOut(duration: Motion.fade / 1000)) { $0.opacity(duo?.clamshell == true && controller.menuOpen ? 0 : 1) }
            }
            if let director, director.isActive, launching {
                LaunchLoader(director: director, card: card, onCancel: {
                    layers?.feedback?.play(.back)
                    Task { await controller.cancelLoader() }
                })
            }
            switch controller.phase {
            case .connecting:
                EmptyView()
            case .streaming:
                ZStack {
                    if let duo, duo.clamshell, controller.menuOpen {
                        // The picture beside the menu: a tap there is a tap beside the tiles
                        Color.clear.contentShape(Rectangle())
                            .onTapGesture { controller.tapOutside() }
                            .streamPart(duo.duo.column, of: duo)
                            .accessibilityHidden(true)
                    }
                    StreamMenuKeeper(shown: dockShown || menuStays, settled: statsArrived, menu: StreamMenu(
                        focus: focus, controller: controller, open: controller.menuOpen || menuStays, statsBox: statsMenuBox, duo: duo,
                        strip: clamshell && controller.statisticsOverlay.isShown ? strip : nil, stays: menuStays))
                        .environment(\.glassOverMedia, true)
                        .streamPart(duo?.menu, of: duo)
                        // The keyboard stands on the same half
                        .animation(.easeOut(duration: Motion.fade / 1000)) {
                            $0.opacity(menuStays && controller.fullKeyboard.open && !controller.menuOpen ? 0 : 1)
                        }
                    // In the menu's own layer, over its blurred backdrop: what stays over the open menu (Full in the top-left
                    // corner rolled up to its header, Compact at the top where it touches no part of the menu) is sharp there
                    // and never hands over between windows (Android `StreamStatsPanel.menuOpening`)
                    ZStack {
                        if let statistics = controller.statistics, strip != nil || duo?.clamshell != true && !stripOnPicture {
                            statisticsLayer(statistics, duo)
                        }
                    }
                    .erased()
                    #if os(iOS)
                    if let duo { menuButton(duo) }
                    #endif
                    // There only while it runs, over the video view, whose middle the picture is
                    if controller.screenshot.overStream, controller.screenshot.started != nil {
                        ZStack {
                            ScreenshotEffect(controller: controller)
                            ScreenshotEffect(controller: controller, burst: true)
                        }
                        .streamRoom(besideCutout: controller.besideCutout, divided: duo != nil)
                        .streamPart(duo?.surface, of: duo)
                    }
                    if let notice = controller.connectionNotice {
                        StreamConnectionNotice(text: notice).streamPart(duo?.picture ?? duo?.single, of: duo)
                    }
                }
                .erased()
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .overlay {
                    StreamHintLayers(hints: controller.firstUse, menuOpen: controller.menuOpen && dockShown, duo: duo, stays: menuStays)
                }
                .overVideoColors()
            case .leaving, .ended:
                if exitScene, let exitPortal, let leavingSince {
                    StreamExitScene(
                        portal: exitPortal, since: leavingSince, over: controller.leavingOver, reducedMotion: reducedMotion, focus: focus)
                }
            case .failed(let text):
                StreamResultLayer(
                    page: ResultPage(title: text.title, sentence: text.sentence, details: text.details, retry: L("stream_result_try_again"),
                                     back: L(controller.menuVariant.backKey),
                                     backIcon: controller.menuVariant.backKey == "ps_back_to_start" ? Symbols.chevronLeft : Symbols.library), focus: focus,
                    onRetry: {
                        StreamRetry.run(controller: controller, hosts: hosts, navigator: navigator, toasts: toasts, feedback: layers?.feedback,
                                        hostID: hostID, appID: appID)
                    },
                    onBack: { controller.dismiss() })
                    .environment(\.delosColors, colors.onScrim)
            }
            #if os(tvOS)
            // Menu and Play/Pause reach the app only through a focused view: while nothing else is focusable (the
            // loader, the running stream) this one holds the focus, so Menu does not leave the app for Apple TV's Home
            if holdsFocus {
                FocusItem(id: Self.sinkID, model: focus, action: {}) { _ in Color.clear.frame(width: 2, height: 2) }
                    .onAppear { focus.focus(Self.sinkID) }
                    .accessibilityHidden(true)
            }
            #endif
        }
        .erased()
        .onAppear {
            if director == nil { director = makeDirector() }
        }
        .task {
            try? await Task.sleep(for: .milliseconds(600))
            entered = true
        }
        .task { await loadLogo() }
        .task(id: controller.phase == .streaming) { await watchStart() }
        // DELOS Geranos leaves for a gamepad and comes back after the last one
        .onChange(of: ControllerGlyphs.shared.gamepads, initial: true) { _, count in controller.geranos?.setGamepads(count) }
        .onChange(of: reducedMotion, initial: true) { _, still in controller.geranos?.still = still }
        // DELOS Geranos makes room for the compact statistics before anything is drawn there, and goes back once they have gone
        .onChange(of: compactRoom, initial: true) { _, room in
            controller.geranos?.makeRoom(room.want, least: room.least, glide: !reducedMotion)
        }
        .onChange(of: controller.line) { _, line in
            if !line.isEmpty { director?.stage(line) }
        }
        .onChange(of: controller.menuOpen) { _, open in
            // Opening the menu completes the stream hint and hides Guide without completing it.
            guidePending = !open
            if open { controller.firstUse.menuOpened() } else { controller.firstUse.menuClosed() }
            // Full rolls up to its header while the menu is open (Android `StreamStatsPanel.roll`)
            // Back from the menu Full first leaves its own place, where DELOS Geranos shows again: it unrolls in the next one
            statsMotion.roll(!open || clamshell, reduced: reducedMotion, delay: !open && duo == nil && controller.touchControlsOn ? Motion.infoOut + 100 : 0)
            if open {
                unmount?.cancel()
                dockShown = true
            } else if !menuStays {
                unmountDock()
            }
        }
        // The launch scene is over: the stream is the player's (input, touches and the menu come alive)
        .onChange(of: director?.isActive) { _, active in
            if active == false {
                controller.loaderEnded()
                statsArrived = true
            }
        }
        // The first picture shows: a second later the stream's first-use hints that are due (StreamHints.streamStarted)
        .task(id: [statsArrived, menuStays]) {
            guard statsArrived else { return hintsOffered = false }
            // The clamshell's menu stands there already: nothing to say about how it opens until another pose
            guard !hintsOffered, !menuStays else { return }
            try? await Task.sleep(for: .seconds(1))
            guard !Task.isCancelled else { return }
            hintsOffered = true
            // An input-only stream says how the menu opens in its message
            guard controller.phase == .streaming, !controller.menuOpen, !controller.inputOnly else { return }
            controller.firstUse.streamStarted(input: currentTutorialInput(), device: tutorialDevice(menuSwipe: controller.menuSwipe),
                                              side: controller.menuVariant.side)
        }
        .task(id: guidePending) {
            guard guidePending, !controller.menuOpen, controller.phase == .streaming else { return }
            try? await Task.sleep(for: .milliseconds(700))
            guard !Task.isCancelled, !controller.menuOpen, controller.phase == .streaming else { return }
            controller.firstUse.showGuide(input: guideInput(), device: tutorialDevice(menuSwipe: controller.menuSwipe),
                                          side: controller.menuVariant.side)
        }
        // The overlay appears and goes with its animation while it is on, the stream has arrived and, with the menu open,
        // where it stays over the menu (Android `StreamStatsPanel.wanted`)
        .onChange(of: StatsView(wanted: statsWanted, clamshell: clamshell), initial: true) { old, now in
            // Into the clamshell with the menu open they come once it has made room
            statsMotion.present(now.wanted, reduced: reducedMotion, fades: old.clamshell || now.clamshell, delay: now.clamshell && !old.clamshell ? 300 : 0)
        }
        // Full and Compact; Compact's row starts from its beginning and makes its entrance (Android `StreamStatsPanel.setCompact`)
        .onChange(of: controller.statisticsOverlay, initial: true) { _, overlay in
            guard overlay.isShown else { return }
            // On the clamshell's lower half Full and Compact are one strip that grows or gives way
            guard !clamshell else { return statsCompact = overlay == .compact }
            let became = overlay == .compact && !statsCompact
            statsCompact = overlay == .compact
            guard became else { return }
            statsTicker = StatsTicker()
            if statsMotion.shown { statsMotion.present(true, reduced: reducedMotion, replay: true) }
        }
        .onChange(of: controller.phase) { old, phase in
            dockShown = controller.menuOpen
            switch phase {
            case .connecting:
                // Another attempt (Try again, back from the background): a new launch
                if old != .connecting { director = makeDirector() }
                leavingSince = nil
                exitPortal = nil
                statsArrived = false
            case .streaming:
                director?.gameRuns()
                let scene = director
                controller.onTakeBack = { [weak scene] in scene?.takenBack() }
            case .leaving(let text):
                director?.stop()
                guard controller.leavingScene else { break }
                leavingSince = Date()
                exitPortal = Portal(
                    id: -1, icon: controller.leavingQuit ? Symbols.powerSettingsNew : Symbols.home, label: text,
                    sub: controller.pcName, cancellable: false)
                layers?.feedback?.play(.open)
            case .failed, .ended:
                director?.stop()
            }
        }
    }

    /// The dock goes once its exit has played.
    private func unmountDock() {
        unmount?.cancel()
        unmount = Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(Int(StreamDockLayout.closeTotal(count: controller.tiles.count))))
            guard !Task.isCancelled else { return }
            dockShown = false
        }
    }

    /// The message of an input-only stream: from the loader's end on, away while the stream menu is open.
    @ViewBuilder private func inputOnlyMessage(_ duo: StreamDuo?) -> some View {
        if let duo, duo.messageStaysBesideMenu {
            // One view with and without touch controls, which may be switched in the menu beside it
            let halves = duo.messageHalves(touch: touchShown)
            inputOnlyMessage(halves == nil ? .whole : .title, duo, room: halves?.first ?? duo.message(touch: touchShown), stays: true)
            if let halves { inputOnlyMessage(.guide, duo, room: halves.second) }
        } else {
            inputOnlyMessage(.whole, duo, room: duo?.message(touch: touchShown))
        }
    }

    /// [stays]: also while the stream menu is open.
    private func inputOnlyMessage(_ part: InputOnlyMessage.Part, _ duo: StreamDuo?, room: CGRect?, stays: Bool = false) -> some View {
        let stage = duo.flatMap { duo in room.map { duo.stage(in: $0) } } ?? stage
        return InputOnlyMessage(
            shown: controller.phase == .streaming && statsArrived && (stays || !controller.menuOpen), part: part,
            controls: controlPlaces.map { box in
                let box = box.offsetBy(dx: -(room?.minX ?? 0), dy: -(room?.minY ?? 0))
                return HintBox(left: box.minX / stage.scale, top: box.minY / stage.scale, right: box.maxX / stage.scale, bottom: box.maxY / stage.scale)
            },
            // The clamshell's menu stands there already
            menuHint: menuStays ? nil : FirstUseHintTexts.stream(currentTutorialInput(), tutorialDevice(menuSwipe: controller.menuSwipe)),
            menuOpen: controller.menuOpen)
            .ignoresSafeArea()
            .streamPart(room, of: duo)
            .overVideoColors()
    }

    /// Where the touch controls that show stand, points of the window.
    private var controlPlaces: [CGRect] {
        guard let geranos = controller.geranos else { return [] }
        return geranos.shownPlaces.map { $0.offsetBy(dx: geranos.origin.x, dy: geranos.origin.y) }
    }

    #if os(iOS)
    /// iPhone Duo's button for the stream menu: at the top left of the clamshell's lower half (``menuButtonPlace(_:)``), where it closes the menu too,
    /// upright in the band above the picture.
    @ViewBuilder private func menuButton(_ duo: StreamDuo) -> some View {
        let upright = duo.duo.pose == .closed || duo.duo.pose == .tall
        // The menu's tour dims the whole half and the button with it; a value's popup may reach up to it
        let toured = duo.clamshell && controller.menuOpen && !controller.menu.isOpen && controller.firstUse.tourStep != nil
        if statsArrived, duo.clamshell ? controller.picker == nil : upright && !controller.menuOpen && (touchShown || !ControllerGlyphs.shared.hasGamepad) {
            let rect = duo.clamshell ? duo.bottom : duo.duo.window
            let place = duo.clamshell ? menuButtonPlace(duo.stage(in: duo.bottom)) : StreamDuoStrip.button.offsetBy(dx: 0, dy: 44 - StreamMenuButton.top)
            StreamMenuButton { if controller.menuOpen { controller.tapOutside() } else { controller.openMenu() } }
                .environment(\.glassOverMedia, true)
                .opacity(toured ? 1 - HintSize.dim : 1)
                .animation(.easeOut(duration: Motion.fade / 1000), value: toured)
                .padding(.leading, stage.px(place.minX))
                .padding(.top, stage.px(place.minY))
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                .animation(reducedMotion ? nil : DuoMotion.turn.animation, value: place)
                .streamPart(rect, of: duo)
                .transition(.opacity.animation(.easeOut(duration: Motion.fade / 1000)))
        }
    }

    #endif

    /// The statistics where they stand now.
    private func statisticsLayer(_ statistics: StreamStatistics, _ duo: StreamDuo?) -> some View {
        let strip = strip, place = statsPlace(statistics)
        return StreamStatsOverlay(statistics: statistics, compact: place.map { !$0.full } ?? statsCompact, position: settings.statsPosition, sentFPS: sentFPS,
                                  motion: statsMotion, ticker: statsTicker, strip: strip, place: place, wanted: duo == nil || statsWanted)
            .modifier(PlayStationStatsColors(on: controller.menuVariant == .playStation))
            // Drawn on its own stage zoomed by its size (Android `StreamStatsPanel.Hosted`, `StageMetrics.zoomed`)
            .modifier(StatsStage(scale: statsScale, compact: statsCompact, strip: strip))
            .streamPart(stripOnPicture ? duo?.duo.window : duo?.statistics(compact: statsCompact, position: settings.statsPosition), of: duo)
            // What fades out at its old place keeps the layout of that place
            .environment(\.streamDuo, duo)
            .id(StatsSpot(pose: window?.pose, onPicture: stripOnPicture, displaced: strip?.displaced == true, rect: reducedMotion ? strip?.rect : nil,
                          place: reducedMotion ? nil : place))
            .transition(duo == nil ? StatsSpot.beside : StatsSpot.change)
            .animation(reducedMotion ? .easeOut(duration: Motion.fade / 1000) : DuoMotion.turn.animation, value: strip)
            // The fingers there are the controls'
            .allowsHitTesting(!controlsStand && !stripOnPicture && place == nil)
    }

    /// Where the full statistics stand beside the controls of DELOS Geranos on ordinary iPhones and iPads (design system, L19); nil at their own
    /// place, as the compact ones always are (``compactRoom``). The open menu lies over the controls: what stays over it has its own place there.
    private func statsPlace(_ statistics: StreamStatistics) -> StatsPlace? {
        guard duo == nil, !statsCompact, controller.geranos?.visible == true, !(controller.menuOpen && statsStaysInMenu) else { return nil }
        let scale = statsScale, own = stage.zoomed(by: scale)
        return StatsPlace.of(
            position: settings.statsPosition, stage: own, air: StatsPlace.air / scale,
            taken: controlPlaces.map {
                StageBox(left: $0.minX / own.scale, top: $0.minY / own.scale, right: $0.maxX / own.scale, bottom: $0.maxY / own.scale)
            },
            fullHeight: StatsPlace.fullHeight(Set(StatsMetric.allCases.filter { statsApplicable($0, statistics, encrypted: statistics.encryption != nil) })),
            words: statsWords(tide: statistics.gameFPS != nil && statistics.renderingFPS != nil))
    }

    private func statsWords(tide: Bool = false) -> StatsPlace.Words {
        StatsPlace.Words(sign: L("stats_overlay_sign"), long: StatsMetric.pins.map { StreamStatsOverlay.name($0) }, short: CompactStatsFit.shortLabels, tide: tide)
    }

    /// The upper part of DELOS Geranos' view, points.
    private struct CompactRoom: Equatable {
        var want: CGFloat = 0, least: CGFloat = 0
    }

    /// What the compact statistics take at the top edge of DELOS Geranos' view, which makes room for them (design system, L19), while they show or are about
    /// to: also under the open menu, so nothing moves behind it.
    private var compactRoom: CompactRoom {
        guard statsCompact, controller.statisticsOverlay == .compact || statsMotion.shown || statsMotion.running, let geranos = controller.geranos else { return CompactRoom() }
        if let duo, duo.clamshell {
            // In the row of the menu's button under the fold
            let stage = duo.stage(in: duo.bottom), bottom = StreamDuoStrip.button.midY + StreamDuoStrip.height(lines: 1, scale: max(statsScale, 1) * StreamDuo.statisticsZoom) / 2
            return CompactRoom(want: stage.px(bottom + StatsPlace.air), least: stage.px(bottom + StatsPlace.leastAir))
        }
        let part = duo?.statistics(compact: true, position: settings.statsPosition), stage = duo.flatMap { duo in part.map { duo.stage(in: $0) } } ?? stage
        let scale = duo?.statisticsScale(statsScale, compact: true, width: stage.width) ?? statsScale, own = stage.zoomed(by: scale)
        let room = StatsPlace.compactRoom(stage: own, scale: scale, words: statsWords()), top = (part?.minY ?? 0) - geranos.origin.y
        return CompactRoom(want: max(top + own.px(room.want), 0), least: max(top + own.px(room.least), 0))
    }

    private var geranosAway: Bool { clamshell && (controller.menuOpen || controller.fullKeyboard.open) }
    /// The clamshell's touch controls are up: the menu, its pages and the full keyboard take their place.
    private var controlsStand: Bool { clamshell && touchShown && !controller.menuOpen && !controller.fullKeyboard.open }

    /// DELOS Geranos lies on iPhone Duo's picture and the full statistics stand between its controls; for the compact ones they make room (design system, L19).
    private var stripOnPicture: Bool { controlsOnPicture && !statsCompact }
    private var controlsOnPicture: Bool { duo?.controlsOnPicture == true && controller.geranos?.shownPlaces.isEmpty == false }

    /// Where the statistics stand on the clamshell's lower half, and between DELOS Geranos' controls on the picture; nil everywhere else.
    private var strip: StreamDuoStrip? {
        guard let duo, let statistics = controller.statistics else { return nil }
        func pinWidths(_ stage: Stage) -> (Double) -> [Double] {
            { CompactStatsFit.pinWidths(CompactStatsFit.shortLabels, size: stage.textStagePx(16 * $0) / $0, tide: statistics.gameFPS != nil) }
        }
        if stripOnPicture {
            let stage = duo.stage(in: duo.duo.window)
            return StreamDuoStrip(full: true, size: statsScale, stage: stage, taken: duo.taken(controller.geranos?.shownPlaces ?? [], stage: stage), centred: true,
                                  pinWidths: pinWidths(stage))
        }
        guard duo.clamshell else { return nil }
        let stage = duo.stage(in: duo.bottom)
        let button = menuButtonPlace(stage)
        let controls = controlsStand ? geranosPlaces(stage) : controller.fullKeyboard.open && !controller.menuOpen ? [] : [StreamDuoStrip.cameraTaken(stage)]
        // Over the tiles, a focused one's ring and their pills counted
        let tiles = StreamMenu.tilesTop(stage, labelLines: dockLabelLines(stage), captionLines: duo.captionReserve(stage), settles: true)
        let end = tiles - (StreamDockLayout.ring - StreamDockLayout.tile) / 2 - StreamDuoStrip.air
        let below = controlsStand || controller.menu.isOpen || controller.fullKeyboard.open ? nil
            : (end: end, metrics: { StreamDuoStrip.gridMetrics(pins: $0, trimmed: $1, statistics) })
        return StreamDuoStrip(full: !statsCompact, size: statsScale, stage: stage, taken: [button] + controls, button: button,
                              pinWidths: pinWidths(stage), below: below)
    }

    /// DELOS Geranos' controls on the clamshell's lower half, pixels of its [stage].
    private func geranosPlaces(_ stage: Stage) -> [CGRect] {
        (controller.geranos?.places ?? []).map {
            CGRect(x: $0.minX / stage.scale, y: $0.minY / stage.scale, width: $0.width / stage.scale, height: $0.height / stage.scale)
        }
    }

    /// Where the menu's button stands on the clamshell's lower half: in its corner, beside DELOS Geranos' controls where they have it.
    private func menuButtonPlace(_ stage: Stage) -> CGRect {
        guard controlsStand, let geranos = controller.geranos, !geranos.places.isEmpty else { return StreamDuoStrip.button }
        // The compact statistics have the row under the fold, and the button with them
        return StreamDuoStrip.button(beside: geranosPlaces(stage), row: compactRoom.want > 0 ? StreamDuoStrip.button.midY : geranos.top / stage.scale)
    }

    static let sinkID = "stream-sink"

    /// A launch scene for a new attempt; its first line is the stage told so far, if any.
    private func makeDirector() -> LaunchDirector {
        let director = LaunchDirector(line: controller.line.isEmpty ? nil : controller.line, reducedMotion: reducedMotion, renderer: renderer,
                                      inputOnly: controller.inputOnly)
        director.onOpening = { [layers] in layers?.feedback?.play(.streamStart) }
        return director
    }

    /// The launch scene's words.
    private var card: LaunchCard {
        LaunchCard(
            title: controller.appName, logo: logo,
            // Without a picture there is nothing to say about it
            parameters: controller.inputOnly ? "" : LaunchText.parameters(settings: settings, display: display, negotiated: controller.negotiatedVideo),
            greeting: controller.greeting, side: controller.menuVariant.side)
    }

    /// Whether the statistics overlay is wanted on screen (Android `StreamStatsPanel.wanted`).
    private var statsWanted: Bool {
        controller.statisticsOverlay.isShown && statsArrived && (!controller.menuOpen || statsStaysInMenu)
    }

    /// Whether the overlay as it is now stays over the open menu (Android `StreamStatsPanel.staysInMenu`): Full in the top-left
    /// corner rolled up to its header, both where they touch no part of the menu (Android `fullStatsClearOfMenu`).
    private var statsStaysInMenu: Bool {
        // On iPhone Duo only the clamshell has a place for them beside the menu, and the menu's tour dims it
        if let window, window.pose != .tent {
            // A value's popup may reach up to them
            return window.pose == .clamshell && controller.picker == nil && (controller.firstUse.tourStep == nil || controller.menu.isOpen)
        }
        let position = settings.statsPosition
        guard controller.statisticsOverlay == .compact else {
            return position == .topLeft && StreamMenuLayout.fullStatsClearOfMenu(
                safe: stage.safe, stageWidth: stage.width, headTop: StreamMenu.headTop(stage, labelLines: dockLabelLines(stage)), scale: statsScale,
                margin: StreamMenuLayout.popoverMargin(stage))
        }
        return StreamMenuLayout.compactStatsClearOfMenu(safeTop: stage.safe.top, headTop: StreamMenu.headTop(stage, labelLines: dockLabelLines(stage)),
                                                        scale: statsScale, margin: StreamMenuLayout.popoverMargin(stage))
    }

    /// The statistics overlay's zoom: its size from the Statistics page (``StatsSize``).
    private var statsScale: Double { StatsSize.scale(controller.statisticsSize) }

    /// The lines the stream menu's tile labels take on [stage] (``DockLabels``), for where its head and its tiles stand.
    private func dockLabelLines(_ stage: Stage) -> Int {
        DockLabels.lines(controller.tiles, variant: controller.menuVariant, leavingQuits: controller.leavingQuits, stage: stage)
    }

    /// Where the statistics that stay over the open menu lie, stage pixels; nil while none do (Android
    /// `StreamStatsPanel.menuBox`). The menu's Screenshot button keeps clear of them.
    private var statsMenuBox: StageBox? {
        guard controller.statisticsOverlay.isShown, controller.statistics != nil, !clamshell, statsStaysInMenu else { return nil }
        return StreamMenuLayout.statsMenuBox(compact: controller.statisticsOverlay == .compact, safe: stage.safe,
                                             stageWidth: stage.width, scale: statsScale)
    }

    /// The launch scene is up while the stream connects and opens over the picture.
    private var launching: Bool {
        switch controller.phase {
        case .connecting, .streaming: true
        case .leaving, .failed, .ended: false
        }
    }

    /// The input released (Control + Alt + Shift + Z) or the local pointer shown (Control + Alt + Shift + C) frees the pointer
    /// too (Android's `disableCapture` and `showCursor`, which both release the pointer capture); so does the full keyboard,
    /// whose keys the pointer clicks.
    private var capturesPointer: Bool {
        Self.capturesPointer(phase: controller.phase, menuOpen: controller.menuOpen, loaderUp: director?.isActive == true)
            && controller.inputGrabbed && !controller.localCursorVisible && !controller.fullKeyboard.open
    }

    /// The pointer is the stream's (locked and hidden, ``PointerLock``): the stream runs and neither its menu, the loader
    /// nor the result overlay is shown. Leaving, the exit scene and a stream suspended in the background free it.
    static func capturesPointer(phase: StreamController.Phase, menuOpen: Bool, loaderUp: Bool) -> Bool {
        phase == .streaming && !menuOpen && !loaderUp
    }

    /// The exit scene of a leaving from the stream menu.
    private var exitScene: Bool {
        switch controller.phase {
        case .leaving, .ended: controller.leavingScene
        case .connecting, .streaming, .failed: false
        }
    }

    /// How much of the picture (and the black under it) shows: all of it while the stream runs, what the exit scene has not
    /// covered yet while it is left from the menu.
    private func pictureOpacity(_ cover: Double) -> Double {
        switch controller.phase {
        case .streaming: 1
        case .leaving, .ended: exitScene ? 1 - cover : 0
        case .connecting, .failed: 0
        }
    }

    /// Whether the picture covers the screen, so the animated background is not drawn: while the stream runs and while the
    /// launch scene (opaque until it opens) is up, once the screen's entrance is over. During the entrance the scene fades
    /// in and the background must still show under it, or the screen goes black before the tunnel (Android keeps it too).
    /// The open menu blurs the picture, except under a page that changes it and beside the clamshell's menu.
    private func blursPicture(_ duo: StreamDuo?) -> Bool {
        controller.menuOpen && !controller.menu.page.showsVideoSharp && duo?.clamshell != true
    }

    private var showsBlack: Bool { controller.phase == .streaming || (launching && entered) }

    /// Whether no other view of the stream screen can take the focus.
    private var holdsFocus: Bool {
        switch controller.phase {
        case .connecting, .leaving: true
        case .streaming: !controller.menuOpen
        case .failed, .ended: false
        }
    }

    /// The game's logo, if it has one, replaces the title in the launch scene.
    private func loadLogo() async {
        guard let art else { return }
        logo = art.cachedImage(hostID: hostID, appID: appID, kind: .logo)
        if logo == nil { logo = await art.image(hostID: hostID, appID: appID, kind: .logo) }
    }

    /// Tells the launch scene when the stream really runs (``LaunchFlow``, `LaunchOpening.kt:98 · awaitStream`).
    private func watchStart() async {
        guard controller.phase == .streaming, !controller.inputOnly else { return }
        var flow = LaunchFlow()
        let source = controller.askedPicture != nil ? LaunchSource.restarting : controller.menuVariant.isConsole ? .console : .pc
        while !Task.isCancelled {
            if let counters = await renderer.cumulativeCounters() {
                let picture = renderer.screenshotBuffer()
                let video = LaunchVideo(
                    counters, since: controller.firstFrameBaseline, source: source,
                    size: picture.map { .init(width: CVPixelBufferGetWidth($0), height: CVPixelBufferGetHeight($0)) } ?? .init(), 
                    // The console may be asked for a smaller one on the way
                    asked: controller.askedPicture ?? .init())
                if flow.runs(at: Int64(LaunchDirector.now() * 1000), video) {
                    director?.streamRuns()
                    return
                }
            }
            try? await Task.sleep(for: .milliseconds(8))
        }
    }
}

/// A PlayStation stream's statistics on their calmer plate (Android StreamStatsPanel.android.kt:309); a PC's keep the menu's colors.
private struct PlayStationStatsColors: ViewModifier {
    let on: Bool
    @Environment(\.delosColors) private var colors

    func body(content: Content) -> some View {
        content.environment(\.delosColors, on ? DelosColors.playStationStats : colors)
    }
}

/// A console's stream: its loader, its exit and what lies over the video are dark in either theme; its [result] has the side's own colors.
struct PlayStationPassage: ViewModifier {
    let result: Bool
    var side = PlatformSide.playStation
    @Environment(\.delosPlayStationColors) private var colors

    func body(content: Content) -> some View {
        #if DELOS_XBOX
        content.environment(\.delosColors, side == .xbox ? .xbox(dark: !result || colors.dark) : result ? colors : .playStation(dark: true))
        #else
        content.environment(\.delosColors, result ? colors : .playStation(dark: true))
        #endif
    }
}

/// True while the video covers the whole screen: the animated background behind it is not drawn then, so it costs the
/// GPU nothing during the stream.
struct VideoCoversBackdrop: PreferenceKey {
    static let defaultValue = false
    static func reduce(value: inout Bool, nextValue: () -> Bool) { value = value || nextValue() }
}

/// The video view in iPhone Duo's window (``StreamDuo/surface``). It takes its new size at once: resized at every frame of an animation, the
/// renderer would make its textures anew each time. Between tall and the clamshell the finished view is moved instead: the picture goes to its
/// new place with everything around it (``PictureWay``).
private struct StreamSurfacePlace: ViewModifier {
    let duo: StreamDuo?
    /// ``PictureWay/grows``.
    let grows: Bool
    @Environment(\.reducedMotion) private var reducedMotion
    /// The pose before this one: known until the change has been drawn.
    @State private var last: DuoPose?

    private static func upright(_ pose: DuoPose?) -> Bool { pose == .tall || pose == .clamshell }

    func body(content: Content) -> some View {
        let pose = duo?.duo.pose
        // One view with and without iPhone Duo's window: a monitor that takes the stream must not build the video view anew
        let place = duo?.surface
        content
            .frame(width: place?.width, height: place?.height)
            .offset(x: place?.minX ?? 0, y: place?.minY ?? 0)
            // It may be higher than the window: the least size keeps it from growing what it stands in
            .frame(minWidth: place == nil ? nil : 0, maxWidth: place == nil ? nil : .infinity,
                   minHeight: place == nil ? nil : 0, maxHeight: place == nil ? nil : .infinity, alignment: .topLeading)
            .transaction { if place != nil { $0.animation = nil } }
            .modifier(PictureWay(rest: duo?.picture ?? .zero, shown: duo?.picture ?? .zero, grows: grows)
                .animation(Self.upright(last) && Self.upright(pose) && !reducedMotion ? DuoMotion.turn.animation : nil))
            .onChange(of: pose, initial: true) { _, now in last = now }
    }
}

/// Draws a view whose picture stands at [rest] with the picture at [shown], which follows [rest] in the animation of the change.
struct PictureWay: GeometryEffect {
    var rest: CGRect
    var shown: CGRect
    /// The picture's size follows too. Not with Ambient mode: there the last picture keeps the size it has until the next one comes
    /// (`MetalRenderer.resize`), and scaled with the view it would be smaller than both.
    var grows = true

    var animatableData: CGRect.AnimatableData {
        get { shown.animatableData }
        set { shown.animatableData = newValue }
    }

    func effectValue(size: CGSize) -> ProjectionTransform {
        guard rest != shown, rest.width > 0, shown.width > 0 else { return ProjectionTransform() }
        guard grows else { return ProjectionTransform(CGAffineTransform(translationX: shown.midX - rest.midX, y: shown.midY - rest.midY)) }
        let scale = shown.width / rest.width
        return ProjectionTransform(CGAffineTransform(a: scale, b: 0, c: 0, d: scale, tx: shown.minX - rest.minX * scale, ty: shown.minY - rest.minY * scale))
    }
}

/// Whether the statistics are wanted, and where.
private struct StatsView: Equatable {
    let wanted: Bool
    let clamshell: Bool
}

/// Where the statistics stand: with the same value they glide on iPhone Duo, else they fade out at the old place and then in at the new one, plate and
/// text as one. Their forms have nothing in common to glide, and a touch control may lie in between.
private struct StatsSpot: Hashable {
    let pose: DuoPose?
    /// Between DELOS Geranos' controls on the picture (``StreamDuo/controlsOnPicture``).
    let onPicture: Bool
    let displaced: Bool
    /// With reduced motion nothing glides.
    let rect: CGRect?
    /// Beside DELOS Geranos on every other device; with reduced motion the change is at once.
    let place: StatsPlace?

    /// On iPhone Duo they come once the picture has all but arrived and the touch controls that had the place have gone.
    /// The old ones are gone before the picture, which leaves the clamshell at once, comes under them.
    static var change: AnyTransition { .duoFade(in: .easeOut(duration: 0.25).delay(Motion.fade / 1000), out: .easeOut(duration: 0.07)) }
    /// Elsewhere once the old place is empty (`StatsPlacing` of DELOS for Android).
    static var beside: AnyTransition {
        .asymmetric(insertion: .opacity.animation(.easeOut(duration: Motion.fade / 1000).delay(Motion.infoOut / 1000)),
                    removal: .opacity.animation(.easeOut(duration: Motion.infoOut / 1000)))
    }
}

/// The statistics' own stage: the one they stand on, zoomed by their size; in a part of iPhone Duo's window no wider than it.
private struct StatsStage: ViewModifier {
    let scale: Double
    let compact: Bool
    let strip: StreamDuoStrip?
    @Environment(\.stage) private var stage
    @Environment(\.streamDuo) private var duo

    func body(content: Content) -> some View {
        content.environment(\.stage, stage.zoomed(by: strip?.scale ?? duo?.statisticsScale(scale, compact: compact, width: stage.width) ?? scale))
    }
}

#if os(iOS)
/// The ground of the clamshell's lower half: dark in both themes, one colour from the fold down (a fade to black looked like a shadow).
private struct StreamDuoGround: View {
    @Environment(\.delosColors) private var colors

    var body: some View {
        colors.bg.color
            .allowsHitTesting(false)
    }
}
#endif

/// The result overlay (`StreamResultLayer` of DELOS for Android): a sad face, the title, one sentence, Try again
/// (focused first) and Back to library, and the technical details behind Details, never open at first. B is Back
/// to library.
private struct StreamResultLayer: View {
    let page: ResultPage
    let focus: FocusModel
    let onRetry: @MainActor () -> Void
    let onBack: @MainActor () -> Void
    @Environment(\.delosColors) private var colors

    var body: some View {
        ZStack {
            colors.scrim.color.ignoresSafeArea()
            ResultColumn(page: page, focus: focus, onRetry: onRetry, onBack: onBack)
        }
        .onAppear { focus.focus(ResultFocus.retry) }
    }
}

/// The gaps of the result overlay, stage pixels (``FocusSpacing``).
enum StreamResultLayout {
    /// Between the face, the title, the sentence and the buttons.
    static let stackGap = 24.0
    /// The Details toggle's focus look (Android `DETAILS_LOOK`): 1.06, a 3 px ring 3 px out, no glow; about ``detailsHeight`` tall.
    static let detailsLook = FocusLook(scale: 1.06, outset: 3, band: 3)
    static let detailsHeight = 51.0
    /// From the actions (pills) to the Details toggle at rest, its value before the focus air; the gap breathes (Android
    /// `RESULT_DETAILS`, ui/StreamResultLayer.kt).
    static let details = BreathingPair(before: FocusSpacing.pill, beforeSize: FocusSpacing.pillHeight, after: detailsLook,
                                       afterSize: detailsHeight, gap: 32)
}

/// Keeps the screen on during a stream and the interface test (`UIApplication.isIdleTimerDisabled`). On the Mac it is a process activity: the
/// display stays awake, and App Nap does not slow the stream down while another window covers the video.
@MainActor
enum IdleTimer {
    #if os(macOS)
    private static var activity: (any NSObjectProtocol)?
    #endif
    private static var holds: Set<UUID> = []

    /// Keeps the screen on until ``release(_:)``. Each stream has a hold of its own: one that replaces another begins before the other ends.
    static func hold() -> UUID {
        let hold = UUID()
        holds.insert(hold)
        disabled = true
        return hold
    }

    static func release(_ hold: UUID) {
        guard holds.remove(hold) != nil, holds.isEmpty else { return }
        disabled = false
    }

    static var disabled: Bool {
        get {
            #if os(iOS) || os(tvOS)
            UIApplication.shared.isIdleTimerDisabled
            #elseif os(macOS)
            activity != nil
            #else
            false
            #endif
        }
        set {
            #if os(iOS) || os(tvOS)
            UIApplication.shared.isIdleTimerDisabled = newValue
            #elseif os(macOS)
            if newValue {
                guard activity == nil else { return }
                activity = ProcessInfo.processInfo.beginActivity(
                    options: [.idleDisplaySleepDisabled, .userInitiated], reason: "Streaming from a PC")
            } else if let activity {
                ProcessInfo.processInfo.endActivity(activity)
                self.activity = nil
            }
            #endif
        }
    }
}

extension View {
    /// The stream's room: the whole window, or [besideCutout] the window without the band of the camera cutout at its sides (#166). The
    /// band is taken off here and not left to the system's safe area: a container around the stream may have ignored that already, and the
    /// picture then lay under the cutout. [divided]: a part of iPhone Duo's window, which has its own place.
    func streamRoom(besideCutout: Bool, divided: Bool) -> some View { modifier(StreamRoom(beside: besideCutout && !divided, divided: divided)) }
}

private struct StreamRoom: ViewModifier {
    let beside: Bool
    let divided: Bool
    @Environment(\.stage) private var stage

    func body(content: Content) -> some View {
        content
            .padding(.leading, beside ? stage.px(stage.safe.leading) : 0)
            .padding(.trailing, beside ? stage.px(stage.safe.trailing) : 0)
            .ignoresSafeArea(edges: divided ? [] : .all)
    }
}
