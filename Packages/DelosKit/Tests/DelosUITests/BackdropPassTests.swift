#if os(macOS)
import CoreGraphics
import DelosData
import Foundation
import ImageIO
import Metal
import SwiftUI
import Testing
import UniformTypeIdentifiers
@testable import DelosUI

/// The backdrop's one pass (``AmbientRenderer/encode(_:size:scale:into:_:at:)``) is the picture SwiftUI's five layers made before it: the same
/// pictures, composited by those views (``Before``, the old code) and by the pass, and compared.
@MainActor @Suite struct BackdropPassTests {
    private static let size = CGSize(width: 640, height: 360)
    private static let stage = Stage(size: size)
    private static let area = HeroArea.of(stageWidth: stage.width, stageHeight: stage.height)
    /// 2026, at the start of a turn of the tilt.
    private static let epoch = Date(timeIntervalSinceReferenceDate: 25 * 32_000_000)

    @Test(arguments: [true, false], [BackgroundKind.contour, .aurora, .still])
    func aStillGameBackground(dark: Bool, kind: BackgroundKind) async throws {
        for turn in [0, 0.3, 0.65] {
            try await compare("\(kind) dark \(dark) turn \(turn)", dark: dark, kind: kind, turn: turn, games: [(game(0, blur: 24), 1)])
        }
    }

    @Test(arguments: [true, false]) func oneGameOnItsWayToTheNext(dark: Bool) async throws {
        try await compare("cross-fade dark \(dark)", dark: dark, turn: 0.15, games: [(game(0, blur: 24), 1), (game(1, blur: 24), 0.35)])
        // Three pictures at once, as with quick steps
        try await compare("two cross-fades dark \(dark)", dark: dark, turn: 0.4, games: [(game(0, blur: 24), 1), (game(1, blur: 24), 0.5), (game(2, blur: 24), 0.36)])
    }

    /// Without a blur the picture has hard edges; on an iPhone's screen, three pixels a point, it is scaled up as any other.
    @Test(arguments: [true, false]) func anUnblurredGameBackgroundAndReducedMotion(dark: Bool) async throws {
        try await compare("unblurred dark \(dark)", dark: dark, turn: 0.8, games: [(game(0, blur: 0), 1)], scale: 3)
        try await compare("reduced motion dark \(dark)", dark: dark, turn: nil, games: [(game(0, blur: 24), 1)])
    }

    @Test(arguments: [true, false]) func theFadeOfTheDuo(dark: Bool) async throws {
        try await compare("Duo dark \(dark)", dark: dark, turn: 0.5, duo: true, games: [(game(0, blur: 24), 1)])
    }

    @Test(arguments: [true, false]) func noGameBackground(dark: Bool) async throws {
        try await compare("none dark \(dark)", dark: dark, turn: 0, games: [])
    }

    /// A game without an image: unblurred, as it lies on the screen, never tilted; also on the way to one with an image.
    @Test(arguments: [true, false]) func thePlaceholder(dark: Bool) async throws {
        let image = try #require(await placeholder(210).image(scale: 1))
        try await compare("placeholder dark \(dark)", dark: dark, turn: 0.2, games: [(image, 1)], covers: [0])
        try await compare("from a placeholder dark \(dark)", dark: dark, turn: 0.2, games: [(image, 1), (game(1, blur: 24), 0.4)], covers: [0])
    }

    private func placeholder(_ hue: Double) -> HeroPlaceholder {
        let area = CGSize(width: Self.stage.px(Self.area.width), height: Self.stage.px(Self.area.height))
        return HeroPlaceholder(hue: hue, hue2: hue + 40, icon: Symbols.sportsEsports, size: Self.size, area: area, unit: Self.stage.scale)
    }

