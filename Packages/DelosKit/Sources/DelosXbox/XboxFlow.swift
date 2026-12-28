#if DELOS_XBOX
/// Where a stream's pictures go, second by second (XboxFlow.kt): how many the console sent whole, how many the decoder gave back and how many
/// were shown, with what could hold them up in between. It tells a console that sends fewer from a device that is behind.
struct XboxFlow {
    /// One second: whole pictures that arrived, came out of the decoder, were shown.
    private typealias Second = (arrived: Int, decoded: Int, shown: Int)

    private var seconds: [Second] = []
    private var first = 1
    private var before = (decoded: 0, shown: 0)
    private var behind = 0
    private var refused = 0
    private var queue = 0
    private var held = 0
    private var gap = 0

    private static let window = 10
    private static let kept = 3600

    /// Takes `second` and what the decoder has `decoded` and `shown` since the start; every tenth time a line for the log.
    mutating func add(_ second: XboxSecond, decoded: Int, shown: Int, decodeMs: Int) -> String? {
        // The decoder counts on threads of its own: a figure read in the middle may be one lower than the last
        seconds.append((second.frames, max(0, decoded - before.decoded), max(0, shown - before.shown)))
        before = (max(decoded, before.decoded), max(shown, before.shown))
        if seconds.count > Self.kept { seconds.removeFirst(); first += 1 }
        queue = max(queue, second.queueMost)
        held = max(held, second.submitMostMs)
        gap = max(gap, second.gapMostMs)
        guard second.number % Self.window == 0 else { return nil }
        let window = seconds.suffix(Self.window)
        func mean(_ of: (Second) -> Int) -> String { XboxReport.rounded(Double(window.reduce(0) { $0 + of($1) }) / Double(window.count)) }
        let line = "flow \(second.number): a second \(mean(\.arrived)) arrived, \(mean(\.decoded)) decoded, \(mean(\.shown)) shown; "
            + "at most \(queue) waiting, held \(held) ms, \(gap) ms apart by the console's clock; "
            + "\(second.behindTotal - behind) times behind, \(second.refusedTotal - refused) refused; decoding \(decodeMs) ms"
        behind = second.behindTotal
        refused = second.refusedTotal
        queue = 0
        held = 0
        gap = 0
        return line
    }

    /// Every second kept, a minute in a line.
    func lines() -> [String] {
        stride(from: 0, to: seconds.count, by: 60).map { from in
            "from second \(first + from) (arrived/decoded/shown): "
                + seconds[from..<min(from + 60, seconds.count)].map { "\($0.arrived)/\($0.decoded)/\($0.shown)" }.joined(separator: " ")
        }
    }
}
#endif
