import AVFoundation
import DelosCore
import DelosData
import DelosInput
import DelosMedia
import Foundation
import Testing
@testable import DelosUI

/// Records what the menu sends to the PC.
private final class RecordingSink: StreamInputSink, @unchecked Sendable {
    private let lock = NSLock()
    private var keyEvents: [(code: Int16, pressed: Bool)] = []
    private var commands: [UInt8] = []
    private var texts: [String] = []

    var keys: [(code: Int16, pressed: Bool)] { lock.withLock { keyEvents } }
    var serverCommands: [UInt8] { lock.withLock { commands } }
    var typed: [String] { lock.withLock { texts } }

    func sendControllerArrival(
        number: UInt8, activeGamepadMask: UInt16, type: ControllerType, supportedButtons: ControllerButtons,
        capabilities: ControllerCapabilities
    ) throws(InputError) {}
    func sendController(number: UInt8, activeGamepadMask: UInt16, state: ControllerState) throws(InputError) {}
    func sendMouseMove(deltaX: Int16, deltaY: Int16) throws(InputError) {}
    func sendMouseButton(_ button: MouseButton, pressed: Bool) throws(InputError) {}
    func sendKey(code: Int16, pressed: Bool, modifiers: KeyModifiers, nonNormalized: Bool) throws(InputError) {
        lock.withLock { keyEvents.append((code, pressed)) }
    }
    func sendText(_ text: String) throws(InputError) { lock.withLock { texts.append(text) } }
    func sendServerCommand(_ id: UInt8) throws(InputError) { lock.withLock { commands.append(id) } }
    func sendHighResolutionScroll(amount: Int16) throws(InputError) {}
    func sendHighResolutionHorizontalScroll(amount: Int16) throws(InputError) {}
    func sendControllerMotion(number: UInt8, sensor: MotionSensor, x: Float, y: Float, z: Float) throws(InputError) {}
    func sendControllerBattery(number: UInt8, state: BatteryState, percentage: UInt8) throws(InputError) {}
    func sendControllerTouch(
        number: UInt8, _ type: TouchEventType, pointerID: UInt32, x: Float, y: Float, pressure: Float
    ) throws(InputError) {}
    func sendScroll(clicks: Int8) throws(InputError) {}
    func sendHorizontalScroll(clicks: Int8) throws(InputError) {}
    func sendMousePosition(x: Int16, y: Int16, referenceWidth: Int16, referenceHeight: Int16) throws(InputError) {}
    func sendMouseMoveAsMousePosition(deltaX: Int16, deltaY: Int16, referenceWidth: Int16, referenceHeight: Int16) throws(InputError) {}
    func sendTouch(
        _ type: TouchEventType, pointerID: UInt32, x: Float, y: Float, pressureOrDistance: Float,
        contactAreaMajor: Float, contactAreaMinor: Float, rotation: UInt16?) throws(InputError) {}
    func sendPen(
        _ type: TouchEventType, tool: PenTool, buttons: PenButtons, x: Float, y: Float, pressureOrDistance: Float,
        contactAreaMajor: Float, contactAreaMinor: Float, rotation: UInt16?, tilt: UInt8?) throws(InputError) {}
}

/// A stream that is up at once.
@MainActor
private final class RunningSteps: StreamSteps {
    let pcName = "Gaming-PC"
    let appName = "Desktop"
    let events: AsyncStream<StreamEvent>
    private let continuation: AsyncStream<StreamEvent>.Continuation
    let sink = RecordingSink()
    var input: (any StreamInputSink)? { sink }
    var serverCommands: [String] = []

    init() {
        (events, continuation) = AsyncStream.makeStream(of: StreamEvent.self)
    }

    func launch(display: DisplayInfo) async throws(LaunchFailure) {}
    func connect() async throws(StreamError) { continuation.yield(.connectionStarted) }
    func stop() async { continuation.finish() }
    func quitApp() async -> Bool { true }
}

@MainActor
private final class FakeBrightness: ScreenBrightness {
    var percent = 62
    private(set) var original: Int?
    private(set) var restored = 0

