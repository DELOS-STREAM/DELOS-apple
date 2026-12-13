import Foundation

/// Nacre, DELOS Pearl's net, ported 1:1 from DELOS for Android's `NacreNet.java` (issue #116, owner 2026-12-11; Nacre since
/// 2026-12-13): a tiny network at half the stream's size that picks, for every part of the picture, how strongly Pearl
/// deblocks, smooths, sharpens and lifts clarity there, and a small luma correction of its own. This type is the CPU
/// reference of the net kernel (`pearlNet` in PearlShaders.metal; Android: the three passes `pearl_net_features.frag`,
/// `pearl_net_context.frag`, `pearl_net_heads.frag`) and of how the stream-size kernels turn the net's outputs into Pearl's
/// parameters; ``PearlFilter`` runs the filter with them.
///
/// The weights are data: `nacre.json` (a resource of DelosMedia, byte for byte Android's `assets/delos/nacre.json`,
/// written by Android's `tools/pearl/export_weights.py` from a trained checkpoint) is the only file that changes when the
/// net is retrained. ``constants`` lays them out as the one constant buffer the net kernel reads. The PyTorch definition the
/// net was trained with (Android's `tools/pearl/pearlnet.py`) is the ground truth; NacreNetTests checks this type against
/// its golden pictures.
///
/// Layout (pearlnet.PNet, depth 3): ten features per half-size pixel and three inputs constant over a frame (the stream's
/// bit rate ``qn(_:)``, the upscale's scale ``sn(_:_:)`` and Pearl's output height ``on(_:)``), then a 1 × 1 layer to
/// ``channels`` channels, a depthwise 3 × 3 and a 1 × 1 layer, a depthwise 3 × 3 with dilation 2, each followed by ReLU,
/// then the 1 × 1 heads. The constant inputs fold into layer 1's bias once per frame (``l1Bias(_:_:_:)``), so the
/// per-pixel work is that of the ten features. Every 3 × 3 repeats the edge pixel outside the picture, as a texture read
/// clamped to its edge.
///
/// Debug builds also carry Nacre 2's faithful variant (``faithfulWeights``, format 3) and the previous net, gq1
/// (``oldWeights``, format 2: no output-height input), resources of the app's debug build only, for the stream menu's
/// comparison switch (``PearlNetSwitch``). Android keeps gq1's small-output
/// strength rule for the switch; DELOS for Apple never had that rule, so its gq1 runs as it shipped here (full strength).
struct NacreNet: Decodable, Sendable {
    /// The weights resource's name (Android `WEIGHTS`, `delos/nacre.json`).
    static let weights = "nacre"
    /// gq1's weights, a resource of the app's debug build only (Android `OLD_WEIGHTS`, `delos/pearl_net_gq1.json`).
    static let oldWeights = "pearl_net_gq1"
    /// Nacre 2's faithful variant, a resource of the app's debug build only (Android `FAITHFUL_WEIGHTS`,
    /// `delos/nacre_faithful.json`): trained to the perceptual optimum against the original.
    static let faithfulWeights = "nacre_faithful"
    /// The weights file's layout version, `export_weights.py`'s FORMAT.
    static let format = 3
    /// gq1's layout: the inputs without the output height (Android `OLD_FORMAT`).
    static let oldFormat = 2
    /// Features per half-size pixel (Android `FEATURES`): the 2 × 2 luma block minus its mean (4), the mean, range, detail,
    /// grid x, grid y, HDR.
    static let featureCount = 10
    /// Layer 1's inputs (Android `INPUTS`): the features, then the bit rate, the scale and the output height (columns
    /// ``qInput``, ``scaleInput``, ``outInput``); gq1 has no output height.
    static let inputCount = featureCount + 3
    static let qInput = featureCount, scaleInput = featureCount + 1, outInput = featureCount + 2
    /// The names the weights file gives the last three inputs (Android `Q_NAME`, `SCALE_NAME`, `OUT_NAME`).
    static let qName = "q", scaleName = "scale", outName = "out"
    /// The output height at which the output-height input is 0 (Android `OUT_REFERENCE_HEIGHT`).
    static let outReferenceHeight = 1440
    /// The bits per stream pixel the net is fed are kept within these (Android `Q_MIN_BPP`, `Q_MAX_BPP`). The cap:
    /// near-clean streams (PC streams at 100 or 200 Mbps) run as at 0.3 bpp (37 Mbps at 1080p60), where the net sharpens
    /// like the fixed Pearl with less halo and noise; above it, the net backs off towards a soft, very clean picture.
    static let qMinBpp: Float = 0.01, qMaxBpp: Float = 0.3
    /// The most channels the net carries (Android `MAX_CHANNELS`: two RGBA16F targets there).
    static let maxChannels = 8
    /// Heads (Android `PARAMETERS`): deblock, smoothing, detail strength, gate scale, clarity; with the residual
    /// ``residualCount`` more (Android `RESIDUALS`, one per 2 × 2 pixel).
    static let parameterCount = 5
    static let residualCount = 4
    /// The features' range and detail measures and the block's luma differences are scaled by this.
    static let featureScale: Float = 16
    /// The decoder's 8 px grid at half size: a half-size column (row) is a block border column (row) when its index mod 4
    /// is 0 or 3.
    static let grid = 4

