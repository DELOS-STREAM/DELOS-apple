import Foundation

/// DELOS Tide on fast camera motion: the CPU part (constants, the fast-pair decision and the robust camera fit).
/// Ported 1:1 from Android `TideCamera.java`; the GPU search passes live in the Metal side.
///
/// On a pair the field shows as fast, the camera's motion is found with a 32 × 32 luma px block search over ±72 × ±56 luma px,
/// and a robust homography is fitted to its 480 vectors here.
enum TideCamera {
    /// A pair is fast when its field's mean vector length reaches this (luma px) or this share of its vectors are at the
    /// search's edge. Android `TideCamera.java:26`.
    static let FAST_MEAN: Float = 20, FAST_CAP_SHARE: Float = 0.15
    /// A vector at least this long on an axis is at the driver's search edge (luma px). Android `TideCamera.java:28`.
    static let CAP_X: Float = 30, CAP_Y: Float = 25
    /// The search: blocks of 4 × 4 texels at 1/8 size (32 × 32 luma px), full search ±9 × ±7 texels there.
    /// Android `TideCamera.java:30`.
    static let BLOCK = 4, RANGE_X = 9, RANGE_Y = 7
    /// A model moving any block farther than this (luma px) is degenerate: the next simpler model is taken.
    /// Android `TideCamera.java:32`.
    static let LIMIT_X: Double = 100, LIMIT_Y: Double = 80
    /// Sampling strides of the search at 1/2 size and at the luma size (64 of a block's 256 and 1024 texels).
    /// Android `TideCamera.java:34`.
    static let SPARSE_HALF = 2, SPARSE_LUMA = 4

    /// The fast-pair decision from the field statistics (summed vector length, vectors at the search's edge, vectors).
    /// Android `TideCamera.java:164-165`.
    static func isFast(lengthSum: Float, capCount: Float, count: Float) -> Bool {
        let n = max(1, count), mean = lengthSum / n, capShare = capCount / n
        return mean >= FAST_MEAN || capShare >= FAST_CAP_SHARE
    }

    /// A robust homography fit to vectors (`vx`, `vy`, luma px, newer(x) ≈ older(x − v)) at points (`x`, `y`, luma px) with
    /// prior weights `w`: started from the weighted median vector, IRLS with Cauchy weights on the vector residual (σ 16, 8, 4,
    /// then 2 until it settles), on coordinates normalised to the luma width; points without weight are left out. Falls back to
    /// an affine, a similarity and a translation model when a fit would move a block farther than the search can reach.
    /// Returned as h0..h7: q = ((h0 p.x + h1 p.y + h2), (h3 p.x + h4 p.y + h5)) / (h6 p.x + h7 p.y + 1); the motion at p is
    /// (p − q) · lw / 2 luma px. Android `TideCamera.java:319`.
    static func fitCamera(vx: [Double], vy: [Double], x: [Double], y: [Double], w: [Double],
                          lw: Double, lh: Double) -> [Double] {
        let s = lw / 2
        var px: [Double] = [], py: [Double] = [], ux: [Double] = [], uy: [Double] = [], w0: [Double] = []
        for i in w.indices where w[i] > 0 {
            px.append((x[i] - lw / 2) / s)
            py.append((y[i] - lh / 2) / s)
            ux.append(vx[i])
            uy.append(vy[i])
            w0.append(w[i])
        }
        let start = translation(weightedMedian(ux, w0), weightedMedian(uy, w0), s)
        if px.isEmpty { return start }
        for kind: Character in ["H", "A", "S"] {
            if let h = fit(ux, uy, px, py, w0, s, kind, start), withinReach(h, x, y, lw, lh) { return h }
        }
        return fit(ux, uy, px, py, w0, s, "T", start) ?? start
    }

    /// The motion at (`x`, `y`) luma px under the homography `h` (fitCamera's form), luma px. Android `TideCamera.java:345`.
    static func motion(_ h: [Double], x: Double, y: Double, lw: Double, lh: Double) -> SIMD2<Double> {
        let s = lw / 2, px = (x - lw / 2) / s, py = (y - lh / 2) / s
        let d = h[6] * px + h[7] * py + 1
        return SIMD2((px - (h[0] * px + h[1] * py + h[2]) / d) * s, (py - (h[3] * px + h[4] * py + h[5]) / d) * s)
    }

