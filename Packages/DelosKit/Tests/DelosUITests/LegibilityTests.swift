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

    @Test func theGridAveragesTheDrawnBackgroundOverTheThemeColorUnderIt() {
        let w = 48, h = 24
        let pixels = (0..<(w * h)).map { $0 % w < w / 2 ? UInt32(0xFFFF_FFFF) : 0 }
        let luma = HeroLuma(argb: pixels, width: w, height: h)
        #expect(abs(luma.over(left: 0, top: 0, right: 0.5, bottom: 1, under: 0, opacity: 1) - 1) < 0.01)
        #expect(abs(luma.over(left: 0.5, top: 0, right: 1, bottom: 1, under: 0.02, opacity: 1) - 0.02) < 0.01)
        #expect(abs(luma.over(left: 0, top: 0, right: 0.5, bottom: 1, under: 0.02, opacity: 0.8) - (0.8 + 0.2 * 0.02)) < 0.01)
    }
}
