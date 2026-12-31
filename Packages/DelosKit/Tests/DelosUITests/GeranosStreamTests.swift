import DelosCore
import DelosData
import Foundation
import GameController
import SwiftUI
import Testing
@testable import DelosInput
@testable import DelosUI

/// A stream that is up at once, for the stream menu's rows and the touches.
@MainActor
private final class TouchSteps: StreamSteps {
    let pcName = "Gaming-PC"
    let appName = "Desktop"
    let events: AsyncStream<StreamEvent>
    private let continuation: AsyncStream<StreamEvent>.Continuation
    let sink = TouchSink()
    var input: (any StreamInputSink)? { sink }
    /// What the PC says while the connection still starts.
    var early: [StreamEvent] = []

    init() { (events, continuation) = AsyncStream.makeStream(of: StreamEvent.self) }

    func launch(display: DisplayInfo) async throws(LaunchFailure) {}
    func connect() async throws(StreamError) {
        for event in early + [.connectionStarted] { continuation.yield(event) }
        // The real start goes on for a while: the PC's words are read before it is over
        try? await Task.sleep(for: .milliseconds(20))
    }
    func stop() async { continuation.finish() }
    func quitApp() async -> Bool { true }
}

private final class TouchSink: StreamInputSink, @unchecked Sendable {
    private let lock = NSLock()
    private var states: [(UInt8, UInt16, ControllerState)] = []
    var controllers: [(number: UInt8, mask: UInt16, state: ControllerState)] { lock.withLock { states } }
    private var buttons = 0
    var mouseButtons: Int { lock.withLock { buttons } }
    private var touchEvents = 0
    var touches: Int { lock.withLock { touchEvents } }

    func sendControllerArrival(
        number: UInt8, activeGamepadMask: UInt16, type: ControllerType, supportedButtons: ControllerButtons,
        capabilities: ControllerCapabilities
    ) throws(InputError) {}
    func sendController(number: UInt8, activeGamepadMask: UInt16, state: ControllerState) throws(InputError) {
        lock.withLock { states.append((number, activeGamepadMask, state)) }
    }
    func sendMouseMove(deltaX: Int16, deltaY: Int16) throws(InputError) {}
    func sendControllerMotion(number: UInt8, sensor: MotionSensor, x: Float, y: Float, z: Float) throws(InputError) {}
    func sendControllerBattery(number: UInt8, state: BatteryState, percentage: UInt8) throws(InputError) {}
    func sendControllerTouch(
        number: UInt8, _ type: TouchEventType, pointerID: UInt32, x: Float, y: Float, pressure: Float) throws(InputError) {}
    func sendScroll(clicks: Int8) throws(InputError) {}
    func sendHorizontalScroll(clicks: Int8) throws(InputError) {}
    func sendMouseButton(_ button: MouseButton, pressed: Bool) throws(InputError) { lock.withLock { buttons += 1 } }
    func sendKey(code: Int16, pressed: Bool, modifiers: KeyModifiers, nonNormalized: Bool) throws(InputError) {}
    func sendText(_ text: String) throws(InputError) {}
    func sendServerCommand(_ id: UInt8) throws(InputError) {}
    func sendHighResolutionScroll(amount: Int16) throws(InputError) {}
    func sendHighResolutionHorizontalScroll(amount: Int16) throws(InputError) {}
    func sendMousePosition(x: Int16, y: Int16, referenceWidth: Int16, referenceHeight: Int16) throws(InputError) {}
    func sendMouseMoveAsMousePosition(deltaX: Int16, deltaY: Int16, referenceWidth: Int16, referenceHeight: Int16) throws(InputError) {}
    func sendTouch(
        _ type: TouchEventType, pointerID: UInt32, x: Float, y: Float, pressureOrDistance: Float,
        contactAreaMajor: Float, contactAreaMinor: Float, rotation: UInt16?
    ) throws(InputError) { lock.withLock { touchEvents += 1 } }
    func sendPen(
        _ type: TouchEventType, tool: PenTool, buttons: PenButtons, x: Float, y: Float, pressureOrDistance: Float,
        contactAreaMajor: Float, contactAreaMinor: Float, rotation: UInt16?, tilt: UInt8?) throws(InputError) {}
}

