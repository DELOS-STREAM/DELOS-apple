#if os(macOS)
import CoreGraphics
import DelosData
import Metal
import QuartzCore
import SwiftUI
import Testing
@testable import DelosUI

/// The covers' dissolve as bands of pictures blurred before (``DissolveSlices``), composited by Core Animation, is what the shader draws
/// (`delosEdgeDissolve`), under the row's fade as both are seen.
@MainActor @Suite struct DissolveSlicesTests {
    private static let cover = CGSize(width: 130, height: 196), viewport = 320.0, height = 260.0

    /// A cover like a player's: a picture with fine and large shapes, a badge with a text, round corners.
    private struct Cover: View {
        let hue: Double

        var body: some View {
            ZStack(alignment: .topLeading) {
                LinearGradient(colors: [hsl(hue, 80, 60).color, hsl(hue + 50, 70, 18).color], startPoint: .topLeading, endPoint: .bottomTrailing)
                Circle().fill(.white.opacity(0.5)).frame(width: 90).offset(x: 34, y: 60)
                VStack(alignment: .leading, spacing: 4) {
                    Text("STARFALL").font(.system(size: 22, weight: .black))
                    Text("Definitive Edition").font(.system(size: 9))
                }
                .foregroundStyle(.white).padding(10).frame(maxHeight: .infinity, alignment: .bottom)
                Text("Running").font(.system(size: 9, weight: .semibold)).foregroundStyle(.white).padding(.horizontal, 7).padding(.vertical, 3)
                    .background(Capsule().fill(Color(.sRGB, red: 0.05, green: 0.08, blue: 0.16, opacity: 0.55))).padding(8)
            }
            .frame(width: DissolveSlicesTests.cover.width, height: DissolveSlicesTests.cover.height)
            .clipShape(RoundedRectangle(cornerRadius: 11))
        }
    }

    private func image(_ view: some View, scale: Double) throws -> CGImage {
        let renderer = ImageRenderer(content: view)
        renderer.scale = scale
        return try #require(renderer.cgImage)
    }

    /// The row as it is seen: what it shows under its fade, over a plain color.
    private func seen(_ row: some View, fade: FadeDissolve) -> some View {
        ZStack(alignment: .topLeading) { row }
            .frame(width: Self.viewport, height: Self.height, alignment: .topLeading)
            // The row is one layer under its mask, as a scroll view is
            .compositingGroup()
            .modifier(EdgeFadeMask(hiddenStart: fade.start.solid, hiddenEnd: fade.end.solid, axis: .horizontal, start: fade.start, end: fade.end, dissolve: false))
            .background(Color(.sRGB, red: 0.06, green: 0.1, blue: 0.2))
    }

    /// Core Animation's own picture of [layer], drawn as the render server would.
    private func composited(_ layer: CALayer, scale: Double) throws -> CGImage {
        let width = Int(Self.viewport * scale), height = Int(Self.height * scale)
        let target = try MetalPicture.target(width: width, height: height, format: .bgra8Unorm), queue = try #require(MetalPicture.device?.makeCommandQueue())
        let root = CALayer(), stage = CALayer()
        root.frame = CGRect(x: 0, y: 0, width: width, height: height)
        stage.anchorPoint = .zero
        stage.bounds = CGRect(x: 0, y: 0, width: Self.viewport, height: Self.height)
        // Its y points down and its pictures stand upright, as in a view
        stage.isGeometryFlipped = true
        stage.transform = CATransform3DMakeScale(scale, scale, 1)
        root.addSublayer(stage)
        stage.addSublayer(layer)
        let renderer = CARenderer(mtlTexture: target, options: [kCARendererMetalCommandQueue: queue, kCARendererColorSpace: CGColorSpace(name: CGColorSpace.sRGB)!])
        renderer.layer = root
        renderer.bounds = root.bounds
        CATransaction.flush()
        renderer.beginFrame(atTime: CACurrentMediaTime(), timeStamp: nil)
        renderer.addUpdate(renderer.bounds)
        renderer.render()
        renderer.endFrame()
        let buffer = try #require(queue.makeCommandBuffer())
        buffer.commit()
        buffer.waitUntilCompleted()
        let drawn = MetalPicture.bytes(target), row = width * 4
        // Core Animation's first row is the lowest one
        return try MetalPicture.image((0..<height).reversed().flatMap { drawn[($0 * row)..<(($0 + 1) * row)] }, width: width)
    }

