import DelosData
import Testing
@testable import DelosUI

/// ``DelosColors/inPalette(_:)``: the prototypes' fixed navy surfaces follow the chosen palette (Android's PaletteNavyTest).
@Suite struct PaletteNavyTests {
    private let navy = RGBA(red: 22 / 255, green: 32 / 255, blue: 60 / 255)

    private func colors(_ palette: Palette, dark: Bool = true) -> DelosColors { DelosColors(palette: palette, dark: dark) }
    private func light(_ c: RGBA) -> Double { (max(c.red, c.green, c.blue) + min(c.red, c.green, c.blue)) / 2 }

    @Test func theDelosPaletteKeepsTheNavy() {
        #expect(colors(.delos).inPalette(navy) == navy)
        #expect(colors(.delos, dark: false).inPalette(navy) == navy)
    }

    @Test(arguments: Palette.allCases.filter { $0 != .delos })
    func anotherPaletteTurnsItAndKeepsItsLightness(_ palette: Palette) {
        let turned = colors(palette).inPalette(navy)
        #expect(abs(light(turned) - light(navy)) < 0.01)
        #expect(turned != navy)
    }

    @Test func theColourIsThePalettesOwn() {
        // Seafoam's background is a dark teal: green nearly as strong as blue
        let mint = colors(.mint).inPalette(navy)
        #expect(mint.green > mint.red && mint.blue - mint.green < 0.03)
        // Iris's is a warm brown, Graphite's nearly grey
        let iris = colors(.iris).inPalette(navy)
        #expect(iris.red > iris.blue)
        let grey = colors(.graphite).inPalette(navy)
        #expect(grey.blue - grey.red < 0.04)
    }

    @Test func theOpacityStays() {
        #expect(abs(colors(.ember).inPalette(navy.opacity(0.72)).alpha - 0.72) < 0.01)
    }

    /// The volume dial has the palette's accent, the DELOS palette's too, and its glass turns with the palette.
    @Test func theVolumeDialFollowsThePalette() {
        for palette in Palette.allCases { #expect(VolumeDial.Look.of(colors(palette)).accent == colors(palette).accent) }
        let delos = VolumeDial.Look.of(colors(.delos)), mint = VolumeDial.Look.of(colors(.mint))
        #expect(mint.glass != delos.glass && abs(mint.glass.alpha - delos.glass.alpha) < 0.01)
        #expect(mint.text == delos.text)
    }

    /// The overview's cards are dark in the dark theme alone: in the light one their text is dark.
    @Test(arguments: Palette.allCases) func theOverviewsCardsAreLightInTheLightTheme(_ palette: Palette) {
        #expect(light(OverviewCard.tint(colors(palette))) < 0.2)
        #expect(OverviewCard.tint(colors(palette, dark: false)) == colors(palette, dark: false).surface)
    }
}