/// What is pressed over the video has the stream's own colour (`OscStyle` of DELOS for Android).
@MainActor
@Suite struct OscStyleTests {
    @Test func aPressedControlHasTheColourOfTheStreamsSide() {
        var appearance = Appearance()
        appearance.palette = .init(rawValue: Palette.allCases.first { $0 != .delos }!.rawValue)!
        appearance.theme = .light
        func pressed(_ stream: PlatformSide?, _ shown: PlatformSide) -> RGBA {
            OscStyle(colors: PlatformSide.overVideo(stream: stream, shown: shown).colors(appearance, dark: true).overVideo, stroke: 1).accent
        }
        let own: [PlatformSide: RGBA] = Dictionary(uniqueKeysWithValues: PlatformSide.allCases.map { side in
            (side, side == .pc ? DelosColors(palette: Palette(appearance.palette), dark: true).accent : side.colors(Appearance(), dark: true).accent)
        })
        for side in PlatformSide.allCases {
            // A shortcut starts a stream whichever side the start screen shows; the settings' preview has no stream
            for shown in PlatformSide.allCases { #expect(pressed(side, shown) == own[side]) }
            #expect(pressed(nil, side) == own[side])
        }
        #expect(Set(own.values.map { "\($0)" }).count == own.count, "each side has its own")
        #expect(own[.pc] != DelosColors(palette: .delos, dark: true).accent)
    }
}

/// DELOS Geranos in a stream: the touches of the video surface, controller 0 at the PC, the Touch tile's rows.
@MainActor
@Suite struct GeranosStreamTests {
    /// A stream with DELOS Geranos on, one point of the surface a tenth of a millimetre.
    private func geranos(haptics: Bool = false, _ change: [SettingKey: StoredSetting] = [:]) async -> (StreamController, TouchSteps, GeranosControls) {
        var values = StreamSettings()
        values.set(.geranos, .bool(true))
        for (key, value) in change { values.set(key, value) }
        let geranos = GeranosControls(values: values)
        geranos.layOut(size: CGSize(width: 1500, height: 700), insets: EdgeInsets(), mmPerPoint: 0.1)
        let steps = TouchSteps()
        let controller = StreamController(
            capabilities: StreamMenuCapabilities(systemKeyboard: true, brightness: true, touchscreen: true, haptics: haptics), geranos: geranos) { steps }
        controller.start(display: DisplayInfo(pixelWidth: 1500, pixelHeight: 700, maxFramesPerSecond: 60))
        for _ in 0..<500 where controller.phase != .streaming { try? await Task.sleep(for: .milliseconds(2)) }
        controller.loaderEnded()
        return (controller, steps, geranos)
    }

    /// Back in a game that ran on, the PC asks for motion while the connection still starts: it has a PlayStation controller, whose map is the touchpad.
    @Test(arguments: [true, false]) func motionAskedForBeforeTheStreamRunsIsNotLost(asked: Bool) async {
        let steps = TouchSteps()
        if asked { steps.early = [.motionEventState(controller: 0, motionType: MotionSensor.gyroscope.rawValue, reportRateHz: 100)] }
        let controller = StreamController { steps }
        controller.start(display: DisplayInfo(pixelWidth: 1500, pixelHeight: 700, maxFramesPerSecond: 60))
        for _ in 0..<500 where controller.phase != .streaming { try? await Task.sleep(for: .milliseconds(2)) }
        controller.loaderEnded()
        controller.input?.setOnScreenControls(ControllerState(buttons: .back))
        #expect(steps.sink.controllers.last?.state.buttons == (asked ? .touchpad : .back))
        await controller.leave(quit: false)
    }

