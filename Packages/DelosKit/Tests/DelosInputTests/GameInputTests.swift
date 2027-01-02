import DelosCore
import Foundation
import GameController
import Testing
@testable import DelosInput

/// Everything that reaches the PC, in order.
private final class EventSink: StreamInputSink, @unchecked Sendable {
    enum Sent: Equatable {
        case arrival(number: UInt8, mask: UInt16, type: ControllerType, capabilities: ControllerCapabilities)
        case state(number: UInt8, mask: UInt16, ControllerState)
        case motion(number: UInt8, MotionSensor)
        case battery(number: UInt8, BatteryState, UInt8)
        case touch(number: UInt8, TouchEventType, pointer: UInt32)
        case mouseMove(Int16, Int16)
        case mouseButton(MouseButton, Bool)
        case key(Int16, Bool, KeyModifiers)
        case scroll(Int8)
        case horizontalScroll(Int8)
        case highResolutionScroll(Int16)
        case highResolutionHorizontalScroll(Int16)
        case mousePosition(Int16, Int16, Int16, Int16)
        case mouseMoveAsPosition(Int16, Int16, Int16, Int16)
    }

    private let lock = NSLock()
    private var log: [Sent] = []
    var refusesTouch = false

    var sent: [Sent] { lock.withLock { log } }
    func clear() { lock.withLock { log.removeAll() } }
    private func add(_ event: Sent) { lock.withLock { log.append(event) } }

    var states: [ControllerState] {
        sent.compactMap { if case let .state(_, _, state) = $0 { state } else { nil } }
    }
    var keys: [(code: Int16, pressed: Bool, modifiers: KeyModifiers)] {
        sent.compactMap { if case let .key(code, pressed, modifiers) = $0 { (code, pressed, modifiers) } else { nil } }
    }

    func sendControllerArrival(
        number: UInt8, activeGamepadMask: UInt16, type: ControllerType, supportedButtons: ControllerButtons,
        capabilities: ControllerCapabilities
    ) throws(InputError) {
        add(.arrival(number: number, mask: activeGamepadMask, type: type, capabilities: capabilities))
    }
    func sendController(number: UInt8, activeGamepadMask: UInt16, state: ControllerState) throws(InputError) {
        add(.state(number: number, mask: activeGamepadMask, state))
    }
    func sendControllerMotion(number: UInt8, sensor: MotionSensor, x: Float, y: Float, z: Float) throws(InputError) {
        add(.motion(number: number, sensor))
    }
    func sendControllerBattery(number: UInt8, state: BatteryState, percentage: UInt8) throws(InputError) {
        add(.battery(number: number, state, percentage))
    }
    func sendControllerTouch(
        number: UInt8, _ type: TouchEventType, pointerID: UInt32, x: Float, y: Float, pressure: Float
    ) throws(InputError) {
        if refusesTouch { throw .unsupportedByHost }
        add(.touch(number: number, type, pointer: pointerID))
    }
    func sendMouseMove(deltaX: Int16, deltaY: Int16) throws(InputError) { add(.mouseMove(deltaX, deltaY)) }
    func sendMouseButton(_ button: MouseButton, pressed: Bool) throws(InputError) { add(.mouseButton(button, pressed)) }
    func sendKey(code: Int16, pressed: Bool, modifiers: KeyModifiers, nonNormalized: Bool) throws(InputError) {
        add(.key(code, pressed, modifiers))
    }
    func sendText(_ text: String) throws(InputError) {}
    func sendServerCommand(_ id: UInt8) throws(InputError) {}
    func sendScroll(clicks: Int8) throws(InputError) { add(.scroll(clicks)) }
    func sendHorizontalScroll(clicks: Int8) throws(InputError) { add(.horizontalScroll(clicks)) }
    func sendHighResolutionScroll(amount: Int16) throws(InputError) { add(.highResolutionScroll(amount)) }
    func sendHighResolutionHorizontalScroll(amount: Int16) throws(InputError) { add(.highResolutionHorizontalScroll(amount)) }
    func sendMousePosition(x: Int16, y: Int16, referenceWidth: Int16, referenceHeight: Int16) throws(InputError) {
        add(.mousePosition(x, y, referenceWidth, referenceHeight))
    }
    func sendMouseMoveAsMousePosition(deltaX: Int16, deltaY: Int16, referenceWidth: Int16, referenceHeight: Int16) throws(InputError) {
        add(.mouseMoveAsPosition(deltaX, deltaY, referenceWidth, referenceHeight))
    }
    func sendTouch(
        _ type: TouchEventType, pointerID: UInt32, x: Float, y: Float, pressureOrDistance: Float,
        contactAreaMajor: Float, contactAreaMinor: Float, rotation: UInt16?) throws(InputError) {}
    func sendPen(
        _ type: TouchEventType, tool: PenTool, buttons: PenButtons, x: Float, y: Float, pressureOrDistance: Float,
        contactAreaMajor: Float, contactAreaMinor: Float, rotation: UInt16?, tilt: UInt8?) throws(InputError) {}
}

private func vk(_ usage: Int) -> Int16 { KeyboardMapping.keyCode(KeyboardMapping.virtualKey(hidUsage: usage)!) }

/// The clock the input reads and the events it reported.
@MainActor
private final class Record {
    var now: Int64 = 0
    var events: [GameInput.Event] = []
}

@MainActor
@Suite struct GameInputKeyboardTests {
    @Test func keyboardDisconnectReleasesKeysAndForgetsTheChord() {
        let sink = EventSink()
        let input = GameInput(sink: sink) {}
        input.start()
        defer { input.stop() }
        input.key(0xE0, pressed: true)
        input.key(0x04, pressed: true)
        sink.clear()
        NotificationCenter.default.post(name: .GCKeyboardDidDisconnect, object: nil)
        #expect(sink.keys.map(\.code) == [vk(0x04), vk(0xE0)])
        #expect(sink.keys.allSatisfy { !$0.pressed && $0.modifiers.isEmpty })
        sink.clear()
        input.key(0x04, pressed: true)
        #expect(sink.keys.count == 1 && sink.keys[0].modifiers.isEmpty)
    }

    @Test func mouseDisconnectReleasesHeldButtons() {
        let sink = EventSink()
        let input = GameInput(sink: sink) {}
        input.start()
        defer { input.stop() }
        input.mouseButton(.left, pressed: true)
        input.mouseButton(.right, pressed: true)
        sink.clear()
        NotificationCenter.default.post(name: .GCMouseDidDisconnect, object: nil)
        #expect(sink.sent.count == 2)
        #expect(sink.sent.contains(.mouseButton(.left, false)))
        #expect(sink.sent.contains(.mouseButton(.right, false)))
        sink.clear()
        input.mouseButton(.left, pressed: false)
        #expect(sink.sent.isEmpty)
    }

