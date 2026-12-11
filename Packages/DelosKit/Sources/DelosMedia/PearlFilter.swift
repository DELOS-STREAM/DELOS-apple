import Foundation

/// DELOS Pearl's three steps as plain arithmetic, ported 1:1 from DELOS for Android's `PearlFilter.java` (issue #116,
/// owner 2026-12-11): the CPU reference of the compute kernels `pearlDeblock`, `pearlMean`, `pearlDetail` and
/// `pearlUpscale` (PearlShaders.metal) that ``MetalPearl`` runs, and the one place their constants are explained. Keep the
/// kernels and this type in step: PearlFilterTests checks that they carry the same constants.
///
/// The upscale follows the published idea of FidelityFX Super Resolution 1's edge-adaptive upscale, which the MetalFX study
/// of 2026-12-11 measured to be what MetalFX Spatial runs. Around it, three steps for stream video: a light deblocking of
/// the decoder's 8 px block grid, then the detail step at the stream's size, before scaling: Sharpen only's
/// contrast-adaptive sharpen and a clarity lift of mid-sized local contrast, both behind a noise gate that leaves areas of
/// very low contrast (noise, banding steps, mosquito) alone. Sharpening at the stream's size lifts the stream's own finest
/// detail; a sharpen after the upscale works on frequencies the enlarged picture hardly has, which is why the first
/// version of this design looked softer than Sharpen only (clarity study, 2026-12-11). The code is our own.
///
/// All values stay in the stream's encoding (SDR gamma, or the PQ/HLG code values of HDR video), 0–1, per colour channel,
/// as every presentation filter of the app does; the thresholds are code-value steps.
enum PearlFilter {
    /// The decoder's block grid: borders between columns (rows) 8k-1 and 8k, counted from the picture's left (top).
    static let block = 8
    /// A luma step across a block border at least this large is a real edge and stays.
    static let blockStep: Float = 0.06
    /// Both sides of a border must be smoother than this between the border pixel and the next one.
    static let blockFlat: Float = 0.012
    /// The most a border pixel moves towards the other side.
    static let blockShift: Float = 0.03

    /// Below this luma range of the five-pixel cross the detail step changes nothing ...
    static let gateLow: Float = 1 / 255
    /// ... above this it works in full; in between it fades in smoothly.
    static let gateHigh: Float = 6 / 255

    /// The upscale's kernel: its second lobe's term at no edge (reach √2) and on a clear edge (reach ~2.2).
    static let lobeFlat: Float = 0.5
    static let lobeEdge: Float = 0.21
    /// The window term of the kernel, zero at distance 1 and 2: 25/16 (0.4 r² - 1)² - 9/16.
    static let window: Float = 0.4
    /// A gradient shorter than this (squared) has no direction: the kernel stays round.
    static let directionFloor: Float = 1 / 32768
    /// Keeps the edge-length ratios finite where their divisor is 0 (the numerator is then 0 too).
    static let ratioFloor: Float = 1e-6

    /// The detail step's sharpen: Sharpen only's contrast-adaptive filter (``sharpenOnlyChannel(_:_:_:_:_:_:)``) at this
    /// strength at Sharpness 0 (peak lobe 0.2 × √0.7 = 0.167) ...
    static let detailBase: Float = 0.7
    /// ... and at Sharpness 100: Sharpen only's full strength (peak lobe 0.2).
    static let detailMax: Float = 1
    /// The clarity lift's amount at Sharpness 0 ...
    static let clarityBase: Float = 0.3
    /// ... and at Sharpness 100.
    static let clarityMax: Float = 0.45
    /// The clarity's local mean: this mip level of the deblocked picture (2 × 2 box averages, twice: a 4 px footprint).
    static let clarityLevel = 2
    /// The clarity's soft limit: a luma difference d from the local mean lifts by amount × d / (1 + |d| / knee), linear for
    /// texture, never more than amount × knee (at most 0.027 at Sharpness 100) on strong edges and HUD outlines.
    static let clarityKnee: Float = 0.06

