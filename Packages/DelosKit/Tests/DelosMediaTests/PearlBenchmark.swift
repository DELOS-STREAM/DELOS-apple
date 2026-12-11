import CoreGraphics
import Foundation
import ImageIO
import Metal
import Testing
@testable import DelosMedia

/// DELOS Pearl's GPU time on this machine and its quality on a real frame: the picture (a PNG, ideally a 1080p game
/// frame) is reduced to half its size by 2 × 2 averaging, enlarged again by Pearl, by bicubic (Keys, a = -0.5) and by
/// bilinear interpolation, and each is compared with the original (PSNR of the BT.709 luma of the 8-bit result). The GPU
/// time is the median of the command buffers' GPU durations over 30 runs after 5 warm-up runs, for the common stream and
/// output sizes. What it measures is printed, nothing about the machine's speed is asserted.
///
/// With `DELOS_PEARL_EVAL` set to a folder of DELOS for Android's offline comparison (`pearl/<name>.png`: a 540p
/// stream-degraded picture, `pearl/<name>.pearl.png`: the Odin's Pearl output of it, made before Pearl had its own
/// sharpening; `data/eval/<name>.jpg`: the 1080p original), Pearl's output here is also compared with the original and
/// with the Odin's.
///
/// A harness, not part of the normal run:
///
///     DELOS_PEARL_BENCH=/path/to/frame.png [DELOS_PEARL_EVAL=/path/to/sr-bench] swift test --filter PearlBenchmark
@Suite(.serialized, .enabled(if: ProcessInfo.processInfo.environment["DELOS_PEARL_BENCH"] != nil))
struct PearlBenchmark {
    @Test func pearlAgainstTheOdinsOutput() throws {
        guard let folder = ProcessInfo.processInfo.environment["DELOS_PEARL_EVAL"] else { return }
        let root = URL(fileURLWithPath: folder)
        let drawer = try UpscalerGPU.drawer()
        for name in ["alanwake2_0", "cuphead_1", "returnal_2"] {
            let low = try Self.load(root.appendingPathComponent("pearl/\(name).png"))
            let original = Self.luma(try Self.load(root.appendingPathComponent("data/eval/\(name).jpg")))
            let odin = Self.luma(try Self.load(root.appendingPathComponent("pearl/\(name).pearl.png")))
            let plain = Self.luma(try Self.upscale(low, width: 1920, height: 1080, sharpness: 0, drawer: drawer).quantized)
            let sharpened = Self.luma(try Self.upscale(low, width: 1920, height: 1080, drawer: drawer).quantized)
            let bilinear = Self.luma(ReferenceImage(width: 1920, height: 1080) { x, y in
                low.sample((Float(x) + 0.5) / 1920, (Float(y) + 0.5) / 1080)
            }.quantized)
            print(String(format: "PearlBenchmark %@ (540p -> 1080p) luma PSNR against the original: Pearl %.2f dB (own sharpening %.2f dB), "
                         + "Odin %.2f dB, bilinear %.2f dB; Pearl against the Odin %.1f dB",
                         name, Self.psnr(plain, original), Self.psnr(sharpened, original), Self.psnr(odin, original),
                         Self.psnr(bilinear, original), Self.psnr(plain, odin)))
        }
    }

    @Test func pearlOnARealFrame() throws {
        let path = try #require(ProcessInfo.processInfo.environment["DELOS_PEARL_BENCH"])
        let original = try Self.load(URL(fileURLWithPath: path))
        let low = Self.halve(original)
        let drawer = try UpscalerGPU.drawer()

        let pearl = Self.luma(try Self.upscale(low, width: original.width, height: original.height, drawer: drawer).quantized)
        let reference = Self.luma(original)
        let bicubic = Self.luma(Self.bicubic(low, width: original.width, height: original.height).quantized)
        let bilinear = Self.luma(ReferenceImage(width: original.width, height: original.height) { x, y in
            low.sample((Float(x) + 0.5) / Float(original.width), (Float(y) + 0.5) / Float(original.height))
        }.quantized)
        print(String(format: "PearlBenchmark %@: %dx%d -> %dx%d luma PSNR: Pearl %.2f dB, bicubic %.2f dB, bilinear %.2f dB",
                     (path as NSString).lastPathComponent, low.width, low.height, original.width, original.height,
                     Self.psnr(pearl, reference), Self.psnr(bicubic, reference), Self.psnr(bilinear, reference)))

        for (stream, output) in [((960, 540), (1920, 1080)), ((1280, 720), (1920, 1080)), ((1280, 720), (2560, 1440)),
                                 ((1920, 1080), (2560, 1440)), ((1920, 1080), (3840, 2160))] {
            let times = try Self.gpuTimes(stream: stream, output: output, drawer: drawer)
            print(String(format: "PearlBenchmark GPU %dx%d -> %dx%d: median %.2f ms, p95 %.2f ms (%@)",
                         stream.0, stream.1, output.0, output.1, times.median * 1000, times.p95 * 1000, drawer.device.name))
        }
    }

    // MARK: Pictures