    @Test(arguments: [8.0, 16.0], [2.0, 3.0]) func theBandsLookLikeTheShader(strength: Double, scale: Double) async throws {
        // Points per stage pixel of an iPhone: 120 and 260 stage pixels of fade
        let unit = 0.43
        let fade = FadeDissolve(axis: .horizontal, start: FadeEdge(solid: 120 * unit), end: FadeEdge(solid: 260 * unit, clear: 20 * unit),
                                strengthStart: 1, strengthEnd: 1, sigma: strength * unit)
        var apart: [Int] = []
        // On whole pixels, where a scroll view shows its content
        for (round, offset) in [-60.0, -17.0, 9.0].enumerated() {
            let places = (0..<3).map { offset + Double($0) * (Self.cover.width + 20) }, top = 32.0
            let shader = seen(ForEach(Array(places.enumerated()), id: \.offset) { index, from in
                let passes = fade.passes(length: Self.viewport, origin: 26 - from, pixel: 1 / scale) { from + Self.cover.width + 26 > $0.drawFrom && from - 26 < $0.drawTo }
                Cover(hue: 200 + Double(index) * 90).padding(26).visualEffect { effect, _ in effect.dissolved(passes) }.padding(-26).offset(x: from, y: top)
            }, fade: fade)
            let row = CALayer()
            var held: [DissolveSlices] = []
            for (index, from) in places.enumerated() {
                let picture = try image(Cover(hue: 200 + Double(index) * 90), scale: scale)
                let taken = TakenPictures(), slices = DissolveSlices()
                taken.take(index, picture)
                let pictures = try #require(taken.pictures(index))
                // Near an end of its row: what other tests make does not push its blurs out
                #expect(taken.show(near: true, upTo: fade.sigma * scale))
                await pictures.finish()
                #expect(!pictures.blurred.isEmpty)
                slices.pictures = pictures
                slices.show(.init(fade: fade, from: from, length: Self.viewport, width: Self.cover.width, pixel: 1 / scale))
                slices.layer.position = CGPoint(x: from, y: top)
                row.addSublayer(slices.layer)
                held.append(slices)
            }
            let bands = try composited(row, scale: scale)
            let drawn = try MetalPicture.bytes(image(seen(Image(decorative: bands, scale: scale), fade: fade), scale: scale))
            let before = try MetalPicture.bytes(image(shader, scale: scale))
            let difference = zip(before, drawn).map { abs(Int($0) - Int($1)) }
            if let folder = ProcessInfo.processInfo.environment["DELOS_BACKDROP_PICTURES"] {
                try MetalPicture.save(before, drawn, difference, width: Int(Self.viewport * scale), to: URL(filePath: folder), name: "dissolve \(Int(strength)) \(Int(scale))x \(round)")
            }
            // Where the strips are
            let width = Int(Self.viewport * scale)
            apart += difference.enumerated().filter { at, _ in
                let x = Double(at / 4 % width) / scale
                return x < fade.start.solid || x > Self.viewport - fade.end.solid
            }.map(\.element)
        }
        let mean = Double(apart.reduce(0, +)) / Double(apart.count), close = Double(apart.count { $0 < 6 }) / Double(apart.count)
        #expect(mean < 1 && close >= 0.999, "\(mean) levels apart on average, \(close * 100) % below 6, \(apart.max() ?? 0) at most")
    }

