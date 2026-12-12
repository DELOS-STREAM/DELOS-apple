import CoreVideo
import Foundation
import Testing
@testable import DelosMedia

/// DELOS Pearl's steps around the net (``PearlSteps``, the CPU reference of the step kernels), ported from DELOS for
/// Android's PearlStepsTest: their behaviour on small synthetic pictures, and the reference against PyTorch (Android's
/// `tools/pearl/pearlsteps.py`, through `Fixtures/pearl_steps_golden.json`, Android's `pearl_steps_golden.json` from
/// `tools/pearl/steps_golden.py`). PearlFilterTests checks the kernels carry the constants, PearlTests the kernels against
/// this reference.
@Suite struct PearlStepsTests {
    typealias Picture = PearlFilter.Picture

    static func grey(_ w: Int, _ h: Int, _ shade: (Int, Int) -> Float) -> Picture {
        var p = Picture(width: w, height: h)
        for y in 0..<h { for x in 0..<w { for c in 0..<3 { p.set(c, x, y, shade(x, y)) } } }
        return p
    }

    /// The largest |a − b| of the green planes over the pixels where `where` holds.
    static func largestDifference(_ a: Picture, _ b: Picture, _ where: (Int, Int) -> Bool) -> Float {
        var most: Float = 0
        for y in 0..<a.height { for x in 0..<a.width where `where`(x, y) { most = max(most, abs(a.at(1, x, y) - b.at(1, x, y))) } }
        return most
    }

    /// RMS of the green plane's difference from its 3 × 3 mean over a region: the fine detail there.
    static func fineEnergy(_ p: Picture, _ x0: Int, _ y0: Int, _ x1: Int, _ y1: Int) -> Float {
        var sum = 0.0, n = 0
        for y in y0..<y1 {
            for x in x0..<x1 {
                var mean: Float = 0
                for j in -1...1 { for i in -1...1 { mean += p.at(1, x + i, y + j) / 9 } }
                sum += Double((p.at(1, x, y) - mean) * (p.at(1, x, y) - mean))
                n += 1
            }
        }
        return Float((sum / Double(n)).squareRoot())
    }

    // MARK: Per frame

    @Test func everyQuantiserStepIsOffWhileTheQuantiserIsUnknown() {
        #expect(PearlSteps.sigma(0) == 0)
        #expect(PearlSteps.cdefStrength(0, PearlSteps.cdefStrength) == 0)
        #expect(PearlSteps.debandThreshold(0, 3) == 0)
        // At QP 28 (Qstep 16): sigma 0.4 x 16^0.65 = 2.43 code values, CDEF at 4, deband (when on) at k code values
        #expect(abs(PearlSteps.sigma(16) - 0.4 * Float(pow(16.0, 0.65)) / 255) <= 1e-7)
        #expect(abs(PearlSteps.cdefStrength(16, PearlSteps.cdefStrength) - 4) <= 1e-6)
        #expect(PearlSteps.cdefStrength(1000, PearlSteps.cdefStrength) == PearlSteps.cdefMax)
        #expect(abs(PearlSteps.debandThreshold(16, 3) - 3 / 255) <= 1e-7)
        #expect(abs(PearlSteps.debandThreshold(200, 3) - PearlSteps.debandMax / 255) <= 1e-7)
        // Deband and grain ship off, the QP gate scaling too
        #expect(PearlSteps.debandThreshold(16, PearlSteps.debandK) == 0)
        #expect(PearlSteps.grainAmplitude == 0)
        #expect(PearlSteps.qpScale(40, 10, PearlSteps.qpGateExp) == 1)
    }

