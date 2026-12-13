import Foundation
import Testing
@testable import DelosMedia

/// Nacre 2, DELOS Pearl's net (``NacreNet``), and the whole CPU reference against the PyTorch Pearl the net was trained
/// through: the golden pictures DELOS for Android's `tools/pearl/export_weights.py` ran through `tools/pearl/pearlnet.py`
/// with the shipped weights (`Fixtures/nacre_golden.json`, Android's `nacre_golden.json`), each at its bit rate, scale and
/// output height; Nacre 2's faithful variant and gq1, the debug comparison switch's other nets, against their own
/// (`nacre_faithful_golden.json`, `pearl_gq1_golden.json`). Ported from Android's NacreNetTest.
@Suite struct NacreNetTests {
    /// The CPU reference keeps to the PyTorch Pearl within this (a twentieth of a code value).
    static let golden: Float = 2e-4

    private struct Golden: Decodable {
        let net: String
        let cases: [Case]
    }

    private struct Case: Decodable {
        let name: String
        let width: Int
        let height: Int
        let outWidth: Int
        let outHeight: Int
        let hdr: Bool
        let sharpness: Float
        let bpp: Float
        /// Nacre's output-height input the PyTorch Pearl ran at (absent for gq1).
        let outHeight_on: Float?
        let input: [Int]
        let heads: [[Float]]
        let detailed: [Float]
        let output: [Float]
    }

    private static func picture(_ c: Case) -> PearlFilter.Picture {
        var p = PearlFilter.Picture(width: c.width, height: c.height)
        for i in 0..<(c.width * c.height) { for ch in 0..<3 { p.planes[ch][i] = Float(c.input[i * 3 + ch]) / 255 } }
        return p
    }

    /// The largest difference between a picture and interleaved RGB values.
    private static func difference(_ p: PearlFilter.Picture, _ rgb: [Float]) -> Float {
        var d: Float = 0
        for i in 0..<(p.width * p.height) { for ch in 0..<3 { d = max(d, abs(p.planes[ch][i] - rgb[i * 3 + ch])) } }
        return d
    }

    /// The weights resource as a JSON object.
    private static func weightsObject() throws -> [String: Any] {
        let url = try #require(NacreNet.weightsURL)
        return try #require(try JSONSerialization.jsonObject(with: Data(contentsOf: url)) as? [String: Any])
    }

    /// gq1's weights: a resource of the app's debug build (App/Shared), not of the package.
    static func old() throws -> NacreNet {
        let url = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
            .appendingPathComponent("../../../../App/Shared/\(NacreNet.oldWeights).json")
        return try NacreNet.parse(Data(contentsOf: url))
    }

    private static func golden(_ name: String) throws -> Golden {
        try JSONDecoder().decode(Golden.self, from: Fixtures.data(name))
    }

    @Test func theCPUReferenceIsThePyTorchPearl() throws {
        try Self.check(NacreNet.shipped(), Self.golden("nacre_golden.json"))
    }

    @Test func theOldNetStillRunsAsItWasTrained() throws {
        let gq1 = try Self.old()
        #expect(!gq1.hasOut)
        try Self.check(gq1, Self.golden("pearl_gq1_golden.json"))
    }

    /// Nacre 2's faithful variant: a resource of the app's debug build (App/Shared), not of the package.
    static func faithful() throws -> NacreNet {
        let url = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
            .appendingPathComponent("../../../../App/Shared/\(NacreNet.faithfulWeights).json")
        return try NacreNet.parse(Data(contentsOf: url))
    }

    @Test func theFaithfulVariantRunsAsItWasTrained() throws {
        let net = try Self.faithful()
        #expect(net.hasOut)
        try Self.check(net, Self.golden("nacre_faithful_golden.json"))
    }