    /// The bounds of the parameter maps the heads are squeezed into (pearlnet.params_from). Deblock: 0–2 × Pearl's deblock.
    static let deblockMax: Float = 2
    /// Smoothing (3 × 3 blur mixed in): 0–1.
    static let smoothMax: Float = 1
    /// Detail strength (Sharpen only's filter, peak lobe 0.2 × √strength): 0–1.4. Also the cap with the Sharpness setting
    /// added: at 1.4 the filter's denominator 1 + 4 w stays above 0.05.
    static let detailMax: Float = 1.4
    /// The noise gate's thresholds scale by gateScale ^ tanh(head): ¼ to 4 times 1–6 code values.
    static let gateScale: Float = 4
    /// Clarity amount: 0–0.8.
    static let clarityMax: Float = 0.8
    /// The net's own luma correction per stream pixel: within ±6 code values.
    static let residualMax: Float = 6 / 255
    /// The Sharpness setting (0–1) adds this much detail strength (capped at ``detailMax``) ...
    static let sharpnessDetail: Float = 0.3
    /// ... and this much clarity, on top of the net's maps: the increments of the fixed Pearl it replaced.
    static let sharpnessClarity: Float = 0.15

    /// A weights file that is not of ``format`` (or gq1's ``oldFormat``) or of the layout's shapes.
    struct Malformed: Error, CustomStringConvertible {
        let description: String
    }

    /// One layer: weight[out][in] (1 × 1) or weight[channel][ky × 3 + kx] (depthwise 3 × 3), bias[out].
    struct Layer: Decodable, Sendable {
        let weight: [[Float]]
        let bias: [Float]
    }

    let format: Int
    let name: String
    let channels: Int
    let features: Int
    let inputs: [String]?
    let residual: Bool
    let l1: Layer
    let dw2: Layer
    let pw2: Layer
    let dw3: Layer
    let head: Layer

