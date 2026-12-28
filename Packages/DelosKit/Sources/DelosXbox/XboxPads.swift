#if DELOS_XBOX
import DelosCore

/// The app's controller state (8-bit triggers, sticks with up positive) as an XBOX takes it (XboxPads.kt).
enum XboxPads {
    private static let buttons: [(ControllerButtons, UInt16)] = [
        (.a, XboxButton.a), (.b, XboxButton.b), (.x, XboxButton.x), (.y, XboxButton.y),
        (.up, XboxButton.up), (.down, XboxButton.down), (.left, XboxButton.left), (.right, XboxButton.right),
        (.leftShoulder, XboxButton.lb), (.rightShoulder, XboxButton.rb), (.leftStick, XboxButton.ls), (.rightStick, XboxButton.rs),
        (.play, XboxButton.menu), (.back, XboxButton.view), (.special, XboxButton.xbox),
    ]

    static func of(_ state: ControllerState) -> XboxPad {
        XboxPad(buttons: buttons.reduce(0) { state.buttons.contains($1.0) ? $0 | $1.1 : $0 },
                leftTrigger: trigger(state.leftTrigger), rightTrigger: trigger(state.rightTrigger),
                leftX: stick(state.leftStickX), leftY: stick(state.leftStickY), rightX: stick(state.rightStickX), rightY: stick(state.rightStickY))
    }

    /// 0..255 to 0..65535, the ends on the ends.
    private static func trigger(_ value: UInt8) -> UInt16 { UInt16(value) * 257 }

    static func stick(_ value: Int16) -> Int16 { max(value, -32767) }
}
#endif
