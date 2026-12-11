import CoreGraphics
import Foundation
import ImageIO
import Metal
import Testing
@testable import DelosMedia

/// DELOS Pearl's GPU time on this machine and its output against DELOS for Android's on a device. The GPU time is the
/// median of the command buffers' GPU durations over 30 runs after 5 warm-up runs, for the common stream and output sizes
/// at both ends of the Sharpness setting; nothing about the machine's speed is asserted.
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
                stream, format: .rgba8Unorm, width: theirs.width, height: theirs.height, sharpness: Float(percent) / 100)
            print(String(format: "PearlBenchmark %@ (%dx%d -> %dx%d, Sharpness %d): PSNR against the device %.2f dB",
                         name, stream.width, stream.height, theirs.width, theirs.height, percent, PearlTests.psnr(ours, theirs)))
        }
    }

    @Test func pearlsGPUTime() throws {
        let drawer = try UpscalerGPU.drawer()
        for (stream, output) in [((960, 540), (1920, 1080)), ((1280, 720), (1920, 1080)), ((1920, 1080), (2560, 1440)), ((1920, 1080), (2752, 1548))] {
            for sharpness: Float in [0, 1] {
                let times = try Self.gpuTimes(stream: stream, output: output, sharpness: sharpness, drawer: drawer)
                print(String(format: "PearlBenchmark GPU %dx%d -> %dx%d, Sharpness %d: median %.3f ms, p95 %.3f ms (%@)",
                             stream.0, stream.1, output.0, output.1, Int(sharpness * 100), times.median * 1000,
                             times.p95 * 1000, drawer.device.name))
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

    /// The GPU time of Pearl from a `stream`-sized `rgba8Unorm` picture into an `output`-sized one, as the app draws it.
    static func gpuTimes(
        stream: (Int, Int), output: (Int, Int), sharpness: Float, drawer: MetalFrameDrawer
    ) throws -> (median: Double, p95: Double) {
        let source = try ReferenceImage.pattern(width: stream.0, height: stream.1).texture(drawer.device)
        let target = try #require(drawer.cache.texture(.rgba8Unorm, width: output.0, height: output.1, usage: [.shaderRead, .shaderWrite]))
        let pearl = MetalPearl(cache: drawer.cache)
        var times: [Double] = []
        for run in 0..<35 {
            let command = try #require(drawer.queue.makeCommandBuffer())
            let encoder = try #require(drawer.cache.computeEncoder(.pearl, commandBuffer: command))
            #expect(pearl.encode(source: source, into: target, sharpness: sharpness, encoder: encoder))
            encoder.endEncoding()
            command.commit()
            command.waitUntilCompleted()
            if run >= 5 { times.append(command.gpuEndTime - command.gpuStartTime) }
        }
        times.sort()
        return (times[times.count / 2], times[Int(Double(times.count - 1) * 0.95)])
    }
}
