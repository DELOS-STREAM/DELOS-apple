import Foundation

/// The focus border as liquid metal, "mercury" (Android `ui/Mercury.kt`): a thin film with heavy drops that run round it, stretch and
/// flow into each other. The light comes from the upper left: a drop lights up softly from within where it faces it, deepens towards the
/// element and gives off a little of its glow. No line, no edge.
///
/// Pure numbers in stage pixels, all of them here: ``MercuryMotion`` is where the drops of one border are, ``MercuryShape`` what that looks
/// like as one mesh of coloured triangles. Nothing of it allocates while a border runs.
package enum Mercury {
    /// How far a drop rises over the film at most, and how high an ordinary one is before it nears that.
    package static let drop: Float = 14.3, height: Float = 11.85, heightsApart: Float = 3.1, swelling: Float = 1.05

    /// The film's outer edge over the centre line, in band widths; its inner one is the still border's, half a band.
    package static let film: Float = 0.18

    /// The tempo of everything below, and the shine's and the glow's strength.
    package static let tempo: Float = 1.7, shine: Float = 2, glow: Float = 1.7

    /// The drops run one way only, px a second: ``speed``, each up to ``speedApart`` slower or faster in turn; they wander up to twice
    /// ``wander`` px.
    package static let speed: Float = 92, speedApart: Float = 44, wander: Float = 88

    /// A drop's length behind and ahead of its top, px, and what its speed adds.
    package static let behind: Float = 33, behindSpeed: Float = 0.4, ahead: Float = 23, aheadSpeed: Float = 0.055

    /// The rush: with every change of the focus the drops run fast for a moment and ease back to their speed, always the same way round, like
    /// a flywheel that gets a push: they gather speed softly (``rise``), are fastest about 0.15 s later, as the border lands, and coast down
    /// for long (``part``). Both are time constants in seconds of the tempo. All drops run ``rush`` rounds ahead; where a border appears,
    /// they part from the place the focus arrived at, which is ``parting`` of that way on average.
    ///
    /// A round is the outline, but never more than ``round``, the one of a Home circle, px: round a wide row or a cover the drops run as far
    /// and as fast as round the circle, not once round all of it.
    package static let rise: Float = 0.1, part: Float = 1, rush: Float = 1.15, parting: Float = 0.45, round: Float = 830

    /// Seconds (of the tempo) in which a drop comes or goes.
    package static let fade: Float = 0.5

    /// One drop for so much outline, at least ``leastDrops``.
    package static let spacing: Float = 340
    package static let leastDrops = 3, mostDrops = 32

    /// An outline shorter than this has smaller, shorter and slower drops, in proportion: a key is no cover.
    package static let whole: Float = 480

    /// What stays between a drop and whatever is next to the focused element: a neighbour, its own label, a clip (L11).
    package static let air = 12.0

    /// The share of a whole drop in the groups that stand closer than the focus air: a list's row, a context menu's row, a letter or PIN
    /// key, a keyboard's key, a chip, a row picker's option, a text field, a segmented switch.
    package static let row = 0.62, menuRow = 0.45, letter = 0.45, key = 0.41, chip = 0.36, option = 0.33, field = 0.32, segment = 0.09

    /// How far beyond the outer edge of a [band] wide border the drops reach that are [drops] of their size.
    package static func past(band: Double, drops: Double) -> Double { max(0, Double(drop) * drops - (0.5 - Double(film)) * band) }

    /// An outline's share of ``whole``.
    package static func scale(_ length: Float) -> Float { min(1, length / whole) }
}

