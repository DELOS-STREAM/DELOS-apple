import Foundation
import Metal
import os

/// The GPU benchmark behind ``GpuFit`` (owner, 2026-12-13; under full load 2026-12-14; Android `GpuBenchmark.java`): DELOS Pearl's
/// and DELOS Tide's real passes (``MetalPearl``, ``MetalTide``) on moving synthetic pictures, on a queue of its own, on the calling
/// thread. The chip first runs Pearl flat out for ``warmupSeconds`` so its clocks are up as in a stream; then each pass runs back
/// to back for a while with ``inFlight`` command buffers queued (never drained in between, which lets a chip idle and clock down),
/// and its cost is the wall time over the passes: Pearl's picture from the stream to its internal size with every step on, Tide's
/// first frame of a pair (the new picture, motion estimation and its frame) and a further step at the display's size, and the
/// presentation's copy to the display. A run of several sizes (``runAll(_:progress:)``) keeps two speeds apart (owner, 2026-12-16:
/// the fanless iPad Pro M5 halves its GPU speed after about 20 s flat out, and one factor over everything turned the whole result
/// red; GpuBenchmark.java `measureAll`): a short Pearl probe at the first size before each size, resting while it is more than
/// ``probeSlower`` slower, so every size is measured at full speed; after the sizes full load until the speed settles
/// (``sustainSeconds``) and the first size again: each pass's slow-down (``GpuFit/Result/slowdown``).
public enum GpuBenchmark {
    /// GpuBenchmark.java:36-52.
    static let warmupSeconds = 1.0, passSeconds = 1.0, presentSeconds = 0.5
    static let inFlight = 2, minPasses = 8
    static let probeSeconds = 0.15, probeSlower = 1.10
    static let restStep = 1.0, restCap = 20.0, restRecovers = 5.0
    static let sustainSeconds = 25.0, holdSeconds = 1.0, settled = 1.03

    private static let log = Logger(subsystem: "io.github.meitoncz.delos", category: "GpuBenchmark")

    /// The cost at `size` (warm-up included, no heat check), or nil when the benchmark could not run (no Metal device, a pass
    /// failed) or `stop` stopped it.
    public static func run(_ size: GpuFit.Size, stop: Stop = { false }) -> GpuFit.Cost? {
        runAll([size], stop: stop, progress: nil)?.costs[size.key]
    }

    /// Asked before every pass: true stops the benchmark there (a stream started, owner 2026-12-14: the benchmark's full load
    /// must never compete with a stream's DELOS Pearl and DELOS Tide).
    public typealias Stop = @Sendable () -> Bool

    /// `stop` or `progress` said stop.
    private struct Stopped: Error {}

    private static func step(
        _ progress: GpuFit.Progress?, _ stop: Stop, _ step: GpuFit.Step, _ size: GpuFit.Size, _ index: Int, _ count: Int
    ) throws {
        if stop() { throw Stopped() }
        if let progress, !progress(step, size, index, count) { throw Stopped() }
    }

