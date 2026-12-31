#if os(macOS)
import CoreGraphics
import DelosData
import SwiftUI
import Testing
@testable import DelosUI

/// The status bar's signs on the game picture follow the picture that is shown (`HeroInk.kt`).
@MainActor
@Suite struct HeroInkTests {
    private final class Seen { var text = RGBA.white }

    private struct Probe: View {
        let seen: Seen
        @Environment(\.delosColors) private var colors
        var body: some View {
            let _ = seen.text = colors.text
            Color.clear
        }
    }

    /// A picture of one grey, or of two side by side.
    private func picture(_ id: String, _ gray: Double, right: Double? = nil) throws -> GameArt {
        let context = try #require(CGContext(data: nil, width: 1920, height: 620, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(),
                                             bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        context.setFillColor(red: gray, green: gray, blue: gray, alpha: 1)
        context.fill(CGRect(x: 0, y: 0, width: 1920, height: 620))
        if let right {
            context.setFillColor(red: right, green: right, blue: right, alpha: 1)
            context.fill(CGRect(x: 960, y: 0, width: 960, height: 620))
        }
        return GameArt(id: id, hue: 0, icon: "", image: context.makeImage())
    }

    @Test func theSignsTurnDarkOverABrightPictureAndBackOverADarkOne() async throws {
        let fx = ShellFixture(), seen = Seen(), size = CGSize(width: 1920, height: 1080), text = DelosColors(palette: .delos, dark: true).text
        var appearance = Appearance()
        (appearance.heroBackground, appearance.heroOpacity) = (true, 100)
        let bright = try picture("bright", 0.9), dark = try picture("dark", 0.1), art = fx.homeArt, area = HeroArea.of(stageWidth: size.width, stageHeight: size.height)
        for one in [bright, dark] { _ = await art.background(one, blur: 10, area: area, behindTexts: true) }
        art.hero = bright
        let host = ScreenHost(size: size) {
            fx.environment(Probe(seen: seen).modifier(HeroInk(place: CGRect(x: 1500, y: 26, width: 340, height: 52)))).environment(\.standsOnHero, true).environment(\.heroLook, HeroLook(appearance))
        }
        #expect(await host.until { Legibility.luminance(seen.text) < 0.1 }, "\(seen.text)")
        art.hero = dark
        #expect(await host.until { seen.text == text })
        art.hero = bright
        #expect(await host.until { seen.text != text })
        art.hero = nil
        #expect(await host.until { seen.text == text }, "no picture, the theme's own")
        art.hero = bright
        #expect(await host.until { seen.text != text })
        art.hero = GameArt(id: "plain", hue: 0, icon: "", image: nil)
        #expect(await host.until { seen.text == text }, "a game without a picture has nothing to be judged by")
    }

    /// Game info's page brings a darker copy of the picture: what the theme's ink cannot (dark) or can (light) hold at its top is the other way round below.
    @Test(arguments: [true, false]) func theInkFollowsThePictureThatGameInfoDarkens(dark: Bool) async throws {
        let fx = ShellFixture(), seen = Seen(), size = CGSize(width: 1920, height: 1080), art = fx.homeArt, area = HeroArea.of(stageWidth: size.width, stageHeight: size.height)
        let colors = DelosColors(palette: .delos, dark: dark)
        var appearance = Appearance()
        (appearance.heroBackground, appearance.heroOpacity) = (true, 100)
        let haze = try picture("haze", dark ? 0.66 : 0.5), sky = try picture("sky", 1)
        for one in [haze, sky] { _ = await art.background(one, blur: 10, area: area, behindTexts: true) }
        art.hero = haze
        let host = ScreenHost(size: size) {
            fx.environment(Probe(seen: seen).modifier(HeroInk(place: CGRect(x: 1500, y: 26, width: 340, height: 52))).environment(\.delosColors, colors))
                .environment(\.standsOnHero, true).environment(\.heroLook, HeroLook(appearance)).environment(\.reducedMotion, true)
        }
        func own() -> Bool { seen.text == colors.text }
        #expect(await host.until { own() != dark }, "at the top: \(seen.text)")
        art.overviewScroll = OverviewMotion.deepBlurScroll
        #expect(await host.until { own() == dark }, "scrolled: \(seen.text)")
        art.overviewScroll = 0
        #expect(await host.until { own() != dark })
        guard dark else { return }
        art.hero = sky
        art.overviewScroll = OverviewMotion.deepBlurScroll
        #expect(await host.until { !own() })
        #expect(await !host.until { own() }, "a white sky stays bright when darkened")
    }