    /// Sharpen only's strongest peak weight (CAS's 1/5) and the maximum below which it treats a pixel as black
    /// (`casFragment`; Android `SharpenOnly.MAX_PEAK`, `SharpenOnly.MIN_MAX`): the detail step's sharpen is Sharpen only's
    /// filter.
    static let maxPeak: Float = 0.2
    static let minMax: Float = 1e-4

    /// BT.709 luma: what the deblocking and the noise gate judge.
    static let luma: SIMD3<Float> = [0.2126, 0.7152, 0.0722]

    /// The twelve source pixels of the upscale around the 2 × 2 quad (0,0)…(1,1) the target position falls in.
    static let taps: [(x: Int, y: Int)] = [(0, -1), (1, -1), (-1, 0), (0, 0), (1, 0), (2, 0),
                                          (-1, 1), (0, 1), (1, 1), (2, 1), (0, 2), (1, 2)]

    /// A picture of three colour planes, row by row from its top row. Reads outside it repeat the nearest edge pixel.
    struct Picture {
        let width: Int
        let height: Int
        var planes: [[Float]]

        init(width: Int, height: Int) {
            self.width = width
            self.height = height
            planes = Array(repeating: Array(repeating: 0, count: width * height), count: 3)
        }

        func at(_ channel: Int, _ x: Int, _ y: Int) -> Float {
            planes[channel][max(0, min(height - 1, y)) * width + max(0, min(width - 1, x))]
        }

        mutating func set(_ channel: Int, _ x: Int, _ y: Int, _ value: Float) { planes[channel][y * width + x] = value }

        func luma(_ x: Int, _ y: Int) -> Float {
            at(0, x, y) * PearlFilter.luma.x + at(1, x, y) * PearlFilter.luma.y + at(2, x, y) * PearlFilter.luma.z
        }
    }

    /// The Sharpness setting (0–1) as the detail step's sharpen strength: linear from ``detailBase`` to ``detailMax``.
    static func detailStrength(_ sharpness: Float) -> Float {
        detailBase + (detailMax - detailBase) * max(0, min(1, sharpness))
    }

    /// The Sharpness setting (0–1) as the clarity amount: linear from ``clarityBase`` to ``clarityMax``.
    static func clarityAmount(_ sharpness: Float) -> Float {
        clarityBase + (clarityMax - clarityBase) * max(0, min(1, sharpness))
    }

    /// Hermite fade from 0 to 1 between the gate's thresholds, as Metal's `smoothstep`.
    static func gate(_ lumaRange: Float) -> Float {
        let t = max(0, min(1, (lumaRange - gateLow) / (gateHigh - gateLow)))
        return t * t * (3 - 2 * t)
    }

    // MARK: Step 1: deblocking, at the stream's size

    /// Smooths the decoder's block borders: first every vertical border, then every horizontal one on that result. A border
    /// is touched only where its luma step is small and both sides are flat (a block edge on smooth content, not a real edge
    /// or texture); its two pixels then move towards each other by the H.264 in-loop filter's estimate of the step,
    /// (4 (q0 - p0) + (p1 - q1)) / 8, at most ``blockShift``. Luma decides, the three channels move.
    static func deblock(_ input: Picture) -> Picture {
        var across = input
        for y in 0..<input.height {
            for border in stride(from: block, through: input.width - 2, by: block) {
                smoothBorder(input, &across, border, y, 1, 0)
            }
        }
        var out = across
        for x in 0..<input.width {
            for border in stride(from: block, through: input.height - 2, by: block) {
                smoothBorder(across, &out, x, border, 0, 1)
            }
        }
        return out
    }

