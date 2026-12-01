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

    private var shortcut: MenuShortcut
    private var held: [ObjectIdentifier: Set<ShortcutButton>] = [:]
    private var guideDown: Set<ObjectIdentifier> = []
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
        attachAll()
    }

    public func stop() {
        observers.forEach(NotificationCenter.default.removeObserver)
        observers.removeAll()
        for controller in GCController.controllers() { controller.extendedGamepad?.valueChangedHandler = nil }
        held.removeAll()
        guideDown.removeAll()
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
        held[id] = ShortcutButton.pressed(snapshot)
        let all = held.values.reduce(into: Set<ShortcutButton>()) { $0.formUnion($1) }
        if shortcut.update(all).open { onShortcut?() }
    }
}
