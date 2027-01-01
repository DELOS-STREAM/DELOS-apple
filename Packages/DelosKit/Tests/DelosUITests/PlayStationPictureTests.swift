#if os(macOS)
import CoreGraphics
import Foundation
import ImageIO
import Metal
import Testing
@testable import DelosUI

/// One picture of the PlayStation side's background, drawn as its layer draws it.
@MainActor enum PlayStationShot {
    struct Pixels {
        /// Blue, green, red and alpha of each pixel, row by row from the top.
        let bytes: [UInt8]
        let width: Int, height: Int

        /// The color as 0xRRGGBB.
        func color(_ x: Int, _ y: Int) -> Int {
            let at = (y * width + x) * 4
            return Int(bytes[at + 2]) << 16 | Int(bytes[at + 1]) << 8 | Int(bytes[at])
        }
    }

    static func program() async throws -> PlayStationProgram { try #require(await PlayStationProgram.load()) }

    static func dust(_ size: CGSize, _ program: PlayStationProgram) async throws -> PlayStationDust {
        let picture = PlayStationPicture(dark: true, time: 0, size: size, density: 1)
        return try #require(await PlayStationDust.shared(width: picture.width, height: picture.height, device: program.device))
    }

    static func draw(_ program: PlayStationProgram, dark: Bool, time: Double = 0, size: CGSize = CGSize(width: 1920, height: 1080), density: Double = 1,
                     dust: PlayStationDust? = nil, scrim: RGBA = PlayStationVeil.scrim) throws -> Pixels {
        let descriptor = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: PlayStationProgram.format, width: Int(size.width * density),
                                                                  height: Int(size.height * density), mipmapped: false)
        descriptor.usage = [.renderTarget, .shaderRead]
        descriptor.storageMode = .shared
        let target = try #require(program.device.makeTexture(descriptor: descriptor))
        let buffer = try #require(program.queue.makeCommandBuffer())
        program.draw(PlayStationPicture(dark: dark, time: time, size: size, density: density), dust: dust, scrim: scrim, into: target, buffer)
        buffer.commit()
        buffer.waitUntilCompleted()
        #expect(buffer.status == .completed, "\(String(describing: buffer.error))")
        var bytes = [UInt8](repeating: 0, count: target.width * target.height * 4)
        target.getBytes(&bytes, bytesPerRow: target.width * 4, from: MTLRegionMake2D(0, 0, target.width, target.height), mipmapLevel: 0)
        return Pixels(bytes: bytes, width: target.width, height: target.height)
    }
}

/// The PlayStation side's background on the GPU is the picture the CPU drew before it (``PlayStationReference``), at the same moment.
@MainActor @Suite(.serialized) struct PlayStationPictureTests {
    struct Screen: CustomTestStringConvertible {
        let name: String, size: CGSize, density: Double
        var testDescription: String { name }
    }
    nonisolated static let screens = [Screen(name: "iphone", size: CGSize(width: 932, height: 430), density: 3),
                                      Screen(name: "ipad", size: CGSize(width: 1024, height: 768), density: 2)]

    /// After half a minute, and after eleven days, when a clock in single precision would have lost its steps.
    @Test(arguments: screens, [(true, 37.0), (false, 37.0), (true, 1e6)])
    func theGPUDrawsWhatTheCPUDrew(_ screen: Screen, _ moment: (dark: Bool, time: Double)) async throws {
        let program = try await PlayStationShot.program()
        let drawn = try await PlayStationShot.draw(program, dark: moment.dark, time: moment.time, size: screen.size, density: screen.density,
                                                   dust: PlayStationShot.dust(screen.size, program))
        let before = try PlayStationReference.picture(dark: moment.dark, time: moment.time, size: screen.size, density: screen.density)
        #expect(drawn.bytes.count == before.count)
        var sums = [0, 0, 0], signed = [0, 0, 0], far = 0
        drawn.bytes.withUnsafeBufferPointer { drawn in
            before.withUnsafeBufferPointer { before in
                for i in stride(from: 0, to: before.count, by: 4) {
                    for c in 0..<3 {
                        let apart = Int(drawn[i + c]) - Int(before[i + c])
                        sums[c] += abs(apart)
                        signed[c] += apart
                        if abs(apart) > 16 { far += 1 }
                    }
                }
            }
        }
        let count = Double(before.count / 4), means = sums.map { Double($0) / count }, shifts = signed.map { Double($0) / count }
        let share = Double(far) / count / 3
        print("\(screen.name) dark \(moment.dark) \(moment.time) s: mean \(means), shift \(shifts), over 16 levels \(share * 100) %")
        #expect(means.allSatisfy { $0 < 1.2 } && shifts.allSatisfy { abs($0) < 0.3 } && share < 0.002,
                "mean \(means), shift \(shifts), over 16 levels \(share * 100) %")
        if let folder = ProcessInfo.processInfo.environment["DELOS_PICTURES"] {
            let name = "\(screen.name)-\(moment.dark ? "dark" : "light")-\(Int(moment.time))"
            try save([before, drawn.bytes], width: drawn.width, height: drawn.height, to: URL(filePath: folder).appending(path: "\(name)-cpu-gpu.png"))
            try save([before], width: drawn.width, height: drawn.height, to: URL(filePath: folder).appending(path: "\(name)-cpu.png"))
            try save([drawn.bytes], width: drawn.width, height: drawn.height, to: URL(filePath: folder).appending(path: "\(name)-gpu.png"))
        }
    }

    /// The pictures one under the other, so a wide screen's lines meet; `DELOS_PICTURES` names the folder.
    private func save(_ pictures: [[UInt8]], width: Int, height: Int, to url: URL) throws {
        var bytes = Array(pictures.joined())
        let space = try #require(CGColorSpace(name: CGColorSpace.sRGB))
        let image = try bytes.withUnsafeMutableBytes { raw in
            try #require(CGContext(data: raw.baseAddress, width: width, height: height * pictures.count, bitsPerComponent: 8, bytesPerRow: width * 4, space: space,
                                   bitmapInfo: CGImageAlphaInfo.noneSkipFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue)?.makeImage())
        }
        let destination = try #require(CGImageDestinationCreateWithURL(url as CFURL, "public.png" as CFString, 1, nil))
        CGImageDestinationAddImage(destination, image, nil)
        #expect(CGImageDestinationFinalize(destination))
    }

    /// The most a Metal draw takes without a buffer of its own.
    @Test func theUniformsFitASetBytes() async throws {
        let size = CGSize(width: 1920, height: 1080), dust = try await PlayStationShot.dust(size, PlayStationShot.program())
        for dark in [true, false] {
            let picture = PlayStationPicture(dark: dark, time: 0, size: size, density: 1)
            let sprites = (0..<600).map { PlayStationLights.sprites(time: Double($0), width: picture.width, height: picture.height, dark: dark).count }.max() ?? 0
            for count in [dust.uniforms(time: 0, scale: 1, dark: dark).count, PlayStationDust.points(dark: dark).count, sprites] { #expect(count > 0 && count * MemoryLayout<SIMD4<Float>>.stride <= 4096) }
        }
    }
}
#endif
