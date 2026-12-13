import Foundation
import Metal

/// The short GPU benchmark behind ``GpuFit`` (owner, 2026-12-13; Android `GpuBenchmark.java`): DELOS Pearl's and DELOS Tide's
/// real passes (``MetalPearl``, ``MetalTide``) on moving synthetic pictures, on a queue of its own, at one ``GpuFit/Size``; a few
/// hundred milliseconds on the calling thread. Each time is the median GPU time of its command buffer: Pearl's picture from the
/// stream to its internal size with every step on, Tide's first frame of a pair (motion estimation and its frame) and a further
/// step at the display's size, and the presentation's copy to the display.
public enum GpuBenchmark {
    private static let warmup = 4, frames = 12, pairs = 10

    /// The cost at `size`, or nil when the benchmark could not run (no Metal device, a pass failed).
    public static func run(_ size: GpuFit.Size) -> GpuFit.Cost? {
        guard let device = MTLCreateSystemDefaultDevice(), let queue = device.makeCommandQueue(),
              let library = try? device.makeDefaultLibrary(bundle: .module) else { return nil }
        let cache = MetalPipelineCache(device: device, library: library)
        let format: MTLPixelFormat = size.tenBit ? .rgba16Float : .rgba8Unorm
        let usage: MTLTextureUsage = [.shaderRead, .shaderWrite, .renderTarget]
        guard let inner = cache.texture(format, width: size.internalWidth, height: size.internalHeight, usage: usage),
              let output = cache.texture(format, width: size.outputWidth, height: size.outputHeight, usage: usage)
        else { return nil }
        let stream = (0..<2).compactMap { picture(device, format, size.streamWidth, size.streamHeight, dx: $0 * 24) }
        let shown = (0..<3).compactMap { picture(device, format, size.outputWidth, size.outputHeight, dx: $0 * 16) }
        let lumas = (0..<3).compactMap { luma(device, size.outputWidth, size.outputHeight, dx: $0 * 16) }
        guard stream.count == 2, shown.count == 3, lumas.count == 3,
              let pearl = pearl(cache, queue, size, stream, inner) else { return nil }
        let tide = tide(cache, queue, size, shown, lumas, output)
        let present = median((0..<(warmup + frames)).compactMap { index -> Double? in
            timed(queue) { command in
                guard let copy = command.makeBlitCommandEncoder() else { return false }
                copy.copy(from: shown[0], to: output)
                copy.endEncoding()
                return true
            }.flatMap { index >= warmup ? $0 : nil }
        })
        guard let present else { return nil }
        return GpuFit.Cost(pearlMs: pearl, tideFirstMs: tide.first, tideStepMs: tide.step, presentMs: present)
    }

    /// Pearl's picture with every step on (the carry of a stream with Tide, QP 28), the pictures alternating.
    private static func pearl(
        _ cache: MetalPipelineCache, _ queue: any MTLCommandQueue, _ size: GpuFit.Size, _ stream: [any MTLTexture],
        _ target: any MTLTexture
    ) -> Double? {
        let pearl = MetalPearl(cache: cache)
        defer { pearl.releaseResources() }
        var times: [Double] = []
        for index in 0..<(warmup + frames) {
            let frame = MetalPearl.Frame(meanQstep: 16, qstep: 16, tide: true, samePicture: index % 2 == 1)
            let time = timed(queue) { command in
                guard let encoder = cache.computeEncoder(.pearl, commandBuffer: command) else { return false }
                let encoded = pearl.encode(source: stream[index % stream.count], into: target, sharpness: 0, hdr: size.tenBit,
                                           qn: PearlQuality.usual, frame: frame, encoder: encoder)
                encoder.endEncoding()
                return encoded
            }
            guard let time else { return nil }
            if index >= warmup { times.append(time) }
        }
        return median(times)
    }

