import AVFoundation
import CDelosCommon
import CoreMedia
import CoreVideo
@testable import DelosCore
import Foundation
import QuartzCore
import Synchronization
import Testing
import VideoToolbox
@testable import DelosMedia

/// The decode-to-present path at 120 Hz on this machine, in real time: a stream the Mac's hardware encoder makes (1080p and
/// 1440 × 1080 at 120 fps, noise at the stream's bitrate, so the pictures are as heavy as a game's) goes as the core's
/// decode units through ``VideoOutput`` on a "receive" thread paced at 120 fps, into the Metal renderer's pipeline, whose
/// refreshes a second thread calls at 120 Hz, drawing into an offscreen target of the iPad Pro 13" panel's size, directly
/// and through each upscaler. What the stages did is printed (the ``StreamPerf`` lines with the GPU time of each pass,
/// and a summary), nothing about the machine's speed is asserted.
///
/// A harness, not part of the normal run (each case streams for 3 s):
///
///     DELOS_STREAM_BENCH=1 swift test --filter StreamThroughputBenchmark
@Suite(.serialized, .enabled(if: ProcessInfo.processInfo.environment["DELOS_STREAM_BENCH"] != nil))
struct StreamThroughputBenchmark {
    struct Case: CustomStringConvertible, Sendable {
        var codec: CMVideoCodecType
        var width: Int
        var height: Int
        var megabitsPerSecond: Int
        var asyncDecode: Bool
        /// The upscaler that draws; nil: the picture is drawn directly.
        var upscaler: UpscalerMode?

        var codecName: String { codec == kCMVideoCodecType_HEVC ? "HEVC" : "H.264" }
        var description: String {
            "\(codecName) \(width)x\(height)@120 \(megabitsPerSecond) Mbps, \(asyncDecode ? "async" : "sync") decode, "
                + "upscaler \(upscaler.map(StreamPerf.name) ?? "off")"
        }
    }

    static let cases: [Case] = [
        Case(codec: kCMVideoCodecType_HEVC, width: 1920, height: 1080, megabitsPerSecond: 40, asyncDecode: false),
        Case(codec: kCMVideoCodecType_HEVC, width: 1920, height: 1080, megabitsPerSecond: 40, asyncDecode: true),
        Case(codec: kCMVideoCodecType_H264, width: 1920, height: 1080, megabitsPerSecond: 40, asyncDecode: false),
        Case(codec: kCMVideoCodecType_H264, width: 1920, height: 1080, megabitsPerSecond: 40, asyncDecode: true),
        Case(codec: kCMVideoCodecType_HEVC, width: 1440, height: 1080, megabitsPerSecond: 80, asyncDecode: false),
        Case(codec: kCMVideoCodecType_HEVC, width: 1440, height: 1080, megabitsPerSecond: 80, asyncDecode: true),
        Case(codec: kCMVideoCodecType_HEVC, width: 1440, height: 1080, megabitsPerSecond: 80, asyncDecode: false, upscaler: .pearl),
        Case(codec: kCMVideoCodecType_HEVC, width: 1440, height: 1080, megabitsPerSecond: 80, asyncDecode: false, upscaler: .sharpen),
    ]

    static let fps = 120
    static let frames = 360
    /// The iPad Pro 13" (M5) panel in pixels: the drawable the picture is scaled into.
    static let panel = (width: 2752, height: 2064)

