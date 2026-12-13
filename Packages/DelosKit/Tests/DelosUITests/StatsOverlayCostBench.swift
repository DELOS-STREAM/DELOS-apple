#if os(macOS)
import AppKit
import DelosMedia
import IOKit
import QuartzCore
import SwiftUI
import Testing
@testable import DelosUI

/// What the statistics overlay costs over a picture that changes at every refresh, on this Mac: a transparent window with a
/// layer the render server moves at the display's rate (the stream's video stands in for it), and over it nothing, Full or
/// Compact (``StreamStatsOverlay``) with readings that change once a second, as a stream's do. Printed per run: this process's
/// main thread and total CPU time a second, the instructions it retired a second (its work, steadier than CPU time while other
/// work loads the machine), and the GPU's mean busy share (IOAccelerator's "Device Utilization %", the whole machine's) while
/// it ran. Nothing is asserted.
///
/// A harness, not part of the normal run (each case shows its window for `DELOS_STATS_BENCH_SECONDS`, default 8;
/// `DELOS_STATS_BENCH_VARIANTS` picks the cases, default `none,full,compact`):
///
///     DELOS_STATS_BENCH=1 swift test --filter StatsOverlayCostBench
@Suite(.serialized, .enabled(if: ProcessInfo.processInfo.environment["DELOS_STATS_BENCH"] != nil))
@MainActor
struct StatsOverlayCostBench {
    private static let size = CGSize(width: 1280, height: 720)

    @Observable
    final class Feed {
        var statistics = StreamStatistics.healthPreview
    }

    @Test func overlayCost() async throws {
        NSApplication.shared.setActivationPolicy(.accessory)
        let seconds = Double(ProcessInfo.processInfo.environment["DELOS_STATS_BENCH_SECONDS"] ?? "") ?? 8
        for round in 1...2 {
            let variants = (ProcessInfo.processInfo.environment["DELOS_STATS_BENCH_VARIANTS"] ?? "none,full,compact").split(separator: ",")
            for variant in variants.map(String.init) {
                let result = await run(variant, seconds: seconds)
                print(String(format: "StatsBench r%d %@: main %.1f ms/s, process %.1f ms/s, %.1f M instructions/s, GPU %.1f %%",
                             round, variant, result.main, result.process, result.instructions, result.gpu))
            }
        }
    }

    private func run(_ variant: String, seconds: Double) async -> (main: Double, process: Double, instructions: Double, gpu: Double) {
        let window = NSWindow(contentRect: CGRect(origin: CGPoint(x: 80, y: 80), size: Self.size), styleMask: [.borderless],
                              backing: .buffered, defer: false)
        let root = NSView(frame: CGRect(origin: .zero, size: Self.size))
        root.wantsLayer = true
        root.layer?.backgroundColor = .black
        root.layer?.addSublayer(Self.picture())
        let feed = Feed()
        let motion = StatsMotion(shown: true)
        let stage = Stage(size: Self.size)
        if variant != "none" {
            // "compact-still": Compact with reduced motion, its row standing
            let overlay = NSHostingView(rootView: FeedOverlay(feed: feed, compact: variant.hasPrefix("compact"), motion: motion)
                .environment(\.stage, stage).environment(\.reducedMotion, variant == "compact-still")
                .frame(width: Self.size.width, height: Self.size.height))
            overlay.frame = root.bounds
            root.addSubview(overlay)
        }
        window.contentView = root
        // Invisible on the screen (the owner works on this Mac) and never in the way of the mouse; still drawn
        window.alphaValue = 0
        window.ignoresMouseEvents = true
        window.orderFrontRegardless()
        // Settle: the window's first frames and the overlay's entrance
        try? await Task.sleep(for: .seconds(1.5))
        let mainBefore = Self.mainThreadSeconds()
        let processBefore = Self.processSeconds()
        let instructionsBefore = Self.instructions()
        let started = Date()
        var gpu: [Double] = []
        var tick = 0
        while Date().timeIntervalSince(started) < seconds {
            try? await Task.sleep(for: .milliseconds(100))
            if let busy = Self.gpuBusy() { gpu.append(busy) }
            tick += 1
            if tick % 10 == 0 {
                // New readings once a second
                var next = StreamStatistics.healthPreview
                next.renderingFPS = 48 + Double(tick / 10 % 7)
                next.networkMilliseconds = 60 + Double(tick / 10 % 4)
                feed.statistics = next
            }
        }
        let elapsed = Date().timeIntervalSince(started)
        let main = (Self.mainThreadSeconds() - mainBefore) / elapsed * 1000
        let process = (Self.processSeconds() - processBefore) / elapsed * 1000
        let instructions = Double(Self.instructions() - instructionsBefore) / elapsed / 1e6
        window.orderOut(nil)
        window.contentView = nil
        try? await Task.sleep(for: .milliseconds(300))
        return (main, process, instructions, gpu.isEmpty ? -1 : gpu.reduce(0, +) / Double(gpu.count))
    }

