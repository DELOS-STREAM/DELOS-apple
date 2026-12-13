#if os(macOS)
import DelosCore
import Foundation
import GameController
import IOKit.hid

/// The rumble of a wired Razer Kishi V3 Pro / V3 Pro XL on a Mac, ported from DELOS for Android's `RazerHapticsOutput.kt`
/// (docs/RUMBLE.md of DELOS for Android, "Razer Kishi haptics"). GameController drives the gamepad and lists handle motors that
/// do nothing on this pad: its motors sit on a separate HID interface, "Razer HD Haptics Specifications" (usage page 0x0E,
/// interface 2 on an Apple host). This output opens that interface through IOKit, non-exclusively (the gamepad stays with
/// GameController), and plays the rumble on it as ``RazerHapticsStream`` frames (only frames, one every 30 ms while it
/// rumbles, a silent frame on stop, nothing while idle, the echo watchdog).
///
/// One output for the app: the ``ControllerHaptics`` of a Kishi set its two channels (left = heavy, right = light) through
/// ``KishiHIDChannel``. Matching starts with the first Kishi controller; unplugging (also the pad's own sleep) drops the
/// device and plugging it back opens it again. The sandbox needs `com.apple.security.device.usb`.
@MainActor
public final class KishiHIDHaptics {
    public static let shared = KishiHIDHaptics()

    private var manager: IOHIDManager?
    private var opened: Opened?
    private var levels = [0, 0]
    /// Called once when an open pad stops answering frames (it needs to be unplugged and plugged in again).
    public var onDead: (@MainActor () -> Void)?

    /// Whether a Kishi's haptics are open and answering.
    public var available: Bool { opened.map { !$0.stream.isDead } ?? false }

    /// Whether [controller] is a Razer Kishi (its name says so; GameController does not expose USB ids).
    static func isKishi(_ controller: GCController) -> Bool {
        isKishi(productCategory: controller.productCategory, vendorName: controller.vendorName)
    }

    nonisolated static func isKishi(productCategory: String, vendorName: String?) -> Bool {
        [productCategory, vendorName ?? ""].contains { $0.lowercased().contains("kishi") }
    }

    /// Starts watching for a Kishi's haptics interface; opens one that is plugged in. Idempotent.
    func start() {
        guard manager == nil else { return }
        let manager = IOHIDManagerCreate(kCFAllocatorDefault, IOOptionBits(kIOHIDOptionsTypeNone))
        let matches: [[String: Any]] = [RazerHaptics.productKishiV3Pro, RazerHaptics.productKishiV3ProXLApple,
                                         RazerHaptics.productKishiV3ProXL].map {
            [kIOHIDVendorIDKey: RazerHaptics.vendorID, kIOHIDProductIDKey: $0, kIOHIDPrimaryUsagePageKey: RazerHaptics.usagePage]
        }
        IOHIDManagerSetDeviceMatchingMultiple(manager, matches as CFArray)
        let context = Unmanaged.passUnretained(self).toOpaque()
        IOHIDManagerRegisterDeviceMatchingCallback(manager, { context, _, _, device in
            guard let context else { return }
            let haptics = Unmanaged<KishiHIDHaptics>.fromOpaque(context).takeUnretainedValue()
            MainActor.assumeIsolated { haptics.attach(device) }
        }, context)
        IOHIDManagerRegisterDeviceRemovalCallback(manager, { context, _, _, device in
            guard let context else { return }
            let haptics = Unmanaged<KishiHIDHaptics>.fromOpaque(context).takeUnretainedValue()
            MainActor.assumeIsolated { haptics.detach(device) }
        }, context)
        IOHIDManagerScheduleWithRunLoop(manager, CFRunLoopGetMain(), CFRunLoopMode.commonModes.rawValue)
        let result = IOHIDManagerOpen(manager, IOOptionBits(kIOHIDOptionsTypeNone))
        if result != kIOReturnSuccess {
            DiagLog.w("Rumble", "Razer haptics: cannot watch for the Kishi's haptics (IOHIDManagerOpen \(String(format: "0x%08x", UInt32(bitPattern: result))))")
        }
        self.manager = manager
    }

    /// Plays [amplitude] (0-255) on [channel] (0 = left/heavy, 1 = right/light) from now on.
    func set(channel: Int, amplitude: Int) {
        levels[channel] = max(0, min(255, amplitude))
        opened?.stream.setLevels(left: levels[0], right: levels[1])
    }