    func set(_ percent: Int) {
        if original == nil { original = self.percent }
        self.percent = percent
    }

    func restore() {
        restored += 1
        if let original { percent = original }
        original = nil
    }
}

private let screen = DisplayInfo(pixelWidth: 2048, pixelHeight: 2732, maxFramesPerSecond: 120)
private let phone = StreamMenuCapabilities(systemKeyboard: true, brightness: true)

@MainActor
private func streaming(
    capabilities: StreamMenuCapabilities = phone, brightness: FakeBrightness? = nil, commands: [String] = [],
    overlay: StatisticsOverlay = .off
) async -> (StreamController, RunningSteps) {
    let steps = RunningSteps()
    steps.serverCommands = commands
    let controller = StreamController(capabilities: capabilities, brightness: brightness, statisticsOverlay: overlay) { steps }
    controller.start(display: screen)
    for _ in 0..<500 where controller.phase != .streaming { try? await Task.sleep(for: .milliseconds(2)) }
    // The launch scene is over: the stream is the player's
    controller.loaderEnded()
    return (controller, steps)
}

@MainActor
@Suite struct StreamMenuControllerTests {
    private let later = Date.now.addingTimeInterval(1)

    @Test func recordedShortcutClosesOnlyAnArmedMenu() async {
        let (controller, _) = await streaming()
        controller.toggleMenuShortcut()
        #expect(controller.menuOpen)
        controller.toggleMenuShortcut(at: .distantPast)
        #expect(controller.menuOpen)
        controller.toggleMenuShortcut(at: .distantFuture)
        #expect(!controller.menuOpen)
        await controller.leave(quit: false)
    }