    @Test func theQpGateScaleFollowsThePicturesQuantiserWithinItsBounds() {
        #expect(abs(PearlSteps.qpScale(24, 16, 1) - 1.5) <= 1e-6)
        #expect(PearlSteps.qpScale(64, 16, 1) == PearlSteps.qpScaleMax)
        #expect(PearlSteps.qpScale(4, 16, 1) == PearlSteps.qpScaleMin)
        #expect(abs(PearlSteps.qpScale(32, 16, 0.5) - Float(2.0.squareRoot())) <= 1e-6)
        #expect(PearlSteps.qpScale(0, 16, 1) == 1) // the picture's quantiser unknown
        // The deblocking keeps a 0.07 step on the grid at scale 1 and smooths it at scale 1.5 (limit 0.09)
        let step = Self.grey(16, 8) { x, _ in x < 8 ? 0.4 : 0.47 }
        #expect(PearlFilter.deblock(step, scale: 1).planes[1] == step.planes[1])
        #expect(PearlFilter.deblock(step, scale: 1.5).at(1, 7, 3) > 0.4)
    }

    // MARK: CDEF

    /// A block's 16 × 16 window of lumas (with the apron).
    static func block(_ shade: (Int, Int) -> Float) -> [Float] {
        var b = [Float](repeating: 0, count: 256)
        for r in 0..<16 { for c in 0..<16 { b[r * 16 + c] = shade(c, r) / 255 } }
        return b
    }

    @Test func theDirectionFollowsTheLinesOfTheBlock() {
        // Lines along each direction: columns (6), rows (2), the diagonals rising (0) and falling (4) to the right
        #expect(PearlSteps.cdefDirection(Self.block { x, _ in x % 4 < 2 ? 200 : 60 }, 16) == 6)
        #expect(PearlSteps.cdefDirection(Self.block { _, y in y % 4 < 2 ? 200 : 60 }, 16) == 2)
        #expect(PearlSteps.cdefDirection(Self.block { x, y in (x + y) % 4 < 2 ? 200 : 60 }, 16) == 0)
        #expect(PearlSteps.cdefDirection(Self.block { x, y in (x - y + 16) % 4 < 2 ? 200 : 60 }, 16) == 4)
        // A flat block ties everywhere: the first direction
        #expect(PearlSteps.cdefDirection(Self.block { _, _ in 128 }, 16) == 0)
    }

    @Test func onlyBlocksNearAnEdgeAreFlagged() {
        // An edge between columns 19 and 20: only the block of columns 16..23 holds it; the blocks beside it reach 19 and
        // 20 with their 4 px apron, each on its side
        let codes = PearlSteps.cdefCodes(Self.grey(40, 16) { x, _ in x < 20 ? 0.2 : 0.6 })
        #expect(codes.count == 5 * 2)
        for by in 0..<2 { #expect(Array(codes[(by * 5)..<(by * 5 + 5)]) == [0, 0, 1 + 6, 0, 0]) }
        // A step of 0.07 (below cdefEdgeLo) is no edge for the filter
        #expect(PearlSteps.cdefCodes(Self.grey(16, 8) { x, _ in x < 8 ? 0.3 : 0.37 })[0] == 0)
    }

    @Test func constrainKeepsSmallDifferencesAndDropsLargeOnes() {
        #expect(abs(PearlSteps.constrain(2, 6) - 2) <= 1e-6)
        #expect(abs(PearlSteps.constrain(-2, 6) + 2) <= 1e-6)
        // Strength 6, damping 4: above about 6 code values the tap stops counting
        #expect(PearlSteps.constrain(40, 6) == 0)
        #expect(PearlSteps.constrain(5, 0) == 0)
    }

    @Test func ringingNextToAnEdgeShrinksAndTextureAwayFromEdgesStays() {
        // A hard edge between columns 19 and 20 with mosquito noise of ±3 code values along it (columns 16..23, the sign
        // changing row by row), and fine texture of ±3 code values far from it (columns 32..47)
        let ideal: (Int, Int) -> Float = { x, _ in x < 20 ? 0.25 : 0.65 }
        let input = Self.grey(48, 16) { x, y in
            var v = ideal(x, y)
            if x >= 16 && x < 24 { v += (y % 2 == 0 ? 3 : -3) / 255 }
            if x >= 32 { v += ((x / 2 + y / 2) % 2 == 0 ? 3 : -3) / 255 }
            return v
        }
        let clean = Self.grey(48, 16, ideal)
        let m = [Float](repeating: 0, count: 48 * 16)
        let strength = PearlSteps.cdefStrength(32, PearlSteps.cdefStrength)
        let codes = PearlSteps.cdefCodes(input)
        #expect(codes[2] == 1 + 6) // the edge's block, vertical
        #expect(PearlSteps.smooth(input, nil, 0, m).planes[1] == input.planes[1])
        let cdef = PearlSteps.smooth(input, codes, strength, m)
        // Within two pixels of the edge the noise drops to under a third
        let near: (Int, Int) -> Bool = { x, y in x >= 18 && x < 22 && y >= 2 && y < 14 }
        let before = Self.largestDifference(input, clean, near), after = Self.largestDifference(cdef, clean, near)
        #expect(abs(before - 3 / 255) <= 1e-6)
        #expect(after < before / 3, "ring \(after / before)")
        // The texture far from the edge is untouched, the edge's step stays
        #expect(Self.largestDifference(input, cdef) { x, _ in x >= 24 } == 0)
        #expect(abs(cdef.at(1, 20, 8) - cdef.at(1, 19, 8) - 0.4) <= 0.01)
        // Black stays black
        let black = Self.grey(24, 16) { _, _ in 0 }
        #expect(PearlSteps.smooth(black, PearlSteps.cdefCodes(black), strength, [Float](repeating: 0, count: 24 * 16)).planes[1]
            == black.planes[1])
    }