    /// Android `TideCamera.java:352`.
    private static func withinReach(_ h: [Double], _ x: [Double], _ y: [Double], _ lw: Double, _ lh: Double) -> Bool {
        for i in x.indices {
            let v = motion(h, x: x[i], y: y[i], lw: lw, lh: lh)
            if !(abs(v.x) <= LIMIT_X && abs(v.y) <= LIMIT_Y) { return false }
        }
        return true
    }

    /// Android `TideCamera.java:361-363`.
    private static let SIGMAS: [Double] = [16, 8, 4, 2, 2, 2, 2]
    private static let H_COLUMNS = [[0, 1, 2, 6, 7], [3, 4, 5, 6, 7]], A_COLUMNS = [[0, 2, 3], [1, 4, 5]],
                       S_COLUMNS = [[0, 2, 3], [1, 2, 3]]

    /// One model kind ("T", "S", "A", "H") fitted by IRLS from `start`, as a homography; nil when a solve fails.
    /// Android `TideCamera.java:369`.
    private static func fit(_ vx: [Double], _ vy: [Double], _ px: [Double], _ py: [Double], _ w0: [Double], _ s: Double,
                            _ kind: Character, _ start: [Double]) -> [Double]? {
        let n = vx.count
        let m = kind == "T" ? 2 : kind == "S" ? 4 : kind == "A" ? 6 : 8
        let columns = kind == "H" ? H_COLUMNS : kind == "A" ? A_COLUMNS : S_COLUMNS
        let width = kind == "H" ? 5 : 3
        var rows: [Double] = [], targets: [Double] = []
        if kind != "T" {
            rows = [Double](repeating: 0, count: n * 2 * width)
            targets = [Double](repeating: 0, count: n * 2)
            for i in 0..<n {
                let a = px[i], b = py[i], r = i * 2 * width
                if kind == "H" {
                    // q = p − v / s: h0 a + h1 b + h2 − h6 a q.x − h7 b q.x = q.x, and the same for q.y
                    let qx = a - vx[i] / s, qy = b - vy[i] / s
                    rows[r] = a; rows[r + 1] = b; rows[r + 2] = 1; rows[r + 3] = -a * qx; rows[r + 4] = -b * qx
                    rows[r + 5] = a; rows[r + 6] = b; rows[r + 7] = 1; rows[r + 8] = -a * qy; rows[r + 9] = -b * qy
                    targets[i * 2] = qx
                    targets[i * 2 + 1] = qy
                } else if kind == "S" {
                    // v.x = t0 + t2 a − t3 b, v.y = t1 + t2 b + t3 a
                    rows[r] = 1; rows[r + 1] = a; rows[r + 2] = -b
                    rows[r + 3] = 1; rows[r + 4] = b; rows[r + 5] = a
                    targets[i * 2] = vx[i]
                    targets[i * 2 + 1] = vy[i]
                } else {
                    // v.x = t0 + t2 a + t3 b, v.y = t1 + t4 a + t5 b
                    rows[r] = 1; rows[r + 1] = a; rows[r + 2] = b
                    rows[r + 3] = 1; rows[r + 4] = a; rows[r + 5] = b
                    targets[i * 2] = vx[i]
                    targets[i * 2 + 1] = vy[i]
                }
            }
        }
        var h = start
        for sigma in SIGMAS {
            var ata = [[Double]](repeating: [Double](repeating: 0, count: m), count: m)
            var atb = [Double](repeating: 0, count: m)
            var total = 0.0, sx = 0.0, sy = 0.0
            for i in 0..<n {
                // The current model's motion at the point and the Cauchy weight of the residual
                let a = px[i], b = py[i], d = h[6] * a + h[7] * b + 1
                let ex = vx[i] - (a - (h[0] * a + h[1] * b + h[2]) / d) * s
                let ey = vy[i] - (b - (h[3] * a + h[4] * b + h[5]) / d) * s
                let weight = w0[i] / (1 + (ex * ex + ey * ey) / (sigma * sigma))
                total += weight
                if kind == "T" { sx += weight * vx[i]; sy += weight * vy[i]; continue }
                for axis in 0..<2 {
                    let r = (i * 2 + axis) * width, cols = columns[axis], target = targets[i * 2 + axis]
                    for u in 0..<width {
                        let wu = weight * rows[r + u]
                        atb[cols[u]] += wu * target
                        for k in u..<width { ata[cols[u]][cols[k]] += wu * rows[r + k] }
                    }
                }
            }
            if total < 1e-6 { break }
            if kind == "T" { h = translation(sx / total, sy / total, s); continue }
            // The upper triangle was summed (columns ascend within a row): mirror it
            for r in 0..<m {
                for c in 0..<r { ata[r][c] = ata[c][r] }
                ata[r][r] += 1e-9
            }
            guard let t = gauss(&ata, atb) else { return nil }
            let next = kind == "H" ? t : affine(t, s, kind)
            var change = 0.0
            for k in 0..<8 { change = max(change, abs(next[k] - h[k])) }
            h = next
            // Settled at the last σ: the remaining steps would not move it (about 0.01 luma px at the corners)
            if sigma == 2 && change * s < 0.01 { break }
        }
        return h
    }

