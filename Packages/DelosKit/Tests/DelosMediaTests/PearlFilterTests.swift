import Foundation
import Testing
@testable import DelosMedia

/// DELOS Pearl's steps (``PearlFilter``, the CPU reference of the compute kernels) on small synthetic pictures, ported
/// from DELOS for Android's PearlFilterTest.
@Suite struct PearlFilterTests {
    typealias Picture = PearlFilter.Picture

    /// A grey picture: the same value in all three channels.
    static func grey(_ width: Int, _ height: Int, _ shade: (Int, Int) -> Float) -> Picture {
        var p = Picture(width: width, height: height)
        for y in 0..<height { for x in 0..<width { for c in 0..<3 { p.set(c, x, y, shade(x, y)) } } }
        return p
    }

    static func largestStep(_ p: Picture) -> Float {
        var step: Float = 0
        for y in 0..<p.height {
            for x in 0..<p.width {
                if x > 0 { step = max(step, abs(p.at(1, x, y) - p.at(1, x - 1, y))) }
                if y > 0 { step = max(step, abs(p.at(1, x, y) - p.at(1, x, y - 1))) }
            }
        }
        return step
    }

    static func largestStepAcross(_ p: Picture) -> Float {
        var step: Float = 0
        for y in 0..<p.height { for x in 1..<p.width { step = max(step, abs(p.at(1, x, y) - p.at(1, x - 1, y))) } }
        return step
    }

    static func minimum(_ p: Picture) -> Float { p.planes[1].reduce(1, min) }

    static func maximum(_ p: Picture) -> Float { p.planes[1].reduce(0, max) }

    /// Standard deviation of the green plane, a margin of `border` pixels left out.
    static func deviation(_ p: Picture, _ border: Int) -> Float {
        var sum = 0.0, squares = 0.0, n = 0.0
        for y in border..<(p.height - border) {
            for x in border..<(p.width - border) {
                let v = Double(p.at(1, x, y))
                sum += v
                squares += v * v
                n += 1
            }
        }
        let mean = sum / n
        return Float((squares / n - mean * mean).squareRoot())
    }

    /// The limited sharpen without the noise gate, for comparison.
    static func ungatedSharpen(_ input: Picture) -> Picture {
        var out = Picture(width: input.width, height: input.height)
        for y in 0..<input.height {
            for x in 0..<input.width {
                let rgb = PearlFilter.limitedSharpen(input, x, y)
                for c in 0..<3 { out.set(c, x, y, rgb[c]) }
            }
        }
        return out
    }

    // MARK: Deblocking

    @Test func theBlockGridOfASmoothGradientIsRemoved() {
        // Flat 8x8 blocks stepping 0.02 to the right and 0.015 down, as a starved encoder leaves a gradient
        let blocky = Self.grey(40, 40) { x, y in 0.3 + 0.02 * Float(x / 8) + 0.015 * Float(y / 8) }
        // Each border's step is spread over its two pixels: 3/8, 2/8 and 3/8 of it
        #expect(abs(Self.largestStep(PearlFilter.deblock(blocky)) - 0.02 * 3 / 8) <= 1e-6)
        // Through the whole of Pearl (1.5x, both ends of the Sharpness setting) the steps stay below 40 % of the block step,
        // where upscaling and sharpening the blocky picture without the deblocking makes them sharper still
        for sharpness: Float in [0, 1] {
            let with = Self.largestStepAcross(PearlFilter.run(blocky, 60, 60, sharpness))
            let without = Self.largestStepAcross(PearlFilter.sharpen(PearlFilter.upscale(blocky, 60, 60), sharpness))
            #expect(with < 0.02 * 0.4, "with \(with)")
            #expect(without > 0.02 * 1.5, "without \(without)")
        }
    }

    @Test func realEdgesTextureAndStepsOffTheGridAreLeftAlone() {
        // A real edge on the grid
        let edge = Self.grey(24, 16) { x, _ in x < 8 ? 0.2 : 0.5 }
        #expect(PearlFilter.deblock(edge).planes[1] == edge.planes[1])
        // A small step on the grid with texture on one side
        let textured = Self.grey(24, 16) { x, _ in x < 8 ? 0.3 + (x & 1 == 0 ? 0.02 : 0) : 0.32 }
        #expect(PearlFilter.deblock(textured).planes[1] == textured.planes[1])
        // A small step between two grid lines
        let offGrid = Self.grey(24, 16) { x, _ in x < 5 ? 0.3 : 0.32 }
        #expect(PearlFilter.deblock(offGrid).planes[1] == offGrid.planes[1])
    }

