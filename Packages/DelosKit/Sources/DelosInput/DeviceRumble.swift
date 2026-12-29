/// Player 1's rumble as the host sent it last, and whether this device plays it in place of a gamepad (`ControllerHandler.rumbleDevice` of DELOS for Android).
struct DeviceRumble {
    var low: UInt16 = 0, high: UInt16 = 0
    /// Player 1 has a gamepad, and one that rumbles.
    var hasPad = false, padRumbles = false
    private(set) var plays = false

    /// The game holds a rumble.
    var held: Bool { low != 0 || high != 0 }

    /// What the device plays from now on; nil: nothing changes for it. Without a gamepad the rumble belongs to the touch controls ([touch]: whether they
    /// let the game vibrate; nil: they are off), and a gamepad that cannot rumble may have it played here. Where nobody asks for it any more it ends.
    mutating func next(_ configuration: RumbleConfiguration, touch: Bool?) -> (low: UInt16, high: UInt16)? {
        let wanted = if !hasPad, let touch { configuration.enabled && touch } else { configuration.usesDevice(controllerCanRumble: padRumbles, controllerNumber: 0) }
        guard wanted || plays else { return nil }
        plays = wanted && held
        return wanted ? (low, high) : (0, 0)
    }

    /// The motor was stopped from outside (the menu, the end).
    mutating func stop() { plays = false }
}
