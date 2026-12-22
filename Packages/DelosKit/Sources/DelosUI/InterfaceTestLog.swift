import DelosCore
import Foundation

/// The interface test's lines in the diagnostic log (docs/ARCHITECTURE.md, "The interface test", explains every field): each starts
/// with ``prefix`` so one search finds them all, and all of a run together stay under ``limit``, so they fit into a problem report
/// (128 KiB) beside a stream test's.
struct InterfaceTestLog {
    static let prefix = "[interface test]"
    static let tag = "Interface"
    /// The bytes of a whole run in the log, with each line's time and tag.
    static let limit = 25_000
    /// Kept free for the comparison, the verdict and the end while the steps are written.
    static let reserved = 5_900
    /// The time, level, tag, thread, spaces and newline of a line (``DiagLine/format(epochMilliseconds:zone:level:tag:thread:message:)``).
    static let overhead = 60

    private(set) var bytes = 0
    private let write: (String) -> Void

    init(write: @escaping (String) -> Void = { DiagLog.i(InterfaceTestLog.tag, $0) }) { self.write = write }

    /// Writes [text] as a line; false when it would go over the limit ([reserve]: bytes to leave free).
    @discardableResult
    mutating func line(_ text: String, reserve: Int = 0) -> Bool {
        let line = "\(Self.prefix) \(text)"
        let size = line.utf8.count + Self.overhead
        guard bytes + size + reserve <= Self.limit else { return false }
        bytes += size
        write(line)
        return true
    }

    // MARK: Texts

    /// A leg's line: `step=game_info.open | cold s=1.5 fps=... | warm s=3.0 fps=...`.
    static func text(_ result: InterfaceTestResult) -> String {
        "step=\(result.name)" + result.runs.map { " | \(text($0.name, $0.sample))" }.joined()
    }

    private static func text(_ run: String, _ sample: InterfaceTestSample) -> String {
        "\(run) s=\(number(sample.seconds, 1)) " + figures(sample)
            + milliseconds("first", median(sample.first)) + milliseconds("end", median(sample.end))
            + " busy=\(percent(sample.busyShare)) block=\(Int(sample.block.rounded()))ms cpu=\(percent(sample.cpuShare))"
            + " mem=\(Int(sample.memory.rounded()))MB\(sample.heat > 0 ? " heat=\(heat(sample.heat))" : "")" + background(sample) + long(sample.misses)
    }

    /// The frames: `fps=58.2 low1=20.1 max=83ms hitch=4/180ms(12.3ms/s) app=2/90ms`.
    static func figures(_ sample: InterfaceTestSample) -> String {
        let shown = sample.shown
        return "fps=\(shown.fps.map { number($0, 1) } ?? "-") low1=\(shown.onePercentLow.map { number($0, 1) } ?? "-")"
            + " max=\(Int(shown.longest.rounded()))ms hitch=\(shown.hitches)/\(Int(shown.hitchMs.rounded()))ms(\(number(sample.hitchRate, 1))ms/s)"
            + (sample.glass == nil ? "" : " app=\(sample.main.hitches)/\(Int(sample.main.hitchMs.rounded()))ms")
    }

    /// The frames over 100 ms: how many, and of the longest (`max`) when it came, the screen, the main thread's work in it and what
    /// went on: ` long=3 at=829ms screen=start>home main=280ms images(3,90ms)`.
    static func long(_ misses: [InterfaceTestMiss]) -> String {
        guard let worst = misses.max(by: { $0.ms < $1.ms }) else { return "" }
        return " long=\(misses.count) at=\(Int(worst.at.rounded()))ms screen=\(worst.screen)"
            + " main=\(Int(worst.busy.rounded()))ms \(worst.cause)"
    }

    /// The lines of a comparison: the step as it is, then what each effect cost (without it minus with it: less missed time is negative).
    static func lines(_ comparison: InterfaceTestComparison) -> [String] {
        let plain = comparison.plain
        return ["compare step=\(comparison.step) off=nothing " + figures(plain) + " busy=\(percent(plain.busyShare)) cpu=\(percent(plain.cpuShare))" + background(plain)]
            + comparison.without.map { effect, sample in
                "compare step=\(comparison.step) off=\(effect.rawValue) " + figures(sample)
                    + " busy=\(percent(sample.busyShare)) cpu=\(percent(sample.cpuShare))"
                    + " change: hitch=\(signed(sample.hitchRate - plain.hitchRate))ms/s fps=\(signed((sample.shown.fps ?? 0) - (plain.shown.fps ?? 0)))"
                    + " busy=\(signed(sample.busyShare - plain.busyShare))%"
            }
    }

    /// The last lines: the three worst legs and what costs the most.
    static func verdict(_ results: [InterfaceTestResult], comparisons: [InterfaceTestComparison]) -> [String] {
        let all = InterfaceTestSample.merged(results.flatMap(\.samples))
        let worst = InterfaceTestRanking.worstLegs(results, count: 3).enumerated().map { index, leg in
            "\(index + 1). \(leg.name) \(number(leg.sample.hitchRate, 1))ms/s max=\(Int(leg.sample.shown.longest.rounded()))ms busy=\(percent(leg.sample.busyShare))"
        }
        let costs = InterfaceTestRanking.costs(comparisons).map { "\($0.effect.rawValue)=\(number($0.hitchRate, 1))ms/s,busy\(signed($0.busy))%" }
        return [
            "verdict \(all.map { grade($0.hitchRate) } ?? "nothing measured") overall " + (all.map(figures) ?? "-"),
            "verdict worst: " + (worst.isEmpty ? "none" : worst.joined(separator: "; ")),
            "verdict cost of effects: " + (costs.isEmpty ? "not compared" : costs.joined(separator: " ")),
        ]
    }

    /// Apple's own scale for missed time a second.
    static func grade(_ hitchRate: Double) -> String { hitchRate < 5 ? "smooth" : hitchRate <= 10 ? "noticeable" : "bad" }

    // MARK: Parts

    private static let posix = Locale(identifier: "en_US_POSIX")

    static func number(_ value: Double, _ digits: Int) -> String { String(format: "%.\(digits)f", locale: posix, value) }

    private static func signed(_ value: Double) -> String { String(format: "%+.1f", locale: posix, value) }

    private static func percent(_ value: Double) -> String { "\(Int(value.rounded()))%" }

    private static func milliseconds(_ name: String, _ value: Double?) -> String { value.map { " \(name)=\(Int($0.rounded()))ms" } ?? "" }

    static func median(_ values: [Double]) -> Double? { values.isEmpty ? nil : values.sorted()[values.count / 2] }

    private static func background(_ sample: InterfaceTestSample) -> String {
        guard let gpu = median(sample.background) else { return "" }
        return " bg_gpu=\(number(gpu, 2))ms" + (sample.backgroundScale.flatMap { $0 < 1 ? " bg_scale=\(number($0, 2))" : nil } ?? "")
    }

    static func heat(_ state: Int) -> String {
        switch ProcessInfo.ThermalState(rawValue: state) {
        case .nominal: "nominal"
        case .fair: "fair"
        case .serious: "serious"
        case .critical: "critical"
        default: "unknown"
        }
    }
}
