#if DELOS_XBOX
import Foundation

/// "Esíčko", the background of the XBOX side (owner, 2026-12-27; `XboxWave.kt`, whose prototype's notes explain every number): one large wave of
/// wide, filled ribbons nested side by side crosses the picture. Each ribbon has its own green, is brightest at its leading edge and fades at its
/// ends; a white line runs along some leading edges, thick and glowing in the bends; thin lines run ahead. An original drawing from formulas, not a
/// copy of the console's.
///
/// It is laid out in 1920 × 1080 units fitted to the stage; the widths of lines and glows stay stage px. The time never starts over and its motions
/// have no common period: there is no loop and no seam. It answers to nothing on the screen: no focus, text or press changes it.
enum XboxWave {
    /// Frames a second at most: the PlayStation background's pace (`FRAME_NANOS`).
    static let fps = 30.0
    /// Seconds added to the clock: the first picture.
    static let start = 40.0
    /// How many seconds of the clock pass in one second: on a device the prototype's own pace looked still (owner, 2026-12-27).
    static let pace = 2.5
    /// The clock's second of the one picture the light look and reduced motion show.
    static let still = 140.0

    /// Origin x, y, the axis in degrees (rising to the right), how far the whole wave rises and sinks across it.
    static let place: SIMD4<Float> = [930, 640, -27, 60]
    /// Amplitude and length (wave length / 2π) of the large bend and of the small one that makes it irregular.
    static let bend: SIMD4<Float> = [172, 285, 26, 126]
    /// The bends' phases, how fast they travel along the wave (rad/s), the brightness of the fills.
    static let phase: SIMD4<Float> = [2.2, 0.7, 0.036, 1.15]
    /// Where the first ribbon lives along the axis, how much further along each newer one does, the length of the ends' fade.
    static let ends: SIMD4<Float> = [-900, 1600, 220, 460]
    /// The strength of the white line and its glow.
    static let edge: Float = 1.15
    /// A ribbon's width, the filled ribbons, how many ribbons a second pass, the thin lines ahead of them.
    static let ribbon: SIMD4<Float> = [84, 6, 0.05, 2]
    /// The ribbons a picture has: the filled ones, the thin lines ahead and the one that comes; the program's arrays have this size.
    static let ribbons = 9

    struct Greens: Equatable, Sendable {
        let base, deep, mid, leaf, lime: SIMD3<Float>
        /// The fills the ribbons take in turn.
        var fills: [SIMD3<Float>] { [mid, lime, deep, leaf] }

        init(base: SIMD3<Float>, deep: SIMD3<Float>, mid: SIMD3<Float>, leaf: SIMD3<Float>, lime: SIMD3<Float>) {
            (self.base, self.deep, self.mid, self.leaf, self.lime) = (base, deep, mid, leaf, lime)
        }

        init(base: Int, deep: Int, mid: Int, leaf: Int, lime: Int) {
            func rgb(_ value: Int) -> SIMD3<Float> { SIMD3(Float(value >> 16 & 0xFF), Float(value >> 8 & 0xFF), Float(value & 0xFF)) / 255 }
            self.init(base: rgb(base), deep: rgb(deep), mid: rgb(mid), leaf: rgb(leaf), lime: rgb(lime))
        }

        func towards(_ to: Greens, _ share: Float) -> Greens {
            func mix(_ from: SIMD3<Float>, _ to: SIMD3<Float>) -> SIMD3<Float> { from + (to - from) * share }
            return share >= 1 ? to : Greens(base: mix(base, to.base), deep: mix(deep, to.deep), mid: mix(mid, to.mid), leaf: mix(leaf, to.leaf), lime: mix(lime, to.lime))
        }