    @Test func theLargestBlockStepIsSpreadWithoutCrossingOver() {
        // Just below the edge threshold (0.059): each border pixel moves 3/8 of the step towards the other block, so the two
        // sides keep their order and the bright block's edge pixel stays the brighter one
        let step = Self.grey(16, 8) { x, _ in x < 8 ? 0.4 : 0.459 }
        let out = PearlFilter.deblock(step)
        #expect(abs(out.at(1, 7, 3) - (0.4 + 0.059 * 3 / 8)) <= 1e-6)
        #expect(abs(out.at(1, 8, 3) - (0.459 - 0.059 * 3 / 8)) <= 1e-6)
        // One more code value over the threshold and the step counts as a real edge
        let edge = Self.grey(16, 8) { x, _ in x < 8 ? 0.4 : 0.4 + PearlFilter.blockStep + 1 / 255 }
        #expect(PearlFilter.deblock(edge).planes[1] == edge.planes[1])
    }

    // MARK: Upscale

    @Test func flatAreasStayFlatAtAnyScale() {
        let flat = Self.grey(12, 10) { _, _ in 0.37 }
        for (width, height) in [(24, 20), (18, 15), (12, 10), (31, 17)] {
            let out = PearlFilter.run(flat, width, height, 1)
            #expect(abs(Self.minimum(out) - 0.37) <= 1e-6 && abs(Self.maximum(out) - 0.37) <= 1e-6, "\(width)x\(height)")
        }
    }

    // MARK: Sharpening

    @Test func flatAreaNoiseIsNotAmplified() {
        // Compression noise of up to two code values on flat grey, upscaled 2x
        var state: UInt32 = 116
        func random() -> Float {
            state = state &* 1_664_525 &+ 1_013_904_223
            return Float(state >> 8) / Float(1 << 24)
        }
        let noisy = Self.grey(48, 48) { _, _ in 0.5 + (random() * 2 - 1) * 2 / 255 }
        let upscaled = PearlFilter.upscale(PearlFilter.deblock(noisy), 96, 96)
        let before = Self.deviation(upscaled, 2)
        // Without the gate the limited sharpen raises the noise by half
        #expect(Self.deviation(Self.ungatedSharpen(upscaled), 2) > before * 1.4)
        // With it the noise stays where it was, also at the top of the Sharpness setting
        #expect(Self.deviation(PearlFilter.sharpen(upscaled, 0), 2) < before * 1.02)
        #expect(Self.deviation(PearlFilter.sharpen(upscaled, 1), 2) < before * 1.03)
    }

    @Test func edgesAreSharpenedMoreTowardsTheTopOfTheSetting() {
        // A soft edge 0.2 -> 0.8 over five pixels, upscaled 2x: the steepest step grows with the sharpening
        let soft = Self.grey(24, 16) { x, _ in x < 10 ? 0.2 : x >= 14 ? 0.8 : 0.2 + 0.6 * Float(x - 9) / 5 }
        let upscaled = Self.largestStepAcross(PearlFilter.upscale(PearlFilter.deblock(soft), 48, 32))
        let c2 = Self.largestStepAcross(PearlFilter.run(soft, 48, 32, 0))
        let c5 = Self.largestStepAcross(PearlFilter.run(soft, 48, 32, 1))
        #expect(c2 > upscaled * 1.3)
        #expect(c5 > c2 * 1.3)
    }

    @Test func anImpulseGainsContrastWithAShallowRing() {
        // A 20 % dot on mid grey, upscaled 2x
        let dot = Self.grey(16, 16) { x, y in x == 8 && y == 8 ? 0.7 : 0.5 }
        let upscaled = PearlFilter.upscale(PearlFilter.deblock(dot), 32, 32)
        let c2 = PearlFilter.run(dot, 32, 32, 0), c5 = PearlFilter.run(dot, 32, 32, 1)
        #expect(Self.maximum(c2) > Self.maximum(upscaled) + 0.05)
        #expect(Self.maximum(c5) > Self.maximum(c2) + 0.03)
        // The dark ring around it stays a fraction of the dot: a fifth at the default, two fifths at the top
        #expect(Self.minimum(c2) > 0.5 - 0.2 * 0.2)
        #expect(Self.minimum(c5) > 0.5 - 0.2 * 0.4)
    }

    @Test func theLimiterKeepsTheHaloOfAHardEdgeSmall() {
        // A hard edge 0.2 | 0.8 upscaled 2x: at most 6 % of the step beyond each side at the default, 10 % at the top
        let edge = Self.grey(24, 16) { x, _ in x < 12 ? 0.2 : 0.8 }
        let c2 = PearlFilter.run(edge, 48, 32, 0), c5 = PearlFilter.run(edge, 48, 32, 1)
        #expect(Self.minimum(c2) > 0.2 - 0.6 * 0.06 && Self.maximum(c2) < 0.8 + 0.6 * 0.06)
        #expect(Self.minimum(c5) > 0.2 - 0.6 * 0.10 && Self.maximum(c5) < 0.8 + 0.6 * 0.10)
    }