    @Test(arguments: cases)
    func decodeToPresentAt120Hz(_ bench: Case) throws {
        let units = try BenchStream.encode(bench, count: Self.frames)

        // Parsing alone (copy out of the core's buffers into a sample), as the core's thread does it per frame
        var parser = VideoSamples(codec: bench.codec == kCMVideoCodecType_HEVC ? .hevc : .h264)
        var parse: [Double] = []
        for unit in units {
            let started = CACurrentMediaTime()
            _ = try unit.bytes.withUnsafeBytes { try parser.sample(for: $0, keyFrame: unit.key) }
            parse.append(CACurrentMediaTime() - started)
        }

        let lines = Mutex<[String]>([])
        let perf = StreamPerf { line in lines.withLock { $0.append(line) } }
        let options = VideoRenderOptions(
            upscaler: UpscalerSettings(enabled: bench.upscaler != nil, mode: bench.upscaler ?? .pearl),
            asyncDecode: bench.asyncDecode)
        let pipeline = try #require(MetalPipeline(pacing: .balanced, fps: Self.fps, options: options, perf: perf))
        defer { pipeline.invalidate() }
        pipeline.useOffscreenSize(width: Self.panel.width, height: Self.panel.height)
        pipeline.setLinkFrameRate(Double(Self.fps))
        let output = VideoOutput(
            renderer: BenchRenderer(pipeline: pipeline), supportedFormats: [.h264, .hevc], hdrMetadata: { nil }, perf: perf)
        #expect(output.setup(format: bench.codec == kCMVideoCodecType_HEVC ? .hevc : .h264, width: bench.width,
                             height: bench.height, frameRate: Self.fps))

        let interval = 1.0 / Double(Self.fps)
        let start = CACurrentMediaTime() + 0.1
        let received = Mutex(false)
        // Written by the receive thread only, read after both threads ended
        let core = Mutex((submit: [Double](), behind: 0.0, refused: 0))
        let receive = Thread {
            for (i, unit) in units.enumerated() {
                let scheduled = start + Double(i) * interval
                BenchClock.wait(until: scheduled)
                let began = CACurrentMediaTime()
                let result = output.submit(unit, number: i)
                let ended = CACurrentMediaTime()
                core.withLock { c in
                    c.behind = max(c.behind, began - scheduled)
                    if result != .ok { c.refused += 1 }
                    c.submit.append(ended - began)
                }
            }
            received.withLock { $0 = true }
        }
        let refreshes = Mutex(0)
        let display = Thread {
            var k = 0
            var finishedAt: Double?
            while true {
                // A refresh phase that is not the stream's: the two clocks are never aligned
                let scheduled = start + 0.0031 + Double(k) * interval
                BenchClock.wait(until: scheduled)
                pipeline.tick(RefreshTick(presentation: scheduled + 2 * interval, refresh: interval, drawable: nil))
                k += 1
                if received.withLock({ $0 }) {
                    finishedAt = finishedAt ?? scheduled
                    if scheduled - (finishedAt ?? scheduled) > 0.1 { break }
                }
            }
            refreshes.withLock { $0 = k }
        }
        receive.qualityOfService = .userInteractive
        display.qualityOfService = .userInteractive
        receive.start()
        display.start()
        while refreshes.withLock({ $0 }) == 0 { Thread.sleep(forTimeInterval: 0.05) }
        pipeline.waitForDecodes()
        output.cleanup()
        // The last partial second is logged on the line's own queue
        Thread.sleep(forTimeInterval: 0.2)

        let counters = pipeline.counters()
        let wall = Double(Self.frames) * interval
        func ms(_ values: [Double], _ fraction: Double) -> Double {
            let sorted = values.sorted()
            return sorted.isEmpty ? 0 : sorted[min(sorted.count - 1, Int(Double(sorted.count) * fraction))] * 1000
        }
        print("OFFSCREEN BENCH \(bench) — no physical presentation or display-link callbacks measured")
        for line in lines.withLock({ $0 }) { print("  \(line)") }
        let (submit, behind, refused) = core.withLock { ($0.submit, $0.behind, $0.refused) }
        print(String(
            format: "  SUMMARY submitted %d (refused %d) in %.2f s; core thread per frame p50 %.2f p99 %.2f max %.2f ms (parse alone p50 %.2f p99 %.2f ms), worst lateness %.2f ms; decoded %d (avg %.2f ms); offscreen completed %d, dropped %d, modeled refreshes %d, repeated %d, GPU late %d; completions per modeled second %.1f",
            units.count, refused, wall, ms(submit, 0.5), ms(submit, 0.99), ms(submit, 1), ms(parse, 0.5), ms(parse, 0.99),
            behind * 1000, counters.decodedFrames ?? 0,
            (counters.accumulatedDecodeSeconds ?? 0) * 1000 / Double(max(counters.decodedFrames ?? 1, 1)),
            counters.totalFrames - counters.droppedFrames, counters.droppedFrames, counters.refreshes ?? 0,
            counters.repeatedRefreshes ?? 0, counters.lateRefreshes ?? 0,
            Double(counters.totalFrames - counters.droppedFrames) / wall))
        #expect(refused == 0)
        #expect(counters.decodedFrames == units.count)
    }

    /// DELOS Tide 2× on a 30 fps game in a 60 fps stream, as a PlayStation sends it, at 120 Hz on the iPad panel with
    /// Lowest latency pacing, on the wall clock: the stream `DELOS_TIDE_CLIP` (an HEVC 1080p60 MP4 whose every other frame
    /// repeats the one before, e.g. `ffmpeg -vf fps=30,scale=1920:1080,fps=60 -c:v hevc_videotoolbox -bf 0`) arrives with
    /// `DELOS_TIDE_JITTER_MS` (default 3) of uniform jitter; the refreshes call the pipeline at 120 Hz, late after a long
    /// drawing (the offscreen drawing waits for its GPU work), or skip the ones it overran with `DELOS_TIDE_SKIP`. A drawing
    /// whose GPU work ended after its refresh is a missed refresh: it is shown a refresh (or more) later. Prints the
    /// drawings' GPU times, the missed share and the shown intervals (the threads' timing on a busy Mac moves them too).
    @Test(.enabled(if: ProcessInfo.processInfo.environment["DELOS_TIDE_CLIP"] != nil), arguments: [
        (tide: true, pearl: true), (tide: true, pearl: false), (tide: false, pearl: true),
    ])
    func tideThirtyInSixty(_ variant: (tide: Bool, pearl: Bool)) async throws {
        let environment = ProcessInfo.processInfo.environment
        // `DELOS_TIDE_ONLY=both`: only Tide with Pearl
        if environment["DELOS_TIDE_ONLY"] == "both", !(variant.tide && variant.pearl) { return }
        // `DELOS_TIDE_LOOPS`: the clip played that many times in a row (default 1), for the GPU's clock over a minute or more
        let loops = max(1, Int(environment["DELOS_TIDE_LOOPS"] ?? "") ?? 1)
        let units = Array(repeating: try await Self.clipUnits(URL(fileURLWithPath: try #require(environment["DELOS_TIDE_CLIP"]))),
                          count: loops).flatMap { $0 }
        let jitter = (Double(environment["DELOS_TIDE_JITTER_MS"] ?? "") ?? 3) / 1000
        let skips = environment["DELOS_TIDE_SKIP"] != nil
        let streamFPS = 60, refreshHz = 120
        let lines = Mutex<[String]>([])
        let perf = StreamPerf { line in lines.withLock { $0.append(line) } }
        let options = VideoRenderOptions(
            upscaler: UpscalerSettings(enabled: variant.pearl, mode: .pearl),
            frameGeneration: FrameGenerationSettings(enabled: variant.tide, multiplier: 2))
        let pipeline = try #require(MetalPipeline(pacing: .lowestLatency, fps: streamFPS, options: options, perf: perf))
        defer { pipeline.invalidate() }
        pipeline.useOffscreenSize(width: Self.panel.width, height: Self.panel.height)
        pipeline.setLinkFrameRate(Double(refreshHz))
        let output = VideoOutput(
            renderer: BenchRenderer(pipeline: pipeline), supportedFormats: [.h264, .hevc], hdrMetadata: { nil }, perf: perf)
        #expect(output.setup(format: .hevc, width: 1920, height: 1080, frameRate: streamFPS))
        let shown = Mutex<[MetalPipeline.PresentedFrame]>([])
        pipeline.observePresented { frame in shown.withLock { $0.append(frame) } }

        let frameInterval = 1.0 / Double(streamFPS), refresh = 1.0 / Double(refreshHz)
        let start = CACurrentMediaTime() + 0.1
        var generator = SystemRandomNumberGenerator()
        let arrivals = units.indices.map { start + Double($0) * frameInterval + Double.random(in: -jitter...jitter, using: &generator) }
        let received = Mutex(false)
        let receive = Thread {
            for (i, unit) in units.enumerated() {
                BenchClock.wait(until: arrivals[i])
                _ = output.submit(unit, number: i, fps: streamFPS)
            }
            received.withLock { $0 = true }
        }
        // Per drawing refresh: its presentation and the time its GPU work ended (the offscreen drawing waits for it)
        let drawings = Mutex<[(presentation: Double, ended: Double)]>([])
        let refreshes = Mutex((called: 0, skipped: 0))
        let display = Thread {
            var k = 0
            var finishedAt: Double?
            while true {
                let scheduled = start + 0.0031 + Double(k) * refresh
                BenchClock.wait(until: scheduled)
                let presentation = scheduled + 2 * refresh
                let before = shown.withLock { $0.count }
                pipeline.tick(RefreshTick(presentation: presentation, refresh: refresh, drawable: nil))
                let ended = CACurrentMediaTime()
                if shown.withLock({ $0.count }) > before { drawings.withLock { $0.append((presentation, ended)) } }
                // The offscreen drawing waits for its GPU work, which a display link's callback does not: every refresh
                // is called, late after a long drawing (`DELOS_TIDE_SKIP` set: the refreshes it overran are skipped)
                let next = skips ? max(k + 1, Int(((ended - start - 0.0031) / refresh).rounded(.up))) : k + 1
                refreshes.withLock { $0.called += 1; $0.skipped += next - k - 1 }
                k = next
                if received.withLock({ $0 }) {
                    finishedAt = finishedAt ?? scheduled
                    if scheduled - (finishedAt ?? scheduled) > 0.1 { break }
                }
            }
        }
        receive.qualityOfService = .userInteractive
        display.qualityOfService = .userInteractive
        receive.start()
        display.start()
        while !received.withLock({ $0 }) { try await Task.sleep(for: .milliseconds(50)) }
        try await Task.sleep(for: .milliseconds(300))
        pipeline.waitForDecodes()
        output.cleanup()
        try await Task.sleep(for: .milliseconds(200))

        // A drawing that ended after its refresh is shown at the first refresh after it ended
        let done = drawings.withLock { $0 }
        let shownAt = done.map { d in d.ended <= d.presentation ? d.presentation
            : d.presentation + ((d.ended - d.presentation) / refresh).rounded(.up) * refresh }
        let missed = zip(done, shownAt).filter { $0.0.presentation < $0.1 }
        let delays = missed.map { ($0.1 - $0.0.presentation) * 1000 }
        var intervals: [Double] = []
        for i in 1..<max(shownAt.count, 1) where shownAt[i] > shownAt[i - 1] { intervals.append((shownAt[i] - shownAt[i - 1]) * 1000) }
        let even = 1000 * refresh * Double(refreshHz / 60)
        let uneven = intervals.filter { abs($0 - even) > 1 }.count
        var histogram: [Int: Int] = [:]
        for interval in intervals { histogram[Int((interval / (1000 * refresh)).rounded()), default: 0] += 1 }
        let (called, skipped) = refreshes.withLock { ($0.called, $0.skipped) }
        print("TIDE BENCH tide \(variant.tide) pearl \(variant.pearl) jitter \(jitter * 1000) ms (\(MTLCreateSystemDefaultDevice()?.name ?? "-"))")
        for line in lines.withLock({ $0 }) { print("  \(line)") }
        print("  INTERVALS in refreshes: " + histogram.keys.sorted().map { "\($0): \(histogram[$0]!)" }.joined(separator: ", "))
        print(String(
            format: "  SUMMARY drawings %d, missed %d (%.1f %%, mean delay %.1f ms), refreshes called %d skipped %d; shown intervals %d, uneven (not %.1f ms) %d (%.1f %%); misses add %.1f ms per shown frame on average",
            done.count, missed.count, 100 * Double(missed.count) / Double(max(done.count, 1)),
            delays.isEmpty ? 0 : delays.reduce(0, +) / Double(delays.count), called, skipped, intervals.count, even, uneven,
            100 * Double(uneven) / Double(max(intervals.count, 1)),
            delays.reduce(0, +) / Double(max(done.count, 1))))
    }

    /// The GPU time of each drawing of a 30 fps game picture on the iPad panel, one at a time (no other drawing in flight):
    /// the picture's refresh with DELOS Tide (DELOS Pearl, the picture into Tide's ring, its luma, the pair's motion and the
    /// anchor), the same without Pearl, Tide's step to the picture itself, and Pearl without Tide. The clip's distinct
    /// pictures (every other frame of `DELOS_TIDE_CLIP`), the stream's quantiser read from its units, so Pearl's steps run;
    /// Pearl's supersampling level from `DELOS_TIDE_SS` (default 1).
    @Test(.enabled(if: ProcessInfo.processInfo.environment["DELOS_TIDE_CLIP"] != nil))
    func tideDrawingsGPUTime() async throws {
        let url = URL(fileURLWithPath: try #require(ProcessInfo.processInfo.environment["DELOS_TIDE_CLIP"]))
        let qp = StreamQp(codec: .hevc, width: 1920, height: 1080)
        for unit in try await Self.clipUnits(url) { unit.bytes.withUnsafeBytes { qp.add($0) } }
        let asset = AVURLAsset(url: url)
        let track = try #require(try await asset.loadTracks(withMediaType: .video).first)
        let reader = try AVAssetReader(asset: asset)
        let decoded = AVAssetReaderTrackOutput(track: track, outputSettings: [
            kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange,
            kCVPixelBufferIOSurfacePropertiesKey as String: [String: Any](),
        ])
        reader.add(decoded)
        #expect(reader.startReading())
        var pictures: [CVPixelBuffer] = []
        var index = 0
        while let sample = decoded.copyNextSampleBuffer(), pictures.count < 240 {
            defer { index += 1 }
            guard index % 2 == 0, let buffer = CMSampleBufferGetImageBuffer(sample) else { continue }
            pictures.append(buffer)
        }
        let drawer = try #require(MetalFrameDrawer(timed: true))
        let description = MTLTextureDescriptor.texture2DDescriptor(
            pixelFormat: .bgra8Unorm, width: Self.panel.width, height: Self.panel.height, mipmapped: false)
        description.usage = [.renderTarget, .shaderRead]
        description.storageMode = .private
        let target = try #require(drawer.device.makeTexture(descriptor: description))
        // `DELOS_TIDE_SS`: Pearl's supersampling level (default 1)
        let level = Int(ProcessInfo.processInfo.environment["DELOS_TIDE_SS"] ?? "") ?? 1
        let pearl = UpscalerSettings(enabled: true, mode: .pearl, supersamplingLevel: level)
        var times: [String: [Double]] = [:], pearlTimes: [String: [Double]] = [:]
        func draw(_ name: String, _ picture: CVPixelBuffer, number: Int, upscale: Bool, generation: TideDrawing?) throws {
            let command = try #require(drawer.queue.makeCommandBuffer())
            let request = upscale ? UpscaleRequest(settings: pearl, sequence: number, qn: PearlQuality.usual, qp: qp) : nil
            #expect(drawer.draw(
                picture, conversion: try #require(ColorConversion(pixelBuffer: picture)), into: target, commandBuffer: command,
                upscale: request, generation: generation))
            let passes = drawer.lastPasses
            command.commit()
            command.waitUntilCompleted()
            guard number >= 8 else { return }
            times[name, default: []].append((command.gpuEndTime - command.gpuStartTime) * 1000)
            if let pearlSeconds = passes.flatMap({ drawer.passTimer?.times(of: $0) })?[.pearl] {
                pearlTimes[name, default: []].append(pearlSeconds * 1000)
            }
        }
        // The CPU time of a drawing that makes Tide and Pearl from nothing (every kernel compiled), and of Tide switched off
        // and on again in the same stream (its kernels come from the drawer's cache)
        func cpu(_ body: () throws -> Void) rethrows -> Double {
            let start = CACurrentMediaTime()
            try body()
            return (CACurrentMediaTime() - start) * 1000
        }
        let cold = try cpu {
            try draw("first", pictures[0], number: 0, upscale: true, generation: .picture(TidePicture(number: 1, startedOver: true)))
        }
        try draw("off", pictures[1], number: 1, upscale: true, generation: nil)
        let again = try cpu {
            try draw("again", pictures[2], number: 2, upscale: true, generation: .picture(TidePicture(number: 1, startedOver: true)))
        }
        for upscale in [true, false] {
            drawer.resetFrameGeneration()
            for (n, picture) in pictures.enumerated() {
                let name = upscale ? "Tide + Pearl" : "Tide alone"
                try draw("\(name): the picture's refresh (anchor)", picture, number: n, upscale: upscale,
                         generation: .picture(TidePicture(number: n + 1, anchor: n > 0 ? 0.5 : nil, startedOver: n == 0)))
                try draw("\(name): step to the picture itself", picture, number: n, upscale: false, generation: .newest)
            }
        }
        for (n, picture) in pictures.enumerated() {
            try draw("Pearl alone (Tide off)", picture, number: n, upscale: true, generation: nil)
        }
        func line(_ values: [Double]) -> String {
            let sorted = values.sorted()
            return String(format: "median %.2f p95 %.2f max %.2f ms", sorted[sorted.count / 2],
                          sorted[min(sorted.count - 1, Int(Double(sorted.count) * 0.95))], sorted[sorted.count - 1])
        }
        print("TIDE COST \(drawer.device.name), 1920x1080 -> \(Self.panel.width)x\(Self.panel.height), \(pictures.count) pictures")
        print(String(format: "  CPU of the first drawing (Tide and Pearl compiled) %.1f ms; Tide switched off and on again %.1f ms", cold, again))
        for name in times.keys.sorted() {
            print("  \(name): GPU \(line(times[name]!))" + (pearlTimes[name].map { "; Pearl's pass \(line($0))" } ?? ""))
        }
    }

    /// The compressed frames of an MP4's video track as the host's decode units.
    static func clipUnits(_ url: URL) async throws -> [BenchUnit] {
        let asset = AVURLAsset(url: url)
        let track = try #require(try await asset.loadTracks(withMediaType: .video).first)
        let reader = try AVAssetReader(asset: asset)
        let trackOutput = AVAssetReaderTrackOutput(track: track, outputSettings: nil)
        reader.add(trackOutput)
        #expect(reader.startReading())
        var units: [BenchUnit] = []
        while let sample = trackOutput.copyNextSampleBuffer() {
            guard CMSampleBufferGetNumSamples(sample) > 0 else { continue }
            units.append(try BenchStream.annexB(sample, hevc: true))
        }
        return units
    }
}

