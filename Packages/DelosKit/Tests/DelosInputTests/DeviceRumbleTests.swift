import DelosCore
import GameController
import Testing
@testable import DelosInput

/// What this device plays of player 1's rumble (`ControllerHandlerRumbleTest` of DELOS for Android).
@Suite struct DeviceRumbleTests {
    private func configuration(enabled: Bool = true, fallback: Bool = false) -> RumbleConfiguration {
        var configuration = RumbleConfiguration()
        (configuration.enabled, configuration.device) = (enabled, fallback ? .fallback : .off)
        return configuration
    }

    private func held(pad: Bool = false, rumbles: Bool = false) -> DeviceRumble {
        var rumble = DeviceRumble()
        (rumble.low, rumble.high, rumble.hasPad, rumble.padRumbles) = (0x8000, 0x1000, pad, rumbles)
        return rumble
    }

    private func next(_ rumble: inout DeviceRumble, _ configuration: RumbleConfiguration, _ touch: Bool) -> [UInt16]? {
        rumble.next(configuration, touch: touch).map { [$0.low, $0.high] }
    }

    @Test func touchPlayRumblesOnTheDeviceAndTheSwitchEndsWhatTheGameHolds() {
        var rumble = held()
        #expect(next(&rumble, configuration(), true) == [0x8000, 0x1000])
        #expect(next(&rumble, configuration(), false) == [0, 0])
        #expect(next(&rumble, configuration(), false) == nil, "once")
        #expect(next(&rumble, configuration(), true) == [0x8000, 0x1000], "and back")
        #expect(next(&rumble, configuration(enabled: false), true) == [0, 0], "with Gamepad rumble off nothing vibrates")
    }

    @Test func theTouchSwitchCountsAlsoWhereAGamepadsRumbleMayPlayHere() {
        var rumble = held()
        #expect(next(&rumble, configuration(fallback: true), false) == nil)
    }

    @Test func aGamepadThatTakesOverEndsTheTouchRumble() {
        var rumble = held()
        _ = rumble.next(configuration(), touch: true)
        (rumble.hasPad, rumble.padRumbles) = (true, true)
        #expect(next(&rumble, configuration(), true) == [0, 0])
    }

    @Test func aGamepadWithoutMotorsMayRumbleHere() {
        var rumble = held(pad: true)
        #expect(next(&rumble, configuration(), true) == nil)
        #expect(next(&rumble, configuration(fallback: true), true) == [0x8000, 0x1000])
        var own = held(pad: true, rumbles: true)
        #expect(next(&own, configuration(fallback: true), true) == nil)
    }

    /// Without a gamepad only the touch controls let the game vibrate this device; the fallback is for a gamepad without motors.
    @Test func withNeitherAGamepadNorTheTouchControlsNothingVibrates() {
        var rumble = held()
        #expect(next(&rumble, configuration(fallback: true), false) == nil)
        _ = next(&rumble, configuration(fallback: true), true)
        #expect(next(&rumble, configuration(fallback: true), false) == [0, 0], "turned off, it ends")
    }

    /// The menu mutes this device; what the game holds then, and what it ended meanwhile, counts once the menu is closed.
    @MainActor @Test func aRumbleHeldAcrossTheMenuFollowsItsRows() {
        let input = GameInput(sink: NoSink()) {}
        input.start()
        defer { input.stop() }
        var played: [[UInt16]] = []
        input.playOnDevice = { played.append([$0, $1]) }
        input.onScreenRumble = true
        input.setOnScreenControls(ControllerState())
        input.rumble(controller: 0, low: 500, high: 900)
        #expect(played == [[500, 900]])
        input.paused = true
        input.paused = false
        #expect(played == [[500, 900], [500, 900]], "the host sends a held level once")
        input.paused = true
        input.onScreenRumble = false
        input.paused = false
        #expect(played.count == 2, "switched off in the menu")
        input.onScreenRumble = true
        input.paused = true
        input.rumble(controller: 0, low: 0, high: 0)
        played = []
        input.paused = false
        input.rumbleConfiguration.deviceStrength = 60
        #expect(played.isEmpty, "the game ended it behind the menu")
        input.paused = true
        input.rumble(controller: 0, low: 300, high: 300)
        input.paused = false
        #expect(played == [[300, 300]], "and one that began there")
        input.paused = true
        input.forgetRumble()
        input.paused = false
        #expect(played.count == 1, "a session that was away starts without one")
    }

