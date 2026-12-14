import CoreMedia
import CoreVideo
import Foundation
@preconcurrency import Metal
import QuartzCore
import Synchronization
import Testing
@testable import DelosMedia

/// A 1920 × 1200 10-bit HDR PyroWave stream at 60 fps with DELOS Tide 2× (and DELOS Pearl) at 120 Hz on the iPad Pro 13"
/// panel, on the wall clock, as the iPad streamed it on 2026-12-13: the frames (``PyroWaveReference``'s encoder, a texture
/// that moves 8 px a frame) go through ``PyroWaveStream``'s GPU decoder into the Metal pipeline with Lowest latency pacing,
/// whose refreshes a second thread calls at 120 Hz with drawables of its own (``BenchDrawable``: three half-float targets of
/// the panel's size in turn), so the drawings run asynchronously and DELOS Tide's anchor pacer runs as on the device. A
/// refresh shows something new when a drawing presented its drawable (``StreamPerf``'s `late` counts the drawings whose GPU
/// work ended after their refresh). Prints the ``StreamPerf`` lines, the refreshes between two new pictures and a summary;
/// nothing about the machine's speed is asserted.
///
///     DELOS_PYROWAVE_TIDE_BENCH=1 swift test --filter PyroWaveTideBenchmark
///
/// `DELOS_PYROWAVE_TIDE_SECONDS` (default 10) sets the length of each case, `DELOS_PYROWAVE_TIDE_JITTER_MS` (default 2) the
/// frames' uniform arrival jitter. The encoded frames are kept in `/tmp/delos-pyrowave-bench`.
@Suite(.serialized, .enabled(if: ProcessInfo.processInfo.environment["DELOS_PYROWAVE_TIDE_BENCH"] != nil))
struct PyroWaveTideBenchmark {
    static let width = 1920, height = 1200
    static let panel = (width: 2752, height: 2064)
    static let streamFPS = 60, refreshHz = 120
    /// Distinct pictures: the texture's period is `pictures` × `step` px, so the loop has no cut.
    static let pictures = 8, step = 8
    /// About 600 KB a frame, the iPad's 285 Mbps at 60 fps.
    static let quantCode = 88

    struct Variant: CustomStringConvertible, Sendable {
        var tide: Bool
        var pearl: Bool
        /// Ambient mode (Blur) with Remove letterboxing, the owner's settings of 2026-12-13.
        var ambient = false
        var description: String { "tide \(tide) pearl \(pearl) ambient \(ambient)" }
    }