/// The Metal pipeline as a ``VideoRenderer`` without a layer.
private final class BenchRenderer: VideoRenderer {
    let pipeline: MetalPipeline

    init(pipeline: MetalPipeline) { self.pipeline = pipeline }

    var name: String { "bench" }
    func enqueue(_ sample: CMSampleBuffer, completeAt: Double?) -> Bool { pipeline.enqueue(sample, completeAt: completeAt) }
    func flush() { pipeline.flush() }
    func presentationCounters() async -> VideoPresentationCounters? { pipeline.counters() }
    @MainActor var hostLayer: CALayer { CALayer() }
    @MainActor func resize(to bounds: CGRect, scale: CGFloat) {}
}

/// A host frame as the core hands it over: Annex B, the parameter sets before a key frame's slices.
struct BenchUnit: Sendable {
    var bytes: [UInt8]
    var key: Bool
}

extension VideoOutput {
    /// Submits a frame as the core's decode unit `number` (one buffer, the host's presentation time at 120 fps).
    fileprivate func submit(_ frame: BenchUnit, number: Int, fps: Int = StreamThroughputBenchmark.fps) -> DecodeResult {
        frame.bytes.withUnsafeBufferPointer { buffer in
            // The core's buffers are not written through: the frame is only read
            let data = UnsafeMutableRawPointer(mutating: buffer.baseAddress!).assumingMemoryBound(to: CChar.self)
            var entry = LENTRY(next: nil, data: data, length: Int32(buffer.count), bufferType: BUFFER_TYPE_PICDATA)
            return withUnsafeMutablePointer(to: &entry) { pointer in
                var unit = DECODE_UNIT()
                unit.frameNumber = Int32(number + 1)
                unit.frameType = frame.key ? FRAME_TYPE_IDR : FRAME_TYPE_PFRAME
                unit.fullLength = Int32(buffer.count)
                unit.presentationTimeUs = UInt64(number) * 1_000_000 / UInt64(fps)
                unit.bufferList = pointer
                return withUnsafePointer(to: &unit) { submit(DecodeUnit($0)) }
            }
        }
    }
}