        /// As the wave lies over a game's picture (`Greens.over`): on a ground that adds nothing to it, its ribbons in the `hues` of the game's cover
        /// where it has any, each as bright as the green it stands for.
        func over(dark: Bool, _ hues: GameColors?) -> Greens {
            let ground = SIMD3<Float>(repeating: dark ? 0 : 1)
            guard let hues, hues.hues.count >= 3, hues.saturations.count >= 3 else { return Greens(base: ground, deep: deep, mid: mid, leaf: leaf, lime: lime) }
            func own(_ green: SIMD3<Float>, _ i: Int) -> SIMD3<Float> {
                let bright = Self.brightness(green) * (dark ? 0.62 : 1)
                var lightness = dark ? 14.0 : 72, color = SIMD3<Float>()
                repeat {
                    let shade = hsl(hues.hues[i], min(85 * hues.saturations[i], 100), lightness)
                    color = SIMD3(Float(shade.red), Float(shade.green), Float(shade.blue))
                    lightness += 1
                } while Self.brightness(color) < bright && lightness < 90
                return color
            }
            return Greens(base: ground, deep: own(deep, 0), mid: own(mid, 0), leaf: own(leaf, 1), lime: own(lime, 2))
        }

        static func brightness(_ color: SIMD3<Float>) -> Float { 0.2126 * pow(color.x, 2.2) + 0.7152 * pow(color.y, 2.2) + 0.0722 * pow(color.z, 2.2) }
    }

    // The base is the owner's dark green (2026-12-27), no longer the prototype's near black
    private static let dark = Greens(base: 0x0F1B0E, deep: 0x0A4F0A, mid: 0x107C10, leaf: 0x4F9A12, lime: 0x8CC00A)
    private static let light = Greens(base: 0xF3F6F1, deep: 0x93C27A, mid: 0xABD386, leaf: 0xC4E39A, lime: 0xDBF08A)

    static func greens(dark: Bool) -> Greens { dark ? Self.dark : light }

    /// What stands where the wave cannot be drawn, or not yet.
    static func base(dark: Bool) -> RGBA {
        let base = greens(dark: dark).base
        return RGBA(red: Double(base.x), green: Double(base.y), blue: Double(base.z))
    }

    /// How far the whole wave stands across its axis at [time].
    static func lift(_ time: Float) -> Float { place.w * (0.66 * sin(time * 0.041) + 0.34 * sin(time * 0.025 + 1.3)) }

    /// What ribbon [i] has the same everywhere in the picture at [time].
    struct Ribbon {
        let k, s, prev, age, ageF, start, end, glint, on, lineShare: Float
        let tint: SIMD3<Float>

        init(_ i: Int, _ time: Float, _ greens: Greens) {
            let turn = time * ribbon.z, whole = turn.rounded(.down)
            // m counts ribbons: 0 is the wave's front, negative behind it, positive ahead of it (a line only); k keeps its colour as it slides
            let m = ribbon.w - Float(i) + (turn - whole)
            func edgeAt(_ m: Float) -> Float { ribbon.x * (m + 0.13 * sin(1.7 * m)) }
            k = whole + Float(i)
            s = edgeAt(m)
            prev = edgeAt(m - 1)
            ageF = step01(1, -0.2, m)
            let ageB = step01(-ribbon.y, -ribbon.y + 2.6, m)
            age = ageF * ageB
            start = ends.x + ends.z * m
            end = ends.y + ends.z * m
            glint = 300 + 40 * sin(k)
            let far = step01(-4.4, -1.6, m), wave = sin(time * 0.037 + k * 1.31)
            on = (0.62 + 0.38 * wave * wave) * mix(0.25, 1, far)
            lineShare = ageB * step01(ribbon.w + 0.3, ribbon.w - 0.7, m) * mix(0.35, 1, far)
            let fraction = k * 0.3819 + 0.21, q = (fraction - fraction.rounded(.down)) * 4
            let (mid, lime, deep, leaf) = (greens.fills[0], greens.fills[1], greens.fills[2], greens.fills[3])
            func blend(_ a: SIMD3<Float>, _ b: SIMD3<Float>, _ share: Float) -> SIMD3<Float> { a + (b - a) * share }
            var a = blend(mid, lime, step01(0.6, 1, q))
            a = blend(a, deep, step01(1.6, 2, q))
            a = blend(a, leaf, step01(2.6, 3, q))
            tint = blend(a, mid, step01(3.6, 4, q))
        }
    }

