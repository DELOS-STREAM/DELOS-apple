import Foundation
import GameController

/// The tutorial's stream lessons read what the shell's commands do not carry (`handleKey` of DELOS for Android's
/// `TutorialScreen.kt:323`): the Guide (Home) button going down and up, and the stream menu's own buttons held together.
/// It listens as ``MenuButtonCapture`` does, through each gamepad's profile-level `valueChangedHandler`, so
/// ``MenuInput``'s per-button handlers keep working next to it; Home asks the system to leave the button to the app, as a
/// stream does.
@MainActor
public final class TutorialButtons {
    /// Guide went down (true) or up (false).
    public var onGuide: (@MainActor (Bool) -> Void)?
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
        attachKeyboard()
    }

    public func stop() {
        observers.forEach(NotificationCenter.default.removeObserver)
        observers.removeAll()
        for controller in GCController.controllers() { controller.extendedGamepad?.valueChangedHandler = nil }
        if let keyboard = GCKeyboard.coalesced?.keyboardInput {
            keyboard.button(forKeyCode: .keyF)?.pressedChangedHandler = nil
            keyboard.button(forKeyCode: .keyM)?.pressedChangedHandler = nil
        }
        held.removeAll()
        guideDown.removeAll()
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
        y(snapshot.y, from: id)
        held[id] = ShortcutButton.pressed(snapshot)
        let all = held.values.reduce(into: Set<ShortcutButton>()) { $0.formUnion($1) }
        if shortcut.update(all).open { onShortcut?() }
    }
}
