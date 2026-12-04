import Foundation

/// Ambient mode's Glow (DELOS-android #174, `renderGlow` of the approved prototype `build/ambient-proto/ambient.html`): light
/// comes only from where bright, colourful content touches the picture's edges. Each of the two edges that face bars is cut
/// into slices (64 along a long edge, 36 along a short one); every slice glows in place with its own smoothed colour and
/// strength, so bright neighbours merge into one larger light, a dimming slice fades where it is, and dark stretches leave
/// the bars black. Every smoothing step is an exponential moving average over time, independent of the frame rate.
///
/// This is steps 1–5 of the prototype's notes on the CPU (a few hundred numbers per frame); the GPU averages the edge bands
/// (`ambientBandFragment`) and draws the light field from these values (`ambientGlowFragment`, step 6).
public struct AmbientGlow: Sendable {
    /// The band read along an edge: this part of the picture's height (top and bottom) or width (left and right).
    public static let band: Float = 0.025
    /// Slices along a top or bottom edge, and along a left or right one.
    public static let slicesAlongWidth = 64
    public static let slicesAlongHeight = 36
    /// The time constants, seconds: the edge colour samples, the strength's soft attack and slow decay, the flare's rise and
    /// fade, and the boosted colour.
    public static let sampleTau: Float = 0.30
    public static let attackTau: Float = 0.15
    public static let decayTau: Float = 0.70
    public static let flareRiseTau: Float = 0.12
    public static let flareFadeTau: Float = 0.60
    public static let colourTau: Float = 0.25
    /// The largest time step: a longer gap (a stalled stream) moves the values as far as one 50 ms step.
    public static let maximumStep: Float = 0.05
    /// A slice below this strength draws nothing.
    public static let visible: Float = 0.01
    /// Glow's beams are softened by this share of the blur value.
    public static let softness: Float = 0.35
    /// Step 2: a slice glows above `thresholdBase + thresholdMean × the edge's mean luminance`; its contrast above that goes
    /// through `min(1, contrastGain × contrast^contrastExponent)` and is weighed `greyWeight + (1 − greyWeight) × saturation`.
    public static let thresholdBase: Float = 0.10
    public static let thresholdMean: Float = 0.35
    public static let contrastExponent: Float = 1.2
    public static let contrastGain: Float = 1.3
    public static let greyWeight: Float = 0.7
    /// Step 4: the light's saturation, `min(1, saturationGain × S + saturationLift)`; greys (S ≤ 0.04) get no lift.
    public static let saturationGain: Float = 2.4
    public static let saturationLift: Float = 0.2
    /// The lobe's falloff from its anchor (0) to its ellipse's rim (1), linear between the stops; `ambientFalloff` in
    /// AmbientShaders.metal has the same stops.
    public static let falloffStops: [(r: Float, light: Float)] = [(0, 1), (0.25, 0.75), (0.6, 0.35), (1, 0)]
    /// The noise seeds of the first and second edge: the edges are never mirrored.
    public static let seeds: (Float, Float) = (1.3, 4.7)

    /// One edge's smoothed state, slice by slice.
    public struct Edge: Sendable, Equatable {
        /// The edge band's colour per slice (step 1); nil before the first sample.
        public var samples: [SIMD3<Float>]?
        /// The strength (step 3), 0–1.
        public var envelope: [Float]
        /// The flare of a sudden rise, 0–1.
        public var flare: [Float]
        /// The light's colour (step 4): the sample's hue, boosted saturation, full value.
        public var colour: [SIMD3<Float>]

        init(slices: Int) {
            envelope = Array(repeating: 0, count: slices)
            flare = Array(repeating: 0, count: slices)
            colour = Array(repeating: SIMD3(1, 1, 1), count: slices)
        }
    }

    public let slices: Int
    public private(set) var edges: [Edge]

    public init(slices: Int) {
        self.slices = slices
        edges = [Edge(slices: slices), Edge(slices: slices)]
    }

    /// The slices along an edge of `length` when the bars are `topAndBottom` (the edge runs along the picture's width).
    public static func slices(topAndBottom: Bool) -> Int { topAndBottom ? slicesAlongWidth : slicesAlongHeight }

    /// The share of a step of `dt` seconds an average with time constant `tau` moves towards its target.
    public static func ease(_ dt: Float, _ tau: Float) -> Float { 1 - exp(-dt / tau) }

    /// One step of `dt` seconds with the edge bands' new colours (`profiles[edge][slice]`, 0–1).
    public mutating func step(profiles: [[SIMD3<Float>]], dt: Float) {
        let dt = max(0, min(Self.maximumStep, dt))
        let sample = Self.ease(dt, Self.sampleTau), attack = Self.ease(dt, Self.attackTau), decay = Self.ease(dt, Self.decayTau)
        let rise = Self.ease(dt, Self.flareRiseTau), fade = Self.ease(dt, Self.flareFadeTau), colour = Self.ease(dt, Self.colourTau)
        for e in edges.indices where e < profiles.count && profiles[e].count == slices {
            var edge = edges[e]
            // 1 The band's colour, smoothed per slice
            var samples = edge.samples ?? profiles[e]
            if edge.samples != nil {
                for i in 0..<slices { samples[i] += (profiles[e][i] - samples[i]) * sample }
            }
            edge.samples = samples
            // 2 Strength through a contrast curve against the edge's mean, then [0.25, 0.5, 0.25] along the edge
            let weights = Self.weights(samples)
            for i in 0..<slices {
                // 3 Envelope (soft attack, slow decay) and the flare of a sudden rise
                let change = weights[i] - edge.envelope[i]
                let flareTarget: Float = change > 0.03 ? min(1, change * 4) : 0
                edge.flare[i] += (flareTarget - edge.flare[i]) * (flareTarget > edge.flare[i] ? rise : fade)
                edge.envelope[i] += change * (change > 0 ? attack : decay)
                // 4 Colour: the hue kept, the saturation pushed, full value
                let hsv = Self.hsv(samples[i])
                let boosted = Self.rgb(
                    hue: hsv.x, saturation: min(1, hsv.y * Self.saturationGain + (hsv.y > 0.04 ? Self.saturationLift : 0)), value: 1)
                edge.colour[i] += (boosted - edge.colour[i]) * colour
            }
            edges[e] = edge
        }
    }