    @Test func anEdgeBetweenBlackAndWhiteGetsNoRingAtAll() {
        // No room below black or above white: the limiter and the extra sharpening leave the upscale as it is
        let edge = Self.grey(24, 16) { x, _ in x < 12 ? 0 : 1 }
        let upscaled = PearlFilter.upscale(PearlFilter.deblock(edge), 48, 32)
        for sharpness: Float in [0, 0.5, 1] {
            #expect(PearlFilter.run(edge, 48, 32, sharpness).planes[1] == upscaled.planes[1], "\(sharpness)")
        }
    }

    @Test func documentedValuesOfTheLimitedSharpen() {
        // Centre 0.48 in a cross of 0.45 (up, left) and 0.55 (right, down): room for a lobe of -0.2045 on both sides, capped
        // at -0.1875 and 0.2 stops weaker (-0.16323): (2.0 * -0.16323 + 0.48) / (1 - 4 * 0.16323) = 0.44238
        let cross = Self.grey(3, 3) { x, y in x == 1 && y == 1 ? 0.48 : x + y < 2 ? 0.45 : x + y > 2 ? 0.55 : 0.5 }
        #expect(abs(PearlFilter.limitedSharpen(cross, 1, 1)[1] - 0.44238) <= 1e-5)
        // Next to black there is no room downwards: no change
        let dark = Self.grey(3, 3) { x, y in x == 1 && y == 1 ? 0.1 : x == 0 ? 0 : 0.3 }
        #expect(abs(PearlFilter.limitedSharpen(dark, 1, 1)[1] - 0.1) <= 1e-6)
    }

    @Test func theGateOpensBetweenOneAndSixCodeValues() {
        #expect(PearlFilter.gate(0) == 0)
        #expect(PearlFilter.gate(1 / 255) == 0)
        #expect(abs(PearlFilter.gate(3.5 / 255) - 0.5) <= 1e-6)
        #expect(PearlFilter.gate(6 / 255) == 1)
        #expect(PearlFilter.gate(0.5) == 1)
    }

    @Test func sharpnessMapsLinearlyFromTheGatedDefaultToTheGatedIpadLook() {
        #expect(PearlFilter.extraStrength(0) == 0)
        #expect(PearlFilter.extraStrength(0.5) == 0.25)
        #expect(PearlFilter.extraStrength(1) == 0.5)
        #expect(PearlFilter.extraStrength(-1) == 0)
        #expect(PearlFilter.extraStrength(3) == 0.5)
    }

    // MARK: The kernels

    static let shaderFile = URL(fileURLWithPath: #filePath)
        .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        .appendingPathComponent("Sources/DelosMedia/PearlShaders.metal")

    @Test func theKernelsCarryTheReferencesConstants() throws {
        let source = try String(contentsOf: Self.shaderFile, encoding: .utf8)
        var found: [String: Float] = [:]
        for match in source.matches(of: /constant\s+(?:float|int)\s+(\w+)\s*=\s*([-0-9.eE]+)\s*;/) {
            found[String(match.1)] = Float(String(match.2))
        }
        let expected: [String: Float] = [
            "BLOCK": Float(PearlFilter.block), "BLOCK_STEP": PearlFilter.blockStep, "BLOCK_FLAT": PearlFilter.blockFlat,
            "BLOCK_SHIFT": PearlFilter.blockShift,
            "LOBE_FLAT": PearlFilter.lobeFlat, "LOBE_EDGE": PearlFilter.lobeEdge, "WINDOW": PearlFilter.window,
            "DIRECTION_FLOOR": PearlFilter.directionFloor, "RATIO_FLOOR": PearlFilter.ratioFloor,
            "GATE_LOW": PearlFilter.gateLow, "GATE_HIGH": PearlFilter.gateHigh, "SHARPEN_STOPS": PearlFilter.sharpenStops,
            "SHARPEN_LIMIT": PearlFilter.sharpenLimit, "MAX_PEAK": PearlFilter.maxPeak, "MIN_MAX": PearlFilter.minMax,
        ]
        #expect(Set(found.keys) == Set(expected.keys))
        for (name, value) in expected {
            let kernel = try #require(found[name], "\(name)")
            #expect(abs(kernel - value) <= value.ulp, "\(name): \(kernel) against \(value)")
        }

        let luma = try #require(source.firstMatch(of: /constant float3 LUMA = float3\(([0-9.]+), ([0-9.]+), ([0-9.]+)\);/))
        #expect([Float(String(luma.1)), Float(String(luma.2)), Float(String(luma.3))]
            == [PearlFilter.luma.x, PearlFilter.luma.y, PearlFilter.luma.z])

        let taps = try #require(source.firstMatch(of: /constant int2 TAPS\[12\] = \{([^;]*)\};/))
        let pairs = String(taps.1).matches(of: /int2\((-?\d+), (-?\d+)\)/).map { (Int(String($0.1))!, Int(String($0.2))!) }
        #expect(pairs.count == PearlFilter.taps.count)
        #expect(zip(pairs, PearlFilter.taps).allSatisfy { $0.0 == $1.x && $0.1 == $1.y })
    }
}
