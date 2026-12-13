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

    /// Pearl without its detail step: deblock and upscale only.
    static func plain(_ input: Picture, _ width: Int, _ height: Int) -> Picture {
        PearlFilter.upscale(PearlFilter.deblock(input), width, height)
    }

    static let net = try! NacreNet.shipped()

    /// The net's bit-rate input of a usual stream: 0.16 bits per pixel, 20 Mbps at 1080p60.
    static let usualQN = PearlQuality.normalised(0.16)
    /// The ends and the middle of the bit-rate input's whole range (the app's cap keeps it at or below 0.42).
    static let qns: [Float] = [-1.5, 0, 1.5]

    /// The display height the small test pictures stand for: Nacre's output-height input is 0 there (``NacreNet/on(_:)``).
    /// Their real output would be a few dozen pixels tall, the smallest screen it knows, where it backs off the most.
    static let displayHeight = NacreNet.outReferenceHeight
    /// Output heights from the smallest screen to the largest output Pearl draws (2160p supersampling; the export's
    /// black-level fold covers 720-2160 and the bottom of the input's range).
    static let displayHeights = [300, displayHeight, 2160]

    /// The whole of Pearl with the shipped net, on SDR video, the net's bit-rate input at `qn` (a usual stream's), the net
    /// told the output is `display` tall.
    static func pearl(
        _ input: Picture, _ width: Int, _ height: Int, _ sharpness: Float, _ qn: Float = usualQN, display: Int = displayHeight,
        hdr: Bool = false
    ) -> Picture {
        PearlFilter.upscale(
            PearlFilter.detailed(input, sharpness, net, hdr, qn, NacreNet.sn(height, input.height), NacreNet.on(display)),
            width, height)
    }

    /// The detail step with the same strength and clarity everywhere (the fixed look before the net), no residual.
    static func detail(_ input: Picture, _ strength: Float, _ clarity: Float) -> Picture {
        PearlFilter.detail(input, .constant(width: input.width, height: input.height, detail: strength, clarity: clarity))
    }

    /// Sharpen only's filter at full strength, without the gate, then Pearl's upscale: what the gate saves.
    static func ungated(_ input: Picture, _ width: Int, _ height: Int) -> Picture {
        var sharp = Picture(width: input.width, height: input.height)
        for y in 0..<input.height {
            for x in 0..<input.width {
                for c in 0..<3 {
                    sharp.set(c, x, y, PearlFilter.sharpenOnlyChannel(
                        input.at(c, x, y), input.at(c, x, y - 1), input.at(c, x - 1, y), input.at(c, x + 1, y),
                        input.at(c, x, y + 1), 1))
                }
            }
        }
        return plain(sharp, width, height)
    }

    // MARK: Deblocking

    @Test func theBlockGridOfASmoothGradientIsRemoved() {
        // Flat 8x8 blocks stepping 0.02 to the right and 0.015 down, as a starved encoder leaves a gradient
        let blocky = Self.grey(40, 40) { x, y in 0.3 + 0.02 * Float(x / 8) + 0.015 * Float(y / 8) }
        // Each border's step is spread over its two pixels: 3/8, 2/8 and 3/8 of it
        #expect(abs(Self.largestStep(PearlFilter.deblock(blocky)) - 0.02 * 3 / 8) <= 1e-6)
        // Through the whole of Pearl (1.5x, both ends of the Sharpness setting, any bit rate) the steps stay below half of what
        // upscaling and sharpening the blocky picture without the deblocking leaves (over twice the block step). The net
        // weighs deblocking against sharpening by the bit rate: on a usual stream, at the default Sharpness, the steps stay
        // below 85 % of the block step; on a starved one it keeps more of the steps' contrast (up to 1.4 times the step at
        // the top of the Sharpness setting)
        for qn in Self.qns {
            for sharpness: Float in [0, 1] {
                let with = Self.largestStepAcross(Self.pearl(blocky, 60, 60, sharpness, qn))
                let without = Self.largestStepAcross(
                    PearlFilter.upscale(Self.detail(blocky, 0.7 + 0.3 * sharpness, 0.3 + 0.15 * sharpness), 60, 60))
                #expect(with < without * 0.5, "qn \(qn), Sharpness \(sharpness): with \(with), without \(without)")
                #expect(without > 0.02 * 1.5, "without \(without)")
            }
        }
        let usual = Self.largestStepAcross(Self.pearl(blocky, 60, 60, 0))
        #expect(usual < 0.02 * 0.85, "usual bit rate, Sharpness 0: \(usual)")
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
        // Flat stays flat (the net's maps barely vary on it, a quarter of a code value at most) and within a few tenths of a
        // code value of its level, at any bit rate and output height
        let flat = Self.grey(12, 10) { _, _ in 0.37 }
        for qn in Self.qns {
            for display in Self.displayHeights {
            for (width, height) in [(24, 20), (18, 15), (12, 10), (31, 17)] {
                let out = Self.pearl(flat, width, height, 1, qn, display: display)
                let at = "qn \(qn), \(width)x\(height), display \(display)"
                #expect(abs(Self.minimum(out) - 0.37) <= 0.3 / 255 && abs(Self.maximum(out) - 0.37) <= 0.3 / 255, "\(at)")
                #expect(Self.maximum(out) - Self.minimum(out) < 0.25 / 255, "\(at): \((Self.maximum(out) - Self.minimum(out)) * 255)")
            }
            }
        }
    }

    @Test func blackStaysBlackAndWhiteStaysWhite() {
        // The net's residual must not lift black (dark scenes, OLED), in SDR and HDR, at any bit rate and scale, nor dim SDR
        // white by more than a quarter of a code value (the residual's black-level fold leaves it a little below; the 8-bit
        // picture rounds it back to white), at any output height
        for hdr in [false, true] {
            for qn in Self.qns {
                for display in Self.displayHeights {
                for (width, height) in [(24, 16), (36, 24), (48, 32)] {
                    for sharpness: Float in [0, 1] {
                        let black = Self.pearl(Self.grey(24, 16) { _, _ in 0 }, width, height, sharpness, qn, display: display, hdr: hdr)
                        #expect(Self.maximum(black) == 0, "HDR \(hdr), qn \(qn), \(width)x\(height), Sharpness \(sharpness), display \(display)")
                    }
                }
                }
            }
        }
        for qn in Self.qns {
            for display in Self.displayHeights {
                let white = Self.pearl(Self.grey(24, 16) { _, _ in 1 }, 36, 24, 0, qn, display: display)
                #expect(abs(Self.minimum(white) - 1) <= 0.25 / 255, "qn \(qn), display \(display)")
            }
        }
    }

    @Test func letterboxBarsStayBlack() {
        // Black bars above and below a picture: beyond the net's reach (8 px) from the picture they stay exact black
        let box = Self.grey(64, 48) { x, y in
            y < 16 || y >= 32 ? 0 : 0.4 + 0.2 * Float(sin(Double(x) / 3) * cos(Double(y) / 2))
        }
        for hdr in [false, true] {
            for qn in Self.qns {
                let out = PearlFilter.detailed(box, 1, Self.net, hdr, qn, NacreNet.sn(72, 48), NacreNet.on(72))
                for y in 0..<48 where y < 8 || y >= 40 {
                    for x in 0..<64 { #expect(out.at(1, x, y) == 0, "HDR \(hdr), qn \(qn) at \(x), \(y)") }
                }
            }
        }
    }

    // MARK: Detail

    @Test func flatAreaNoiseIsBarelyRaised() {
        // Compression noise of up to two code values on flat grey, upscaled 2x
        var state: UInt32 = 116
        func random() -> Float {
            state = state &* 1_664_525 &+ 1_013_904_223
            return Float(state >> 8) / Float(1 << 24)
        }
        let noisy = Self.grey(48, 48) { _, _ in 0.5 + (random() * 2 - 1) * 2 / 255 }
        let before = Self.deviation(Self.plain(noisy, 96, 96), 2)
        // Sharpen only's full-strength filter without the gate raises it by more than half; Pearl's gated detail step adds
        // at most half of what that adds, also at the top of the Sharpness setting
        let ungated = Self.deviation(Self.ungated(noisy, 96, 96), 2)
        #expect(ungated > before * 1.5, "ungated \(ungated / before)")
        for sharpness: Float in [0, 1] {
            let pearl = Self.deviation(Self.pearl(noisy, 96, 96, sharpness), 2)
            #expect(pearl - before < (ungated - before) * 0.5, "Sharpness \(sharpness): \(pearl / before) against \(ungated / before)")
        }
    }

    @Test func lowContrastTextureGainsContrast() {
        // Fine texture of ±6 code values (a checker of 2 px squares, the stream's finest detail after compression), upscaled
        // 1.5x: the detail step lifts it, more towards the top of the setting
        let texture = Self.grey(48, 48) { x, y in 0.45 + ((x / 2 + y / 2) % 2 == 0 ? 6 : -6) / 255 }
        let before = Self.deviation(Self.plain(texture, 72, 72), 3)
        let s0 = Self.deviation(Self.pearl(texture, 72, 72, 0), 3)
        let s100 = Self.deviation(Self.pearl(texture, 72, 72, 1), 3)
        #expect(s0 > before * 1.3, "Sharpness 0: \(s0 / before)")
        #expect(s100 > s0 * 1.08, "Sharpness 100: \(s100 / s0)")
    }

    @Test func clarityLiftsMidSizedContrast() {
        // Soft blobs 8 px across, ±0.05: the clarity's 4 px local mean lifts them beyond what the 5-pixel sharpen does
        let blobs = Self.grey(64, 64) { x, y in
            0.4 + 0.05 * Float(sin(Double(x) * .pi / 4) * sin(Double(y) * .pi / 4))
        }
        let sharpenOnly = Self.deviation(Self.detail(blobs, 0.7, 0), 4)
        let withClarity = Self.deviation(Self.detail(blobs, 0.7, 0.3), 4)
        #expect(withClarity > sharpenOnly * 1.1, "clarity \(withClarity / sharpenOnly)")
    }

    @Test func theClarityLiftIsSoftLimited() {
        // Linear for the small differences of texture ...
        #expect(abs(PearlFilter.clarityLift(0.003, 0.3) - 0.3 * 0.003) <= 0.3 * 0.003 * 0.06)
        // ... half way at the knee, and never more than amount × knee however large the edge
        #expect(abs(PearlFilter.clarityLift(PearlFilter.clarityKnee, 0.3) - 0.3 * PearlFilter.clarityKnee / 2) <= 1e-7)
        let most = NacreNet.clarityMax + NacreNet.sharpnessClarity
        for step in 0...200 {
            let diff = Float(step - 100) / 100
            #expect(abs(PearlFilter.clarityLift(diff, most)) < most * PearlFilter.clarityKnee)
        }
    }

    @Test func edgesAreSharpenedMoreTowardsTheTopOfTheSetting() {
        // A soft edge 0.2 -> 0.8 over five pixels, upscaled 2x: the steepest step grows with the sharpening
        let soft = Self.grey(24, 16) { x, _ in x < 10 ? 0.2 : x >= 14 ? 0.8 : 0.2 + 0.6 * Float(x - 9) / 5 }
        let upscaled = Self.largestStepAcross(Self.plain(soft, 48, 32))
        let s0 = Self.largestStepAcross(Self.pearl(soft, 48, 32, 0))
        let s100 = Self.largestStepAcross(Self.pearl(soft, 48, 32, 1))
        #expect(s0 > upscaled * 1.3, "Sharpness 0: \(s0 / upscaled)")
        #expect(s100 > s0 * 1.05, "Sharpness 100: \(s100 / s0)")
        // Nacre 2 picks its sharpening by the same perceptual measure on every screen: the smallest one still gets it
        let small = Self.largestStepAcross(Self.pearl(soft, 48, 32, 0, display: Self.displayHeights[0]))
        #expect(small > upscaled * 1.1, "small screen: \(small / upscaled)")
    }

    @Test func anImpulseGainsContrastWithAShallowRing() {
        // The detail step's own behaviour at fixed strengths (the net smooths an isolated one-pixel dot as noise): a 20 % dot
        // on mid grey, upscaled 2x
        let dot = Self.grey(16, 16) { x, y in x == 8 && y == 8 ? 0.7 : 0.5 }
        let upscaled = Self.plain(dot, 32, 32)
        let s0 = PearlFilter.upscale(Self.detail(PearlFilter.deblock(dot), 0.7, 0.3), 32, 32)
        let s100 = PearlFilter.upscale(Self.detail(PearlFilter.deblock(dot), 1, 0.45), 32, 32)
        #expect(Self.maximum(s0) > Self.maximum(upscaled) + 0.05)
        #expect(Self.maximum(s100) > Self.maximum(s0) + 0.01)
        // The dark ring around it stays a fraction of the dot: at most a quarter at the default, two fifths at the top
        #expect(Self.minimum(s0) > 0.5 - 0.2 * 0.25, "Sharpness 0: \((0.5 - Self.minimum(s0)) / 0.2)")
        #expect(Self.minimum(s100) > 0.5 - 0.2 * 0.4, "Sharpness 100: \((0.5 - Self.minimum(s100)) / 0.2)")
    }

    @Test func theHaloOfAHardEdgeIsBounded() {
        // A hard edge 0.2 | 0.8 upscaled 2x: beyond each side Pearl overshoots no more than its sharpen at the net's strongest
        // (without the gate) plus the clarity's soft limit (amount × knee) and the residual's bound
        let edge = Self.grey(24, 16) { x, _ in x < 12 ? 0.2 : 0.8 }
        var sharp = Picture(width: edge.width, height: edge.height)
        for y in 0..<edge.height {
            for x in 0..<edge.width {
                for c in 0..<3 {
                    sharp.set(c, x, y, PearlFilter.sharpen(
                        edge.at(c, x, y), edge.at(c, x, y - 1), edge.at(c, x - 1, y), edge.at(c, x + 1, y), edge.at(c, x, y + 1),
                        NacreNet.detailMax))
                }
            }
        }
        let strongest = Self.plain(sharp, 48, 32)
        let cap = (NacreNet.clarityMax + NacreNet.sharpnessClarity) * PearlFilter.clarityKnee + NacreNet.residualMax
        for qn in Self.qns {
            for sharpness: Float in [0, 1] {
                let pearl = Self.pearl(edge, 48, 32, sharpness, qn)
                let at = "Sharpness \(sharpness), qn \(qn): "
                #expect(Self.minimum(pearl) >= Self.minimum(strongest) - cap, "\(at)\((0.2 - Self.minimum(pearl)) / 0.6)")
                #expect(Self.maximum(pearl) <= Self.maximum(strongest) + cap, "\(at)\((Self.maximum(pearl) - 0.8) / 0.6)")
            }
        }
    }

    @Test func anEdgeBetweenBlackAndWhiteGetsNoRingFromTheDetailStep() {
        // No room below black or above white: the sharpen and the clarity leave it as the plain upscale has it
        let edge = Self.grey(24, 16) { x, _ in x < 12 ? 0 : 1 }
        let upscaled = Self.plain(edge, 48, 32)
        for strength: Float in [0, 0.7, NacreNet.detailMax] {
            #expect(PearlFilter.upscale(Self.detail(PearlFilter.deblock(edge), strength, 0.95), 48, 32).planes[1]
                == upscaled.planes[1], "\(strength)")
        }
    }

    @Test func theGateOpensBetweenOneAndSixCodeValuesScaledByTheNet() {
        #expect(PearlFilter.gate(0, 1) == 0)
        #expect(PearlFilter.gate(1 / 255, 1) == 0)
        #expect(abs(PearlFilter.gate(3.5 / 255, 1) - 0.5) <= 1e-6)
        #expect(PearlFilter.gate(6 / 255, 1) == 1)
        #expect(PearlFilter.gate(0.5, 1) == 1)
        // At gate scale 2 it opens between 2 and 12 code values
        #expect(PearlFilter.gate(2 / 255, 2) == 0)
        #expect(abs(PearlFilter.gate(7 / 255, 2) - 0.5) <= 1e-6)
        #expect(PearlFilter.gate(12 / 255, 2) == 1)
    }

    @Test func theClaritysLocalMeanIsTheBoxMipReadBilinearly() {
        // A 9x6 luma ramp: level 2 is 2x1 (sizes rounded down, the odd last column left out), each texel a 4x4 mean
        let ramp = Self.grey(9, 6) { x, y in 0.1 * Float(x) / 8 + 0.02 * Float(y) }
        let mip = PearlFilter.Mip.of(ramp, 2)
        #expect(mip.width == 2 && mip.height == 1)
        let size = PearlFilter.Mip.size(width: 9, height: 6, level: 2)
        #expect(size.width == 2 && size.height == 1)
        #expect(abs(mip.luma[0] - (ramp.luma(0, 0) + 0.1 * 1.5 / 8 + 0.02 * 1.5)) <= 1e-6)
        // Half way between the two texels' centres the read is their mean; beyond the outer centres it repeats the edge
        #expect(abs(mip.sample(0.5, 0.5) - (mip.luma[0] + mip.luma[1]) / 2) <= 1e-6)
        #expect(abs(mip.sample(0.1, 0.5) - mip.luma[0]) <= 1e-6)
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
            "GATE_LOW": PearlFilter.gateLow, "GATE_HIGH": PearlFilter.gateHigh, "MAX_PEAK": PearlFilter.maxPeak,
            "MIN_MAX": PearlFilter.minMax, "CLARITY_LEVEL": Float(PearlFilter.clarityLevel), "CLARITY_KNEE": PearlFilter.clarityKnee,
            "DETAIL_MAX": NacreNet.detailMax, "GATE_SCALE": NacreNet.gateScale, "CLARITY_MAX": NacreNet.clarityMax,
            "RESIDUAL_MAX": NacreNet.residualMax, "SHARPNESS_DETAIL": NacreNet.sharpnessDetail,
            "SHARPNESS_CLARITY": NacreNet.sharpnessClarity, "DEBLOCK_MAX": NacreNet.deblockMax, "SMOOTH_MAX": NacreNet.smoothMax,
            "FEATURES": Float(NacreNet.featureCount), "FEATURE_SCALE": NacreNet.featureScale, "GRID": Float(NacreNet.grid),
            "MAX_CHANNELS": Float(NacreNet.maxChannels), "MAX_HEADS": Float(NacreNet.parameterCount + NacreNet.residualCount),
            "TILE": Float(MetalPearl.tile),
            // The steps around the net (PearlSteps)
            "CDEF_BLOCK": Float(PearlSteps.cdefBlock), "CDEF_CELL": Float(PearlSteps.cdefCell),
            "CDEF_SECONDARY": PearlSteps.cdefSecondary, "CDEF_DAMPING": PearlSteps.cdefDamping,
            "CDEF_EDGE_LO": PearlSteps.cdefEdgeLo, "CDEF_EDGE_HI": PearlSteps.cdefEdgeHi, "CARRY_LIMIT": PearlSteps.carryLimit,
            "CARRY_ENERGY_LO": PearlSteps.carryEnergyLo, "CARRY_ENERGY_HI": PearlSteps.carryEnergyHi,
            "CARRY_FLOOR": PearlSteps.carryFloor, "DEBAND_RADIUS": PearlSteps.debandRadius,
            "DEBAND_DITHER": PearlSteps.debandDither, "GRAIN_MID_LO": PearlSteps.grainMidLo, "GRAIN_MID_HI": PearlSteps.grainMidHi,
            "GRAIN_RATIO_LO": PearlSteps.grainRatioLo, "GRAIN_RATIO_HI": PearlSteps.grainRatioHi,
            "GRAIN_EDGE_LO": PearlSteps.grainEdgeLo, "GRAIN_EDGE_HI": PearlSteps.grainEdgeHi, "GRAIN_FLOOR": PearlSteps.grainFloor,
            "GRAIN_TILE": Float(PearlSteps.grainTileSize), "GRAIN_DARK_LO": PearlSteps.grainDarkLo,
            "GRAIN_DARK_HI": PearlSteps.grainDarkHi,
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

        // The CDEF's directions, two cells per block each way, the cells around the block its apron
        #expect(PearlSteps.cdefBlock == 2 * PearlSteps.cdefCell && PearlSteps.cdefApron == PearlSteps.cdefCell)
        let dirs = try #require(source.firstMatch(of: /constant int4 CDEF_DIRS\[8\] = \{([^;]*)\};/))
        let fours = String(dirs.1).matches(of: /int4\((-?\d+), (-?\d+), (-?\d+), (-?\d+)\)/)
            .map { [Int(String($0.1))!, Int(String($0.2))!, Int(String($0.3))!, Int(String($0.4))!] }
        #expect(fours == PearlSteps.cdefDirs)
        // The hash's multipliers are the reference's
        for k in ["0x8DA6B343u", "0xD8163841u", "0xCB1AB31Fu", "0x7FEB352Du", "0x846CA68Bu"] { #expect(source.contains(k), "\(k)") }
    }
}