    // MARK: Still blend

    @Test func aStillPictureIsBlendedWithThePreviousOneAndAMovedOneIsNot() {
        // The previous picture 3 code values darker everywhere; the right half of the new one moved (a step there)
        let before = Self.grey(32, 16) { _, _ in 0.4 }
        let now = Self.grey(32, 16) { x, y in x >= 16 && y >= 8 ? 0.7 : 0.4 + 3 / 255 }
        let a = PearlFilter.Mip.of(now, 2), b = PearlFilter.Mip.of(before, 2)
        let change = PearlSteps.change(a, b)
        let out = PearlSteps.still(now, before, change, a.width, a.height, 64, PearlSteps.stillBlend)
        // ...at Qstep 64 (t 4.4 code values) the 3 code values are still: half way to the previous picture
        #expect(abs(out.at(1, 2, 2) - (0.4 + 1.5 / 255)) <= 1e-6)
        // Next to the moved block nothing is blended
        #expect(abs(out.at(1, 24, 12) - 0.7) <= 1e-6)
        // At Qstep 8 (2t 2.3 code values) the 3 code values are change: nothing is blended
        let strict = PearlSteps.still(now, before, change, a.width, a.height, 8, PearlSteps.stillBlend)
        #expect(abs(strict.at(1, 2, 2) - (0.4 + 3 / 255)) <= 1e-6)
        // Without the quantiser, nothing either
        #expect(PearlSteps.still(now, before, change, a.width, a.height, 0, PearlSteps.stillBlend).planes[1] == now.planes[1])
    }

    // MARK: Detail carry

    /// Fine texture of ±amplitude code values (a 2 px checker) on mid grey, shifted right by `shift` px.
    static func texture(_ w: Int, _ h: Int, _ amplitude: Float, _ shift: Int) -> Picture {
        grey(w, h) { x, y in 0.45 + (((x - shift) / 2 + y / 2) % 2 == 0 ? amplitude : -amplitude) / 255 }
    }

