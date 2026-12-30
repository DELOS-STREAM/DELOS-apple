import Testing
@testable import DelosUI

/// LegibilityTest.kt: the grey labels over a game background stay legible.
@Suite struct LegibilityTests {
    private let dim = RGBA(red: 0x8B / 255, green: 0x93 / 255, blue: 0xA5 / 255)
    private let strong = RGBA(red: 0xF2 / 255, green: 0xF4 / 255, blue: 0xF8 / 255)

    @Test func aDimLabelOverADarkBackgroundStaysAsItIs() {
        #expect(Legibility.toward(dim, strong, background: 0.01) == dim)
    }

    @Test func overABrightBackgroundItMovesJustFarEnoughToRead() {
        let background = 0.12
        #expect(Legibility.contrast(Legibility.luminance(dim), background) < Legibility.minContrast)
        let legible = Legibility.toward(dim, strong, background: background)
        #expect(Legibility.contrast(Legibility.luminance(legible), background) >= Legibility.minContrast - 0.01)
        #expect(legible != strong)
    }

    @Test func whenEvenTheStrongColorCannotReachItTheStrongOneIsUsed() {
        #expect(Legibility.toward(dim, strong, background: 0.6) == strong)
    }

    // MARK: Signs on the game picture itself (HeroInkTest.kt)

    private let sky = RGBA(red: 0xBD / 255, green: 0xC0 / 255, blue: 0xB4 / 255)

    @Test func whiteGivesWayOnlyWhereItMelts() {
        #expect(Legibility.givesWay(.white, background: Legibility.luminance(sky), other: false))
        #expect(!Legibility.givesWay(.white, background: Legibility.luminance(RGBA(red: 0x2A / 255, green: 0x44 / 255, blue: 0x58 / 255)), other: false))
        // Between the two limits it stays what it is
        let between = 1.05 / 3.2 - 0.05
        #expect(!Legibility.givesWay(.white, background: between, other: false) && Legibility.givesWay(.white, background: between, other: true))
        #expect(Legibility.givesWay(RGBA(red: 0x10 / 255, green: 0x18 / 255, blue: 0x28 / 255), background: 0.02, other: false), "a light theme's dark ink over a dark picture")
    }

    @Test func theOtherInkReadsAndKeepsAHintOfThePicture() {
        let blue = RGBA(red: 0x80 / 255, green: 0xD0 / 255, blue: 1)
        for picture in [sky, RGBA(red: 1, green: 0xC0 / 255, blue: 0x40 / 255), blue, .white, RGBA(red: 0x9A / 255, green: 0xA0 / 255, blue: 0x8F / 255)] {
            let behind = Legibility.luminance(picture)
            guard Legibility.givesWay(.white, background: behind, other: false) else { continue }
            let ink = Legibility.otherInk(picture, background: behind, dark: true)
            #expect(Legibility.contrast(Legibility.luminance(ink), behind) >= Legibility.minContrast)
            #expect(ink.hslParts.saturation <= 35 && ink != .black, "never colorful, never black")
        }
        #expect(abs(blue.hslParts.hue - Legibility.otherInk(blue, background: 0.56, dark: true).hslParts.hue) < 4, "the picture's hue")
    }

    @Test func thePictureIsMeasuredWhereTheSignsStand() throws {
        // Dark on the left, a bright sky on the right, nothing at the bottom
        let w = 48, h = 24
        let luma = HeroLuma(argb: (0..<(w * h)).map { $0 / w >= 12 ? 0 : $0 % w < 24 ? 0xFF10_1820 : 0xFFBD_C0B4 }, width: w, height: h)
        let right = try #require(luma.color(left: 0.5, top: 0, right: 1, bottom: 0.5))
        #expect(abs(right.red - sky.red) < 0.01 && abs(right.green - sky.green) < 0.01 && abs(right.blue - sky.blue) < 0.01)
        #expect(abs(luma.over(left: 0.5, top: 0, right: 1, bottom: 0.5, under: 0, opacity: 1) - Legibility.luminance(sky)) < 0.01)
        #expect(luma.color(left: 0, top: 0.5, right: 1, bottom: 1) == nil)
    }