    @Test(arguments: [
        Variant(tide: true, pearl: true, ambient: true), Variant(tide: true, pearl: true), Variant(tide: true, pearl: false),
        Variant(tide: false, pearl: true),
    ])
    func pyroWaveAt120Hz(_ variant: Variant) throws {
        let environment = ProcessInfo.processInfo.environment
        let seconds = Double(environment["DELOS_PYROWAVE_TIDE_SECONDS"] ?? "") ?? 10
        let jitter = (Double(environment["DELOS_PYROWAVE_TIDE_JITTER_MS"] ?? "") ?? 2) / 1000
        let frames = try Self.encodedFrames()
        let lines = Mutex<[String]>([])
        let perf = StreamPerf { line in lines.withLock { $0.append(line) } }
        let options = VideoRenderOptions(
            upscaler: UpscalerSettings(enabled: variant.pearl, mode: .pearl, sharpness: 25, supersamplingLevel: 2),
            hdr: true, frameGeneration: FrameGenerationSettings(enabled: variant.tide, multiplier: 2),
            ambient: AmbientSettings(enabled: variant.ambient, removeLetterbox: variant.ambient))
        let pipeline = try #require(MetalPipeline(pacing: .lowestLatency, fps: Self.streamFPS, options: options, perf: perf))
        defer { pipeline.invalidate() }
        pipeline.setLinkFrameRate(Double(Self.refreshHz))
        perf.begin(requestedFPS: Self.streamFPS)
        let device = pipeline.drawer.device
        let renderer = DecodedRenderer(pipeline: pipeline)
        let stream = try #require(PyroWaveStream(
            width: Self.width, height: Self.height, chroma444: false, tenBit: true, fullRange: false, colorSpace: .rec2020,
            renderer: renderer, device: device))
        let description = MTLTextureDescriptor.texture2DDescriptor(
            pixelFormat: .rgba16Float, width: Self.panel.width, height: Self.panel.height, mipmapped: false)
        description.usage = [.renderTarget, .shaderRead]
        description.storageMode = .private
        let targets = try (0..<3).map { _ in try #require(device.makeTexture(descriptor: description)) }

        let frameInterval = 1.0 / Double(Self.streamFPS), refresh = 1.0 / Double(Self.refreshHz)
        let count = Int(seconds * Double(Self.streamFPS))
        let start = CACurrentMediaTime() + 0.2
        var generator = SystemRandomNumberGenerator()
        let arrivals = (0..<count).map {
            start + Double($0) * frameInterval + (jitter > 0 ? Double.random(in: -jitter...jitter, using: &generator) : 0)
        }
        let received = Mutex(false)
        let receive = Thread {
            for i in 0..<count {
                BenchClock.wait(until: arrivals[i])
                _ = frames[i % frames.count].withUnsafeBytes {
                    stream.submit($0, segments: [], criticalPackets: 0, hdr: true, metadata: nil, sourceTime: Double(i) * frameInterval, completeAt: nil)
                }
            }
            received.withLock { $0 = true }
        }
        let refreshes = Mutex((called: 0, lateCallbacks: 0))
        let shown = Mutex<[Bool]>([])
        let display = Thread {
            var k = 0
            var drawables: [BenchDrawable] = []
            while !received.withLock({ $0 }) {
                // A refresh phase that is not the stream's: the two clocks are never aligned
                let scheduled = start + 0.0031 + Double(k) * refresh
                BenchClock.wait(until: scheduled)
                let now = CACurrentMediaTime()
                let drawable = BenchDrawable(texture: targets[k % targets.count], presentation: scheduled + 2 * refresh)
                pipeline.tick(RefreshTick(
                    presentation: scheduled + 2 * refresh, refresh: refresh, drawable: drawable, deadline: scheduled + refresh))
                refreshes.withLock {
                    $0.called += 1
                    if now - scheduled > refresh / 2 { $0.lateCallbacks += 1 }
                }
                // A refresh's drawable may still be presented by a drawing that waited for its frame
                drawables.append(drawable)
                if drawables.count > 3 { shown.withLock { $0.append(drawables.removeFirst().presented) } }
                k += 1
            }
        }
        receive.qualityOfService = .userInteractive
        display.qualityOfService = .userInteractive
        receive.start()
        display.start()
        while !received.withLock({ $0 }) { Thread.sleep(forTimeInterval: 0.05) }
        stream.finish()
        perf.end()
        Thread.sleep(forTimeInterval: 0.3)

        let (called, lateCallbacks) = refreshes.withLock { ($0.called, $0.lateCallbacks) }
        // Refreshes from one new picture to the next, after the first second
        let sequence = Array(shown.withLock { $0 }.dropFirst(Self.refreshHz))
        var gaps: [Int: Int] = [:]
        var last: Int?
        for (index, presented) in sequence.enumerated() where presented {
            if let last { gaps[index - last, default: 0] += 1 }
            last = index
        }
        print("PYROWAVE TIDE BENCH \(variant) jitter \(jitter * 1000) ms, \(Self.width)x\(Self.height) -> "
              + "\(Self.panel.width)x\(Self.panel.height) (\(device.name)), frame \(frames[0].count / 1024) KB")
        let window = lines.withLock { $0 }
        for line in window { print("  \(line)") }
        func field(_ name: String, _ line: String) -> Double? {
            guard let range = line.range(of: " \(name)=") else { return nil }
            return Double(line[range.upperBound...].prefix { $0 != " " && $0 != "/" })
        }
        // Every full second
        let full = window.filter { $0.contains(" tick=") }.dropFirst().dropLast()
        func mean(_ name: String) -> Double {
            let values = full.compactMap { field(name, $0) }
            return values.isEmpty ? 0 : values.reduce(0, +) / Double(values.count)
        }
        print("  REFRESHES between new pictures: " + gaps.keys.sorted().map { "\($0): \(gaps[$0]!)" }.joined(separator: ", "))
        print(String(
            format: "  SUMMARY per second: draw %.1f prep %.1f (shown drawings %.1f) late %.1f gpu-busy %.1f skip %.1f; "
                + "refreshes called %d, late callbacks %d, presented %.1f %%",
            mean("draw"), mean("prep"), mean("draw") - mean("prep"), mean("late"), mean("gpu-busy"), mean("skip"),
            called, lateCallbacks, 100 * Double(sequence.filter { $0 }.count) / Double(max(sequence.count, 1))))
        print(String(
            format: "  GPU ms (medians, mean of the seconds): picture drawing %.2f, step %.2f, decode %.2f; passes conv %.2f "
                + "pearl %.2f tide %.2f amb %.2f present %.2f rest %.2f; qwait %.2f, callback blocked %.2f",
            mean("gpupic"), mean("gpustep"), mean("dect"), mean("conv"), mean("pearl"), mean("tide"), mean("amb"),
            mean("present"), mean("rest"), mean("qwait"), mean("block")))
    }

    /// The encoded frames, made once and kept in `/tmp` (the reference encoder takes seconds per frame).
    static func encodedFrames() throws -> [[UInt8]] {
        let folder = URL(fileURLWithPath: "/tmp/delos-pyrowave-bench")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let layout = try #require(PyroWaveLayout(width: width, height: height, chroma444: false))
        return try (0..<pictures).map { index in
            let file = folder.appendingPathComponent("\(width)x\(height)-q\(quantCode)-\(index)-of-\(pictures).pw")
            if let data = try? Data(contentsOf: file) { return [UInt8](data) }
            let frame = PyroWaveReference.encode(picture(layout, shift: index * step), layout: layout, quantCode: quantCode).frame
            try Data(frame).write(to: file)
            return frame
        }
    }

    /// A texture that repeats every `pictures` × `step` px across, moved `shift` px.
    static func picture(_ layout: PyroWaveLayout, shift: Int) -> [PyroWaveReference.Plane] {
        let period = Double(pictures * step)
        return (0..<3).map { component in
            let size = layout.planeSize(of: component)
            let scale = Double(width) / Double(size.width)
            let phase = Double(component) * 0.7
            return PyroWaveReference.Plane(width: size.width, height: size.height) { x, y in
                let u = 2 * Double.pi * (Double(x) * scale - Double(shift)) / period
                let v = Double(y) * scale
                let smooth = 0.5 + 0.2 * sin(u + phase) * cos(v * 0.05)
                let detail = 0.08 * sin(4 * u + v * 0.31) + 0.05 * sin(16 * u) * sin(v * 1.7)
                return min(max(smooth + detail, 0.02), 0.98)
            }
        }
    }
}

