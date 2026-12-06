import DelosCore
import DelosMedia
import Foundation

/// The statistics overlay's readings in their fixed order (Android `StatsMetric`, StatsMetric.kt:7-27, #162). [slots] is the
/// width of the reading in advances of JetBrains Mono's zero glyph, including the unit.
enum StatsMetric: Int, CaseIterable, Sendable {
    case received, decoded, drawn, low, jitter, judder
    case complete, host, decode, queue, wait, handoff, render
    case upscale, generation, pyrowave, colour, sharpen
    case rtt, variation, loss, target, receiveRate, repairs, keyframeWaits
    case resolution, codec, range, decoder, display, vrr, gameShown, encryption

    var slots: Int {
        switch self {
        case .received, .decoded, .drawn, .low, .judder, .range, .display, .repairs: 7
        case .jitter, .decode, .queue, .wait, .handoff, .render, .upscale, .generation, .pyrowave, .colour, .sharpen: 9
        case .complete, .host, .rtt, .variation, .loss, .codec: 8
        case .target, .receiveRate, .resolution: 11
        case .keyframeWaits: 6
        case .decoder: 14
        case .vrr: 4
        case .gameShown: 13
        case .encryption: 12
        }
    }

    /// The four readings Compact keeps in view (StatsMetric.kt:15-16; owner 2026-12-06: the total latency joined them).
    static let pins: [StatsMetric] = [.drawn, .rtt, .complete, .loss]

    /// The sections, in the order Compact pages through them (StatsMetric.kt:16-25).
    static let pages: [[StatsMetric]] = [
        [.received, .decoded, .low, .jitter, .judder],
        [.host, .decode, .queue],
        [.wait, .handoff, .render, .upscale],
        [.generation, .pyrowave, .colour, .sharpen],
        [.variation, .target, .receiveRate],
        [.repairs, .keyframeWaits],
        [.resolution, .codec, .range, .decoder],
        [.display, .vrr, .gameShown, .encryption],
    ]

    /// Every reading in its order, for the Full panel's groups (Android `StatsMetric.entries.subList`).
    static func range(_ from: StatsMetric, through to: StatsMetric) -> [StatsMetric] {
        allCases.filter { $0.rawValue >= from.rawValue && $0.rawValue <= to.rawValue }
    }
}

/// The pages of Compact (Android `statsPages`, StatsMetric.kt:29-46): each section split where its readings no longer fit
/// [width] with [gap] between them, or where a page holds [maxPerPage]; the order and every section's identity are kept.
func statsPages(width: Double, gap: Double, maxPerPage: Int = .max, measure: (StatsMetric) -> Double) -> [(section: Int, metrics: [StatsMetric])] {
    var result: [(section: Int, metrics: [StatsMetric])] = []
    for (section, metrics) in StatsMetric.pages.enumerated() {
        var start = 0
        var used = 0.0
        for (i, metric) in metrics.enumerated() {
            let next = measure(metric)
            if i > start, used + gap + next > width || i - start >= maxPerPage {
                result.append((section, Array(metrics[start..<i])))
                start = i
                used = next
            } else {
                used += i == start ? next : gap + next
            }
        }
        result.append((section, Array(metrics[start...])))
    }
    return result
}

/// A reading with [decimals] places and its [unit], capped at [limit] ("≥999 ms"); nil, NaN and negative values are
/// unavailable ("—"), which is not a measured zero (Android `statsNumber`, StatsMetric.kt:48-58).
func statsNumber(_ value: Double?, decimals: Int, limit: Int, unit: String, locale: Locale) -> String {
    guard let number = value, number.isFinite, number >= 0 else { return "—" }
    let formatter = NumberFormatter()
    formatter.locale = locale
    formatter.numberStyle = .decimal
    formatter.usesGroupingSeparator = false
    let places = number > Double(limit) ? 0 : decimals
    formatter.minimumFractionDigits = places
    formatter.maximumFractionDigits = places
    formatter.roundingMode = .halfEven
    let reading = formatter.string(from: NSNumber(value: min(number, Double(limit)))) ?? "—"
    return (number > Double(limit) ? "≥" + reading : reading) + unit
}