    @Test func theHistorysFinerDetailIsCarriedWhereItAgrees() {
        let w = 32, h = 16, n = w * h
        let sharp = Self.texture(w, h, 6, 0), soft = Self.texture(w, h, 2, 0)
        let open = [Float](repeating: 1, count: n), shut = [Float](repeating: 0, count: n), zero = [Int](repeating: 0, count: n)
        let q: Float = 20
        let carried = PearlSteps.carry(soft, open, sharp, zero, zero, q, PearlSteps.carryWeight)
        let before = Self.fineEnergy(soft, 2, 2, w - 2, h - 2), after = Self.fineEnergy(carried, 2, 2, w - 2, h - 2)
        #expect(after > before * 1.5, "carried \(after / before)")
        // Never more than carryLimit per pixel
        #expect(Self.largestDifference(soft, carried) { _, _ in true } <= PearlSteps.carryLimit + 1e-6)
        // Nothing where the gate is shut, where the history has less detail, or without the quantiser
        #expect(PearlSteps.carry(soft, shut, sharp, zero, zero, q, PearlSteps.carryWeight).planes[1] == soft.planes[1])
        #expect(PearlSteps.carry(sharp, open, soft, zero, zero, q, PearlSteps.carryWeight).planes[1] == sharp.planes[1])
        #expect(PearlSteps.carry(soft, open, sharp, zero, zero, 0, PearlSteps.carryWeight).planes[1] == soft.planes[1])
        // A different picture (the coarse bands disagree) carries nothing
        let other = Self.grey(w, h) { x, y in 0.6 + ((x / 2 + y / 2) % 2 == 0 ? 6 : -6) / 255 }
        #expect(PearlSteps.carry(soft, open, other, zero, zero, q, PearlSteps.carryWeight).planes[1] == soft.planes[1])
    }

    @Test func theMotionLinesTheHistoryUp() {
        // The history is the sharp texture 2 px to the left of where it is now: with the motion (content was 2 px left,
        // vx -2) its detail is carried in phase; read in place it is in the opposite phase and lowers the detail
        let w = 32, h = 16, n = w * h
        let now = Self.texture(w, h, 2, 2), before = Self.texture(w, h, 6, 0)
        let open = [Float](repeating: 1, count: n), left = [Int](repeating: -2, count: n), zero = [Int](repeating: 0, count: n)
        let base = Self.fineEnergy(now, 4, 2, w - 4, h - 2)
        let aligned = Self.fineEnergy(PearlSteps.carry(now, open, before, left, zero, 20, PearlSteps.carryWeight), 4, 2, w - 4, h - 2)
        let misaligned = Self.fineEnergy(
            PearlSteps.carry(now, open, before, zero, zero, 20, PearlSteps.carryWeight), 4, 2, w - 4, h - 2)
        #expect(aligned > base * 1.5, "aligned \(aligned / base)")
        #expect(misaligned < aligned * 0.8, "misaligned \(misaligned / base)")
    }

    // MARK: Deband and grain

