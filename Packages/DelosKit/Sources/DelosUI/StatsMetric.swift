import DelosCore
import DelosMedia
import Foundation

/// The statistics overlay's readings in their fixed order (Android `StatsMetric`, StatsMetric.kt:7-27, #162). [slots] is the
/// width of the reading in advances of JetBrains Mono's zero glyph, including the unit.
enum StatsMetric: Int, CaseIterable, Sendable {
    case received, decoded, drawn, low, jitter, judder
    case total, host, decode, queue, wait, handoff, render
    case upscale, generation, pyrowave, colour, sharpen
    case rtt, variation, loss, target, receiveRate, repairs, keyframeWaits
    case resolution, codec, range, decoder, display, vrr, gameShown, encryption
    /// The sound's layout and whether the system spatializes it (Android `StatsMetric.AUDIO`), and DELOS for Apple's own
    /// measure of the sound queued ahead of the output (its renderer choice is Apple-specific, so is the reading).
    case audio, audioDelay

    var slots: Int {
        switch self {
        case .received, .decoded, .drawn, .low, .judder, .range, .display, .repairs: 7
        case .jitter, .decode, .queue, .wait, .handoff, .render, .upscale, .generation, .pyrowave, .colour, .sharpen: 9
        case .total, .host, .rtt, .variation, .loss, .codec: 8
        case .target, .receiveRate, .resolution: 11
        case .keyframeWaits: 6
        case .decoder: 14
        case .vrr: 4
        case .gameShown: 13
        case .encryption: 12
        // The longest spatial word ("7.1 просторовий")
        case .audio: 15
        case .audioDelay: 9
        }
    }

    /// The four readings Compact keeps in view (StatsMetric.kt:15-16; owner 2026-12-06: the total latency joined them).
    static let pins: [StatsMetric] = [.drawn, .rtt, .total, .loss]

    /// The readings that leave a part of iPhone Duo's window first, where it has no room for every one.
    static let leastOfUse: Set<StatsMetric> = [.jitter, .judder, .variation, .target]

    /// The sections, in Compact's row order (StatsMetric.kt:16-25); each is a group of the row (``statsRow``).
    static let pages: [[StatsMetric]] = [
        [.received, .decoded, .low, .jitter, .judder],
        [.host, .decode, .queue],
        [.wait, .handoff, .render, .upscale],
        [.generation, .pyrowave, .colour, .sharpen],
        [.variation, .target, .receiveRate],
        [.repairs, .keyframeWaits],
        [.resolution, .codec, .range, .decoder],
        [.display, .vrr, .gameShown, .encryption, .audio, .audioDelay],
    ]

    /// Every reading in its order, for the Full panel's groups (Android `StatsMetric.entries.subList`).
    static func range(_ from: StatsMetric, through to: StatsMetric) -> [StatsMetric] {
        allCases.filter { $0.rawValue >= from.rawValue && $0.rawValue <= to.rawValue }
    }
}

/// Whether a reading can have a value in this stream (Android `statsApplicable`, StatsMetric.kt:29-46; owner 2026-12-10: a
/// reading that cannot is hidden, not shown as a dash): the PC's processing time only when it reports it, the output stage's
/// passes only while they run, the console's figures only in a PlayStation stream, encryption only when known, PyroWave's
/// decoding only in a PyroWave stream. Readings that are merely not measured yet stay (a dash), and so do the pins.
func statsApplicable(_ metric: StatsMetric, _ s: StreamStatistics, encrypted: Bool) -> Bool {
    switch metric {
    case .host: s.hostAverageMilliseconds.map { $0 >= 0 } ?? false
    case .upscale: s.upscale != nil
    case .generation: s.gameFPS != nil || s.measurements?.generationMilliseconds != nil
    case .gameShown: s.gameFPS != nil && s.renderingFPS != nil
    case .pyrowave: s.codec == "PyroWave"
    case .colour: s.measurements?.colourMilliseconds != nil
    case .sharpen: s.sharpen?.gpuTimed == true
    case .repairs, .keyframeWaits: s.console != nil
    case .encryption: encrypted
    case .audio, .audioDelay: s.audio != nil
    default: true
    }
}

/// Compact's row (Android `statsRow`, StatsMetric.kt; owner 2026-12-10): each group's ``StatsMetric/pages`` section (its tag)
/// and the readings in it that [shown] lets through, the three timing sections as one group; a group left empty is dropped.
func statsRow(_ shown: (StatsMetric) -> Bool) -> [(section: Int, metrics: [StatsMetric])] {
    let p = StatsMetric.pages
    return [(0, p[0]), (1, p[1] + p[2] + p[3]), (4, p[4]), (5, p[5]), (6, p[6]), (7, p[7])]
        .map { (section: $0.0, metrics: $0.1.filter(shown)) }.filter { !$0.metrics.isEmpty }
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

/// The overlay's readings in ``StatsMetric`` order (Android `statsValues`, StatsOverlay.kt:356-379). [active] and
/// [inactive] are VRR's On and Off, [encryption] the short encryption reading, [spatial] the word after the audio layout
/// when the system spatializes it ("7.1 spatial").
func statsValues(_ s: StreamStatistics, active: String, inactive: String, encryption: String?, spatial: String = "spatial",
                 locale: Locale) -> [String] {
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
        number(m?.judderPerSecond, " /s"), ms(s.totalLatencyMilliseconds), ms(s.hostAverageMilliseconds),
        fine(m?.decodeMilliseconds), fine(m?.queueMilliseconds), fine(m?.frameWaitMilliseconds), fine(m?.handOffMilliseconds),
        fine(m?.renderSyncMilliseconds), fine(s.upscale != nil ? s.upscalingMilliseconds : nil), fine(m?.generationMilliseconds),
        // PyroWave's GPU decoding (Android: the PyroWave renderer's decode time)
        fine(s.codec == "PyroWave" ? s.decodeMilliseconds : nil),
        fine(m?.colourMilliseconds), fine(s.sharpen.flatMap { $0.gpuTimed ? $0.passAverageMilliseconds : nil }),
        ms(s.networkMilliseconds), ms(s.networkVarianceMilliseconds), number(s.lostFramesPercent, " %", decimals: 2, cap: 100),
        bitrate(target, 0), bitrate(s.receiveMbps, 1), number(s.console?.repairedPerSecond, " /s"),
        number(s.console.map { Double($0.keyframeWaits) }, cap: 99999), "\(s.width)×\(s.height)", s.codec, s.hdr ? "HDR" : "SDR",
        statsDecoderName(s.renderer), number(m?.refreshHz, " Hz"), String((s.vrr ? active : inactive).prefix(4)),
        gameShown, encryption ?? "—",
        s.audio.map { $0.spatial ? "\($0.layoutName) \(spatial)" : $0.layoutName } ?? "—", ms(s.audio?.delayMilliseconds),
    ]
}

/// A short decoder label for the 14-character slot. Android's `statsDecoderName` (StatsOverlay.kt) shows the decoder's
/// maker; on Apple both renderers decode with Apple's own media engine, so both read as "Apple".
func statsDecoderName(_ name: String) -> String {
    switch name {
    case "VideoToolbox + Metal", "AVSampleBufferDisplayLayer": "Apple"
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