enum BenchClock {
    private static let timebase: mach_timebase_info_data_t = {
        var info = mach_timebase_info_data_t()
        mach_timebase_info(&info)
        return info
    }()

    /// Sleeps until `seconds` on the `CACurrentMediaTime` clock.
    static func wait(until seconds: Double) {
        let delta = seconds - CACurrentMediaTime()
        guard delta > 0 else { return }
        let ticks = UInt64(delta * 1_000_000_000) * UInt64(timebase.denom) / UInt64(timebase.numer)
        mach_wait_until(mach_absolute_time() + ticks)
    }
}

enum BenchStream {
    /// `count` frames of noise (8 different pictures in turn), one key frame first, no B-frames, at the case's bitrate.
    static func encode(_ bench: StreamThroughputBenchmark.Case, count: Int) throws -> [BenchUnit] {
        let frames = SyntheticStream.Collected()
        var session: VTCompressionSession?
        let status = VTCompressionSessionCreate(
            allocator: nil, width: Int32(bench.width), height: Int32(bench.height), codecType: bench.codec,
            encoderSpecification: nil, imageBufferAttributes: nil, compressedDataAllocator: nil, outputCallback: nil,
            refcon: nil, compressionSessionOut: &session)
        guard status == noErr, let session else { throw SyntheticStream.EncodeFailure.session(status) }
        defer { VTCompressionSessionInvalidate(session) }
        VTSessionSetProperty(session, key: kVTCompressionPropertyKey_RealTime, value: kCFBooleanFalse)
        VTSessionSetProperty(session, key: kVTCompressionPropertyKey_AllowFrameReordering, value: kCFBooleanFalse)
        VTSessionSetProperty(session, key: kVTCompressionPropertyKey_MaxKeyFrameInterval, value: 100_000 as CFNumber)
        VTSessionSetProperty(session, key: kVTCompressionPropertyKey_ExpectedFrameRate, value: 120 as CFNumber)
        let bitrate = bench.megabitsPerSecond * 1_000_000
        VTSessionSetProperty(session, key: kVTCompressionPropertyKey_AverageBitRate, value: bitrate as CFNumber)
        // Noise compresses badly: a hard limit keeps each second at the stream's bitrate, as a host's encoder does
        VTSessionSetProperty(
            session, key: kVTCompressionPropertyKey_DataRateLimits, value: [bitrate / 8 / 10, 0.1] as CFArray)
        VTCompressionSessionPrepareToEncodeFrames(session)
        let pictures = try (0..<8).map { _ in try noise(width: bench.width, height: bench.height) }
        for i in 0..<count {
            let encoded = VTCompressionSessionEncodeFrame(
                session, imageBuffer: pictures[i % pictures.count], presentationTimeStamp: CMTime(value: CMTimeValue(i), timescale: 120),
                duration: .invalid, frameProperties: nil, infoFlagsOut: nil
            ) { status, _, sample in
                if status == noErr, let sample { frames.add(sample) }
            }
            guard encoded == noErr else { throw SyntheticStream.EncodeFailure.frame(encoded) }
        }
        VTCompressionSessionCompleteFrames(session, untilPresentationTimeStamp: .invalid)
        return try frames.take().map { try annexB($0, hevc: bench.codec == kCMVideoCodecType_HEVC) }
    }

