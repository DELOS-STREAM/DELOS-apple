#if DEBUG
import DelosCore
import Metal
import QuartzCore
import SwiftUI
import Synchronization
#if canImport(UIKit)
import UIKit
#endif

/// `-DelosDemo YES -DelosScreen tunnelbenchmark`: flies every launch tunnel for `-DelosTunnelSeconds` (10) at full speed over the whole window
/// and writes a line for each to the console and the diagnostic log (`TunnelPreview.kt · TunnelBenchmark`): the time between shown frames
/// (average, 95th percentile, worst) and the GPU's work per frame. The screen stays on while it runs; [onDone] leaves it.
/// `-DelosTunnelRate 120` asks the display for that rate: by itself an iPhone runs a `TimelineView` at 60, and its GPU then slows its clock.
struct TunnelBenchmark: View {
    static let screen = "tunnelbenchmark"
    static var asked: Bool { DemoHarness.on && UserDefaults.standard.string(forKey: "DelosScreen") == screen }
    private static let tag = "TunnelBenchmark"
    /// The first second of a tunnel does not count: the clocks of the GPU settle.
    private static let settle = 1.0
    /// A tunnel without a picture after so long is left out.
    private static let patience = 10.0

    let onDone: @MainActor () -> Void
    @Environment(\.delosPassageColors) private var passage
    @Environment(\.scenePhase) private var phase
    @State private var index = 0
    @State private var started = LaunchDirector.now()
    @State private var run = LaunchTunnelRun()
    @State private var pace = Pace()

    /// The display's frames at the rate asked for.
    @MainActor @Observable final class Pace: NSObject {
        private(set) var frame = 0
        @ObservationIgnored private var link: CADisplayLink?
        static var rate: Double { UserDefaults.standard.double(forKey: "DelosTunnelRate") }

        func start() {
            guard Self.rate > 0, link == nil else { return }
            #if os(macOS)
            guard let link = NSScreen.main?.displayLink(target: self, selector: #selector(tick)) else { return }
            #else
            let link = CADisplayLink(target: self, selector: #selector(tick))
            #endif
            let rate = Float(Self.rate)
            link.preferredFrameRateRange = CAFrameRateRange(minimum: rate, maximum: rate, preferred: rate)
            link.add(to: .main, forMode: .common)
            self.link = link
        }

        func stop() {
            link?.invalidate()
            link = nil
        }

        @objc private func tick() { frame += 1 }
    }

    /// A tunnel the player interrupted (the app left the screen) is measured again.
    private struct Turn: Equatable {
        let index: Int
        let active: Bool
    }

    var body: some View {
        ZStack {
            Color.black
            if let tunnel = tunnel {
                Group {
                    if Pace.rate > 0 {
                        let _ = pace.frame
                        scene(tunnel)
                    } else {
                        TimelineView(.animation) { _ in scene(tunnel) }
                    }
                }
                .id(index)
            }
        }
        .ignoresSafeArea()
        .onAppear {
            IdleTimer.disabled = true
            pace.start()
            Self.log(Self.device)
        }
        .onDisappear {
            IdleTimer.disabled = false
            pace.stop()
            TunnelRenderer.shared.probe.withLock { $0 = nil }
        }
        .task(id: Turn(index: index, active: phase == .active)) { if phase == .active { await measure() } }
    }

    private func scene(_ tunnel: LaunchTunnel) -> some View {
        LaunchTunnelScene(tunnel: tunnel, run: run, time: LaunchDirector.now() - started, progress: 1, opening: 0, colours: TunnelColours(passage))
    }

    private var tunnel: LaunchTunnel? { LaunchTunnel.allCases.indices.contains(index) ? LaunchTunnel.allCases[index] : nil }

    private func measure() async {
        guard let tunnel else {
            Self.log("done")
            return onDone()
        }
        let asked = UserDefaults.standard.double(forKey: "DelosTunnelSeconds"), seconds = asked > 0 ? asked : 10
        let frames = TunnelFrames()
        TunnelRenderer.shared.probe.withLock { $0 = frames }
        do {
            // Its pipeline is made first
            let from = LaunchDirector.now()
            while frames.isEmpty, LaunchDirector.now() - from < Self.patience { try await Task.sleep(for: .seconds(0.05)) }
            try await Task.sleep(for: .seconds(Self.settle))
            frames.clear()
            try await Task.sleep(for: .seconds(seconds))
        } catch { return }
        Self.log("\(tunnel.rawValue) \(frames.line), heat \(Self.heat)")
        run = LaunchTunnelRun()
        started = LaunchDirector.now()
        index += 1
    }

    private static func log(_ line: String) {
        DiagLog.i(tag, line)
        // `devicectl device process launch --console` shows what the app prints; a pipe would hold it back
        print("\(tag): \(line)")
        fflush(stdout)
    }

    /// What the numbers depend on beside the device itself.
    private static var device: String {
        var system = utsname()
        uname(&system)
        let model = withUnsafeBytes(of: &system.machine) { String(decoding: $0.prefix { $0 != 0 }, as: UTF8.self) }
        #if canImport(UIKit)
        let rate = "\(UIScreen.main.maximumFramesPerSecond) Hz"
        #else
        let rate = "\(NSScreen.main?.maximumFramesPerSecond ?? 0) Hz"
        #endif
        return "\(model), \(MTLCreateSystemDefaultDevice()?.name ?? "no GPU"), up to \(rate), low power mode \(ProcessInfo.processInfo.isLowPowerModeEnabled ? "on" : "off"), heat \(heat), \(TunnelRecipe.dust) particles"
    }

    private static var heat: String {
        switch ProcessInfo.processInfo.thermalState {
        case .nominal: "nominal"
        case .fair: "fair"
        case .serious: "serious"
        case .critical: "critical"
        @unknown default: "not known"
        }
    }
}

/// The frame times of one tunnel (`TunnelPreview.kt · Frames`), in seconds.
final class TunnelFrames: Sendable {
    private struct Times {
        var shown: [Double] = [], gpu: [Double] = []
        var size = (width: 0, height: 0)
    }
    private let times = Mutex(Times())