    /// Reads and checks a weights file: Nacre's format, or gq1's (the debug comparison switch).
    static func parse(_ json: Data) throws -> NacreNet {
        let net: NacreNet
        do {
            net = try JSONDecoder().decode(NacreNet.self, from: json)
        } catch {
            throw Malformed(description: "Pearl net: \(error)")
        }
        guard net.format == format || net.format == oldFormat else { throw Malformed(description: "Pearl net: unknown format") }
        let count = net.hasOut ? inputCount : inputCount - 1
        guard net.features == count, (1...maxChannels).contains(net.channels) else {
            throw Malformed(description: "Pearl net: \(net.features) inputs, \(net.channels) channels")
        }
        guard let inputs = net.inputs, inputs.count == count, inputs[qInput] == qName, inputs[scaleInput] == scaleName,
              !net.hasOut || inputs[outInput] == outName
        else {
            throw Malformed(description: "Pearl net: the last inputs are not \(qName), \(scaleName)\(net.hasOut ? ", \(outName)" : "")")
        }
        let c = net.channels
        try check(net.l1, c, count, "l1")
        try check(net.dw2, c, 9, "dw2")
        try check(net.pw2, c, c, "pw2")
        try check(net.dw3, c, 9, "dw3")
        try check(net.head, net.headCount, c, "head")
        return net
    }

    /// The weights resource.
    static var weightsURL: URL? { Bundle.module.url(forResource: weights, withExtension: "json") }

    /// gq1's weights, in the app's debug build only (nil elsewhere).
    static var oldWeightsURL: URL? { Bundle.main.url(forResource: oldWeights, withExtension: "json") }

    /// The net Pearl ships with: the weights resource.
    static func shipped() throws -> NacreNet {
        guard let url = weightsURL else { throw Malformed(description: "Pearl net: no \(weights).json") }
        return try parse(Data(contentsOf: url))
    }

    /// gq1, the debug comparison switch's old net; throws where the build has no gq1 (release builds, the tests).
    static func old() throws -> NacreNet {
        guard let url = oldWeightsURL else { throw Malformed(description: "Pearl net: no \(oldWeights).json") }
        return try parse(Data(contentsOf: url))
    }

    /// Nacre 2's faithful variant, the debug comparison switch's; throws where the build has none (release builds, the
    /// tests).
    static func faithful() throws -> NacreNet {
        guard let url = Bundle.main.url(forResource: faithfulWeights, withExtension: "json") else {
            throw Malformed(description: "Pearl net: no \(faithfulWeights).json")
        }
        return try parse(Data(contentsOf: url))
    }

    /// The net ``PearlNetSwitch`` names (``PearlNetSwitch/nacre`` the shipped one).
    static func choice(_ net: Int) throws -> NacreNet {
        switch net {
        case PearlNetSwitch.faithful: try faithful()
        case PearlNetSwitch.old: try old()
        default: try shipped()
        }
    }

    /// Whether layer 1 has the output-height input (Nacre; gq1 has not).
    var hasOut: Bool { format == Self.format }

    private static func check(_ layer: Layer, _ out: Int, _ input: Int, _ name: String) throws {
        guard layer.weight.count == out, layer.bias.count == out, layer.weight.allSatisfy({ $0.count == input }) else {
            throw Malformed(description: "Pearl net: layer \(name) is not \(out)x\(input)")
        }
    }

    /// The heads: ``parameterCount``, with the residual ``residualCount`` more (Android `heads()`).
    var headCount: Int { Self.parameterCount + (residual ? Self.residualCount : 0) }

    /// The half size of a stream dimension: an odd last column (row) pairs with itself.
    static func half(_ size: Int) -> Int { (size + 1) / 2 }

    /// The bit-rate input for a stream of `bpp` bits per pixel (averaged over the last frames): 0 at 0.125 bpp, 1 at 1 bpp,
    /// within -1.5...1.5. The caller keeps bpp within ``qMinBpp``...``qMaxBpp`` (``PearlQuality``).
    static func qn(_ bpp: Float) -> Float {
        let q = Float((log(Double(max(bpp, 1e-4))) / log(2.0) + 3.0) / 3.0)
        return max(-1.5, min(1.5, q))
    }

    /// The scale input for an upscale from `streamHeight` to `outHeight`: 0 at 1.5 ×, 1 at 2 ×; 1:1 and downscales as 1 ×.
    static func sn(_ outHeight: Int, _ streamHeight: Int) -> Float {
        max(-1, min(3, (Float(outHeight) / Float(streamHeight) - 1.5) * 2))
    }

