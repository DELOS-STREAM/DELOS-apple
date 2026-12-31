import DelosCore
import Foundation
import GameController
import Testing
@testable import DelosInput

/// Records the controller states that reach the PC.
private final class ControllerSink: StreamInputSink, @unchecked Sendable {
    struct Sent: Equatable {
        let number: UInt8
        let mask: UInt16
        let state: ControllerState
    }

    private let lock = NSLock()
    private var states: [Sent] = []

    var sent: [Sent] { lock.withLock { states } }

    func sendControllerArrival(
        number: UInt8, activeGamepadMask: UInt16, type: ControllerType, supportedButtons: ControllerButtons,
        capabilities: ControllerCapabilities
    ) throws(InputError) {}
    func sendController(number: UInt8, activeGamepadMask: UInt16, state: ControllerState) throws(InputError) {
        lock.withLock { states.append(Sent(number: number, mask: activeGamepadMask, state: state)) }
    }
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

/// The on-screen controls as controller 0 (`defaultContext` of DELOS for Android's `ControllerHandler`).
@MainActor
@Suite struct OnScreenControlsInputTests {
    @Test func theControlsAloneAreTheirOwnStateAndJoinAControllerZero() {
        let osc = ControllerState(buttons: [.a, .leftShoulder], leftTrigger: 0xFF, leftStickX: 32766, leftStickY: -12000)
        // The fusion of a player's controllers (`GamepadMapping.fuse`) takes them in as one more source
        #expect(GamepadMapping.fuse([osc]) == osc)
        let fused = GamepadMapping.fuse([ControllerState(buttons: .b, leftStickX: 100), osc])
        #expect(fused.buttons == [.a, .b, .leftShoulder] && fused.leftStickX == 32766 && fused.leftTrigger == 0xFF)
    }

    @Test func theControlsAreControllerZeroWhileTheyAreOn() {
        let sink = ControllerSink()
        let input = GameInput(sink: sink) {}
        input.start()
        defer { input.stop() }
        // A physical controller of this Mac would take number 0 too; the test needs none
        guard sink.sent.isEmpty else { return }
        input.setOnScreenControls(ControllerState())
        input.setOnScreenControls(ControllerState(buttons: .a, rightTrigger: 0xFF))
        #expect(sink.sent.last == .init(number: 0, mask: 1, state: ControllerState(buttons: .a, rightTrigger: 0xFF)))
        // The menu opens: what the controls held is let go at the PC, and nothing is sent while it is open
        input.paused = true
        #expect(sink.sent.last == .init(number: 0, mask: 1, state: ControllerState()))
        let count = sink.sent.count
        input.setOnScreenControls(ControllerState(buttons: .b))
        #expect(sink.sent.count == count)
        input.paused = false
        // Off: controller 0 leaves the mask
        input.setOnScreenControls(nil)
        #expect(sink.sent.last == .init(number: 0, mask: 0, state: ControllerState()))
        let off = sink.sent.count
        input.setOnScreenControls(nil)
        #expect(sink.sent.count == off, "off twice sends nothing more")
    }

    /// A gamepad takes player 1 over from the controls and gives him back: the PC neither loses nor doubles him (`TouchControlsPlayerTest`).
    @Test func aGamepadTakesPlayerOneOverAndGivesHimBack() {
        let sink = ControllerSink()
        let input = GameInput(sink: sink) {}
        input.start()
        defer { input.stop() }
        guard sink.sent.isEmpty else { return }
        input.onScreenFollows = true
        input.setOnScreenControls(ControllerState(buttons: .a))
        let pad = GCController.withExtendedGamepad(), second = GCController.withExtendedGamepad()
        input.attach(pad)
        input.setOnScreenControls(ControllerState())
        input.setOnScreenControls(nil)
        NotificationCenter.default.post(name: .GCControllerDidDisconnect, object: pad)
        input.setOnScreenControls(ControllerState(buttons: .b))
        #expect(sink.sent.allSatisfy { $0.number == 0 && $0.mask == 1 } && sink.sent.last?.state.buttons == .b)
        // Where another gamepad plays on, player 1's place is free
        input.attach(pad)
        input.setOnScreenControls(nil)
        input.attach(second)
        NotificationCenter.default.post(name: .GCControllerDidDisconnect, object: pad)
        #expect(sink.sent.last?.mask == 2)
        // Without the controls the last gamepad is gone for the PC as ever
        input.onScreenFollows = false
        NotificationCenter.default.post(name: .GCControllerDidDisconnect, object: second)
        #expect(sink.sent.last?.mask == 0)
    }