    var isEmpty: Bool { times.withLock { $0.gpu.isEmpty } }

    func clear() { times.withLock { $0.shown = []; $0.gpu = [] } }

    /// Before the frame is presented and its commands are committed.
    func watch(_ buffer: any MTLCommandBuffer, _ drawable: any CAMetalDrawable) {
        let size = (width: drawable.texture.width, height: drawable.texture.height)
        times.withLock { $0.size = size }
        #if !targetEnvironment(simulator)
        // 0: it never reached the screen. A simulator does not tell
        drawable.addPresentedHandler { [self] in if $0.presentedTime > 0 { shown(at: $0.presentedTime) } }
        #endif
        buffer.addCompletedHandler { [self] in if $0.status == .completed { gpu($0.gpuEndTime - $0.gpuStartTime) } }
    }

    func shown(at time: Double) { times.withLock { $0.shown.append(time) } }
    func gpu(_ time: Double) { if time > 0 { times.withLock { $0.gpu.append(time) } } }

    /// The time between two frames in a row, and the GPU's per frame.
    var line: String {
        let times = times.withLock { $0 }, shown = times.shown.sorted()
        return "\(times.size.width)x\(times.size.height): frame \(Self.summary(zip(shown.dropFirst(), shown).map { $0 - $1 })), GPU \(Self.summary(times.gpu))"
    }

    private static func summary(_ times: [Double]) -> String {
        guard let worst = times.max() else { return "not known" }
        func ms(_ seconds: Double) -> String { String(format: "%.2f", locale: Locale(identifier: "en_US_POSIX"), seconds * 1000) }
        let late = times.sorted()[min(times.count * 95 / 100, times.count - 1)]
        return "avg \(ms(times.reduce(0, +) / Double(times.count))) p95 \(ms(late)) worst \(ms(worst)) ms (\(times.count))"
    }
}
#endif