    @Test func stoppingCancelsTheDelayedInputGrab() throws {
        let sink = EventSink()
        let input = GameInput(sink: sink) {}
        let record = Record()
        input.onEvent = { record.events.append($0) }
        for usage in [0xE0, 0xE2, 0xE1, 0x1D] { input.key(usage, pressed: true) }
        for usage in [0x1D, 0xE0, 0xE2, 0xE1] { input.key(usage, pressed: false) }
        let pending = try #require(input.inputGrabTask)
        input.stop()
        #expect(pending.isCancelled)
        #expect(input.inputGrabTask == nil)
        #expect(input.inputGrabbed)
        #expect(record.events.isEmpty)
    }

    @Test func focusLossReleasesEveryHeldKeyLastPressedFirst() {
        let sink = EventSink()
        let input = GameInput(sink: sink) {}
        for usage in [0xE0, 0x04, 0x05] { input.key(usage, pressed: true) }
        sink.clear()
        input.releaseKeys()
        #expect(sink.keys.map(\.code) == [vk(0x05), vk(0x04), vk(0xE0)])
        #expect(sink.keys.allSatisfy { !$0.pressed && $0.modifiers.isEmpty })
        // Their releases afterwards send nothing, and nothing held sends nothing
        sink.clear()
        input.key(0x04, pressed: false)
        input.releaseKeys()
        #expect(sink.sent.isEmpty)
    }

    @Test func theRightAltIsTheWindowsKeyWhenOn() {
        let sink = EventSink()
        var options = ControllerOptions()
        options.rightAltAsMeta = true
        let input = GameInput(sink: sink, options: options) {}
        input.key(0xE6, pressed: true)
        #expect(sink.keys.first! == (KeyboardMapping.keyCode(0x5B), true, KeyModifiers.meta))
        input.key(0xE6, pressed: false)
        #expect(sink.keys.last!.code == KeyboardMapping.keyCode(0x5B) && !sink.keys.last!.pressed)
    }

    @Test func ctrlAltShiftZReleasesTheInputAndQAsksToQuit() async throws {
        let sink = EventSink()
        let record = Record()
        let input = GameInput(sink: sink) {}
        input.onEvent = { record.events.append($0) }
        for usage in [0xE0, 0xE2, 0xE1, 0x1D] { input.key(usage, pressed: true) }
        for usage in [0x1D, 0xE0, 0xE2, 0xE1] { input.key(usage, pressed: false) }
        #expect(!sink.keys.contains { $0.code == vk(0x1D) }, "the Z never reached the PC")
        #expect(input.inputGrabbed, "the grab goes off a moment later")
        try await Task.sleep(for: .milliseconds(400))
        #expect(!input.inputGrabbed && record.events == [.keyCombo(.toggleInputGrab)])
        // Released, keys stay with the system
        sink.clear()
        input.key(0x04, pressed: true)
        input.key(0x04, pressed: false)
        #expect(sink.sent.isEmpty)
        // Q still works, and C grabs the input again
        for usage in [0xE0, 0xE2, 0xE1, 0x14] { input.key(usage, pressed: true) }
        for usage in [0x14, 0xE0, 0xE2, 0xE1] { input.key(usage, pressed: false) }
        for usage in [0xE0, 0xE2, 0xE1, 0x06] { input.key(usage, pressed: true) }
        for usage in [0x06, 0xE0, 0xE2, 0xE1] { input.key(usage, pressed: false) }
        #expect(record.events.suffix(2) == [.keyCombo(.quit), .keyCombo(.toggleLocalCursor)])
        #expect(input.inputGrabbed)
    }

    @Test func aKeyHeldWhenTheGrabGoesOffIsStillReleasedAtThePC() async throws {
        let sink = EventSink()
        let input = GameInput(sink: sink) {}
        input.key(0x04, pressed: true)
        for usage in [0xE0, 0xE2, 0xE1, 0x1D] { input.key(usage, pressed: true) }
        for usage in [0x1D, 0xE0, 0xE2, 0xE1] { input.key(usage, pressed: false) }
        try await Task.sleep(for: .milliseconds(400))
        #expect(!input.inputGrabbed)
        input.key(0x04, pressed: false)
        #expect(sink.keys.last! == (vk(0x04), false, []))
    }

    @Test func recordedKeysOpenTheMenuOnTheLastReleaseAndKeepTheCompletingKey() {
        let sink = EventSink()
        var opened = 0
        let input = GameInput(sink: sink, menuButtons: [.key(0xE4), .key(0x3A)]) { opened += 1 }
        input.key(0xE4, pressed: true)
        input.key(0x3A, pressed: true)
        #expect(sink.keys.map(\.code) == [vk(0xE4)], "F1 completed it and stays off the PC")
        input.key(0x3A, pressed: false)
        #expect(opened == 0)
        input.key(0xE4, pressed: false)
        #expect(opened == 1)
        #expect(sink.keys.map(\.pressed) == [true, false], "right Control got its release")
    }

    /// The stream menu takes the input (DelosStreamActivity.releaseHeldInput of DELOS for Android, StreamInput.menuChanged of
    /// DELOS for Linux): held keys and mouse buttons are let go on the PC as it opens, once.
    @Test func theMenuTakingTheInputLetsGoOfHeldKeysAndMouseButtons() {
        let sink = EventSink()
        let input = GameInput(sink: sink, menuButtons: []) {}
        input.key(0x04, pressed: true)
        input.mouseButton(.left, pressed: true)
        sink.clear()
        input.paused = true
        #expect(sink.keys.map(\.pressed) == [false])
        #expect(sink.sent.contains(.mouseButton(.left, false)))
        sink.clear()
        // The releases that come later belong to the menu: nothing more reaches the PC, and closing the menu sends nothing
        input.key(0x04, pressed: false)
        input.mouseButton(.left, pressed: false)
        input.paused = false
        #expect(sink.keys.isEmpty)
        #expect(!sink.sent.contains(.mouseButton(.left, false)))
    }

    @Test func recordedKeysUseTheToggleCallbackEvenWhilePaused() {
        let input = GameInput(sink: EventSink(), menuButtons: [.key(0x3A)]) {
            Issue.record("The shortcut must not use the open-only callback")
        }
        var toggles = 0
        input.onMenuShortcut = { toggles += 1 }
        input.paused = true
        input.key(0x3A, pressed: true)
        input.key(0x3A, pressed: false)
        #expect(toggles == 1)
    }
}

