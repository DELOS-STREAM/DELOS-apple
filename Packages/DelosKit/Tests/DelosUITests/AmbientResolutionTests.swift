import Foundation
import QuartzCore
import Testing
@testable import DelosUI

@Suite struct AmbientResolutionTests {
    @Test func aBackgroundWithinItsBudgetStaysAtFullResolution() {
        var resolution = AmbientResolution()
        for _ in 0..<500 { _ = resolution.record(gpuMs: 2, budgetMs: 4) }
        #expect(resolution.scale == 1)
    }

    @Test func expensiveFramesStepTheResolutionDownOneStepAtATime() {
        var resolution = AmbientResolution()
        for _ in 0..<(AmbientResolution.settle - 1) { let changed = resolution.record(gpuMs: 16, budgetMs: 4); #expect(!changed) }
        let changed = resolution.record(gpuMs: 16, budgetMs: 4); #expect(changed)
        #expect(abs(resolution.scale - 0.95) < 0.001)
    }

    @Test func theResolutionNeverFallsBelowItsMinimum() {
        var resolution = AmbientResolution()
        for _ in 0..<500 { _ = resolution.record(gpuMs: 100, budgetMs: 4) }
        #expect(resolution.scale == AmbientResolution.minimum)
    }

    @Test func roomToSpareClimbsBackOneStepAtATime() {
        var resolution = AmbientResolution()
        for _ in 0..<AmbientResolution.settle { _ = resolution.record(gpuMs: 16, budgetMs: 4) }
        for _ in 0..<(AmbientResolution.climbAfter - 1) { let changed = resolution.record(gpuMs: 0.5, budgetMs: 4); #expect(!changed) }
        let changed = resolution.record(gpuMs: 0.5, budgetMs: 4); #expect(changed)
        #expect(resolution.scale == 1)
    }

    @Test func theBudgetIsAQuarterOfTheInterfacesFrame() {
        #expect(abs(AmbientResolution.budget(refresh: 60) - 1000.0 / 60 / 4) < 0.01)
        // 144 Hz: the interface runs at 48 fps on whole refreshes
        #expect(abs(AmbientResolution.budget(refresh: 144) - 1000.0 / 48 / 4) < 0.01)
    }

    /// A Mac's window moved from a display to its Retina screen: as sharp as if it had been opened there.
    @Test @MainActor func aWindowOnAnotherScreenGetsItsPixels() {
        let renderer = AmbientRenderer()
        renderer.layer.contentsScale = 1
        renderer.resize(CGSize(width: 300, height: 200))
        #expect(renderer.layer.drawableSize == CGSize(width: 300, height: 200))
        renderer.rescale(2)
        #expect(renderer.layer.drawableSize == CGSize(width: 600, height: 400))
    }

    /// Nebula alone is drawn at half the width and height, and at all of it once a game background is there.
    @Test @MainActor func aSmallBackgroundAloneIsDrawnSmall() {
        let colors = DelosColors(palette: .delos, dark: true), renderer = AmbientRenderer()
        renderer.layer.contentsScale = 2
        var picture = BackdropPicture(bg: colors.bg, scrim: colors.scrim, ambient: AmbientMetalBackground(
            colors: colors, style: .shader("delosNebula"), gameColors: nil, pending: false, heroActive: false, slow: false, start: .now, tints: BackdropTintClock()))
        renderer.inputs = picture
        renderer.resize(CGSize(width: 300, height: 200))
        #expect(renderer.layer.drawableSize == CGSize(width: 300, height: 200))
        picture.hero = "a"
        renderer.inputs = picture
        renderer.rescale(1)
        #expect(renderer.layer.drawableSize == CGSize(width: 300, height: 200))
    }
}
