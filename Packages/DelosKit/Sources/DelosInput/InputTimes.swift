import Foundation

/// How long a controller's reading takes from the system's time stamp to the core's send queue, a line a second in debug
/// builds (`InputPerf`).
struct InputTimes {
    private var milliseconds: [Double] = []
    /// Readings whose time stamp is on no clock we know (0, or not within the last second).
    private var unknown = 0
    private var started: Double?

    /// Counts the reading stamped `event`, sent at `now` (both seconds since the start of the device). Returns the line that is
    /// due: median, 95th percentile and longest of the readings since the last one.
    mutating func add(event: Double, now: Double) -> String? {
        if (0..<1).contains(now - event) { milliseconds.append((now - event) * 1000) } else { unknown += 1 }
        let since = started ?? now
        started = since
        guard now - since >= 1 else { return nil }
        defer { self = InputTimes() }
        let sorted = milliseconds.sorted()
        guard let longest = sorted.last else { return "event->send n=0 unknown=\(unknown)" }
        func percentile(_ share: Double) -> Double { sorted[min(sorted.count - 1, Int(Double(sorted.count) * share))] }
        return String(format: "event->send ms p50=%.2f p95=%.2f max=%.2f n=%d unknown=%d",
                      percentile(0.5), percentile(0.95), longest, sorted.count, unknown)
    }
}
