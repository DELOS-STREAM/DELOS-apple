import Foundation

/// DELOS Pearl's steps around the net, ported 1:1 from DELOS for Android's `PearlSteps.java` (#116, 2026-12-12;
/// docs/PEARL.md "Steps around the net" there), measured on the steps bench: the CPU reference of the step kernels
/// (PearlShaders.metal) and the one place their constants are explained. Android's `tools/pearl/pearlsteps.py` is the
/// PyTorch ground truth of the same arithmetic; PearlStepsTests checks this type against it (`Fixtures/pearl_steps_golden.json`)
/// and that the kernels carry its constants, PearlTests the kernels against this type.
///
/// - Reuse: a near-empty repeated frame (``StreamQp/belowMean(_:)``) whose picture did not change shows the previous Pearl
///   picture again (``reuseNearEmpty``; ``MetalFrameDrawer``).
/// - CDEF: next to edges, a constrained directional smoothing of the deblock mix (``cdefCodes(_:)``,
///   ``smooth(_:_:_:_:)``) at a strength from the stream's mean quantiser.
/// - Still blend: where the deblocked picture's 4 px means did not change, half of the previous Pearl picture
///   (``still(_:_:_:_:_:_:_:)``).
/// - Detail carry: with DELOS Tide's motion, the previous Pearl picture's finest band where it holds more detail than the
///   current one (``carry(_:_:_:_:_:_:_:)``).
/// - Grain (``grainSmear(_:_:)``, ``grain(_:_:_:_:_:_:)``) and deband (``deband(_:_:_:_:)``): implemented, strength 0.
/// - QP gate scaling (``qpScale(_:_:_:)``): implemented, exponent 0.
///
/// The quantiser input is ``StreamQp/meanQstep`` (8-bit code values; 0 while unknown, which turns every quantiser-driven
/// step off): a picture's own Qstep made the CDEF and the deband flicker on repeated frames, the stream's level did not.
/// Values stay in the stream's encoding (SDR gamma, PQ or HLG code values), 0–1, as in ``PearlFilter``; every picture is
/// read top row first, outside it the edge pixel repeats.
enum PearlSteps {
    /// The decoded picture's RMS error per quantiser step Q: sigmaQScale × Q ^ sigmaQPower code values (bench fit).
    static let sigmaQScale: Float = 0.4, sigmaQPower: Float = 0.65

    /// The deblocking limits and the gate's thresholds scale by clamp((Qstep / meanQstep) ^ qpGateExp, 0.5, 2): off. The
    /// bench (exponent 1 and 0.5) flattened texture where the QP was high (smeared share +5..+18 %) and made the pair of a
    /// 30-in-60 picture pulse; kept for experiments.
    static let qpGateExp: Float = 0
    static let qpScaleMin: Float = 0.5, qpScaleMax: Float = 2

    /// A near-empty repeated frame shows the previous Pearl picture again, when nothing that changes Pearl's look changed
    /// and no sample of the repeat test's grid moved by ``reuseMaxChange`` or more since the picture Pearl last drew
    /// (bench: repeat flicker -80..-90 % on VideoToolbox's repeats, all passes saved on them).
    static let reuseNearEmpty = true
    static let reuseMaxChange: Float = 16 / 255

    /// CDEF's primary strength: cdefStrength × sqrt(meanQstep / 16) code values, at most cdefMax.
    static let cdefStrength: Float = 4, cdefMax: Float = 15
    /// The secondary taps' strength, a share of the primary; AV1's damping.
    static let cdefSecondary: Float = 0.25, cdefDamping: Float = 4
    /// Mixed in by smoothstep of the luma range of the pixel and its taps from cdefEdgeLo to cdefEdgeHi: next to edges only.
    static let cdefEdgeLo: Float = 0.08, cdefEdgeHi: Float = 0.2
    /// The direction block, and the apron around it whose range decides whether the block is near an edge at all (the taps
    /// reach 2 px; the GPU reads the range in whole 4 px cells).
    static let cdefBlock = 8, cdefApron = 4, cdefCell = 4
    /// AV1's eight directions, 22.5 degrees apart: the taps at distance 1 and 2 as dy, dx (picture rows down).
    static let cdefDirs: [[Int]] = [[-1, 1, -2, 2], [0, 1, -1, 2], [0, 1, 0, 2], [0, 1, 1, 2],
                                    [1, 1, 2, 2], [1, 0, 2, 1], [1, 0, 2, 0], [1, 0, 2, -1]]