    /// The PC keeps the PlayStation controller it made for player 1 while the controls play on for the one that left: their Select opens the map there too.
    @Test func theControlsPlayOnWithTheControllerThePCHas() {
        let sink = ControllerSink()
        let input = GameInput(sink: sink) {}
        input.start()
        defer { input.stop() }
        guard sink.sent.isEmpty else { return }
        func select() -> ControllerButtons? {
            input.setOnScreenControls(ControllerState(buttons: .back))
            defer { input.setOnScreenControls(ControllerState()) }
            return sink.sent.last?.state.buttons
        }
        let pad = GCController.withExtendedGamepad(), second = GCController.withExtendedGamepad()
        input.onScreenFollows = true
        input.attach(pad)
        input.usePad(ObjectIdentifier(pad), as: .playStation)
        input.motionEventState(controller: 0, motionType: MotionSensor.gyroscope.rawValue, reportRateHz: 100)
        NotificationCenter.default.post(name: .GCControllerDidDisconnect, object: pad)
        #expect(select() == .touchpad)
        // A gamepad without motion that takes over plays the same controller
        input.attach(second)
        input.setOnScreenControls(nil)
        var pressed = GamepadSnapshot()
        pressed.options = true
        input.send(pressed, from: ObjectIdentifier(second))
        #expect(sink.sent.last?.state.buttons == .touchpad)
        // Once nobody played, the PC makes a new one
        input.onScreenFollows = false
        NotificationCenter.default.post(name: .GCControllerDidDisconnect, object: second)
        #expect(sink.sent.last?.mask == 0 && select() == .back)
        // The Switch controller made for a Nintendo pad has no touchpad, whoever plays it, and is gone with the player as well
        input.setOnScreenControls(nil)
        for type in [ControllerType.nintendo, .playStation] {
            let pad = GCController.withExtendedGamepad()
            input.onScreenFollows = true
            input.attach(pad)
            input.usePad(ObjectIdentifier(pad), as: type)
            input.motionEventState(controller: 0, motionType: MotionSensor.gyroscope.rawValue, reportRateHz: 100)
            NotificationCenter.default.post(name: .GCControllerDidDisconnect, object: pad)
            #expect(select() == (type == .nintendo ? .back : .touchpad))
            input.onScreenFollows = false
            input.setOnScreenControls(nil)
            #expect(sink.sent.last?.mask == 0)
        }
    }

    /// What the PC made for a gamepad that came and went with the stream menu open says nothing about the next one.
    @Test func aGamepadThatCameAndWentInTheMenuLeavesNothingBehind() {
        let sink = ControllerSink()
        let input = GameInput(sink: sink) {}
        input.start()
        defer { input.stop() }
        guard sink.sent.isEmpty else { return }
        let first = GCController.withExtendedGamepad(), second = GCController.withExtendedGamepad(), third = GCController.withExtendedGamepad()
        input.attach(first)
        input.paused = true
        input.attach(second)
        input.motionEventState(controller: 1, motionType: MotionSensor.gyroscope.rawValue, reportRateHz: 100)
        NotificationCenter.default.post(name: .GCControllerDidDisconnect, object: second)
        input.paused = false
        input.attach(third)
        var pressed = GamepadSnapshot()
        pressed.options = true
        input.send(pressed, from: ObjectIdentifier(third))
        #expect(sink.sent.last?.number == 1 && sink.sent.last?.state.buttons == .back)
    }

    /// The PC removes the controller a packet is about: another one's leaving the menu's player 1 is not his.
    @Test func controlsSwitchedOffInTheMenuLeaveThoughAnotherGamepadWentToo() {
        let sink = ControllerSink()
        let input = GameInput(sink: sink) {}
        input.start()
        defer { input.stop() }
        guard sink.sent.isEmpty else { return }
        let first = GCController.withExtendedGamepad(), second = GCController.withExtendedGamepad()
        input.onScreenFollows = true
        input.attach(first)
        input.attach(second)
        input.setOnScreenControls(ControllerState())
        NotificationCenter.default.post(name: .GCControllerDidDisconnect, object: first)
        input.paused = true
        input.onScreenFollows = false
        input.setOnScreenControls(nil)
        NotificationCenter.default.post(name: .GCControllerDidDisconnect, object: second)
        input.paused = false
        #expect(sink.sent.contains { $0.number == 0 && $0.mask & 1 == 0 })
    }

    /// Back in a game that ran on, the PC asks for the motion of the controller it kept before the gamepad is there: a Nintendo one's has no touchpad,
    /// any other one's is a PlayStation controller.
    @Test(arguments: [ControllerType.nintendo, .xbox]) func motionAskedForBeforeTheGamepadIsThere(type: ControllerType) {
        let sink = ControllerSink()
        let input = GameInput(sink: sink) {}
        input.start()
        defer { input.stop() }
        guard sink.sent.isEmpty else { return }
        input.motionEventState(controller: 0, motionType: MotionSensor.gyroscope.rawValue, reportRateHz: 100)
        let pad = GCController.withExtendedGamepad()
        input.attach(pad)
        input.usePad(ObjectIdentifier(pad), as: type)
        var pressed = GamepadSnapshot()
        pressed.options = true
        input.send(pressed, from: ObjectIdentifier(pad))
        #expect(sink.sent.last?.state.buttons == (type == .nintendo ? .back : .touchpad))
    }

    /// Switched off in the stream menu, whose input is paused, they are gone at the PC as soon as it closes.
    @Test func controlsSwitchedOffInTheMenuLeaveThePC() {
        let sink = ControllerSink()
        let input = GameInput(sink: sink) {}
        input.start()
        defer { input.stop() }
        guard sink.sent.isEmpty else { return }
        input.onScreenFollows = true
        input.setOnScreenControls(ControllerState())
        input.paused = true
        input.onScreenFollows = false
        input.setOnScreenControls(nil)
        #expect(sink.sent.last?.mask == 1)
        input.paused = false
        #expect(sink.sent.last?.mask == 0)
        let count = sink.sent.count
        input.paused = true
        input.paused = false
        #expect(sink.sent.count == count, "once")
    }
}
