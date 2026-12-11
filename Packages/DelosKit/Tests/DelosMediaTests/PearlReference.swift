import Foundation
import simd
@testable import DelosMedia

/// DELOS Pearl on the CPU, written again from the network file itself rather than from the generated kernels: igv's
/// FSRCNNX_x2_8-0-4-1.glsl is read here line by line (its own parser, not tools/pearl/generate_shaders.py), every pass
/// runs on its own as mpv runs it (bias, taps with the edge clamped, PReLU) in single precision, with each saved feature
/// map rounded to half precision as the GPU's `rgba16Float` textures store it, and the file's aggregation gives the 2×
/// luma. The combine is DELOS for Android's (Pearl.java:48-60): bilinear 2× luma at the output's size, Pearl's own bounded
/// sharpening, the luma difference added to the bilinear colour.
struct PearlReference {
    struct Tap {
        var texture: String
        var dx: Int
        var dy: Int
        /// 4 weights (a scalar input), 16 (GLSL's column-major mat4) or none (the texture added as it is).
        var weights: [Float]
    }

    struct Pass {
        var save: String
        var bias: SIMD4<Float>
        var taps: [Tap] = []
        var prelu: SIMD4<Float>?
    }

    let passes: [Pass]

    /// The network file of the repository (ThirdParty/fsrcnnx).
    static let networkFile = URL(fileURLWithPath: #filePath)
        .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        .deletingLastPathComponent().deletingLastPathComponent()
        .appendingPathComponent("ThirdParty/fsrcnnx/FSRCNNX_x2_8-0-4-1.glsl")

    init(file: URL = Self.networkFile) throws {
        let text = try String(contentsOf: file, encoding: .utf8)
        var passes: [Pass] = []
        for block in text.components(separatedBy: "//!HOOK").dropFirst() {
            guard let save = Self.first(#"//!SAVE (\w+)"#, in: block)?.first, let hook = block.range(of: "vec4 hook()") else { continue }
            let body = block[hook.upperBound...]
            let lines = body[body.index(after: body.firstIndex(of: "{")!)..<body.lastIndex(of: "}")!]
                .split(separator: "\n").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
            var pass = Pass(save: save, bias: .zero)
            for line in lines {
                if line.hasPrefix("vec4 res = vec4(") {
                    pass.bias = Self.vector(Self.numbers(after: "vec4(", in: line))
                } else if line.hasPrefix("res = max(res, vec4(0.0)) + vec4(") {
                    pass.prelu = Self.vector(Self.numbers(after: "+ vec4(", in: line))
                } else if line.hasPrefix("res += ") {
                    guard let groups = Self.first(#"(\w+)_texOff\((?:vec2\((-?[\d.]+),\s*(-?[\d.]+)\)|0)\)"#, in: line) else {
                        throw ParseError(line: line)
                    }
                    let dx = groups.count > 1 ? Int(Float(groups[1])!) : 0, dy = groups.count > 2 ? Int(Float(groups[2])!) : 0
                    let weights: [Float]
                    if line.hasPrefix("res += mat4") {
                        weights = Self.numbers(after: "(", in: line)
                    } else if line.hasPrefix("res += vec4(") {
                        weights = Self.numbers(after: "vec4(", in: line)
                    } else {
                        weights = []
                    }
                    guard [0, 4, 16].contains(weights.count) else { throw ParseError(line: line) }
                    pass.taps.append(Tap(texture: groups[0], dx: dx, dy: dy, weights: weights))
                } else if !line.hasPrefix("return ") {
                    throw ParseError(line: line)
                }
            }
            passes.append(pass)
        }
        self.passes = passes
    }

    struct ParseError: Error { var line: String }

    /// The 2× luma of `image` (row 0 at the top): width × 2 by height × 2, row by row.
    func network(_ image: ReferenceImage) -> [Float] {
        let w = image.width, h = image.height
        let luma = image.pixels.map { p in Self.half(p.x * 0.2126 + p.y * 0.7152 + p.z * 0.0722) }
        var maps: [String: [SIMD4<Float>]] = [:]
        func read(_ texture: String, _ x: Int, _ y: Int) -> SIMD4<Float> {
            let i = min(max(y, 0), h - 1) * w + min(max(x, 0), w - 1)
            return texture == "LUMA" ? SIMD4(luma[i], 0, 0, 1) : maps[texture]![i]
        }
        for pass in passes {
            var out = [SIMD4<Float>](repeating: .zero, count: w * h)
            for y in 0..<h {
                for x in 0..<w {
                    var res = pass.bias
                    for tap in pass.taps {
                        let v = read(tap.texture, x + tap.dx, y + tap.dy)
                        switch tap.weights.count {
                        case 0: res += v
                        case 4: res += SIMD4(tap.weights[0], tap.weights[1], tap.weights[2], tap.weights[3]) * v.x
                        default:
                            for c in 0..<4 {
                                res += SIMD4(tap.weights[4 * c], tap.weights[4 * c + 1], tap.weights[4 * c + 2], tap.weights[4 * c + 3]) * v[c]
                            }
                        }
                    }
                    if let a = pass.prelu { res = simd_max(res, .zero) + a * simd_min(res, .zero) }
                    out[y * w + x] = SIMD4(Self.half(res.x), Self.half(res.y), Self.half(res.z), Self.half(res.w))
                }
            }
            maps[pass.save] = out
        }
        // The file's aggregation: 2× pixel (X, Y) is channel (X mod 2) * 2 + (Y mod 2) of the last map's texel (X/2, Y/2)
        let sub = maps[passes.last!.save]!
        return (0..<(h * 2)).flatMap { y in (0..<(w * 2)).map { x in sub[(y / 2) * w + x / 2][(x % 2) * 2 + (y % 2)] } }
    }

    /// DELOS Pearl's picture of `image` at `width` × `height`.
    func upscale(_ image: ReferenceImage, width: Int, height: Int) -> ReferenceImage {
        let grid = network(image), gw = image.width * 2, gh = image.height * 2
        func at(_ x: Int, _ y: Int) -> Float { grid[min(max(y, 0), gh - 1) * gw + min(max(x, 0), gw - 1)] }
        func luma(_ u: Float, _ v: Float) -> Float {
            let px = u * Float(gw) - 0.5, py = v * Float(gh) - 0.5
            let bx = Int(px.rounded(.down)), by = Int(py.rounded(.down)), fx = px - Float(bx), fy = py - Float(by)
            let top = at(bx, by) * (1 - fx) + at(bx + 1, by) * fx, bottom = at(bx, by + 1) * (1 - fx) + at(bx + 1, by + 1) * fx
            return top * (1 - fy) + bottom * fy
        }
        let dx = 1 / Float(width), dy = 1 / Float(height)
        return ReferenceImage(width: width, height: height) { x, y in
            let u = (Float(x) + 0.5) * dx, v = (Float(y) + 0.5) * dy
            var c = luma(u, v)
            let l = luma(u - dx, v), r = luma(u + dx, v), t = luma(u, v - dy), b = luma(u, v + dy)
            let lo = min(c, l, r, t, b), hi = max(c, l, r, t, b), limit = min(0.06, (hi - lo) * 0.25)
            c += ((c - (l + r + t + b) * 0.25) * MetalPearl.ownSharpness * 0.375).clamped(-limit, limit)
            let colour = image.sample(u, v)
            let difference = c - (colour.x * 0.2126 + colour.y * 0.7152 + colour.z * 0.0722)
            return SIMD4((colour.x + difference).clamped(0, 1), (colour.y + difference).clamped(0, 1), (colour.z + difference).clamped(0, 1), 1)
        }
    }

    static func half(_ value: Float) -> Float { Float(Float16(value)) }

    private static func vector(_ v: [Float]) -> SIMD4<Float> { SIMD4(v[0], v[1], v[2], v[3]) }

    /// The comma-separated numbers inside the parentheses that open with `prefix`.
    private static func numbers(after prefix: String, in line: String) -> [Float] {
        let start = line.range(of: prefix)!.upperBound
        let end = line[start...].firstIndex(of: ")")!
        return line[start..<end].split(separator: ",").map { Float($0.trimmingCharacters(in: .whitespaces))! }
    }

    /// The capture groups of the first match of `pattern` (groups that did not take part are left out).
    private static func first(_ pattern: String, in text: String) -> [String]? {
        let regex = try! NSRegularExpression(pattern: pattern)
        guard let match = regex.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)) else { return nil }
        return (1..<match.numberOfRanges).compactMap { Range(match.range(at: $0), in: text).map { String(text[$0]) } }
    }
}