    /// The still blend: this much of the previous picture where the change stays below t, t = stillT × sigma.
    static let stillBlend: Float = 0.5, stillT: Float = 0.75

    /// The detail carry's weight (only with Tide's motion), its limit per pixel, the coarse bands' agreement threshold
    /// (× sigma), and the fade of the history's fine-band energy over the current one's.
    static let carryWeight: Float = 0.85, carryLimit: Float = 8 / 255, carryAgree: Float = 1
    static let carryEnergyLo: Float = 1.1, carryEnergyHi: Float = 1.6, carryFloor: Float = 1e-4

    /// Smear-targeted grain's amplitude (bench 1.5/255; off: the owner's eyes decide) and its detector's fades.
    static let grainAmplitude: Float = 0
    static let grainMidLo: Float = 1.5 / 255, grainMidHi: Float = 5 / 255
    static let grainRatioLo: Float = 0.35, grainRatioHi: Float = 0.75
    static let grainEdgeLo: Float = 0.08, grainEdgeHi: Float = 0.2
    static let grainQMin: Float = 0.5, grainQMax: Float = 1.5
    static let grainDarkLo: Float = 0.03, grainDarkHi: Float = 0.15
    static let grainFloor: Float = 1e-4
    static let grainTileSize = 64

    /// Deband's threshold: debandK × meanQstep / 16 code values within debandMin...debandMax (off: bench 3); the taps'
    /// radius (8–16 px, then half) and the dither (±0.5 code values), both a fixed pattern.
    static let debandK: Float = 0, debandMin: Float = 1, debandMax: Float = 4
    static let debandRadius: Float = 8, debandDither: Float = 0.5 / 255

    // MARK: Per frame

    /// The error a quantiser step stands for, in code values 0–1; 0 while the stream's quantiser is unknown.
    static func sigma(_ meanQstep: Float) -> Float {
        meanQstep > 0 ? sigmaQScale * Float(pow(Double(meanQstep), Double(sigmaQPower))) / 255 : 0
    }

    /// The per-frame scale of the deblocking limits and the gate (``qpGateExp``); 1 when off or unknown.
    static func qpScale(_ qstep: Float, _ meanQstep: Float, _ exponent: Float) -> Float {
        if exponent == 0 || qstep <= 0 || meanQstep <= 0 { return 1 }
        return max(qpScaleMin, min(qpScaleMax, Float(pow(Double(qstep / meanQstep), Double(exponent)))))
    }

    /// CDEF's primary strength in 8-bit code values at `k` (``cdefStrength``); 0: off.
    static func cdefStrength(_ meanQstep: Float, _ k: Float) -> Float {
        meanQstep > 0 ? max(0, min(cdefMax, k * Float(Double(meanQstep / 16).squareRoot()))) : 0
    }

    /// Deband's threshold in code values 0–1 at `k` (``debandK``); 0: off.
    static func debandThreshold(_ meanQstep: Float, _ k: Float) -> Float {
        k > 0 && meanQstep > 0 ? max(debandMin, min(debandMax, k * meanQstep / 16)) / 255 : 0
    }

    /// The grain detector's quantiser term.
    static func grainQ(_ meanQstep: Float) -> Float {
        meanQstep > 0 ? max(grainQMin, min(grainQMax, meanQstep / 16)) : grainQMin
    }

    /// Metal's smoothstep.
    static func smoothstep(_ a: Float, _ b: Float, _ v: Float) -> Float {
        let t = max(0, min(1, (v - a) / (b - a)))
        return t * t * (3 - 2 * t)
    }

