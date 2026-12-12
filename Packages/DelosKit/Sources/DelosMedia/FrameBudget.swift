import Foundation

/// Whether the drawing keeps its frame budget on this device with one combination of settings, from what streams measured
/// (Android `FrameBudget.java`; owner, 2026-12-12: a note in Settings backed by evidence replaces the "too heavy" toast during
/// the stream, which fired on an iPad that showed every frame).
///
/// The pipeline books about a second at a time (``FrameBudgetMeter``): the frames due (the stream's frames, plus the refreshes
/// DELOS Tide fills) and those missed (a drawing whose GPU work ended after its refresh, a Tide refresh the busy GPU could not
/// take). Windows with fewer than ``minimumWindowFrames`` frames (a paused or static stream) do not count. A combination that
/// ran for at least ``minimumSeconds`` in a stream gets a verdict: it missed its budget when more than ``missedShare`` of its
/// frames were missed, else it kept it. A shorter run gives no verdict, so the previous one stays. The GPU time per frame is
/// not part of the rule; a refresh that waits for the GPU keeps its frame in the queue here, so only a late or empty refresh
/// counts.
public enum FrameBudget {
    public static let minimumSeconds = 30.0
    public static let missedShare = 0.05
    public static let minimumWindowFrames = 20

    /// The combination's key (Android `FrameBudget.combination`): the output refresh rate the stream asks for (`fps` times DELOS
    /// Tide's multiplier), the upscaler's mode ("off" while it is off), the supersampling level where the mode scales (0
    /// otherwise) and the Tide multiplier, e.g. `120hz-pearl-ss1-tide2`. Settings computes the same key from the stored values.
    public static func combination(fps: Double, upscaler: UpscalerSettings, frameGeneration: FrameGenerationSettings) -> String {
        let tide = frameGeneration.enabled ? max(1, min(4, frameGeneration.multiplier)) : 1
        let hz = Int((max(1, fps) * Double(tide)).rounded())
        let upscale = upscaler.enabled ? upscaler.mode.rawValue : "off"
        let level = upscaler.enabled && upscaler.mode.scales ? (upscaler.supersamplingLevel >= 2 ? 2 : 1) : 0
        return "\(hz)hz-\(upscale)-ss\(level)-tide\(tide)"
    }
}

/// A combination's result in one stream.
public struct FrameBudgetVerdict: Sendable, Equatable {
    /// Whether the drawing kept its budget.
    public var kept: Bool
    /// Whether supersampling ran during the measured windows.
    public var supersampled: Bool
    public var seconds: Double
    /// Missed frames as a share of the due ones.
    public var missedShare: Double

    public init(kept: Bool, supersampled: Bool, seconds: Double, missedShare: Double) {
        self.kept = kept
        self.supersampled = supersampled
        self.seconds = seconds
        self.missedShare = missedShare
    }
}

/// One stream's measurements per combination (Android `FrameBudget.Tally`).
public struct FrameBudgetTally: Sendable {
    private struct Totals: Sendable {
        var seconds = 0.0
        var expected = 0
        var missed = 0
        var supersampled = false
    }

    private var order: [String] = []
    private var totals: [String: Totals] = [:]

    public init() {}

    /// One window of `seconds` with `expected` frames to show, `missed` of them not shown in time.
    public mutating func add(_ combination: String, seconds: Double, expected: Int, missed: Int, supersampled: Bool) {
        guard expected >= FrameBudget.minimumWindowFrames, seconds > 0 else { return }
        if totals[combination] == nil { order.append(combination) }
        var t = totals[combination] ?? Totals()
        t.seconds += seconds
        t.expected += expected
        t.missed += max(0, min(missed, expected))
        t.supersampled = t.supersampled || supersampled
        totals[combination] = t
    }

    /// The verdict of every combination measured for at least ``FrameBudget/minimumSeconds``.
    public var verdicts: [String: FrameBudgetVerdict] {
        var verdicts: [String: FrameBudgetVerdict] = [:]
        for (combination, t) in totals where t.seconds >= FrameBudget.minimumSeconds {
            let share = Double(t.missed) / Double(t.expected)
            verdicts[combination] = FrameBudgetVerdict(
                kept: share <= FrameBudget.missedShare, supersampled: t.supersampled, seconds: t.seconds, missedShare: share)
        }
        return verdicts
    }

    /// The log line of every measured combination.
    public var description: String {
        "Frame budget:" + order.compactMap { combination in
            totals[combination].map { t in
                " \(combination) \(Int(t.seconds.rounded())) s, \(t.missed) of \(t.expected) frames missed"
                    + (t.supersampled ? " (supersampling)" : "") + ";"
            }
        }.joined()
    }
}

/// Collects the frames due and missed in windows of about a second on the renderer's clock.
struct FrameBudgetMeter {
    static let windowSeconds = 1.0

    struct Window: Equatable {
        var seconds: Double
        var expected: Int
        var missed: Int
    }

    private var start: Double?
    private var dueCount = 0
    private var missedCount = 0

    /// A frame or a Tide refresh was due.
    mutating func due(at now: Double) { open(now); dueCount += 1 }
    /// A due frame was not shown in time (booked when that is known, e.g. when the GPU work ended).
    mutating func miss() { missedCount += 1 }

    /// The window that ends at `now`, once it lasted a second.
    mutating func close(at now: Double) -> Window? {
        guard let start, now - start >= Self.windowSeconds else { return nil }
        defer { self = FrameBudgetMeter(); self.start = now }
        return Window(seconds: now - start, expected: dueCount, missed: missedCount)
    }

    mutating func reset() { self = FrameBudgetMeter() }

    private mutating func open(_ now: Double) { if start == nil { start = now } }
}
