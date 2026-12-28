#if DELOS_XBOX
import DelosCore
import DelosInput
import Foundation
import Synchronization

/// The controllers of an XBOX stream (the input half of XboxConnection.kt): every one is a controller of its own, and gyro aiming plays on the
/// first one, whose sensor (or the device's) it asks for. An XBOX takes nothing else: no touch, no keyboard, no mouse.
package final class XboxInput: StreamInputSink, @unchecked Sendable {
    private let lock = NSLock()
    private var run: XboxRun?
    /// The controllers that are there, one bit each. The first one always is.
    private var mask = 1
    private var aim = GyroAim()
    private var first = XboxPad()
    /// ``GyroAim/mode`` for the thread of the pictures, which must not wait for one that sends input (xs_transport.h).
    private let mode = Mutex("off")

    /// The stream that takes the input from now on; nil: none.
    func connect(_ run: XboxRun?) {
        lock.withLock {
            self.run = run
            run?.controllers(mask)
        }
    }

    /// Gyro aiming as the settings have it: "off", "aim" (while the left trigger is held) or "always", and the two sensitivities in percent. The
    /// stream menu changes them live. While it is on, the first controller's gyroscope is wanted at ``DelosInput/GyroAim/rateHz``.
    package func setGyroAim(mode: String, horizontal: Int, vertical: Int) {
        lock.withLock {
            aim.set(mode: mode, horizontal: horizontal, vertical: vertical)
            let mode = aim.mode
            self.mode.withLock { $0 = mode }
            sendFirst()
        }
    }

    package var gyroAimMode: String { mode.withLock { $0 } }

    private func known(_ controllers: Int) {
        let now = controllers | 1
        guard now != mask else { return }
        mask = now
        run?.controllers(now)
    }

    /// The first controller with its right stick as aimed. Up is positive on an XBOX and in the app, down in ``GyroAim``.
    private func sendFirst() {
        var pad = first
        pad.rightX = XboxPads.stick(aim.x)
        pad.rightY = XboxPads.stick(Self.flip(aim.y))
        run?.controller(0, pad)
    }

    private static func flip(_ value: Int16) -> Int16 { value == .min ? .max : -value }

    // MARK: - StreamInputSink

    package func sendControllerArrival(number: UInt8, activeGamepadMask: UInt16, type: ControllerType, supportedButtons: ControllerButtons,
                                       capabilities: ControllerCapabilities) throws(InputError) {
        lock.withLock { known(Int(activeGamepadMask) | 1 << Int(number & 15)) }
    }

    package func sendController(number: UInt8, activeGamepadMask: UInt16, state: ControllerState) throws(InputError) {
        lock.withLock {
            known(Int(activeGamepadMask))
            guard number == 0 else { run?.controller(Int(number), XboxPads.of(state)); return }
            aim.pad(x: state.rightStickX, y: Self.flip(state.rightStickY), leftTrigger: state.leftTrigger)
            first = XboxPads.of(state)
            sendFirst()
        }
    }

    package func sendControllerMotion(number: UInt8, sensor: MotionSensor, x: Float, y: Float, z: Float) throws(InputError) {
        let taken = lock.withLock {
            guard sensor == .gyroscope, aim.on else { return false }
            if number == 0 {
                aim.turn(x: x, y: y, z: z)
                if aim.aiming { sendFirst() }
            }
            return true
        }
        if !taken { throw .unsupportedByHost }
    }

    package func sendControllerBattery(number: UInt8, state: BatteryState, percentage: UInt8) throws(InputError) {}

    // MARK: - What only a PC has

    package func sendControllerTouch(number: UInt8, _ type: TouchEventType, pointerID: UInt32, x: Float, y: Float, pressure: Float) throws(InputError) { throw .unsupportedByHost }
    package func sendMouseMove(deltaX: Int16, deltaY: Int16) throws(InputError) { throw .unsupportedByHost }
    package func sendMouseButton(_ button: MouseButton, pressed: Bool) throws(InputError) { throw .unsupportedByHost }
    package func sendKey(code: Int16, pressed: Bool, modifiers: KeyModifiers, nonNormalized: Bool) throws(InputError) { throw .unsupportedByHost }
    package func sendText(_ text: String) throws(InputError) { throw .unsupportedByHost }
    package func sendServerCommand(_ id: UInt8) throws(InputError) { throw .unsupportedByHost }
    package func sendScroll(clicks: Int8) throws(InputError) { throw .unsupportedByHost }
    package func sendHorizontalScroll(clicks: Int8) throws(InputError) { throw .unsupportedByHost }
    package func sendHighResolutionScroll(amount: Int16) throws(InputError) { throw .unsupportedByHost }
    package func sendHighResolutionHorizontalScroll(amount: Int16) throws(InputError) { throw .unsupportedByHost }
    package func sendMousePosition(x: Int16, y: Int16, referenceWidth: Int16, referenceHeight: Int16) throws(InputError) { throw .unsupportedByHost }
    package func sendMouseMoveAsMousePosition(deltaX: Int16, deltaY: Int16, referenceWidth: Int16, referenceHeight: Int16) throws(InputError) { throw .unsupportedByHost }
    package func sendTouch(_ type: TouchEventType, pointerID: UInt32, x: Float, y: Float, pressureOrDistance: Float, contactAreaMajor: Float,
                           contactAreaMinor: Float, rotation: UInt16?) throws(InputError) { throw .unsupportedByHost }
    package func sendPen(_ type: TouchEventType, tool: PenTool, buttons: PenButtons, x: Float, y: Float, pressureOrDistance: Float, contactAreaMajor: Float,
                         contactAreaMinor: Float, rotation: UInt16?, tilt: UInt8?) throws(InputError) { throw .unsupportedByHost }
}
#endif
