import DelosCore
import Foundation
import GameController
#if os(macOS)
import AppKit
#endif

/// A command for moving through the interface, from a game controller or a hardware keyboard.
public enum MenuCommand: Sendable, Hashable {
    case up, down, left, right
    /// A (or Return, Space, a click): activate the focused item.
    case accept
    /// B (or Escape): go back.
    case back
    /// L1 and R1 (or [ and ]): the previous and the next tab.
    case previousTab, nextTab
    /// L2 and R2 (no key): the previous and the next of a screen's second row of tabs, the device benchmark's frame rate
    /// (ShellState.kt `onTrigger`).
    case previousSubTab, nextSubTab
    /// The left menu button (View, Select, Create) or Tab: the side menu.
    case menu
    /// The right menu button (Menu, Start, Options), X, the keyboard's menu key or O, a right click: the focused item's
    /// context menu (`KEYCODE_BUTTON_START` and `KEYCODE_BUTTON_X` of DELOS for Android).
    case options
    /// Y (or F): the action of the toast that is shown (Undo), else the screen's (the filter, the search).
    case toastAction
    /// M on a keyboard (no pad button): the sound of the video the overview's viewer plays (Y and F do it too).
    case mute
}

/// Turns game controller and keyboard input into ``MenuCommand``s: the D-pad, the left stick (past half of its travel,
/// once per push), A, B, X, Y, L1, R1, L2, R2 and both menu buttons, and the shell's keys (``keyCommand(_:typing:modified:)``). Each press
/// emits one command; a direction held down repeats like a held key on Android: after 500 ms, every 50 ms, with the
/// number of the repeat (0 for the press itself), of which ``HoldPace`` lets one through every 150 ms; a slider gets them all.
///
/// Used on iPhone, iPad and Mac, where a controller does not drive SwiftUI's focus. tvOS uses the system focus engine
/// for the directions and A, and Menu is its exit command; there ``MenuInput`` only brings the commands the system has
/// no event for (``tvCommands``).
@MainActor
public final class MenuInput {
    public enum PadKey: Sendable { case accept, back, space, shift, previous, next, accent, done, up, down, left, right }
    public var capturePadKey: ((PadKey, Bool) -> Bool)?
    public var capturePadStick: ((Double, Double) -> Bool)?
    /// Where the stick has to be pushed for a direction, and where it has to come back before the next one.
    nonisolated static let pressThreshold: Float = 0.5
    nonisolated static let releaseThreshold: Float = 0.3
    /// Android's key repeat (`ViewConfiguration`): the first repeat after the long-press time, then at the repeat delay.
    public nonisolated static let repeatAfter = Duration.milliseconds(500)
    public nonisolated static let repeatEvery = Duration.milliseconds(50)

    /// The commands tvOS has no event for: the left menu button, X, Y, L1, R1, L2 and R2. A controller's directions, A and Menu
    /// reach the app as the system's move, select and exit commands.
    public nonisolated static let tvCommands: Set<MenuCommand> = [.menu, .options, .toastAction, .previousTab, .nextTab, .previousSubTab, .nextSubTab]

    /// tvOS: how close to a controller's X (its press or its release) the system's Play/Pause still is that same press. The
    /// system turns a gamepad's X into Play/Pause as well (the Siri Remote's Play/Pause is the micro gamepad's X), and
    /// SwiftUI's Play/Pause command does not say which device sent it; both reports of one press come within a few
    /// milliseconds, a second press of a person cannot. DELOS for Android applies its remote map only to a TV remote
    /// (`ShellActivity.android.kt:283`, `GlobalKeys.kt:89`); Apple-specific, as the press has no device (issue #54).
    nonisolated static let playPauseEchoWindow = Duration.milliseconds(300)
    /// tvOS: with a game controller connected, how long a Play/Pause waits before it counts: the system may report a
    /// controller's X as Play/Pause before the controller's own report of it arrives (``playPause(_:)``).
    nonisolated static let playPauseSettle = Duration.milliseconds(50)