    /// A picture of random luma and chroma.
    static func noise(width: Int, height: Int) throws -> CVPixelBuffer {
        var buffer: CVPixelBuffer?
        let attributes: [CFString: Any] = [kCVPixelBufferIOSurfacePropertiesKey: [String: Any]()]
        guard CVPixelBufferCreate(
            nil, width, height, kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange, attributes as CFDictionary, &buffer
        ) == kCVReturnSuccess, let buffer else { throw SyntheticStream.EncodeFailure.frame(-1) }
        CVPixelBufferLockBaseAddress(buffer, [])
        defer { CVPixelBufferUnlockBaseAddress(buffer, []) }
        for plane in 0..<CVPixelBufferGetPlaneCount(buffer) {
            let base = CVPixelBufferGetBaseAddressOfPlane(buffer, plane)!
            arc4random_buf(base, CVPixelBufferGetBytesPerRowOfPlane(buffer, plane) * CVPixelBufferGetHeightOfPlane(buffer, plane))
        }
        return buffer
    }

    /// The encoder's length-prefixed sample as the host sends it: start codes, and a key frame's parameter sets first.
    static func annexB(_ sample: CMSampleBuffer, hevc: Bool) throws -> BenchUnit {
        let key = MetalPipeline.isKeyFrame(sample)
        var bytes: [UInt8] = []
        if key, let format = CMSampleBufferGetFormatDescription(sample) {
            var count = 0
            var index = 0
            repeat {
                var pointer: UnsafePointer<UInt8>?
                var size = 0
                let status = hevc
                    ? CMVideoFormatDescriptionGetHEVCParameterSetAtIndex(
                        format, parameterSetIndex: index, parameterSetPointerOut: &pointer, parameterSetSizeOut: &size,
                        parameterSetCountOut: &count, nalUnitHeaderLengthOut: nil)
                    : CMVideoFormatDescriptionGetH264ParameterSetAtIndex(
                        format, parameterSetIndex: index, parameterSetPointerOut: &pointer, parameterSetSizeOut: &size,
                        parameterSetCountOut: &count, nalUnitHeaderLengthOut: nil)
                guard status == noErr, let pointer else { break }
                bytes += [0, 0, 0, 1] + UnsafeBufferPointer(start: pointer, count: size)
                index += 1
            } while index < count
        }
        let block = try #require(CMSampleBufferGetDataBuffer(sample))
        var data = [UInt8](repeating: 0, count: CMBlockBufferGetDataLength(block))
        CMBlockBufferCopyDataBytes(block, atOffset: 0, dataLength: data.count, destination: &data)
        var offset = 0
        while offset + 4 <= data.count {
            let length = Int(data[offset]) << 24 | Int(data[offset + 1]) << 16 | Int(data[offset + 2]) << 8 | Int(data[offset + 3])
            bytes += [0, 0, 0, 1] + data[(offset + 4)..<(offset + 4 + length)]
            offset += 4 + length
        }
        return BenchUnit(bytes: bytes, key: key)
    }
}
