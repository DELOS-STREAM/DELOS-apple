import DelosCore

/// What a controller's arrival tells the PC (`PadArrival.kt` of DELOS for Android, one rule for every platform). The PC
/// builds its virtual controller from it: with Sunshine's automatic gamepad type a PlayStation type, or any other controller
/// that announces motion sensors or a touchpad, becomes a DualShock 4 or DualSense; everything else an Xbox 360 controller.
/// Vibepollo's DualSense is a USB controller with its own audio device, which can take the game's sound and turn its rumble
/// into DualSense haptics, so a controller that is not a PlayStation one announces motion only when the player asks for it
/// (``ownMotion(type:motionSensors:otherPads:)``).
public enum PadArrival {
    /// The controller's type (`PadArrival.kt:17`): by its family, which GameController gives by the gamepad's class or,
    /// for a pad without one, by its name (``PadDescriptor/family``; a PlayStation name under another vendor is still a
    /// PlayStation pad). GameController shows no vendor id and has no SDL list, so any other pad is
    /// ``ControllerType/unknown``.
    public static func type(_ family: PadFamily) -> ControllerType {
        switch family {
        case .xbox: .xbox
        case .dualSense, .dualShock: .playStation
        case .nintendo: .nintendo
        case .generic: .unknown
        }
    }

    /// Whether a controller of `type` uses and announces its own gyroscope and accelerometer (`PadArrival.kt:31`):
    /// "External gamepad gyroscope" (`motionSensors`) on, and the controller a PlayStation one or "Gyroscope on other
    /// gamepads" (`otherPads`, off by default) on, as the PC then shows that controller as a PlayStation one.
    public static func ownMotion(type: ControllerType, motionSensors: Bool, otherPads: Bool) -> Bool {
        motionSensors && (type == .playStation || otherPads)
    }

    /// The type the PC is told (`PadArrival.kt:35`): a controller that is not a PlayStation one but has motion is
    /// ``ControllerType/unknown``, so the PC emulates one that has.
    public static func reportedType(_ type: ControllerType, motion: Bool) -> ControllerType {
        type != .playStation && motion ? .unknown : type
    }
}