// MARK: - Controllers

@MainActor
@Suite struct GameInputControllerTests {
    @Test func controllerDisconnectReleasesOnlyItsEmulatedMouseButtons() {
        let sink = EventSink()
        let record = Record()
        var options = ControllerOptions()
        options.motionSensors = false
        let input = GameInput(sink: sink, options: options) {}
        input.start()
        defer { input.stop() }
        input.clock = { record.now }
        let pad = GCController.withExtendedGamepad()
        input.attach(pad)
        let id = ObjectIdentifier(pad)
        input.send(snapshot { $0.menu = true }, from: id)
        record.now = 800
        input.send(GamepadSnapshot(), from: id)
        input.mouseButton(.middle, pressed: true)
        input.send(snapshot { $0.a = true; $0.b = true }, from: id)
        sink.clear()
        NotificationCenter.default.post(name: .GCControllerDidDisconnect, object: pad)
        #expect(sink.sent.contains(.mouseButton(.left, false)))
        #expect(sink.sent.contains(.mouseButton(.right, false)))
        #expect(!sink.sent.contains(.mouseButton(.middle, false)))
    }

    @Test func turningTheMouseEmulationOffReleasesTheClicksItHolds() {
        let sink = EventSink()
        let record = Record()
        var options = ControllerOptions()
        options.motionSensors = false
        let input = GameInput(sink: sink, options: options) {}
        input.clock = { record.now }
        input.onEvent = { record.events.append($0) }
        let pad = GCController.withExtendedGamepad()
        input.attach(pad)
        let id = ObjectIdentifier(pad)
        input.send(snapshot { $0.menu = true }, from: id)
        record.now = 800
        input.send(GamepadSnapshot(), from: id)
        input.mouseButton(.middle, pressed: true)
        input.send(snapshot { $0.a = true; $0.b = true }, from: id)
        // A second long Start with A and B still down
        record.now = 2000
        input.send(snapshot { $0.a = true; $0.b = true; $0.menu = true }, from: id)
        sink.clear()
        record.now = 2800
        input.send(snapshot { $0.a = true; $0.b = true }, from: id)
        #expect(record.events == [.mouseEmulation(on: true), .mouseEmulation(on: false)])
        #expect(sink.sent.contains(.mouseButton(.left, false)))
        #expect(sink.sent.contains(.mouseButton(.right, false)))
        #expect(!sink.sent.contains(.mouseButton(.middle, false)), "a real mouse's button stays held")
    }

    private func snapshot(_ change: (inout GamepadSnapshot) -> Void) -> GamepadSnapshot {
        var pad = GamepadSnapshot()
        change(&pad)
        return pad
    }

    /// One controller on a PC stream; not [home]: on a console.
    private func stream(home: Bool = true, own: Set<ShortcutButton> = []) -> (input: GameInput, sink: EventSink, id: ObjectIdentifier, record: Record) {
        let sink = EventSink(), record = Record()
        var options = ControllerOptions()
        options.motionSensors = false
        options.pcHost = home
        let input = GameInput(sink: sink, menuButtons: own, options: options) {}
        input.clock = { record.now }
        let pad = GCController.withExtendedGamepad()
        input.attach(pad)
        input.send(GamepadSnapshot(), from: ObjectIdentifier(pad))
        sink.clear()
        return (input, sink, ObjectIdentifier(pad), record)
    }

    /// Select + Start open the menu whatever the player set, and the PC keeps nothing pressed, gets no Guide and no Task View from them.
    @Test(arguments: [[], [.paddle1], [.start]] as [Set<ShortcutButton>])
    func selectAndStartOpenTheMenuAndLeaveNothingBehind(own: Set<ShortcutButton>) async throws {
        for selectFirst in [true, false] {
            let (input, sink, id, _) = stream(own: own)
            var opened = 0
            input.onMenuShortcut = { opened += 1 }
            input.send(snapshot { if selectFirst { $0.options = true } else { $0.menu = true } }, from: id)
            input.send(snapshot { $0.options = true; $0.menu = true }, from: id)
            input.send(snapshot { if selectFirst { $0.menu = true } else { $0.options = true } }, from: id)
            #expect(opened == 0)
            input.send(GamepadSnapshot(), from: id)
            #expect(opened == 1)
            #expect(sink.states.last?.buttons == [])
            try await Task.sleep(for: .milliseconds(HomeGesture.holdMilliseconds + 150))
            #expect(sink.keys.isEmpty)
            #expect(!sink.states.contains { $0.buttons.contains(.special) })
        }
    }

    /// Options is the game's left menu button however long it is held, also for a profile that had "Back as Guide and Task View" on.
    @Test func selectIsAlwaysSelect() async throws {
        let (input, sink, id, record) = stream()
        input.send(snapshot { $0.options = true }, from: id)
        #expect(sink.states.last?.buttons == .back)
        record.now = 1000
        try await Task.sleep(for: Self.holdAndMore)
        #expect(sink.states.last?.buttons == .back && sink.keys.isEmpty)
        input.send(GamepadSnapshot(), from: id)
        #expect(sink.states.last?.buttons == [])
        #expect(!sink.states.contains { $0.buttons.contains(.special) })
    }

    private static let holdAndMore = Duration.milliseconds(HomeGesture.holdMilliseconds + 150)

    /// Home on a PC stream: a short press is a Guide pulse, sent at the release; held it is Task View, and no Guide follows.
    @Test func homeIsGuideByAShortPressAndTaskViewByAHold() async throws {
        let (input, sink, id, record) = stream()
        var released = 0
        input.onGuideReleased = { released += 1 }
        input.send(snapshot { $0.home = true }, from: id)
        #expect(!sink.states.contains { $0.buttons != [] }, "not decided yet")
        record.now = 100
        input.send(GamepadSnapshot(), from: id)
        #expect(sink.states.last?.buttons == .special && released == 1)
        try await Task.sleep(for: .milliseconds(250))
        #expect(sink.states.last?.buttons == [] && sink.keys.isEmpty, "the pulse ends by itself")
        sink.clear()
        input.send(snapshot { $0.home = true }, from: id)
        record.now = 100 + HomeGesture.holdMilliseconds
        try await Task.sleep(for: Self.holdAndMore)
        #expect(sink.keys.filter(\.pressed).count == 2, "Win + Tab while still held")
        // What is pressed after it is the game's alone
        input.send(snapshot { $0.home = true; $0.a = true }, from: id)
        #expect(sink.states.last?.buttons == .a)
        input.send(GamepadSnapshot(), from: id)
        #expect(!sink.states.contains { $0.buttons.contains(.special) } && released == 1)
    }

