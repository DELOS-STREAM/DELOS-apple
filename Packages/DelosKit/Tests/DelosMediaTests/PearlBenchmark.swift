import CoreGraphics
import Foundation
import ImageIO
import Metal
import Testing
@testable import DelosMedia

/// DELOS Pearl's GPU time on this machine and its output against DELOS for Android's on a device. The GPU time
/// (``gpuTimes(stream:output:drawer:steps:)``) is that of Pearl's compute pass and of each of its kernels alone, for the
/// common stream and output sizes, without the steps around the net and with every step the app runs (as in a stream at
/// QP 28 with DELOS Tide: the same picture again, the CDEF, the still blend and the carry without motion; Android's
/// `PearlGpuInstrumentation`); nothing about the machine's speed is asserted.
///
/// With `DELOS_PEARL_DEVICE` set to a folder of Android's `PearlDumpInstrumentation` output (`<name>_s<sharpness>.png`, the
/// device's Pearl of `<name>.png` at that Sharpness, 8-bit SDR), every such picture is made again here from `<name>.png`
/// in the `DELOS_PEARL_BENCH` folder at the same size and Sharpness, and the PSNR of the RGB channels against the
/// device's is printed.
///
/// A harness, not part of the normal run:
///
///     DELOS_PEARL_BENCH=/path/to/stream/pictures [DELOS_PEARL_DEVICE=/path/to/device/output] \
///         swift test --filter PearlBenchmark
@Suite(.serialized, .enabled(if: ProcessInfo.processInfo.environment["DELOS_PEARL_BENCH"] != nil))
struct PearlBenchmark {
    @Test func pearlAgainstTheDevicesOutput() throws {
        let environment = ProcessInfo.processInfo.environment
        guard let device = environment["DELOS_PEARL_DEVICE"], let bench = environment["DELOS_PEARL_BENCH"] else { return }
        // The app's SDR path: the stream picture, the intermediates and the output are rgba8Unorm
        let outputs = try FileManager.default.contentsOfDirectory(atPath: device).sorted()
        for file in outputs {
            guard let match = file.wholeMatch(of: /(.+)_s(\d+)\.png/), let percent = Int(match.2) else { continue }
            let name = String(match.1)
            let theirs = try Self.load(URL(fileURLWithPath: device).appendingPathComponent(file))
            let stream = try Self.load(URL(fileURLWithPath: bench).appendingPathComponent("\(name).png"))
            let ours = try PearlTests.upscale(
                stream, format: .rgba8Unorm, width: theirs.width, height: theirs.height, sharpness: Float(percent) / 100,
                hdr: false, qn: PearlQuality.usual)
            print(String(format: "PearlBenchmark %@ (%dx%d -> %dx%d, Sharpness %d): PSNR against the device %.2f dB",
                         name, stream.width, stream.height, theirs.width, theirs.height, percent, PearlTests.psnr(ours, theirs)))
        }
    }

    @Test func pearlsGPUTime() throws {
        let drawer = try UpscalerGPU.drawer()
        for (stream, output) in [((1280, 720), (1920, 1080)), ((1920, 1080), (2752, 1548)), ((1920, 1080), (3840, 2160))] {
            for steps in [false, true] {
                let times = try Self.gpuTimes(stream: stream, output: output, drawer: drawer, steps: steps)
                let passes = times.passes.map { String(format: "%@ %.3f", $0.name, $0.median * 1000) }.joined(separator: ", ")
                print(String(format: "PearlBenchmark GPU %dx%d -> %dx%d (%@)%@: median %.3f ms, p95 %.3f ms; passes alone %.3f ms (%@)",
                             stream.0, stream.1, output.0, output.1, drawer.device.name, steps ? " with the steps" : "",
                             times.median * 1000, times.p95 * 1000, times.passes.reduce(0) { $0 + $1.median } * 1000, passes))
            }
        }
    }

    /// A PNG's 8-bit RGB values as stored, without colour management.
    static func load(_ url: URL) throws -> ReferenceImage {
        let source = try #require(CGImageSourceCreateWithURL(url as CFURL, nil))
        let image = try #require(CGImageSourceCreateImageAtIndex(source, 0, nil))
        let data = try #require(image.dataProvider?.data) as Data
        let channels = image.bitsPerPixel / 8, row = image.bytesPerRow
        #expect(image.bitsPerComponent == 8 && (channels == 3 || channels == 4))
        let alphaFirst = [CGImageAlphaInfo.first, .premultipliedFirst, .noneSkipFirst].contains(image.alphaInfo)
        let offset = channels == 4 && alphaFirst ? 1 : 0
        return ReferenceImage(width: image.width, height: image.height) { x, y in
            let i = y * row + x * channels + offset
            return SIMD4(Float(data[i]) / 255, Float(data[i + 1]) / 255, Float(data[i + 2]) / 255, 1)
        }
    }

