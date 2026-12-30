#if DEBUG && os(iOS)
import DelosCore
import Foundation
import GameController

/// `-DelosButtonProbe YES`: every element a controller has and every press as the system names it, on the console (`devicectl device process launch
/// --console`) and in the diagnostic log. For a controller whose buttons do not do what they should (DELOS-android#341).
@MainActor
public enum ButtonProbe {
    private static var observers: [NSObjectProtocol] = []

    public static func startIfAsked() {
        guard UserDefaults.standard.bool(forKey: "DelosButtonProbe"), observers.isEmpty else { return }
        observers.append(NotificationCenter.default.addObserver(forName: .GCControllerDidConnect, object: nil, queue: .main) { _ in
            MainActor.assumeIsolated { GCController.controllers().forEach(watch) }
        })
        observers.append(NotificationCenter.default.addObserver(forName: .GCKeyboardDidConnect, object: nil, queue: .main) { _ in
            MainActor.assumeIsolated { log("a keyboard connected: \(GCKeyboard.coalesced?.vendorName ?? "?")") }
        })
        GCController.controllers().forEach(watch)
        log("ready, \(GCController.controllers().count) controllers, keyboard \(GCKeyboard.coalesced != nil)")
        guard let keyboard = GCKeyboard.coalesced?.keyboardInput else { return }
        keyboard.keyChangedHandler = { _, _, key, pressed in MainActor.assumeIsolated { log("KEY \(key.rawValue) \(pressed ? "down" : "up")") } }
    }

    private static func watch(_ controller: GCController) {
        let profile = controller.physicalInputProfile
        for element in profile.allElements { element.preferredSystemGestureState = .disabled }
        log("\(controller.vendorName ?? "?") (\(controller.productCategory)), extended \(controller.extendedGamepad != nil)")
        for (name, button) in profile.buttons.sorted(by: { $0.key < $1.key }) {
            log("  has \(name) | \(button.localizedName ?? "-") | \(button.sfSymbolsName ?? "-") | system gesture \(button.isBoundToSystemGesture)")
        }
        controller.input.elementValueDidChangeHandler = { _, element in
            let names = element.aliases.sorted().joined(separator: ", ")
            guard let button = element as? any GCButtonElement else { return }
            let pressed = button.pressedInput.isPressed
            MainActor.assumeIsolated { log("PRESS \(names) \(pressed ? "down" : "up")") }
        }
    }

    private static func log(_ line: String) {
        DiagLog.i("ButtonProbe", line)
        print("ButtonProbe: \(line)")
        fflush(stdout)
    }
}
#endif
