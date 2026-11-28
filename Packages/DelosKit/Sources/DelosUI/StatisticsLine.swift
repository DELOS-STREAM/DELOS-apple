import DelosMedia
import Foundation

/// The text of the statistics overlay's compact line (`CompactLine` of `StreamStatsPanel` in DELOS for Android, StreamStats.kt:218-231):
/// the frame rate (with VRR), the 1 % low, the bandwidth and the tail of Android's `stream_stats_compact_tail`
/// ("Network 11 ms · Decode 2.1 ms · Total 14 ms · Lost 0.0 %"), each part only when the stream has the reading.
enum StatisticsLine {
    /// What separates the parts of the line, in every language of the catalog.
    static let separator = "  ·  "

    enum Metric: Equatable { case fps, low, network, loss }
    struct Run: Equatable {
        var text: String
        var metric: Metric?
    }

    /// Keep labels, units and separators neutral, even when a translation puts a figure before its label.
    static func runs(_ statistics: StreamStatistics, tail: String, low: String) -> [Run] {
        var result = [Run(text: frames(statistics), metric: .fps),
                      Run(text: " FPS" + (statistics.vrr ? " VRR" : ""))]
        func append(_ template: String, value: String, metric: Metric?) {
            guard let match = template.firstMatch(of: /%\d\$[@d]/) else { return }
            result.append(Run(text: separator + template[..<match.range.lowerBound].replacingOccurrences(of: "%%", with: "%")))
            result.append(Run(text: value, metric: metric))
            result.append(Run(text: template[match.range.upperBound...].replacingOccurrences(of: "%%", with: "%")))
        }
        if let fps = statistics.onePercentLowFPS { append(low, value: String(Int(fps)), metric: .low) }
        result.append(Run(text: separator + bandwidth(kibPerSecond: statistics.bandwidthKiBPerSecond)))
        for part in tail.components(separatedBy: separator) {
            switch placeholder(of: part) {
            case 1?: if let value = statistics.networkMilliseconds { append(part, value: String(Int(value.rounded())), metric: .network) }
            case 2?: if let value = statistics.decodeMilliseconds { append(part, value: number(value), metric: nil) }
            case 3?: if let value = statistics.totalMilliseconds { append(part, value: number(value), metric: nil) }
            case 4?: if let value = statistics.lostFramesPercent { append(part, value: number(value), metric: .loss) }
            default: break
            }
        }
        return result
    }

    /// The line: ``head(_:)`` and ``rest(_:tail:low:)``.
    static func text(_ statistics: StreamStatistics, tail: String, low: String = "1%% low %1$d") -> String {
        head(statistics) + rest(statistics, tail: tail, low: low)
    }

    /// The frame rate, which the overlay draws green and semibold: "60 FPS", "60 FPS VRR".
    static func head(_ statistics: StreamStatistics) -> String {
        let shown = frames(statistics)
        let rate = statistics.gameFPS.map { "\(number($0)) / \(statistics.renderingFPS.map { number($0) } ?? "—")" } ?? shown
        return "\(rate) FPS" + (statistics.vrr ? " VRR" : "")
    }

    /// What follows the frame rate, each part after a ``separator``. [low] is the catalog's `stream_stats_compact_low` (its
    /// placeholder: the 1 % low frame rate), [tail] its `stream_stats_compact_tail` (its placeholders: 1 network ms, 2 decode ms,
    /// 3 total latency ms, 4 lost frames percent). The parts of the tail are told apart by their placeholder, so a language
    /// that reorders them keeps its order; a part whose reading is missing is left out with its label.
    static func rest(_ statistics: StreamStatistics, tail: String, low: String) -> String {
        var parts: [String] = []
        if let fps = statistics.onePercentLowFPS { parts.append(String(format: low, locale: posix, Int(fps))) }
        parts.append(bandwidth(kibPerSecond: statistics.bandwidthKiBPerSecond))
        let tailText = tailText(statistics, template: tail)
        if !tailText.isEmpty { parts.append(tailText) }
        return parts.map { separator + $0 }.joined()
    }

    /// The frame rate shown: the pictures shown per second, "—" while the renderer has not reported them.
    static func frames(_ statistics: StreamStatistics) -> String {
        statistics.renderingFPS.map { String(Int($0.rounded())) } ?? "—"
    }

    /// The tail of the line: the parts of [template] whose reading the stream has, joined with ``separator``.
    static func tailText(_ statistics: StreamStatistics, template: String) -> String {
        let network = statistics.networkMilliseconds.map { Int($0.rounded()) }
        let decode = statistics.decodeMilliseconds.map { number($0) }
        let total = statistics.totalMilliseconds.map { number($0) }
        let loss = statistics.lostFramesPercent.map { number($0) }
        return template.components(separatedBy: separator).compactMap { part -> String? in
            switch placeholder(of: part) {
            case 1?: network.map { String(format: part, locale: posix, $0, "", "", "") }
            case 2?: decode.map { String(format: part, locale: posix, 0, $0, "", "") }
            case 3?: total.map { String(format: part, locale: posix, 0, "", $0, "") }
            case 4?: loss.map { String(format: part, locale: posix, 0, "", "", $0) }
            default: nil
            }
        }
        .joined(separator: separator)
    }

    /// Bytes and bits like the full panel and the classic overlay ("2.3 MB/s · 19.4 Mb/s").
    static func bandwidth(kibPerSecond kib: Double) -> String {
        let bytes = kib >= 1000 ? "\(number(kib / 1024)) MB/s" : "\(Int(kib)) KB/s"
        let megabits = kib * 1024 * 8 / 1_000_000
        return "\(bytes) · \(number(megabits, places: megabits >= 100 ? 0 : 1)) Mb/s"
    }

    /// [text] with every space made non-breaking except the ones right after a middle dot: a narrow stage may then wrap
    /// the line only between two parts, after the separator (`keepFigures` of Android).
    static func keepingFiguresTogether(_ text: String) -> String {
        var result = ""
        var afterDot = false
        for character in text {
            switch character {
            case "·": result.append(character); afterDot = true
            case " ": result.append(afterDot ? " " : "\u{00A0}")
            default: result.append(character); afterDot = false
            }
        }
        return result
    }

    static func number(_ value: Double, places: Int = 1) -> String {
        String(format: "%.*f", locale: posix, places, value)
    }

    private static let posix = Locale(identifier: "en_US_POSIX")

    /// The number of the first positional placeholder (`%2$s`) in [part].
    private static func placeholder(of part: String) -> Int? {
        guard let match = part.firstMatch(of: /%(\d)\$/) else { return nil }
        return Int(match.1)
    }
}

/// The same health thresholds in both statistics presentations. Missing measurements are neutral.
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