/// Where the drops of one border are. They keep to shares of the outline, so they run on while it moves and changes its size, and nothing ever
/// takes one back: whatever changes, a drop's share only grows.
package struct MercuryMotion {
    package init() {}

    private var time = 0.0
    /// How far the drops have run, in outlines.
    private var turn = 0.0
    private var age: Float = 0
    private var count = 0
    private var apart = [Float](repeating: 0, count: Mercury.mostDrops)
    private var goal = [Float](repeating: 0, count: Mercury.mostDrops)
    private var stays = [Bool](repeating: false, count: Mercury.mostDrops)
    private var taken = [Bool](repeating: false, count: Mercury.mostDrops)
    private var weight = [Float](repeating: 0, count: Mercury.mostDrops)

    /// The last move's rush, in rounds: the push still to come, and the swing it became, whose speed goes with what is left of it.
    private var push: Float = 0
    private var swing: Float = 0

    /// The drops as ``place(_:)`` leaves them: where, how long ahead and behind, how high.
    package private(set) var at = [Float](repeating: 0, count: Mercury.mostDrops)
    package private(set) var ahead = [Float](repeating: 0, count: Mercury.mostDrops)
    package private(set) var behind = [Float](repeating: 0, count: Mercury.mostDrops)
    package private(set) var height = [Float](repeating: 0, count: Mercury.mostDrops)
    package private(set) var drops = 0

    /// The focus arrives at the share [hit] of the outline: all drops start there and part.
    package mutating func arrive(_ hit: Float) {
        turn = Double(hit)
        age = 0
        count = 0
        for i in 0..<Mercury.mostDrops { apart[i] = 0; goal[i] = 0; stays[i] = false; weight[i] = 0 }
        push = Mercury.rush - Mercury.parting
        swing = 0
    }

    /// The focus moved on: the drops rush ahead. A next move while they do keeps their speed and fills the way up again; nothing adds up.
    package mutating func rush() { push = Mercury.rush - swing }

    /// [seconds] later, on an outline [length] long now.
    package mutating func advance(_ seconds: Float, length: Float) {
        let dt = seconds * Mercury.tempo
        time += Double(dt)
        age += dt
        let pushed = push * (1 - exp(-dt / Mercury.rise))
        push -= pushed
        swing += pushed
        // The way is summed up, never set: the drops' places have no jump, and through the swing their speed has none either
        let ahead = swing * (1 - exp(-dt / Mercury.part))
        swing -= ahead
        // Parting gathers speed the same way
        let part = 1 - exp(-dt / Mercury.part * (1 - exp(-age / Mercury.rise)))
        let round = min(1, Mercury.round / length)
        turn += Double(Mercury.speed * Mercury.scale(length) * dt / length + ahead * round)
        let wanted = min(max(Int(length / Mercury.spacing + 0.5), Mercury.leastDrops), Mercury.mostDrops / 2)
        if count == 0 {
            for i in 0..<wanted {
                weight[i] = 1
                stays[i] = true
                goal[i] = Float(i) / Float(wanted)
                // None parts farther than the last one of a circle does
                apart[i] = max(0, goal[i] - (1 - 1 / Float(Mercury.leastDrops)) * round)
            }
        } else if wanted != count {
            settle(wanted)
        }
        count = wanted
        let fade = dt / Mercury.fade
        for i in 0..<Mercury.mostDrops {
            weight[i] = min(max(weight[i] + (stays[i] ? fade : -fade), 0), 1)
            apart[i] += (goal[i] - apart[i]) * part
        }
    }

    /// Another number of drops: each of the [wanted] places takes the nearest drop behind it, a free place grows a new one, the rest go.
    private mutating func settle(_ wanted: Int) {
        for i in taken.indices { taken[i] = stays[i]; stays[i] = false }
        for place in 0..<wanted {
            let to = Float(place) / Float(wanted)
            var nearest = -1
            var least = 1 / Float(wanted)
            for i in taken.indices where taken[i] && !stays[i] {
                let way = Self.mod(to - apart[i], 1)
                if way < least { least = way; nearest = i }
            }
            if nearest >= 0 {
                goal[nearest] = apart[nearest] + least
            } else {
                guard let free = weight.indices.first(where: { !taken[$0] && !stays[$0] && weight[$0] == 0 }) else { continue }
                nearest = free
                apart[nearest] = to
                goal[nearest] = to
            }
            stays[nearest] = true
        }
        for i in taken.indices where !stays[i] { goal[i] = apart[i] }
    }

    /// Puts the drops on an outline [length] long.
    package mutating func place(_ length: Float) {
        let q = Mercury.scale(length)
        let spread = 1 - exp(-age / Mercury.part)
        var n = 0
        for i in 0..<Mercury.mostDrops {
            let w = weight[i]
            if w <= 0 { continue }
            let phase = Double(i) * 2.4 + time * 0.5
            let speed = Mercury.speed + Mercury.speedApart * Float(cos(phase))
            // From 0 up, so that not even parting takes a drop back
            let way = (turn + Double(apart[i])) * Double(length) + Double(Mercury.wander * q * spread) * (1 + sin(phase))
            at[n] = Float(Self.mod(way, Double(length)))
            behind[n] = (Mercury.behind + speed * Mercury.behindSpeed) * q
            ahead[n] = (Mercury.ahead + speed * Mercury.aheadSpeed) * q
            height[n] = w * (Mercury.height + Mercury.heightsApart * sin(Float(i) * 1.7 + 1) + Mercury.swelling * Float(sin(time * 2.3 + Double(i) * 1.9)))
            n += 1
        }
        drops = n
    }

    package static func mod<F: BinaryFloatingPoint>(_ value: F, _ by: F) -> F {
        let rest = value.truncatingRemainder(dividingBy: by)
        return rest < 0 ? rest + by : rest
    }
}