/// The overlay's 33 readings in ``StatsMetric`` order (Android `statsValues`, StatsOverlay.kt:356-379). [active] and
/// [inactive] are VRR's On and Off, [encryption] the short encryption reading.
func statsValues(_ s: StreamStatistics, active: String, inactive: String, encryption: String?, locale: Locale) -> [String] {
    let m = s.measurements
    func number(_ value: Double?, _ unit: String = "", decimals: Int = 0, cap: Int = 999) -> String {
        statsNumber(value, decimals: decimals, limit: cap, unit: unit, locale: locale)
    }
    func ms(_ value: Double?) -> String { number(value, " ms", decimals: 1) }
    func fine(_ value: Double?) -> String { number(value, " ms", decimals: 2) }
    func fps(_ value: Double?) -> String { number(value, " fps") }
    func bitrate(_ value: Double?, _ decimals: Int) -> String { number(value, " Mb/s", decimals: decimals, cap: 9999) }
    let target = (s.console?.targetKbps ?? s.targetKbps).map { Double($0) / 1000 }
    let gameShown: String = if let game = s.gameFPS, let shown = s.renderingFPS { "\(number(game)) / \(fps(shown))" } else { "—" }
    return [
        fps(s.incomingFPS), fps(m?.decodedFPS), fps(s.renderingFPS), fps(m?.presentedOnePercentLowFPS), fine(s.jitterMilliseconds),
        number(m?.judderPerSecond, " /s"), ms(m?.completeToPresentMilliseconds), ms(s.hostAverageMilliseconds),
        fine(m?.decodeMilliseconds), fine(m?.queueMilliseconds), fine(m?.frameWaitMilliseconds), fine(m?.handOffMilliseconds),
        fine(m?.renderSyncMilliseconds), fine(s.upscale != nil ? s.upscalingMilliseconds : nil), fine(m?.generationMilliseconds),
        // DELOS for Apple has no PyroWave decoder yet (docs/PYROWAVE_APPLE.md)
        "—",
        fine(m?.colourMilliseconds), fine(s.sharpen.flatMap { $0.gpuTimed ? $0.passAverageMilliseconds : nil }),
        ms(s.networkMilliseconds), ms(s.networkVarianceMilliseconds), number(s.lostFramesPercent, " %", decimals: 2, cap: 100),
        bitrate(target, 0), bitrate(s.receiveMbps, 1), number(s.console?.repairedPerSecond, " /s"),
        number(s.console.map { Double($0.keyframeWaits) }, cap: 99999), "\(s.width)×\(s.height)", s.codec, s.hdr ? "HDR" : "SDR",
        statsDecoderName(s.renderer), number(m?.refreshHz, " Hz"), String((s.vrr ? active : inactive).prefix(4)),
        gameShown, encryption ?? "—",
    ]
}

/// A short decoder label for the 14-character slot (Android `statsDecoderName`): the renderer that decodes with
/// VideoToolbox and draws with Metal is VideoToolbox; the system's display layer is AVSampleBuffer.
func statsDecoderName(_ name: String) -> String {
    switch name {
    case "VideoToolbox + Metal": "VideoToolbox"
    case "AVSampleBufferDisplayLayer": "AVSampleBuffer"
    default: String(name.prefix(14))
    }
}

/// The encryption reading's fixed-width form (Android `StreamEncryption.shortText`, diag/StreamEncryption.kt:24-36): On or Off
/// when every known stream agrees, otherwise how many of the known streams are encrypted ("2/3 On").
func statsEncryptionText(_ encryption: StreamEncryption) -> String {
    let known = [encryption.video, encryption.audio, encryption.control].compactMap { $0 }
    let on = known.filter { $0 }.count
    if on == known.count { return L("common_on") }
    if on == 0 { return L("common_off") }
    return "\(on)/\(known.count) \(L("common_on"))"
}

/// The health colour of a reading (Android `CompactStatsHealth`): the frame rate against the frame rate sent, the 1 % low,
/// the network round trip and the frame loss.
enum StatisticsHealth: Equatable {
    case good, warning, error

    static func network(_ milliseconds: Double?) -> Self {
        guard let milliseconds else { return .good }
        return milliseconds >= 100 ? .error : milliseconds >= 60 ? .warning : .good
    }

    static func loss(_ percent: Double?) -> Self {
        guard let percent else { return .good }
        return percent >= 5 ? .error : percent >= 1.5 ? .warning : .good
    }

    static func fps(_ rendered: Double?, sent: Double) -> Self {
        guard sent > 0, let rendered, rendered >= 0 else { return .good }
        let ratio = rendered / sent
        return ratio < 0.6 ? .error : ratio < 0.85 ? .warning : .good
    }

    static func low(_ low: Double?, sent: Double) -> Self {
        guard sent > 0, let low, low >= 0 else { return .good }
        return low / sent < 0.6 ? .warning : .good
    }
}

enum StreamEndMessage {
    static func name(_ name: String?, fallback: String) -> String {
        guard let name, !name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return fallback }
        return name
    }
}
