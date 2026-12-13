import GameController

extension RazerHaptics {
    /// Whether [controller] is a Razer Kishi V3 Pro or V3 Pro XL (``isKishi(productCategory:vendorName:)``).
    static func isKishi(_ controller: GCController) -> Bool {
        isKishi(productCategory: controller.productCategory, vendorName: controller.vendorName)
    }

    /// Whether [controller] is a Razer Kishi V3 Pro XL (``hasSensa(productCategory:vendorName:)``).
    static func hasSensa(_ controller: GCController) -> Bool {
        hasSensa(productCategory: controller.productCategory, vendorName: controller.vendorName)
    }

    /// Whether a connected controller is a Kishi V3 Pro XL: a console's DualSense haptics play on it as Sensa HD frames, which
    /// the rumble feel presets do not shape.
    public static var sensaConnected: Bool { GCController.controllers().contains { hasSensa($0) } }
}

#if os(macOS) || os(iOS)
/// One channel of a Razer Kishi as a ``ControllerHaptics`` motor: the motor's translated amplitude goes to the Kishi's
/// haptics, ``KishiHIDHaptics`` on a Mac and ``KishiDriverHaptics`` on an iPad. Steady only: a pulsed feel plays as its
/// steady level (the frames carry no on/off pattern of their own).
@MainActor
final class KishiChannel: HapticMotorOutput {
    private let channel: Int
    var interrupted: (@MainActor () -> Void)?

    /// [channel]: 0 = left (heavy), 1 = right (light).
    init(channel: Int) { self.channel = channel }

    func set(amplitude: Int, pulseMilliseconds: Double, sharpness: Float?) throws {
        Self.play(channel, amplitude)
    }

    func stop() throws {
        Self.play(channel, 0)
    }

    private static func play(_ channel: Int, _ amplitude: Int) {
        #if os(macOS)
        KishiHIDHaptics.shared.set(channel: channel, amplitude: amplitude)
        #else
        KishiDriverHaptics.shared.set(channel: channel, amplitude: amplitude)
        #endif
    }
}
#endif