    /// Android `TideCamera.java:448`.
    private static func translation(_ tx: Double, _ ty: Double, _ s: Double) -> [Double] {
        [1, 0, -tx / s, 0, 1, -ty / s, 0, 0]
    }

    /// A similarity or affine model's v = a0 + B p (luma px) as a homography: q = p − v / s. Android `TideCamera.java:453`.
    private static func affine(_ t: [Double], _ s: Double, _ kind: Character) -> [Double] {
        let a0 = t[0], a1 = t[1]
        let (b00, b01, b10, b11) = kind == "S" ? (t[2], -t[3], t[3], t[2]) : (t[2], t[3], t[4], t[5])
        return [1 - b00 / s, -b01 / s, -a0 / s, -b10 / s, 1 - b11 / s, -a1 / s, 0, 0]
    }

    /// Gaussian elimination with partial pivoting (in place); nil when singular. Android `TideCamera.java:461`.
    private static func gauss(_ a: inout [[Double]], _ bIn: [Double]) -> [Double]? {
        var b = bIn
        let m = b.count
        for c in 0..<m {
            var pivot = c
            for r in (c + 1)..<max(c + 1, m) where abs(a[r][c]) > abs(a[pivot][c]) { pivot = r }
            if abs(a[pivot][c]) < 1e-12 { return nil }
            a.swapAt(c, pivot)
            b.swapAt(c, pivot)
            for r in (c + 1)..<max(c + 1, m) {
                let f = a[r][c] / a[c][c]
                if f == 0 { continue }
                for k in c..<m { a[r][k] -= f * a[c][k] }
                b[r] -= f * b[c]
            }
        }
        var x = [Double](repeating: 0, count: m)
        for r in stride(from: m - 1, through: 0, by: -1) {
            var sum = b[r]
            for k in (r + 1)..<max(r + 1, m) { sum -= a[r][k] * x[k] }
            x[r] = sum / a[r][r]
        }
        return x
    }

    /// The weighted median (robust to half the vectors being wrong), to a quarter luma px; 0 without weight.
    /// Android `TideCamera.java:486`.
    private static func weightedMedian(_ values: [Double], _ w: [Double]) -> Double {
        let bins = 1025
        var histogram = [Double](repeating: 0, count: bins)
        var total = 0.0
        for i in values.indices {
            // Java Math.round (floor(x + 0.5)), clamped before the conversion as Java's long arithmetic allows
            let rounded = (values[i] * 4 + 0.5).rounded(.down) + Double(bins / 2)
            histogram[Int(max(0, min(Double(bins - 1), rounded)))] += w[i]
            total += w[i]
        }
        if total <= 0 { return 0 }
        var sum = 0.0
        for bin in 0..<bins {
            sum += histogram[bin]
            if sum >= total / 2 { return Double(bin - bins / 2) / 4.0 }
        }
        return 0
    }
}