    /// Every tint a tag may have, over every grey: its words read, in both themes.
    @Test func aTagsWordsReadOverEveryPicture() {
        for dark in [true, false] {
            for hue in stride(from: 0.0, to: 360, by: 45) {
                let words = dark ? hsl(hue, 56, 80, 0.9) : hsl(hue, 56, 26, 0.92)
                for level in 0...10 {
                    let v = Double(level) / 10, behind = Legibility.luminance(RGBA(red: v, green: v, blue: v))
                    for other in [false, true] {
                        let ink = Legibility.readable(words, background: behind, dark: dark, other: other).ink
                        #expect(ink == words || Legibility.contrast(Legibility.luminance(ink), behind) >= Legibility.minContrast, "\(dark) \(hue) \(level)")
                    }
                }
            }
        }
        let words = hsl(20, 56, 80)
        #expect(Legibility.readable(words, background: 0.02, dark: true, other: false) == (words, false), "over a dark picture nothing changes")
    }

    /// The system's clear glass as it was measured (ground, glass).
    @Test func clearGlassIsAsMeasured() {
        let measured: [(RGBA, RGBA)] = [
            (.black, RGBA(red: 0.125, green: 0.125, blue: 0.125)), (RGBA(red: 0.533, green: 0.533, blue: 0.533), RGBA(red: 0.635, green: 0.635, blue: 0.635)),
            (RGBA(red: 0.867, green: 0.867, blue: 0.867), RGBA(red: 0.953, green: 0.953, blue: 0.953)), (.white, .white),
            (RGBA(red: 0.898, green: 0.098, blue: 0.098), RGBA(red: 1, green: 0.2, blue: 0.2)), (RGBA(red: 0.098, green: 0.898, blue: 0.098), RGBA(red: 0.157, green: 1, blue: 0.157)),
            (RGBA(red: 0.098, green: 0.4, blue: 0.4), RGBA(red: 0.192, green: 0.514, blue: 0.514)), (RGBA(red: 0.251, green: 0.098, blue: 0.4), RGBA(red: 0.376, green: 0.212, blue: 0.533)),
        ]
        for (ground, glass) in measured {
            let shown = GlassShare.clear(ground)
            #expect(max(abs(shown.red - glass.red), abs(shown.green - glass.green), abs(shown.blue - glass.blue)) < 0.012, "\(ground)")
        }
    }

    /// The fades over the background are counted as they are drawn.
    @Test @MainActor func theFadesLieOverThePicturesEdges() {
        #expect(abs(HeroFade.share(0, 0.1, duo: false) - 0.9) < 1e-9 && HeroFade.share(0.38, 0.42, duo: false) == 0 && abs(HeroFade.share(0.8, 1, duo: false) - 0.9) < 1e-9)
        #expect(abs(HeroFade.share(0.19, 0.2, duo: false) - 0.45) < 1e-9 && abs(HeroFade.share(0.3, 0.2, duo: true) - 0.54) < 1e-9)
        #expect(OverviewBackdrop.share(0, 0.1, height: 1080, duo: nil, dark: true) == 0, "clear down to 140 px")
        #expect(abs(OverviewBackdrop.share(0, 0.3, height: 1080, duo: nil, dark: true) - OverviewMotion.shade * 0.7) < 1e-9)
    }

    @Test func theGridAveragesTheDrawnBackgroundOverTheThemeColorUnderIt() {
        let w = 48, h = 24
        let pixels = (0..<(w * h)).map { $0 % w < w / 2 ? UInt32(0xFFFF_FFFF) : 0 }
        let luma = HeroLuma(argb: pixels, width: w, height: h)
        #expect(abs(luma.over(left: 0, top: 0, right: 0.5, bottom: 1, under: 0, opacity: 1) - 1) < 0.01)
        #expect(abs(luma.over(left: 0.5, top: 0, right: 1, bottom: 1, under: 0.02, opacity: 1) - 0.02) < 0.01)
        #expect(abs(luma.over(left: 0, top: 0, right: 0.5, bottom: 1, under: 0.02, opacity: 0.8) - (0.8 + 0.2 * 0.02)) < 0.01)
    }
}