    // MARK: The fixed patterns

    /// The steps' integer hash of a position and a salt (deband, grain): the same in the kernels and PyTorch.
    static func hash(_ x: Int, _ y: Int, _ salt: Int) -> UInt32 {
        var h = (UInt32(truncatingIfNeeded: x) &* 0x8DA6_B343) ^ (UInt32(truncatingIfNeeded: y) &* 0xD816_3841)
            ^ (UInt32(truncatingIfNeeded: salt) &* 0xCB1A_B31F)
        h ^= h >> 16
        h = h &* 0x7FEB_352D
        h ^= h >> 15
        h = h &* 0x846C_A68B
        return h ^ (h >> 16)
    }

    /// 0–1 (below 1) of a hash: its top 24 bits.
    static func unit(_ hash: UInt32) -> Float { Float(hash >> 8) / 16_777_216 }

    // MARK: CDEF

    /// Per 8 × 8 block of the deblock mix `x1` (from the picture's top left, the last ones partial; ceil(w / 8) × ceil(h / 8),
    /// row by row): 0 where the block with a 4 px apron spans less than ``cdefEdgeLo`` of luma (no pixel there can mix the
    /// filter in), else 1 + the block's direction (``cdefDirection(_:_:)`` of the block with the apron's inner 2 px).
    static func cdefCodes(_ x1: PearlFilter.Picture) -> [Int] {
        let wb = (x1.width + cdefBlock - 1) / cdefBlock, hb = (x1.height + cdefBlock - 1) / cdefBlock
        var codes = [Int](repeating: 0, count: wb * hb)
        let span = cdefBlock + 2 * cdefApron
        var window = [Float](repeating: 0, count: span * span)
        for by in 0..<hb {
            for bx in 0..<wb {
                var lo: Float = 1e9, hi: Float = -1e9
                for j in 0..<span {
                    for i in 0..<span {
                        let l = x1.luma(bx * cdefBlock - cdefApron + i, by * cdefBlock - cdefApron + j)
                        window[j * span + i] = l
                        lo = min(lo, l)
                        hi = max(hi, l)
                    }
                }
                if hi - lo >= cdefEdgeLo { codes[by * wb + bx] = 1 + cdefDirection(window, span) }
            }
        }
        return codes
    }

    /// The direction (0–7, ``cdefDirs``) of an 8 × 8 block, from a window of lumas (`span` square, row by row) with the block
    /// in its middle: the lines along the block's structure. The block's structure tensor (sums of gx², gy² and gx gy of
    /// each pixel's gradient at its upper left corner, from the 2 × 2 there) gives, in doubled angles, the gradient's
    /// dominant orientation D = (Jxx − Jyy, 2 Jxy); the lines run across it, so the direction whose doubled-angle vector
    /// lies closest to −D wins (the first on a tie: direction 0 on a flat block). A GPU pass does this without the arrays of
    /// AV1's line-sum search, which cost the Mac's GPU 1.3 ms at 1080p on Android's OpenGL; on the steps bench the
    /// direction hardly mattered.
    static func cdefDirection(_ window: [Float], _ span: Int) -> Int {
        let o = (span - cdefBlock) / 2
        var xx: Float = 0, yy: Float = 0, xy: Float = 0
        for j in o..<(o + cdefBlock) {
            for i in o..<(o + cdefBlock) {
                // The gradient at the pixel's upper left corner, from the 2 × 2 around it (x and y at the same place)
                let l = window[j * span + i], left = window[j * span + i - 1], up = window[(j - 1) * span + i]
                let diagonal = window[(j - 1) * span + i - 1]
                let gx = (l + up - left - diagonal) / 2, gy = (l + left - up - diagonal) / 2
                xx += gx * gx
                yy += gy * gy
                xy += gx * gy
            }
        }
        var best = -Float.greatestFiniteMagnitude
        var direction = 0
        for k in 0..<cdefDirs.count {
            let dy = Float(cdefDirs[k][2]), dx = Float(cdefDirs[k][3]), n = dx * dx + dy * dy
            let score = -((xx - yy) * (dx * dx - dy * dy) / n + 2 * xy * (2 * dx * dy) / n)
            if score > best {
                best = score
                direction = k
            }
        }
        return direction
    }