    static func load(_ url: URL) throws -> ReferenceImage {
        let source = try #require(CGImageSourceCreateWithURL(url as CFURL, nil))
        let image = try #require(CGImageSourceCreateImageAtIndex(source, 0, nil))
        let width = image.width, height = image.height
        var bytes = [UInt8](repeating: 0, count: width * height * 4)
        let space = try #require(CGColorSpace(name: CGColorSpace.sRGB))
        try bytes.withUnsafeMutableBytes { raw in
            let context = try #require(CGContext(
                data: raw.baseAddress, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4, space: space,
                bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue))
            context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
        }
        return ReferenceImage(width: width, height: height) { x, y in
            let i = (y * width + x) * 4
            return SIMD4(Float(bytes[i]) / 255, Float(bytes[i + 1]) / 255, Float(bytes[i + 2]) / 255, 1)
        }
    }

    /// Half the size, each pixel the average of a 2 × 2 block, rounded to 8 bits.
    static func halve(_ image: ReferenceImage) -> ReferenceImage {
        ReferenceImage(width: image.width / 2, height: image.height / 2) { x, y in
            (image.texel(2 * x, 2 * y) + image.texel(2 * x + 1, 2 * y) + image.texel(2 * x, 2 * y + 1) + image.texel(2 * x + 1, 2 * y + 1)) / 4
        }.quantized
    }

    /// Bicubic interpolation (Keys' kernel, a = -0.5), the edge clamped.
    static func bicubic(_ image: ReferenceImage, width: Int, height: Int) -> ReferenceImage {
        func weight(_ t: Float) -> Float {
            let a: Float = -0.5, x = abs(t)
            if x <= 1 { return (a + 2) * x * x * x - (a + 3) * x * x + 1 }
            if x < 2 { return a * x * x * x - 5 * a * x * x + 8 * a * x - 4 * a }
            return 0
        }
        return ReferenceImage(width: width, height: height) { x, y in
            let sx = (Float(x) + 0.5) * Float(image.width) / Float(width) - 0.5
            let sy = (Float(y) + 0.5) * Float(image.height) / Float(height) - 0.5
            let bx = Int(sx.rounded(.down)), by = Int(sy.rounded(.down))
            var sum = SIMD4<Float>.zero
            for j in -1...2 {
                let wy = weight(sy - Float(by + j))
                for i in -1...2 { sum += image.texel(bx + i, by + j) * (weight(sx - Float(bx + i)) * wy) }
            }
            return sum
        }
    }

    static func luma(_ image: ReferenceImage) -> [Float] {
        image.pixels.map { $0.x * 0.2126 + $0.y * 0.7152 + $0.z * 0.0722 }
    }

    static func psnr(_ a: [Float], _ b: [Float]) -> Double {
        let mse = zip(a, b).reduce(0.0) { $0 + Double(($1.0 - $1.1) * ($1.0 - $1.1)) } / Double(a.count)
        return 10 * log10(1 / mse)
    }

    // MARK: GPU

    static func upscale(
        _ image: ReferenceImage, width: Int, height: Int, sharpness: Float = MetalPearl.ownSharpness, drawer: MetalFrameDrawer
    ) throws -> ReferenceImage {
        let description = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .rgba32Float, width: width, height: height, mipmapped: false)
        description.usage = [.shaderRead, .shaderWrite]
        description.storageMode = .shared
        let output = try #require(drawer.device.makeTexture(descriptor: description))
        let source = try image.texture(drawer.device)
        let pearl = MetalPearl(cache: drawer.cache)
        let command = try #require(drawer.queue.makeCommandBuffer())
        let encoder = try #require(drawer.cache.computeEncoder(.pearl, commandBuffer: command))
        #expect(pearl.encode(source: source, into: output, sharpness: sharpness, encoder: encoder))
        encoder.endEncoding()
        command.commit()
        command.waitUntilCompleted()
        return UpscalerGPU.read(output)
    }

    /// The GPU time of Pearl from a `stream`-sized `rgba8Unorm` picture into an `output`-sized one, as the app draws it.
    static func gpuTimes(stream: (Int, Int), output: (Int, Int), drawer: MetalFrameDrawer) throws -> (median: Double, p95: Double) {
        let picture = ReferenceImage.pattern(width: stream.0, height: stream.1)
        let source = try picture.texture(drawer.device)
        let target = try #require(drawer.cache.texture(.rgba8Unorm, width: output.0, height: output.1, usage: [.shaderRead, .shaderWrite]))
        let pearl = MetalPearl(cache: drawer.cache)
        var times: [Double] = []
        for run in 0..<35 {
            let command = try #require(drawer.queue.makeCommandBuffer())
            let encoder = try #require(drawer.cache.computeEncoder(.pearl, commandBuffer: command))
            #expect(pearl.encode(source: source, into: target, encoder: encoder))
            encoder.endEncoding()
            command.commit()
            command.waitUntilCompleted()
            if run >= 5 { times.append(command.gpuEndTime - command.gpuStartTime) }
        }
        times.sort()
        return (times[times.count / 2], times[Int(Double(times.count - 1) * 0.95)])
    }
}