    /// The status bar's own signs, on the side of the picture where they stand.
    @Test func theStatusBarIsJudgedByThePictureBehindIt() async throws {
        let fx = ShellFixture(), size = CGSize(width: 1920, height: 1080), art = fx.homeArt, area = HeroArea.of(stageWidth: size.width, stageHeight: size.height)
        var appearance = Appearance()
        (appearance.heroBackground, appearance.heroOpacity) = (true, 100)
        let bright = try picture("sky on the right", 0.1, right: 0.9), dark = try picture("sky on the left", 0.9, right: 0.1)
        for one in [bright, dark] { _ = await art.background(one, blur: 10, area: area, behindTexts: true) }
        art.hero = bright
        let host = ScreenHost(size: size) {
            fx.environment(TopBar(brand: false, clock: .h24).modifier(ZoomedBar()).frame(maxHeight: .infinity, alignment: .top)).environment(\.standsOnHero, true).environment(\.heroLook, HeroLook(appearance))
                .environment(\.reducedMotion, true)
        }
        /// The brightest solid pixel of the clock.
        func clock() -> Double {
            guard let image = host.drawn() else { return -1 }
            var most = -1.0
            for y in 20..<90 { for x in 1500..<1900 { if let color = image.colorAt(x: x, y: y), color.alphaComponent > 0.9 { most = max(most, color.redComponent) } } }
            return most
        }
        #expect(await host.until { (0..<0.4).contains(clock()) }, "\(clock())")
        art.hero = dark
        #expect(await host.until { clock() > 0.8 }, "\(clock())")
    }

    /// App settings' banner and Game info render the same game in another crop and blur: the texts on Home go by what Home shows.
    @Test func onlyThePictureBehindTheTextsIsMeasured() async throws {
        let art = ShellFixture().homeArt, game = try picture("game", 0.9), home = HeroArea.of(stageWidth: 1440, stageHeight: 1080), other = HeroArea.of(stageWidth: 1920, stageHeight: 1080)
        _ = await art.background(game, blur: 10, area: home, behindTexts: true)
        let shown = try #require(art.heroLumas["game"])
        _ = await art.background(game, blur: 40, area: other)
        #expect(art.heroLumas["game"] == shown)
        _ = await art.background(game, blur: 0, area: home, behindTexts: true)
        #expect(art.heroLumas["game"] != shown, "Home's own blur has changed")
        _ = await art.background(game, blur: 10, area: home, behindTexts: true)
        #expect(art.heroLumas["game"] == shown, "a render that was kept brings its measurement along")
    }

    /// A window made larger and at once small again: the large picture comes last, and nobody waits for it any more.
    @Test func aPictureThatIsNoLongerWantedIsNotMeasured() async throws {
        let art = ShellFixture().homeArt, game = try picture("game", 0.1, right: 0.9), now = HeroArea.of(stageWidth: 1920, stageHeight: 1080)
        _ = await art.background(game, blur: 10, area: now, behindTexts: true)
        let shown = try #require(art.heroLumas["game"])
        let large = Task { await art.background(game, blur: 0, area: HeroArea.of(stageWidth: 1440, stageHeight: 1080), behindTexts: true) }
        await Task.yield()
        large.cancel()
        _ = await art.background(game, blur: 10, area: now, behindTexts: true)
        #expect(await large.value == nil && art.heroLumas["game"] == shown)
    }