    /// One border: q0 at (x, y), p0 one step of (dx, dy) before it, p1 and q1 the next pixels out.
    private static func smoothBorder(_ src: Picture, _ dst: inout Picture, _ x: Int, _ y: Int, _ dx: Int, _ dy: Int) {
        let lp1 = src.luma(x - 2 * dx, y - 2 * dy), lp0 = src.luma(x - dx, y - dy)
        let lq0 = src.luma(x, y), lq1 = src.luma(x + dx, y + dy)
        guard abs(lp0 - lq0) < blockStep, abs(lp1 - lp0) < blockFlat, abs(lq1 - lq0) < blockFlat else { return }
        for c in 0..<3 {
            let p1 = src.at(c, x - 2 * dx, y - 2 * dy), p0 = src.at(c, x - dx, y - dy)
            let q0 = src.at(c, x, y), q1 = src.at(c, x + dx, y + dy)
            let shift = max(-blockShift, min(blockShift, ((q0 - p0) * 4 + (p1 - q1)) / 8))
            dst.set(c, x - dx, y - dy, p0 + shift)
            dst.set(c, x, y, q0 - shift)
        }
    }

    // MARK: Step 2: detail, at the stream's size

    /// The detail step with the Sharpness setting's strength and clarity amount.
    static func detail(_ input: Picture, _ sharpness: Float) -> Picture {
        detail(input, strength: detailStrength(sharpness), clarity: clarityAmount(sharpness))
    }

    /// Every pixel of the deblocked picture: Sharpen only's filter at `strength`, then the clarity lift of its luma against
    /// the local mean (``clarityLift(_:_:)``, added to R, G and B alike), both faded in by the noise gate of the pixel's
    /// cross; clamped to 0–1.
    static func detail(_ input: Picture, strength: Float, clarity: Float) -> Picture {
        let mean = Mip.of(input, clarityLevel)
        var out = Picture(width: input.width, height: input.height)
        for y in 0..<input.height {
            for x in 0..<input.width {
                let g = gate(crossLumaRange(input, x, y))
                var rgb = SIMD3<Float>.zero
                for c in 0..<3 {
                    let e = input.at(c, x, y)
                    let cas = sharpenOnlyChannel(
                        e, input.at(c, x, y - 1), input.at(c, x - 1, y), input.at(c, x + 1, y), input.at(c, x, y + 1), strength)
                    rgb[c] = e + (cas - e) * g
                }
                let l = rgb.x * luma.x + rgb.y * luma.y + rgb.z * luma.z
                let u = (Float(x) + 0.5) / Float(input.width), v = (Float(y) + 0.5) / Float(input.height)
                let lift = clarityLift(l - mean.sample(u, v), clarity) * g
                for c in 0..<3 { out.set(c, x, y, max(0, min(1, rgb[c] + lift))) }
            }
        }
        return out
    }

    /// The clarity lift of a luma difference `diff` from the local mean: soft-limited by ``clarityKnee``.
    static func clarityLift(_ diff: Float, _ amount: Float) -> Float {
        amount * diff / (1 + abs(diff) / clarityKnee)
    }

    /// One mip level's luma, as Android's glGenerateMipmap makes the levels of the deblocked picture (here `pearlMean`):
    /// each level half the size of the last (rounded down, at least 1), each pixel the mean of the 2 × 2 below it (an odd
    /// last row or column is left out), read bilinearly with the edge pixel repeated.
    struct Mip {
        let width: Int
        let height: Int
        let luma: [Float]

        /// The size of mip level `level` of a `width` × `height` picture.
        static func size(width: Int, height: Int, level: Int) -> (width: Int, height: Int) {
            var size = (width: width, height: height)
            for _ in 0..<level { size = (max(1, size.width / 2), max(1, size.height / 2)) }
            return size
        }

        static func of(_ p: Picture, _ level: Int) -> Mip {
            var w = p.width, h = p.height
            var l = [Float](repeating: 0, count: w * h)
            for y in 0..<h { for x in 0..<w { l[y * w + x] = p.luma(x, y) } }
            for _ in 0..<level {
                let nw = max(1, w / 2), nh = max(1, h / 2)
                var n = [Float](repeating: 0, count: nw * nh)
                for y in 0..<nh {
                    let y0 = min(2 * y, h - 1), y1 = min(2 * y + 1, h - 1)
                    for x in 0..<nw {
                        let x0 = min(2 * x, w - 1), x1 = min(2 * x + 1, w - 1)
                        n[y * nw + x] = (l[y0 * w + x0] + l[y0 * w + x1] + l[y1 * w + x0] + l[y1 * w + x1]) * 0.25
                    }
                }
                w = nw
                h = nh
                l = n
            }
            return Mip(width: w, height: h, luma: l)
        }

