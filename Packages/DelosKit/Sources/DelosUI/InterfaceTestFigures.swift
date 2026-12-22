import Foundation

/// The frames of a stretch of time, from the instants they came at: how many, how evenly, and what was missed.
struct InterfaceTestFrames: Equatable, Sendable {
    /// The time between two frames, one after the other, ms.
    private(set) var intervals: [Double] = []
    /// One refresh at the interface's rate, ms.
    var period: Double

    init(period: Double) { self.period = period }

    /// The frames at [times] (seconds, ascending) that came after [from] and until [to]; a frame's interval began at the frame before
    /// it, also one before [from].
    init(times: [Double], from: Double, to: Double, period: Double) {
        self.period = period
        for index in times.indices.dropFirst() where times[index] > from && times[index] <= to {
            intervals.append((times[index] - times[index - 1]) * 1000)
        }
    }

    static func + (a: Self, b: Self) -> Self {
        var sum = a
        sum.intervals += b.intervals
        return sum
    }

    var count: Int { intervals.count }
    private var total: Double { intervals.reduce(0, +) }
    /// Frames a second on average; nil without frames.
    var fps: Double? { total > 0 ? Double(count) * 1000 / total : nil }
    /// The rate of the slowest 1 % of the frames (at least one).
    var onePercentLow: Double? {
        guard !intervals.isEmpty else { return nil }
        let slowest = intervals.sorted(by: >).prefix(max(1, Int((Double(count) * 0.01).rounded(.up))))
        let mean = slowest.reduce(0, +) / Double(slowest.count)
        return mean > 0 ? 1000 / mean : nil
    }
    var longest: Double { intervals.max() ?? 0 }

    /// Refreshes an interval of [ms] missed: a frame half a refresh late or more missed one.
    static func missed(_ ms: Double, period: Double) -> Int { period > 0 ? max(0, Int((ms / period).rounded()) - 1) : 0 }

    /// The frames that missed their refresh, and by how much together, ms.
    var hitches: Int { intervals.count { Self.missed($0, period: period) > 0 } }
    var hitchMs: Double { intervals.reduce(0) { Self.missed($1, period: period) > 0 ? $0 + $1 - period : $0 } }
}

/// What was measured in one leg of one round, or of several put together (``+(_:_:)``).
struct InterfaceTestSample: Equatable, Sendable {
    /// The display link's ticks on the main thread: a frame is missing here when the app was late.
    var main: InterfaceTestFrames
    /// The frames that were on the screen, by the system's presentation times; nil where it reports none (a simulator).
    var glass: InterfaceTestFrames?
    var seconds = 0.0
    /// From each command to the first frame on the screen with its change, ms.
    var first: [Double] = []
    /// From the last command to the end of its animation, ms.
    var end: [Double] = []
    /// The main thread's run loop at work, seconds, and its longest single turn, ms.
    var busy = 0.0, block = 0.0
    /// The whole process's CPU time, seconds.
    var cpu = 0.0
    /// The process's memory at the end, MB, and the thermal state (`ProcessInfo.ThermalState`), the worst.
    var memory = 0.0, heat = 0
    /// The GPU times of the animated background's own pass, ms, and its share of the resolution at the end.
    var background: [Double] = [], backgroundScale: Double?
    /// The frames over ``InterfaceTestMiss/limit``.
    var misses: [InterfaceTestMiss] = []
    var rounds = 1

    /// The frames the player saw: the screen's where they are known, else the display link's.
    var shown: InterfaceTestFrames { glass ?? main }
    /// Missed time for every second, ms (Apple calls under 5 good and over 10 bad): what the steps are ranked by.
    var hitchRate: Double { seconds > 0 ? shown.hitchMs / seconds : 0 }
    var busyShare: Double { seconds > 0 ? busy / seconds * 100 : 0 }
    var cpuShare: Double { seconds > 0 ? cpu / seconds * 100 : 0 }

    static func + (a: Self, b: Self) -> Self {
        var sum = a
        sum.main = a.main + b.main
        if let x = a.glass, let y = b.glass { sum.glass = x + y } else { sum.glass = nil }
        sum.seconds += b.seconds
        sum.first += b.first
        sum.end += b.end
        sum.busy += b.busy
        sum.block = max(a.block, b.block)
        sum.cpu += b.cpu
        sum.memory = max(a.memory, b.memory)
        sum.heat = max(a.heat, b.heat)
        sum.background += b.background
        sum.backgroundScale = b.backgroundScale ?? a.backgroundScale
        sum.misses += b.misses
        sum.rounds += b.rounds
        return sum
    }

    static func merged(_ samples: [Self]) -> Self? {
        guard let first = samples.first else { return nil }
        return samples.dropFirst().reduce(first, +)
    }
}

/// A leg's samples of the first round, one per round (the first is the cold one).
struct InterfaceTestResult: Equatable, Sendable {
    let step: String
    let leg: String
    /// The first round is told apart (``InterfaceTestLeg/apart``).
    var apart = true
    var samples: [InterfaceTestSample] = []

    var name: String { "\(step).\(leg)" }
    var cold: InterfaceTestSample? { samples.first }
    /// The later rounds together; nil when there was only one.
    var warm: InterfaceTestSample? { InterfaceTestSample.merged(Array(samples.dropFirst())) }
    var all: InterfaceTestSample? { InterfaceTestSample.merged(samples) }
    /// The lines of the leg in the log: the cold round and the warm ones, or all of them.
    var runs: [(name: String, sample: InterfaceTestSample)] {
        if apart, let cold, let warm { return [("cold", cold), ("warm", warm)] }
        return all.map { [("all", $0)] } ?? []
    }
}