    /// AV1's constrain in 8-bit code values: a difference `d` kept while small, faded out above strength `s`.
    static func constrain(_ d: Float, _ s: Float) -> Float {
        if s <= 0 { return 0 }
        let shift = max(0, cdefDamping - Float(max(s, 1).exponent))
        let a = abs(d)
        let sign: Float = d > 0 ? 1 : d < 0 ? -1 : 0
        return sign * min(a, max(0, s - a / Float(pow(2, Double(shift)))))
    }

    /// The smoothing pass with the CDEF: each pixel of a flagged block filtered along the block's direction (primary taps at
    /// distance 1 and 2, weights 4 and 2 of 16, at `strength`; secondary taps along the directions 45 degrees either side,
    /// weights 2 and 1, at ``cdefSecondary`` of it; each tap's difference constrained, the result kept within the taps'
    /// range, per channel in 8-bit units) and mixed in by smoothstep of the luma range of the pixel and its taps; then the
    /// net's 3 × 3 blur of `x1` by the smoothing map `m` (``PearlFilter/smooth(_:_:_:)``).
    static func smooth(_ x1: PearlFilter.Picture, _ codes: [Int]?, _ strength: Float, _ m: [Float]) -> PearlFilter.Picture {
        let w = x1.width, h = x1.height, wb = (w + cdefBlock - 1) / cdefBlock
        var out = PearlFilter.Picture(width: w, height: h)
        var centre = SIMD3<Float>.zero
        for y in 0..<h {
            for x in 0..<w {
                let code = codes == nil || strength <= 0 ? 0 : codes![(y / cdefBlock) * wb + x / cdefBlock]
                for c in 0..<3 { centre[c] = x1.at(c, x, y) }
                if code > 0 { cdefPixel(x1, x, y, code - 1, strength, &centre) }
                for c in 0..<3 {
                    var blur: Float = 0
                    for dy in -1...1 {
                        for dx in -1...1 { blur += x1.at(c, x + dx, y + dy) * Float((2 - abs(dx)) * (2 - abs(dy))) }
                    }
                    out.set(c, x, y, centre[c] + m[y * w + x] * (blur / 16 - centre[c]))
                }
            }
        }
        return out
    }

    /// One pixel's CDEF, mixed in by the luma range of the pixel and its twelve taps, into `rgb`.
    private static func cdefPixel(
        _ x1: PearlFilter.Picture, _ x: Int, _ y: Int, _ k: Int, _ strength: Float, _ rgb: inout SIMD3<Float>
    ) {
        let dirs = [k, k, (k + 2) % 8, (k + 2) % 8, (k + 6) % 8, (k + 6) % 8]
        let weights: [Float] = [4, 2, 2, 1, 2, 1]
        var lo = x1.luma(x, y), hi = lo
        for t in 0..<dirs.count {
            let dy = cdefDirs[dirs[t]][(t & 1) * 2], dx = cdefDirs[dirs[t]][(t & 1) * 2 + 1]
            for sign in [1, -1] {
                let l = x1.luma(x + sign * dx, y + sign * dy)
                lo = min(lo, l)
                hi = max(hi, l)
            }
        }
        let mix = smoothstep(cdefEdgeLo, cdefEdgeHi, hi - lo)
        if mix <= 0 { return }
        let secondary = strength * cdefSecondary
        for c in 0..<3 {
            let e = x1.at(c, x, y) * 255
            var sum: Float = 0, low = e, high = e
            for t in 0..<dirs.count {
                let dy = cdefDirs[dirs[t]][(t & 1) * 2], dx = cdefDirs[dirs[t]][(t & 1) * 2 + 1]
                let s = t < 2 ? strength : secondary
                for sign in [1, -1] {
                    let v = x1.at(c, x + sign * dx, y + sign * dy) * 255
                    sum += weights[t] * constrain(v - e, s)
                    low = min(low, v)
                    high = max(high, v)
                }
            }
            let filtered = max(low, min(high, e + sum / 16)) / 255
            rgb[c] += (filtered - rgb[c]) * mix
        }
    }