    /// Steam's Guide chords: a button, a trigger or a stick used while Home is down makes it Guide until its release, however long that takes.
    @Test func homeIsGuideFromTheFirstOtherButtonOrStick() async throws {
        let uses: [(inout GamepadSnapshot) -> Void] = [
            { $0.a = true }, { $0.down = true }, { $0.paddle1 = true }, { $0.leftTrigger = 0.6 }, { $0.rightStickX = -0.5 },
        ]
        for use in uses {
            let (input, sink, id, record) = stream()
            input.send(snapshot { $0.home = true }, from: id)
            input.send(snapshot { $0.home = true; use(&$0) }, from: id)
            #expect(sink.states.last?.buttons.contains(.special) == true)
            #expect(sink.states.dropLast().last == ControllerState(buttons: .special), "Guide is down before it")
            record.now = 5000
            try await Task.sleep(for: Self.holdAndMore)
            input.send(snapshot { $0.home = true }, from: id)
            #expect(sink.states.last?.buttons == .special, "held until its release")
            input.send(GamepadSnapshot(), from: id)
            #expect(sink.states.last?.buttons == [] && sink.keys.isEmpty)
        }
    }

    /// What was held before Home, and a stick that only trembles, is no use of it.
    @Test func whatWasHeldBeforeHomeLeavesItUndecided() async throws {
        let (input, sink, id, record) = stream()
        input.send(snapshot { $0.a = true; $0.leftStickY = 1 }, from: id)
        input.send(snapshot { $0.a = true; $0.leftStickY = 1; $0.home = true }, from: id)
        input.send(snapshot { $0.a = true; $0.leftStickY = 0.95; $0.rightStickX = 0.4; $0.rightTrigger = 0.4; $0.home = true }, from: id)
        input.send(snapshot { $0.leftStickY = 0.95; $0.home = true }, from: id)
        #expect(!sink.states.contains { $0.buttons.contains(.special) })
        record.now = 1000
        try await Task.sleep(for: Self.holdAndMore)
        #expect(sink.keys.filter(\.pressed).count == 2)
    }

    /// A console's own button, from the press to the release.
    @Test func onAConsoleHomeIsItsOwnButtonFromThePress() async throws {
        let (input, sink, id, record) = stream(home: false)
        input.send(snapshot { $0.home = true }, from: id)
        #expect(sink.states.last?.buttons == .special)
        record.now = 1000
        try await Task.sleep(for: Self.holdAndMore)
        #expect(sink.states.last?.buttons == .special && sink.keys.isEmpty)
        input.send(GamepadSnapshot(), from: id)
        #expect(sink.states.last?.buttons == [])
    }

    private enum Taken: CaseIterable { case menu, keyboard, focus, chord }

    /// Nothing of a Home that is not decided comes later once something else has the controller, or it is part of what opens the menu.
    @Test(arguments: Taken.allCases) private func anUndecidedHomeIsForgotten(_ by: Taken) async throws {
        let (input, sink, id, record) = stream()
        var held = snapshot { if by == .chord { $0.options = true; $0.menu = true } }
        if by == .chord { input.send(held, from: id) }
        held.home = true
        input.send(held, from: id)
        switch by {
        case .menu: input.paused = true
        case .keyboard: input.padCapture = { _, _ in }
        case .focus: input.focusLost()
        case .chord: break
        }
        sink.clear()
        record.now = 1000
        try await Task.sleep(for: Self.holdAndMore)
        input.send(GamepadSnapshot(), from: id)
        #expect(sink.keys.isEmpty && !sink.states.contains { $0.buttons.contains(.special) })
        // A press while the menu or the keyboard has the controller is nobody's either
        if by == .menu || by == .keyboard {
            input.send(snapshot { $0.home = true }, from: id)
            record.now = 2000
            try await Task.sleep(for: Self.holdAndMore)
            input.send(GamepadSnapshot(), from: id)
            #expect(sink.keys.isEmpty && !sink.states.contains { $0.buttons != [] })
        }
    }

    /// Recorded for the stream menu, Home is Guide from the press: holding the combination opens no Task View.
    @Test func aRecordedHomeIsGuideFromThePress() async throws {
        let (input, sink, id, record) = stream(own: [.home, .paddle1])
        input.send(snapshot { $0.home = true }, from: id)
        #expect(sink.states.last?.buttons == .special)
        record.now = 1000
        try await Task.sleep(for: Self.holdAndMore)
        input.send(GamepadSnapshot(), from: id)
        #expect(sink.states.last?.buttons == [] && sink.keys.isEmpty)
    }

    /// Home and a button in one report: the PC still sees Guide first.
    @Test func homeAndAButtonInOneReportAreAChord() {
        let (input, sink, id, _) = stream()
        input.send(snapshot { $0.home = true; $0.x = true }, from: id)
        #expect(sink.states.map(\.buttons) == [.special, [.special, .x]])
    }

    /// The PC asks for motion as it makes a PlayStation controller, of every player: this Mac may have a gamepad of its own.
    private func askForMotion(_ input: GameInput, rate: UInt16 = 100) {
        input.start()
        for number in UInt16(0)..<16 { input.motionEventState(controller: number, motionType: MotionSensor.gyroscope.rawValue, reportRateHz: rate) }
    }

    /// Select is the game's left menu button at the PC whichever controller that made: the touchpad's press only of a PlayStation one. The Switch controller a
    /// newer PC makes for a Nintendo one has motion and no touchpad.
    @Test(arguments: ["pad", "PlayStation", "Nintendo", "console"]) func selectIsTheTouchpadOnceThePCHasAPlayStationController(which: String) {
        let (input, sink, id, _) = stream(home: which != "console")
        defer { input.stop() }
        if which == "PlayStation" { input.usePad(id, as: .playStation) }
        if which == "Nintendo" { input.usePad(id, as: .nintendo) }
        func pressed() -> ControllerButtons? {
            input.send(snapshot { $0.options = true }, from: id)
            defer { input.send(GamepadSnapshot(), from: id) }
            return sink.states.last?.buttons
        }
        #expect(pressed() == .back)
        askForMotion(input, rate: 0)
        #expect(pressed() == .back)
        // One that is down stays what it was sent as
        input.send(snapshot { $0.options = true }, from: id)
        askForMotion(input)
        input.send(snapshot { $0.options = true; $0.a = true }, from: id)
        #expect(sink.states.last?.buttons == [.back, .a])
        input.send(GamepadSnapshot(), from: id)
        #expect(pressed() == (which == "pad" ? .touchpad : .back))
        askForMotion(input, rate: 0)
        #expect(pressed() == (which == "pad" ? .touchpad : .back), "a game that wants no motion now has the same controller")
    }

