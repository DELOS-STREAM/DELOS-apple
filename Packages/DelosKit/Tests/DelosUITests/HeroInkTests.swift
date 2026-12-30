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
}
#endif