    @Test func debandSmoothsBandingStepsAndLeavesTexture() {
        // Bands one code value high every 12 px, a strong checker on the right, black at the bottom
        let bands = Self.grey(96, 64) { x, y in
            y >= 40 ? 0 : x < 64 ? 0.3 + Float(x / 12) / 255 : ((x + y) % 2 == 0 ? 0.6 : 0.4)
        }
        let threshold = PearlSteps.debandThreshold(32, 3)
        // The band edge at column 24 (1 code value): the means of five columns either side, over rows 8..31
        var left: Float = 0, right: Float = 0
        for y in 8..<32 {
            for i in 0..<5 {
                left += PearlSteps.deband(bands, 19 + i, y, threshold)[1] / 120
                right += PearlSteps.deband(bands, 24 + i, y, threshold)[1] / 120
            }
        }
        #expect((right - left) * 255 < 0.6, "step \((right - left) * 255)")
        for x in 70..<90 { #expect(PearlSteps.deband(bands, x, 20, threshold)[1] == bands.at(1, x, 20)) }
        // A perfectly flat area (black, beyond the taps' reach of anything else) gets no dither
        for x in 0..<96 { #expect(PearlSteps.deband(bands, x, 60, threshold)[1] == 0) }
        // The pattern is fixed: the same pixel gives the same value every time
        #expect(PearlSteps.deband(bands, 30, 21, threshold) == PearlSteps.deband(bands, 30, 21, threshold))
    }

    @Test func grainLandsOnSmearedTextureOnlyAndNotOnBlack() {
        // Left: flat; middle: soft blobs (mid-sized structure, no fine band); right: black
        let p = Self.grey(48, 16) { x, y in
            x < 16 ? 0.5 : x < 32 ? 0.5 + 0.08 * Float(sin(Double(x) * .pi / 6) * sin(Double(y) * .pi / 6)) : 0
        }
        let smear = PearlSteps.grainSmear(p, 16)
        let out = PearlSteps.grain(p, smear, 24, 8, 3 / 255, 7)
        #expect(Self.largestDifference(p, out) { x, _ in x < 10 || x >= 38 } == 0)
        #expect(Self.largestDifference(p, out) { x, _ in x >= 18 && x < 30 } > 0.5 / 255)
        #expect(PearlSteps.grain(p, smear, 24, 8, 0, 7).planes[1] == p.planes[1])
        // The tile is unit RMS and its offset moves every picture
        let energy = PearlSteps.grainTile().reduce(0.0) { $0 + Double($1 * $1) }
        let size = Double(PearlSteps.grainTileSize * PearlSteps.grainTileSize)
        #expect(abs((energy / size).squareRoot() - 1) <= 1e-4)
        #expect(PearlSteps.grainOffset(1) != PearlSteps.grainOffset(2))
    }

    // MARK: Reuse of a near-empty frame

    /// A two-plane 8-bit 4:2:0 frame of `width` × `height`, luma `y(x, y)`, chroma 128.
    static func frame(_ width: Int, _ height: Int, _ y: (Int, Int) -> UInt8) throws -> CVPixelBuffer {
        var made: CVPixelBuffer?
        CVPixelBufferCreate(kCFAllocatorDefault, width, height, kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange, nil, &made)
        let buffer = try #require(made)
        CVPixelBufferLockBaseAddress(buffer, [])
        defer { CVPixelBufferUnlockBaseAddress(buffer, []) }
        let luma = try #require(CVPixelBufferGetBaseAddressOfPlane(buffer, 0)).assumingMemoryBound(to: UInt8.self)
        let chroma = try #require(CVPixelBufferGetBaseAddressOfPlane(buffer, 1)).assumingMemoryBound(to: UInt8.self)
        let lumaRow = CVPixelBufferGetBytesPerRowOfPlane(buffer, 0), chromaRow = CVPixelBufferGetBytesPerRowOfPlane(buffer, 1)
        for row in 0..<height { for x in 0..<width { luma[row * lumaRow + x] = y(x, row) } }
        for row in 0..<CVPixelBufferGetHeightOfPlane(buffer, 1) { for x in 0..<(2 * CVPixelBufferGetWidthOfPlane(buffer, 1)) { chroma[row * chromaRow + x] = 128 } }
        return buffer
    }

    @Test func aRepeatThatMovedLittleIsReusedAndOneThatMovedMoreIsNot() throws {
        // A repeat is reused while no sample of the grid moved by 16 code values or more (VideoToolbox's repeats: 6-22 in
        // single pixels); a cursor or a HUD steps by far more
        let base = try Self.frame(256, 144) { x, y in UInt8(60 + (x + y) % 40) }
        let near = try Self.frame(256, 144) { x, y in UInt8(60 + (x + y) % 40 + (x == 0 && y == 0 ? 15 : 0)) }
        let far = try Self.frame(256, 144) { x, y in UInt8(60 + (x + y) % 40 + (x == 0 && y == 0 ? 16 : 0)) }
        var change = PictureChange()
        let first = change.sample(base)
        #expect(!first) // no reference yet
        change.keepNewest()
        let nearComparable = change.sample(near)
        #expect(nearComparable)
        change.compareNewest()
        #expect(change.difference.largest == 15 && change.difference.below(PearlSteps.reuseMaxChange))
        let farComparable = change.sample(far)
        #expect(farComparable)
        change.compareNewest()
        #expect(change.difference.largest == 16 && !change.difference.below(PearlSteps.reuseMaxChange))
        #expect(change.difference.changed == 1)
        // A frame of another size starts over
        let other = try Self.frame(128, 72) { _, _ in 60 }
        let resized = change.sample(other)
        #expect(!resized)
    }

    // MARK: The whole picture

    static let net = try! PearlNet.shipped()

    @Test func withoutTheQuantiserPearlIsAsBefore() {
        let input = Self.synthetic(7, 32, 24)
        var history = PearlSteps.History()
        let zero = [Int](repeating: 0, count: 32 * 24)
        for frame in 0..<2 {
            let steps = PearlSteps.frame(
                input, 48, 36, 0, Self.net, false, PearlQuality.usual, 0, 0, &history, zero, zero, frame)
            #expect(PearlFilter.run(input, 48, 36, 0, Self.net, false, PearlQuality.usual).planes[1] == steps.planes[1])
        }
    }

    @Test func blackStaysBlackAndFlatStaysFlatWithEveryStepOn() {
        var all = PearlSteps.Tuning()
        all.grain = 1.5 / 255
        all.deband = 3
        all.qpGateExp = 1
        let zero = [Int](repeating: 0, count: 32 * 16)
        for hdr in [false, true] {
            for level: Float in [0, 0.37] {
                let input = Self.grey(32, 16) { _, _ in level }
                var history = PearlSteps.History()
                for frame in 0..<3 {
                    let out = PearlSteps.frame(input, 48, 24, 1, Self.net, hdr, 0, 20, 28, &history, zero, zero, frame, all)
                    for v in out.planes[1] {
                        if level == 0 { #expect(v == 0) } else { #expect(abs(v - level) <= 0.3 / 255) }
                    }
                }
            }
        }
    }

    // MARK: Against PyTorch

    static let gain: [Double] = [1, 0.9, 0.8], offset: [Double] = [0, 0.03, 0.05]

    /// steps_golden.synthetic: an 8-bit picture with an edge, ringing, texture, a ramp and the hash's noise.
    static func synthetic(_ seed: Int, _ w: Int, _ h: Int) -> Picture {
        var p = Picture(width: w, height: h)
        for y in 0..<h {
            for x in 0..<w {
                var base = (Double(x) < 0.45 * Double(w) ? 0.25 : 0.7)
                    + (abs(Double(x) - 0.45 * Double(w)) < 4 ? 0.04 * sin(Double(x) * 1.7) : 0)
                if Double(x) > 0.7 * Double(w) && Double(y) > 0.3 * Double(h) { base += 0.03 * sin(Double(x) * 2.1) * cos(Double(y) * 1.3) }
                base += 0.1 * Double(y) / Double(h)
                for c in 0..<3 {
                    let noise = (Double(PearlSteps.unit(PearlSteps.hash(x, y, seed * 3 + c))) - 0.5) * 3 / 255
                    let v = min(max(base * gain[c] + offset[c] + noise, 0), 1)
                    p.set(c, x, y, Float((v * 255 + 0.5).rounded(.down) / 255))
                }
            }
        }
        return p
    }

    private struct Golden: Decodable {
        let width: Int, height: Int
        let codes: [Int], grainOffset: [Int32]
        let hashes: [[Int64]]
        let cdefStrength: Float, meanQstep: Float, debandThreshold: Float
        let smoothed: [Float], change: [Float], still: [Float], carry: [Float], deband: [Float], smear: [Float]
        let grainTile: [Float], grained: [Float]
    }

    /// The largest difference of a picture from its golden planes (R, G, B, each row by row).
    static func difference(_ expected: [Float], _ actual: Picture) -> Float {
        let n = actual.width * actual.height
        guard expected.count == 3 * n else { return .infinity }
        var most: Float = 0
        for c in 0..<3 { for i in 0..<n { most = max(most, abs(expected[c * n + i] - actual.planes[c][i])) } }
        return most
    }

    static func largest(_ a: [Float], _ b: [Float]) -> Float {
        a.count == b.count ? zip(a, b).map { abs($0 - $1) }.max() ?? 0 : .infinity
    }

    @Test func theReferenceMatchesPyTorch() throws {
        let g = try JSONDecoder().decode(Golden.self, from: Fixtures.data("pearl_steps_golden.json"))
        let w = g.width, h = g.height, n = w * h
        for e in g.hashes { #expect(Int64(Int32(bitPattern: PearlSteps.hash(Int(e[0]), Int(e[1]), Int(e[2])))) == e[3]) }
        let x1 = Self.synthetic(1, w, h)
        let codes = PearlSteps.cdefCodes(x1)
        #expect(codes == g.codes)
        let m = (0..<n).map { Float(0.2 + 0.2 * sin(Double($0) / 7)) }
        let smoothed = Self.difference(g.smoothed, PearlSteps.smooth(x1, codes, g.cdefStrength, m))
        #expect(smoothed <= 2e-6, "smoothed \(smoothed * 255) code values")

        let before = Self.synthetic(2, w, h), right = Self.synthetic(3, w, h)
        var now = before
        for c in 0..<3 { for y in 0..<h { for x in (w / 2)..<w { now.set(c, x, y, right.at(c, x, y)) } } }
        let a = PearlFilter.Mip.of(now, 2), b = PearlFilter.Mip.of(before, 2)
        let change = PearlSteps.change(a, b)
        #expect(Self.largest(g.change, change) <= 2e-6)
        let still = Self.difference(g.still, PearlSteps.still(now, before, change, a.width, a.height, g.meanQstep, PearlSteps.stillBlend))
        #expect(still <= 2e-6, "still \(still * 255) code values")

        let gate = (0..<n).map { Float($0 % 5) / 4 }
        let vx = (0..<n).map { ($0 % w) / 8 % 3 - 1 }, vy = (0..<n).map { ($0 / w) / 8 % 2 }
        let carry = Self.difference(
            g.carry, PearlSteps.carry(Self.synthetic(4, w, h), gate, Self.synthetic(5, w, h), vx, vy, g.meanQstep, PearlSteps.carryWeight))
        #expect(carry <= 2e-6, "carry \(carry * 255) code values")

        var debanded = Picture(width: w, height: h)
        for y in 0..<h {
            for x in 0..<w {
                let rgb = PearlSteps.deband(x1, x, y, g.debandThreshold)
                for c in 0..<3 { debanded.set(c, x, y, rgb[c]) }
            }
        }
        let deband = Self.difference(g.deband, debanded)
        #expect(deband <= 1e-5, "deband \(deband * 255) code values")

        let final = Self.synthetic(6, w, h)
        let smear = PearlSteps.grainSmear(final, g.meanQstep)
        #expect(Self.largest(g.smear, smear) <= 2e-6)
        let tile = PearlSteps.grainTile()
        #expect(Self.largest(g.grainTile, Array(tile[0..<g.grainTile.count])) <= 2e-5)
        #expect([PearlSteps.grainOffset(5).x, PearlSteps.grainOffset(5).y] == g.grainOffset)
        let bw = w * 3 / 2, bh = h * 3 / 2
        var big = Picture(width: bw, height: bh)
        for c in 0..<3 {
            for y in 0..<bh {
                for x in 0..<bw {
                    big.set(c, x, y, PearlFilter.bilinear(
                        final.planes[c], w, h, (Float(x) + 0.5) / Float(bw), (Float(y) + 0.5) / Float(bh)))
                }
            }
        }
        let grained = Self.difference(g.grained, PearlSteps.grain(big, smear, (w + 1) / 2, (h + 1) / 2, 3 / 255, 5))
        #expect(grained <= 2e-5, "grain \(grained * 255) code values")
    }
}