    /// A wide picture of colour bands that the render server slides across the window, one step at every refresh.
    private static func picture() -> CALayer {
        let width = Int(size.width) * 2
        let height = Int(size.height)
        let space = CGColorSpaceCreateDeviceRGB()
        let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0, space: space,
                                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        for band in 0..<32 {
            context.setFillColor(NSColor(hue: CGFloat(band) / 32, saturation: 0.8, brightness: 0.9, alpha: 1).cgColor)
            context.fill(CGRect(x: band * width / 32, y: 0, width: width / 32, height: height))
            context.setFillColor(NSColor(hue: CGFloat(31 - band) / 32, saturation: 0.7, brightness: 1, alpha: 1).cgColor)
            context.fillEllipse(in: CGRect(x: band * width / 32, y: (band * 97) % (height - 120), width: 110, height: 110))
        }
        let layer = CALayer()
        layer.contents = context.makeImage()
        layer.frame = CGRect(x: 0, y: 0, width: CGFloat(width), height: size.height)
        let slide = CABasicAnimation(keyPath: "position.x")
        slide.fromValue = CGFloat(width) / 2
        slide.toValue = CGFloat(width) / 2 - size.width
        slide.duration = 4
        slide.repeatCount = .infinity
        layer.add(slide, forKey: "slide")
        return layer
    }

    private static func mainThreadSeconds() -> Double {
        var info = thread_basic_info()
        var count = mach_msg_type_number_t(MemoryLayout<thread_basic_info>.size / MemoryLayout<integer_t>.size)
        // The bench runs on the main actor: this is the main thread
        let thread = mach_thread_self()
        defer { mach_port_deallocate(mach_task_self_, thread) }
        let status = withUnsafeMutablePointer(to: &info) {
            $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) { thread_info(thread, thread_flavor_t(THREAD_BASIC_INFO), $0, &count) }
        }
        guard status == KERN_SUCCESS else { return 0 }
        return Double(info.user_time.seconds + info.system_time.seconds) + Double(info.user_time.microseconds + info.system_time.microseconds) / 1e6
    }

    private static func processSeconds() -> Double {
        var usage = rusage()
        getrusage(RUSAGE_SELF, &usage)
        return Double(usage.ru_utime.tv_sec + usage.ru_stime.tv_sec) + Double(usage.ru_utime.tv_usec + usage.ru_stime.tv_usec) / 1e6
    }

    /// The instructions this process has retired: its work, whatever cores and clocks the machine's load gives it.
    private static func instructions() -> UInt64 {
        var info = rusage_info_v4()
        let status = withUnsafeMutablePointer(to: &info) {
            $0.withMemoryRebound(to: rusage_info_t?.self, capacity: 1) { proc_pid_rusage(getpid(), RUSAGE_INFO_V4, $0) }
        }
        return status == 0 ? info.ri_instructions : 0
    }

    /// The GPU's busy share now (percent), from the IOAccelerator's performance statistics.
    private static func gpuBusy() -> Double? {
        var iterator: io_iterator_t = 0
        guard IOServiceGetMatchingServices(kIOMainPortDefault, IOServiceMatching("IOAccelerator"), &iterator) == KERN_SUCCESS else { return nil }
        defer { IOObjectRelease(iterator) }
        var busy: Double?
        while case let service = IOIteratorNext(iterator), service != 0 {
            defer { IOObjectRelease(service) }
            if let stats = IORegistryEntryCreateCFProperty(service, "PerformanceStatistics" as CFString, kCFAllocatorDefault, 0)?
                .takeRetainedValue() as? [String: Any], let value = stats["Device Utilization %"] as? NSNumber {
                busy = max(busy ?? 0, value.doubleValue)
            }
        }
        return busy
    }
}

/// The overlay over the stand-in picture, with the readings the bench feeds it.
private struct FeedOverlay: View {
    let feed: StatsOverlayCostBench.Feed
    let compact: Bool
    let motion: StatsMotion

    var body: some View {
        StreamStatsOverlay(statistics: feed.statistics, compact: compact, sentFPS: 60, motion: motion)
    }
}
#endif
