import DelosData
import Foundation
import Testing
@testable import DelosUI

/// Expected values from Python's colorsys.hls_to_rgb, an independent implementation of the same CSS formula.
@Suite struct ColorsTests {
    @Test(arguments: [
        (222.0, 38.0, 7.0, 0.043400, 0.059360, 0.096600),
        (40, 95, 62, 0.981000, 0.740333, 0.259000),
        (190, 85, 62, 0.297000, 0.835333, 0.943000),
        (335, 85, 68, 0.952000, 0.408000, 0.634667),
        (-30, 50, 50, 0.750000, 0.250000, 0.500000),
        (400, 120, -5, 0, 0, 0),
    ])
    func hslMatchesTheCSSFormula(h: Double, s: Double, l: Double, r: Double, g: Double, b: Double) {
        let c = hsl(h, s, l)
        #expect(abs(c.red - r) < 1e-5 && abs(c.green - g) < 1e-5 && abs(c.blue - b) < 1e-5, "\(h) \(s) \(l) → \(c)")
    }

    @Test func everyStoredPaletteNameHasItsPalette() {
        #expect(Set(PaletteName.allCases.map(\.rawValue)) == Set(Palette.allCases.map(\.rawValue)))
        #expect(Palette(.graphite) == .graphite)
    }

    @Test func alphaIsClamped() {
        #expect(hsl(0, 0, 0, 1.4).alpha == 1)
        #expect(hsl(0, 0, 0, -1).alpha == 0)
    }

    @Test func darkDelosTokensFollowTheAndroidFormulas() {
        let c = DelosColors(palette: .delos, dark: true)
        #expect(c.bg == hsl(222, 38, 7))
        #expect(c.accent == hsl(40, 95, 62))
        #expect(c.accent2 == hsl(190, 85, 62))
        #expect(c.accent3 == hsl(335, 85, 68))
        // Text saturation is capped by the palette's background saturation (38): 30 stays 30
        #expect(c.text == hsl(222, 30, 96))
        #expect(c.onAccent3 == c.onAccent)
        #expect(c.accentText == c.accent && c.text2 == hsl(222, 16, 76))
    }

    @Test func mutedPalettesKeepSurfacesAlmostNeutral() {
        // Graphite's background saturation is 7: surfaces drop to the floor of 2, text is capped at 7
        let c = DelosColors(palette: .graphite, dark: true)
        #expect(c.surface == hsl(220, 2, 14, 0.72))
        #expect(c.text == hsl(220, 7, 96))
        #expect(c.accent == hsl(205, 70, 70))
    }

    @Test func lightThemeShiftsTheMainHue() {
        let c = DelosColors(palette: .delos, dark: false)
        #expect(c.accent == hsl(34, 92, 52))
        #expect(c.onAccent3 == RGBA(red: 1, green: 1, blue: 1))
    }

    /// A context menu's destructive row (Quit app) reads on the menu's card, WCAG AA (4.5:1), in every palette and both themes
    /// (PaletteColorsTest of DELOS for Android): the card's surface at the one glass share over the menu's scrim over the
    /// theme's background (the light card measured #BFC0CE on the iPad, this model #C0C4CD), and the regular glass as measured
    /// behind the row on the iPad (dark #414F47, which the model leaves darker; light #BFC0CE).
    @Test(arguments: Palette.allCases, [true, false])
    func menuDangerReadsOnItsSurface(palette: Palette, dark: Bool) {
        func over(_ top: RGBA, _ below: RGBA) -> RGBA {
            RGBA(red: top.red * top.alpha + below.red * (1 - top.alpha), green: top.green * top.alpha + below.green * (1 - top.alpha),
                 blue: top.blue * top.alpha + below.blue * (1 - top.alpha))
        }
        func luminance(_ c: RGBA) -> Double {
            func linear(_ v: Double) -> Double { v <= 0.04045 ? v / 12.92 : pow((v + 0.055) / 1.055, 2.4) }
            return 0.2126 * linear(c.red) + 0.7152 * linear(c.green) + 0.0722 * linear(c.blue)
        }
        let c = DelosColors(palette: palette, dark: dark)
        let measured = dark ? RGBA(red: 0x41 / 255, green: 0x4F / 255, blue: 0x47 / 255) : RGBA(red: 0xBF / 255, green: 0xC0 / 255, blue: 0xCE / 255)
        let cards = [c.surface, c.surface2, c.surface3].map { over($0.opacity($0.alpha * GlassShare.tint), over(c.scrim, c.bg)) } + [measured]
        for card in cards {
            let a = luminance(c.menuDanger), b = luminance(card)
            #expect((max(a, b) + 0.05) / (min(a, b) + 0.05) >= 4.5, "\(palette) dark=\(dark) on \(card)")
        }
    }

    @Test func hueInterpolationTakesTheShortWay() {
        #expect(abs(lerpHue(350, 10, 0.5) - 0) < 1e-9)
        #expect(abs(lerpHue(10, 350, 0.25) - 5) < 1e-9)
    }
}
