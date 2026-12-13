/// The haptics of the Razer Kishi V3 Pro and V3 Pro XL, ported 1:1 from DELOS for Android's `RazerHaptics.java`
/// (binding/input/razer). The motors are not driven by the gamepad interface: they sit on a separate USB HID interface,
/// "Razer HD Haptics Specifications" (usage page 0x0E), that takes Razer's own frames. Protocol from
/// github.com/Mokomis/rumblebridge (MIT), `rumblebridged.c send_frame` and `frames.py`, checked on the XL (Android and macOS).
///
/// Every write is the 64-byte output report 2: `02 | 13 | 00 | 01 | 0E | 15-byte frame | 44 x 00` (report id, length of
/// what follows the length byte, a zero, fragment 1, command 0x0E = stream frame). The frame is bit-packed, most significant
/// bit first: 7 bits duration in ms, then for each of the two channels (the left grip, then the right grip) a 1 bit (a band
/// follows), four times a 6-bit amplitude and a 7-bit frequency index, a 0 bit (no more bands) and a 0 bit (no transients).
/// The pad answers every frame with input report 1 echoing it.
///
/// What the fields do, measured on the XL with a microphone (Mac, 2026-12-13, DELOS-android#284): the four pairs are four
/// keyframes 7.5 ms apart within the 30 ms frame (an envelope and a pitch, not four simultaneous tones); the frequency index
/// is linear, ``hertz(index:)``; the amplitude follows the code from about 4 to 32 and hardly grows above 40. Both channels
/// are wideband actuators, one per hand.
///
/// No platform types: every DELOS for Apple output to the Kishi (the Mac's IOHID output, the iPad's haptics driver) writes
/// what the two `report(left:right:)` builders make. Only they may build what is written to the interface; see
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
    /// Frequency index of the left channel for two-level rumble: about 59 Hz, the strongest point on the V3 Pro.
    public static let heavyFrequency = 10
    /// Frequency index of the right channel for two-level rumble: about 132 Hz, the second peak.
    public static let lightFrequency = 35
    /// Highest 7-bit frequency index of a band.
    public static let maxFrequencyIndex = 127
    /// Keyframes (amplitude/frequency pairs) per channel and frame, played 7.5 ms apart.
    public static let pairsPerChannel = 4
    /// Hz of frequency index 0 and Hz per index step, fitted on 118 measurements of both channels of the XL (0.33 Hz rms).
    public static let frequencyBaseHz = 29.49
    public static let frequencyStepHz = 2.912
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

    /// Whether a controller GameController names [productCategory] / [vendorName] is a Kishi V3 Pro XL, whose Sensa HD
    /// actuators play DualSense haptics as their waveform (``SensaAnalyser``). The V3 Pro keeps two-level rumble until its
    /// own actuators are measured.
    public static func hasSensa(productCategory: String, vendorName: String?) -> Bool {
        [productCategory, vendorName ?? ""].contains { $0.lowercased().contains("kishi v3 pro xl") }
    }

    /// The Hz a frequency index plays.
    public static func hertz(index: Int) -> Double { frequencyBaseHz + frequencyStepHz * Double(index) }

    /// The frequency index closest to [hertz], within 0...127 (about 29.5 to 399.3 Hz).
    public static func frequencyIndex(hertz: Double) -> Int {
        max(0, min(maxFrequencyIndex, Int(((hertz - frequencyBaseHz) / frequencyStepHz).rounded())))
    }

    /// The amplitude code for a level [level] in 0...1, after the pad's measured curve: codes below 4 do not move the
    /// actuator and codes above about 40 add only 1-4 dB, so 0 < level ≤ 0.85 spreads over the useful 4...40 and the top 15 %
    /// over the saturated 40...63. 0 (or less) is 0.
    public static func amplitudeCode(level: Double) -> Int {
        guard level > 0 else { return 0 }
        let level = min(1, level)
        let code = level <= usefulLevel ? 4 + 36 * level / usefulLevel : 40 + 23 * (level - usefulLevel) / (1 - usefulLevel)
        return min(maxFrameAmplitude, Int(code.rounded()))
    }

    /// The share of the level range that drives the useful amplitude codes 4...40.
    static let usefulLevel = 0.85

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

    /// The full 64-byte output report of one 30 ms frame: [left] on the left channel, [right] on the right channel, both
    /// 0-255, each held over the four keyframes. When only one motor is set both channels play it (left at the heavy
    /// frequency, right at the light one), so a game with one motor still shakes both hands (rumblebridge's rule).
    /// [left] = [right] = 0 is the silent frame.
    public static func report(left: Int, right: Int) -> [UInt8] {
        var amplitudes = (left, right)
        var frequencies = (heavyFrequency, lightFrequency)
        if right == 0 {
            amplitudes.1 = left
            frequencies.1 = heavyFrequency
        }
        if left == 0 {
            amplitudes.0 = right
            frequencies.0 = lightFrequency
        }
        let first = RazerPair(amplitude: frameAmplitude(amplitudes.0), frequency: frequencies.0)
        let second = RazerPair(amplitude: frameAmplitude(amplitudes.1), frequency: frequencies.1)
        return report(left: [first, first, first, first], right: [second, second, second, second])
    }

    /// The full 64-byte output report of one 30 ms frame from four keyframes per channel (the first plays at 0 ms, the
    /// last at 22.5 ms). Amplitudes are clamped to 0...63 and frequencies to 0...127; a missing keyframe is silent. The
    /// shape is the one the iPad's driver accepts: duration 30, one band per channel, no transients.
    public static func report(left: [RazerPair], right: [RazerPair]) -> [UInt8] {
        report(leftBands: [left], rightBands: [right])
    }

    /// The full 64-byte output report of one 30 ms frame with one or more bands per channel, each four keyframes: a band
    /// is followed by a 1 bit when another band of the channel follows, else a 0 bit, then the channel's 0 bit (no
    /// transients). The length byte counts the frame's bytes.
    public static func report(leftBands: [[RazerPair]], rightBands: [[RazerPair]]) -> [UInt8] {
        var report = [UInt8](repeating: 0, count: reportSize)
        report[0] = outputReportID
        report[2] = 0x00
        report[3] = 0x01
        report[4] = commandFrame
        var bit = 5 * 8
        bit = putBits(&report, bit, frameMilliseconds, 7)
        for bands in [leftBands, rightBands] {
            bit = putBits(&report, bit, 1, 1)
            for (index, pairs) in bands.enumerated() {
                for k in 0..<pairsPerChannel {
                    let pair = k < pairs.count ? pairs[k] : RazerPair(amplitude: 0, frequency: 0)
                    bit = putBits(&report, bit, max(0, min(maxFrameAmplitude, pair.amplitude)), 6)
                    bit = putBits(&report, bit, max(0, min(maxFrequencyIndex, pair.frequency)), 7)
                }
                bit = putBits(&report, bit, index < bands.count - 1 ? 1 : 0, 1)
            }
            bit = putBits(&report, bit, 0, 1)
        }
        report[1] = UInt8(4 + (bit - 5 * 8 + 7) / 8)
        return report
    }

    /// The silent frame: sent once when the rumble stops.
    public static func silentReport() -> [UInt8] { report(left: 0, right: 0) }

    /// Frequency index of an interface click: about 131 Hz, where both grips respond strongly (measured, DELOS-android#284).
    public static let clickFrequency = 35
    /// Frequency index of a firm click's low body and of a soft click: about 59 Hz, the other strong point of both grips.
    public static let clickBodyFrequency = 10
    /// Amplitude code of a soft click: softer than a tick's full 63, still well inside the useful 4...40 and above.
    public static let softClickAmplitude = 44
    /// A swipe's four keyframes: a gentle rise and fall of strength while the pitch rises from about 88 to 219 Hz.
    public static let swipeKeyframes = [RazerPair(amplitude: 28, frequency: 20), RazerPair(amplitude: 40, frequency: 35),
                                        RazerPair(amplitude: 40, frequency: 50), RazerPair(amplitude: 28, frequency: 65)]

    /// One interface click of [kind] as a 30 ms frame, the same on both grips (owner, 2026-12-13: the cues felt like coarse
    /// rumble on the Kishi, a click was wanted; a first click of one 7.5 ms keyframe was much too weak). On a Kishi V3 Pro XL
    /// ([sensa]): a tick is the first two keyframes at full strength at ``clickFrequency`` (a burst of about 15 ms, as strong
    /// as half a frame of rumble); a firm click adds a fading third keyframe and a low body of two keyframes at
    /// ``clickBodyFrequency`` (a second band); a soft click is three fading keyframes at ``clickBodyFrequency`` and
    /// ``softClickAmplitude``; a swipe sweeps its pitch up through the four keyframes (``swipeKeyframes``). The V3 Pro's
    /// actuators are not measured: it gets one frame of rumble at the heavy frequency on both grips, softer for a soft
    /// click and a swipe. The stream sends the silent frame after it (``RazerHapticsStream/playOnce(_:)``).
    public static func clickReport(_ kind: RazerClickKind, sensa: Bool) -> [UInt8] {
        guard sensa else {
            let level = switch kind {
            case .tick, .firm: 255
            case .soft: 176
            case .swipe: 128
            }
            return report(left: level, right: 0)
        }
        let full = RazerPair(amplitude: maxFrameAmplitude, frequency: clickFrequency)
        switch kind {
        case .tick:
            return report(left: [full, full], right: [full, full])
        case .firm:
            let fade = RazerPair(amplitude: maxFrameAmplitude / 2, frequency: clickFrequency)
            let body = RazerPair(amplitude: maxFrameAmplitude, frequency: clickBodyFrequency)
            let bands = [[full, full, fade], [body, body]]
            return report(leftBands: bands, rightBands: bands)
        case .soft:
            let soft = RazerPair(amplitude: softClickAmplitude, frequency: clickBodyFrequency)
            let fade = RazerPair(amplitude: softClickAmplitude / 2, frequency: clickBodyFrequency)
            return report(left: [soft, soft, fade], right: [soft, soft, fade])
        case .swipe:
            return report(left: swipeKeyframes, right: swipeKeyframes)
        }
    }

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

/// One keyframe of a Kishi haptics frame: a 6-bit amplitude code and a 7-bit frequency index (``RazerHaptics/hertz(index:)``).
public struct RazerPair: Equatable, Sendable {
    public var amplitude: Int
    public var frequency: Int

    public init(amplitude: Int, frequency: Int) {
        self.amplitude = amplitude
        self.frequency = frequency
    }
}

/// The interface clicks a Kishi plays (``RazerHaptics/clickReport(_:sensa:)``), one per feel of the interface haptics.
public enum RazerClickKind: Sendable, CaseIterable {
    case tick, firm, soft, swipe
}

/// One click of an interface cue: its frame (``RazerHaptics/clickReport(_:sensa:)``) and when it plays, in ms after the cue.
public struct RazerClick: Equatable, Sendable {
    public var milliseconds: Int
    public var report: [UInt8]

    public init(milliseconds: Int, report: [UInt8]) {
        self.milliseconds = milliseconds
        self.report = report
    }
}
