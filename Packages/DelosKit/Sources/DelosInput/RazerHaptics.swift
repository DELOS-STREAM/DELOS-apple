/// The haptics of the Razer Kishi V3 Pro and V3 Pro XL, ported 1:1 from DELOS for Android's `RazerHaptics.java`
/// (binding/input/razer). The motors are not driven by the gamepad interface: they sit on a separate USB HID interface,
/// "Razer HD Haptics Specifications" (usage page 0x0E), that takes Razer's own frames. Protocol from
/// github.com/Mokomis/rumblebridge (MIT), `rumblebridged.c send_frame` and `frames.py`, checked on the XL (Android and macOS).
///
/// Every write is the 64-byte output report 2: `02 | 13 | 00 | 01 | 0E | 15-byte frame | 44 x 00` (report id, length of
/// what follows the length byte, a zero, fragment 1, command 0x0E = stream frame). The frame is bit-packed, most significant
/// bit first: 7 bits duration in ms, then for each of the two channels (left = heavy motor, right = light motor) a 1 bit (a
/// band follows), four times a 6-bit amplitude and a 7-bit frequency index, a 0 bit (no more bands) and a 0 bit (no
/// transients). The pad answers every frame with input report 1 echoing it.
///
/// No platform types: every DELOS for Apple output to the Kishi (the Mac's IOHID output, the iPad's haptics driver) writes
/// what ``report(left:right:)`` builds. Only ``report(left:right:)`` may build what is written to the interface; see
/// ``RazerHapticsStream`` for the device rules.
public enum RazerHaptics {
    /// Razer's USB vendor id.
    public static let vendorID = 0x1532
    /// Kishi V3 Pro (haptics on interface 4).
    public static let productKishiV3Pro = 0x0724
    /// Kishi V3 Pro XL as an Apple host sees it (haptics on interface 2).
    public static let productKishiV3ProXLApple = 0x0728
    /// Kishi V3 Pro XL as Android and Linux see it (haptics on interface 4, the gamepad on xpad).
    public static let productKishiV3ProXL = 0x0729

    /// The HID usage page of the haptics interface.
    public static let usagePage = 0x0E
    /// The haptics collection's usage on that page.
    public static let usage = 0x2000
    /// The output report that carries frames, and the input report that echoes them.
    public static let outputReportID: UInt8 = 0x02
    public static let echoReportID: UInt8 = 0x01
    /// Report id included: every report on the interface is this long.
    public static let reportSize = 64
    /// The only command DELOS ever sends: a stream frame.
    public static let commandFrame: UInt8 = 0x0E
    /// Bytes of the bit-packed frame.
    public static let frameBytes = 15
    /// How long one frame plays, and how often a frame is sent while the pad rumbles.
    public static let frameMilliseconds = 30
    /// Frequency index of the left (heavy) channel: about 59 Hz, the strongest point on the V3 Pro.
    public static let heavyFrequency = 10
    /// Frequency index of the right (light) channel: about 132 Hz, the second peak.
    public static let lightFrequency = 35
    /// Highest 6-bit amplitude of a band.
    public static let maxFrameAmplitude = 63
    /// Frames in a row without an echo after which the pad counts as not answering (300 ms of rumble); the frames go on.
    public static let silentAfterUnanswered = 10
    /// Frames in a row without an echo after which the user is told to replug the pad (10 s of rumble).
    public static let deadAfterUnanswered = 10_000 / frameMilliseconds

    /// Whether [vendorID]:[productID] is a Kishi whose haptics DELOS drives.
    public static func isKishi(vendorID: Int, productID: Int) -> Bool {
        vendorID == Self.vendorID
            && (productID == productKishiV3Pro || productID == productKishiV3ProXL || productID == productKishiV3ProXLApple)
    }

    /// Whether a controller GameController names [productCategory] / [vendorName] is a Kishi V3 Pro or V3 Pro XL, the pads
    /// whose haptics DELOS drives (GameController exposes no USB ids; an Apple host names them "Razer Kishi V3 Pro XL").
    public static func isKishi(productCategory: String, vendorName: String?) -> Bool {
        [productCategory, vendorName ?? ""].contains { $0.lowercased().contains("kishi v3 pro") }
    }

    /// The interface number of the haptics on [productID], or -1 for a pad that is not a Kishi.
    public static func hapticsInterface(productID: Int) -> Int {
        switch productID {
        case productKishiV3Pro, productKishiV3ProXL: 4
        case productKishiV3ProXLApple: 2
        default: -1
        }
    }

    /// A motor strength the way DELOS's rumble carries it (unsigned 16-bit) as 0-255.
    public static func amplitude(_ motor: UInt16) -> Int { Int(motor) / 257 }

    /// The 6-bit band amplitude a 0-255 [amplitude] becomes in a frame.
    public static func frameAmplitude(_ amplitude: Int) -> Int { max(0, min(255, amplitude)) * maxFrameAmplitude / 255 }

    /// Whether a frame for [left] and [right] (0-255) makes the pad vibrate at all.
    public static func audible(left: Int, right: Int) -> Bool { frameAmplitude(left) > 0 || frameAmplitude(right) > 0 }

    /// The full 64-byte output report of one 30 ms frame: [left] on the heavy channel, [right] on the light channel, both
    /// 0-255. When only one motor is set both channels play it (left at the heavy frequency, right at the light one), so a
    /// game with one motor still shakes both hands (rumblebridge's rule). [left] = [right] = 0 is the silent frame.
    public static func report(left: Int, right: Int) -> [UInt8] {
        var report = [UInt8](repeating: 0, count: reportSize)
        report[0] = outputReportID
        report[1] = UInt8(4 + frameBytes)
        report[2] = 0x00
        report[3] = 0x01
        report[4] = commandFrame
        var amplitudes = [left, right]
        var frequencies = [heavyFrequency, lightFrequency]
        if right == 0 {
            amplitudes[1] = left
            frequencies[1] = heavyFrequency
        }
        if left == 0 {
            amplitudes[0] = right
            frequencies[0] = lightFrequency
        }
        var bit = 5 * 8
        bit = putBits(&report, bit, frameMilliseconds, 7)
        for channel in 0..<2 {
            bit = putBits(&report, bit, 1, 1)
            for _ in 0..<4 {
                bit = putBits(&report, bit, frameAmplitude(amplitudes[channel]), 6)
                bit = putBits(&report, bit, frequencies[channel], 7)
            }
            bit = putBits(&report, bit, 0, 1)
            bit = putBits(&report, bit, 0, 1)
        }
        return report
    }

    /// The silent frame: sent once when the rumble stops.
    public static func silentReport() -> [UInt8] { report(left: 0, right: 0) }

    /// Whether [length] bytes read from the interface are the pad's answer to a frame (input report 1, command 0x0E).
    public static func isEcho(_ report: [UInt8], length: Int) -> Bool {
        length >= 5 && report.count >= 5 && report[0] == echoReportID && report[4] == commandFrame
    }

    // MSB-first bit packer (rumblebridged.c put_bits); returns the next bit position.
    private static func putBits(_ out: inout [UInt8], _ bit: Int, _ value: Int, _ count: Int) -> Int {
        var bit = bit
        for i in stride(from: count - 1, through: 0, by: -1) {
            if (value >> i) & 1 == 1 {
                out[bit / 8] |= UInt8(1 << (7 - bit % 8))
            }
            bit += 1
        }
        return bit
    }
}