    /// The output-height input for Pearl's output `outHeight` pixels tall (the height ``sn(_:_:)`` uses): 0 at 1440,
    /// 2 log2(outHeight / 1440) within -2...2 (1080: -0.83, 2160: 1.17).
    static func on(_ outHeight: Int) -> Float {
        let o = Float(2.0 * log(Double(outHeight) / Double(outReferenceHeight)) / log(2.0))
        return max(-2, min(2, o))
    }

    /// Layer 1's bias with the constant inputs folded in: `bias[c] + W[c][q] qn + W[c][scale] sn + W[c][out] on` (gq1:
    /// without the last term).
    func l1Bias(_ qn: Float, _ sn: Float, _ on: Float) -> [Float] {
        let withOut = hasOut
        return (0..<channels).map { c in
            let w = l1.weight[c]
            return l1.bias[c] + w[Self.qInput] * qn + w[Self.scaleInput] * sn + (withOut ? w[Self.outInput] * on : 0)
        }
    }

    static func sigmoid(_ z: Float) -> Float { Float(1 / (1 + exp(-Double(z)))) }

    // MARK: The net, at half size

    /// The features of the deblocked picture, ``featureCount`` planes of half × half size: for the 2 × 2 block (top left
    /// first, row by row), its luma minus the block's mean (× 16, 4 planes), the mean, the largest five-pixel luma range in
    /// the block (× 16), the block's mean |luma - the clarity's local mean| (× 16), whether the column and the row are next
    /// to an 8 px block border, and the HDR flag.
    static func features(_ deblocked: PearlFilter.Picture, _ hdr: Bool) -> [[Float]] {
        let w = deblocked.width, h = deblocked.height, hw = half(w), hh = half(h)
        let mean = PearlFilter.Mip.of(deblocked, PearlFilter.clarityLevel)
        var f = [[Float]](repeating: [Float](repeating: 0, count: hw * hh), count: featureCount)
        var block = [Float](repeating: 0, count: 4)
        for j in 0..<hh {
            for i in 0..<hw {
                var mu: Float = 0, range: Float = 0, detail: Float = 0
                for k in 0..<4 {
                    let x = min(2 * i + (k & 1), w - 1), y = min(2 * j + (k >> 1), h - 1)
                    block[k] = deblocked.luma(x, y)
                    mu += block[k] * 0.25
                    range = max(range, PearlFilter.crossLumaRange(deblocked, x, y))
                    detail += abs(block[k] - mean.sample((Float(x) + 0.5) / Float(w), (Float(y) + 0.5) / Float(h))) * 0.25
                }
                let p = j * hw + i
                for k in 0..<4 { f[k][p] = (block[k] - mu) * featureScale }
                f[4][p] = mu
                f[5][p] = range * featureScale
                f[6][p] = detail * featureScale
                f[7][p] = (i % grid) % 3 == 0 ? 1 : 0
                f[8][p] = (j % grid) % 3 == 0 ? 1 : 0
                f[9][p] = hdr ? 1 : 0
            }
        }
        return f
    }

    /// The net on the features of a `hw` × `hh` half-size picture at the bit-rate input `qn`, the scale input `sn` and the
    /// output-height input `on`: ``headCount`` planes of raw head outputs.
    func heads(_ features: [[Float]], _ hw: Int, _ hh: Int, _ qn: Float, _ sn: Float, _ on: Float) -> [[Float]] {
        let n = hw * hh
        let bias = l1Bias(qn, sn, on)
        var a = [[Float]](repeating: [Float](repeating: 0, count: n), count: channels)
        for p in 0..<n {
            for o in 0..<channels {
                var v = bias[o]
                for k in 0..<Self.featureCount { v += l1.weight[o][k] * features[k][p] }
                a[o][p] = max(0, v)
            }
        }
        let d = depthwise(a, dw2, hw, hh, 1)
        var b = [[Float]](repeating: [Float](repeating: 0, count: n), count: channels)
        for p in 0..<n {
            for o in 0..<channels {
                var v = pw2.bias[o]
                for k in 0..<channels { v += pw2.weight[o][k] * d[k][p] }
                b[o][p] = max(0, v)
            }
        }
        let c = depthwise(b, dw3, hw, hh, 2)
        var z = [[Float]](repeating: [Float](repeating: 0, count: n), count: headCount)
        for p in 0..<n {
            for o in 0..<headCount {
                var v = head.bias[o]
                for k in 0..<channels { v += head.weight[o][k] * max(0, c[k][p]) }
                z[o][p] = v
            }
        }
        return z
    }