    static func mix(_ from: Float, _ to: Float, _ share: Float) -> Float { from + (to - from) * share }

    static func step01(_ from: Float, _ to: Float, _ value: Float) -> Float {
        let v = min(max((value - from) / (to - from), 0), 1)
        return v * v * (3 - 2 * v)
    }

    /// What the program needs for one picture (`Frame` and `SHAPE`), in the order it reads them: [seconds] on the clock, [width] × [height] stage px at
    /// [scale] pixels each; [greens]: other colours than the side's own.
    static func uniforms(_ seconds: Double, dark: Bool, greens: Greens? = nil, width: Double, height: Double, scale: Double) -> [SIMD4<Float>] {
        let time = Float(seconds + start), greens = greens ?? self.greens(dark: dark)
        let ribbons = (0..<ribbons).map { Ribbon($0, time, greens) }
        var values: [SIMD4<Float>] = [
            [Float(width), Float(height), time, dark ? 0 : 1], place, bend, phase, ends,
            SIMD4(greens.base, lift(time)), SIMD4(greens.mid, edge), SIMD4(greens.leaf, Float(scale)), SIMD4(greens.lime, 0)]
        values += ribbons.map { [$0.s, $0.prev, $0.age, $0.ageF] }
        values += ribbons.map { [$0.start, $0.end, $0.glint, $0.k] }
        values += ribbons.map { SIMD4($0.tint, $0.lineShare) }
        values += ribbons.map { [$0.on, 0, 0, 0] }
        return values
    }