    /// Core Graphics draws the placeholder as SwiftUI does a cover's, and never larger than it needs to be.
    @Test(arguments: [210.0, 20]) func thePlaceholderIsTheCoversArt(hue: Double) async throws {
        DelosFonts.register()
        let glyph = HeroPlaceholder.glyph
        let renderer = ImageRenderer(content: Color.clear
            .overlay {
                PlaceholderArt(hue: hue, hue2: hue + 40, icon: Symbols.sportsEsports, glyphSize: glyph.size, glyphRight: glyph.right, glyphTop: glyph.top, glyphAlpha: glyph.alpha)
                    .frame(width: Self.stage.px(Self.area.width), height: Self.stage.px(Self.area.height))
            }
            .mask {
                LinearGradient(stops: [.init(color: .black, location: 0), .init(color: .black, location: 0.3), .init(color: .clear, location: 0.95)],
                               startPoint: .topTrailing, endPoint: .bottomLeading)
            }
            .clipped().frame(width: Self.size.width, height: Self.size.height).environment(\.stage, Self.stage))
        renderer.scale = 2
        let before = try MetalPicture.bytes(#require(renderer.cgImage)), drawn = try MetalPicture.bytes(#require(await placeholder(hue).image(scale: 2)))
        let apart = zip(before, drawn).map { abs(Int($0) - Int($1)) }
        if let folder = ProcessInfo.processInfo.environment["DELOS_BACKDROP_PICTURES"] {
            try MetalPicture.save(before, drawn, apart, width: Int(Self.size.width * 2), to: URL(filePath: folder), name: "placeholder art \(Int(hue))")
        }
        let mean = Double(apart.reduce(0, +)) / Double(apart.count), far = Double(apart.count { $0 > 3 }) / Double(apart.count)
        // More only on the icon's edge, which SwiftUI sets on whole pixels
        #expect(before.count == drawn.count && mean < 1 && far < 0.006, "\(mean) levels apart on average, \(far * 100) % by more than 3, \(apart.max() ?? 0) at most")
        let large = try #require(await placeholder(hue).image(scale: 6))
        #expect(large.width == Int(HeroPlaceholder.most) && large.height == 1080)
    }

    /// A GPU of the family Apple2 (Apple TV HD) knows no array of textures: the pipeline could not be made there.
    @Test func theGameBackgroundsNeedNoArrayOfTextures() throws {
        let device = try #require(MetalPicture.device), library = try device.makeDefaultLibrary(bundle: .module)
        let descriptor = MTLRenderPipelineDescriptor()
        descriptor.vertexFunction = library.makeFunction(name: "delosHeroVertex")
        descriptor.fragmentFunction = library.makeFunction(name: "delosHero")
        descriptor.colorAttachments[0].pixelFormat = .bgra8Unorm
        var reflection: MTLRenderPipelineReflection?
        _ = try device.makeRenderPipelineState(descriptor: descriptor, options: .bindingInfo, reflection: &reflection)
        let textures = try #require(reflection).fragmentBindings.compactMap { $0 as? any MTLTextureBinding }
        #expect(textures.count == HeroScene.most * 3 && textures.allSatisfy { $0.arrayLength <= 1 })
    }

    /// The animated game background over its still one: on its way in, then with two passes at the loop's end.
    @Test(arguments: [true, false]) func anAnimatedGameBackground(dark: Bool) async throws {
        let (blur, area) = (24, Self.area)
        let still = try #require(source(0)), data = try animation(frames: 10, milliseconds: 200)
        let frames = try #require(await Task.detached { HeroFrameRender(still: still, blur: blur, area: area) }.value)
        let looped = try #require(await LoopedAnimation.load(data, label: "test", maxWidth: frames.decodeWidth, render: frames.frame))
        let scene = HeroScene(), start = Self.epoch, picture = try #require(await HeroTextures.shared.picture(game(0, blur: 24)))
        scene.want("a", at: start)
        scene.show("a", picture, at: start)
        scene.play("a", looped, at: start)
        func drawn(_ date: Date, twoPasses: Bool) async throws -> HeroLoop {
            let loop = try #require(scene.games.first?.loop)
            for _ in 0..<400 where loop.drawn == nil || (twoPasses && loop.drawn?.top == nil) {
                scene.advance(to: date)
                try await Task.sleep(for: .milliseconds(5))
            }
            return loop
        }
        let arriving = start.addingTimeInterval(0.1), loop = try await drawn(arriving, twoPasses: false)
        let first = try #require(loop.drawn)
        #expect(first.top == nil)
        try await compare("live dark \(dark)", dark: dark, date: arriving, scene: scene,
                          live: (first.bottom.image, nil, 0, UnitCurve.bezier(startControlPoint: .init(x: 0.25, y: 0.1), endControlPoint: .init(x: 0.25, y: 1)).value(at: 0.1 / 0.28)),
                          games: [(picture.image, 1)])
        // The next pass is decoded before the first one's end, and begins there
        _ = try await drawn(start.addingTimeInterval(1.6), twoPasses: true)
        let begun = try #require(loop.drawn)
        #expect(begun.top != nil)
        let fading = start.addingTimeInterval(1.9)
        for _ in 0..<40 {
            scene.advance(to: fading)
            try await Task.sleep(for: .milliseconds(5))
        }
        let two = try #require(loop.drawn), top = try #require(two.top)
        #expect(two.mix > 0.2 && two.mix < 0.9)
        try await compare("two passes dark \(dark)", dark: dark, date: fading, scene: scene, live: (two.bottom.image, top.image, two.mix, 1),
                          games: [(picture.image, 1)])
    }

    /// While the game overview has zoomed and moved the layer, the vignette stays where it is on the screen.
    @Test func theVignetteStaysWhileTheLayerMoves() throws {
        let colors = DelosColors(palette: .delos, dark: true)
        var picture = BackdropPicture(bg: .white, scrim: colors.scrim)
        let rest = try pass(picture, scene: HeroScene(), at: Self.epoch)
        (picture.zoom, picture.drift) = (1.05, -12)
        let moved = try pass(picture, scene: HeroScene(), at: Self.epoch)
        let width = Int(Self.size.width), height = Int(Self.size.height)
        for (x, y) in [(20, 30), (600, 50), (450, 320), (30, 300)] {
            // Where the layer's pixel lies on the screen
            let on = ((Double(x) - Double(width) / 2) * 1.05 + Double(width) / 2, (Double(y) - Double(height) / 2) * 1.05 + Double(height) / 2 - 12)
            let (i, j) = (min(max(Int(on.0), 0), width - 1), min(max(Int(on.1), 0), height - 1))
            #expect(abs(Int(moved[(y * width + x) * 4]) - Int(rest[(j * width + i) * 4])) <= 1)
        }
    }

    // MARK: Both ways

    /// [games] with how far each is on its way in (all but the newest leave), the oldest first.
    private func compare(_ name: String, dark: Bool, kind: BackgroundKind = .contour, turn: Double?, duo: Bool = false, games: [(image: CGImage, share: Double)],
                         covers: Set<Int> = [], scale: Double = 1) async throws {
        let date = Self.epoch.addingTimeInterval((turn ?? 0) * HeroMotion.period)
        // Each game arrived when it had [share] of the cross-fade's time behind it
        let scene = HeroScene()
        if games.isEmpty { scene.want(nil, at: date) }
        for (index, game) in games.enumerated() {
            let at = index == 0 ? date.addingTimeInterval(-10) : date.addingTimeInterval(-0.9 * game.share)
            var picture = try #require(await HeroTextures.shared.picture(game.image))
            picture.covers = covers.contains(index)
            scene.want("\(index)", at: at)
            scene.show("\(index)", picture, at: at)
        }
        let curve = UnitCurve.bezier(startControlPoint: .init(x: 0.4, y: 0), endControlPoint: .init(x: 0.2, y: 1))
        let layers = games.enumerated().map { index, game in
            let here = index == 0 ? 1 : curve.value(at: game.share), gone = index + 1 < games.count ? curve.value(at: games[index + 1].share) : 0
            return (image: game.image, share: here - gone)
        }
        try await compare(name, dark: dark, kind: kind, turn: turn, date: date, duo: duo, scene: scene, games: layers, covers: covers, scale: scale)
    }

    private func compare(_ name: String, dark: Bool, kind: BackgroundKind = .contour, turn: Double? = 0, date: Date, duo: Bool = false, scene: HeroScene,
                         live: (bottom: CGImage, top: CGImage?, mix: Double, shown: Double)? = nil, games: [(image: CGImage, share: Double)],
                         covers: Set<Int> = [], scale: Double = 1) async throws {
        let colors = DelosColors(palette: .delos, dark: dark), tints = BackdropTintClock(), active = !games.isEmpty
        _ = tints.settle(target: nil, baseTarget: active ? 0.12 : 1)
        let ambient = AmbientMetalBackground(colors: colors, style: BackgroundStyle(kind), gameColors: nil, pending: false, heroActive: active, slow: false,
                                             start: date.addingTimeInterval(-37), tints: tints)
        let hero = CGSize(width: Self.stage.px(Self.area.width), height: Self.stage.px(Self.area.height))
        let picture = BackdropPicture(bg: colors.bg, scrim: colors.scrim, ambient: ambient, hero: active ? scene.games.last?.key : nil, heroOpacity: 0.7,
                                      heroSize: hero, tilts: turn != nil, duo: duo)
        let drawn = try pass(picture, scene: scene, scale: scale, at: date)
        // The animated background as its own layer had it
        let (function, uniforms) = AmbientRenderer.uniforms(ambient, size: Self.size, scale: scale, date: date)
        let layer = try MetalPicture.image(MetalPicture.render(function, uniforms, width: Int(Self.size.width * scale), height: Int(Self.size.height * scale)))
        let phase = turn == nil ? nil : HeroMotion.turn(at: date.timeIntervalSinceReferenceDate)
        let renderer = ImageRenderer(content: Before(colors: colors, games: games, covers: covers, live: live, area: hero, turn: phase, duo: duo, ambient: layer)
            .frame(width: Self.size.width, height: Self.size.height))
        renderer.scale = scale
        let before = try MetalPicture.bytes(#require(renderer.cgImage))
        let apart = zip(drawn, before).map { abs(Int($0) - Int($1)) }
        let mean = Double(apart.reduce(0, +)) / Double(apart.count), far = Double(apart.count { $0 > 3 }) / Double(apart.count)
        if let folder = ProcessInfo.processInfo.environment["DELOS_BACKDROP_PICTURES"] {
            try MetalPicture.save(before, drawn, apart, width: Int(Self.size.width * scale), to: URL(filePath: folder), name: name)
        }
        // The old layers rounded to 8 bits after every group, the pass once: single values are 4 levels apart. More only on a hard edge, where the
        // filters of Core Graphics and the GPU place the pixel a little differently
        let width = Int(Self.size.width * scale), off = apart.indices.filter { apart[$0] > 4 }
        let flat = off.filter { at in
            let near = [-8, -4, 4, 8, -width * 8, -width * 4, width * 4, width * 8].map { at + $0 }.filter(before.indices.contains)
            return near.allSatisfy { abs(Int(before[$0]) - Int(before[at])) < 8 }
        }
        #expect(mean < 1 && far < (off.isEmpty ? 0.00002 : 0.003) && flat.isEmpty,
                "\(name): \(mean) levels apart on average, \(far * 100) % of the values by more than 3, \(apart.max() ?? 0) at most, \(flat.count) not at an edge")
        #expect(stride(from: 3, to: drawn.count, by: 4).allSatisfy { drawn[$0] == 255 }, "\(name) is not opaque")
    }

    private func pass(_ picture: BackdropPicture, scene: HeroScene, scale: Double = 1, at date: Date) throws -> [UInt8] {
        let renderer = AmbientRenderer(scene: scene)
        let target = try MetalPicture.target(width: Int(Self.size.width * scale), height: Int(Self.size.height * scale), format: .bgra8Unorm)
        let buffer = try #require(MetalPicture.device?.makeCommandQueue()?.makeCommandBuffer())
        #expect(renderer.encode(picture, size: Self.size, scale: scale, into: target, buffer, at: date))
        buffer.commit()
        buffer.waitUntilCompleted()
        #expect(buffer.status == .completed, "\(String(describing: buffer.error))")
        return MetalPicture.bytes(target)
    }

    // MARK: Pictures

    /// A wide picture with hard edges and strong colors.
    private func source(_ index: Int) -> CGImage? {
        let (width, height) = (960, 310)
        guard var bitmap = Bitmap(width: width, height: height) else { return nil }
        for y in 0..<height {
            for x in 0..<width {
                let i = (y * width + x) * 4, stripe = (x / 80 + y / 60 + index) % 3
                bitmap.pixels[i] = UInt8((x * 255 / width + index * 90) % 256)
                bitmap.pixels[i + 1] = UInt8(stripe * 100)
                bitmap.pixels[i + 2] = UInt8(255 - y * 255 / height)
                bitmap.pixels[i + 3] = 255
            }
        }
        return bitmap.image()
    }

    private static var rendered: [SIMD2<Int>: CGImage] = [:]

    private func game(_ index: Int, blur: Int) -> CGImage {
        let key = SIMD2(index, blur)
        if let image = Self.rendered[key] { return image }
        let image = HeroRender.render(source(index)!, blur: blur, area: Self.area)!.image
        Self.rendered[key] = image
        return image
    }

    private func animation(frames: Int, milliseconds: Double) throws -> Data {
        let data = NSMutableData()
        let destination = try #require(CGImageDestinationCreateWithData(data, UTType.png.identifier as CFString, frames, nil))
        CGImageDestinationSetProperties(destination, [kCGImagePropertyPNGDictionary: [kCGImagePropertyAPNGLoopCount: 0]] as CFDictionary)
        for index in 0..<frames {
            let image = try #require(source(index + 1))
            CGImageDestinationAddImage(destination, image, [kCGImagePropertyPNGDictionary: [kCGImagePropertyAPNGDelayTime: milliseconds / 1000]] as CFDictionary)
        }
        #expect(CGImageDestinationFinalize(destination))
        return data as Data
    }
}

/// The backdrop as it was before the one pass: five layers, composited by SwiftUI.
private struct Before: View {
    let colors: DelosColors
    let games: [(image: CGImage, share: Double)]
    let covers: Set<Int>
    let live: (bottom: CGImage, top: CGImage?, mix: Double, shown: Double)?
    let area: CGSize
    let turn: Double?
    let duo: Bool
    let ambient: CGImage