    /// Where Select is the touchpad's press, it is not one of what opens the menu or was held over it.
    @Test func selectAsTheTouchpadLeavesNothingBehind() {
        let (input, sink, id, _) = stream()
        defer { input.stop() }
        askForMotion(input)
        sink.clear()
        input.send(snapshot { $0.options = true }, from: id)
        #expect(sink.states.last?.buttons == .touchpad)
        input.send(snapshot { $0.options = true; $0.menu = true }, from: id)
        input.send(snapshot { $0.menu = true }, from: id)
        input.send(GamepadSnapshot(), from: id)
        #expect(sink.states.last?.buttons == [] && !sink.states.contains { $0.buttons.contains(.play) })
        input.send(snapshot { $0.options = true }, from: id)
        input.paused = true
        #expect(sink.states.last?.buttons == [])
        input.paused = false
        sink.clear()
        input.send(snapshot { $0.options = true; $0.a = true }, from: id)
        #expect(sink.states.last?.buttons == .a, "still held from the menu")
        input.send(GamepadSnapshot(), from: id)
        input.send(snapshot { $0.options = true }, from: id)
        #expect(sink.states.last?.buttons == .touchpad)
    }

    /// Share on a PC stream is one screenshot per press and nothing for the PC (`ShareIsScreenshotTest` of DELOS for Android).
    @Test func shareIsOneScreenshotAPressAndNothingForThePC() async throws {
        let (input, sink, id, _) = stream()
        var shots = 0
        input.onShare = { shots += 1 }
        for pad in [snapshot { $0.share = true }, snapshot { $0.share = true; $0.a = true }, snapshot { $0.share = true }, GamepadSnapshot()] { input.send(pad, from: id) }
        #expect(shots == 1 && sink.states.map(\.buttons) == [[], .a, [], []])
        // A Guide pulse that ends while Share is held is no second press, and Share makes no chord of Home
        input.send(snapshot { $0.home = true }, from: id)
        input.send(snapshot { $0.home = true; $0.share = true }, from: id)
        #expect(shots == 2 && sink.states.last?.buttons == [])
        input.send(snapshot { $0.share = true }, from: id)
        #expect(sink.states.last?.buttons == .special)
        try await Task.sleep(for: .milliseconds(250))
        input.send(snapshot { $0.share = true; $0.b = true }, from: id)
        #expect(shots == 2 && sink.states.last?.buttons == .b)
    }

    /// With the menu or the full keyboard open nothing happens, then or when it closes with Share still held.
    @Test(arguments: [false, true]) func shareIsNoScreenshotWhileSomethingElseHasTheController(keyboard: Bool) {
        let (input, sink, id, _) = stream()
        var shots = 0
        input.onShare = { shots += 1 }
        if keyboard { input.padCapture = { _, _ in } } else { input.paused = true }
        input.send(snapshot { $0.share = true }, from: id)
        if keyboard { input.padCapture = nil } else { input.paused = false }
        input.send(snapshot { $0.share = true }, from: id)
        #expect(shots == 0 && !sink.states.contains { $0.buttons != [] })
        input.send(GamepadSnapshot(), from: id)
        input.send(snapshot { $0.share = true }, from: id)
        #expect(shots == 1)
    }

    /// Recorded for the stream menu, on a PlayStation pad and where nothing can be saved it stays the button it was.
    @Test(arguments: ["recorded", "PlayStation", "nowhere to save"]) func shareStaysAButtonWhereItIsNoScreenshot(why: String) {
        do {
            let (input, sink, id, _) = stream(own: why == "recorded" ? [.share, .x] : [])
            if why == "PlayStation" { input.usePad(id, as: .playStation) }
            if why != "nowhere to save" { input.onShare = { Issue.record("Share is a button: \(why)") } }
            input.send(snapshot { $0.share = true }, from: id)
            input.send(GamepadSnapshot(), from: id)
            #expect(sink.states.map(\.buttons) == [.misc, []])
        }
    }

    /// Razer's Kishi V3 Pro XL names its rear buttons Paddle 1 and 3, and L4 and R4 bumpers (DELOS-android#341).
    @Test func aBumperIsTheUpperPaddleWhereThePadHasNoneThere() {
        let elite = ["Paddle 1", "Paddle 2", "Paddle 3", "Paddle 4", "Left Bumper", "Right Bumper", "Left Shoulder", "Right Shoulder"]
        func paddles(_ names: [String]) -> [String?] { GameInput.paddles { names.contains($0) ? $0 : nil } }
        #expect(paddles(elite) == ["Paddle 1", "Paddle 2", "Paddle 3", "Paddle 4"])
        #expect(paddles(["Paddle 1", "Paddle 3", "Left Bumper", "Right Bumper", "Left Shoulder", "Right Shoulder"]) == ["Paddle 1", "Right Bumper", "Paddle 3", "Left Bumper"])
        #expect(paddles(["Left Shoulder", "Right Shoulder"]) == [nil, nil, nil, nil])
        // One button under both names is the shoulder
        #expect(GameInput.paddles { $0.hasSuffix("Bumper") || $0.hasSuffix("Shoulder") ? String($0.prefix(4)) : nil } == [nil, nil, nil, nil])
    }

    /// The rear buttons under the system's newer names are the paddles the PC and the menu's recording know.
    @Test func theRearButtonsArriveAsPaddles() throws {
        let controller = GCController.withExtendedGamepad(), pad = try #require(controller.extendedGamepad)
        for (name, button) in [("Back Right Button 0", ShortcutButton.paddle1), ("Back Left Button 0", .paddle3)] {
            let rear = try #require(pad.buttons[name])
            rear.setValue(1)
            #expect(ShortcutButton.pressed(GameInput.snapshot(pad)) == [button])
            rear.setValue(0)
        }
        withExtendedLifetime(controller) {}
    }