    /// Tide's first frame of a pair and a further step at the display's size; -1 each when Tide cannot run here.
    private static func tide(
        _ cache: MetalPipelineCache, _ queue: any MTLCommandQueue, _ size: GpuFit.Size, _ shown: [any MTLTexture],
        _ lumas: [any MTLTexture], _ output: any MTLTexture
    ) -> (first: Double, step: Double) {
        let tide = MetalTide(cache: cache)
        let video = (width: size.outputWidth, height: size.outputHeight)
        let geometry = PictureGeometry.make(video: video, target: video, mode: .stretch)
        var first: [Double] = [], step: [Double] = []
        for index in 0..<(pairs + 2) {
            guard tide.prepare(like: output, video: video, geometry: geometry) else { return (-1, -1) }
            let picture = TidePicture(number: index + 1, anchor: index == 0 ? nil : 0.5, startedOver: index == 0)
            let real = timed(queue) { command in
                guard let copy = command.makeBlitCommandEncoder() else { return false }
                copy.copy(from: shown[index % shown.count], to: tide.slot(newPicture: true))
                copy.endEncoding()
                return tide.real(luma: lumas[index % lumas.count], range: SIMD2(0, 1), picture: picture, into: output,
                                 commandBuffer: command)
            }
            let further = timed(queue) { tide.step(tau: 0.75, into: output, commandBuffer: $0) }
            guard let real, let further, !tide.failed else { return (-1, -1) }
            if index >= 2 {
                first.append(real)
                step.append(further)
            }
        }
        return (median(first) ?? -1, median(step) ?? -1)
    }

    /// The GPU milliseconds of one command buffer that `encode` fills; nil when it could not be encoded or did not complete.
    private static func timed(_ queue: any MTLCommandQueue, _ encode: (any MTLCommandBuffer) -> Bool) -> Double? {
        guard let command = queue.makeCommandBuffer(), encode(command) else { return nil }
        command.commit()
        command.waitUntilCompleted()
        guard command.status == .completed else { return nil }
        return (command.gpuEndTime - command.gpuStartTime) * 1000
    }

    private static func median(_ values: [Double]) -> Double? {
        values.isEmpty ? nil : values.sorted()[values.count / 2]
    }

    /// The pattern's value at (`x`, `y`) shifted by `dx` px: blocks of noise motion estimation can match (Android's).
    private static func value(_ x: Int, _ y: Int, _ dx: Int) -> UInt8 {
        let u = x + dx
        return UInt8(((u / 7) * 73 + (y / 5) * 151 + ((u * y) >> 9)) & 255)
    }

    private static func picture(_ device: any MTLDevice, _ format: MTLPixelFormat, _ w: Int, _ h: Int, dx: Int) -> (any MTLTexture)? {
        let description = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .rgba8Unorm, width: w, height: h, mipmapped: false)
        description.usage = [.shaderRead, .shaderWrite]
        description.storageMode = .shared
        guard let eight = device.makeTexture(descriptor: description) else { return nil }
        var bytes = [UInt8](repeating: 255, count: w * h * 4)
        for y in 0..<h {
            for x in 0..<w {
                let v = value(x, y, dx), p = (y * w + x) * 4
                bytes[p] = v
                bytes[p + 1] = v &* 3
                bytes[p + 2] = 255 - v
            }
        }
        eight.replace(region: MTLRegionMake2D(0, 0, w, h), mipmapLevel: 0, withBytes: bytes, bytesPerRow: w * 4)
        guard format != .rgba8Unorm else { return eight }
        // Ten-bit pictures: the same pattern in half floats
        description.pixelFormat = format
        description.storageMode = .private
        description.usage = [.shaderRead, .shaderWrite, .renderTarget]
        guard let wide = device.makeTexture(descriptor: description), let queue = device.makeCommandQueue() else { return nil }
        return convert(eight, into: wide, queue: queue) ? wide : nil
    }

    /// Copies the eight-bit `source` into the half-float `target` through a draw (blits cannot convert formats).
    private static func convert(_ source: any MTLTexture, into target: any MTLTexture, queue: any MTLCommandQueue) -> Bool {
        guard let library = try? source.device.makeDefaultLibrary(bundle: .module) else { return false }
        let cache = MetalPipelineCache(device: source.device, library: library)
        guard let command = queue.makeCommandBuffer(),
              cache.draw("tideCopyFragment", into: target, textures: [source], uniforms: Optional<Float>.none, clear: true,
                         commandBuffer: command) else { return false }
        command.commit()
        command.waitUntilCompleted()
        return command.status == .completed
    }

    /// The pattern's luma plane (what the decoder gives Tide).
    private static func luma(_ device: any MTLDevice, _ w: Int, _ h: Int, dx: Int) -> (any MTLTexture)? {
        let description = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .r8Unorm, width: w, height: h, mipmapped: false)
        description.usage = .shaderRead
        description.storageMode = .shared
        guard let texture = device.makeTexture(descriptor: description) else { return nil }
        var bytes = [UInt8](repeating: 0, count: w * h)
        for y in 0..<h {
            for x in 0..<w { bytes[y * w + x] = value(x, y, dx) }
        }
        texture.replace(region: MTLRegionMake2D(0, 0, w, h), mipmapLevel: 0, withBytes: bytes, bytesPerRow: w)
        return texture
    }
}