        private func at(_ x: Int, _ y: Int) -> Float {
            luma[max(0, min(height - 1, y)) * width + max(0, min(width - 1, x))]
        }

        /// Bilinear read at the normalised position (u, v), 0–1 across the picture.
        func sample(_ u: Float, _ v: Float) -> Float {
            let sx = u * Float(width) - 0.5, sy = v * Float(height) - 0.5
            let x = Int(sx.rounded(.down)), y = Int(sy.rounded(.down))
            let ax = sx - Float(x), ay = sy - Float(y)
            let top = at(x, y) + (at(x + 1, y) - at(x, y)) * ax
            let bottom = at(x, y + 1) + (at(x + 1, y + 1) - at(x, y + 1)) * ax
            return top + (bottom - top) * ay
        }
    }

    // MARK: Step 3: edge-adaptive upscale

    /// The luma the upscale analyses: 0.5 R + G + 0.5 B (twice a rough luma, cheap and colour-blind enough).
    static func analysisLuma(_ p: Picture, _ x: Int, _ y: Int) -> Float {
        p.at(0, x, y) * 0.5 + p.at(1, x, y) + p.at(2, x, y) * 0.5
    }

    /// Scales `input` to `outWidth` × `outHeight`, pixel centres on pixel centres.
    static func upscale(_ input: Picture, _ outWidth: Int, _ outHeight: Int) -> Picture {
        var out = Picture(width: outWidth, height: outHeight)
        for oy in 0..<outHeight {
            for ox in 0..<outWidth {
                let rgb = upscalePixel(
                    input, (Float(ox) + 0.5) * Float(input.width) / Float(outWidth) - 0.5,
                    (Float(oy) + 0.5) * Float(input.height) / Float(outHeight) - 0.5)
                for c in 0..<3 { out.set(c, ox, oy, rgb[c]) }
            }
        }
        return out
    }

    /// One target pixel at source position (sx, sy). The gradient of the analysis luma, weighted bilinearly over the 2 × 2
    /// quad, gives the edge's direction; how consistently each quad pixel's neighbours step (a ramp, not a spike) gives how
    /// much of an edge it is ("length", 0–1). The kernel is a Lanczos-2-like window of two polynomial factors over the
    /// twelve taps, squeezed across the edge and stretched along it as the length grows, its negative lobe deepened with it.
    /// The result is clamped to the quad's own range per channel, so the upscale itself never rings.
    static func upscalePixel(_ input: Picture, _ sx: Float, _ sy: Float) -> SIMD3<Float> {
        let bx = Int(sx.rounded(.down)), by = Int(sy.rounded(.down))
        let ax = sx - Float(bx), ay = sy - Float(by)
        let l = taps.map { analysisLuma(input, bx + $0.x, by + $0.y) }
        // Quad pixels (0,0) (1,0) (0,1) (1,1) = taps 3, 4, 7, 8, each with its up, left, right and down taps
        var acc = SIMD3<Float>.zero // direction x, direction y, length
        analyse(&acc, (1 - ax) * (1 - ay), l[0], l[2], l[3], l[4], l[7])
        analyse(&acc, ax * (1 - ay), l[1], l[3], l[4], l[5], l[8])
        analyse(&acc, (1 - ax) * ay, l[3], l[6], l[7], l[8], l[10])
        analyse(&acc, ax * ay, l[4], l[7], l[8], l[9], l[11])
        var dirX = acc.x, dirY = acc.y
        let d2 = dirX * dirX + dirY * dirY
        if d2 < directionFloor {
            dirX = 1
            dirY = 0
        } else {
            let inverse = Float(1 / Double(d2).squareRoot())
            dirX *= inverse
            dirY *= inverse
        }
        var length = acc.z * 0.5
        length *= length
        // On an edge, distances across it grow (by up to √2 on a diagonal, where the 4 × 4 corner is nearer) and distances
        // along it shrink to half: the kernel narrows across the edge and lengthens along it
        let stretch = 1 / max(abs(dirX), abs(dirY))
        let across = 1 + (stretch - 1) * length, along = 1 - 0.5 * length
        let lobe = lobeFlat + (lobeEdge - lobeFlat) * length
        let reach = 1 / lobe
        var sum = SIMD3<Float>.zero, total: Float = 0
        for tap in taps {
            let offX = Float(tap.x) - ax, offY = Float(tap.y) - ay
            let u = (offX * dirX + offY * dirY) * across
            let v = (offX * -dirY + offY * dirX) * along
            let w = weight(min(u * u + v * v, reach), lobe)
            let x = bx + tap.x, y = by + tap.y
            sum += SIMD3(input.at(0, x, y), input.at(1, x, y), input.at(2, x, y)) * w
            total += w
        }
        var rgb = SIMD3<Float>.zero
        for c in 0..<3 {
            let f = input.at(c, bx, by), g = input.at(c, bx + 1, by), j = input.at(c, bx, by + 1), k = input.at(c, bx + 1, by + 1)
            let lo = min(min(f, g), min(j, k)), hi = max(max(f, g), max(j, k))
            rgb[c] = max(lo, min(hi, sum[c] / total))
        }
        return rgb
    }