    /// While the menu or the full keyboard has the controller, Home sends nothing, and nothing of it comes later.
    @Test(arguments: [false, true]) func theMenuAndTheKeyboardTakeGuide(keyboard: Bool) async throws {
        let (input, sink, id, record) = stream()
        input.send(snapshot { $0.options = true; $0.home = true }, from: id)
        #expect(sink.states.last?.buttons == [.back, .special])
        if keyboard { input.padCapture = { _, _ in } } else { input.paused = true }
        #expect(sink.states.last?.buttons == [], "Guide is let go")
        sink.clear()
        record.now = 1000
        input.send(GamepadSnapshot(), from: id)
        input.send(snapshot { $0.options = true }, from: id)
        record.now = 2000
        try await Task.sleep(for: .milliseconds(HomeGesture.holdMilliseconds + 150))
        input.send(GamepadSnapshot(), from: id)
        #expect(sink.keys.isEmpty)
        #expect(!sink.states.contains { $0.buttons != [] })
    }

    @Test(arguments: [false, true]) func resumeSwallowsHeldFaceButtonsUntilRelease(flipped: Bool) {
        let sink = EventSink()
        var options = ControllerOptions()
        options.flipFaceButtons = flipped
        let input = GameInput(sink: sink, options: options) {}
        let pad = GCController.withExtendedGamepad()
        input.attach(pad)
        let id = ObjectIdentifier(pad)
        input.paused = true
        input.send(snapshot { $0.a = true; $0.b = true }, from: id)
        input.paused = false
        sink.clear()
        input.send(snapshot { $0.a = true; $0.b = true }, from: id)
        #expect(sink.sent.last == .state(number: 0, mask: 1, ControllerState()))
        input.send(GamepadSnapshot(), from: id)
        input.send(snapshot { $0.a = true; $0.b = true }, from: id)
        #expect(sink.sent.last == .state(number: 0, mask: 1, ControllerState(buttons: [.a, .b])))
    }

    @Test func withMultipleControllersOffEveryControllerIsPlayerOneFused() {
        let sink = EventSink()
        var options = ControllerOptions()
        options.multiController = false
        let input = GameInput(sink: sink, options: options) {}
        let first = GCController.withExtendedGamepad(), second = GCController.withExtendedGamepad()
        input.attach(first)
        input.attach(second)
        let arrivals = sink.sent.compactMap { if case let .arrival(number, mask, _, _) = $0 { (number, mask) } else { nil } }
        #expect(arrivals.count == 2 && arrivals.allSatisfy { $0 == (0, 1) })
        sink.clear()
        input.send(snapshot { $0.a = true }, from: ObjectIdentifier(first))
        input.send(snapshot { $0.b = true }, from: ObjectIdentifier(second))
        #expect(sink.sent.last == .state(number: 0, mask: 1, ControllerState(buttons: [.a, .b])))
    }

    @Test func withMultipleControllersOnEachGetsItsNumber() {
        let sink = EventSink()
        let input = GameInput(sink: sink) {}
        let first = GCController.withExtendedGamepad(), second = GCController.withExtendedGamepad()
        input.attach(first)
        input.attach(second)
        sink.clear()
        input.send(snapshot { $0.b = true }, from: ObjectIdentifier(second))
        #expect(sink.sent.last == .state(number: 1, mask: 0b11, ControllerState(buttons: [.b])))
    }

    @Test func aHeldStartTogglesTheMouseEmulationAndAClickReachesThePC() {
        let sink = EventSink()
        let record = Record()
        var options = ControllerOptions()
        options.motionSensors = false
        let input = GameInput(sink: sink, options: options) {}
        input.clock = { record.now }
        input.onEvent = { record.events.append($0) }
        let pad = GCController.withExtendedGamepad()
        input.attach(pad)
        let id = ObjectIdentifier(pad)
        input.send(snapshot { $0.menu = true }, from: id)
        record.now = 800
        input.send(GamepadSnapshot(), from: id)
        #expect(record.events == [.mouseEmulation(on: true)])
        sink.clear()
        input.send(snapshot { $0.a = true }, from: id)
        #expect(sink.sent == [.mouseButton(.left, true), .state(number: 0, mask: 1, ControllerState())])
        input.send(GamepadSnapshot(), from: id)
        // A second long Start, not quick after the first: back to the controller
        record.now = 2000
        input.send(snapshot { $0.menu = true }, from: id)
        record.now = 2800
        input.send(GamepadSnapshot(), from: id)
        #expect(record.events == [.mouseEmulation(on: true), .mouseEmulation(on: false)])
        sink.clear()
        input.send(snapshot { $0.a = true }, from: id)
        #expect(sink.sent == [.state(number: 0, mask: 1, ControllerState(buttons: [.a]))])
    }

    @Test func aControllerThatIsNotPlayStationSendsItsMotionOnlyWithGyroscopeOnOtherGamepads() {
        // GameController's virtual gamepad has a motion profile and no PlayStation type
        func arrival(_ options: ControllerOptions) -> (ControllerType, ControllerCapabilities, [GameInput.Event])? {
            let sink = EventSink()
            let record = Record()
            let input = GameInput(sink: sink, options: options) {}
            input.onEvent = { record.events.append($0) }
            let pad = GCController.withExtendedGamepad()
            #expect(pad.motion != nil)
            input.attach(pad)
            guard case let .arrival(_, _, type, capabilities)? = sink.sent.first else { return nil }
            return (type, capabilities, record.events)
        }
        // By default (`PadArrival.ownMotion`) it is announced as it is, without sensors, so the PC keeps an Xbox pad
        guard let (type, capabilities, events) = arrival(ControllerOptions()) else { Issue.record("no arrival"); return }
        #expect(type == .unknown && !capabilities.contains(.accelerometer) && !capabilities.contains(.gyroscope))
        #expect(events.isEmpty)
        // With Gyroscope on other gamepads it is announced generic with its sensors, without a notice
        var other = ControllerOptions()
        other.motionOtherPads = true
        guard let (otherType, otherCapabilities, otherEvents) = arrival(other) else { Issue.record("no arrival"); return }
        #expect(otherType == .unknown && otherCapabilities.contains(.accelerometer))
        #expect(otherEvents.isEmpty)
        // Without the controllers' sensors (Settings) the other pads' switch sends nothing either
        other.motionSensors = false
        guard let (_, plainCapabilities, plainEvents) = arrival(other) else { Issue.record("no arrival"); return }
        #expect(!plainCapabilities.contains(.accelerometer) && !plainCapabilities.contains(.gyroscope) && plainEvents.isEmpty)
    }

