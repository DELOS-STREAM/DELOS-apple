import CoreVideo
import Foundation
import Metal
import Testing
@testable import DelosMedia

/// DELOS Tide's GPU half on pictures the test makes: the ring, the motion and the frame between two pictures.
final class TideRig {
    let drawer: MetalFrameDrawer
    let tide: MetalTide
    let width: Int, height: Int
    let output: any MTLTexture
    private let upload: any MTLTexture, luma: any MTLTexture
    private let geometry: PictureGeometry
    private var number = 0

    /// Pictures of `width` × `height` on an output of the same size (Stretch).
    init(width: Int, height: Int) throws {
        drawer = try #require(MetalFrameDrawer())
        tide = MetalTide(cache: drawer.cache)
        self.width = width
        self.height = height
        let description = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .bgra8Unorm, width: width, height: height, mipmapped: false)
        description.usage = [.renderTarget, .shaderRead]
        description.storageMode = .shared
        output = try #require(drawer.device.makeTexture(descriptor: description))
        upload = try #require(drawer.device.makeTexture(descriptor: description))
        let lumaDescription = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .r8Unorm, width: width, height: height, mipmapped: false)
        lumaDescription.storageMode = .shared
        lumaDescription.usage = .shaderRead
        luma = try #require(drawer.device.makeTexture(descriptor: lumaDescription))
        geometry = PictureGeometry.make(video: (width, height), target: (width, height), mode: .stretch)
    }

    /// A new picture (BGRA rows); the output then shows the frame at `anchor` between it and the picture before, or the
    /// picture itself. Its luma is Android's LUMA pass of the picture (BT.601 weights).
    func feed(_ bgra: [UInt8], anchor: Float?, startedOver: Bool = false) throws {
        #expect(tide.prepare(like: output, video: (width, height), geometry: geometry))
        bgra.withUnsafeBytes {
            upload.replace(region: MTLRegionMake2D(0, 0, width, height), mipmapLevel: 0, withBytes: $0.baseAddress!, bytesPerRow: width * 4)
        }
        var y = [UInt8](repeating: 0, count: width * height)
        for i in 0..<(width * height) {
            let value = 0.114 * Double(bgra[i * 4]) + 0.587 * Double(bgra[i * 4 + 1]) + 0.299 * Double(bgra[i * 4 + 2])
            y[i] = UInt8(min(255, value.rounded()))
        }
        y.withUnsafeBytes {
            luma.replace(region: MTLRegionMake2D(0, 0, width, height), mipmapLevel: 0, withBytes: $0.baseAddress!, bytesPerRow: width)
        }
        number += 1
        let command = try #require(drawer.queue.makeCommandBuffer())
        let copy = try #require(command.makeBlitCommandEncoder())
        copy.copy(from: upload, to: tide.slot(newPicture: true))
        copy.endEncoding()
        #expect(tide.real(
            luma: luma, range: SIMD2(0, 1), picture: TidePicture(number: number, anchor: anchor, startedOver: startedOver),
            into: output, commandBuffer: command))
        command.commit()
        command.waitUntilCompleted()
        #expect(command.status == .completed)
    }

    /// A step at `tau` between the two newest pictures; the GPU time in milliseconds.
    @discardableResult
    func step(_ tau: Float) throws -> Double {
        let command = try #require(drawer.queue.makeCommandBuffer())
        #expect(tide.step(tau: tau, into: output, commandBuffer: command))
        command.commit()
        command.waitUntilCompleted()
        #expect(command.status == .completed)
        return (command.gpuEndTime - command.gpuStartTime) * 1000
    }

    /// The output, BGRA rows.
    func pixels() -> [UInt8] {
        var bytes = [UInt8](repeating: 0, count: width * height * 4)
        output.getBytes(&bytes, bytesPerRow: width * 4, from: MTLRegionMake2D(0, 0, width, height), mipmapLevel: 0)
        return bytes
    }

    static func gray(_ width: Int, _ height: Int, _ value: (Int, Int) -> Double) -> [UInt8] {
        var pixels = [UInt8](repeating: 255, count: width * height * 4)
        for y in 0..<height {
            for x in 0..<width {
                let v = UInt8((min(1, max(0, value(x, y))) * 255).rounded())
                let p = (y * width + x) * 4
                pixels[p] = v; pixels[p + 1] = v; pixels[p + 2] = v
            }
        }
        return pixels
    }
}