    /// The GPU time of Pearl from a `stream`-sized `rgba8Unorm` picture into an `output`-sized one: of its compute pass as
    /// the app encodes it (one encoder, the GPU's timestamps at its start and end, as ``GPUPassTimer`` takes them), and of
    /// each of its kernels alone in its own encoder. The runs go one at a time after a burst that brings the GPU to its
    /// working clock; the best of five rounds keeps out other work on the GPU (simulators, the app).
    static func gpuTimes(
        stream: (Int, Int), output: (Int, Int), drawer: MetalFrameDrawer, steps: Bool = false
    ) throws -> (median: Double, p95: Double, passes: [(name: String, median: Double)]) {
        let device = drawer.device
        let source = try ReferenceImage.pattern(width: stream.0, height: stream.1).texture(device)
        let target = try #require(drawer.cache.texture(.rgba8Unorm, width: output.0, height: output.1, usage: [.shaderRead, .shaderWrite]))
        let pearl = MetalPearl(cache: drawer.cache)
        // With the steps: a stream at QP 28 (Qstep 16) with DELOS Tide; the second picture has the first as its history
        let frame = steps ? MetalPearl.Frame(meanQstep: 16, tide: true, samePicture: true) : MetalPearl.Frame()
        if steps {
            let command = try #require(drawer.queue.makeCommandBuffer())
            let encoder = try #require(drawer.cache.computeEncoder(.pearl, commandBuffer: command))
            #expect(pearl.encode(source: source, into: target, sharpness: 0, hdr: false, qn: PearlQuality.usual, frame: frame,
                                 encoder: encoder))
            encoder.endEncoding()
            command.commit()
            command.waitUntilCompleted()
        }
        let passes = try #require(pearl.passes(
            source: source, into: target, sharpness: 0, hdr: false, qn: PearlQuality.usual, frame: frame))
        let set = try #require(device.counterSets?.first { $0.name == MTLCommonCounterSet.timestamp.rawValue })
        let description = MTLCounterSampleBufferDescriptor()
        description.counterSet = set
        description.storageMode = .shared
        description.sampleCount = 2 * (passes.count + 1)
        let samples = try device.makeCounterSampleBuffer(descriptor: description)
        /// Runs `groups` (lists of passes, each list one encoder) in one command buffer: their GPU times in seconds.
        func run(_ groups: [[MetalPearl.Pass]]) throws -> [Double] {
            let command = try #require(drawer.queue.makeCommandBuffer())
            for (i, group) in groups.enumerated() {
                let descriptor = MTLComputePassDescriptor()
                descriptor.sampleBufferAttachments[0].sampleBuffer = samples
                descriptor.sampleBufferAttachments[0].startOfEncoderSampleIndex = 2 * i
                descriptor.sampleBufferAttachments[0].endOfEncoderSampleIndex = 2 * i + 1
                let encoder = try #require(command.makeComputeCommandEncoder(descriptor: descriptor))
                #expect(group.allSatisfy { $0.encode(encoder) })
                encoder.endEncoding()
            }
            command.commit()
            command.waitUntilCompleted()
            let data = try #require(try samples.resolveCounterRange(0..<(2 * groups.count)))
            let stamps = data.withUnsafeBytes { Array($0.bindMemory(to: MTLCounterResultTimestamp.self)) }
            // Apple GPUs count their timestamps in nanoseconds
            return groups.indices.map { Double(stamps[2 * $0 + 1].timestamp - stamps[2 * $0].timestamp) / 1e9 }
        }
        func median(_ values: [Double]) -> Double { values.sorted()[values.count / 2] }
        var whole = Double.infinity, p95 = Double.infinity
        var alone = [Double](repeating: .infinity, count: passes.count)
        for _ in 0..<5 {
            var burst: [any MTLCommandBuffer] = []
            for _ in 0..<30 {
                let command = try #require(drawer.queue.makeCommandBuffer())
                let encoder = try #require(drawer.cache.computeEncoder(.pearl, commandBuffer: command))
                #expect(passes.allSatisfy { $0.encode(encoder) })
                encoder.endEncoding()
                command.commit()
                burst.append(command)
            }
            burst.last?.waitUntilCompleted()
            let times = try (0..<30).map { _ in try run([passes])[0] }.sorted()
            whole = min(whole, median(times))
            p95 = min(p95, times[Int(Double(times.count - 1) * 0.95)])
            let each = try (0..<30).map { _ in try run(passes.map { [$0] }) }
            for i in passes.indices { alone[i] = min(alone[i], median(each.map { $0[i] })) }
        }
        return (whole, p95, passes.indices.map { (passes[$0].name, alone[$0]) })
    }
}
