#if DEBUG && canImport(UIKit)
import DelosMedia
import OSLog
import QuartzCore
import UIKit

/// DEBUG only: the frame times of the overview's opening and closing, logged under the category `OverviewMotion` when
/// the flight lands (frames, mean and 95th percentile interval, the longest, and the frames that took over 1.5 times
/// the display's frame), with a trace of the flight: its progress as each frame drew it, the steps of the closing
/// ([mark]) and every long frame, in milliseconds from the start, and the share of the time the main thread was busy. Read them with
/// `log show --predicate 'category == "OverviewMotion"'`.
@MainActor
final class OverviewFrameLog: NSObject {
    static let shared = OverviewFrameLog()
    private static let logger = Logger(subsystem: "io.github.meitoncz.delos", category: "OverviewMotion")
    private var link: CADisplayLink?
    private var last: CFTimeInterval = 0
    private var started: CFTimeInterval = 0
    private var intervals: [Double] = []
    private var trace: [String] = []
    private var lastProgress = Double.nan
    private var label = ""
    /// One refresh of the display the app is on, in milliseconds, read at ``start(_:)``.
    private var frame = 1000.0 / 60
    /// The main thread's CPU time at ``start(_:)``, seconds.
    private var cpuStarted = 0.0

    /// The CPU time the main thread (the caller's) has used so far, seconds.
    private static func mainThreadCPU() -> Double {
        var info = thread_basic_info()
        var count = mach_msg_type_number_t(MemoryLayout<thread_basic_info>.size / MemoryLayout<integer_t>.size)
        let thread = mach_thread_self()
        defer { mach_port_deallocate(mach_task_self_, thread) }
        let result = withUnsafeMutablePointer(to: &info) {
            $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) { thread_info(thread, thread_flavor_t(THREAD_BASIC_INFO), $0, &count) }
        }
        guard result == KERN_SUCCESS else { return 0 }
        return Double(info.user_time.seconds + info.system_time.seconds)
            + Double(info.user_time.microseconds + info.system_time.microseconds) / 1_000_000
    }

    func start(_ label: String) {
        stop()
        self.label = label
        intervals.removeAll(keepingCapacity: true)
        trace.removeAll(keepingCapacity: true)
        lastProgress = .nan
        last = 0
        started = CACurrentMediaTime()
        cpuStarted = Self.mainThreadCPU()
        frame = 1000 / Double(max(AppScene.screen?.maximumFramesPerSecond ?? 60, 1))
        let link = CADisplayLink(target: self, selector: #selector(tick(_:)))
        link.add(to: .main, forMode: .common)
        self.link = link
    }

    /// The flight drew its cover at [progress] (noted when it changed).
    func progress(_ progress: Double) {
        guard link != nil, progress != lastProgress else { return }
        lastProgress = progress
        note(String(format: "f=%.3f", progress))
    }

    /// ``progress(_:)`` from a shape's `path(in:)`, which SwiftUI may call off the main thread: noted at once on the main
    /// thread, else on the main actor's next turn.
    nonisolated static func drew(_ progress: Double) {
        if Thread.isMainThread {
            MainActor.assumeIsolated { shared.progress(progress) }
        } else {
            Task { @MainActor in shared.progress(progress) }
        }
    }

    /// A step of the motion happened now.
    func mark(_ step: String) {
        note(step)
    }

    private func note(_ text: String) {
        guard link != nil else { return }
        trace.append("\(Int((CACurrentMediaTime() - started) * 1000)):\(text)")
    }

    func stop() {
        guard let link else { return }
        link.invalidate()
        self.link = nil
        for chunk in stride(from: 0, to: trace.count, by: 24) {
            let line = trace[chunk..<min(chunk + 24, trace.count)].joined(separator: " ")
            Self.logger.notice("\(self.label, privacy: .public) trace \(line, privacy: .public)")
        }
        guard !intervals.isEmpty else { return }
        let sorted = intervals.sorted()
        let mean = intervals.reduce(0, +) / Double(intervals.count)
        let p50 = sorted[sorted.count / 2]
        let p95 = sorted[min(sorted.count - 1, Int(Double(sorted.count) * 0.95))]
        let hitches = intervals.filter { $0 > self.frame * 1.5 }.count
        let busy = (Self.mainThreadCPU() - cpuStarted) / max(CACurrentMediaTime() - started, 0.001) * 100
        Self.logger.notice("""
            \(self.label, privacy: .public) frames=\(self.intervals.count) mean=\(mean, format: .fixed(precision: 2))ms \
            p50=\(p50, format: .fixed(precision: 2))ms \
            p95=\(p95, format: .fixed(precision: 2))ms max=\(sorted.last ?? 0, format: .fixed(precision: 2))ms \
            hitches=\(hitches) target=\(self.frame, format: .fixed(precision: 2))ms main=\(busy, format: .fixed(precision: 0))%
            """)
    }

    @objc private func tick(_ link: CADisplayLink) {
        if last > 0 {
            let interval = (link.timestamp - last) * 1000
            intervals.append(interval)
            if interval > frame * 1.5 { note(String(format: "long=%.0fms", interval)) }
        }
        last = link.timestamp
    }
}
#endif