    private let only: Set<MenuCommand>?
    private let handler: @MainActor (MenuCommand, Int) -> Void
    private let glyphs: ControllerGlyphs
    private var observers: [NSObjectProtocol] = []
    private var stickDirection: [ObjectIdentifier: MenuCommand] = [:]
    /// The direction that is held (and who holds it: a button, a stick or a key) and its repeats.
    private var held: (source: AnyHashable, repeating: Task<Void, Never>)?
    /// The current task lets lifecycle tests check cancellation without waiting for a repeat deadline.
    var repeatTask: Task<Void, Never>? { held?.repeating }
    /// Which repeats of a held direction become steps, and whether one is held (``HoldPace``).
    private let pace: HoldPace
    /// Every source that is down now. A second "down" of a source that has not come up is the system's own key repeat
    /// (or a device that reports twice), not a new press: it would start the repeats again and move the focus a step
    /// ahead of them.
    private var down: Set<AnyHashable> = []
    private var sourceDevices: [AnyHashable: ObjectIdentifier] = [:]
    /// What each virtual controller holds (``virtualController(_:id:)``).
    private var virtual: [ObjectIdentifier: ControllerState] = [:]
    private let repeatAfter: Duration
    private let repeatEvery: Duration
    /// A text field is typed in (the root keeps it): the keys that are letters, Tab or brackets there are the field's, so
    /// only the arrows, Return, Space and Escape still emit (``keyCommand(_:typing:modified:)``).
    public var typing = false
    /// The command being handled comes from the keyboard's Return or Enter (Space, A and a click are also accepts): a sheet
    /// whose choices apply on confirm (the library filter) applies them with it. Set only while the handler runs.
    public private(set) var fromReturn = false
    /// The controllers' X buttons (`.options`) that are down, when one last went down or up, and when the system's
    /// Play/Pause last reached the router (``acceptsPlayPause()``).
    private var padOptionsDown: Set<AnyHashable> = []
    private var padOptionsChanged: ContinuousClock.Instant?
    private var playPauseAccepted: ContinuousClock.Instant?
    /// The time of a press; tests set their own.
    var clock: () -> ContinuousClock.Instant = { .now }

    /// - Parameters:
    ///   - only: the commands to emit; nil: all of them.
    ///   - handler: gets each command and how often it has repeated while held (0: a new press).
    public init(only: Set<MenuCommand>? = nil, handler: @escaping @MainActor (MenuCommand, _ repeatCount: Int) -> Void) {
        self.only = only
        self.handler = handler
        glyphs = .shared
        pace = .shared
        repeatAfter = Self.repeatAfter
        repeatEvery = Self.repeatEvery
    }

    /// For tests: the repeat timing, the controller-presence fixture of the hints and a pace of their own.
    init(
        only: Set<MenuCommand>? = nil, repeatAfter: Duration, repeatEvery: Duration,
        glyphs: ControllerGlyphs = .shared, pace: HoldPace = HoldPace(), handler: @escaping @MainActor (MenuCommand, _ repeatCount: Int) -> Void
    ) {
        self.only = only
        self.handler = handler
        self.glyphs = glyphs
        self.pace = pace
        self.repeatAfter = repeatAfter
        self.repeatEvery = repeatEvery
    }

    private func emits(_ command: MenuCommand) -> Bool { only?.contains(command) ?? true }