    // MARK: Still blend

    /// The change map at the 4 px means' size: per texel the largest |now − before| of the deblocked picture's means
    /// (``PearlFilter/Mip`` level 2) over its 3 × 3 (the edge repeated).
    static func change(_ now: PearlFilter.Mip, _ before: PearlFilter.Mip) -> [Float] {
        let w = now.width, h = now.height
        var out = [Float](repeating: 0, count: w * h)
        for y in 0..<h {
            for x in 0..<w {
                var most: Float = 0
                for j in -1...1 {
                    for i in -1...1 {
                        let k = max(0, min(h - 1, y + j)) * w + max(0, min(w - 1, x + i))
                        most = max(most, abs(now.luma[k] - before.luma[k]))
                    }
                }
                out[y * w + x] = most
            }
        }
        return out
    }

    /// `xd` blended towards the previous Pearl picture `prev` by `blend` where the change map (`cw` × `ch`, read bilinearly
    /// at the pixel's centre) stays below t, fading out up to 2t, t = ``stillT`` × ``sigma(_:)``.
    static func still(
        _ xd: PearlFilter.Picture, _ prev: PearlFilter.Picture, _ change: [Float], _ cw: Int, _ ch: Int, _ meanQstep: Float,
        _ blend: Float
    ) -> PearlFilter.Picture {
        let t = stillT * sigma(meanQstep)
        if blend <= 0 || t <= 0 { return xd }
        var out = PearlFilter.Picture(width: xd.width, height: xd.height)
        for y in 0..<xd.height {
            for x in 0..<xd.width {
                let d = PearlFilter.bilinear(
                    change, cw, ch, (Float(x) + 0.5) / Float(xd.width), (Float(y) + 0.5) / Float(xd.height))
                let s = blend * (1 - smoothstep(t, 2 * t, d))
                for c in 0..<3 { out.set(c, x, y, xd.at(c, x, y) + s * (prev.at(c, x, y) - xd.at(c, x, y))) }
            }
        }
        return out
    }

    // MARK: Detail carry

    /// The detail carry: per pixel the previous Pearl picture's fine band at the pixel moved by its integer motion (`vx`,
    /// `vy`: where the pixel's content was in `prev`, stream px), where it holds more detail than the current picture's
    /// (energy: its 3 × 3's mean |luma − the 1 2 1 blur| over the current one's), the coarse bands (the 1 2 1 blurs) agree
    /// within ``carryAgree`` × sigma, and the noise gate (`gate`, the detail pass's) is open; added to R, G and B, at most
    /// ``carryLimit``.
    static func carry(
        _ xd: PearlFilter.Picture, _ gate: [Float], _ prev: PearlFilter.Picture, _ vx: [Int], _ vy: [Int], _ meanQstep: Float,
        _ weight: Float
    ) -> PearlFilter.Picture {
        let t = carryAgree * sigma(meanQstep)
        if weight <= 0 || t <= 0 { return xd }
        let w = xd.width, h = xd.height
        var out = PearlFilter.Picture(width: w, height: h)
        for y in 0..<h {
            for x in 0..<w {
                let i = y * w + x
                let cur = band(xd, x, y), before = band(prev, x + vx[i], y + vy[i])
                let agree = 1 - smoothstep(t, 3 * t, abs(cur.x - before.x))
                let energy = smoothstep(carryEnergyLo, carryEnergyHi, before.z / (cur.z + carryFloor))
                let dl = max(-carryLimit, min(carryLimit, weight * agree * energy * gate[i] * (before.y - cur.y)))
                for c in 0..<3 { out.set(c, x, y, max(0, min(1, xd.at(c, x, y) + dl))) }
            }
        }
        return out
    }

