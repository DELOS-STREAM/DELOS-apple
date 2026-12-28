import Foundation

/// Gyro aiming (GyroAim.kt of DELOS for Android): the device's turn added to the right stick, always or while the left trigger is held, for
/// any game. A console's input gives it the pad's own stick (``pad(x:y:leftTrigger:)``) and the turns (``turn(x:y:z:)``) and sends ``x`` and
/// ``y``. Stick units, down positive.
public struct GyroAim: Sendable {
    /// "off", "aim" (while the left trigger is held) or "always".
    public private(set) var mode = "off"
    // Stick units per deg/s past the game's dead zone at 100 %: full deflection at 40 deg/s
    private var horizontal: Float = 1
    private var vertical: Float = 1.8
    private var baseX: Int16 = 0, baseY: Int16 = 0
    private var held = false
    private var aimX: Float = 0, aimY: Float = 0

    public init() {}

    public var on: Bool { mode != "off" }
    public var aiming: Bool { mode == "always" || (mode == "aim" && held) }
    public var x: Int16 { aimed(baseX, aimX) }
    public var y: Int16 { aimed(baseY, aimY) }

    private func aimed(_ base: Int16, _ offset: Float) -> Int16 { Int16(max(-32768, min(32767, Float(base) + (aiming ? offset : 0)))) }

    /// The mode ("off" for one there is not) and the sensitivity in percent, sideways and up and down.
    public mutating func set(mode: String, horizontal: Int, vertical: Int) {
        self.mode = ["off", "aim", "always"].contains(mode) ? mode : "off"
        self.horizontal = Float(horizontal) / 100
        self.vertical = Float(vertical) / 100
    }

    /// The pad's own right stick, and its left trigger, which aims once it is past a quarter.
    public mutating func pad(x: Int16, y: Int16, leftTrigger: UInt8) {
        baseX = x
        baseY = y
        held = leftTrigger > Self.trigger
    }

    /// The device turns, in deg/s: `x` is up tilt, `z` is negative turning left (yaw about the device's own vertical axis), `y` is positive
    /// rolling left; turning and rolling both aim sideways. Below 1.5 deg/s (sensor noise) nothing moves; past it the stick starts at the
    /// games' usual dead zone, so a slow turn already aims.
    public mutating func turn(x: Float, y: Float, z: Float) {
        let turn = z - y, tilt = -x
        guard hypotf(turn, tilt) >= Self.noise else { aimX = 0; aimY = 0; return }
        // Each axis by its own sensitivity: tilting up and down is a smaller wrist movement than turning
        let vx = turn * horizontal, vy = tilt * vertical
        let speed = max(hypotf(vx, vy), 1e-3)
        let stick = min(32767, Self.deadZone + max(0, speed - Self.noise) * Self.scale)
        aimX = vx / speed * stick
        aimY = vy / speed * stick
    }

    private static let trigger: UInt8 = 64
    private static let noise: Float = 1.5
    private static let deadZone: Float = 6000
    private static let scale: Float = 32767 / 40

    /// How often the motion sensor is asked to report.
    public static let rateHz: UInt16 = 200
}