    /// Starts listening to every connected controller and keyboard, and to the ones connected later.
    public func start() {
        guard observers.isEmpty else { return }
        let center = NotificationCenter.default
        // The notifications only say that something connected; every device is attached again from the main actor
        // (attaching replaces the handlers, so a device attached twice still emits once)
        for name in [Notification.Name.GCControllerDidConnect, .GCKeyboardDidConnect] {
            observers.append(center.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.attachAll() }
            })
        }
        for name in [Notification.Name.GCControllerDidDisconnect, .GCKeyboardDidDisconnect] {
            observers.append(center.addObserver(forName: name, object: nil, queue: .main) { [weak self] note in
                let id = (note.object as AnyObject?).map(ObjectIdentifier.init)
                MainActor.assumeIsolated {
                    if let id { self?.disconnect(id) }
                }
            })
        }
        #if os(macOS)
        observers.append(center.addObserver(forName: NSApplication.didResignActiveNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.forgetDown() }
        })
        Self.appKitKeys = self
        #endif
        attachAll()
    }

    #if os(macOS)
    /// The input the Mac's key events go to (``appKitKey(_:)``), set by ``start()``.
    public private(set) static weak var appKitKeys: MenuInput?

    /// A key event of the Mac's window (the app's key monitor, `MacAppDelegate`): the Mac's menu keys come from AppKit, not from
    /// GameController's keyboard, whose handler stayed silent on the Mac (owner, 2026-12-15: no arrow or WASD moved the focus).
    /// Its own repeats are ignored (the repeats are this class's), a key with Command, Control or Option is not ours.
    public func appKitKey(_ event: NSEvent) {
        guard let key = Self.keyCode(event.keyCode) else { return }
        let source = AnyHashable("appkit-\(event.keyCode)")
        switch event.type {
        case .keyUp: lift(source)
        case .keyDown:
            guard !event.isARepeat else { return }
            let modified = !event.modifierFlags.isDisjoint(with: [.command, .control, .option])
            guard let command = Self.keyCommand(key, typing: typing, modified: modified), emits(command) else { return }
            press(command, from: source, input: .keyboard, fromReturn: key == .returnOrEnter || key == .keypadEnter)
        default: break
        }
    }

    /// The key (HID usage) of an AppKit virtual key code, for the keys ``keyCommand(_:typing:modified:)`` maps.
    nonisolated static func keyCode(_ code: UInt16) -> GCKeyCode? {
        switch code {
        case 126: .upArrow
        case 125: .downArrow
        case 123: .leftArrow
        case 124: .rightArrow
        case 36: .returnOrEnter
        case 76: .keypadEnter
        case 49: .spacebar
        case 53: .escape
        case 48: .tab
        case 110: .application
        case 31: .keyO
        case 3: .keyF
        case 46: .keyM
        case 33: .openBracket
        case 30: .closeBracket
        case 13: .keyW
        case 0: .keyA
        case 1: .keyS
        case 2: .keyD
        default: nil
        }
    }
    #endif

    private func attachAll() {
        GCController.controllers().forEach(attach)
        if let keyboard = GCKeyboard.coalesced { attach(keyboard) }
    }

    public func stop() {
        observers.forEach(NotificationCenter.default.removeObserver)
        observers.removeAll()
        forgetDown()
    }

    /// A press: the command at once, and for a direction the repeats while [source] holds it. A source that is already
    /// down (the keyboard's own key repeat reaches the app as more "down" events) is not a new press: one press moves
    /// the focus one step, and the repeats are this class's alone. [fromReturn]: the keyboard's Return or Enter
    /// (``fromReturn``).
    func press(
        _ command: MenuCommand, from source: AnyHashable, input: InputKind = .controller, fromReturn: Bool = false,
        device: ObjectIdentifier? = nil
    ) {
        guard down.insert(source).inserted else { return }
        sourceDevices[source] = device
        glyphs.note(input)
        release(nil)
        self.fromReturn = fromReturn
        _ = pace.drops(command, repeatCount: 0, at: clock())
        handler(command, 0)
        self.fromReturn = false
        guard Self.repeats(command) else { return }
        let (after, every) = (repeatAfter, repeatEvery)
        let repeating = Task { [weak self] in
            var delay = after
            var count = 1
            while true {
                do { try await Task.sleep(for: delay) } catch { return }
                guard let self else { return }
                // The cursor of a text field keeps the key repeat's pace (`ShellActivity.android.kt:310`)
                if self.typing || !self.pace.drops(command, repeatCount: count, at: self.clock()) { self.handler(command, count) }
                count += 1
                delay = every
            }
        }
        held = (source, repeating)
    }

    /// [source] came up: it can be pressed again, and the repeats it held end.
    func lift(_ source: AnyHashable) {
        down.remove(source)
        padOptionsDown.remove(source)
        sourceDevices[source] = nil
        release(source)
    }

    /// Ends the repeats of a held direction: the stream menu opens while the player may still hold one.
    public func cancelRepeats() { release(nil) }

    /// tvOS: the system's Play/Pause. [route] runs for the Siri Remote's (its `.options`), not for a controller's X, which
    /// the system reports as Play/Pause too: one press would open the context menu and close it at once, and in a stream
    /// it would open the stream menu instead of reaching the PC (issue #54). With a controller connected the decision
    /// waits ``playPauseSettle``, so the controller's report of the same press has arrived whichever came first.
    public func playPause(_ route: @escaping @MainActor () -> Void) {
        guard ConnectedControllers.hasGamepad else {
            if acceptsPlayPause() { route() }
            return
        }
        Task { [weak self] in
            try? await Task.sleep(for: Self.playPauseSettle)
            if self?.acceptsPlayPause() ?? true { route() }
        }
    }

    /// Whether a Play/Pause now is the Siri Remote's: no controller's X is down or changed within ``playPauseEchoWindow``.
    func acceptsPlayPause() -> Bool {
        let now = clock()
        if !padOptionsDown.isEmpty { return false }
        if let changed = padOptionsChanged, now - changed < Self.playPauseEchoWindow { return false }
        playPauseAccepted = now
        return true
    }

    /// A controller's X went down or up. A press right after a Play/Pause the router took is that same press reported first
    /// by the system (``acceptsPlayPause()``): it is down, but its `.options` is not sent again.
    func padOptions(_ pressed: Bool, from source: AnyHashable, device: ObjectIdentifier) {
        let now = clock()
        padOptionsChanged = now
        guard pressed else { return lift(source) }
        padOptionsDown.insert(source)
        if let accepted = playPauseAccepted, now - accepted < Self.playPauseEchoWindow {
            guard down.insert(source).inserted else { return }
            sourceDevices[source] = device
            glyphs.note(.controller)
            return
        }
        press(.options, from: source, device: device)
    }

    /// Forgets what is down: the app lost the keyboard (another app, a locked screen), so an "up" may never come.
    public func forgetDown() {
        release(nil)
        if !emits(.up) { HoldWatch.shared.forget() }
        down.removeAll()
        virtual.removeAll()
        padOptionsDown.removeAll()
        sourceDevices.removeAll()
        stickDirection.removeAll()
    }

    /// A removed device cannot send key-up events. Only its held controls and repeat are forgotten.
    func disconnect(_ device: ObjectIdentifier) {
        for (source, owner) in sourceDevices where owner == device { lift(source) }
        if !emits(.up), let direction = stickDirection[device] { HoldWatch.shared.ended(Self.stickSource(device, direction)) }
        stickDirection[device] = nil
    }

    /// The left stick's hysteresis and held direction belong to its device.
    func stickMoved(x: Float, y: Float, from id: ObjectIdentifier) {
        let previous = stickDirection[id]
        let next = Self.stickCommand(x: x, y: y, previous: previous)
        stickDirection[id] = next
        guard next != previous else { return }
        if let previous { lift(Self.stickSource(id, previous)) }
        if let next { press(next, from: Self.stickSource(id, next), device: id) }
    }

    /// The stick of a controller whose directions are the system's: held in a direction, or let go.
    private func stickWatched(x: Float, y: Float, from id: ObjectIdentifier) {
        let previous = stickDirection[id], next = Self.stickCommand(x: x, y: y, previous: previous)
        stickDirection[id] = next
        guard next != previous else { return }
        if let previous { HoldWatch.shared.ended(Self.stickSource(id, previous)) }
        if let next { HoldWatch.shared.began(Self.stickSource(id, next)) }
    }

    /// Any intentional pad input updates the hints, as Android's `ControllerGlyphs` does, even when it has no menu command.
    private func noteControllerInput(_ element: GCControllerElement) {
        let active: Bool
        if let button = element as? GCControllerButtonInput {
            active = button.isPressed
        } else if let stick = element as? GCControllerDirectionPad {
            active = max(abs(stick.xAxis.value), abs(stick.yAxis.value)) >= Self.pressThreshold
        } else if let axis = element as? GCControllerAxisInput {
            active = abs(axis.value) >= Self.pressThreshold
        } else {
            active = false
        }
        guard active else { return }
        glyphs.padUsed()
        glyphs.note(.controller)
    }

    /// Ends the repeats of [source] (nil: of whoever holds a direction).
    private func release(_ source: AnyHashable?) {
        guard let held, source == nil || held.source == source else { return }
        held.repeating.cancel()
        self.held = nil
        pace.release()
    }

    nonisolated static func repeats(_ command: MenuCommand) -> Bool {
        switch command {
        case .up, .down, .left, .right: true
        case .accept, .back, .previousTab, .nextTab, .previousSubTab, .nextSubTab, .menu, .options, .toastAction, .mute: false
        }
    }

    func attach(_ controller: GCController) {
        guard let pad = controller.extendedGamepad else { return }
        let id = ObjectIdentifier(controller)
        func bind(_ input: GCControllerButtonInput?, _ command: MenuCommand?, _ key: PadKey? = nil) {
            let handler = command.flatMap { emits($0) ? button($0, id) : nil }
            guard handler != nil || key != nil else { input?.pressedChangedHandler = nil; return }
            input?.pressedChangedHandler = { [weak self] element, value, pressed in
                let captured = MainActor.assumeIsolated {
                    key.map { self?.capturePadKey?($0, pressed) == true } ?? false
                }
                if !captured { handler?(element, value, pressed) }
            }
        }
        bind(pad.dpad.up, .up, .up)
        bind(pad.dpad.down, .down, .down)
        bind(pad.dpad.left, .left, .left)
        bind(pad.dpad.right, .right, .right)
        bind(pad.buttonA, .accept, .accept)
        bind(pad.buttonB, .back, .back)
        bind(pad.leftShoulder, .previousTab, .previous)
        bind(pad.rightShoulder, .nextTab, .next)
        bind(pad.leftTrigger, .previousSubTab, .accent)
        bind(pad.rightTrigger, .nextSubTab)
        bind(pad.buttonOptions, .menu)
        #if os(tvOS)
        bind(pad.buttonMenu, nil, .done)
        #else
        bind(pad.buttonMenu, .options, .done)
        #endif
        bind(pad.buttonX, .options, .space)
        bind(pad.buttonY, .toastAction, .shift)
        controller.physicalInputProfile.valueDidChangeHandler = { [weak self] _, element in
            MainActor.assumeIsolated { self?.noteControllerInput(element) }
        }
        pad.leftThumbstick.valueChangedHandler = { [weak self] _, x, y in
            MainActor.assumeIsolated {
                guard let self, self.capturePadStick?(Double(x), -Double(y)) != true else { return }
                if self.emits(.up) {
                    self.stickMoved(x: x, y: y, from: id)
                } else {
                    // tvOS: the focus engine steps for the stick; here only whether it is held (``HoldWatch``)
                    self.stickWatched(x: x, y: y, from: id)
                }
            }
        }
    }

    private func button(_ command: MenuCommand, _ controller: ObjectIdentifier) -> GCControllerButtonValueChangedHandler {
        { [weak self] _, _, pressed in MainActor.assumeIsolated { self?.padButton(command, pressed, controller) } }
    }

    private func padButton(_ command: MenuCommand, _ pressed: Bool, _ controller: ObjectIdentifier) {
        let source = AnyHashable([AnyHashable(controller), AnyHashable("\(command)")])
        if command == .options { return padOptions(pressed, from: source, device: controller) }
        if pressed { press(command, from: source, device: controller) } else { lift(source) }
    }

    /// The buttons of a virtual controller, as ``attach(_:)`` binds a real one's.
    private nonisolated static let virtualButtons: [(command: MenuCommand, key: PadKey?, down: @Sendable (ControllerState) -> Bool)] = [
        (.up, .up, { $0.buttons.contains(.up) }), (.down, .down, { $0.buttons.contains(.down) }),
        (.left, .left, { $0.buttons.contains(.left) }), (.right, .right, { $0.buttons.contains(.right) }),
        (.accept, .accept, { $0.buttons.contains(.a) }), (.back, .back, { $0.buttons.contains(.b) }),
        (.options, .space, { $0.buttons.contains(.x) }), (.toastAction, .shift, { $0.buttons.contains(.y) }),
        (.previousTab, .previous, { $0.buttons.contains(.leftShoulder) }), (.nextTab, .next, { $0.buttons.contains(.rightShoulder) }),
        (.previousSubTab, .accent, { $0.leftTrigger > 0x7F }), (.nextSubTab, nil, { $0.rightTrigger > 0x7F }),
        (.menu, nil, { $0.buttons.contains(.back) }), (.options, .done, { $0.buttons.contains(.play) }),
    ]

    /// The state of a controller that is no device of the system's (DELOS Geranos on the lower half of a seated iPhone Duo): what changed
    /// since its last state is pressed and lifted as on a real one, a held direction repeats, and the text keyboard gets its keys first.
    /// The same state again changes nothing. Its last state must be an empty one, so nothing stays held.
    public func virtualController(_ state: ControllerState, id: ObjectIdentifier) {
        let before = virtual[id] ?? ControllerState()
        guard state != before else { return }
        virtual[id] = state == ControllerState() ? nil : state
        for button in Self.virtualButtons {
            let pressed = button.down(state)
            guard pressed != button.down(before) else { continue }
            let captured = button.key.map { capturePadKey?($0, pressed) == true } ?? false
            // A key the text keyboard opened with is lifted while it is up
            if (!captured || !pressed), emits(button.command) { padButton(button.command, pressed, id) }
        }
        let stick = (x: Float(state.leftStickX) / Float(Int16.max), y: Float(state.leftStickY) / Float(Int16.max))
        guard (state.leftStickX, state.leftStickY) != (before.leftStickX, before.leftStickY) else { return }
        if capturePadStick?(Double(stick.x), -Double(stick.y)) != true { stickMoved(x: stick.x, y: stick.y, from: id) }
    }

    private static func stickSource(_ controller: ObjectIdentifier, _ direction: MenuCommand) -> AnyHashable {
        AnyHashable([AnyHashable("stick"), AnyHashable(controller), AnyHashable("\(direction)")])
    }

    private func attach(_ keyboard: GCKeyboard) {
        #if os(macOS)
        // The Mac's keys come from AppKit (``appKitKey(_:)``)
        return
        #else
        let id = ObjectIdentifier(keyboard)
        keyboard.keyboardInput?.keyChangedHandler = { [weak self] input, _, key, pressed in
            // A key with Command, Control or Option is a shortcut of the system or of the menu bar (Command-Tab), not ours
            let modified = [GCKeyCode.leftGUI, .rightGUI, .leftControl, .rightControl, .leftAlt, .rightAlt]
                .contains { input.button(forKeyCode: $0)?.isPressed == true }
            MainActor.assumeIsolated {
                guard let self else { return }
                let source = AnyHashable([AnyHashable(id), AnyHashable(key.rawValue)])
                guard pressed else { return self.lift(source) }
                guard let command = Self.keyCommand(key, typing: self.typing, modified: modified), self.emits(command) else { return }
                self.press(command, from: source, input: .keyboard, fromReturn: key == .returnOrEnter || key == .keypadEnter, device: id)
            }
        }
        #endif
    }

    /// The shell's keys (docs/ARCHITECTURE.md, "Input kind and the hints"): the arrows move, Return, Enter and Space are A,
    /// Escape is B, Tab the left menu button (the side menu), the menu key and O the right one (the context menu, X),
    /// F is Y (filter, search, the toast's action), [ and ] the shoulders (tabs), M the mute of the overview's video. The keys
    /// are positions (HID usages), so they are the same on every layout. While a text field is typed in ([typing]) only the
    /// arrows, Return, Space and Escape emit; a key with Command, Control or Option ([modified]) never does.
    nonisolated static func keyCommand(_ key: GCKeyCode, typing: Bool = false, modified: Bool = false) -> MenuCommand? {
        guard !modified else { return nil }
        switch key {
        case .upArrow: return .up
        case .downArrow: return .down
        case .leftArrow: return .left
        case .rightArrow: return .right
        case .returnOrEnter, .keypadEnter, .spacebar: return .accept
        case .escape: return .back
        default: break
        }
        guard !typing else { return nil }
        switch key {
        // W A S D move as the arrows do (Android's shell keys), except while a text field is typed in
        case .keyW: return .up
        case .keyA: return .left
        case .keyS: return .down
        case .keyD: return .right
        case .application, .keyO: return .options
        case .tab: return .menu
        case .keyF: return .toastAction
        case .openBracket: return .previousTab
        case .closeBracket: return .nextTab
        case .keyM: return .mute
        default: return nil
        }
    }

    /// The direction the stick is held in: a new direction past ``pressThreshold``, the held one until the stick comes
    /// back inside ``releaseThreshold``, nil at rest. The larger axis wins.
    nonisolated static func stickCommand(x: Float, y: Float, previous: MenuCommand?) -> MenuCommand? {
        let magnitude = max(abs(x), abs(y))
        if let previous, magnitude > releaseThreshold { return previous }
        guard magnitude >= pressThreshold else { return nil }
        if abs(x) >= abs(y) { return x > 0 ? .right : .left }
        // GameController's y grows upwards
        return y > 0 ? .up : .down
    }
}

/// What is connected.
public enum ConnectedControllers {
    /// Whether a game controller with a full gamepad is connected (the Siri Remote is a micro gamepad).
    public static var hasGamepad: Bool { GCController.controllers().contains { $0.extendedGamepad != nil } }
}

#if os(macOS)
/// The Mac window's key events, from the app's key monitor (`MacAppDelegate`), to what reads keys in the interface: the shell's
/// commands (``MenuInput``) and the tutorial's held F and stream menu chord (``TutorialButtons``).
@MainActor
public enum AppKitKeys {
    public static func dispatch(_ event: NSEvent) {
        MenuInput.appKitKeys?.appKitKey(event)
        TutorialButtons.active?.appKitKey(event)
    }
}
#endif
