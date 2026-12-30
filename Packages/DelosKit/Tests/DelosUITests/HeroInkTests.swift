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

    private func picture(_ id: String, _ gray: Double) throws -> GameArt {
        let context = try #require(CGContext(data: nil, width: 1920, height: 620, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(),
                                             bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        context.setFillColor(red: gray, green: gray, blue: gray, alpha: 1)
        context.fill(CGRect(x: 0, y: 0, width: 1920, height: 620))
        return GameArt(id: id, hue: 0, icon: "", image: context.makeImage())
    }

    @Test func theSignsTurnDarkOverABrightPictureAndBackOverADarkOne() async throws {
        let fx = ShellFixture(), seen = Seen(), size = CGSize(width: 1920, height: 1080), text = DelosColors(palette: .delos, dark: true).text
        var appearance = Appearance()
        (appearance.heroBackground, appearance.heroOpacity) = (true, 100)
        let bright = try picture("bright", 0.9), dark = try picture("dark", 0.1), art = fx.homeArt, area = HeroArea.of(stageWidth: size.width, stageHeight: size.height)
        for one in [bright, dark] { _ = await art.background(one, blur: 10, area: area) }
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
        for one in [bright, dark] { _ = await art.background(one, blur: 10, area: area) }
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
    }
}
#endif
