import Foundation
import Testing
@testable import DelosUI

@MainActor @Suite struct PlayStationShellTests {
    @Test func paletteMatchesConsoleContractAndDoesNotFollowThePCTheme() {
        let colors = DelosColors.playStation
        #expect(colors.dark && !colors.materialYou)
        #expect(colors.baseHue == 220 && colors.accentHue == 212 && colors.accent2Hue == 205 && colors.accent3Hue == 190)
        #expect(colors.bg == hsl(220, 85, 7))
        #expect(colors.bg2 == hsl(218, 80, 12))
        #expect(colors.surface == hsl(216, 60, 16, 0.72))
        #expect(colors.surface2 == hsl(214, 62, 21, 0.84))
        #expect(colors.surface3 == hsl(214, 58, 25, 0.94))
        #expect(colors.line == hsl(210, 80, 75, 0.16))
        #expect(colors.text == hsl(210, 40, 97))
        #expect(colors.text2 == hsl(212, 45, 80))
        // hsl(214, 30, 62), lifted to read on the raised surfaces too
        #expect(Legibility.contrast(Legibility.luminance(colors.text3), Legibility.luminance(colors.surface3.over(colors.bg))) >= 4.5)
        #expect(colors.accent == hsl(212, 100, 59))
        #expect(colors.accent2 == hsl(205, 100, 72))
        #expect(colors.accent3 == hsl(190, 85, 68))
        // White on this blue is 3.2:1: the dark ink reads
        #expect(colors.onAccent == hsl(212, 60, 12))
        #expect(colors.glow == hsl(212, 100, 58, 0.5))
        #expect(colors.scrim == hsl(222, 80, 3, 0.62))
    }
    @Test func pairingBackStepsDoNotLoseTheAccountOrIssueARegistration() {
        let model = PlayStationPairing()
        #expect(!model.back())
        model.step = .account
        #expect(model.back() && model.step == .find)
        model.step = .pin; model.pin = "123"
        #expect(model.back() && model.step == .account && model.pin.isEmpty)
        model.step = .done
        #expect(!model.back())
    }
    @Test func pairingHintsExposeBackAndNeverOfferThePCSideMenu() {
        let context = ShellHints.Context(screen: .start, screenHints: ScreenHints(playStationPairing: true))
        let hints = ShellHints.hints(context, kind: .controller)
        #expect(hints.map(\.label) == [L("shell_hint_select"), L("shell_hint_back")])
    }
    @Test func dustPopulationRetainsAllNineDepthLayersAndRepeatingNoise() {
        let population = PlayStationDustPopulation(width: 1920, height: 1080)
        #expect(population.layers.count == 9)
        #expect(population.motes.count > 30000)
        #expect(population.layers.first?.z == 0.45)
        #expect(population.layers.last?.z == 2.2)
        #expect(PlayStationDustPopulation.hash(0, 0, 0) == 0)
        #expect(abs(PlayStationDustPopulation.noise(0.3, 0.7, 3, 4) - PlayStationDustPopulation.noise(3.3, 4.7, 3, 4)) < 1e-12)
    }
}