    @Test func geranosTakesEveryFingerAndTheMenusSwipeLetsItGo() async throws {
        let (controller, steps, geranos) = await geranos()
        let area = StreamController.TouchArea(width: 1500, height: 700)
        // The stick appears under a finger on the left; nothing of it is a touch for the PC
        controller.touch(1, .began, at: CGPoint(x: 300, y: 400), area: area, time: 0)
        controller.touch(1, .moved, at: CGPoint(x: 300, y: 300), area: area, time: 0.01)
        let last = try #require(steps.sink.controllers.last)
        #expect(last.number == 0 && last.mask == 1 && last.state.leftStickY > 30000 && steps.sink.touches == 0)
        // With a thumb on the stick a second finger's swipe up is the game's
        func swipe(_ id: Int, x: Double, at time: Double) {
            controller.touch(id, .began, at: CGPoint(x: x, y: 640), area: area, time: time)
            for i in 1...10 { controller.touch(id, .moved, at: CGPoint(x: x, y: 640 - Double(i) * 12), area: area, time: time + Double(i) * 0.01) }
        }
        swipe(2, x: 800, at: 0.02)
        #expect(!controller.menuOpen)
        controller.touch(2, .ended, at: CGPoint(x: 800, y: 520), area: area, time: 0.2)
        controller.touch(1, .ended, at: CGPoint(x: 300, y: 300), area: area, time: 0.2)
        // One finger that starts on the stick is the stick's, however low, and the camera's right of the free middle
        for (id, x) in [(3, 300.0), (4, 1400)] {
            swipe(id, x: x, at: Double(id))
            #expect(!controller.menuOpen, "\(x)")
            controller.touch(id, .ended, at: CGPoint(x: x, y: 520), area: area, time: Double(id) + 0.2)
        }
        // From the free middle it is the menu's from its first point: nothing of it reaches the game
        geranos.release()
        let sent = steps.sink.controllers.count
        swipe(5, x: 700, at: 6)
        #expect(controller.menuOpen && geranos.state == ControllerState())
        #expect(steps.sink.controllers.dropFirst(sent).allSatisfy { $0.state == ControllerState() })
    }

    /// The last gamepad goes in the middle of a game: the PC keeps player 1 until the controls come for it.
    @Test func thePCKeepsPlayerOneWhenTheLastGamepadGoes() async throws {
        let (controller, steps, geranos) = await geranos()
        let input = try #require(controller.input), pad = GCController.withExtendedGamepad()
        input.attach(pad)
        geranos.setGamepads(1)
        #expect(!geranos.visible && steps.sink.controllers.last?.mask == 1)
        let before = steps.sink.controllers.count
        NotificationCenter.default.post(name: .GCControllerDidDisconnect, object: pad)
        geranos.setGamepads(0)
        controller.touch(1, .began, at: CGPoint(x: 300, y: 400), area: .init(width: 1500, height: 700), time: 0)
        let sent = steps.sink.controllers.dropFirst(before)
        #expect(!sent.isEmpty && sent.allSatisfy { $0.number == 0 && $0.mask == 1 })
    }

    @Test func theTouchPageChangesGeranosAtOnceAndKeepsIt() async throws {
        let (controller, steps, geranos) = await geranos()
        var kept: [SettingKey: StoredSetting] = [:]
        controller.saveMenuSettings = { kept.merge($0) { _, new in new } }
        func row(_ key: SettingKey) -> StreamMenuRow? {
            guard case let .rows(rows) = controller.menuContent(.touch) else { return nil }
            return rows.first { $0.id == key.rawValue }
        }
        try #require(row(.geranosLayout)).step?(-1)
        #expect(geranos.settings.kind == .gamepad && kept[.geranosLayout] == .text("gamepad") && row(.geranosCamera) == nil)
        try #require(row(.geranosSize)).set?(120)
        #expect(geranos.settings.size == 1.2 && kept[.geranosSize] == .int(120))
        try #require(row(.geranos)).activate()
        #expect(!controller.touchControlsOn && kept[.geranos] == .bool(false) && row(.geranosLayout) == nil)
        #expect(steps.sink.controllers.last?.mask == 0, "controller 0 left the PC's mask")
    }