    @Test func theTouchpadIsTheControllersOrTheMouseWhenTheHostRefusesIt() {
        let sink = EventSink()
        let input = GameInput(sink: sink) {}
        let pad = GCController.withExtendedGamepad()
        input.attach(pad)
        let id = ObjectIdentifier(pad)
        sink.clear()
        input.touch(0, x: -1, y: 1, from: id)
        input.touch(0, x: 0.5, y: 0.5, from: id)
        input.touch(0, x: 0, y: 0, from: id)
        #expect(sink.sent == [.touch(number: 0, .down, pointer: 0), .touch(number: 0, .move, pointer: 0), .touch(number: 0, .up, pointer: 0)])
        sink.refusesTouch = true
        sink.clear()
        input.touch(0, x: 0.1, y: 0.1, from: id)
        input.touch(0, x: 0.2, y: 0.1, from: id)
        #expect(sink.sent.count == 1, "from the refusal on the touchpad moves the mouse")
        if case let .mouseMove(dx, dy) = sink.sent.first { #expect(dx > 0 && dy == 0) } else { Issue.record("no mouse move") }
    }

    /// A running stream without this Mac's own controllers, which would take its first numbers; nil where there are some.
    private func running(multiController: Bool = true) -> (input: GameInput, sink: EventSink, record: Record)? {
        let sink = EventSink(), record = Record()
        var options = ControllerOptions()
        options.motionSensors = false
        options.multiController = multiController
        let input = GameInput(sink: sink, options: options) {}
        input.clock = { record.now }
        input.start()
        guard sink.sent.isEmpty else { input.stop(); return nil }
        return (input, sink, record)
    }

    private func disconnect(_ pad: GCController) { NotificationCenter.default.post(name: .GCControllerDidDisconnect, object: pad) }

    private func touches(_ sink: EventSink) -> [EventSink.Sent] { sink.sent.filter { if case .touch = $0 { true } else { false } } }

    /// Both fingers of the pad that goes come up, while the PC still has its controller; the touch controls' finger stays.
    @Test(arguments: [false, true]) func aControllerThatGoesLiftsItsFingers(multiController: Bool) {
        guard let (input, sink, _) = running(multiController: multiController) else { return }
        defer { input.stop() }
        let first = GCController.withExtendedGamepad(), second = GCController.withExtendedGamepad()
        input.attach(first)
        input.attach(second)
        input.touchpadContact(.down, x: 0.5, y: 0.5)
        for finger in [0, 1] { input.touch(finger, x: 0.2, y: 0.2, from: ObjectIdentifier(second)) }
        sink.clear()
        disconnect(second)
        let number: UInt8 = multiController ? 1 : 0
        #expect(touches(sink) == [.touch(number: number, .up, pointer: 0), .touch(number: number, .up, pointer: 1)])
        #expect(sink.sent.last == .state(number: number, mask: 1, ControllerState()))
    }

    /// The fingers of a player's other pad stay, also where both pads hold the same one.
    @Test func aControllerThatGoesLeavesTheFingersOfThePlayersOtherPad() {
        guard let (input, sink, _) = running(multiController: false) else { return }
        defer { input.stop() }
        let first = GCController.withExtendedGamepad(), second = GCController.withExtendedGamepad()
        input.attach(first)
        input.attach(second)
        input.touch(0, x: 0.2, y: 0.2, from: ObjectIdentifier(first))
        for finger in [0, 1] { input.touch(finger, x: 0.4, y: 0.4, from: ObjectIdentifier(second)) }
        sink.clear()
        disconnect(second)
        #expect(touches(sink) == [.touch(number: 0, .up, pointer: 1)])
        sink.clear()
        disconnect(first)
        #expect(touches(sink) == [.touch(number: 0, .up, pointer: 0)])
    }

    /// Nothing to lift: the finger came up, the menu let it go, it came down in the menu, or it is the mouse.
    @Test func aControllerThatGoesLiftsNoFingerThePCDoesNotHave() {
        guard let (input, sink, _) = running() else { return }
        defer { input.stop() }
        for way in ["lifted", "menu", "in the menu", "mouse"] {
            let pad = GCController.withExtendedGamepad(), id = ObjectIdentifier(pad)
            input.attach(pad)
            sink.refusesTouch = way == "mouse"
            if way == "in the menu" { input.paused = true }
            input.touch(0, x: 0.2, y: 0.2, from: id)
            if way == "lifted" { input.touch(0, x: 0, y: 0, from: id) }
            if way == "menu" { input.paused = true }
            sink.refusesTouch = false
            sink.clear()
            disconnect(pad)
            #expect(touches(sink).isEmpty, "\(way)")
            input.paused = false
        }
    }

    /// What the other controllers hold in the open menu is the menu's, whoever leaves meanwhile.
    @Test(arguments: [false, true]) func aControllerThatGoesInTheMenuSendsNothingOfTheOthers(multiController: Bool) {
        guard let (input, sink, _) = running(multiController: multiController) else { return }
        defer { input.stop() }
        let first = GCController.withExtendedGamepad(), second = GCController.withExtendedGamepad()
        input.attach(first)
        input.attach(second)
        input.setOnScreenControls(ControllerState())
        input.paused = true
        input.setOnScreenControls(ControllerState(buttons: [.b]))
        input.send(snapshot { $0.up = true }, from: ObjectIdentifier(first))
        sink.clear()
        disconnect(second)
        #expect(sink.sent == [.state(number: multiController ? 1 : 0, mask: 1, ControllerState())])
        input.send(GamepadSnapshot(), from: ObjectIdentifier(first))
        input.paused = false
        #expect(sink.states.allSatisfy { $0 == ControllerState() })
    }

    /// With the keyboard up the on-screen controls play on (`setInputSuspended`), the other controllers do not.
    @Test func aControllerThatGoesUnderTheKeyboardSendsOnlyTheOnScreenControls() {
        guard let (input, sink, _) = running(multiController: false) else { return }
        defer { input.stop() }
        let pads = (0..<3).map { _ in GCController.withExtendedGamepad() }
        pads.forEach(input.attach)
        input.padCapture = { _, _ in }
        input.send(snapshot { $0.up = true }, from: ObjectIdentifier(pads[0]))
        sink.clear()
        disconnect(pads[1])
        #expect(sink.sent == [.state(number: 0, mask: 1, ControllerState())])
        input.setOnScreenControls(ControllerState(buttons: [.b]))
        disconnect(pads[2])
        #expect(sink.states.last == ControllerState(buttons: [.b]))
    }

    /// In the game the player's other pad plays on with what it holds.
    @Test func aControllerThatGoesInTheGameLeavesWhatTheOtherHolds() {
        guard let (input, sink, _) = running(multiController: false) else { return }
        defer { input.stop() }
        let first = GCController.withExtendedGamepad(), second = GCController.withExtendedGamepad()
        input.attach(first)
        input.attach(second)
        input.send(snapshot { $0.up = true }, from: ObjectIdentifier(first))
        input.send(snapshot { $0.a = true }, from: ObjectIdentifier(second))
        disconnect(second)
        #expect(sink.sent.last == .state(number: 0, mask: 1, ControllerState(buttons: [.up])))
    }

    /// One pad of player 1 is the mouse: what the other one or the on-screen controls hold stays held through all it does.
    @Test(arguments: [false, true]) func theMouseEmulationLeavesWhatTheRestOfThePlayerHolds(onScreen: Bool) {
        guard let (input, sink, record) = running(multiController: false) else { return }
        defer { input.stop() }
        let first = GCController.withExtendedGamepad(), second = GCController.withExtendedGamepad()
        input.attach(first)
        input.attach(second)
        if onScreen {
            input.setOnScreenControls(ControllerState(buttons: [.left]))
        } else {
            input.send(snapshot { $0.left = true }, from: ObjectIdentifier(first))
        }
        input.send(snapshot { $0.menu = true }, from: ObjectIdentifier(second))
        sink.clear()
        record.now = 800
        input.send(GamepadSnapshot(), from: ObjectIdentifier(second))
        input.send(snapshot { $0.a = true }, from: ObjectIdentifier(second))
        input.send(GamepadSnapshot(), from: ObjectIdentifier(second))
        #expect(sink.sent.contains(.mouseButton(.left, true)) && sink.sent.contains(.mouseButton(.left, false)))
        #expect(sink.states.count == 3 && sink.states.allSatisfy { $0 == ControllerState(buttons: [.left]) })
        // Only the mouse is left: nothing stays held
        if onScreen { input.setOnScreenControls(nil) }
        disconnect(first)
        #expect(sink.states.last == ControllerState())
    }

    /// Each a player of his own, the mouse's controller is at rest and the other one untouched.
    @Test func theMouseEmulationOfAnotherPlayerIsHisAlone() {
        guard let (input, sink, record) = running() else { return }
        defer { input.stop() }
        let first = GCController.withExtendedGamepad(), second = GCController.withExtendedGamepad()
        input.attach(first)
        input.attach(second)
        input.send(snapshot { $0.left = true }, from: ObjectIdentifier(first))
        input.send(snapshot { $0.menu = true }, from: ObjectIdentifier(second))
        sink.clear()
        record.now = 800
        input.send(GamepadSnapshot(), from: ObjectIdentifier(second))
        input.send(snapshot { $0.a = true }, from: ObjectIdentifier(second))
        let rest = EventSink.Sent.state(number: 1, mask: 0b11, ControllerState())
        #expect(sink.sent == [rest, .mouseButton(.left, true), rest])
    }
}

/// The Delos full keyboard's keys (``GameInput/sendVirtualKey(_:pressed:)``) and its hold on the controllers.
@MainActor
@Suite struct GameInputFullKeyboardTests {
    private func snapshot(_ change: (inout GamepadSnapshot) -> Void) -> GamepadSnapshot {
        var snapshot = GamepadSnapshot()
        change(&snapshot)
        return snapshot
    }

