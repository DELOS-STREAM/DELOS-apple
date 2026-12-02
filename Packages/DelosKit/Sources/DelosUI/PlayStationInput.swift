import DelosCore
import DelosInput
import DelosPlayStation
import Foundation

/// The stream's controller input as the console's controller state (PsConnection's input part of DELOS for Android): the
/// GameStream button set maps onto the DualSense's, sticks flip to the console's Y-down convention, motion and the touchpad
/// go along. Keyboard, mouse and text have no place on a console and are dropped. Player 1 only: Remote Play carries one
/// controller (DELOS-android #123).
final class PlayStationInput: StreamInputSink, @unchecked Sendable {
    private let lock = NSLock()
    private var state = PSControllerState()
    private var touches: [UInt32: PSTouch] = [:]
    private var streamRef: PSStream?
    // Gyro aiming (Android F5): the device's turn added to the right stick, always or while L2 is held, any game
    private var baseRx: Int16 = 0, baseRy: Int16 = 0
    private var aimHeld = false
    private var aimX: Float = 0, aimY: Float = 0
    private var gyroAim = "off"
    private var aimH: Float = 1, aimV: Float = 1.8
    private var orientation: [Float] = [0, 0, 0, 1]
    private var lastGyroNs: UInt64 = 0
    private let touchscreenTouchpad: Bool
    private var playStationController = true

    typealias SelectScheduler = @Sendable (Int, @escaping @Sendable () -> Void) -> Void
    private let scheduleSelect: SelectScheduler
    private let observeButtons: (@Sendable (UInt32) -> Void)?
    private var selectGeneration = 0
    private var selectDown: Int?
    private var selectPulse: Int?
    private var selectExtra: UInt32 = 0

    // PsConnection.kt:1092–1095
    private static let selectHoldMs = 500
    private static let tapPulseMs = 80

    init(touchscreenTouchpad: Bool = true, scheduleSelect: @escaping SelectScheduler = { delay, action in
        DispatchQueue.main.asyncAfter(deadline: .now() + .milliseconds(delay), execute: action)
    }, observeButtons: (@Sendable (UInt32) -> Void)? = nil) {
        self.touchscreenTouchpad = touchscreenTouchpad
        self.scheduleSelect = scheduleSelect
        self.observeButtons = observeButtons
    }

    /// Gyro aiming as the PlayStation settings have it: "off", "aim" (while L2 is held) or "always", and the two sensitivities
    /// in percent (sideways, up and down). The stream menu changes them live.
    func setGyroAim(mode: String, horizontal: Int, vertical: Int) {
        lock.withLock {
            gyroAim = ["off", "aim", "always"].contains(mode) ? mode : "off"
            aimH = Float(horizontal) / 100
            aimV = Float(vertical) / 100
        }
        update { s in s.rx = self.aimed(self.baseRx, self.aimX); s.ry = self.aimed(self.baseRy, self.aimY) }
    }

    /// A press of `button` that no controller made (the stream menu's Create): down now, up 120 ms later.
    func tap(_ button: PSButton) {
        update { $0.buttons |= button.mask }
        DispatchQueue.global().asyncAfter(deadline: .now() + 0.12) { [self] in update { $0.buttons &= ~button.mask } }
    }

    private var aiming: Bool { gyroAim == "always" || (gyroAim == "aim" && aimHeld) }
    private func aimed(_ base: Int16, _ offset: Float) -> Int16 {
        Int16(max(-32768, min(32767, Float(base) + (aiming ? offset : 0))))
    }

    var stream: PSStream? {
        get { lock.withLock { streamRef } }
        set { lock.withLock { streamRef = newValue } }
    }

    private func update(when isCurrent: () -> Bool = { true }, _ change: (inout PSControllerState) -> Void) {
        lock.withLock {
            guard isCurrent() else { return }
            change(&state)
            state.touches = Array(touches.values).sorted { $0.id < $1.id }
            var outgoing = state
            outgoing.buttons |= selectExtra
            // Enqueue in state order so a timer cannot publish an older press after its release.
            streamRef?.updateController(outgoing)
            observeButtons?(outgoing.buttons)
        }
    }