    /// Every size of `sizes` on one queue: the warm-up, each size's passes, and with more than one size the heat check; nil when
    /// there is no Metal device or `stop` or `progress` stopped it (`stop` before every pass, `progress` before every step). A
    /// size whose passes failed is missing from the result (GpuBenchmark.java:58-94 `runAll`).
    public static func runAll(_ sizes: [GpuFit.Size], stop: Stop = { false }, progress: GpuFit.Progress?) -> GpuFit.Result? {
        guard !sizes.isEmpty else { return GpuFit.Result(costs: [:], slowdown: .none) }
        guard let device = MTLCreateSystemDefaultDevice(), let queue = device.makeCommandQueue(),
              let library = try? device.makeDefaultLibrary(bundle: .module) else { return nil }
        let cache = MetalPipelineCache(device: device, library: library)
        let started = Date()
        var costs: [String: GpuFit.Cost] = [:]
        do {
            let first = sizes[0]
            func probe(_ seconds: Double) throws -> Double { try pearlAt(cache, queue, first, seconds: seconds, stop: stop) }
            // The first probe, right after the first size: what the chip does at full speed
            var reference = 0.0
            // When the chip last rested (or the run started): the hold after the sizes counts its full load from here
            var rested = Date()
            for (index, size) in sizes.enumerated() where costs[size.key] == nil {
                if reference > 0 {
                    // Rest until the probe is back within probeSlower of the first one (GpuBenchmark.java `restUntilBack`)
                    var rest = 0.0
                    var now = try probe(probeSeconds)
                    while now > reference * probeSlower, rest < restCap {
                        try step(progress, stop, .pearl, size, index, sizes.count)
                        Thread.sleep(forTimeInterval: restStep)
                        rest += restStep
                        now = try probe(probeSeconds)
                    }
                    if rest > 0 {
                        log.info("GPU benchmark rested \(rest) s before \(size.key, privacy: .public): Pearl \(now) ms, \(reference) ms at full speed")
                    }
                    if rest >= restRecovers { rested = Date() }
                }
                do {
                    let cost = try measure(
                        cache, queue, size, warmUp: index == 0, index: index, count: sizes.count, stop: stop, progress: progress)
                    costs[size.key] = cost
                    log.info("GPU benchmark \(size.key, privacy: .public) on \(device.name, privacy: .public): \(cost.encoded, privacy: .public)")
                } catch is Stopped {
                    throw Stopped()
                } catch {
                    log.warning("GPU benchmark \(size.key, privacy: .public) failed")
                }
                if index == 0, costs[first.key] != nil { reference = try probe(probeSeconds) }
            }
            var slowdown = GpuFit.Slowdown.none
            if sizes.count > 1, let full = costs[first.key] {
                // Full load until the chip's speed settles (GpuBenchmark.java `hold`)
                var last = 0.0
                while Date().timeIntervalSince(rested) < sustainSeconds {
                    try step(progress, stop, .heat, first, sizes.count - 1, sizes.count)
                    let now = try probe(holdSeconds)
                    if reference > 0, now > reference * probeSlower, last > 0, max(now, last) <= min(now, last) * settled { break }
                    last = now
                }
                let slowed = try? measure(cache, queue, first, warmUp: false, index: sizes.count - 1, count: sizes.count, stop: stop,
                                          progress: nil)
                // The sustained passes leave a stop to this check
                if stop() { throw Stopped() }
                if let slowed, slowed.pearlMs * GpuFit.Slowdown.noise < full.pearlMs {
                    // The start was slower than the chip after the sizes: something else loaded the GPU then (owner, 2026-12-14: one
                    // disturbed measurement turned Pearl and Tide red together), so the second result is kept
                    costs[first.key] = slowed
                    log.info("GPU benchmark \(first.key, privacy: .public) measured again (disturbed start): \(slowed.encoded, privacy: .public)")
                } else if let slowed {
                    slowdown = GpuFit.Slowdown(full: full, slowed: slowed)
                    log.info("GPU benchmark sustained: \(slowed.encoded, privacy: .public) (\(slowdown.encoded, privacy: .public))")
                }
            }
            log.info("GPU benchmark of \(sizes.count) sizes in \(Int(Date().timeIntervalSince(started) * 1000)) ms")
            return GpuFit.Result(costs: costs, slowdown: slowdown)
        } catch {
            log.info("GPU benchmark stopped")
            return nil
        }
    }

    /// A pass of the benchmark failed (a texture could not be made, a command buffer did not complete).
    private struct Failed: Error {}

    private static func measure(
        _ cache: MetalPipelineCache, _ queue: any MTLCommandQueue, _ size: GpuFit.Size, warmUp: Bool, index: Int, count: Int,
        stop: Stop, progress: GpuFit.Progress?
    ) throws -> GpuFit.Cost {
        let device = cache.device
        let format: MTLPixelFormat = size.tenBit ? .rgba16Float : .rgba8Unorm
        let usage: MTLTextureUsage = [.shaderRead, .shaderWrite, .renderTarget]
        guard let output = cache.texture(format, width: size.outputWidth, height: size.outputHeight, usage: usage) else { throw Failed() }
        let shown = (0..<3).compactMap { picture(device, format, size.outputWidth, size.outputHeight, dx: $0 * 16) }
        let lumas = (0..<3).compactMap { luma(device, size.outputWidth, size.outputHeight, dx: $0 * 16) }
        guard shown.count == 3, lumas.count == 3 else { throw Failed() }
        if warmUp {
            try step(progress, stop, .warmup, size, index, count)
            _ = try pearlAt(cache, queue, size, seconds: warmupSeconds, stop: stop)
        }
        try step(progress, stop, .pearl, size, index, count)
        let pearlMs = try pearlAt(cache, queue, size, seconds: passSeconds, stop: stop)
        try step(progress, stop, .tide, size, index, count)
        let tide = try tide(cache, queue, size, shown, lumas, output, stop: stop)
        try step(progress, stop, .present, size, index, count)
        let presentMs = try sustained(queue, seconds: presentSeconds, stop: stop) { _, command in
            guard let copy = command.makeBlitCommandEncoder() else { return false }
            copy.copy(from: shown[0], to: output)
            copy.endEncoding()
            return true
        }
        return GpuFit.Cost(pearlMs: pearlMs, tideFirstMs: tide.first, tideStepMs: tide.step, presentMs: presentMs)
    }