    /// The gamepads' own motors as well: the host sends a held level once.
    @MainActor @Test func aRumbleHeldAcrossTheMenuGoesOnInTheGamepad() throws {
        let input = GameInput(sink: NoSink()) {}, pad = GCController.withExtendedGamepad(), motor = Motor()
        input.start()
        defer { input.stop() }
        input.attach(pad)
        let haptics = try #require(input.haptics(of: ObjectIdentifier(pad)))
        haptics.outputs = { _ in motor }
        // Player 1 may be a gamepad of this Mac
        for number in UInt16(0)..<4 { input.rumble(controller: number, low: 0x4000, high: 0x4000) }
        #expect(haptics.amplitude > 0)
        input.paused = true
        #expect(haptics.amplitude == 0)
        input.rumbleConfiguration.controllerIntensity = 50
        #expect(haptics.amplitude == 0, "the menu's rows do not start it")
        input.paused = false
        let held = haptics.amplitude
        #expect(held > 0)
        input.paused = true
        for number in UInt16(0)..<4 { input.rumble(controller: number, low: 0, high: 0) }
        input.paused = false
        #expect(haptics.amplitude == 0, "the game ended it behind the menu")
        input.paused = true
        for number in UInt16(0)..<4 { input.rumble(controller: number, low: 0x4000, high: 0x4000) }
        #expect(haptics.amplitude == 0)
        input.paused = false
        #expect(haptics.amplitude == held, "and one that began there")
        input.paused = true
        input.forgetRumble()
        input.paused = false
        #expect(haptics.amplitude == 0, "a session that was away starts without one")
    }

    private final class Motor: HapticMotorOutput {
        var interrupted: (@MainActor () -> Void)?
        func set(amplitude: Int, pulseMilliseconds: Double, sharpness: Float?) throws {}
        func stop() throws {}
    }
}

private final class NoSink: StreamInputSink {
    func sendControllerArrival(
        number: UInt8, activeGamepadMask: UInt16, type: ControllerType, supportedButtons: ControllerButtons,
        capabilities: ControllerCapabilities
    ) throws(InputError) {}
    func sendController(number: UInt8, activeGamepadMask: UInt16, state: ControllerState) throws(InputError) {}
    func sendMouseMove(deltaX: Int16, deltaY: Int16) throws(InputError) {}
    func sendControllerMotion(number: UInt8, sensor: MotionSensor, x: Float, y: Float, z: Float) throws(InputError) {}
    func sendControllerBattery(number: UInt8, state: BatteryState, percentage: UInt8) throws(InputError) {}
    func sendControllerTouch(
        number: UInt8, _ type: TouchEventType, pointerID: UInt32, x: Float, y: Float, pressure: Float) throws(InputError) {}
    func sendScroll(clicks: Int8) throws(InputError) {}
    func sendHorizontalScroll(clicks: Int8) throws(InputError) {}
    func sendMouseButton(_ button: MouseButton, pressed: Bool) throws(InputError) {}
    func sendKey(code: Int16, pressed: Bool, modifiers: KeyModifiers, nonNormalized: Bool) throws(InputError) {}
    func sendText(_ text: String) throws(InputError) {}
    func sendServerCommand(_ id: UInt8) throws(InputError) {}
    func sendHighResolutionScroll(amount: Int16) throws(InputError) {}
    func sendHighResolutionHorizontalScroll(amount: Int16) throws(InputError) {}
    func sendMousePosition(x: Int16, y: Int16, referenceWidth: Int16, referenceHeight: Int16) throws(InputError) {}
    func sendMouseMoveAsMousePosition(deltaX: Int16, deltaY: Int16, referenceWidth: Int16, referenceHeight: Int16) throws(InputError) {}
    func sendTouch(
        _ type: TouchEventType, pointerID: UInt32, x: Float, y: Float, pressureOrDistance: Float,
        contactAreaMajor: Float, contactAreaMinor: Float, rotation: UInt16?) throws(InputError) {}
    func sendPen(
        _ type: TouchEventType, tool: PenTool, buttons: PenButtons, x: Float, y: Float, pressureOrDistance: Float,
        contactAreaMajor: Float, contactAreaMinor: Float, rotation: UInt16?, tilt: UInt8?) throws(InputError) {}
}