    /// The 3 × 3 around (x, y), each read clamped: the 1 2 1 blur G, the fine band (centre − G), the mean |luma − G|.
    private static func band(_ p: PearlFilter.Picture, _ x: Int, _ y: Int) -> SIMD3<Float> {
        var v = [Float](repeating: 0, count: 9)
        var g: Float = 0
        for j in 0..<3 {
            for i in 0..<3 {
                v[j * 3 + i] = p.luma(x + i - 1, y + j - 1)
                g += v[j * 3 + i] * Float((2 - abs(i - 1)) * (2 - abs(j - 1))) / 16
            }
        }
        var e: Float = 0
        for l in v { e += abs(l - g) }
        return SIMD3(g, v[4] - g, e / 9)
    }

    // MARK: Deband

    /// Deband of one pixel of `input`: two rounds of four taps at the pixel's fixed random angle (radius 8–16 px, then half),
    /// read bilinearly; where every tap stays within `threshold` of the value so far (per channel), the value becomes their
    /// mean; where the last round did and changed it (not on a perfectly flat area: black stays black), the pixel's fixed
    /// dither is added.
    static func deband(_ input: PearlFilter.Picture, _ x: Int, _ y: Int, _ threshold: Float) -> SIMD3<Float> {
        var rgb = SIMD3(input.at(0, x, y), input.at(1, x, y), input.at(2, x, y))
        var moved = false
        var taps = [SIMD3<Float>](repeating: .zero, count: 4)
        for round in 0..<2 {
            let a = unit(hash(x, y, 2 * round + 1)) * Float(2 * Double.pi)
            let r = (debandRadius + debandRadius * unit(hash(x, y, 2 * round + 2))) / Float(1 << round)
            let dx = r * Float(cos(Double(a))), dy = r * Float(sin(Double(a)))
            let offsets: [(Float, Float)] = [(dx, dy), (-dx, -dy), (-dy, dx), (dy, -dx)]
            var most: Float = 0
            for t in 0..<4 {
                for c in 0..<3 {
                    taps[t][c] = sample(input, c, Float(x) + offsets[t].0, Float(y) + offsets[t].1)
                    most = max(most, abs(taps[t][c] - rgb[c]))
                }
            }
            let ok = most < threshold
            moved = ok && most > 0
            if ok { for c in 0..<3 { rgb[c] = (taps[0][c] + taps[1][c] + taps[2][c] + taps[3][c]) / 4 } }
        }
        if moved {
            let dither = (unit(hash(x, y, 5)) - unit(hash(x, y, 6))) * debandDither
            for c in 0..<3 { rgb[c] += dither }
        }
        return rgb
    }

    /// A bilinear read of channel `c` at picture position (px, py) (pixel centres on integers), the edge repeated.
    static func sample(_ p: PearlFilter.Picture, _ c: Int, _ px: Float, _ py: Float) -> Float {
        let x = Int(px.rounded(.down)), y = Int(py.rounded(.down))
        let ax = px - Float(x), ay = py - Float(y)
        let top = p.at(c, x, y) + (p.at(c, x + 1, y) - p.at(c, x, y)) * ax
        let bottom = p.at(c, x, y + 1) + (p.at(c, x + 1, y + 1) - p.at(c, x, y + 1)) * ax
        return top + (bottom - top) * ay
    }

    // MARK: Grain