    private func attach(_ device: IOHIDDevice) {
        guard opened == nil else { return }
        let result = IOHIDDeviceOpen(device, IOOptionBits(kIOHIDOptionsTypeNone))
        guard result == kIOReturnSuccess else {
            DiagLog.w("Rumble", "Razer haptics: cannot open the Kishi's haptics (IOHIDDeviceOpen \(String(format: "0x%08x", UInt32(bitPattern: result))))")
            return
        }
        let opened = Opened(device: device) { [weak self] in
            DiagLog.w("Rumble", "Razer haptics: the Kishi stopped answering frames; it needs to be replugged")
            Task { @MainActor in self?.onDead?() }
        }
        self.opened = opened
        let product = IOHIDDeviceGetProperty(device, kIOHIDProductKey as CFString) as? String ?? "Razer Kishi"
        DiagLog.i("Rumble", "Razer haptics: \(product) open")
    }

    private func detach(_ device: IOHIDDevice) {
        guard let current = opened, current.device === device else { return }
        opened = nil
        current.close()
        DiagLog.i("Rumble", "Razer haptics: the Kishi's haptics went away (unplugged)")
    }

    /// An open haptics interface: its stream and transport, and the echo callback's buffer.
    private final class Opened {
        let device: IOHIDDevice
        let stream: RazerHapticsStream
        private let transport: HIDTransport

        init(device: IOHIDDevice, onDead: @escaping @Sendable () -> Void) {
            self.device = device
            transport = HIDTransport(device: device, onDead: onDead)
            stream = RazerHapticsStream(transport: transport)
            transport.stream = stream
            transport.listen()
        }

        func close() {
            stream.close()
            transport.stopTicks()
            IOHIDDeviceClose(device, IOOptionBits(kIOHIDOptionsTypeNone))
        }
    }
}

/// The stream's transport on a Mac: output report 2 through `IOHIDDeviceSetReport`, the 30 ms clock on the main queue (where
/// the device's callbacks run too), the pad's echo through the input report callback.
private final class HIDTransport: RazerHapticsTransport, @unchecked Sendable {
    let device: IOHIDDevice
    weak var stream: RazerHapticsStream?
    private let onDead: @Sendable () -> Void
    private var timer: DispatchSourceTimer?
    private let buffer = UnsafeMutablePointer<UInt8>.allocate(capacity: RazerHaptics.reportSize)

    init(device: IOHIDDevice, onDead: @escaping @Sendable () -> Void) {
        self.device = device
        self.onDead = onDead
    }

    deinit {
        timer?.cancel()
        buffer.deallocate()
    }

    /// Counts the pad's answers to frames (input report 1 echoing them).
    func listen() {
        let context = Unmanaged.passUnretained(self).toOpaque()
        IOHIDDeviceRegisterInputReportCallback(device, buffer, RazerHaptics.reportSize, { context, _, _, _, _, report, length in
            guard let context else { return }
            let transport = Unmanaged<HIDTransport>.fromOpaque(context).takeUnretainedValue()
            let bytes = [UInt8](UnsafeBufferPointer(start: report, count: length))
            if RazerHaptics.isEcho(bytes, length: length) { transport.stream?.echo() }
        }, context)
    }

    func send(_ report: [UInt8]) -> Bool {
        report.withUnsafeBufferPointer {
            IOHIDDeviceSetReport(device, kIOHIDReportTypeOutput, CFIndex(report[0]), $0.baseAddress!, report.count)
        } == kIOReturnSuccess
    }

    func startTicks() {
        timer?.cancel()
        let source = DispatchSource.makeTimerSource(queue: .main)
        let period = DispatchTimeInterval.milliseconds(RazerHaptics.frameMilliseconds)
        source.schedule(deadline: .now() + period, repeating: period, leeway: .milliseconds(2))
        source.setEventHandler { [weak self] in self?.stream?.tick() }
        source.resume()
        timer = source
    }

    func stopTicks() {
        timer?.cancel()
        timer = nil
    }

    func dead() {
        onDead()
    }
}

/// One channel of the Kishi as a ``ControllerHaptics`` motor: the motor's translated amplitude goes to ``KishiHIDHaptics``.
/// Steady only: a pulsed feel plays as its steady level (the frames carry no on/off pattern of their own).
@MainActor
final class KishiHIDChannel: HapticMotorOutput {
    private let channel: Int
    var interrupted: (@MainActor () -> Void)?

    init(channel: Int) { self.channel = channel }

    func set(amplitude: Int, pulseMilliseconds: Double, sharpness: Float?) throws {
        KishiHIDHaptics.shared.set(channel: channel, amplitude: amplitude)
    }

    func stop() throws {
        KishiHIDHaptics.shared.set(channel: channel, amplitude: 0)
    }
}
#endif