/// A refresh's drawable without a layer: Metal's `present(_:)` calls ``present()`` once the drawing's command buffer is
/// scheduled; the presented handlers get the refresh's presentation time.
private final class BenchDrawable: NSObject, CAMetalDrawable, @unchecked Sendable {
    let texture: any MTLTexture
    let presentation: Double
    private let lock = NSLock()
    private var handlers: [MTLDrawablePresentedHandler] = []
    private var wasPresented = false
    nonisolated(unsafe) private static let sharedLayer = CAMetalLayer()

    init(texture: any MTLTexture, presentation: Double) {
        self.texture = texture
        self.presentation = presentation
    }

    var presented: Bool { lock.withLock { wasPresented } }
    var layer: CAMetalLayer { Self.sharedLayer }
    var presentedTime: CFTimeInterval { presented ? presentation : 0 }
    var drawableID: Int { 0 }

    func present() {
        let (handlers, scheduled) = lock.withLock {
            wasPresented = true
            return (self.handlers, self.scheduled)
        }
        // The command buffer completes once its drawables' presentations are scheduled
        for handler in scheduled { handler(self) }
        for handler in handlers { handler(self) }
    }

    func present(at presentationTime: CFTimeInterval) { present() }
    func present(afterMinimumDuration duration: CFTimeInterval) { present() }
    func addPresentedHandler(_ block: @escaping MTLDrawablePresentedHandler) { lock.withLock { handlers.append(block) } }

    /// What Metal's `present(_:)` asks of a drawable besides ``present()``: its command buffer waits for these blocks.
    private var scheduled: [@convention(block) (any MTLDrawable) -> Void] = []
    @objc func addPresentScheduledHandler(_ block: @escaping @convention(block) (any MTLDrawable) -> Void) {
        lock.withLock { scheduled.append(block) }
    }
}

/// The Metal pipeline as the ``VideoRenderer`` PyroWave hands its pictures to.
private final class DecodedRenderer: VideoRenderer, @unchecked Sendable {
    let pipeline: MetalPipeline

    init(pipeline: MetalPipeline) { self.pipeline = pipeline }

    var name: String { "bench" }
    func enqueue(_ sample: CMSampleBuffer, completeAt: Double?) -> Bool { false }
    func enqueue(decoded pixelBuffer: CVPixelBuffer, sourceTime: Double?, decodeSeconds: Double, completeAt: Double?) -> Bool {
        pipeline.enqueue(decoded: pixelBuffer, sourceTime: sourceTime, decodeSeconds: decodeSeconds, completeAt: completeAt)
    }
    func flush() { pipeline.flush() }
    func presentationCounters() async -> VideoPresentationCounters? { pipeline.counters() }
    @MainActor var hostLayer: CALayer { CALayer() }
    @MainActor func resize(to bounds: CGRect, scale: CGFloat) {}
}