    /// A cover whose art plays rests in a strip as the shader shows it: in its tone, its badge over the art.
    @Test(arguments: [8.0, 16.0]) func artAtRestLooksLikeTheShader(strength: Double) async throws {
        let scale = 3.0, unit = 0.43, from = -60.0, tone = CoverTone.of(focused: false, menuOpen: false)
        let fade = FadeDissolve(axis: .horizontal, start: FadeEdge(solid: 120 * unit), end: FadeEdge(solid: 260 * unit), strengthStart: 1, strengthEnd: 1, sigma: strength * unit)
        let shape = RoundedRectangle(cornerRadius: 11), plate = hsl(300, 50, 40)
        let art = LinearGradient(colors: [hsl(20, 80, 60).color, hsl(200, 70, 18).color], startPoint: .topLeading, endPoint: .bottomTrailing)
            .overlay { Circle().fill(.white).frame(width: 90) }
        let badge = Text("Running").font(.system(size: 14, weight: .bold)).foregroundStyle(.white).padding(8)
            .background(Capsule().fill(.black.opacity(0.5)))
        func sized(_ view: some View) -> some View { view.frame(width: Self.cover.width, height: Self.cover.height) }
        let whole = sized(ZStack {
            shape.fill(plate.color)
            art.clipShape(shape).saturation(tone.saturation).colorMultiply(Color(white: tone.brightness))
            badge
        })
        let passes = fade.passes(length: Self.viewport, origin: 26 - from, pixel: 1 / scale) { from + Self.cover.width + 26 > $0.drawFrom && from - 26 < $0.drawTo }
        // One picture for the effect, as the painted one is
        let shader = seen(whole.compositingGroup().padding(26).visualEffect { effect, _ in effect.dissolved(passes) }.padding(-26).offset(x: from, y: 32), fade: fade)

        let pictures = DissolvePictures(try image(sized(shape.fill(.red)), scale: scale), over: try image(sized(badge), scale: scale)), slices = DissolveSlices()
        slices.pictures = pictures
        slices.show(.init(fade: fade, from: from, length: Self.viewport, width: Self.cover.width, pixel: 1 / scale))
        slices.layer.position = CGPoint(x: from, y: 32)
        let strips = try #require(slices.strips)
        #expect(strips.start != nil && strips.end == nil)
        let painter = try #require(ArtPainter(cover: pictures.sharp.image, over: pictures.over,
                                              tone: ArtTone(saturation: tone.saturation, brightness: tone.brightness, plate: plate)))
        let painted = await painter.paint(try image(sized(art), scale: scale), strips: strips)
        #expect(painted?.strip != nil)
        slices.show(art: painted)
        let drawn = try MetalPicture.bytes(image(seen(Image(decorative: composited(slices.layer, scale: scale), scale: scale), fade: fade), scale: scale))
        let before = try MetalPicture.bytes(image(shader, scale: scale))
        let apart = zip(before, drawn).map { abs(Int($0) - Int($1)) }
        let close = Double(apart.count { $0 < 6 }) / Double(apart.count)
        #expect(close >= 0.999, "\(close * 100) % below 6, \(apart.max() ?? 0) at most")
    }

    private let fade = FadeDissolve(axis: .horizontal, start: FadeEdge(solid: 50), end: FadeEdge(solid: 110, clear: 10), strengthStart: 1, strengthEnd: 1, sigma: 5)

    /// The bands of a wide cover leave no gap between them and grow in blur towards both edges, and they stand still while the cover moves.
    @Test func theBandsStandStillInTheViewport() {
        let levels = DissolveLevels.upTo(5 * 3)
        func slices(_ from: Double) -> [DissolveSlices.Slice] {
            DissolveSlices.slices(.init(fade: fade, from: from, length: 400, width: 600, pixel: 1.0 / 3), levels: levels, margin: 20)
        }
        let all = slices(-100)
        #expect(zip(all, all.dropFirst()).allSatisfy { abs($0.to - $1.from) < 1e-9 })
        #expect(all.first?.from == 0 && abs((all.last?.to ?? 0) - 390) < 1e-9)
        let sharp = all.firstIndex { $0.level == nil }!
        #expect(all[..<sharp].compactMap(\.level) == all[..<sharp].compactMap(\.level).sorted(by: >))
        #expect(all[(sharp + 1)...].compactMap(\.level) == all[(sharp + 1)...].compactMap(\.level).sorted())
        #expect(slices(-101.3) == all)
    }

    /// A cover clear of the strips is its sharp picture alone; without a fade too.
    @Test func aCoverBetweenTheStripsIsSharp() {
        let levels = DissolveLevels.upTo(15)
        for fade in [fade, nil] {
            let slices = DissolveSlices.slices(.init(fade: fade, from: 120, length: 400, width: 100, pixel: 0.5), levels: levels, margin: 20)
            #expect(slices == [.init(from: 120, to: 220, level: nil)])
        }
    }

    /// A cover without its blurs passes the strips whole, as its sharp picture: nothing of it ends where the blur would begin.
    @Test func aCoverWithoutBlursIsWhole() {
        for from in [-100.0, -500, 250] {
            let slices = DissolveSlices.slices(.init(fade: fade, from: from, length: 400, width: 600, pixel: 1.0 / 3), levels: [], margin: 0)
            #expect(slices == [.init(from: from, to: from + 600, level: nil)])
        }
    }

    /// The studio keeps nothing of a cover that has gone.
    @Test func aCoverThatHasGoneLeavesNoPictures() async throws {
        let taken = TakenPictures(), image = try #require(Bitmap(width: 60, height: 90)?.image())
        taken.take("a", image)
        await taken.make(upTo: 15)
        weak let pictures = taken.pictures("a")
        #expect(pictures?.blurred.isEmpty == false)
        taken.forget()
        #expect(pictures == nil && taken.pictures("a") == nil)
    }

    /// On a screen of another scale the cover has no picture until one is taken for it.
    @Test func aPictureIsOfOneScale() throws {
        let look = DissolveLook(key: "a", plain: true) { EmptyView() }, taken = TakenPictures(), key = try #require(look.key(at: 2))
        taken.take(key, Bitmap(width: 4, height: 4)?.image())
        #expect(taken.pictures(look.key(at: 2)) != nil && taken.pictures(look.key(at: 1)) == nil)
        #expect(DissolveLook(key: nil, plain: true) { EmptyView() }.key(at: 2) == nil)
    }

    @Test func aLookWithoutItsPictureHasNone() throws {
        let taken = TakenPictures(), image = try #require(Bitmap(width: 4, height: 4)?.image())
        #expect(taken.pictures("a") == nil)
        taken.take("a", image)
        #expect(taken.pictures("a") != nil && taken.pictures("b") == nil && taken.pictures(nil) == nil)
    }
}
#endif