    static func buttons(_ b: ControllerButtons) -> UInt32 {
        var out: UInt32 = 0
        let map: [(ControllerButtons, PSButton)] = [
            (.a, .cross), (.b, .circle), (.x, .square), (.y, .triangle), (.up, .dpadUp), (.down, .dpadDown),
            (.left, .dpadLeft), (.right, .dpadRight), (.leftShoulder, .l1), (.rightShoulder, .r1), (.leftStick, .l3),
            (.rightStick, .r3), (.play, .options), (.back, .share), (.special, .ps), (.touchpad, .touchpad),
        ]
        for (from, to) in map where b.contains(from) { out |= to.mask }
        return out
    }

    func sendControllerArrival(number: UInt8, activeGamepadMask: UInt16, type: ControllerType, supportedButtons: ControllerButtons,
                               capabilities: ControllerCapabilities) throws(InputError) {
        guard number == 0 else { return }
        lock.withLock {
            let isPlayStation = type == .playStation
            if playStationController != isPlayStation {
                selectDown = nil
                selectPulse = nil
                selectExtra = 0
            }
            playStationController = isPlayStation
        }
    }

    func sendController(number: UInt8, activeGamepadMask: UInt16, state c: ControllerState) throws(InputError) {
        guard number == 0 else { return }
        update { s in
            s.buttons = Self.buttons(c.buttons)
            if !playStationController {
                s.buttons &= ~PSButton.share.mask
                handheldSelect(down: c.buttons.contains(.back))
            }
            s.l2 = Int(c.leftTrigger)
            s.r2 = Int(c.rightTrigger)
            // GameStream sticks are Y-up, the console's Y-down
            s.lx = c.leftStickX
            s.ly = c.leftStickY == .min ? .max : -c.leftStickY
            baseRx = c.rightStickX
            baseRy = c.rightStickY == .min ? .max : -c.rightStickY
            aimHeld = c.leftTrigger > Self.aimTrigger
            s.rx = aimed(baseRx, aimX)
            s.ry = aimed(baseRy, aimY)
        }
    }

    // PsConnection.kt:486–493,503–524. Called with the state lock held; the scheduler must not run work inline.
    private func handheldSelect(down: Bool) {
        if down, selectDown == nil {
            selectGeneration += 1
            let press = selectGeneration
            selectDown = press
            scheduleSelect(Self.selectHoldMs) { [weak self] in
                guard let self else { return }
                self.update(when: { self.selectDown == press }) { _ in
                    self.selectPulse = nil
                    self.selectExtra = PSButton.share.mask
                }
            }
        } else if !down, selectDown != nil {
            selectDown = nil
            if selectExtra == PSButton.share.mask {
                selectExtra = 0
            } else {
                selectGeneration += 1
                let pulse = selectGeneration
                selectPulse = pulse
                selectExtra = PSButton.touchpad.mask
                scheduleSelect(Self.tapPulseMs) { [weak self] in
                    guard let self else { return }
                    self.update(when: { self.selectPulse == pulse }) { _ in
                        self.selectPulse = nil
                        self.selectExtra = 0
                    }
                }
            }
        }
    }

    func sendControllerMotion(number: UInt8, sensor: MotionSensor, x: Float, y: Float, z: Float) throws(InputError) {
        guard number == 0 else { return }
        update { s in
            switch sensor {
            // GameStream's gyroscope is in degrees per second, the console's in radians per second
            case .gyroscope:
                let k = Float.pi / 180
                s.gyroX = x * k; s.gyroY = y * k; s.gyroZ = z * k
                let now = DispatchTime.now().uptimeNanoseconds
                let dt = lastGyroNs == 0 ? 0 : min(0.1, Float(now - lastGyroNs) / 1e9)
                lastGyroNs = now
                integrate(s.gyroX, s.gyroY, s.gyroZ, dt)
                s.orientX = orientation[0]; s.orientY = orientation[1]; s.orientZ = orientation[2]; s.orientW = orientation[3]
                if gyroAim != "off" {
                    // x is up tilt, z negative turning left, y positive rolling left: turning and rolling both aim sideways;
                    // below 1.5 deg/s nothing moves, past it the stick starts at the games' usual dead zone
                    let turn = z - y, tilt = -x
                    if hypotf(turn, tilt) < Self.aimNoise { aimX = 0; aimY = 0 } else {
                        let vx = turn * aimH, vy = tilt * aimV
                        let speed = max(hypotf(vx, vy), 1e-3)
                        let stick = min(32767, Self.aimDeadZone + max(0, speed - Self.aimNoise) * Self.aimScale)
                        aimX = vx / speed * stick
                        aimY = vy / speed * stick
                    }
                    if aiming { s.rx = aimed(baseRx, aimX); s.ry = aimed(baseRy, aimY) }
                }
            // GameStream's accelerometer is in m/s², the console's in g
            case .accelerometer:
                let g: Float = 9.80665
                s.accelX = x / g; s.accelY = y / g; s.accelZ = z / g
            @unknown default: break
            }
        }
    }