/// One border as a mesh: along the outline a point every ``step``, across it ``across`` of them, from the glow inside over the metal to the
/// glow outside, each with the colour the prototype's stacked shapes add up to there. One draw, no blur, no layer, nothing painted twice.
/// The buffers are shared by every border and grow to the largest.
package struct MercuryShape {
    package init() {}

    /// A corner of the mesh as Mercury.metal reads it: pixels, and the colour with its alpha (RGBA, not premultiplied).
    package struct Vertex: Equatable {
        package var x: Float
        package var y: Float
        package var color: SIMD4<UInt8>
    }

    package static let step: Float = 5
    private static let metal = 6, outside = 4
    /// Vertices across the border: the glow's inner end and edge, the metal, the glow outside and its end.
    package static let across = 2 + metal + 1 + outside + 1
    private static let mostPoints = 2048

    private var x: [Float] = []
    private var y: [Float] = []
    private var nx: [Float] = []
    private var ny: [Float] = []
    private var s: [Float] = []
    private var swell: [Float] = []
    private var glow: [Float] = []
    private var shine: [Float] = []
    private var deep: [Float] = []
    package private(set) var points = 0
    package private(set) var length: Float = 0
    private var drawn: SIMD3<Float>?

    package private(set) var vertices: [Vertex] = []
    /// Three to a triangle; the same for every border, as many of them as it has points.
    package private(set) var indices: [UInt16] = []
    package var vertexCount: Int { (points + 1) * Self.across }
    package var indexCount: Int { points * (Self.across - 1) * 6 }

    /// The centre line of a border [width] × [height] with [corner], clockwise from the end of the corner at the top left.
    package mutating func outline(width: Float, height: Float, corner: Float) {
        let now = SIMD3(width, height, corner)
        if now == drawn { return }
        drawn = now
        let halfPi = Float.pi / 2
        let c = min(max(corner, 1), max(1, min(width, height) / 2))
        let arc = c * halfPi
        let top = max(0, width - 2 * c), side = max(0, height - 2 * c)
        length = 2 * (top + side) + 4 * arc
        // In steps, so that a border that changes its size keeps its buffers
        let n = min(max(Int((length / Self.step / 16).rounded(.up)) * 16, 48), Self.mostPoints)
        if n > x.count {
            for path in [\MercuryShape.x, \.y, \.nx, \.ny, \.s, \.swell, \.glow, \.shine, \.deep] { self[keyPath: path] = [Float](repeating: 0, count: n) }
            vertices = [Vertex](repeating: Vertex(x: 0, y: 0, color: .zero), count: (n + 1) * Self.across)
            indices = []
            indices.reserveCapacity(n * (Self.across - 1) * 6)
            for p in 0..<n {
                for a in 0..<Self.across - 1 {
                    let v = p * Self.across + a
                    for corner in [v, v + 1, v + Self.across, v + 1, v + Self.across + 1, v + Self.across] { indices.append(UInt16(corner)) }
                }
            }
        }
        points = n
        let right = width - c, bottom = height - c
        for i in 0..<n {
            var d = Float(i) * length / Float(n)
            s[i] = d
            if d < top { put(i, c + d, 0, 0, -1); continue }
            d -= top
            if d < arc { turn(i, right, c, d / c - halfPi, c); continue }
            d -= arc
            if d < side { put(i, width, c + d, 1, 0); continue }
            d -= side
            if d < arc { turn(i, right, bottom, d / c, c); continue }
            d -= arc
            if d < top { put(i, right - d, height, 0, 1); continue }
            d -= top
            if d < arc { turn(i, c, bottom, halfPi + d / c, c); continue }
            d -= arc
            if d < side { put(i, 0, bottom - d, -1, 0); continue }
            d -= side
            turn(i, c, c, 2 * halfPi + d / c, c)
        }
    }

    private mutating func put(_ i: Int, _ px: Float, _ py: Float, _ ox: Float, _ oy: Float) { x[i] = px; y[i] = py; nx[i] = ox; ny[i] = oy }

    private mutating func turn(_ i: Int, _ cx: Float, _ cy: Float, _ angle: Float, _ c: Float) {
        let ox = cos(angle), oy = sin(angle)
        put(i, cx + ox * c, cy + oy * c, ox, oy)
    }

    /// The share of the outline nearest to a point, both in the outline's own coordinates.
    package func nearest(_ px: Float, _ py: Float) -> Float {
        var best = 0
        var least = Float.greatestFiniteMagnitude
        for i in 0..<points {
            let dx = x[i] - px, dy = y[i] - py
            let d = dx * dx + dy * dy
            if d < least { least = d; best = i }
        }
        return length > 0 ? s[best] / length : 0
    }

    /// The mesh of [motion] (``MercuryMotion/place(_:)`` was called) around the outline for a border [band] wide whose drops are [drops] of
    /// their size. [unit]: pixels for one stage pixel; [origin]: the outline's corner in pixels.
    package mutating func build(_ motion: MercuryMotion, band: Float, drops: Float, unit: Float, origin: SIMD2<Float>, colors: MercuryColors) {
        let k = max(0.001, drops * Mercury.scale(length))
        let film = band * (Mercury.film + 0.5)
        let inner = -band * 0.5
        var glowTop: Float = 0, shineTop: Float = 0, deepTop: Float = 0
        let half = length / 2
        for i in 0..<points {
            var sum: Float = 0
            for d in 0..<motion.drops {
                var q = s[i] - motion.at[d]
                if q > half { q -= length }
                if q < -half { q += length }
                let w = q > 0 ? motion.ahead[d] : motion.behind[d]
                let e = q * q / (w * w)
                if e < 9 { sum += motion.height[d] * exp(-e) }
            }
            let full = tanh(sum / Mercury.drop)
            let rise = Mercury.drop * full * k
            let facing = 0.5 + 0.5 * (nx[i] * -0.5 + ny[i] * -0.866)
            swell[i] = rise
            glow[i] = 18.7 * k * Self.glowPower.of(full) * (0.42 + 0.58 * facing)
            shine[i] = (rise + film) * 1.02 * Self.shinePower.of(full) * (0.45 + 0.6 * facing)
            deep[i] = (rise + film) * 0.5 * Self.deepPower.of(full)
            glowTop = max(glowTop, glow[i])
            shineTop = max(shineTop, shine[i])
            deepTop = max(deepTop, deep[i])
        }
        // Half a pixel to each side of the metal's edge, as nothing smooths a mesh's
        let soft = 0.5 / unit
        for p in 0...points {
            let i = p == points ? 0 : p
            let outer = band * Mercury.film + swell[i]
            let mid = band * 0.2 + swell[i] * 0.7
            let from = min(inner - 2 * soft, mid - glow[i])
            let to = max(outer + 2 * soft, mid + glow[i])
            let v = p * Self.across
            let shines = glow[i]
            func glowing(_ at: Float) -> SIMD4<UInt8> { colors.accent(Self.glowSpot.at(shines - abs(at - mid), top: glowTop)) }
            vertex(v, i, from, unit, origin, colors.accent(0))
            vertex(v + 1, i, inner - soft, unit, origin, glowing(inner - soft))
            let body = inner + (swell[i] + film) * 0.58
            for m in 0...Self.metal {
                let o = m == 0 ? inner + soft : m == Self.metal ? outer - soft : inner + (outer - inner) * Float(m) / Float(Self.metal)
                let low = Self.deepSpot.at(deep[i] - abs(o - inner), top: deepTop)
                let high = Self.lightSpot.at(shine[i] - abs(o - body), top: shineTop)
                vertex(v + 2 + m, i, o, unit, origin, colors.metal(low: low, high: high))
            }
            let edge = outer + soft
            for g in 0..<Self.outside {
                let o = edge + (to - edge) * Float(g) / Float(Self.outside)
                vertex(v + 3 + Self.metal + g, i, o, unit, origin, glowing(o))
            }
            vertex(v + Self.across - 1, i, to, unit, origin, colors.accent(0))
        }
    }

    private mutating func vertex(_ v: Int, _ i: Int, _ off: Float, _ unit: Float, _ origin: SIMD2<Float>, _ color: SIMD4<UInt8>) {
        vertices[v] = Vertex(x: origin.x + (x[i] + nx[i] * off) * unit, y: origin.y + (y[i] + ny[i] * off) * unit, color: color)
    }

    /// For tests: how far the metal stands over the film at the point [along], and where that point and its normal are.
    package func rise(_ along: Int) -> Float { swell[along] }
    package func normal(_ along: Int) -> SIMD2<Float> { SIMD2(nx[along], ny[along]) }
    package func point(_ along: Int) -> SIMD2<Float> { SIMD2(x[along], y[along]) }

    /// The prototype's soft spot without a blur: [layers] shapes in each other, each narrower, each [alpha] strong, that add up towards the
    /// middle; the innermost keeps a third of the width, as a peak would read as a line. Here the sum of them, by how deep a point lies.
    private struct Spot {
        private let sums: [Float]

        init(layers: Int, alpha: Float) {
            sums = (0...MercuryShape.table).map { i in
                let inside = acos(1 - 2 * min(1, Float(i) / Float(MercuryShape.table) / 0.68)) / Float.pi
                return 1 - pow(1 - alpha, min(Float(layers), Float(layers) * inside + 0.5))
            }
        }

        /// [depth] below 0: outside it.
        func at(_ depth: Float, top: Float) -> Float {
            if depth <= 0 || top <= 0 { return 0 }
            return MercuryShape.read(sums, min(1, depth / top))
        }
    }

    /// x to a power, from a table: a border asks for thousands of them in a frame.
    private struct Power {
        private let values: [Float]
        init(_ exponent: Float) { values = (0...MercuryShape.table).map { pow(Float($0) / Float(MercuryShape.table), exponent) } }
        func of(_ v: Float) -> Float { MercuryShape.read(values, min(max(v, 0), 1)) }
    }

    private static let table = 64
    private static func read(_ values: [Float], _ share: Float) -> Float {
        let p = share * Float(table)
        let i = min(Int(p), table - 1)
        return values[i] + (values[i + 1] - values[i]) * (p - Float(i))
    }

    private static let glowSpot = Spot(layers: 12, alpha: 0.042 * Mercury.glow)
    private static let deepSpot = Spot(layers: 7, alpha: 0.032)
    private static let lightSpot = Spot(layers: 18, alpha: 0.062 * Mercury.shine)
    private static let glowPower = Power(1.7), shinePower = Power(2.1), deepPower = Power(1.3)
}