    /// Pearl's picture at `size` under full load for `seconds` with every step on (the carry of a stream with Tide, QP 28), two
    /// stream pictures alternating, into a target of its own (GpuBenchmark.java:191-212 `pearlAt`).
    private static func pearlAt(
        _ cache: MetalPipelineCache, _ queue: any MTLCommandQueue, _ size: GpuFit.Size, seconds: Double, stop: Stop
    ) throws -> Double {
        let format: MTLPixelFormat = size.tenBit ? .rgba16Float : .rgba8Unorm
        let stream = (0..<2).compactMap { picture(cache.device, format, size.streamWidth, size.streamHeight, dx: $0 * 24) }
        guard stream.count == 2, let target = cache.texture(format, width: size.internalWidth, height: size.internalHeight,
                                                            usage: [.shaderRead, .shaderWrite, .renderTarget]) else { throw Failed() }
        let pearl = MetalPearl(cache: cache)
        defer { pearl.releaseResources() }
        return try sustained(queue, seconds: seconds, stop: stop) { index, command in
            let frame = MetalPearl.Frame(meanQstep: 16, qstep: 16, tide: true, samePicture: index % 2 == 1)
            guard let encoder = cache.computeEncoder(.pearl, commandBuffer: command) else { return false }
            let encoded = pearl.encode(source: stream[index % stream.count], into: target, sharpness: 0, hdr: size.tenBit,
                                       qn: PearlQuality.usual, frame: frame, encoder: encoder)
            encoder.endEncoding()
            return encoded
        }
    }

    /// Tide's first frame of a pair (the new picture, motion estimation and the frame) and a further step at the display's size,
    /// each under full load; -1 each when Tide cannot run here (GpuBenchmark.java:218-236 `tide`).
    private static func tide(
        _ cache: MetalPipelineCache, _ queue: any MTLCommandQueue, _ size: GpuFit.Size, _ shown: [any MTLTexture],
        _ lumas: [any MTLTexture], _ output: any MTLTexture, stop: Stop
    ) throws -> (first: Double, step: Double) {
        let tide = MetalTide(cache: cache)
        let video = (width: size.outputWidth, height: size.outputHeight)
        let geometry = PictureGeometry.make(video: video, target: video, mode: .stretch)
        guard tide.prepare(like: output, video: video, geometry: geometry) else { return (-1, -1) }
        // The real frame of picture `number` (its new picture and, from the second, the pair's motion and first frame)
        func real(_ index: Int, _ command: any MTLCommandBuffer) -> Bool {
            guard tide.prepare(like: output, video: video, geometry: geometry) else { return false }
            let picture = TidePicture(number: index + 1, anchor: index == 0 ? nil : 0.5, startedOver: index == 0)
            guard let copy = command.makeBlitCommandEncoder() else { return false }
            copy.copy(from: shown[index % shown.count], to: tide.slot(newPicture: true))
            copy.endEncoding()
            return tide.real(luma: lumas[index % lumas.count], range: SIMD2(0, 1), picture: picture, into: output, commandBuffer: command)
        }
        do {
            for index in 0..<2 {
                guard let command = queue.makeCommandBuffer(), real(index, command) else { return (-1, -1) }
                command.commit()
            }
            let first = try sustained(queue, seconds: passSeconds, stop: stop) { index, command in real(index + 2, command) }
            let step = try sustained(queue, seconds: passSeconds, stop: stop) { _, command in
                tide.step(tau: 0.75, into: output, commandBuffer: command)
            }
            guard !tide.failed else { return (-1, -1) }
            return (first, step)
        } catch is Failed {
            return (-1, -1)
        }
    }

    /// Whether a command buffer of ``sustained(_:seconds:_:)`` did not complete (set on Metal's completion thread).
    private final class Failures: Sendable {
        private let failed = OSAllocatedUnfairLock(initialState: false)
        func mark() { failed.withLock { $0 = true } }
        var any: Bool { failed.withLock { $0 } }
    }

    /// The command buffers `encode` fills for pass `index`, back to back for at least `seconds` (and ``minPasses`` times), at most
    /// ``inFlight`` committed and not yet completed: the wall time per pass from the first commit to the last completion with the
    /// chip kept busy, in ms (GpuBenchmark.java:251-274 `sustained`). Throws ``Failed`` when a pass could not be encoded or did not
    /// complete, ``Stopped`` (after the passes in flight) when `stop` says so before a pass.
    private static func sustained(
        _ queue: any MTLCommandQueue, seconds: Double, stop: Stop, _ encode: (Int, any MTLCommandBuffer) -> Bool
    ) throws -> Double {
        let slots = DispatchSemaphore(value: inFlight)
        let failures = Failures()
        var start: UInt64?
        var last: (any MTLCommandBuffer)?
        var count = 0
        while count < minPasses || start.map({ Double(DispatchTime.now().uptimeNanoseconds - $0) / 1e9 < seconds }) ?? true {
            slots.wait()
            if stop() {
                slots.signal()
                last?.waitUntilCompleted()
                throw Stopped()
            }
            guard let command = queue.makeCommandBuffer(), encode(count, command) else {
                slots.signal()
                last?.waitUntilCompleted()
                throw Failed()
            }
            command.addCompletedHandler { done in
                if done.status != .completed { failures.mark() }
                slots.signal()
            }
            if start == nil { start = DispatchTime.now().uptimeNanoseconds }
            command.commit()
            last = command
            count += 1
        }
        // One queue runs its command buffers in order: the last one's completion is every one's
        last?.waitUntilCompleted()
        guard let start, !failures.any else { throw Failed() }
        return Double(DispatchTime.now().uptimeNanoseconds - start) / 1e6 / Double(count)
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