    @Test func aKeyboardModifierThatIsDownCarriesOverToEveryKeyAndBackToTheHardwareKeyboard() {
        let sink = EventSink()
        let input = GameInput(sink: sink) {}
        input.sendVirtualKey(VirtualKey.leftShift, pressed: true)
        input.sendVirtualKey(0x41, pressed: true)
        input.sendVirtualKey(0x41, pressed: false)
        // A key of the hardware keyboard while the on-screen Shift is latched
        input.key(0x05, pressed: true)
        input.sendVirtualKey(VirtualKey.leftShift, pressed: false)
        input.sendVirtualKey(0x41, pressed: true)
        #expect(sink.keys.map(\.modifiers) == [.shift, .shift, .shift, .shift, .shift, []])
        #expect(sink.keys[4] == (KeyboardMapping.keyCode(VirtualKey.leftShift), false, KeyModifiers.shift))
    }

    @Test func whileCapturedTheControllerGoesToTheKeyboardAndThePCGetsANeutralState() {
        let sink = EventSink()
        let input = GameInput(sink: sink) {}
        let pad = GCController.withExtendedGamepad()
        input.attach(pad)
        let id = ObjectIdentifier(pad)
        input.send(snapshot { $0.a = true }, from: id)
        sink.clear()
        var seen: [(GamepadSnapshot, GamepadSnapshot)] = []
        input.padCapture = { seen.append(($0, $1)) }
        #expect(sink.states == [ControllerState()])
        input.send(snapshot { $0.b = true }, from: id)
        #expect(sink.states == [ControllerState()], "nothing more reached the PC")
        #expect(seen.count == 1 && seen[0].0.a && seen[0].1.b)
        input.padCapture = nil
        #expect(sink.states == [ControllerState(), ControllerState()])
        input.send(snapshot { $0.y = true }, from: id)
        #expect(sink.states.last == ControllerState(buttons: [.y]))
    }

    @Test func aSuspendedMouseLetsGoOfItsButtonsAndSendsNothing() {
        let sink = EventSink()
        let input = GameInput(sink: sink) {}
        input.mouseButton(.left, pressed: true)
        input.mouseSuspended = true
        input.mouseButton(.right, pressed: true)
        #expect(sink.sent == [.mouseButton(.left, true), .mouseButton(.left, false)])
    }
}

@MainActor
@Suite struct GameInputScrollTests {
    @Test func aWheelScrollsByNotchesAndATrackpadThroughItsSettings() {
        let sink = EventSink()
        let input = GameInput(sink: sink) {}
        // A notch up and one to the left (AppKit: positive x is left)
        input.scrollWheel(dx: 1, dy: 1, precise: false)
        #expect(sink.sent == [.highResolutionScroll(120), .highResolutionHorizontalScroll(-120)])
        sink.clear()
        // A trackpad: 3 wheel units per pixel up, 2 across, fractions carried
        input.scrollWheel(dx: 0, dy: 10.5, precise: true)
        input.scrollWheel(dx: 0, dy: 0.5, precise: true)
        #expect(sink.sent == [.highResolutionScroll(31), .highResolutionScroll(2)])
        sink.clear()
        // Swapped axes at half speed
        input.trackpadSwapAxis = true
        input.trackpadSensitivity = 50
        input.scrollWheel(dx: 10, dy: 4, precise: true)
        #expect(sink.sent == [.highResolutionScroll(15), .highResolutionHorizontalScroll(-4)])
        // Nothing while the menu is open
        sink.clear()
        input.paused = true
        input.scrollWheel(dx: 0, dy: 3, precise: false)
        #expect(sink.sent.isEmpty)
    }
}