    /// The program (`XboxWave.kt · PROGRAM`), compiled while the app runs: a metallib is a resource, which every build of the package holds
    /// (docs/XBOX.md). `step01` is smoothstep written out, because the edges are often given from high to low, which the built-in one leaves
    /// undefined. What is the same for the whole picture is worked out once per frame (``Ribbon``), and a pixel works out only the ribbons that
    /// reach it.
    static let program = """
    #include <metal_stdlib>
    using namespace metal;
    static float step01(float from, float to, float v) { v = clamp((v - from) / (to - from), 0.0, 1.0); return v * v * (3.0 - 2.0 * v); }
    vertex float4 waveVertex(uint id [[vertex_id]]) { return float4(id == 1 ? 3.0 : -1.0, id == 2 ? 3.0 : -1.0, 0.0, 1.0); }
    fragment float4 waveFragment(float4 position [[position]], constant float4 *u [[buffer(0)]]) {
        float2 size = u[0].xy; float time = u[0].z; bool light = u[0].w > 0.5;
        float4 uPlace = u[1], uBend = u[2], uPhase = u[3], uEnds = u[4];
        float3 cBase = u[5].xyz, cMid = u[6].xyz, cLeaf = u[7].xyz, cLime = u[8].xyz, cEdge = float3(1.0);
        float uLift = u[5].w, uEdge = u[6].w;
        constant float4 *rEdge = u + 9, *rRun = u + 18, *rInk = u + 27, *rOn = u + 36;
        float2 px = position.xy / u[7].w;
        float2 fit = float2(1920.0, 1080.0) / size;
        float2 p = px * fit;
        // The point in the wave's own axes: along it (a) and across it towards the leading side (b)
        float an = uPlace.z * 0.017453292519943295;
        float2 dir = float2(cos(an), sin(an));
        float2 nor = float2(dir.y, -dir.x);
        float2 from0 = p - uPlace.xy;
        float a = dot(from0, dir);
        float b = dot(from0, nor);
        // The curve, its slope and its bend
        float x1 = a / uBend.y + uPhase.x - time * uPhase.z;
        float x2 = a / uBend.w + uPhase.y - time * uPhase.z * 1.37;
        float g = uBend.x * sin(x1) + uBend.z * sin(x2) + uLift;
        float g1 = uBend.x / uBend.y * cos(x1) + uBend.z / uBend.w * cos(x2);
        float g2 = -uBend.x / (uBend.y * uBend.y) * sin(x1) - uBend.z / (uBend.w * uBend.w) * sin(x2);
        float across = b - g;
        float2 gr = (nor - dir * g1) * fit;
        float toPx = 1.0 / max(length(gr), 0.2);
        float bend = clamp(abs(g2) / pow(1.0 + g1 * g1, 1.5) * 430.0, 0.0, 1.0);
        float3 rib = float3(0.0);
        float cov = 0.0, white = 0.0, halo = 0.0;
        for (int i = 0; i < 9; i++) {
            float2 edges = rEdge[i].xy;
            float d = (across - edges.x) * toPx;
            float db = (across - edges.y) * toPx;
            float4 run = rRun[i];
            if (d < 1.1 && db > -1.1) {
                float x = clamp((across - edges.y) / max(edges.x - edges.y, 1.0), 0.0, 1.0);
                float shown = step01(1.1, -1.1, d) * step01(-1.1, 1.1, db) * step01(run.x, run.x + uEnds.w, a) * step01(run.y, run.y - uEnds.w, a) * rEdge[i].z;
                float shade = mix(0.4, 1.0, pow(x, 1.3)) * (0.8 + 0.2 * step01(0.86, 1.0, x));
                float breath = 0.82 + 0.18 * sin(a / 430.0 + time * 0.05 + run.w * 1.9);
                rib += rInk[i].rgb * (shown * shade * breath);
                cov += shown;
            }
            // Further away than this the edge's glow is under a thousandth
            if (abs(d) < 180.0) {
                // The lit edge comes and goes along the curve and with time, thick in the bends
                float on = step01(0.1, 0.75, 0.5 + 0.5 * sin(a / run.z - time * 0.11 + run.w * 2.3)) * rOn[i].x;
                float thick = mix(0.55, 2.7, bend * on) * mix(0.8, 1.0, rEdge[i].w);
                float lineA = step01(run.x - 220.0, run.x + 160.0, a) * step01(run.y + 120.0, run.y - uEnds.w, a) * rInk[i].a * (0.2 + 0.8 * on);
                // A bell across the line, never narrower than the pixels can carry: a hard edge crawled in steps as the wave moved
                float soft = 0.8 + 0.12 * thick * thick;
                white += min(1.0, (thick + 0.9) / (2.507 * sqrt(soft))) * exp(-0.5 * d * d / soft) * lineA;
                float side = d < 0.0 ? mix(16.0, 26.0, bend) : mix(7.0, 13.0, bend);
                halo += exp((1.7 - sqrt(d * d + 2.9)) / side) * lineA * on * mix(0.12, 0.62, bend);
            }
        }
        float3 col = cBase;
        if (!light) {
            col = col * (1.0 - cov * 0.85) + rib * uPhase.w;
            col += cEdge * white * min(1.0, uEdge * 1.1) + mix(cLime, cEdge, 0.55) * halo * uEdge * 0.7;
        } else {
            float mean = dot(rib, float3(0.333));
            float amt = clamp(mean / 0.8, 0.0, 1.0);
            float3 ink = cov > 0.001 ? rib / max(mean, 0.001) * dot(mix(cMid, cLeaf, 0.5), float3(0.333)) : cBase;
            col = mix(col, clamp(ink, 0.0, 1.0), clamp(amt * 1.6, 0.0, 1.0));
            col = mix(col, cEdge, clamp(white * uEdge, 0.0, 1.0));
            col -= float3(0.16, 0.07, 0.16) * halo * 0.5 * min(uEdge, 1.0) * (1.0 - white);
        }
        float dither = fract(sin(dot(px, float2(12.9898, 78.233))) * 43758.5453) - 0.5;
        return float4(clamp(col + dither / 255.0, 0.0, 1.0), 1.0);
    }
    """
}
#endif