    /// Step 2: each slice's light from its colour. The threshold follows the edge's mean luminance, so only what stands out
    /// glows and dark slices give exactly 0; saturated colour counts more than grey. Smoothed with its neighbours.
    static func weights(_ samples: [SIMD3<Float>]) -> [Float] {
        guard !samples.isEmpty else { return [] }
        let luma = samples.map { 0.2126 * $0.x + 0.7152 * $0.y + 0.0722 * $0.z }
        let mean = luma.reduce(0, +) / Float(luma.count)
        let threshold = thresholdBase + thresholdMean * mean
        let raw = samples.indices.map { i -> Float in
            let contrast = max(0, min(1, (luma[i] - threshold) / (1 - threshold)))
            return min(1, contrastGain * pow(contrast, contrastExponent)) * (greyWeight + (1 - greyWeight) * hsv(samples[i]).y)
        }
        let last = raw.count - 1
        return raw.indices.map { 0.25 * raw[max(0, $0 - 1)] + 0.5 * raw[$0] + 0.25 * raw[min(last, $0 + 1)] }
    }

    /// Hue (0–1), saturation and value of an RGB colour.
    static func hsv(_ c: SIMD3<Float>) -> SIMD3<Float> {
        let high = max(c.x, c.y, c.z), low = min(c.x, c.y, c.z), d = high - low
        var hue: Float = 0
        if d > 0 {
            if high == c.x { hue = ((c.y - c.z) / d).truncatingRemainder(dividingBy: 6) }
            else if high == c.y { hue = (c.z - c.x) / d + 2 }
            else { hue = (c.x - c.y) / d + 4 }
            hue /= 6
            if hue < 0 { hue += 1 }
        }
        return SIMD3(hue, high > 0 ? d / high : 0, high)
    }

    static func rgb(hue: Float, saturation s: Float, value v: Float) -> SIMD3<Float> {
        let sector = Int((hue * 6).rounded(.down)), f = hue * 6 - Float(sector)
        let p = v * (1 - s), q = v * (1 - f * s), u = v * (1 - (1 - f) * s)
        switch ((sector % 6) + 6) % 6 {
        case 0: return SIMD3(v, u, p)
        case 1: return SIMD3(q, v, p)
        case 2: return SIMD3(p, v, u)
        case 3: return SIMD3(p, q, v)
        case 4: return SIMD3(u, p, v)
        default: return SIMD3(v, p, q)
        }
    }

    /// Smooth, low-frequency noise in -1…1 (the slow per-slice variation of reach, width and tilt).
    public static func noise(_ x: Float, _ t: Float, _ seed: Float) -> Float {
        0.5 * sin(x * 0.9 + t * 0.23 + seed) + 0.3 * sin(x * 2.3 - t * 0.41 + seed * 1.7) + 0.2 * sin(x * 4.1 + t * 0.67 + seed * 2.9)
    }

    /// One slice's lobe at time `t` (step 6; `ambientGlowFragment` computes the same): `reach` outward and `halfWidth` along
    /// the edge in pixels, its peak `intensity` and its `tilt` in radians. `slice` is a slice's length along the edge, `bar`
    /// the bar's thickness plus the light's margin (``margin(blur:scale:)``).
    public struct Lobe: Equatable, Sendable {
        public var reach: Float
        public var halfWidth: Float
        public var intensity: Float
        public var tilt: Float
    }

    public static func lobe(index i: Int, strength p: Float, flare: Float, t: Float, seed: Float, slice: Float, bar: Float) -> Lobe {
        let x = Float(i)
        let pulse = 1 + 0.05 * sin(t * 2.1 + x * 0.7)
        let reach = bar * (0.5 + 1.35 * pow(p, 0.6)) * (1 + 0.25 * noise(x * 0.21, t, seed) + 0.35 * flare) * pulse
        let halfWidth = slice * (1.8 + 1.4 * p) * (1 + 0.25 * noise(x * 0.3, t * 0.8, seed + 5))
        let intensity = min(1, 2.8 * (slice / halfWidth) * pow(p, 0.6) * (1 + 0.3 * flare))
        return Lobe(reach: reach, halfWidth: halfWidth, intensity: intensity, tilt: 0.25 * noise(x * 0.25, t * 0.6, seed + 3))
    }

    /// The lobe's light at `r` (0 at its anchor, 1 at its ellipse's rim), through ``falloffStops``.
    public static func falloff(_ r: Float) -> Float {
        var previous = falloffStops[0]
        for stop in falloffStops.dropFirst() {
            if r <= stop.r { return previous.light + (stop.light - previous.light) * (max(0, r) - previous.r) / (stop.r - previous.r) }
            previous = stop
        }
        return 0
    }

    /// The margin the lights reach beyond the bar, pixels: the prototype's layer margin (twice the blur plus 40 px of its
    /// 1920-pixel stage) at `scale` screen pixels per stage pixel.
    public static func margin(blur: Int, scale: Float) -> Float { Float(blur * 2 + 40) * scale }
}