    /// The smear map at half the stream's size (rounded up): per half-size pixel, from the 2 × 2 blocks of the final
    /// picture's luma (mean m, mean |y − m|, range) over its 3 × 3: mid-sized structure (the mean |m − their mean|) without a
    /// matching fine band (the mean of the blocks' |y − m|), away from edges (the 3 × 3's luma span), times the quantiser
    /// term (``grainQ(_:)``).
    static func grainSmear(_ input: PearlFilter.Picture, _ meanQstep: Float) -> [Float] {
        let hw = (input.width + 1) / 2, hh = (input.height + 1) / 2
        var mean = [Float](repeating: 0, count: hw * hh), fine = mean, range = mean
        for y in 0..<hh {
            for x in 0..<hw {
                let a = input.luma(2 * x, 2 * y), b = input.luma(2 * x + 1, 2 * y), c = input.luma(2 * x, 2 * y + 1)
                let d = input.luma(2 * x + 1, 2 * y + 1)
                let m = (a + b + c + d) / 4
                let i = y * hw + x
                mean[i] = m
                fine[i] = (abs(a - m) + abs(b - m) + abs(c - m) + abs(d - m)) / 4
                range[i] = max(max(a, b), max(c, d)) - min(min(a, b), min(c, d))
            }
        }
        let q = grainQ(meanQstep)
        var smear = [Float](repeating: 0, count: hw * hh)
        func at(_ x: Int, _ y: Int) -> Int { max(0, min(hh - 1, y)) * hw + max(0, min(hw - 1, x)) }
        for y in 0..<hh {
            for x in 0..<hw {
                var sum: Float = 0, f: Float = 0, lo: Float = 1e9, hi: Float = -1e9
                for j in -1...1 {
                    for i in -1...1 {
                        let k = at(x + i, y + j)
                        sum += mean[k]
                        f += fine[k]
                        lo = min(lo, mean[k] - range[k] / 2)
                        hi = max(hi, mean[k] + range[k] / 2)
                    }
                }
                let b = sum / 9
                var mid: Float = 0
                for j in -1...1 { for i in -1...1 { mid += abs(mean[at(x + i, y + j)] - b) } }
                mid /= 9
                smear[y * hw + x] = smoothstep(grainMidLo, grainMidHi, mid)
                    * (1 - smoothstep(grainRatioLo, grainRatioHi, f / 9 / (mid + grainFloor)))
                    * (1 - smoothstep(grainEdgeLo, grainEdgeHi, hi - lo)) * q
            }
        }
        return smear
    }

    /// The grain tile (``grainTileSize`` square, row by row): white noise (Box-Muller of the hash) minus its 1 2 1 blur,
    /// wrapping round, scaled to unit RMS: blue-ish, no flat-area blotches.
    static func grainTile() -> [Float] {
        let n = grainTileSize
        var white = [Float](repeating: 0, count: n * n)
        for y in 0..<n {
            for x in 0..<n {
                // Android divides by 16777217f, which a float holds as 2^24
                let u1 = (Float(hash(x, y, 11) >> 8) + 1) / 16_777_216, u2 = unit(hash(x, y, 12))
                white[y * n + x] = Float((-2 * log(Double(u1))).squareRoot() * cos(2 * Double.pi * Double(u2)))
            }
        }
        var tile = [Float](repeating: 0, count: n * n)
        var energy = 0.0
        for y in 0..<n {
            for x in 0..<n {
                var blur: Float = 0
                for j in -1...1 {
                    for i in -1...1 {
                        blur += white[((y + j + n) % n) * n + (x + i + n) % n] * Float((2 - abs(i)) * (2 - abs(j))) / 16
                    }
                }
                tile[y * n + x] = white[y * n + x] - blur
                energy += Double(tile[y * n + x] * tile[y * n + x])
            }
        }
        let scale = Float(1 / (energy / Double(n * n)).squareRoot())
        return tile.map { $0 * scale }
    }

    /// The tile's offset (x, y) for Pearl's picture number `picture`: a new place every picture.
    static func grainOffset(_ picture: Int) -> SIMD2<Int32> {
        SIMD2(Int32(hash(picture, picture, 13) & UInt32(grainTileSize - 1)),
              Int32(hash(picture, picture, 14) & UInt32(grainTileSize - 1)))
    }