    /// A console has no mouse: the camera is no choice there, and what goes with its stick shows whatever an older version stored.
    @Test func aConsolesTouchPageHasNoCamera() async {
        let (controller, _, _) = await geranos([.geranosCamera: .text("mouse"), .geranosLayout: .text("action")])
        func rows() -> [String] {
            guard case let .rows(rows) = controller.menuContent(.touch) else { return [] }
            return rows.map(\.id)
        }
        let camera = SettingKey.geranosCamera.rawValue, zone = SettingKey.geranosDeadZone.rawValue
        #expect(rows().contains(camera) && !rows().contains(zone))
        for variant in Self.consoles {
            controller.menuVariant = variant
            #expect(!rows().contains(camera) && rows().contains(zone), "\(variant)")
        }
    }

    private static var consoles: [StreamMenuVariant] {
        #if DELOS_XBOX
        [.playStation, .xbox]
        #else
        [.playStation]
        #endif
    }

    /// Share takes a screenshot of the running stream only, a PC's or a console's, and not while the menu has the input.
    @Test func shareIsForAnyStreamInPlay() async throws {
        let (controller, _, _) = await geranos()
        var shots = 0
        controller.screenshotOverStream = { shots += 1 }
        let share = try #require(controller.input?.onShare)
        share()
        #expect(shots == 1)
        controller.openMenu()
        share()
        controller.closeMenu()
        #expect(shots == 1)
        share()
        #expect(shots == 2)
        for variant in Self.consoles {
            let steps = TouchSteps(), console = StreamController { steps }
            console.menuVariant = variant
            console.start(display: DisplayInfo(pixelWidth: 1500, pixelHeight: 700, maxFramesPerSecond: 60))
            for _ in 0..<500 where console.input == nil { try? await Task.sleep(for: .milliseconds(2)) }
            console.loaderEnded()
            var taken = 0
            console.screenshotOverStream = { taken += 1 }
            console.input?.onShare?()
            #expect(taken == 1, "\(variant)")
            // Home is the console's own button from the press on, not a PC's Task View after a while
            let pad = GCController.withExtendedGamepad()
            var home = GamepadSnapshot()
            home.home = true
            console.input?.attach(pad)
            console.input?.send(home, from: ObjectIdentifier(pad))
            #expect(steps.sink.controllers.last?.state.buttons == .special, "\(variant)")
        }
    }

    /// The Touch page's vibration rows change the running stream at once, and each keeps its own setting.
    @Test func theTouchPagesVibrationRowsAreTheStreamsOwn() async throws {
        let (pad, _, _) = await geranos()
        guard case let .rows(without) = pad.menuContent(.touch) else { Issue.record("rows"); return }
        #expect(!without.contains { GeranosPrefs.vibrates($0.id) }, "without a motor there are none")
        let (controller, _, geranos) = await geranos(haptics: true)
        func rows() -> [StreamMenuRow] {
            guard case let .rows(rows) = controller.menuContent(.touch) else { return [] }
            return rows
        }
        var strength: Int?, kept: [SettingKey: StoredSetting] = [:]
        controller.rumbleStrengthChosen = { strength = $0 }
        controller.saveMenuSettings = { kept.merge($0) { _, new in new } }
        try #require(rows().first { $0.id == GeranosPrefs.strengthRow }).set?(60)
        #expect(controller.rumbleConfiguration.deviceStrength == 60 && strength == 60)
        try #require(rows().first { $0.id == SettingKey.geranosRumble.rawValue }).activate()
        #expect(kept[.geranosRumble] == .bool(false) && !geranos.values.bool(.geranosRumble))
        #expect(!rows().contains { GeranosPrefs.places[$0.id] != nil })
        #expect(MenuPage.touchRumble.parent == .touch && controller.menuContent(.touchRumble).ids == controller.menuContent(.rumble).ids)
    }
}
