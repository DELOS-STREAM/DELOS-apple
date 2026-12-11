import Foundation
import Testing
@testable import DelosMedia

/// DELOS Pearl's net (``PearlNet``) and the whole CPU reference against the PyTorch Pearl the net was trained through: the
/// golden pictures DELOS for Android's `tools/pearl/export_weights.py` ran through `tools/pearl/pearlnet.py` with the
/// shipped weights (`Fixtures/pearl_golden.json`, Android's `pearl_golden.json`). Ported from Android's PearlNetTest.
@Suite struct PearlNetTests {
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
        let outWidth: Int?
        let outHeight: Int?
        let hdr: Bool
        let sharpness: Float
        let input: [Int]
        let heads: [[Float]]
        let detailed: [Float]
        let output: [Float]?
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
        let url = try #require(PearlNet.weightsURL)
        return try #require(try JSONSerialization.jsonObject(with: Data(contentsOf: url)) as? [String: Any])
    }

    @Test func theCPUReferenceIsThePyTorchPearl() throws {
        let net = try PearlNet.shipped()
        let golden = try JSONDecoder().decode(Golden.self, from: Fixtures.data("pearl_golden.json"))
        #expect(net.name == golden.net)
        for c in golden.cases {
            let stream = Self.picture(c)
            let z = net.heads(PearlNet.features(PearlFilter.deblock(stream), c.hdr), PearlNet.half(c.width), PearlNet.half(c.height))
            var heads: Float = 0
            for k in z.indices { for i in z[k].indices { heads = max(heads, abs(z[k][i] - c.heads[k][i])) } }
            #expect(heads < Self.golden, "\(c.name) heads \(heads)")
            let detailed = PearlFilter.detailed(stream, c.sharpness, net, c.hdr)
            let detail = Self.difference(detailed, c.detailed)
            #expect(detail < Self.golden, "\(c.name) detailed \(detail)")
            if let output = c.output, let width = c.outWidth, let height = c.outHeight {
                let error = Self.difference(PearlFilter.upscale(detailed, width, height), output)
                #expect(error < Self.golden, "\(c.name) output \(error)")
            }
        }
    }

    @Test func theShippedNetIsTheResidualNetOfSixChannels() throws {
        let net = try PearlNet.shipped()
        #expect(net.channels == 6)
        #expect(net.residual)
        #expect(net.headCount == PearlNet.parameterCount + PearlNet.residualCount)
    }

    @Test func aWeightsFileOfTheWrongShapeIsRefused() throws {
        let good = try Self.weightsObject()
        func parse(_ change: (inout [String: Any]) -> Void) throws -> PearlNet {
            var object = good
            change(&object)
            return try PearlNet.parse(JSONSerialization.data(withJSONObject: object))
        }
        // The unchanged file reads
        #expect(try parse { _ in }.channels == 6)
        #expect(throws: PearlNet.Malformed.self) { try parse { $0["format"] = PearlNet.format + 1 } }
        #expect(throws: PearlNet.Malformed.self) { try parse { $0["channels"] = PearlNet.maxChannels + 1 } }
        // Heads for the residual net without the residual flag
        #expect(throws: PearlNet.Malformed.self) { try parse { $0["residual"] = false } }
        #expect(throws: PearlNet.Malformed.self) { try parse { $0["dw3"] = nil } }
    }

    @Test func theKernelGetsTheWeightsUnchanged() throws {
        let net = try PearlNet.shipped()
        let constants = net.constants
        // 291 weights: the layers one after the other, each its weights row by row and then its biases
        let c = net.channels, heads = net.headCount
        #expect(constants.count == c * 10 + c + 2 * (c * 9 + c) + c * c + c + heads * c + heads)
        let head = constants.count - heads * c - heads
        for o in 0..<heads {
            for k in 0..<c { #expect(constants[head + o * c + k] == net.head.weight[o][k]) }
            #expect(constants[constants.count - heads + o] == net.head.bias[o])
        }
        #expect(Array(constants[0..<10]) == net.l1.weight[0])
    }

    @Test func theSharpnessSettingAddsToTheNetsDetailAndClarity() {
        // Heads at 0 everywhere: detail strength 0.7, gate scale 1, clarity 0.4, residual 0
        var z = [[Float]](repeating: [Float](repeating: 0, count: 4), count: PearlNet.parameterCount + PearlNet.residualCount)
        let s0 = PearlNet.params(z, 4, 4, 0), s100 = PearlNet.params(z, 4, 4, 1)
        #expect(abs(s0.deblock[5] - 1) <= 1e-6)
        #expect(abs(s0.smooth[5] - 0.5) <= 1e-6)
        #expect(abs(s0.detail[5] - 0.7) <= 1e-6)
        #expect(abs(s0.gate[5] - 1) <= 1e-6)
        #expect(abs(s0.clarity[5] - 0.4) <= 1e-6)
        #expect(s0.residual?[5] == 0)
        #expect(abs(s100.detail[5] - (0.7 + PearlNet.sharpnessDetail)) <= 1e-6)
        #expect(abs(s100.clarity[5] - (0.4 + PearlNet.sharpnessClarity)) <= 1e-6)
        // Out of range settings count as their end
        #expect(PearlNet.params(z, 4, 4, 3).detail[5] == s100.detail[5])
        // The detail strength stays at its cap however strong the net and the setting
        z[2] = [20, 20, 20, 20]
        #expect(abs(PearlNet.params(z, 4, 4, 1).detail[5] - PearlNet.detailMax) <= 1e-6)
        // Without the residual heads there is no residual
        #expect(PearlNet.params([[Float]](repeating: [0, 0, 0, 0], count: PearlNet.parameterCount), 4, 4, 0).residual == nil)
    }

    @Test func theResidualIsOneHeadPerPixelOfTheBlock() throws {
        // A 4x2 stream: one row of two half-size pixels; the residual heads 5...8 are the block's pixels row by row
        var z = [[Float]](repeating: [0, 0], count: PearlNet.parameterCount + PearlNet.residualCount)
        for k in 0..<PearlNet.residualCount {
            z[PearlNet.parameterCount + k] = [0.1 * Float(k + 1), -0.1 * Float(k + 1)]
        }
        let residual = try #require(PearlNet.params(z, 4, 2, 0).residual)
        let expected: [Float] = [0.1, 0.2, -0.1, -0.2, 0.3, 0.4, -0.3, -0.4]
        for i in expected.indices {
            #expect(abs(residual[i] - PearlNet.residualMax * Float(tanh(Double(expected[i])))) <= 1e-7, "\(i)")
        }
    }
}