    /// The orientation quaternion integrated from the gyro (the console wants one in its state packet).
    private func integrate(_ gx: Float, _ gy: Float, _ gz: Float, _ dt: Float) {
        let rate = (gx * gx + gy * gy + gz * gz).squareRoot()
        let angle = rate * dt
        guard angle > 0 else { return }
        let sn = sin(angle / 2) / rate
        let dq: [Float] = [gx * sn, gy * sn, gz * sn, cos(angle / 2)]
        let q = orientation
        let r: [Float] = [
            q[3] * dq[0] + q[0] * dq[3] + q[1] * dq[2] - q[2] * dq[1],
            q[3] * dq[1] - q[0] * dq[2] + q[1] * dq[3] + q[2] * dq[0],
            q[3] * dq[2] + q[0] * dq[1] - q[1] * dq[0] + q[2] * dq[3],
            q[3] * dq[3] - q[0] * dq[0] - q[1] * dq[1] - q[2] * dq[2],
        ]
        let n = (r[0] * r[0] + r[1] * r[1] + r[2] * r[2] + r[3] * r[3]).squareRoot()
        orientation = r.map { $0 / n }
    }

    private static let aimNoise: Float = 1.5
    private static let aimDeadZone: Float = 6000
    private static let aimScale: Float = 32767 / 40
    private static let aimTrigger: UInt8 = 64

    func sendControllerBattery(number: UInt8, state: BatteryState, percentage: UInt8) throws(InputError) {}

    func sendControllerTouch(number: UInt8, _ type: TouchEventType, pointerID: UInt32, x: Float, y: Float,
                             pressure: Float) throws(InputError) {
        guard number == 0 else { return }
        // The DualSense touchpad's 1920 × 943 grid
        let touch = PSTouch(id: Int(pointerID & 0x7F), x: Int((x * 1919).rounded()), y: Int((y * 942).rounded()))
        lock.withLock {
            switch type {
            case .up, .cancel, .cancelAll: touches[pointerID] = nil
            default: touches[pointerID] = touch
            }
        }
        update { _ in }
    }

    func sendMouseMove(deltaX: Int16, deltaY: Int16) throws(InputError) {}
    func sendMouseButton(_ button: MouseButton, pressed: Bool) throws(InputError) {}
    func sendKey(code: Int16, pressed: Bool, modifiers: KeyModifiers, nonNormalized: Bool) throws(InputError) {}
    func sendText(_ text: String) throws(InputError) {}
    func sendServerCommand(_ id: UInt8) throws(InputError) {}
    func sendScroll(clicks: Int8) throws(InputError) {}
    func sendHorizontalScroll(clicks: Int8) throws(InputError) {}
    func sendHighResolutionScroll(amount: Int16) throws(InputError) {}
    func sendHighResolutionHorizontalScroll(amount: Int16) throws(InputError) {}
    func sendMousePosition(x: Int16, y: Int16, referenceWidth: Int16, referenceHeight: Int16) throws(InputError) {}
    func sendMouseMoveAsMousePosition(deltaX: Int16, deltaY: Int16, referenceWidth: Int16, referenceHeight: Int16) throws(InputError) {}
    func sendTouch(_ type: TouchEventType, pointerID: UInt32, x: Float, y: Float, pressureOrDistance: Float,
                   contactAreaMajor: Float, contactAreaMinor: Float, rotation: UInt16?) throws(InputError) {
        guard touchscreenTouchpad else { return }
        try sendControllerTouch(number: 0, type, pointerID: pointerID, x: x, y: y, pressure: pressureOrDistance)
    }
    func sendPen(_ type: TouchEventType, tool: PenTool, buttons: PenButtons, x: Float, y: Float, pressureOrDistance: Float,
                 contactAreaMajor: Float, contactAreaMinor: Float, rotation: UInt16?, tilt: UInt8?) throws(InputError) {}
}