    /// The grain at the output size: `amplitude` × the smear map (`hw` × `hh`, read bilinearly) × a fade-in from dark
    /// (smoothstep of the pixel's luma) × the tile at the picture's offset, added to R, G and B.
    static func grain(
        _ out: PearlFilter.Picture, _ smear: [Float], _ hw: Int, _ hh: Int, _ amplitude: Float, _ picture: Int
    ) -> PearlFilter.Picture {
        if amplitude <= 0 { return out }
        let tile = grainTile(), offset = grainOffset(picture), n = grainTileSize
        var result = PearlFilter.Picture(width: out.width, height: out.height)
        for y in 0..<out.height {
            for x in 0..<out.width {
                let s = PearlFilter.bilinear(smear, hw, hh, (Float(x) + 0.5) / Float(out.width), (Float(y) + 0.5) / Float(out.height))
                let noise = tile[((y + Int(offset.y)) & (n - 1)) * n + ((x + Int(offset.x)) & (n - 1))]
                let g = amplitude * s * smoothstep(grainDarkLo, grainDarkHi, out.luma(x, y)) * noise
                for c in 0..<3 { result.set(c, x, y, max(0, min(1, out.at(c, x, y) + g))) }
            }
        }
        return result
    }

    // MARK: The whole picture

    /// What Pearl keeps from one picture to the next: its stream-size result and the deblocked picture's 4 px means.
    struct History {
        var last: PearlFilter.Picture?
        var mean: PearlFilter.Mip?
    }

    /// The steps' strengths: the constants in the app; the tests vary them.
    struct Tuning {
        var cdef = PearlSteps.cdefStrength, still = PearlSteps.stillBlend, carry = PearlSteps.carryWeight
        var grain = PearlSteps.grainAmplitude, deband = PearlSteps.debandK, qpGateExp = PearlSteps.qpGateExp
    }

    /// One picture of DELOS Pearl with its steps, as ``MetalPearl`` draws it: the stream picture at the net's inputs (as
    /// ``PearlFilter/run(_:_:_:_:_:_:_:)``), the stream's `meanQstep` and this picture's `qstep`; with the previous picture's
    /// `history` (updated) and, for the carry, each pixel's integer motion `vx`, `vy` (nil: no carry). `picture`: Pearl's
    /// picture number (the grain's offset).
    static func frame(
        _ stream: PearlFilter.Picture, _ outWidth: Int, _ outHeight: Int, _ sharpness: Float, _ net: NacreNet, _ hdr: Bool,
        _ qn: Float, _ meanQstep: Float, _ qstep: Float, _ history: inout History, _ vx: [Int]?, _ vy: [Int]?,
        _ picture: Int, _ tuning: Tuning = Tuning()
    ) -> PearlFilter.Picture {
        let w = stream.width, h = stream.height
        let scale = qpScale(qstep, meanQstep, tuning.qpGateExp)
        let deblocked = PearlFilter.deblock(stream, scale: scale)
        let z = net.heads(NacreNet.features(deblocked, hdr), NacreNet.half(w), NacreNet.half(h), qn, NacreNet.sn(outHeight, h), NacreNet.on(outHeight))
        let p = NacreNet.params(z, w, h, sharpness)
        let x1 = PearlFilter.mix(stream, deblocked, p)
        let cdef = cdefStrength(meanQstep, tuning.cdef)
        let smoothed = smooth(x1, cdef > 0 ? cdefCodes(x1) : nil, cdef, p.smooth)
        var gate = [Float](repeating: 0, count: w * h)
        var xd = PearlFilter.detail(
            smoothed, p, gateScale: scale, debandThreshold: debandThreshold(meanQstep, tuning.deband), gateOut: &gate)
        let mean = PearlFilter.Mip.of(deblocked, PearlFilter.clarityLevel)
        if let last = history.last, let before = history.mean {
            xd = still(xd, last, change(mean, before), mean.width, mean.height, meanQstep, tuning.still)
            if let vx, let vy { xd = carry(xd, gate, last, vx, vy, meanQstep, tuning.carry) }
        }
        history.last = xd
        history.mean = mean
        var out = PearlFilter.upscale(xd, outWidth, outHeight)
        if tuning.grain > 0 { out = grain(out, grainSmear(xd, meanQstep), (w + 1) / 2, (h + 1) / 2, tuning.grain, picture) }
        return out
    }
}