    private static func check(_ net: NacreNet, _ golden: Golden) throws {
        #expect(net.name == golden.net)
        for c in golden.cases {
            let stream = Self.picture(c)
            // The golden bit rates go beyond the app's cap on purpose: the net itself is checked over its whole range
            let qn = NacreNet.qn(c.bpp), sn = NacreNet.sn(c.outHeight, c.height), on = NacreNet.on(c.outHeight)
            if let expected = c.outHeight_on { #expect(abs(on - expected) <= 1e-6, "\(c.name) on") }
            let z = net.heads(
                NacreNet.features(PearlFilter.deblock(stream), c.hdr), NacreNet.half(c.width), NacreNet.half(c.height), qn, sn, on)
            var heads: Float = 0
            for k in z.indices { for i in z[k].indices { heads = max(heads, abs(z[k][i] - c.heads[k][i])) } }
            #expect(heads < Self.golden, "\(c.name) heads \(heads)")
            let detailed = PearlFilter.detailed(stream, c.sharpness, net, c.hdr, qn, sn, on)
            let detail = Self.difference(detailed, c.detailed)
            #expect(detail < Self.golden, "\(c.name) detailed \(detail)")
            let error = Self.difference(PearlFilter.run(stream, c.outWidth, c.outHeight, c.sharpness, net, c.hdr, qn), c.output)
            #expect(error < Self.golden, "\(c.name) output \(error)")
        }
    }

    @Test func theOutputHeightFoldsIntoLayerOnesBias() throws {
        let net = try NacreNet.shipped()
        let at1080 = net.l1Bias(0.2, 0.5, NacreNet.on(1080)), at2160 = net.l1Bias(0.2, 0.5, NacreNet.on(2160))
        for c in 0..<net.channels {
            let expected = net.l1.weight[c][NacreNet.outInput] * (NacreNet.on(2160) - NacreNet.on(1080))
            #expect(abs(at2160[c] - at1080[c] - expected) <= 1e-5)
        }
        // gq1 has no such input: its bias ignores the output height
        let gq1 = try Self.old()
        #expect(gq1.l1Bias(0.2, 0.5, -2) == gq1.l1Bias(0.2, 0.5, 2))
    }

    @Test func theOutputHeightIsNormalisedAsTheNetWasTrained() {
        #expect(NacreNet.on(1440) == 0)
        #expect(abs(NacreNet.on(1080) + 0.830) <= 1e-3)
        #expect(abs(NacreNet.on(1200) + 0.526) <= 1e-3)
        #expect(abs(NacreNet.on(1548) - 0.209) <= 1e-3)
        #expect(abs(NacreNet.on(2160) - 1.170) <= 1e-3)
        #expect(NacreNet.on(300) == -2)
        #expect(NacreNet.on(8640) == 2)
    }

    @Test func theBitRateAndScaleInputsAreNormalisedAsTheNetWasTrained() {
        #expect(abs(NacreNet.qn(0.125)) <= 1e-6)
        #expect(abs(NacreNet.qn(1) - 1) <= 1e-6)
        #expect(NacreNet.qn(0.001) == -1.5)
        #expect(NacreNet.qn(100) == 1.5)
        // 1080p to 1620p is 1.5x, to 2160p 2x; 1:1 and downscales count as 1x
        #expect(abs(NacreNet.sn(1620, 1080)) <= 1e-6)
        #expect(abs(NacreNet.sn(2160, 1080) - 1) <= 1e-6)
        #expect(NacreNet.sn(1080, 1080) == -1)
        #expect(NacreNet.sn(720, 1080) == -1)
        #expect(NacreNet.sn(4320, 720) == 3)
    }

    /// The largest change of each parameter map between two sets of raw heads (the gate in its exponent, tanh).
    private static func mapChange(_ a: [[Float]], _ b: [[Float]], _ w: Int, _ h: Int) -> Float {
        let p = NacreNet.params(a, w, h, 0), q = NacreNet.params(b, w, h, 0)
        var d: Float = 0
        for i in 0..<(w * h) {
            d = max(d, abs(p.deblock[i] - q.deblock[i]))
            d = max(d, abs(p.smooth[i] - q.smooth[i]))
            d = max(d, abs(p.detail[i] - q.detail[i]))
            d = max(d, abs(p.clarity[i] - q.clarity[i]))
            d = max(d, Float(abs(log(Double(p.gate[i] / q.gate[i])) / log(Double(NacreNet.gateScale)))))
        }
        return d
    }

    @Test func aChangingBitRateMovesTheMapsGradually() throws {
        // A still picture while the measured bit rate drifts in 10 % steps over the whole trained range: no step in the look,
        // each map moves by less than 0.05 per step
        let net = try NacreNet.shipped()
        let c = try Self.golden("nacre_golden.json").cases[0]
        let features = NacreNet.features(PearlFilter.deblock(Self.picture(c)), false)
        let hw = NacreNet.half(c.width), hh = NacreNet.half(c.height)
        let sn = NacreNet.sn(c.outHeight, c.height), on = NacreNet.on(c.outHeight)
        var largest: Float = 0
        var previous = net.heads(features, hw, hh, NacreNet.qn(0.01), sn, on)
        var bpp: Float = 0.011
        while bpp < 3 {
            let z = net.heads(features, hw, hh, NacreNet.qn(bpp), sn, on)
            largest = max(largest, Self.mapChange(previous, z, c.width, c.height))
            previous = z
            bpp *= 1.1
        }
        #expect(largest < 0.05, "largest change per step \(largest)")
    }

    @Test func theShippedNetIsTheResidualNetOfSixChannels() throws {
        let net = try NacreNet.shipped()
        #expect(net.channels == 6)
        #expect(net.residual)
        #expect(net.headCount == NacreNet.parameterCount + NacreNet.residualCount)
    }

    @Test func aWeightsFileOfTheWrongShapeIsRefused() throws {
        let good = try Self.weightsObject()
        func parse(_ change: (inout [String: Any]) -> Void) throws -> NacreNet {
            var object = good
            change(&object)
            return try NacreNet.parse(JSONSerialization.data(withJSONObject: object))
        }
        // The unchanged file reads
        #expect(try parse { _ in }.channels == 6)
        #expect(throws: NacreNet.Malformed.self) { try parse { $0["format"] = NacreNet.format + 1 } }
        #expect(throws: NacreNet.Malformed.self) { try parse { $0["channels"] = NacreNet.maxChannels + 1 } }
        // Heads for the residual net without the residual flag
        #expect(throws: NacreNet.Malformed.self) { try parse { $0["residual"] = false } }
        #expect(throws: NacreNet.Malformed.self) { try parse { $0["dw3"] = nil } }
        // A net without the bit-rate, scale and output-height inputs, or with them in another order
        #expect(throws: NacreNet.Malformed.self) { try parse { $0["inputs"] = nil } }
        #expect(throws: NacreNet.Malformed.self) {
            try parse {
                var names = $0["inputs"] as! [String]
                names.swapAt(NacreNet.qInput, NacreNet.scaleInput)
                $0["inputs"] = names
            }
        }
        #expect(throws: NacreNet.Malformed.self) {
            try parse {
                var names = $0["inputs"] as! [String]
                names[NacreNet.outInput] = "qp"
                $0["inputs"] = names
            }
        }
        // Nacre's 13 columns under gq1's format number
        #expect(throws: NacreNet.Malformed.self) { try parse { $0["format"] = NacreNet.oldFormat } }
    }

    @Test func theKernelGetsTheWeightsUnchanged() throws {
        let net = try NacreNet.shipped()
        let constants = net.constants
        // 285 weights: the layers one after the other, each its weights row by row and then its biases; layer 1 without the
        // bit-rate, scale and output-height columns and without its bias (the features kernel's per-frame l1Bias)
        let c = net.channels, heads = net.headCount
        #expect(constants.count == c * NacreNet.featureCount + 2 * (c * 9 + c) + c * c + c + heads * c + heads)
        let head = constants.count - heads * c - heads
        for o in 0..<heads {
            for k in 0..<c { #expect(constants[head + o * c + k] == net.head.weight[o][k]) }
            #expect(constants[constants.count - heads + o] == net.head.bias[o])
        }
        for o in 0..<c {
            let row = o * NacreNet.featureCount
            #expect(Array(constants[row..<(row + NacreNet.featureCount)]) == Array(net.l1.weight[o].prefix(NacreNet.featureCount)))
        }
        #expect(constants[c * NacreNet.featureCount] == net.dw2.weight[0][0])
    }

    @Test func theSharpnessSettingAddsToTheNetsDetailAndClarity() {
        // Heads at 0 everywhere: detail strength 0.7, gate scale 1, clarity 0.4, residual 0
        var z = [[Float]](repeating: [Float](repeating: 0, count: 4), count: NacreNet.parameterCount + NacreNet.residualCount)
        let s0 = NacreNet.params(z, 4, 4, 0), s100 = NacreNet.params(z, 4, 4, 1)
        #expect(abs(s0.deblock[5] - 1) <= 1e-6)
        #expect(abs(s0.smooth[5] - 0.5) <= 1e-6)
        #expect(abs(s0.detail[5] - 0.7) <= 1e-6)
        #expect(abs(s0.gate[5] - 1) <= 1e-6)
        #expect(abs(s0.clarity[5] - 0.4) <= 1e-6)
        #expect(s0.residual?[5] == 0)
        #expect(abs(s100.detail[5] - (0.7 + NacreNet.sharpnessDetail)) <= 1e-6)
        #expect(abs(s100.clarity[5] - (0.4 + NacreNet.sharpnessClarity)) <= 1e-6)
        // Out of range settings count as their end
        #expect(NacreNet.params(z, 4, 4, 3).detail[5] == s100.detail[5])
        // The detail strength stays at its cap however strong the net and the setting
        z[2] = [20, 20, 20, 20]
        #expect(abs(NacreNet.params(z, 4, 4, 1).detail[5] - NacreNet.detailMax) <= 1e-6)
        // Without the residual heads there is no residual
        #expect(NacreNet.params([[Float]](repeating: [0, 0, 0, 0], count: NacreNet.parameterCount), 4, 4, 0).residual == nil)
    }

    @Test func theResidualIsOneHeadPerPixelOfTheBlock() throws {
        // A 4x2 stream: one row of two half-size pixels; the residual heads 5...8 are the block's pixels row by row
        var z = [[Float]](repeating: [0, 0], count: NacreNet.parameterCount + NacreNet.residualCount)
        for k in 0..<NacreNet.residualCount {
            z[NacreNet.parameterCount + k] = [0.1 * Float(k + 1), -0.1 * Float(k + 1)]
        }
        let residual = try #require(NacreNet.params(z, 4, 2, 0).residual)
        let expected: [Float] = [0.1, 0.2, -0.1, -0.2, 0.3, 0.4, -0.3, -0.4]
        for i in expected.indices {
            #expect(abs(residual[i] - NacreNet.residualMax * Float(tanh(Double(expected[i])))) <= 1e-7, "\(i)")
        }
    }
}
