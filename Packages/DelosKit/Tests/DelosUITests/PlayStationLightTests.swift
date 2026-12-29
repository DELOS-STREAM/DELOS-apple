import DelosData
import SwiftUI
import Testing
@testable import DelosUI

/// The PlayStation side in the player's theme (PlatformSideTest.kt, ReadableColorsTest.kt and PsVeilSceneTest.kt of DELOS for Android).
@MainActor @Suite struct PlayStationLightTests {
    private let light = DelosColors.playStation(dark: false), dark = DelosColors.playStation(dark: true)

    @Test func theSideHasADarkAndALightPalette() {
        #expect(dark.dark && !light.dark && !light.materialYou)
        #expect(light.baseHue == 212 && light.accentHue == 212 && light.accent2Hue == 41 && light.accent3Hue == 216)
        // The approved values read as they are: the readability pass changes none of them
        #expect(light.text2 == hsl(216, 36, 29) && light.text3 == hsl(214, 24, 40))
        #expect(light.accentText == hsl(212, 100, 38) && light.accent2Text == RGBA(red: 0x5D / 255, green: 0x44 / 255, blue: 0x0E / 255) && light.accent3Text == light.accent3)
        #expect(light.onAccent == .white && light.onAccent2 == .white && light.onAccent3 == .white)
    }

    /// What the light PlayStation theme added is nothing in any other: the dark side and the PC side look as they did.
    @Test func everyOtherThemeKeepsItsLook() {
        let others = [dark] + Palette.allCases.flatMap { [DelosColors(palette: $0, dark: true), DelosColors(palette: $0, dark: false)] }
        for c in others {
            // The dark side's warning alone is orange, beside its gold
            #expect(c.status == (c == dark ? StatusInks(warn: dark.status.warn) : StatusInks()) && c.status.online == .onlineGreen)
            #expect(c.offEdge.alpha == 0 && c.restShadow.alpha == 0)
            #expect(c.track == c.surface3)
            #expect(c.pillLine(light: true) == c.line && c.pillLine(light: false) == c.line)
        }
        #expect(light.pillLine(light: false) == light.line)
        #expect(light.pillLine(light: true) == light.text.opacity(0.26))
    }