    @Test func onlyTheLastPicturesKeepTheirMeasurement() async throws {
        let art = ShellFixture().homeArt, area = HeroArea.of(stageWidth: 1920, stageHeight: 1080)
        for n in 0..<HomeArt.lumasKept { _ = await art.background(try picture("\(n)", 0.5), blur: 10, area: area, behindTexts: true) }
        _ = await art.background(try picture("0", 0.5), blur: 10, area: area, behindTexts: true)
        _ = await art.background(try picture("new", 0.5), blur: 10, area: area, behindTexts: true)
        #expect(art.heroLumas.count == HomeArt.lumasKept && art.heroLumas["new"] != nil && art.heroLumas["0"] != nil && art.heroLumas["1"] == nil)
    }

    @Test func aMemoryWarningTakesTheKeptPictures() async throws {
        let center = NotificationCenter(), art = HomeArt(artwork: ShellFixture().homeArt.artwork, center: center)
        let area = HeroArea.of(stageWidth: 1920, stageHeight: 1080), game = try picture("game", 0.5)
        _ = await art.background(game, blur: 10, area: area)
        #expect(art.cachedBackground(game, blur: 10, area: area) != nil)
        center.post(name: MemoryWarning.name, object: nil)
        #expect(art.cachedBackground(game, blur: 10, area: area) == nil)
    }

    /// A tag in a layer that is drawn for a fade is no glass: a dark plate there keeps its light words over a bright picture.
    @Test func aFlatTagIsMeasuredAsItIsDrawn() {
        let behind = RGBA(red: 0.7, green: 0.6, blue: 0.7), tint = RGBA(red: 0.1, green: 0.1, blue: 0.15, alpha: 0.6)
        #expect(GlassShare.shown(behind, tint: tint, share: nil, flat: true) == tint.over(behind))
        if #available(macOS 26, *) { #expect(GlassShare.shown(behind, tint: tint, share: 1, flat: false) == tint.over(GlassShare.clear(behind))) }
    }

    private final class Tag { var ink = RGBA.white, rim = RGBA.white }

    @Test func aTagsWordsAndItsRimTurnOverABrightPictureAndNowhereElse() async throws {
        let fx = ShellFixture(), size = CGSize(width: 1920, height: 1080), art = fx.homeArt, area = HeroArea.of(stageWidth: size.width, stageHeight: size.height)
        let words = hsl(200, 60, 85), line = hsl(200, 60, 55, 0.5), seen = Tag(), bare = Tag()
        var appearance = Appearance()
        (appearance.heroBackground, appearance.heroOpacity) = (true, 100)
        let bright = try picture("bright", 0.95), dark = try picture("dark", 0.1)
        for one in [bright, dark] { _ = await art.background(one, blur: 10, area: area, behindTexts: true) }
        art.hero = bright
        func tag(_ into: Tag) -> some View {
            TagInk(words: words, rim: line, glass: .white.opacity(0.06)) { ink, rim in
                let _ = (into.ink, into.rim) = (ink, rim)
                Color.clear.frame(width: 200, height: 40)
            }
        }
        let host = ScreenHost(size: size) {
            fx.environment(VStack { tag(seen).environment(\.tagGround, .home); tag(bare) }.frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topTrailing))
                .environment(\.heroLook, HeroLook(appearance))
        }
        #expect(await host.until { Legibility.luminance(seen.ink) < 0.15 && seen.rim == seen.ink.opacity(0.32) }, "\(seen.ink) \(seen.rim)")
        #expect(bare.ink == words && bare.rim == line, "on something else a tag keeps its colors")
        art.hero = dark
        #expect(await host.until { seen.ink == words && seen.rim == line })
        art.hero = bright
        #expect(await host.until { seen.ink != words })
        art.hero = GameArt(id: bright.id, hue: 0, icon: "", image: nil)
        #expect(await host.until { seen.ink == words && seen.rim == line }, "the game lost its picture")
    }
}
#endif
