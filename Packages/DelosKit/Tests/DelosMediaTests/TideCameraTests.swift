import Foundation
import Testing
@testable import DelosMedia

/// DELOS Tide's robust camera fit. Ported from Android `TideCameraTest.java` with the same numbers (and `java.util.Random`).
@Suite struct TideCameraTests {
    static let LW = 960.0, LH = 536.0

    /// `java.util.Random`, bit for bit, so the vectors match Android's test.
    struct JavaRandom {
        private var seed: UInt64
        private var nextNextGaussian: Double?
        init(_ seed: Int64) { self.seed = (UInt64(bitPattern: seed) ^ 0x5DEECE66D) & ((1 << 48) - 1) }
        private mutating func next(_ bits: Int) -> Int64 {
            seed = (seed &* 0x5DEECE66D &+ 0xB) & ((1 << 48) - 1)
            return Int64(Int32(truncatingIfNeeded: Int64(seed >> (48 - bits))))
        }
        mutating func nextDouble() -> Double {
            Double((next(26) << 27) + next(27)) * 0x1.0p-53
        }
        mutating func nextGaussian() -> Double {
            if let g = nextNextGaussian { nextNextGaussian = nil; return g }
            var v1 = 0.0, v2 = 0.0, s = 0.0
            repeat {
                v1 = 2 * nextDouble() - 1
                v2 = 2 * nextDouble() - 1
                s = v1 * v1 + v2 * v2
            } while s >= 1 || s == 0
            let multiplier = (-2 * log(s) / s).squareRoot()
            nextNextGaussian = v2 * multiplier
            return v1 * multiplier
        }
    }

    /// The search grid's block centres (32 luma px blocks, 30 × 16).
    static func grid() -> (x: [Double], y: [Double]) {
        var x = [Double](repeating: 0, count: 480), y = x
        for j in 0..<16 { for i in 0..<30 { x[j * 30 + i] = (Double(i) + 0.5) * 32; y[j * 30 + i] = (Double(j) + 0.5) * 32 } }
        return (x, y)
    }

    /// A camera turning fast and rolling a little: a homography, its motion at the grid, a third of the vectors replaced by noise.
    @Test func recoversAFastTurnDespiteWrongVectors() {
        let truth = [0.995, -0.02, -0.07, 0.02, 0.995, 0.03, 0.01, -0.005]
        let g = Self.grid()
        var vx = [Double](repeating: 0, count: 480), vy = vx, w = vx
        var random = JavaRandom(7)
        for i in 0..<480 {
            let v = TideCamera.motion(truth, x: g.x[i], y: g.y[i], lw: Self.LW, lh: Self.LH)
            let wrong = i % 3 == 0
            vx[i] = wrong ? random.nextDouble() * 140 - 70 : v.x + random.nextGaussian() * 0.5
            vy[i] = wrong ? random.nextDouble() * 110 - 55 : v.y + random.nextGaussian() * 0.5
            w[i] = 0.5 + random.nextDouble() * 0.5
        }
        let h = TideCamera.fitCamera(vx: vx, vy: vy, x: g.x, y: g.y, w: w, lw: Self.LW, lh: Self.LH)
        for i in 0..<480 {
            let v = TideCamera.motion(truth, x: g.x[i], y: g.y[i], lw: Self.LW, lh: Self.LH)
            let got = TideCamera.motion(h, x: g.x[i], y: g.y[i], lw: Self.LW, lh: Self.LH)
            #expect(abs(v.x - got.x) <= 1.0)
            #expect(abs(v.y - got.y) <= 1.0)
        }
        let centre = TideCamera.motion(truth, x: Self.LW / 2, y: Self.LH / 2, lw: Self.LW, lh: Self.LH)
        #expect(abs(centre.x) > Double(TideCamera.CAP_X), "the turn is beyond the driver's reach")
    }

    /// Vectors no model can explain within the search's reach (a scene cut): the fit falls back to a plain shift inside it.
    @Test func fallsBackToAShiftWithinReachOnNoise() {
        let g = Self.grid()
        var vx = [Double](repeating: 0, count: 480), vy = vx
        let w = [Double](repeating: 1, count: 480)
        var random = JavaRandom(3)
        for i in 0..<480 {
            vx[i] = (g.x[i] - Self.LW / 2) * 0.6 + random.nextGaussian() * 40
            vy[i] = (g.y[i] - Self.LH / 2) * -0.6 + random.nextGaussian() * 40
        }
        let h = TideCamera.fitCamera(vx: vx, vy: vy, x: g.x, y: g.y, w: w, lw: Self.LW, lh: Self.LH)
        for i in 0..<480 {
            let got = TideCamera.motion(h, x: g.x[i], y: g.y[i], lw: Self.LW, lh: Self.LH)
            #expect(abs(got.x) <= TideCamera.LIMIT_X && abs(got.y) <= TideCamera.LIMIT_Y)
        }
    }

    /// Most vectors agree on a wrong shift but carry almost no weight: the fit follows the weighted camera motion.
    @Test func followsThePriorWeightsOverAWrongMajority() {
        let truth = [0.99, 0.01, 0.05, -0.01, 0.99, -0.02, 0, 0]
        let g = Self.grid()
        var vx = [Double](repeating: 0, count: 480), vy = vx, w = vx
        for i in 0..<480 {
            let v = TideCamera.motion(truth, x: g.x[i], y: g.y[i], lw: Self.LW, lh: Self.LH)
            let wrong = i % 5 != 0
            vx[i] = wrong ? -40 : v.x
            vy[i] = wrong ? 30 : v.y
            w[i] = wrong ? 0.01 : 1
        }
        let h = TideCamera.fitCamera(vx: vx, vy: vy, x: g.x, y: g.y, w: w, lw: Self.LW, lh: Self.LH)
        for i in 0..<480 {
            let v = TideCamera.motion(truth, x: g.x[i], y: g.y[i], lw: Self.LW, lh: Self.LH)
            let got = TideCamera.motion(h, x: g.x[i], y: g.y[i], lw: Self.LW, lh: Self.LH)
            #expect(abs(v.x - got.x) <= 1.0)
            #expect(abs(v.y - got.y) <= 1.0)
        }
    }

    /// The fast-pair decision on the field statistics (Android `TideCamera.java:164-165`).
    @Test func decidesAFastPairOnMeanLengthOrEdgeShare() {
        #expect(!TideCamera.isFast(lengthSum: 19.9 * 100, capCount: 14, count: 100))
        #expect(TideCamera.isFast(lengthSum: 20 * 100, capCount: 0, count: 100))
        #expect(TideCamera.isFast(lengthSum: 0, capCount: 15, count: 100))
        #expect(!TideCamera.isFast(lengthSum: 0, capCount: 0, count: 0))
    }
}
