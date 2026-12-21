import Foundation
import GameController
#if os(macOS)
import AppKit
#endif

/// The tutorial's stream lessons read what the shell's commands do not carry (`handleKey` of DELOS for Android's
/// `TutorialScreen.kt:323`): the Guide (Home) button going down and up, and the stream menu's own buttons held together.
/// It listens as ``MenuButtonCapture`` does, through each gamepad's profile-level `valueChangedHandler`, so
/// ``MenuInput``'s per-button handlers keep working next to it; Home asks the system to leave the button to the app, as a
/// stream does.
@MainActor
public final class TutorialButtons {
    /// Guide went down (true) or up (false).
    public var onGuide: (@MainActor (Bool) -> Void)?
    /// Dedicated rear-button release, used only by the tutorial's Deck control.
    public var onDeckR4Released: (@MainActor () -> Void)?
    /// The stream menu's buttons were pressed together and let go (``MenuShortcut``).
    public var onShortcut: (@MainActor () -> Void)?
    /// Y (a pad's north button) or the keyboard's F went down (true) or up (false): a tap skips a page, a hold the tutorial
    /// (`TutorialScreen.kt · handleKey`, KEYCODE_BUTTON_Y with its down and up times).
    public var onY: (@MainActor (Bool) -> Void)?
    /// The keyboard's stream menu shortcut, Control-Shift-M (``MenuKeyShortcut/completesChord(usage:held:)``), went down.
    public var onKeyboardMenu: (@MainActor () -> Void)?

    private var shortcut: MenuShortcut
    private var held: [ObjectIdentifier: Set<ShortcutButton>] = [:]
    private var guideDown: Set<ObjectIdentifier> = []
    private var rearDown: Set<ObjectIdentifier> = []
    private var yDown: Set<ObjectIdentifier> = []
    private var observers: [NSObjectProtocol] = []

    public init(menuButtons: Set<ShortcutButton>) {
        shortcut = MenuShortcut(buttons: menuButtons)
    }

    /// Starts listening to every controller, and to the ones connected later.
    public func start() {
        guard observers.isEmpty else { return }
        observers.append(NotificationCenter.default.addObserver(forName: .GCControllerDidConnect, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.attachAll() }
        })
        observers.append(NotificationCenter.default.addObserver(forName: .GCKeyboardDidConnect, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.attachKeyboard() }
        })
        attachAll()
        #if os(macOS)
        Self.active = self
        #else
        attachKeyboard()
        #endif
    }

    #if os(macOS)
    /// The tutorial listening now: the Mac's keys reach it from AppKit (``AppKitKeys``), as ``MenuInput``'s do.
    public private(set) static weak var active: TutorialButtons?

    /// A key event of the Mac's window: F (Y's key) down and up, and Control-Shift-M (``MenuKeyShortcut``).
    func appKitKey(_ event: NSEvent) {
        let id = ObjectIdentifier(Self.self)
        switch (event.type, event.keyCode) {
        case (.keyDown, 3) where !event.isARepeat && event.modifierFlags.isDisjoint(with: [.command, .control, .option]): y(true, from: id)
        case (.keyUp, 3): y(false, from: id)
        case (.keyDown, 46) where !event.isARepeat:
            let flags = event.modifierFlags
            var held: Set<Int> = []
            if flags.contains(.control) { held.insert(0xE0) }
            if flags.contains(.shift) { held.insert(0xE1) }
            if flags.contains(.command) { held.insert(0xE3) }
            if MenuKeyShortcut.completesChord(usage: MenuKeyShortcut.chordKey, held: held) { onKeyboardMenu?() }
        default: break
        }
    }
    #endif

    public func stop() {
        observers.forEach(NotificationCenter.default.removeObserver)
        observers.removeAll()
        for controller in GCController.controllers() { controller.extendedGamepad?.valueChangedHandler = nil }
        #if os(macOS)
        if Self.active === self { Self.active = nil }
        #else
        if let keyboard = GCKeyboard.coalesced?.keyboardInput {
            keyboard.button(forKeyCode: .keyF)?.pressedChangedHandler = nil
            keyboard.button(forKeyCode: .keyM)?.pressedChangedHandler = nil
        }
        #endif
        held.removeAll()
        guideDown.removeAll()
        rearDown.removeAll()
        yDown.removeAll()
    }

    /// The keyboard's F (Y's key) and M of the stream menu's shortcut, through their own per-key handlers, so ``MenuInput``'s
    /// keyboard handler keeps working next to them.
    private func attachKeyboard() {
        guard let keyboard = GCKeyboard.coalesced, let input = keyboard.keyboardInput else { return }
        let id = ObjectIdentifier(keyboard)
        input.button(forKeyCode: .keyF)?.pressedChangedHandler = { [weak self] _, _, pressed in
            MainActor.assumeIsolated { self?.y(pressed, from: id) }
        }
        input.button(forKeyCode: .keyM)?.pressedChangedHandler = { [weak self] _, _, pressed in
            let held = Set([GCKeyCode.leftControl, .rightControl, .leftShift, .rightShift, .leftAlt, .rightAlt, .leftGUI, .rightGUI]
                .filter { input.button(forKeyCode: $0)?.isPressed == true }.map { Int($0.rawValue) })
            MainActor.assumeIsolated {
                if pressed, MenuKeyShortcut.completesChord(usage: MenuKeyShortcut.chordKey, held: held) { self?.onKeyboardMenu?() }
            }
        }
    }

    private func y(_ pressed: Bool, from id: ObjectIdentifier) {
        guard pressed != yDown.contains(id) else { return }
        if pressed { yDown.insert(id) } else { yDown.remove(id) }
        onY?(pressed)
    }

    private func attachAll() {
        for controller in GCController.controllers() {
            guard let gamepad = controller.extendedGamepad else { continue }
            let id = ObjectIdentifier(controller)
            gamepad.buttonHome?.preferredSystemGestureState = .disabled
            gamepad.valueChangedHandler = { [weak self] gamepad, _ in
                let snapshot = GameInput.snapshot(gamepad)
                MainActor.assumeIsolated { self?.update(snapshot, from: id) }
            }
        }
    }

    func update(_ snapshot: GamepadSnapshot, from id: ObjectIdentifier) {
        if snapshot.home != guideDown.contains(id) {
            if snapshot.home { guideDown.insert(id) } else { guideDown.remove(id) }
            onGuide?(snapshot.home)
        }
        if snapshot.paddle4 {
            rearDown.insert(id)
        } else if rearDown.remove(id) != nil {
            onDeckR4Released?()
        }
        y(snapshot.y, from: id)
        held[id] = ShortcutButton.pressed(snapshot)
        let all = held.values.reduce(into: Set<ShortcutButton>()) { $0.formUnion($1) }
        if shortcut.update(all).open { onShortcut?() }
    }
}
