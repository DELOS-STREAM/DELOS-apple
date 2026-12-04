import Foundation
import Metal
import Testing
@testable import DelosMedia

/// Ambient mode's Glow per slice (the approved prototype's `renderGlow`): smoothing over time, black gaps, merging lights.
@Suite struct AmbientGlowTests {
    static let dark = SIMD3<Float>(0.03, 0.03, 0.04)
    static let white = SIMD3<Float>(1, 1, 1)

    /// An edge of `count` dark slices with `bright` ones in `colour`.
    static func edge(_ count: Int, bright: Set<Int>, colour: SIMD3<Float> = white) -> [SIMD3<Float>] {
        (0..<count).map { bright.contains($0) ? colour : dark }
    }

    static func run(_ glow: inout AmbientGlow, _ profiles: [[SIMD3<Float>]], seconds: Float, step: Float = 0.05) {
        for _ in 0..<Int((seconds / step).rounded()) { glow.step(profiles: profiles, dt: step) }
    }

    @Test func darkSlicesGiveNoLightSoTheBarsStayBlackBetweenLights() {
        var glow = AmbientGlow(slices: 64)
        let profile = Self.edge(64, bright: [10, 40])
        Self.run(&glow, [profile, profile], seconds: 2)
        let envelope = glow.edges[0].envelope
        #expect(envelope[10] > 0.25 && envelope[40] > 0.25)
        // The neighbour kernel reaches one slice; two away and beyond it is exactly dark
        for i in [0, 8, 12, 25, 38, 42, 63] { #expect(envelope[i] == 0, "slice \(i)") }
    }

    @Test func aDimEdgeGivesNoLightAndABrightSliceStandsOut() {
        let grey = [SIMD3<Float>](repeating: SIMD3(0.15, 0.15, 0.15), count: 36)
        #expect(AmbientGlow.weights(grey).allSatisfy { $0 == 0 })
        #expect(AmbientGlow.weights(Self.edge(36, bright: [5])).max()! > 0.2)
    }

    @Test func brightNeighboursMergeIntoOneLightAndDistantOnesLeaveAGap() {
        var glow = AmbientGlow(slices: 64)
        let profile = Self.edge(64, bright: [20, 21, 50])
        Self.run(&glow, [profile, profile], seconds: 2)
        let edge = glow.edges[0]
        let slice: Float = 30
        // The light along the edge line: every lobe's falloff at that distance, added
        func light(at x: Float) -> Float {
            (0..<64).reduce(0) { sum, i in
                guard edge.envelope[i] >= AmbientGlow.visible else { return sum }
                let lobe = AmbientGlow.lobe(
                    index: i, strength: edge.envelope[i], flare: edge.flare[i], t: 0, seed: AmbientGlow.seeds.0, slice: slice, bar: 200)
                return sum + lobe.intensity * AmbientGlow.falloff(abs(x - (Float(i) + 0.5) * slice) / lobe.halfWidth)
            }
        }
        // Between the two neighbours the light is as strong as on them: one light, not two
        #expect(light(at: 21 * slice) >= 0.9 * light(at: 20.5 * slice))
        // Halfway to the distant light it is dark
        #expect(light(at: 35.5 * slice) == 0)
        #expect(light(at: 50.5 * slice) > 0.3)
    }

    @Test func theStrengthRisesFastAndFadesSlowly() {
        var glow = AmbientGlow(slices: 36)
        let lit = Self.edge(36, bright: [18]), dark = Self.edge(36, bright: [])
        glow.step(profiles: [lit, lit], dt: 0)
        let target = AmbientGlow.weights(lit)[18]
        // Attack: 150 ms is one time constant of the envelope (the samples are already lit)
        Self.run(&glow, [lit, lit], seconds: 0.15)
        #expect(abs(glow.edges[0].envelope[18] - target * (1 - exp(-1))) < 0.02)
        Self.run(&glow, [lit, lit], seconds: 3)
        let full = glow.edges[0].envelope[18]
        // Decay: after 150 ms of a dark edge most of the light is still there (700 ms decay, 300 ms sample smoothing)
        Self.run(&glow, [dark, dark], seconds: 0.15)
        #expect(glow.edges[0].envelope[18] > 0.85 * full)
        Self.run(&glow, [dark, dark], seconds: 6)
        #expect(glow.edges[0].envelope[18] < 0.01)
    }

    @Test func aSuddenRiseFlaresAndTheFlareFades() {
        var glow = AmbientGlow(slices: 36)
        let lit = Self.edge(36, bright: [9]), dark = Self.edge(36, bright: [])
        glow.step(profiles: [dark, dark], dt: 0.05)
        Self.run(&glow, [lit, lit], seconds: 0.2)
        #expect(glow.edges[0].flare[9] > 0.1)
        Self.run(&glow, [lit, lit], seconds: 5)
        #expect(glow.edges[0].flare[9] < 0.01)
    }

    @Test func theStepsDoNotDependOnTheFrameRate() {
        var sixty = AmbientGlow(slices: 36), thirty = AmbientGlow(slices: 36)
        let start = Self.edge(36, bright: [3]), next = Self.edge(36, bright: [3, 20], colour: SIMD3(0.9, 0.2, 0.1))
        sixty.step(profiles: [start, start], dt: 0)
        thirty.step(profiles: [start, start], dt: 0)
        Self.run(&sixty, [next, next], seconds: 0.4, step: 1.0 / 60)
        Self.run(&thirty, [next, next], seconds: 0.4, step: 1.0 / 30)
        // The edge's colour samples are a pure average over time: the same after the same time
        let a = sixty.edges[0].samples![20], b = thirty.edges[0].samples![20]
        #expect(abs(a.x - b.x) < 1e-3 && abs(a.y - b.y) < 1e-3)
        #expect(abs(sixty.edges[0].envelope[20] - thirty.edges[0].envelope[20]) < 0.03)
    }

    @Test func theLightKeepsTheHueWithBoostedSaturationAtFullValue() {
        var glow = AmbientGlow(slices: 36)
        let dull = Self.edge(36, bright: [7], colour: SIMD3(0.6, 0.45, 0.3))
        Self.run(&glow, [dull, dull], seconds: 4)
        let colour = glow.edges[0].colour[7]
        let hsv = AmbientGlow.hsv(colour), source = AmbientGlow.hsv(SIMD3(0.6, 0.45, 0.3))
        #expect(abs(hsv.x - source.x) < 0.01)
        #expect(abs(hsv.y - min(1, source.y * AmbientGlow.saturationGain + AmbientGlow.saturationLift)) < 0.01)
        #expect(abs(hsv.z - 1) < 0.01)
    }

    @Test func theTwoEdgesAreNeverMirrored() {
        let first = AmbientGlow.lobe(index: 12, strength: 0.8, flare: 0, t: 3, seed: AmbientGlow.seeds.0, slice: 30, bar: 200)
        let second = AmbientGlow.lobe(index: 12, strength: 0.8, flare: 0, t: 3, seed: AmbientGlow.seeds.1, slice: 30, bar: 200)
        #expect(first.reach != second.reach && first.tilt != second.tilt)
    }

    @Test func theBarsAreFoundAroundAFittedPicture() {
        let wide = MetalFrameDrawer.fittedViewport(video: (1920, 1080), target: (2048, 1536))
        let bars = AmbientBars(viewport: wide, target: (2048, 1536))
        #expect(bars?.topAndBottom == true && bars?.first == 192 && bars?.second == 192)
        var top = wide
        top.originY = 0
        let aligned = AmbientBars(viewport: top, target: (2048, 1536))
        #expect(aligned?.rectangles(viewport: top, target: (2048, 1536)).map(\.originY) == [1536 - 384])
        let phone = MetalFrameDrawer.fittedViewport(video: (1920, 1080), target: (2400, 1080))
        #expect(AmbientBars(viewport: phone, target: (2400, 1080))?.topAndBottom == false)
        #expect(AmbientBars(viewport: MetalFrameDrawer.fittedViewport(video: (1920, 1080), target: (3840, 2160)), target: (3840, 2160)) == nil)
    }
}