    /// Adds one quad pixel's gradient and edge length, weighted by its bilinear weight `w`.
    private static func analyse(
        _ acc: inout SIMD3<Float>, _ w: Float, _ up: Float, _ left: Float, _ centre: Float, _ right: Float, _ down: Float
    ) {
        let gx = right - left, gy = down - up
        let ex = min(1, abs(gx) / max(max(abs(right - centre), abs(centre - left)), ratioFloor))
        let ey = min(1, abs(gy) / max(max(abs(down - centre), abs(centre - up)), ratioFloor))
        acc += SIMD3(gx, gy, ex * ex + ey * ey) * w
    }

    /// The kernel at squared distance r2 (already capped at its reach): window (1 at 0, 0 at 1 and 2) times lobe term.
    static func weight(_ r2: Float, _ lobe: Float) -> Float {
        var window = Self.window * r2 - 1
        window = 25 / 16 * window * window - 9 / 16
        let shape = lobe * r2 - 1
        return window * shape * shape
    }

    /// The luma range (max - min) of the pixel and its four neighbours: the noise gate's measure of contrast.
    static func crossLumaRange(_ p: Picture, _ x: Int, _ y: Int) -> Float {
        let e = p.luma(x, y), b = p.luma(x, y - 1), d = p.luma(x - 1, y), f = p.luma(x + 1, y), h = p.luma(x, y + 1)
        return max(max(max(e, b), max(d, f)), h) - min(min(min(e, b), min(d, f)), h)
    }

    /// One channel of Sharpen only's contrast-adaptive sharpen (`casFragment`; Android `SharpenOnly.channel`): e the centre,
    /// its up, left, right and down neighbours, sharpness 0–1.
    static func sharpenOnlyChannel(
        _ e: Float, _ up: Float, _ left: Float, _ right: Float, _ down: Float, _ sharpness: Float
    ) -> Float {
        let mn = min(min(min(left, e), min(right, up)), down)
        let mx = max(max(max(left, e), max(right, up)), down)
        let amplitude = max(0, min(1, min(mn, 1 - mx) / max(mx, minMax))).squareRoot()
        let w = -amplitude * (maxPeak * max(0, min(1, sharpness)).squareRoot())
        let result = ((up + left + right + down) * w + e) / (1 + 4 * w)
        return max(0, min(1, result))
    }

    /// The whole of DELOS Pearl: deblock, detail with the Sharpness setting (0–1), upscale to the target size.
    static func run(_ stream: Picture, _ outWidth: Int, _ outHeight: Int, _ sharpness: Float) -> Picture {
        upscale(detail(deblock(stream), sharpness), outWidth, outHeight)
    }
}
