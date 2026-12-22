import DelosCore
import Darwin
import Foundation
import os
import Synchronization

/// The A/B numbers of a stream (DELOS-android #173, Android `AbStats.kt`, itself the Linux engine's): while a measured
/// stream runs, a sample every 5 s and one summary at its end, as `[A/B apple] …` lines under the os_log category `DelosAB`
/// (subsystem `io.github.meitoncz.delos`) and in the diagnostic log; `tools/bench/apple-ab-report.sh` lays two runs side by
/// side. A metric the stream cannot measure is left out of its lines (unavailable, never 0).
public enum AbMetrics {
    public static let engine = "apple"
    public static let category = "DelosAB"
    private static let logger = Logger(subsystem: "io.github.meitoncz.delos", category: category)

    /// The metric names, in the report's order (Android's and the Linux engine's). The fps metrics are better higher, all
    /// others lower.
    public static let names = [
        "receivedFps", "decodedFps", "drawnFps", "onePercentLowFps", "decodeMs", "handOffMs", "frameWaitMs", "frameWaitP95Ms",
        "presentMs", "toPresentMs", "toPresentP95Ms", "renderMs", "lossPct", "jitterDropPct", "rttMs", "rttVarMs", "hostMs", "cpuPct",
    ]

    static func higherIsBetter(_ name: String) -> Bool { name.hasSuffix("Fps") }

    /// `name=value` pairs in ``names``' order, one decimal (two for small values).
    static func format(_ values: [String: Double]) -> String {
        names.compactMap { name in values[name].map { "\(name)=\(number($0))" } }.joined(separator: " ")
    }

    static func number(_ value: Double) -> String {
        String(format: abs(value) < 10 ? "%.2f" : "%.1f", locale: Locale(identifier: "en_US_POSIX"), value)
    }

    /// The line as the log shows it.
    static func line(_ text: String) -> String { "[A/B \(engine)] \(text)" }

    /// Writes `text` as an A/B line to the console and the diagnostic log.
    static func log(_ text: String) {
        let line = line(text)
        logger.notice("\(line, privacy: .public)")
        DiagLog.i("Stream", line)
    }
}

/// A session's samples and its summary line: the average of each metric over the samples and its worst sample (the
/// lowest of an fps metric, the highest of the others), the session's duration, and the drops and stalls the stream counted.
struct AbSummary {
    private var samples: [[String: Double]] = []
    var count: Int { samples.count }

    mutating func add(_ sample: [String: Double]) {
        if !sample.isEmpty { samples.append(sample) }
    }

    func average(_ name: String) -> Double? {
        let values = samples.compactMap { $0[name] }
        return values.isEmpty ? nil : values.reduce(0, +) / Double(values.count)
    }

    /// How many samples had the metric.
    func count(of name: String) -> Int { samples.count { $0[name] != nil } }

    func worst(_ name: String) -> Double? {
        let values = samples.compactMap { $0[name] }
        return AbMetrics.higherIsBetter(name) ? values.min() : values.max()
    }

    /// `summary duration=…s samples=N drops=… stalls=… name.avg=… name.worst=…`; `drops` and `stalls` are left out when unknown.
    func line(seconds: Double, drops: Int?, stalls: Int?) -> String {
        var text = "summary duration=\(AbMetrics.number(seconds))s samples=\(count)"
        if let drops { text += " drops=\(drops)" }
        if let stalls { text += " stalls=\(stalls)" }
        for name in AbMetrics.names {
            guard let average = average(name), let worst = worst(name) else { continue }
            text += " \(name).avg=\(AbMetrics.number(average)) \(name).worst=\(AbMetrics.number(worst))"
        }
        return text
    }
}

/// The stream's per-second statistics windows gathered into a 5 s sample: each metric is the average of the windows that had
/// it. A window whose drawn rate fell below half the stream's frame rate is a stall.
struct AbWindows {
    let streamFPS: Double
    let windowsPerSample: Int
    private var pending: [[String: Double]] = []
    private(set) var stalls = 0

    init(streamFPS: Double, windowsPerSample: Int = 5) {
        self.streamFPS = streamFPS
        self.windowsPerSample = windowsPerSample
    }

    /// Adds a 1 s window; returns the 5 s sample when one is complete, else nil.
    mutating func add(_ window: [String: Double]) -> [String: Double]? {
        if let drawn = window["drawnFps"], drawn < streamFPS / 2 { stalls += 1 }
        pending.append(window)
        guard pending.count >= windowsPerSample else { return nil }
        var sample: [String: Double] = [:]
        for name in AbMetrics.names {
            let values = pending.compactMap { $0[name] }
            if !values.isEmpty { sample[name] = values.reduce(0, +) / Double(values.count) }
        }
        pending.removeAll(keepingCapacity: true)
        return sample
    }
}