/// One step of the second round: as it is, and with each effect off.
struct InterfaceTestComparison: Equatable, Sendable {
    let step: String
    let plain: InterfaceTestSample
    var without: [(effect: InterfaceTestEffect, sample: InterfaceTestSample)] = []

    static func == (a: Self, b: Self) -> Bool {
        a.step == b.step && a.plain == b.plain && a.without.map(\.effect) == b.without.map(\.effect) && a.without.map(\.sample) == b.without.map(\.sample)
    }
}

enum InterfaceTestRanking {
    /// The [count] worst steps of [results]: the most missed time a second over all of a step's legs, then the busier main thread.
    static func worstSteps(_ results: [InterfaceTestResult], count: Int) -> [String] {
        var order: [String] = []
        var samples: [String: [InterfaceTestSample]] = [:]
        for result in results {
            if samples[result.step] == nil { order.append(result.step) }
            samples[result.step, default: []] += result.samples
        }
        let ranked = order.enumerated().compactMap { index, step in
            InterfaceTestSample.merged(samples[step] ?? []).map { (step: step, index: index, sample: $0) }
        }
        return ranked.sorted {
            if $0.sample.hitchRate != $1.sample.hitchRate { return $0.sample.hitchRate > $1.sample.hitchRate }
            if $0.sample.busyShare != $1.sample.busyShare { return $0.sample.busyShare > $1.sample.busyShare }
            return $0.index < $1.index
        }.prefix(count).map(\.step)
    }

    /// The [count] worst legs, for the verdict.
    static func worstLegs(_ results: [InterfaceTestResult], count: Int) -> [(name: String, sample: InterfaceTestSample)] {
        results.compactMap { result in result.all.map { (result.name, $0) } }
            .sorted { $0.1.hitchRate != $1.1.hitchRate ? $0.1.hitchRate > $1.1.hitchRate : $0.1.busyShare > $1.1.busyShare }
            .prefix(count).map { (name: $0.0, sample: $0.1) }
    }

    /// The missed time a second each effect cost over all compared steps, ms: how much less there was without it. The most first.
    static func costs(_ comparisons: [InterfaceTestComparison]) -> [(effect: InterfaceTestEffect, hitchRate: Double, busy: Double)] {
        InterfaceTestEffect.allCases.compactMap { effect -> (effect: InterfaceTestEffect, hitchRate: Double, busy: Double)? in
            let pairs = comparisons.compactMap { comparison in
                comparison.without.first { $0.effect == effect }.map { (comparison.plain, $0.sample) }
            }
            guard !pairs.isEmpty else { return nil }
            let count = Double(pairs.count)
            return (effect, pairs.reduce(0) { $0 + $1.0.hitchRate - $1.1.hitchRate } / count,
                    pairs.reduce(0) { $0 + $1.0.busyShare - $1.1.busyShare } / count)
        }.sorted { $0.hitchRate != $1.hitchRate ? $0.hitchRate > $1.hitchRate : $0.busy > $1.busy }
    }
}

/// A frame that took over ``InterfaceTestMiss/limit`` ms, and what went on meanwhile.
struct InterfaceTestMiss: Equatable, Sendable {
    /// A frame this long is named in the log, ms.
    static let limit = 100.0

    /// How long the frame took and when it came, ms from the leg's start.
    let ms: Double, at: Double
    /// The main thread's work inside it, ms: near [ms] the app itself was busy; near 0 it waited for the GPU or the system's render
    /// server.
    let busy: Double
    /// Images decoded and backgrounds rendered (and their time together, ms), and the rows of a list built, in it.
    let decodes: Int, decodeMs: Double, rows: Int
    /// The screen shown, `from>to` where the leg changed it.
    var screen = ""

    /// What went on, in words of the log.
    var cause: String {
        var parts: [String] = []
        if decodes > 0 { parts.append("images(\(decodes),\(Int(decodeMs.rounded()))ms)") }
        if rows > 0 { parts.append("list(\(rows)rows)") }
        if busy < ms * 0.5 { parts.append("main_free") }
        return parts.isEmpty ? "main_busy" : parts.joined(separator: "+")
    }

    /// The misses among the frames at [times] after [from] and until [to] (seconds), with the main thread's turns [turns]
    /// and the [events] noted meanwhile.
    static func find(times: [Double], from: Double, to: Double, turns: [ClosedRange<Double>], events: [InterfaceTestSignals.Event]) -> [Self] {
        times.indices.dropFirst().compactMap { index in
            let (start, end) = (times[index - 1], times[index])
            guard end > from, end <= to, (end - start) * 1000 > limit else { return nil }
            let busy = turns.reduce(0) { $0 + max(0, min($1.upperBound, end) - max($1.lowerBound, start)) }
            // A decoding counts when any of it lay in the frame
            let decoded = events.filter { ($0.kind == .decode || $0.kind == .render) && $0.time >= start && $0.time - $0.value / 1000 <= end }
            // A list notes its rows as it appears, a moment before or in the long frame
            let rows = events.last { $0.kind == .list && $0.time >= start - 0.05 && $0.time <= end }
            return Self(ms: (end - start) * 1000, at: (end - from) * 1000, busy: busy * 1000, decodes: decoded.count,
                        decodeMs: decoded.reduce(0) { $0 + $1.value }, rows: Int(rows?.value ?? 0))
        }
    }
}