    var body: some View {
        colors.bg.color
            .overlay {
                ZStack {
                    ForEach(Array(games.enumerated()), id: \.offset) { index, game in
                        Color.clear
                            .overlay {
                                if covers.contains(index) {
                                    Image(decorative: game.image, scale: 1).resizable()
                                } else {
                                    tilted(Image(decorative: game.image, scale: 1).resizable().interpolation(filter))
                                    if let live {
                                        tilted(ZStack {
                                            Image(decorative: live.bottom, scale: 1).resizable().interpolation(filter)
                                            if let top = live.top { Image(decorative: top, scale: 1).resizable().interpolation(filter).opacity(live.mix) }
                                        })
                                        .compositingGroup()
                                        .opacity(live.shown)
                                    }
                                }
                            }
                            .clipped()
                            .compositingGroup()
                            .opacity(game.share)
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .compositingGroup()
                .opacity(games.isEmpty ? 0 : 0.7)
            }
            .overlay { fade.opacity(games.isEmpty ? 0 : 1) }
            .overlay { Image(decorative: ambient, scale: 1).resizable().interpolation(.none).blendMode(colors.dark ? .screen : .normal) }
            .overlay { Vignette(scrim: colors.scrim.color) }
            .clipped()
    }

    /// A tilted picture was a Core Animation layer, whose filter is linear; one at rest SwiftUI's own.
    private var filter: Image.Interpolation { turn == nil ? .medium : .low }

    private func tilted(_ content: some View) -> some View {
        content.frame(width: area.width, height: area.height).modifier(Tilt(turn: turn))
    }

    private var fade: some View {
        ZStack {
            LinearGradient(stops: [.init(color: colors.bg.opacity(0).color, location: 0.42), .init(color: colors.bg.color, location: 1)], startPoint: .top, endPoint: .bottom)
            LinearGradient(stops: (duo ? [(0.0, 0.9), (0.3, 0.6), (0.51, 0.42), (0.85, 0.0)] : [(0.0, 1.0), (0.38, 0.0)]).map { .init(color: colors.bg.opacity($0.1).color, location: $0.0) },
                           startPoint: .leading, endPoint: .trailing)
        }
        .compositingGroup()
        .opacity(0.9)
    }

    private struct Tilt: GeometryEffect {
        let turn: Double?

        func effectValue(size: CGSize) -> ProjectionTransform {
            guard let turn else { return ProjectionTransform() }
            let pitch = HeroMotion.pitch(turn, reduced: false) * .pi / 180
            let yaw = HeroMotion.yaw(turn, reduced: false) * .pi / 180
            let camera = max(size.width, size.height) * HeroMotion.cameraDistanceFactor
            var perspective = CATransform3DIdentity
            perspective.m34 = -1 / camera
            var t = CATransform3DMakeTranslation(-size.width / 2, -size.height / 2, 0)
            t = CATransform3DConcat(t, CATransform3DMakeScale(HeroMotion.overscan, HeroMotion.overscan, 1))
            t = CATransform3DConcat(t, CATransform3DMakeRotation(yaw, 0, 1, 0))
            t = CATransform3DConcat(t, CATransform3DMakeRotation(pitch, 1, 0, 0))
            t = CATransform3DConcat(t, perspective)
            t = CATransform3DConcat(t, CATransform3DMakeTranslation(size.width / 2, size.height / 2, 0))
            return ProjectionTransform(t)
        }
    }
}
#endif
