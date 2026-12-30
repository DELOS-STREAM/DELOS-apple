import DelosData
import Testing
@testable import DelosUI

/// The contrast of every text token in every palette, both themes, the system color's hues and the PlayStation theme (WCAG 2: 4.5:1 for
/// text): on the theme's surfaces, on the accent fills, on the scrim and over the stream's video (`ReadableColorsTest.kt`). A new palette or
/// formula that breaks one of them fails here.
struct ReadableColorsTests {
    /// Every set of colors the app can draw in, by name.
    private static let themes: [(name: String, colors: DelosColors)] = [true, false].flatMap { dark in
        Palette.allCases.map { ("\($0) dark=\(dark)", DelosColors(palette: $0, dark: dark)) }
            + stride(from: 0.0, to: 360, by: 5).map { (hue: Double) in ("system \(hue) dark=\(dark)", DelosColors(palette: .delos, dark: dark, materialYou: true, systemHue: hue)) }
    } + [true, false].map { ("PlayStation dark=\($0)", .playStation(dark: $0)) }

    private func ratio(_ text: RGBA, _ under: RGBA) -> Double { Legibility.contrast(Legibility.luminance(text), Legibility.luminance(under)) }

    private func expectReads(_ name: String, _ text: RGBA, on under: RGBA) {
        let ratio = ratio(text, under)
        #expect(ratio >= Legibility.minContrast - 0.001, "\(name): \(ratio)")
    }

    private func texts(_ c: DelosColors) -> [(String, RGBA)] {
        [("text", c.text), ("text2", c.text2), ("text3", c.text3), ("accentText", c.accentText), ("accent2Text", c.accent2Text), ("accent3Text", c.accent3Text)]
    }

    @Test func everyTextReadsOnEverySurface() {
        for (name, c) in Self.themes {
            let surfaces = [("bg", c.bg), ("bg2", c.bg2), ("surface", c.surface.over(c.bg)), ("surface2", c.surface2.over(c.bg)), ("surface3", c.surface3.over(c.bg))]
            for (what, text) in texts(c) { for (place, surface) in surfaces { expectReads("\(name) \(what) on \(place)", text, on: surface) } }
        }
    }

    @Test func whatSitsOnAnAccentFillReads() {
        for (name, c) in Self.themes {
            expectReads("\(name) onAccent", c.onAccent, on: c.accent)
            expectReads("\(name) onAccent3", c.onAccent3, on: c.accent3)
            // The mark of a tick box and the knob of a switch lie on the gradient from the fill to the gradient's end: 3:1 for a shape
            for fill in [c.fill, c.gradientEnd] { #expect(ratio(c.onAccent2, fill) >= Legibility.minMark, "\(name) onAccent2") }
        }
    }

    /// A gradient from the main colour ends in the second one; only the PlayStation side's would mix blue and gold, and ends in a blue.
    @Test func onlyPlayStationsGradientsEndElsewhereThanInTheSecondColour() {
        for dark in [true, false] {
            let playStation = DelosColors.playStation(dark: dark)
            #expect(playStation.gradientEnd != playStation.accent2 && playStation.gradientEnd.blue > playStation.gradientEnd.red)
            #expect(playStation.progress == playStation.gradientEnd)
            for palette in Palette.allCases {
                let colors = DelosColors(palette: palette, dark: dark)
                #expect(colors.gradientEnd == colors.accent2 && colors.progress == colors.accent2)
            }
        }
    }

    /// The keys of both keyboards: the stream's (dark) and the app's own text fields' (the theme's).
    @Test func theKeysOfTheKeyboardsRead() {
        for (name, c) in Self.themes {
            let p = KeyboardPalette(c)
            for key in [p.key, p.quiet] { for (what, text) in [("text", p.text), ("text2", p.text2)] { expectReads("\(name) \(what)", text, on: key) } }
            expectReads("\(name) focus", p.onFocus, on: p.focus)
            expectReads("\(name) latched", p.onLatched, on: p.latched)
            expectReads("\(name) pressed", p.onPressed, on: p.pressed)
            expectReads("\(name) popup", p.onPopup, on: p.popup)
        }
    }

    @Test func textOnTheScrimReads() {
        for (name, c) in Self.themes { for (what, text) in texts(c.onScrim) { for bg in [c.bg, c.bg2] { expectReads("\(name) \(what)", text, on: c.scrim.over(bg)) } } }
    }

    /// The DELOS palette's buttons, and every color that read before, are the design's own.
    @Test func aColorThatReadsIsNotChanged() {
        for dark in [true, false] {
            let c = DelosColors(palette: .delos, dark: dark)
            #expect(c.onAccent == hsl(40, dark ? 55 : 60, 12))
            #expect(c.text2 == (dark ? hsl(222, 16, 76) : hsl(222, 18, 32)))
        }
        let dark = DelosColors(palette: .delos, dark: true)
        #expect(dark.accentText == dark.accent && dark.accent2Text == dark.accent2)
        // The purple button of the light theme that was near black on purple (a player, 2026-12-24)
        #expect(DelosColors(palette: .dusk, dark: false).onAccent == .white)
    }

    /// The brightest and the darkest picture under the statistics' plate and the stream menu's gradient.
    @Test func textOverTheVideoReadsOnAnyPicture() {
        for (name, c) in Self.themes where c.dark {
            let over = c.overVideo
            #expect(over.dark && over.accent == c.accent)
            for picture in [RGBA.white, .black] {
                for (what, text) in texts(over) { expectReads("\(name) \(what)", text, on: over.bg.opacity(DelosColors.overVideoPlate).over(picture)) }
            }
        }
        for (what, text) in texts(.playStationStats) { expectReads("PlayStation statistics \(what)", text, on: DelosColors.playStationStats.bg.opacity(DelosColors.overVideoPlate).over(.white)) }
    }

    /// Game info's header and Home's info row in the light theme follow the game background under them; the dark theme keeps its colors.
    @Test func theLightHeadersTextFollowsTheGameBackground() {
        let stage = TestPanels.odin.stage()
        let gray = HeroLuma(argb: Array(repeating: 0xFF9A_8A8A, count: 240 * 144), width: 240, height: 144)
        for palette in Palette.allCases {
            let light = DelosColors(palette: palette, dark: false), dark = DelosColors(palette: palette, dark: true)
            for luma in [gray, nil] {
                let over = Legibility.header(light, stage: stage, opacity: 0.6, hero: true, luma: luma)
                let under = 0.6 * (luma == nil ? 0.2 : Legibility.luminance(RGBA(red: 0x9A / 255, green: 0x8A / 255, blue: 0x8A / 255))) + 0.4 * Legibility.luminance(light.bg)
                for text in [over.text2, over.text3, over.accentText] { #expect(Legibility.contrast(Legibility.luminance(text), under) >= Legibility.minContrast - 0.02, "\(palette)") }
                #expect(Legibility.header(dark, stage: stage, opacity: 0.6, hero: true, luma: luma) == dark)
            }
            #expect(Legibility.header(light, stage: stage, opacity: 0.6, hero: false, luma: nil) == light)
        }
    }
}