    @Test func consoleMoreRowsFollowAndroidOrderAndHideInactiveGyroSliders() async {
        let (controller, _) = await streaming(capabilities: .init(systemKeyboard: true, brightness: true, touchscreen: true))
        controller.menuVariant = .playStation
        let suite = "StreamMoreTests-\(UUID())"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        controller.playStationSettings = PlayStationSettings(defaults: defaults)
        controller.playStationSettings.gyroAim = "off"
        guard case .rows(let categories) = controller.menuContent(.more) else { return }
        #expect(categories.map(\.id) == [MenuRowID.categoryConsole, .categoryDisplay, .categoryVisuals, .categoryController, .categoryInput].map(\.rawValue))
        guard case .rows(let rows) = controller.menuContent(.category(.controller)) else { return }
        #expect(rows.map(\.id) == [MenuRowID.rumble.rawValue, "controller_rumble_intensity",
                                 "ps-gyro", MenuRowID.gyroSmoothing.rawValue])
        controller.playStationSettings.gyroAim = "always"
        guard case .rows(let enabledRows) = controller.menuContent(.category(.controller)) else { return }
        #expect(enabledRows.filter { ["ps-gyro-h", "ps-gyro-v", MenuRowID.gyroSmoothing.rawValue].contains($0.id) }.map(\.id)
                == ["ps-gyro-h", "ps-gyro-v", MenuRowID.gyroSmoothing.rawValue])
        await controller.leave(quit: false)
    }

    @Test func pictureScaleIsConsoleOnlyAndChangesLiveWithPersistence() async throws {
        let (controller, _) = await streaming()
        defer { Task { await controller.leave(quit: false) } }
        guard case .rows(let pcRows) = controller.menuContent(.category(.display)) else { return }
        #expect(!pcRows.contains { $0.id == SettingKey.videoScaleMode.rawValue })

        let suite = "StreamScaleTests-\(UUID())"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        let settings = PlayStationSettings(defaults: defaults)
        let renderer = DisplayLayerRenderer()
        controller.menuVariant = .playStation
        controller.playStationSettings = settings
        controller.touchPicture = TouchPicture(width: 1920, height: 1080, fit: .fit)
        controller.videoScaleModeChosen = {
            renderer.setScaleMode($0)
            settings.set(SettingKey.videoScaleMode.rawValue, $0.rawValue)
        }
        func row() throws -> StreamMenuRow {
            guard case .rows(let rows) = controller.menuContent(.category(.display)) else {
                throw NSError(domain: "StreamScaleTests", code: 1)
            }
            return try #require(rows.first { $0.id == SettingKey.videoScaleMode.rawValue })
        }
        guard case let .choice(label, options, selected) = try row().value else {
            Issue.record("Picture scale mode must be a choice row")
            return
        }
        #expect(label == L("video_scale_mode_fit"))
        #expect(options == [L("video_scale_mode_fit"), L("video_scale_mode_fill"), L("video_scale_mode_stretch")])
        #expect(selected == 0)
        for (index, mode) in VideoScaleMode.allCases.enumerated() {
            try row().set?(index)
            // The display layer applies its gravity on the main queue.
            await withCheckedContinuation { continuation in
                DispatchQueue.main.async { continuation.resume() }
            }
            #expect(controller.videoScaleMode == mode)
            #expect(controller.touchPicture?.fit == PictureFit(mode))
            #expect(renderer.layer.videoGravity == [AVLayerVideoGravity.resizeAspect, .resizeAspectFill, .resize][index])
            #expect(PlayStationSettings(defaults: defaults).streamSettings.text(.videoScaleMode) == mode.rawValue)
        }
        try row().step?(1)
        #expect(controller.videoScaleMode == .fit)
        try row().step?(-1)
        #expect(controller.videoScaleMode == .stretch)
        try row().activate()
        #expect(controller.videoScaleMode == .fit)
        try row().activate()
        #expect(controller.videoScaleMode == .fill)
    }

    @Test func rumbleIntensityChangesLiveAndIsSaved() async {
        let (controller, _) = await streaming()
        var saved: Int?
        controller.rumbleIntensityChosen = { saved = $0 }
        controller.setRumbleIntensity(75)
        #expect(controller.rumbleConfiguration.controllerIntensity == 75)
        #expect(saved == 75)
        controller.selectRumblePreset(.haptic)
        #expect(controller.rumbleConfiguration.profile == .haptic)
        #expect(controller.rumbleConfiguration.controllerIntensity == 75)
        await controller.leave(quit: false)
    }

    @Test func backgroundEndingAConsoleIsNotHostInitiated() async {
        let (controller, _) = await streaming()
        controller.menuVariant = .playStation
        await controller.enteredBackground()?.value
        #expect(controller.phase == .ended)
        #expect(controller.endedByClient)
    }

    @Test func leavingFromDockClosesItBeforeLeavingTheStream() async {
        let (controller, _) = await streaming()
        controller.menuExitDuration = 0.01
        controller.openMenu()
        let leave = Task { await controller.leaveFromMenu(quit: false) }
        while controller.menuOpen { await Task.yield() }
        #expect(controller.phase == .streaming)
        controller.openMenu()
        #expect(!controller.menuOpen)
        await leave.value
        #expect(controller.phase == .ended)
    }

    @Test func aNewBitrateSessionDropsThePreviousAppliedValue() async {
        let bitrate = StreamBitrate()
        await bitrate.apply(30_000, connected: { true }, change: { $0 })?.value
        #expect(bitrate.appliedKbps == 30_000)
        bitrate.reset()
        #expect(bitrate.appliedKbps == nil)
        #expect(bitrate.statusText == nil)
        #expect(!bitrate.busy)
    }

    @Test func popupNavigationKeepsCloseDistinctFromDeeperBack() async {
        let (controller, _) = await streaming(brightness: FakeBrightness())
        var cues: [Cue] = []
        controller.playCue = { cues.append($0) }
        controller.openMenu()
        controller.openMenuPage(.brightness)
        controller.menuBack()
        controller.openMenuPage(.more)
        controller.openMenuPage(.category(.input))
        controller.openMenuPage(.mouse)
        controller.menuBack()
        controller.menuBack()
        controller.menuBack()
        #expect(cues == [.menuOpen, .menuClose, .menuOpen, .open, .open, .back, .back, .menuClose])
        await controller.leave(quit: false)
    }

    @Test func sliderLimitsAreSilentAndARealStepSounds() async {
        let (controller, _) = await streaming(brightness: FakeBrightness())
        controller.openMenu()
        controller.setBrightness(100)
        controller.openMenuPage(.brightness)
        var cues: [Cue] = []
        controller.playCue = { cues.append($0) }
        #expect(controller.adjustFocusedRow(1))
        #expect(cues.isEmpty)
        #expect(controller.adjustFocusedRow(-1))
        #expect(cues == [.step])
        await controller.leave(quit: false)
    }

    @Test func theTilesAreTheDevicesAndBrightnessNeedsADeviceToSetItOn() async {
        let (phoneController, _) = await streaming(brightness: FakeBrightness())
        #expect(phoneController.capabilities.tiles == [.resume, .keyboard, .overlay, .bitrate, .upscaler, .frameGeneration, .more, .disconnect, .quit])
        // PC brightness is a More row only where there is a screen to set it on.
        let (withoutScreen, _) = await streaming(brightness: nil)
        #expect(withoutScreen.capabilities.tiles == [.resume, .keyboard, .overlay, .bitrate, .upscaler, .frameGeneration, .more, .disconnect, .quit])
        // The Keyboard tile is the Delos full keyboard: on every device
        let (desktop, _) = await streaming(capabilities: StreamMenuCapabilities(systemKeyboard: false, brightness: false))
        #expect(desktop.capabilities.tiles == [.resume, .keyboard, .overlay, .bitrate, .upscaler, .frameGeneration, .more, .disconnect, .quit])
    }

    @Test func aPageOpensFromItsTileAndItsOwnTileClosesIt() async {
        let (controller, _) = await streaming()
        controller.openMenuPage(.more)
        #expect(controller.menu.page == .main, "no page while the menu is closed")
        controller.openMenu()
        controller.openMenuPage(.more)
        #expect(controller.menu.page == .more && controller.menu.isOpen)
        // The focus starts on the page's first row; the popover has a focus of its own
        #expect(controller.menu.focus.focused == AnyHashable(StreamMenuState.rowID(MenuRowID.categoryVisuals.rawValue)))
        controller.openMenuPage(.more)
        #expect(controller.menu.page == .main && controller.menuOpen, "the same tile again closes the popover, not the menu")
    }

    @Test func anotherTilesPageReplacesTheOpenOneAndMorphsTheCard() async {
        let (controller, _) = await streaming(brightness: FakeBrightness())
        controller.openMenu()
        controller.openMenuPage(.more)
        #expect(!controller.menu.morph)
        controller.openMenuPage(.brightness)
        #expect(controller.menu.page == .brightness && controller.menu.morph)
        #expect(controller.menu.shownPage == .brightness)
    }

    @Test func bGoesToTheRowThatOpenedThePageThenToTheTileThenResumes() async {
        let (controller, _) = await streaming()
        controller.openMenu()
        controller.openMenuPage(.more)
        controller.menu.open(.keys, focusing: StreamMenuState.pillID("0"))
        #expect(controller.menu.page == .keys)
        controller.menuBack()
        #expect(controller.menu.page == .category(.input))
        #expect(controller.menu.focus.focused == AnyHashable(StreamMenuState.rowID(MenuRowID.keys.rawValue)))
        controller.menuBack()
        #expect(controller.menu.page == .more)
        #expect(controller.menu.focus.focused == AnyHashable(StreamMenuState.rowID(MenuRowID.categoryInput.rawValue)))
        controller.menuBack()
        #expect(controller.menu.page == .main && controller.menuOpen)
        controller.menuBack()
        #expect(!controller.menuOpen)
    }

    @Test func aTapOutsideClosesThePopoverOnlyAndNeverResumes() async {
        let (controller, _) = await streaming()
        controller.openMenu()
        controller.dismissPopover()
        #expect(controller.menuOpen, "no popover: nothing to close, the stream is not resumed")
        controller.openMenuPage(.more)
        controller.dismissPopover()
        #expect(controller.menu.page == .main && controller.menuOpen)
    }

    @Test func theMenuClosingTakesItsPageWithIt() async {
        let (controller, _) = await streaming()
        controller.openMenu()
        controller.openMenuPage(.more)
        controller.closeMenu()
        #expect(controller.menu.page == .main && !controller.menuOpen)
    }

    @Test func theBrightnessSliderStepsByFiveWithinItsRangeAndAcceleratesNever() async {
        let brightness = FakeBrightness()
        let (controller, _) = await streaming(brightness: brightness)
        // The device's 62 % starts on the slider's grid
        #expect(controller.brightnessPercent == 60)
        controller.openMenu()
        controller.openMenuPage(.brightness)
        #expect(controller.adjustFocusedRow(1))
        #expect(controller.brightnessPercent == 65 && brightness.percent == 65)
        #expect(controller.adjustFocusedRow(-1, repeatCount: 50))
        #expect(controller.brightnessPercent == 60, "a 19-step slider moves one step per repeat, however long the key is held")
        for _ in 0..<20 { controller.adjustFocusedRow(-1) }
        #expect(controller.brightnessPercent == 5)
        for _ in 0..<30 { controller.adjustFocusedRow(1) }
        #expect(controller.brightnessPercent == 100)
    }

    @Test func optionsOpensTheFocusedSlidersPopupAndNothingOnAnActionRow() async {
        let (controller, _) = await streaming(brightness: FakeBrightness())
        controller.openMenu()
        controller.openMenuPage(.more)
        #expect(controller.openFocusedPicker() == nil && controller.picker == nil)
        controller.openMenuPage(.brightness)
        #expect(controller.openFocusedPicker() == true)
        #expect(controller.picker?.kind == .slider)
    }

    @Test func leftAndRightAdjustNothingOnAnActionRow() async {
        let (controller, _) = await streaming()
        controller.openMenu()
        controller.openMenuPage(.more)
        #expect(!controller.adjustFocusedRow(1))
    }

    @Test func theSlidersAccelerationFollowsItsRange() {
        let row = StreamMenuRow(
            id: "bitrate", icon: "", label: "", value: .slider(value: 20_000, range: 1000...1_000_000, step: 1000, unit: ""),
            help: "", activate: {}, set: { _ in })
        #expect(row.acceleration(repeatCount: 0) == 1 && row.acceleration(repeatCount: 8) == 5)
        // At most a fortieth of the range (999 steps: 24), so a held key crosses it in about a second
        #expect(row.acceleration(repeatCount: 20) == 10 && row.acceleration(repeatCount: 40) == 24)
        #expect(row.stepped(1, steps: 5) == 25_000)
        let small = StreamMenuRow(
            id: "brightness", icon: "", label: "", value: .slider(value: 50, range: 5...100, step: 5, unit: " %"), help: "", activate: {}, set: { _ in })
        #expect(small.acceleration(repeatCount: 40) == 1)
        #expect(small.stepped(1) == 55 && small.stepped(-1) == 45)
        let top = StreamMenuRow(
            id: "brightness", icon: "", label: "", value: .slider(value: 100, range: 5...100, step: 5, unit: " %"), help: "", activate: {}, set: { _ in })
        #expect(top.stepped(1) == 100)
    }

    @Test func theBrightnessIsGivenBackWhenTheAppLeavesAndSetAgainOnReturn() async {
        let brightness = FakeBrightness()
        let (controller, _) = await streaming(brightness: brightness)
        controller.setBrightness(30)
        #expect(brightness.percent == 30)
        _ = controller.enteredBackground()
        #expect(brightness.percent == 62 && brightness.restored == 1)
        controller.returnedToForeground()
        #expect(brightness.percent == 30)
        controller.restoreBrightness()
        #expect(brightness.percent == 62)
    }

    @Test func moresSystemKeyboardRowClosesTheMenuAndTogglesTheSystemKeyboard() async throws {
        let (controller, _) = await streaming()
        controller.openMenu()
        guard case let .rows(rows) = controller.menuContent(.category(.input)) else { Issue.record("Input has rows"); return }
        let row = try #require(rows.first { $0.id == MenuRowID.systemKeyboard.rawValue })
        #expect(row.label == L("stream_menu_row_system_keyboard") && row.help == L("stream_help_open_system_keyboard"))
        row.activate()
        #expect(!controller.menuOpen && controller.systemKeyboardShown && !controller.fullKeyboard.open)
        controller.openMenu()
        controller.toggleSystemKeyboard()
        #expect(!controller.systemKeyboardShown)
        // The system hid it
        controller.openMenu()
        controller.toggleSystemKeyboard()
        controller.keyboardDismissed()
        #expect(!controller.systemKeyboardShown)
        // No system keyboard (the Mac, Apple TV): no row, nothing to raise
        let (desktop, _) = await streaming(capabilities: StreamMenuCapabilities(systemKeyboard: false, brightness: false))
        guard case let .rows(desktopRows) = desktop.menuContent(.category(.input)) else { Issue.record("Input has rows"); return }
        #expect(!desktopRows.contains { $0.id == MenuRowID.systemKeyboard.rawValue })
        desktop.toggleSystemKeyboard()
        #expect(!desktop.systemKeyboardShown)
    }

    @Test func theKeyboardTileClosesTheMenuAndTogglesTheFullKeyboardOnEveryDevice() async {
        let (desktop, _) = await streaming(capabilities: StreamMenuCapabilities(systemKeyboard: false, brightness: false))
        desktop.openMenu()
        desktop.toggleFullKeyboard()
        #expect(!desktop.menuOpen && desktop.fullKeyboard.open && desktop.fullKeyboard.present && !desktop.systemKeyboardShown)
        desktop.openMenu()
        desktop.toggleFullKeyboard()
        #expect(!desktop.menuOpen && !desktop.fullKeyboard.open)
    }

    /// The rows of the open page by their id.
    private func row(_ controller: StreamController, _ id: MenuRowID) -> StreamMenuRow? {
        guard case let .rows(rows) = controller.menuContent(controller.menu.page) else { return nil }
        return rows.first { $0.id == id.rawValue }
    }

    @Test func theOverlayTileOpensTheStatisticsPageWhoseRowsSwitchTheOverlayAndTellTheProfile() async {
        let (controller, _) = await streaming()
        var kept: [StatisticsOverlay] = []
        controller.statisticsChosen = { kept.append($0) }
        controller.openMenu()
        controller.openMenuPage(BarItem.overlay.page!)
        #expect(controller.menu.page == .overlay)
        #expect(row(controller, .statisticsMode)?.enabled == false && row(controller, .statisticsSize)?.enabled == false, "greyed out while off")
        row(controller, .statisticsEnabled)?.activate()
        #expect(controller.statisticsOverlay == .full)
        row(controller, .statisticsMode)?.set?(1)
        #expect(controller.statisticsOverlay == .compact)
        // Off and on again comes back in the mode the page showed, not always Full
        row(controller, .statisticsEnabled)?.activate()
        #expect(controller.statisticsOverlay == .off)
        row(controller, .statisticsEnabled)?.activate()
        #expect(controller.statisticsOverlay == .compact)
        #expect(kept == [.full, .compact, .off, .compact])
    }

    @Test func theSizeRowRedrawsTheOverlayAndIsKeptOnceItSettles() async {
        let (controller, _) = await streaming(overlay: .full)
        var saved: [[SettingKey: StoredSetting]] = []
        controller.saveMenuSettings = { saved.append($0) }
        controller.openMenu()
        controller.openMenuPage(.overlay)
        row(controller, .statisticsSize)?.set?(117)
        #expect(controller.statisticsSize == 115, "on the slider's steps")
        controller.flushAutoSave()
        #expect(saved.last?[.statsSize] == .int(115))
    }

    @Test func aStreamStartsWithTheOverlayAndSizeOfTheProfile() async {
        let steps = RunningSteps()
        let compact = StreamController(statisticsOverlay: .compact, statisticsSize: 200) { steps }
        #expect(compact.statisticsOverlay == .compact)
        #expect(compact.statisticsSize == 120)
    }

    @Test func theOverlayTilesPillSaysOffOnOrCompact() {
        #expect(StreamMenuText.overlayState(.off) == L("common_off"))
        #expect(StreamMenuText.overlayState(.full) == L("common_on"))
        #expect(StreamMenuText.overlayState(.compact) == L("stream_menu_overlay_compact"))
        #expect(Set(StatisticsOverlay.allCases.map(StreamMenuText.overlayState)).count == 3)
    }

    @Test func aKeyCombinationClosesTheMenuAndReachesThePC() async {
        let (controller, steps) = await streaming()
        controller.openMenu()
        controller.send(SpecialKeys.taskManager)
        #expect(!controller.menuOpen)
        #expect(steps.sink.keys.count == 6)
        #expect(steps.sink.keys.map(\.pressed) == [true, true, true, false, false, false])
    }

    @Test func aServerCommandClosesTheMenuAndRunsByItsPosition() async {
        let (controller, steps) = await streaming(commands: ["Steam", "Restart"])
        controller.openMenu()
        controller.openMenuPage(.more)
        controller.runServerCommand(1)
        #expect(!controller.menuOpen)
        #expect(steps.sink.serverCommands == [1])
    }

    @Test func typedTextGoesAsTextAndReturnTabAndBackspaceAsKeys() async {
        let (controller, steps) = await streaming()
        controller.keyboardOptions.commitText = true
        controller.typed("ab\ncd")
        #expect(steps.sink.typed == ["ab", "cd"])
        #expect(steps.sink.keys.count == 2, "Return pressed and released")
        controller.typedBackspace()
        #expect(steps.sink.keys.count == 4)
    }

    @Test func withoutCommitTextTypedCharactersArePressedAsKeys() async {
        let (controller, steps) = await streaming()
        controller.typed("aB é")
        // a, Shift+B, space as key presses (2 + 4 + 2 events); é has no US key and goes as text
        #expect(steps.sink.keys.count == 8)
        #expect(steps.sink.typed == ["é"])
    }

    @Test func theKeyboardsGoAwayWhenTheStreamStopsRunning() async {
        let (controller, _) = await streaming()
        controller.toggleSystemKeyboard()
        controller.toggleFullKeyboard()
        #expect(controller.systemKeyboardShown && controller.fullKeyboard.open)
        await controller.leave(quit: false)
        #expect(!controller.systemKeyboardShown && !controller.fullKeyboard.open, "not over the exit scene or the result")
    }

    @Test func thePagesHaveTheContentOfTheMenusRows() async {
        let long = "A very long command name that goes on and on forever"
        let (controller, _) = await streaming(brightness: FakeBrightness(), commands: ["Steam", long])
        guard case let .rows(more) = controller.menuContent(.more) else { Issue.record("More has rows"); return }
        #expect(more.map(\.id) == [MenuRowID.categoryDisplay, .categoryVisuals, .categoryController, .categoryInput, .categoryPC].map(\.rawValue))
        for category in [StreamMoreSection.display, .visuals, .controller, .input, .pc] {
            let row = more.first { $0.id == category.rowID.rawValue }
            controller.openMenu()
            row?.activate()
            #expect(controller.menu.page == .category(category))
            controller.menuBack()
            #expect(controller.menu.page == .more)
            #expect(controller.menu.focus.focused == AnyHashable(StreamMenuState.rowID(category.rowID.rawValue)))
        }
        guard case let .pills(keys, _) = controller.menuContent(.keys) else { Issue.record("Keys has pills"); return }
        #expect(keys.count == 14 && keys.first?.label == L("game_menu_send_keys_esc"))
        #expect(keys.first?.help == L("stream_help_format_keys", L("game_menu_send_keys_esc")))
        guard case let .pills(commands, empty) = controller.menuContent(.commands) else { Issue.record("Commands has pills"); return }
        #expect(commands.map(\.label) == ["Steam", long] && empty == nil)
        #expect(commands[1].help == L("stream_help_format_command", String(long.prefix(35)) + "\u{2026}"))
        let (none, _) = await streaming()
        guard case let .pills(noCommands, text) = none.menuContent(.commands) else { Issue.record("Commands has pills"); return }
        #expect(noCommands.isEmpty && text == L("stream_menu_no_commands"))
    }

    // MARK: Controller input

    @Test func withAPageOpenTheCommandsGoToThePopoverNotTheDock() async {
        let (controller, steps) = await streaming()
        let focus = FocusModel(initial: BarItem.more.id)
        controller.openMenu()
        controller.openMenuPage(.more)
        let ready = Date.now.addingTimeInterval(1)
        // The commands are consumed by the popover: the dock's focus stays on the tile that opened the page
        #expect(StreamScreen.capture(.down, controller: controller, focus: focus, at: ready))
        #expect(focus.focused == AnyHashable(BarItem.more.id))
        #expect(controller.menu.page == .more)
        // B goes up one level: the dock, the menu stays; B again resumes
        #expect(StreamScreen.capture(.back, controller: controller, focus: focus, at: ready))
        #expect(controller.menu.page == .main && controller.menuOpen)
        #expect(StreamScreen.capture(.back, controller: controller, focus: focus, at: ready))
        #expect(!controller.menuOpen)
        #expect(steps.sink.keys.isEmpty)
    }

    @Test func theAThatOpenedAPageIsNotAChoiceInIt() async {
        let (controller, steps) = await streaming()
        let focus = FocusModel()
        controller.openMenu()
        let task = StreamMenuState.rowID(MenuRowID.taskManager.rawValue)
        controller.menu.open(.category(.pc), focusing: task)
        controller.menu.focus.register(AnyHashable(task), frame: CGRect(x: 0, y: 0, width: 1, height: 1)) {
            if case let .rows(rows) = controller.menuContent(.category(.pc)) { rows.first { $0.id == MenuRowID.taskManager.rawValue }?.activate() }
        }
        // A within the page's grace is the press that opened it: the Task manager row does not run
        #expect(StreamScreen.capture(.accept, controller: controller, focus: focus, at: .now))
        #expect(controller.menuOpen && steps.sink.keys.isEmpty)
        // A later press is
        #expect(StreamScreen.capture(.accept, controller: controller, focus: focus, at: .now.addingTimeInterval(1)))
        #expect(!controller.menuOpen && steps.sink.keys.count == 6)
    }

    @Test func leftAndRightStepTheFocusedSliderAndTheDocksRepeatsStayOut() async {
        let brightness = FakeBrightness()
        let (controller, _) = await streaming(brightness: brightness)
        let focus = FocusModel()
        controller.openMenu()
        // The dock: a repeat of a held direction never reaches the menu
        #expect(StreamScreen.capture(.right, controller: controller, focus: focus, repeatCount: 3, at: later))
        controller.openMenuPage(.brightness)
        #expect(StreamScreen.capture(.right, controller: controller, focus: focus, repeatCount: 0, at: later))
        #expect(controller.brightnessPercent == 65)
        #expect(StreamScreen.capture(.right, controller: controller, focus: focus, repeatCount: 4, at: later))
        #expect(controller.brightnessPercent == 70)
        #expect(StreamScreen.capture(.left, controller: controller, focus: focus, repeatCount: 0, at: later))
        #expect(controller.brightnessPercent == 65)
    }
}

struct StreamSpecialKeysTests {
    @Test func defaultsThenCustomUnlessCleared() {
        let custom = #"{"data":[{"name":"Mine","keys":["VK_F5"]}]}"#
        let all = StreamSpecialKeys.options(clearDefaults: false, custom: custom)
        #expect(all.options.count == SpecialKeys.all.count + 1)
        #expect(all.options.last?.label == "Mine")
        let cleared = StreamSpecialKeys.options(clearDefaults: true, custom: custom)
        #expect(cleared.options.map(\.label) == ["Mine"])
        #expect(!cleared.failed)
        #expect(StreamSpecialKeys.options(clearDefaults: false, custom: nil).options == SpecialKeys.all)
    }
}