/// End-to-end interpolation measurements on synthetic motion, not just successful GPU encoding.
@Suite(.serialized) struct TideMotionTests {
    @Test func lumaFollowsVideoInWholeBlocksNotALargerOutput() throws {
        let drawer = try #require(MetalFrameDrawer())
        let tide = MetalTide(cache: drawer.cache)
        var original: TideMotion?
        for size in [(1920, 1080), (2752, 2064)] {
            let target = try #require(drawer.cache.texture(
                .bgra8Unorm, width: size.0, height: size.1, usage: [.renderTarget, .shaderRead]))
            let geometry = PictureGeometry.make(video: (1920, 1080), target: size, mode: .fit)
            #expect(tide.prepare(like: target, video: (1920, 1080), geometry: geometry))
            let motion = try #require(tide.motion)
            #expect(tide.ring.allSatisfy { $0.width == size.0 && $0.height == size.1 })
            // Android's luma and field for 1920 × 1080 on the Odin: 960 × 536, 120 × 67 blocks of 8 × 8
            #expect(motion.width == 960 && motion.height == 536)
            #expect(motion.motionWidth == 120 && motion.motionHeight == 67 && motion.plain[0].width == 120 && motion.plain[0].height == 67)
            if let original { #expect(motion === original) } else { original = motion }
        }
    }

    /// A stream larger than the screen measures its motion at the size it is shown (Steam Deck, 2026-12-13): 1080p fitted on
    /// 1280 × 800 is 1280 × 720, a luma of 640 × 360 instead of 960 × 536.
    @Test func lumaFollowsTheShownSizeOfALargerStream() throws {
        let drawer = try #require(MetalFrameDrawer())
        let tide = MetalTide(cache: drawer.cache)
        let target = try #require(drawer.cache.texture(.bgra8Unorm, width: 1280, height: 800, usage: [.renderTarget, .shaderRead]))
        let geometry = PictureGeometry.make(video: (1920, 1080), target: (1280, 800), mode: .fit)
        #expect(tide.prepare(like: target, video: (1920, 1080), geometry: geometry))
        let motion = try #require(tide.motion)
        #expect(motion.width == 640 && motion.height == 360)
        #expect(tide.ring.allSatisfy { $0.width == 1280 && $0.height == 800 })
    }

    /// The pin of interpolation: a square moving 24 px per picture is drawn halfway between its two places at τ = 0.5, not
    /// where it was (holding), where it is (the picture) or past it (extrapolation).
    @Test func aMovingSquareIsDrawnHalfwayAtTheMidpoint() throws {
        let width = 256, height = 144, side = 48, step = 24, top = 48
        func picture(_ left: Int) -> [UInt8] {
            TideRig.gray(width, height) { x, y in
                guard x >= left, x < left + side, y >= top, y < top + side else { return 0.1 }
                return ((x - left) / 8 + (y - top) / 8) % 2 == 0 ? 0.95 : 0.7
            }
        }
        let rig = try TideRig(width: width, height: height)
        try rig.feed(picture(60), anchor: nil, startedOver: true)
        try rig.feed(picture(60 + step), anchor: 0.5)
        let output = rig.pixels()
        var sum = 0.0, count = 0.0
        for y in top..<(top + side) {
            for x in 0..<width where output[(y * width + x) * 4 + 1] > 128 {
                sum += Double(x)
                count += 1
            }
        }
        let left = sum / max(1, count) - Double(side - 1) / 2
        print("Tide square: left \(left), expected \(60 + step / 2), bright pixels \(Int(count)) of \(side * side)")
        #expect(abs(left - Double(60 + step / 2)) <= 1.5)
        #expect(count > Double(side * side) * 0.9 && count < Double(side * side) * 1.1)
        // A step at the same time draws the same frame between the pair
        try rig.step(0.5)
        #expect(rig.tide.generated)
        #expect(rig.pixels() == output)
    }

    /// Fit with bars: luma uv maps through the viewport and crop, the bars blend the two pictures unmoved.
    @Test func interpolationMapsThroughTheViewportAndKeepsTheBars() throws {
        let drawer = try #require(MetalFrameDrawer())
        let tide = MetalTide(cache: drawer.cache)
        let video = (width: 192, height: 108), out = (width: 192, height: 192)
        let geometry = PictureGeometry.make(video: video, target: out, mode: .fit)
        let description = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .bgra8Unorm, width: out.width, height: out.height, mipmapped: false)
        description.usage = [.renderTarget, .shaderRead]
        description.storageMode = .shared
        let target = try #require(drawer.device.makeTexture(descriptor: description))
        let upload = try #require(drawer.device.makeTexture(descriptor: description))
        let lumaDescription = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .r8Unorm, width: video.width, height: video.height, mipmapped: false)
        lumaDescription.storageMode = .shared
        let luma = try #require(drawer.device.makeTexture(descriptor: lumaDescription))
        let top = Int(geometry.viewport.originY)
        // A vertical bar 16 video px wide, moving 16 px; the output has bars above and below the picture (grey 0.3 and 0.5)
        func scene(_ left: Int, bars: Double) -> (picture: [UInt8], luma: [UInt8]) {
            let picture = TideRig.gray(out.width, out.height) { x, y in
                guard y >= top, y < top + video.height else { return bars }
                return x >= left && x < left + 16 ? 0.9 : 0.15 + 0.05 * Double((x / 4 + (y - top) / 4) % 2)
            }
            let l = (0..<(video.width * video.height)).map { i -> UInt8 in
                let x = i % video.width, y = i / video.width
                let value = x >= left && x < left + 16 ? 0.9 : 0.15 + 0.05 * Double((x / 4 + y / 4) % 2)
                return UInt8((value * 255).rounded())
            }
            return (picture, l)
        }
        var number = 0
        for (left, bars, anchor) in [(80, 0.3, Float?.none), (96, 0.5, Float?(0.5))] {
            #expect(tide.prepare(like: target, video: video, geometry: geometry))
            let s = scene(left, bars: bars)
            s.picture.withUnsafeBytes {
                upload.replace(region: MTLRegionMake2D(0, 0, out.width, out.height), mipmapLevel: 0, withBytes: $0.baseAddress!, bytesPerRow: out.width * 4)
            }
            s.luma.withUnsafeBytes {
                luma.replace(region: MTLRegionMake2D(0, 0, video.width, video.height), mipmapLevel: 0, withBytes: $0.baseAddress!, bytesPerRow: video.width)
            }
            number += 1
            let command = try #require(drawer.queue.makeCommandBuffer())
            let copy = try #require(command.makeBlitCommandEncoder())
            copy.copy(from: upload, to: tide.slot(newPicture: true))
            copy.endEncoding()
            #expect(tide.real(luma: luma, range: SIMD2(0, 1), picture: TidePicture(number: number, anchor: anchor), into: target,
                              commandBuffer: command))
            command.commit()
            command.waitUntilCompleted()
        }
        var bytes = [UInt8](repeating: 0, count: out.width * out.height * 4)
        target.getBytes(&bytes, bytesPerRow: out.width * 4, from: MTLRegionMake2D(0, 0, out.width, out.height), mipmapLevel: 0)
        // The bars: the two pictures blended at τ
        #expect(abs(Int(bytes[(4 * out.width + 10) * 4]) - 102) <= 2)
        // The bar halfway, at 88..103
        let row = top + video.height / 2
        let bright = (0..<out.width).filter { bytes[(row * out.width + $0) * 4] > 160 }
        print("Tide fit: bright columns \(bright.first ?? -1)...\(bright.last ?? -1)")
        #expect(abs((bright.first ?? 0) - 88) <= 1 && abs((bright.last ?? 0) - 103) <= 1)
    }

    @Test(arguments: [640, 1920], [8, 30, 40])
    func texturedCameraPan(width: Int, pan: Int) throws {
        try measure(width: width, pan: pan, hud: false)
    }

    @Test(arguments: [640, 1920])
    func stationaryHUDOverCameraPan(width: Int) throws {
        try measure(width: width, pan: 30, hud: true)
    }

    /// A turn far beyond the flow's reach (60 luma px per picture): the pair before shows as fast, the camera's search and fit
    /// give its motion and the frame is still drawn halfway. The scene has no repeating detail (the default one repeats about
    /// every 170 px, which a search this wide finds as well).
    @Test func aFastTurnIsFollowedByTheCameraSearch() throws {
        try measure(width: 1920, pan: 120, hud: false, fast: true)
    }

    private func measure(width: Int, pan: Int, hud: Bool, fast: Bool = false) throws {
        let height = width * 9 / 16
        let rig = try TideRig(width: width, height: height)
        let lastFrame = 4
        var gpu: [Double] = []
        for frame in 0...lastFrame {
            let pixels = TideRig.gray(width, height) { x, y in
                value(x: x, y: y, shift: frame * pan, frame: frame, width: width, height: height, hud: hud, aperiodic: fast)
            }
            try rig.feed(pixels, anchor: frame == 0 ? nil : 0.5, startedOver: frame == 0)
            if frame > 0 { gpu.append(try rig.step(0.5)) }
        }
        let generated = rig.pixels()
        let older = (lastFrame - 1) * pan
        var hudError = 0.0, hudCount = 0
        var errors = [Double](repeating: 0, count: pan + 1)
        for y in stride(from: 48, to: height - 48, by: 3) {
            for x in stride(from: 80 + pan, to: width - 80, by: 3) {
                let output = Double(generated[(y * width + x) * 4 + 1]) / 255
                if hud && isHUD(x: x, y: y, width: width, height: height) {
                    hudError += abs(output - value(x: x, y: y, shift: older, frame: lastFrame, width: width, height: height, hud: true))
                    hudCount += 1
                    continue
                }
                // Keep the HUD's surroundings out of the background's score
                if hud && x > width / 3 - 48 && x < width * 2 / 3 + pan + 48 && y < height / 3 + 48 { continue }
                for extra in 0...pan {
                    errors[extra] += abs(output - value(
                        x: x, y: y, shift: older + extra, frame: lastFrame, width: width, height: height, hud: false, aperiodic: fast))
                }
            }
        }
        let advance = try #require(errors.indices.min(by: { errors[$0] < errors[$1] }))
        let hudMAE = hudCount > 0 ? hudError / Double(hudCount) : 0
        let fastPairs = rig.tide.camera?.fastPairs ?? 0
        print("Tide pan width=\(width) pan=\(pan) hud=\(hud) advance=\(advance) of \(pan / 2) hudMAE=\(hudMAE) fastPairs=\(fastPairs) gpu=\(gpu.sorted()[gpu.count / 2])ms device=\(rig.drawer.device.name)")
        #expect(abs(Double(advance) - Double(pan) * 0.5) <= 2)
        #expect(hudMAE < 0.03)
        if fast { #expect(fastPairs > 0) }
    }

    private func isHUD(x: Int, y: Int, width: Int, height: Int) -> Bool {
        x >= width / 3 && x < width * 2 / 3 && y >= height / 6 && y < height / 3
    }

    private func value(x: Int, y: Int, shift: Int, frame: Int, width: Int, height: Int, hud: Bool, aperiodic: Bool = false) -> Double {
        if hud && isHUD(x: x, y: y, width: width, height: height) {
            return ((x / 7 + y / 9) & 1) == 0 ? 0.85 : 0.12
        }
        let u = x - shift
        // Incommensurate broad scene detail (or value noise), fine texture and frame-varying block/quantisation noise.
        let broad = aperiodic
            ? 0.5 + 0.5 * (smooth(u, y, cell: 48) - 0.5) + 0.25 * (smooth(u + 7, y + 3, cell: 16) - 0.5)
            : 0.5 + 0.16 * sin(Double(u) * 0.073 + sin(Double(y) * 0.041))
                + 0.13 * cos(Double(y) * 0.097 + Double(u) * 0.037)
                + 0.09 * sin(Double(u + y) * 0.191)
        let texture = Double(hash(u / 4, y / 4) & 255) / 255 - 0.5
        let noise = Double(hash(x / 8 + frame * 17, y / 8 - frame * 13) & 255) / 255 - 0.5
        return min(0.98, max(0.02, broad + texture * 0.12 + noise * 0.025))
    }

    /// Bilinear value noise over cells of `cell` px, 0-1.
    private func smooth(_ x: Int, _ y: Int, cell: Int) -> Double {
        let fx = Double(x) / Double(cell), fy = Double(y) / Double(cell)
        let ix = Int(floor(fx)), iy = Int(floor(fy)), tx = fx - floor(fx), ty = fy - floor(fy)
        func corner(_ i: Int, _ j: Int) -> Double { Double(hash(i &* 31 &+ 5, j &* 17 &+ 11) & 1023) / 1023 }
        let top = corner(ix, iy) * (1 - tx) + corner(ix + 1, iy) * tx
        let bottom = corner(ix, iy + 1) * (1 - tx) + corner(ix + 1, iy + 1) * tx
        return top * (1 - ty) + bottom * ty
    }

    private func hash(_ x: Int, _ y: Int) -> UInt32 {
        var n = UInt32(truncatingIfNeeded: x) &* 0x45d9f3b ^ UInt32(truncatingIfNeeded: y) &* 0x119de1f3
        n = (n ^ (n >> 16)) &* 0x45d9f3b
        return n ^ (n >> 16)
    }
}
