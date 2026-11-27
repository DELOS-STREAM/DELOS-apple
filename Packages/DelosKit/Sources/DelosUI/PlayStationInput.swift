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

    var stream: PSStream? {
        get { lock.withLock { streamRef } }
        set { lock.withLock { streamRef = newValue } }
    }

    private func update(_ change: (inout PSControllerState) -> Void) {
        let (s, target) = lock.withLock { () -> (PSControllerState, PSStream?) in
            change(&state)
            state.touches = Array(touches.values).sorted { $0.id < $1.id }
            return (state, streamRef)
        }
        target?.updateController(s)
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
                               capabilities: ControllerCapabilities) throws(InputError) {}

    func sendController(number: UInt8, activeGamepadMask: UInt16, state c: ControllerState) throws(InputError) {
        guard number == 0 else { return }
        update { s in
            s.buttons = Self.buttons(c.buttons)
            s.l2 = Int(c.leftTrigger)
            s.r2 = Int(c.rightTrigger)
            // GameStream sticks are Y-up, the console's Y-down
            s.lx = c.leftStickX
            s.ly = c.leftStickY == .min ? .max : -c.leftStickY
            s.rx = c.rightStickX
            s.ry = c.rightStickY == .min ? .max : -c.rightStickY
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
            // GameStream's accelerometer is in m/s², the console's in g
            case .accelerometer:
                let g: Float = 9.80665
                s.accelX = x / g; s.accelY = y / g; s.accelZ = z / g
            @unknown default: break
            }
        }
    }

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
                   contactAreaMajor: Float, contactAreaMinor: Float, rotation: UInt16?) throws(InputError) {}
    func sendPen(_ type: TouchEventType, tool: PenTool, buttons: PenButtons, x: Float, y: Float, pressureOrDistance: Float,
                 contactAreaMajor: Float, contactAreaMinor: Float, rotation: UInt16?, tilt: UInt8?) throws(InputError) {}
}