    /// Texts of states read; the online dot and the edge of a control that is off hold what a mark needs.
    @Test func theLightSidesStatesRead() {
        func ratio(_ color: RGBA, _ under: RGBA) -> Double { Legibility.contrast(Legibility.luminance(color), Legibility.luminance(under)) }
        for under in [light.bg, light.bg2, light.surface.over(light.bg), light.surface3.over(light.bg)] {
            for text in [light.status.warn, light.status.bad, light.status.high, light.status.over, light.text2, light.text3] {
                #expect(ratio(text, under) >= Legibility.minContrast, "\(text)")
            }
            for mark in [light.status.online, light.offEdge, light.accent] { #expect(ratio(mark, under) >= Legibility.minMark, "\(mark)") }
        }
    }

    /// The theme fades on each side by itself: changing the side is at once.
    @Test func changingTheSideFadesNothing() {
        let pc = DelosColors(palette: .delos, dark: false)
        let targets = PlatformSide.allCases.map { $0 == .pc ? pc : light }
        var fade = ThemeFade(targets: targets, side: .playStation)
        #expect(fade.shown(.playStation) == light && fade.shown(.pc) == pc)
        var half = light.tokens - dark.tokens
        half.scale(by: 0.5)
        fade.animatableData = ColorTokens(values: targets.indices.flatMap { ($0 == 0 ? pc.tokens : dark.tokens + half).values })
        #expect(abs(fade.shown(.playStation).status.online.green - (light.status.online.green + dark.status.online.green) / 2) < 1e-9)
        #expect(!fade.shown(.playStation).dark)
    }

    #if os(macOS)
    /// The prototype's picture at one moment, as its page drew it: 32 x 18 points of 1920 x 1080.
    private struct Moment {
        let seconds: Double
        let colors: [Int]
    }

    private static let moments: [Moment] = {
        // Read from the sources: with resources of its own the tests' `Bundle.module` would hide the interface's, whose shaders they draw
        let url = URL(filePath: #filePath).deletingLastPathComponent().appending(path: "Fixtures/ps-veil-prototype.txt")
        return try! String(contentsOf: url, encoding: .utf8).split(separator: "\n").filter { !$0.hasPrefix("#") }.map { line in
            let parts = line.split(separator: " ")
            return Moment(seconds: Double(parts[0])!, colors: parts.dropFirst().map { Int($0, radix: 16)! })
        }
    }()

    private static let points = (0..<32 * 18).map { (x: 32 + $0 % 32 * 60, y: 32 + $0 / 32 * 60) }

    private func colors(_ view: some View) throws -> [Int] {
        let pixels = try picture(view)
        return Self.points.map { pixels[$0.y * 1920 + $0.x] }
    }

    private func picture(_ view: some View) throws -> [Int] {
        let renderer = ImageRenderer(content: view.frame(width: 1920, height: 1080))
        renderer.scale = 1
        let image = try #require(renderer.cgImage)
        var bytes = [UInt8](repeating: 0, count: 1920 * 1080 * 4)
        let context = try #require(CGContext(data: &bytes, width: 1920, height: 1080, bitsPerComponent: 8, bytesPerRow: 1920 * 4,
                                             space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        context.draw(image, in: CGRect(x: 0, y: 0, width: 1920, height: 1080))
        return stride(from: 0, to: bytes.count, by: 4).map { at in
            Int(bytes[at]) << 16 | Int(bytes[at + 1]) << 8 | Int(bytes[at + 2])
        }
    }

    private func expectPrototype(_ moment: Moment, _ found: [Int], at points: [Int] = Array(0..<32 * 18)) {
        let apart = points.map { i in [16, 8, 0].map { abs((moment.colors[i] >> $0 & 0xFF) - (found[i] >> $0 & 0xFF)) } }
        let mean = Double(apart.joined().reduce(0, +)) / Double(apart.count * 3), visible = apart.count { $0.contains { $0 > 3 } }
        #expect(mean < 0.6 && visible <= 5, "\(moment.seconds) s: mean \(mean), \(visible) points visibly off")
    }

    @Test func theVeilIsThePrototypesPicture() throws {
        #expect(Self.moments.count == 3)
        for moment in Self.moments { expectPrototype(moment, try colors(PlayStationVeil(time: moment.seconds))) }
    }

    /// A text on the veil itself has no shadow of its letters and no stronger colour: it reads on the ground, and only the veil's fine
    /// lines, thinner than a letter, come closer to it than a mark may.
    @Test func textsReadOnTheVeilItself() {
        for moment in Self.moments {
            let under = moment.colors.map { c in
                Legibility.luminance(RGBA(red: Double(c >> 16) / 255, green: Double(c >> 8 & 0xFF) / 255, blue: Double(c & 0xFF) / 255))
            }.sorted()
            for text in [light.text, light.text2, light.text3] {
                let ink = Legibility.luminance(text)
                #expect(Legibility.contrast(ink, under[under.count / 2]) >= Legibility.minContrast, "\(moment.seconds) s")
                #expect(Legibility.contrast(ink, under[under.count / 50]) >= Legibility.minMark, "\(moment.seconds) s")
            }
        }
    }

    /// Reduced motion shows the veil still and without its dust. Compared inside the vignette, which darkens the corners alone.
    @Test func reducedMotionShowsOneStillPicture() throws {
        let still = try colors(PlayStationBackground(dark: false).environment(\.reducedMotion, true))
        let inside = Self.points.indices.filter { i in
            hypot((Double(Self.points[i].x) - 960) / (1920 * 1.2), (Double(Self.points[i].y) - 432) / (1080 * 0.9)) < 0.55
        }
        #expect(inside.count > 200)
        expectPrototype(try #require(Self.moments.first { $0.seconds == 0 }), still, at: inside)
    }

    /// The light dust stands on the veil as ink: it is opaque only as far as it is bright, and never dark.
    @Test func theLightDustIsLaidOverTheVeil() throws {
        let population = PlayStationDustPopulation(width: 1920, height: 1080), renderer = PlayStationDustRenderer(population)
        let dusty = try colors(ZStack { PlayStationVeil(time: 0); Canvas { context, _ in renderer.draw(in: &context, time: 0, light: true) } })
        let clean = try #require(Self.moments.first { $0.seconds == 0 }).colors
        func green(_ all: [Int]) -> Double { Double(all.map { $0 >> 8 & 0xFF }.reduce(0, +)) / Double(all.count) }
        #expect(dusty != clean)
        #expect(abs(green(dusty) - green(clean)) < 8, "\(green(dusty)) and \(green(clean))")
    }

    /// The second colour of the side is in the dust too, among the white and the blue, on the navy and on the pale veil (`PsDustTest.kt`).
    @Test func aPartOfTheDustIsGoldInBothThemes() throws {
        let renderer = PlayStationDustRenderer(PlayStationDustPopulation(width: 1920, height: 1080))
        for light in [false, true] {
            let ground = light ? RGBA(red: 0xDC / 255, green: 0xEB / 255, blue: 0xFA / 255) : RGBA(red: 0, green: 0x0A / 255, blue: 0x20 / 255)
            let pixels = try picture(ZStack { ground.color; Canvas { context, _ in renderer.draw(in: &context, time: 0, light: light) } })
            let gold = pixels.count { $0 >> 16 > ($0 >> 8 & 0xFF) + 10 && $0 >> 8 & 0xFF > ($0 & 0xFF) + 10 }
            let blue = pixels.count { $0 & 0xFF > ($0 >> 16) + 60 }
            #expect(gold > 160 && blue > 160, "light \(light): gold \(gold), blue \(blue)")
        }
    }

    /// The first line is blue, the second gold, on both grounds (`PsVeilPainterTest.kt`).
    @Test(arguments: [true, false]) func theSecondLineIsGold(dark: Bool) throws {
        let pixels = try picture(PlayStationBackground(dark: dark).environment(\.reducedMotion, true))
        func line(_ x: Int, _ i: Double) -> Int { Int(1080 * (0.58 + i * 0.16) + sin(Double(x) * 0.0026 + i * 2.1) * 104 + sin(Double(x) * 0.0055) * 32) }
        for x in stride(from: 700, through: 1220, by: 80) where abs(line(x, 0) - line(x, 1)) > 24 {
            func near(_ i: Double, _ test: (Int, Int, Int) -> Bool) -> Bool {
                (-4...4).contains { d in
                    let c = pixels[(line(x, i) + d) * 1920 + x]
                    return test(c >> 16, c >> 8 & 0xFF, c & 0xFF)
                }
            }
            #expect(near(0) { r, g, b in b > g + 5 && g > r + 25 }, "blue at \(x)")
            #expect(near(1) { r, g, b in r > g + 15 && g > b + 40 }, "gold at \(x)")
        }
    }

    /// The settings rows' icons at rest are the gold at .62 of itself (`ReadableColorsTest.kt`).
    @Test func theLightSidesRestingIconsRead() {
        for under in [light.bg, light.bg2, light.surface.over(light.bg), light.surface2.over(light.bg), light.surface3.over(light.bg)] {
            let icon = light.accent2Text.opacity(0.62).over(under)
            #expect(Legibility.contrast(Legibility.luminance(icon), Legibility.luminance(under)) >= Legibility.minMark)
        }
    }

    /// The Hide key of the full keyboard is a tint of its own on every palette, and a blue here (`KeyboardPalette.kt`).
    @Test func theSideHasNoViolet() {
        #expect(KeyboardPalette(dark).hide == hsl(220, 28, 18) && KeyboardPalette(light).hide == hsl(222, 40, 92))
        let delos = DelosColors(palette: .delos, dark: true)
        #expect(KeyboardPalette(delos).hide == hsl(delos.accent3Hue + 30, 28, 18))
    }

    /// The shadow of small glass lies under its lower edge, outside its shape.
    @Test func theRestShadowLiesOutsideTheGlass() throws {
        let measures = StillShadowPicture.Measures(size: CGSize(width: 220, height: 220), corner: nil, color: .black, radius: 13, y: 10, under: 0, scale: 1, spread: -18)
        let picture = try #require(StillShadowPicture.draw(measures))
        let room = Int(StillShadowRoom.points(radius: 13, y: 10)), side = picture.width
        var bytes = [UInt8](repeating: 0, count: side * side * 4)
        let context = try #require(CGContext(data: &bytes, width: side, height: side, bitsPerComponent: 8, bytesPerRow: side * 4,
                                             space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        context.draw(picture, in: CGRect(x: 0, y: 0, width: side, height: side))
        func alpha(_ x: Int, _ y: Int) -> Int { Int(bytes[((room + y) * side + room + x) * 4 + 3]) }
        #expect(alpha(110, 110) == 0 && alpha(110, 210) == 0)
        #expect(alpha(110, 223) > 20 && alpha(110, 223) > alpha(110, -3) + 15, "below \(alpha(110, 223)), above \(alpha(110, -3))")
    }

    /// A found console's state is whole in every language: a third line where it needs one (DELOS for Android's 73f7151b2).
    @Test func aSentenceUnderACircleTakesAThirdLine() async {
        let long = "Modo de reposo · enciéndela para vincular"
        func height(_ sentence: Bool) async -> Double {
            var height = 0.0
            let host = ScreenHost(size: CGSize(width: 1920, height: 1080)) {
                CircleItemText(label: "PS5", meta: long, metaDot: .onlineGreen, sentence: sentence, width: 170)
                    .frame(width: 170).fixedSize(horizontal: false, vertical: true)
                    .onGeometryChange(for: Double.self) { $0.size.height } action: { height = $0 }
            }
            await host.until { height > 0 }
            return height
        }
        let whole = await height(true), cut = await height(false)
        #expect(whole > cut + 15, "\(whole) and \(cut)")
    }
    #endif
}