/// The process's CPU use in percent of one core (200 = two cores busy), from its user and system time (Android reads
/// /proc/self/stat; Apple's `getrusage`).
public struct ProcessCpu: Sendable {
    /// The process's CPU time so far, seconds; nil when it cannot be read.
    private let cpuSeconds: @Sendable () -> Double?
    private var last: (cpu: Double, at: Double)?

    init(cpuSeconds: @escaping @Sendable () -> Double? = { ProcessCpu.ownCPUSeconds() }) {
        self.cpuSeconds = cpuSeconds
    }

    /// The use since the last call; nil on the first call or when the time cannot be read.
    mutating func sample(now: Double) -> Double? {
        guard let cpu = cpuSeconds() else { return nil }
        defer { last = (cpu, now) }
        guard let last else { return nil }
        return Self.percent(fromCPU: last.cpu, toCPU: cpu, from: last.at, to: now)
    }

    static func percent(fromCPU: Double, toCPU: Double, from: Double, to: Double) -> Double? {
        let seconds = to - from
        guard seconds > 0 else { return nil }
        return (toCPU - fromCPU) / seconds * 100
    }

    public static func ownCPUSeconds() -> Double? {
        var usage = rusage()
        guard getrusage(RUSAGE_SELF, &usage) == 0 else { return nil }
        func seconds(_ time: timeval) -> Double { Double(time.tv_sec) + Double(time.tv_usec) / 1_000_000 }
        return seconds(usage.ru_utime) + seconds(usage.ru_stime)
    }
}

/// One measured stream's A/B log: ``window(_:network:onePercentLowFPS:now:)`` once per statistics window (about a second,
/// from the stream's statistics sampler), ``summary(drops:now:)`` when the stream stops. `log` receives each complete line's text.
final class AbRecorder: Sendable {
    /// The network figures of a window; a value that is not known is nil.
    struct Network: Sendable {
        var receivedFPS: Double?
        var lossPercent: Double?
        var rttMilliseconds: Double?
        var rttVarianceMilliseconds: Double?
        var hostMilliseconds: Double?
    }

    private struct State {
        var windows: AbWindows
        var summary = AbSummary()
        var cpu: ProcessCpu?
        var started: Double?
        var finished = false
    }

    private let state: Mutex<State>
    private let log: @Sendable (String) -> Void

    init(streamFPS: Double, cpu: ProcessCpu? = ProcessCpu(), log: @escaping @Sendable (String) -> Void = AbMetrics.log) {
        state = Mutex(State(windows: AbWindows(streamFPS: streamFPS), cpu: cpu))
        self.log = log
    }

    func window(_ frames: AbFrames.Window, network: Network, onePercentLowFPS: Double?, now: Double) {
        let line = state.withLock { s -> String? in
            guard !s.finished else { return nil }
            if s.started == nil {
                s.started = now - frames.seconds
                _ = s.cpu?.sample(now: now)
            }
            guard var sample = s.windows.add(Self.values(frames, network: network, onePercentLowFPS: onePercentLowFPS))
            else { return nil }
            if let usage = s.cpu?.sample(now: now) { sample["cpuPct"] = usage }
            s.summary.add(sample)
            return "sample " + AbMetrics.format(sample)
        }
        if let line { log(line) }
    }

    /// The summary line, once: `drops` are the stream's lost, skipped and unshown frames. Nothing when no window was recorded.
    func summary(drops: Int, now: Double) {
        let line = state.withLock { s -> String? in
            guard !s.finished, let started = s.started else { return nil }
            s.finished = true
            return s.summary.line(seconds: now - started, drops: drops, stalls: s.windows.stalls)
        }
        if let line { log(line) }
    }

    /// A window's metrics: only what was measured in it. `frames` nil: the renderer decodes and presents out of sight.
    static func values(_ frames: AbFrames.Window?, network: Network, onePercentLowFPS: Double?) -> [String: Double] {
        var values: [String: Double] = [:]
        values["receivedFps"] = network.receivedFPS
        if let frames, frames.seconds > 0 {
            values["decodedFps"] = Double(frames.decoded) / frames.seconds
            values["drawnFps"] = Double(frames.released) / frames.seconds
        }
        values["onePercentLowFps"] = onePercentLowFPS
        values["decodeMs"] = frames?.decode?.averageMilliseconds
        values["handOffMs"] = frames?.handOff?.averageMilliseconds
        if let wait = frames?.frameWait {
            values["frameWaitMs"] = wait.averageMilliseconds
            values["frameWaitP95Ms"] = wait.p95Milliseconds
        }
        values["presentMs"] = frames?.present?.averageMilliseconds
        if let toPresent = frames?.toPresent {
            values["toPresentMs"] = toPresent.averageMilliseconds
            values["toPresentP95Ms"] = toPresent.p95Milliseconds
        }
        values["lossPct"] = network.lossPercent
        if let rtt = network.rttMilliseconds, rtt > 0 {
            values["rttMs"] = rtt
            values["rttVarMs"] = network.rttVarianceMilliseconds
        }
        values["hostMs"] = network.hostMilliseconds
        return values
    }
}