/// A border's colours: its accent, the light on it (82 % to white) and its depth (45 % to black), both mixed in Oklab as Compose's `lerp`
/// does, so a red row's border stays red.
package struct MercuryColors: Equatable {
    package let accent: SIMD4<UInt8>
    package let light: SIMD4<UInt8>
    package let dark: SIMD4<UInt8>

    /// [accent]: red, green and blue, 0 to 1.
    package init(_ accent: SIMD3<Double>) {
        self.accent = Self.bytes(accent)
        light = Self.bytes(Self.mixed(accent, white: true, 0.82))
        dark = Self.bytes(Self.mixed(accent, white: false, 0.45))
    }

    package init(accent: SIMD4<UInt8>, light: SIMD4<UInt8>, dark: SIMD4<UInt8>) {
        self.accent = accent
        self.light = light
        self.dark = dark
    }

    /// The accent [alpha] strong.
    package func accent(_ alpha: Float) -> SIMD4<UInt8> {
        var color = accent
        color.w = UInt8(min(max(alpha, 0), 1) * 255 + 0.5)
        return color
    }

    /// The solid metal, [low] of the way to the depth and then [high] of the way to the light.
    package func metal(low: Float, high: Float) -> SIMD4<UInt8> { Self.mix(Self.mix(accent, dark, low), light, high) }

    package static func mix(_ a: SIMD4<UInt8>, _ b: SIMD4<UInt8>, _ share: Float) -> SIMD4<UInt8> {
        if share <= 0 { return a }
        let t = Int32(min(share, 1) * 256)
        let from = SIMD4<Int32>(truncatingIfNeeded: a), to = SIMD4<Int32>(truncatingIfNeeded: b)
        var mixed = SIMD4<Int32>.zero
        for i in 0..<3 { mixed[i] = from[i] + (to[i] - from[i]) * t / 256 }
        mixed.w = 255
        return SIMD4<UInt8>(truncatingIfNeeded: mixed)
    }

    private static func bytes(_ c: SIMD3<Double>) -> SIMD4<UInt8> {
        func byte(_ v: Double) -> UInt8 { UInt8(min(max(v, 0), 1) * 255 + 0.5) }
        return SIMD4(byte(c.x), byte(c.y), byte(c.z), 255)
    }

    private static func mixed(_ c: SIMD3<Double>, white: Bool, _ share: Double) -> SIMD3<Double> {
        func linear(_ v: Double) -> Double { v <= 0.04045 ? v / 12.92 : pow((v + 0.055) / 1.055, 2.4) }
        func coded(_ v: Double) -> Double { v <= 0.0031308 ? v * 12.92 : 1.055 * pow(v, 1 / 2.4) - 0.055 }
        let r = linear(c.x), g = linear(c.y), b = linear(c.z)
        let l = cbrt(0.4122214708 * r + 0.5363325363 * g + 0.0514459929 * b)
        let m = cbrt(0.2119034982 * r + 0.6806995451 * g + 0.1073969566 * b)
        let s = cbrt(0.0883024619 * r + 0.2817188376 * g + 0.6299787005 * b)
        // White and black have no hue: the lightness goes to theirs, the colour towards none
        let rest = 1 - share
        let L = (0.2104542553 * l + 0.7936177850 * m - 0.0040720468 * s) * rest + (white ? share : 0)
        let A = (1.9779984951 * l - 2.4285922050 * m + 0.4505937099 * s) * rest
        let B = (0.0259040371 * l + 0.7827717662 * m - 0.8086757660 * s) * rest
        let l3 = pow(L + 0.3963377774 * A + 0.2158037573 * B, 3), m3 = pow(L - 0.1055613458 * A - 0.0638541728 * B, 3), s3 = pow(L - 0.0894841775 * A - 1.2914855480 * B, 3)
        return SIMD3(coded(max(4.0767416621 * l3 - 3.3077115913 * m3 + 0.2309699292 * s3, 0)), coded(max(-1.2684380046 * l3 + 2.6097574011 * m3 - 0.3413193965 * s3, 0)),
                     coded(max(-0.0041960863 * l3 - 0.7034186147 * m3 + 1.7076147010 * s3, 0)))
    }
}
