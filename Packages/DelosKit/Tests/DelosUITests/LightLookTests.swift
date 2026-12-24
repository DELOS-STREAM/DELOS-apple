import DelosData
import Foundation
import Testing
@testable import DelosUI

/// Which devices draw the light look (``LightLook``), and what a still picture of the animated background is.
@Suite struct LightLookTests {
    @Test(arguments: [("Apple A8", true), ("Apple A10X", true), ("Apple A12", true), ("Apple A15", false), ("Apple A17 Pro", false),
                      ("Apple M4", false), ("Apple iOS simulator", false), ("unknown", false)])
    func anAppleTVUpToTheA12DrawsTheLightLook(chip: String, light: Bool) {
        #expect(LightLook.on(appleTVChip: chip) == light)
    }

    @Test func noOtherDeviceDrawsTheLightLook() {
        #expect(!LightLook.on)
    }

    @Test func aDecorativeLoopRunsOnlyInTheFullLookWithMotion() {
        #expect(LightLook.loops(reduced: false, light: false))
        #expect(!LightLook.loops(reduced: true, light: false))
        #expect(!LightLook.loops(reduced: false, light: true))
    }

    /// The still picture has at once the colours the moving background glides to.
    @Test func theStillBackgroundTakesTheColoursTheMovingOneEndsAt() throws {
        let games = [GameColors(hues: [10, 200, 300], saturations: [0.5, 0.8, 1.1]), GameColors(hues: [350, 40, 120], saturations: [1, 0.6, 0.9])]
        var still = BackdropTints(), moving = BackdropTints()
        for (target, base) in [(games[0], 0.12), (games[1], 1.0)] {
            still.settle(target: target, baseTarget: base)
            for _ in 0..<1200 { moving.advance(dt: 1.0 / 60, target: target, baseTarget: base) }
            let (a, b) = (try #require(still.game), try #require(moving.game))
            #expect(zip(a.hues + a.saturations, b.hues + b.saturations).allSatisfy { abs($0 - $1) < 0.01 })
            #expect(abs(try #require(still.baseAlpha) - (moving.baseAlpha ?? 0)) < 0.001)
        }
        // A game whose colours are not known yet keeps the last one's
        still.settle(target: nil, baseTarget: 1)
        #expect(still.game?.hues == games[1].hues)
    }

    @MainActor @Test func theStillBackgroundIsTheSamePictureAtEveryTime() throws {
        func values(_ background: AmbientMetalBackground, _ seconds: Double) throws -> [Float] {
            try #require(AmbientRenderer.uniforms(background, size: CGSize(width: 1920, height: 1080), scale: 1,
                                                  date: background.start.addingTimeInterval(seconds))).values
        }
        for kind in BackgroundKind.allCases where kind != .still {
            var background = background(kind)
            #expect(try values(background, 3) == values(background, 500))
            background.still = false
            #expect(try values(background, 3) != values(background, 500))
        }
    }

    /// Drawn again for another game, theme or background, and for nothing else.
    @MainActor @Test func onlyAVisibleChangeDrawsTheStillBackgroundAgain() {
        let first = background(.contour)
        var other = first
        other.start = first.start.addingTimeInterval(60)
        other.tints = BackdropTintClock()
        #expect(first.looksLike(other))
        other.gameColors = GameColors(hues: [10, 200, 300], saturations: [0.5, 0.8, 1.1])
        #expect(!first.looksLike(other))
        other = first
        other.heroActive = true
        #expect(!first.looksLike(other))
        other = first
        other.colors = DelosColors(palette: .ember, dark: true)
        #expect(!first.looksLike(other))
        #expect(!first.looksLike(background(.aurora)))
    }

    /// The renderer asks for frames until the picture is there, then stops, and draws once more for a change of size.
    @MainActor @Test func theRendererRestsOnceTheStillPictureIsDrawn() {
        let renderer = AmbientRenderer()
        renderer.inputs = background(.contour)
        #expect(!renderer.idle)
        renderer.resize(CGSize(width: 64, height: 36))
        #expect(renderer.idle)
        renderer.redrawStill()
        #expect(!renderer.idle)
    }

    /// Another game or palette only recolours the pattern; another kind, theme or size draws it.
    @MainActor @Test func aPatternIsDrawnOnce() {
        let renderer = AmbientRenderer()
        renderer.resize(CGSize(width: 64, height: 36))
        var shown = background(.contour)
        renderer.inputs = shown
        #expect(renderer.patternsDrawn == 1)
        shown.gameColors = GameColors(hues: [10, 200, 300], saturations: [0.5, 0.8, 1.1])
        renderer.inputs = shown
        shown.colors = DelosColors(palette: .ember, dark: true)
        renderer.inputs = shown
        #expect(renderer.patternsDrawn == 1)
    }

    /// What has edges is as sharp as the screen; Aurora, only soft gradients, is drawn smaller and again for each game.
    @Test func whatHasEdgesIsAsSharpAsTheScreen() {
        for kind in [BackgroundKind.contour, .caustics, .bokeh, .orbit, .tide, .silk] {
            #expect(AmbientPattern.share(BackgroundStyle(kind), dark: true) == 1)
            #expect(AmbientPattern.canvasShare(BackgroundStyle(kind)) == 1)
        }
        #expect(AmbientPattern.share(BackgroundStyle(.aurora), dark: true) == nil && AmbientPattern.canvasShare(BackgroundStyle(.aurora)) == 4)
        #expect(AmbientPattern.share(BackgroundStyle(.tide), dark: false) == nil && AmbientPattern.share(BackgroundStyle(.silk), dark: false) == nil)
    }

    /// The help of a background that stands still promises no motion.
    @Test func aStillBackgroundsHelpPromisesNoMotion() {
        for kind in BackgroundKind.allCases {
            #expect(AppearanceForm.backgroundHelp(kind, still: true) == L("settings_native_background_description_still"))
            #expect(AppearanceForm.backgroundHelp(kind, still: false).contains(AppearanceForm.help(kind)))
        }
    }

    @MainActor private func background(_ kind: BackgroundKind) -> AmbientMetalBackground {
        AmbientMetalBackground(colors: DelosColors(palette: .delos, dark: true), style: BackgroundStyle(kind), gameColors: nil, pending: false,
                               heroActive: false, slow: false, start: Date(timeIntervalSinceReferenceDate: 0), tints: BackdropTintClock(), still: true)
    }
}