    /// A depthwise 3 × 3 with taps `dilation` apart, the edge repeated outside the picture.
    private func depthwise(_ input: [[Float]], _ layer: Layer, _ w: Int, _ h: Int, _ dilation: Int) -> [[Float]] {
        var out = [[Float]](repeating: [Float](repeating: 0, count: w * h), count: channels)
        for o in 0..<channels {
            for y in 0..<h {
                for x in 0..<w {
                    var v = layer.bias[o]
                    for ky in 0..<3 {
                        let sy = max(0, min(h - 1, y + (ky - 1) * dilation))
                        for kx in 0..<3 {
                            let sx = max(0, min(w - 1, x + (kx - 1) * dilation))
                            v += layer.weight[o][ky * 3 + kx] * input[o][sy * w + sx]
                        }
                    }
                    out[o][y * w + x] = v
                }
            }
        }
        return out
    }

    // MARK: The parameters, at the stream's size

    /// Pearl's parameter maps for a `w` × `h` stream from the raw heads `z` at half size: the first five heads are read
    /// bilinearly at every stream pixel's centre and squeezed into their bounds, the Sharpness setting (`sharpness`, 0–1)
    /// is added to the detail strength and the clarity; the residual heads are one per pixel of each 2 × 2 block (top left
    /// first, row by row).
    static func params(_ z: [[Float]], _ w: Int, _ h: Int, _ sharpness: Float) -> PearlFilter.Params {
        let hw = half(w), hh = half(h)
        let t = max(0, min(1, sharpness))
        var p = PearlFilter.Params(width: w, height: h, withResidual: z.count > parameterCount)
        for y in 0..<h {
            for x in 0..<w {
                let i = y * w + x
                let u = (Float(x) + 0.5) / Float(w), v = (Float(y) + 0.5) / Float(h)
                func head(_ k: Int) -> Float { PearlFilter.bilinear(z[k], hw, hh, u, v) }
                p.deblock[i] = deblockMax * sigmoid(head(0))
                p.smooth[i] = smoothMax * sigmoid(head(1))
                p.detail[i] = min(detailMax, detailMax * sigmoid(head(2)) + sharpnessDetail * t)
                p.gate[i] = Float(pow(Double(gateScale), tanh(Double(head(3)))))
                p.clarity[i] = clarityMax * sigmoid(head(4)) + sharpnessClarity * t
                if p.residual != nil {
                    p.residual?[i] = residualMax * Float(tanh(Double(z[parameterCount + 2 * (y & 1) + (x & 1)][(y / 2) * hw + x / 2])))
                }
            }
        }
        return p
    }

    // MARK: The kernel's constants

    /// The weights as the net kernel's constant buffer (Android: `glsl()`, GLSL constants put in place of the shaders'
    /// marker line): each layer's weights row by row, then its biases, in the order l1, dw2, pw2, dw3, head. Layer 1 gets the
    /// ``featureCount`` columns of its weight only and no bias: its bias, with the frame inputs folded in, is the
    /// features kernel's per-frame `l1Bias` buffer (``l1Bias(_:_:_:)``).
    var constants: [Float] {
        l1.weight.flatMap { $0.prefix(Self.featureCount) } + [dw2, pw2, dw3, head].flatMap { $0.weight.joined() + $0.bias }
    }
}
