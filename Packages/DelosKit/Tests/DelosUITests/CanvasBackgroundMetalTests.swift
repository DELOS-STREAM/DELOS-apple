#if os(macOS)
import CoreGraphics
import DelosData
import Foundation
import Metal
import SwiftUI
import Testing
@testable import DelosUI

/// Aurora, Tide and Silk drawn by Metal (AmbientCanvas.metal) look like the SwiftUI Canvas they took over from
/// (``CanvasBackgrounds``), which still draws them inside a layer effect: both rendered at the same instant and compared.
@MainActor @Suite struct CanvasBackgroundMetalTests {
    private static let size = CGSize(width: 640, height: 360)
    private static let scale = 2.0

    private func canvas(_ kind: BackgroundKind, _ p: BackgroundParams, unit: Double) throws -> [UInt8] {
        let top = p.dark ? hsl(p.base, 40, 8) : hsl(p.base, 45, 96), bottom = p.dark ? hsl(p.base, 38, 5) : hsl(p.base, 38, 90)
        let renderer = ImageRenderer(content: Canvas { context, _ in
            context.scaleBy(x: unit, y: unit)
            context.fill(Path(CGRect(x: 0, y: 0, width: p.w, height: p.h)), with: .linearGradient(
                Gradient(colors: [top.color, bottom.color]), startPoint: .zero, endPoint: CGPoint(x: 0, y: p.h)))
            CanvasBackgrounds.draw(kind, in: &context, p)
        }.frame(width: Self.size.width, height: Self.size.height))
        renderer.scale = Self.scale
        let image = try #require(renderer.cgImage)
        let width = Int(Self.size.width * Self.scale), height = Int(Self.size.height * Self.scale)
        var bytes = [UInt8](repeating: 0, count: width * height * 4)
        let space = try #require(CGColorSpace(name: CGColorSpace.sRGB))
        try bytes.withUnsafeMutableBytes { raw in
            let context = try #require(CGContext(
                data: raw.baseAddress, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4, space: space,
                bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue))
            context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
        }
        return bytes
    }

    private func metal(_ inputs: AmbientMetalBackground, date: Date) throws -> [UInt8] {
        let (name, uniforms) = try #require(AmbientRenderer.uniforms(inputs, size: Self.size, scale: Self.scale, date: date))
        // A still background's pattern first, in code colours; its function is then the one that gives it the lights
        let key = AmbientPattern.Key(style: inputs.style, dark: inputs.colors.dark, size: Self.size, scale: Self.scale / (inputs.patternShare ?? 1))
        let pattern = inputs.patternShare == nil ? [] : try AmbientPattern.parts(key).map {
            try render($0.name, $0.values, share: inputs.patternShare ?? 1, format: AmbientRenderer.patternFormat)
        }
        let target = try render(name, uniforms, textures: pattern)
        let width = target.width, height = target.height
        var bytes = [UInt8](repeating: 0, count: width * height * 4)
        target.getBytes(&bytes, bytesPerRow: width * 4, from: MTLRegionMake2D(0, 0, width, height), mipmapLevel: 0)
        return bytes
    }

    private static let device = MTLCreateSystemDefaultDevice()

    private func render(_ name: String, _ uniforms: [Float], share: Double = 1, format: MTLPixelFormat = .bgra8Unorm,
                        textures: [MTLTexture] = []) throws -> MTLTexture {
        let device = try #require(Self.device)
        let library = try device.makeDefaultLibrary(bundle: .module)
        let descriptor = MTLRenderPipelineDescriptor()
        descriptor.vertexFunction = library.makeFunction(name: "delosAmbientVertex")
        try #require(library.functionNames.contains(name))
        descriptor.fragmentFunction = library.makeFunction(name: name)
        descriptor.colorAttachments[0].pixelFormat = format
        let shaders = name == "delosAmbientContour" ? ["delosContour"] : name == "delosAmbientLights" ? Array(AmbientRenderer.shaderIndex.keys) : []
        let linked = MTLLinkedFunctions()
        linked.functions = shaders.compactMap { library.makeFunction(name: $0) }
        descriptor.fragmentLinkedFunctions = linked
        let pipeline = try device.makeRenderPipelineState(descriptor: descriptor)
        let width = Int(Self.size.width * Self.scale / share), height = Int(Self.size.height * Self.scale / share)
        let texture = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: format, width: width, height: height, mipmapped: false)
        texture.usage = [.renderTarget, .shaderRead]
        texture.storageMode = .shared
        let target = try #require(device.makeTexture(descriptor: texture))
        let pass = MTLRenderPassDescriptor()
        pass.colorAttachments[0].texture = target
        pass.colorAttachments[0].loadAction = .clear
        pass.colorAttachments[0].storeAction = .store
        let buffer = try #require(device.makeCommandQueue()?.makeCommandBuffer())
        let encoder = try #require(buffer.makeRenderCommandEncoder(descriptor: pass))
        encoder.setRenderPipelineState(pipeline)
        encoder.setFragmentBytes(uniforms, length: MemoryLayout<Float>.stride * uniforms.count, index: 0)
        if let first = textures.first { encoder.setFragmentTextures([first, textures.last], range: 0..<2) }
        encoder.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 3)
        encoder.endEncoding()
        buffer.commit()
        buffer.waitUntilCompleted()
        #expect(buffer.status == .completed, "\(String(describing: buffer.error))")
        return target
    }

    /// The light look's still background, a pattern in code colours that only takes the lights (``AmbientPattern``), is the picture the
    /// background's own function draws, with the palette's colours and a game's.
    @Test(arguments: [BackgroundKind.contour, .nebula, .plasma, .lava, .caustics, .bokeh, .orbit, .tide, .silk], [true, false])
    func theRecolouredPatternIsTheBackground(_ kind: BackgroundKind, dark: Bool) throws {
        let style = BackgroundStyle(kind)
        // In the light theme Tide and Silk do not come apart into three lights
        guard AmbientPattern.share(style, dark: dark) != nil else {
            #expect(!dark && (kind == .tide || kind == .silk))
            return
        }
        let start = Date(timeIntervalSinceReferenceDate: 0), date = start.addingTimeInterval(AmbientMetalBackground.stillTime / 0.96)
        for game in [nil, GameColors(hues: [10, 200, 300], saturations: [0.5, 0.8, 1])] {
            func background(still: Bool) -> AmbientMetalBackground {
                let tints = BackdropTintClock()
                _ = tints.settle(target: game, baseTarget: 0.12)
                return AmbientMetalBackground(colors: DelosColors(palette: .delos, dark: dark), style: style, gameColors: game, pending: false,
                                              heroActive: true, slow: false, start: start, tints: tints, still: still)
            }
            let drawn = try metal(background(still: true), date: date), before = try metal(background(still: false), date: date)
            let apart = zip(drawn, before).map { abs(Int($0) - Int($1)) }
            // Tide's nearest wave is a little lighter than its light can be (55 % of 50, `Backdrop.kt · drawTide(coded)`)
            let levels = kind == .tide ? 9 : 6
            let far = Double(apart.count { $0 > levels }) / Double(apart.count), mean = Double(apart.reduce(0, +)) / Double(apart.count)
            #expect(far < 0.01 && mean < 1.5, "\(kind) dark \(dark): \(far * 100) % of the values differ by more than \(levels) levels, \(mean) on average, \(apart.max() ?? 0) at most")
        }
    }

    @Test(arguments: [BackgroundKind.aurora, .tide, .silk], [true, false])
    func metalDrawsWhatTheCanvasDrew(_ kind: BackgroundKind, dark: Bool) throws {
        let colors = DelosColors(palette: .delos, dark: dark)
        let start = Date(timeIntervalSinceReferenceDate: 0), date = start.addingTimeInterval(37)
        let (unit, size) = BackgroundParams.canvas(for: Self.size)
        let drawn = try metal(AmbientMetalBackground(
            colors: colors, style: BackgroundStyle(kind), gameColors: nil, pending: false, heroActive: false, slow: false, start: start,
            tints: BackdropTintClock()), date: date)
        let before = try canvas(kind, BackgroundParams(colors: colors, canvas: size, t: 37 * 0.96), unit: unit)
        let apart = zip(drawn, before).map { abs(Int($0) - Int($1)) }
        let far = Double(apart.count { $0 > 4 }) / Double(apart.count), mean = Double(apart.reduce(0, +)) / Double(apart.count)
        #expect(far < 0.002 && mean < 1, "\(kind) dark \(dark): \(far * 100) % of the values differ by more than 4 levels, \(mean) on average, \(apart.max() ?? 0) at most")
    }

    /// Nebula and Bokeh are drawn at half the width and height and scaled up linearly, as Core Animation does it
    /// (``AmbientMetalBackground/canvasShare``): the same picture as at the whole size. The
    /// thin rims of Bokeh's circles differ most: 11 of 255 levels here, 7 at 1920 x 1080, 5 at 2752 x 1548; Nebula 1 to 2.
    @Test(arguments: [BackgroundKind.nebula, .bokeh], [true, false])
    func halfTheSizeLooksTheSame(_ kind: BackgroundKind, dark: Bool) throws {
        let start = Date(timeIntervalSinceReferenceDate: 0), date = start.addingTimeInterval(37)
        let inputs = AmbientMetalBackground(colors: DelosColors(palette: .delos, dark: dark), style: BackgroundStyle(kind), gameColors: nil,
                                            pending: false, heroActive: false, slow: false, start: start, tints: BackdropTintClock())
        #expect(inputs.canvasShare == 2)
        func drawn(share: Double) throws -> (bytes: [UInt8], width: Int, height: Int) {
            let (name, uniforms) = try #require(AmbientRenderer.uniforms(inputs, size: Self.size, scale: Self.scale / share, date: date))
            let target = try render(name, uniforms, share: share)
            var bytes = [UInt8](repeating: 0, count: target.width * target.height * 4)
            target.getBytes(&bytes, bytesPerRow: target.width * 4, from: MTLRegionMake2D(0, 0, target.width, target.height), mipmapLevel: 0)
            return (bytes, target.width, target.height)
        }
        let whole = try drawn(share: 1), half = try drawn(share: inputs.canvasShare)
        var most = 0.0
        for y in 0..<whole.height {
            let v = min(max((Double(y) + 0.5) / 2 - 0.5, 0), Double(half.height - 1)), y0 = Int(v), y1 = min(y0 + 1, half.height - 1), fy = v - Double(y0)
            for x in 0..<whole.width {
                let u = min(max((Double(x) + 0.5) / 2 - 0.5, 0), Double(half.width - 1)), x0 = Int(u), x1 = min(x0 + 1, half.width - 1), fx = u - Double(x0)
                for c in 0..<3 {
                    func at(_ x: Int, _ y: Int) -> Double { Double(half.bytes[(y * half.width + x) * 4 + c]) }
                    let value = (at(x0, y0) * (1 - fx) + at(x1, y0) * fx) * (1 - fy) + (at(x0, y1) * (1 - fx) + at(x1, y1) * fx) * fy
                    most = max(most, abs(value - Double(whole.bytes[(y * whole.width + x) * 4 + c])))
                }
            }
        }
        #expect(most <= (kind == .bokeh ? 12 : 2), "\(kind) dark \(dark): \(most) levels at most")
    }

    /// The most a Metal draw takes without a buffer of its own.
    @Test func theUniformsFitASetBytes() throws {
        for kind in BackgroundKind.allCases where kind != .still {
            let (_, values) = try #require(AmbientRenderer.uniforms(AmbientMetalBackground(
                colors: DelosColors(palette: .delos, dark: true), style: BackgroundStyle(kind), gameColors: nil, pending: false, heroActive: false,
                slow: false, start: .now, tints: BackdropTintClock()), size: Self.size, scale: 1, date: .now))
            #expect(values.count * MemoryLayout<Float>.stride <= 4096)
        }
    }

    /// Two of the layer's three drawables may be on their way; a third is not asked for, it would hold the main thread.
    @Test func aBusyGPUIsNotWaitedFor() {
        var queue = AmbientQueue()
        var drawn: [Double] = []
        func tick(_ now: Double) {
            guard queue.mayDraw(at: now) else { return }
            queue.drew(at: now)
            drawn.append(now)
        }
        for now in [0, 0.016, 0.033] { tick(now) }
        #expect(drawn == [0, 0.016])
        queue.finished()
        for now in [0.05, 0.066] { tick(now) }
        #expect(drawn == [0, 0.016, 0.05])
        // An end that never comes does not stop the background for good
        tick(0.05 + AmbientQueue.patience + 0.01)
        #expect(drawn.count == 4)
    }
}
#endif
