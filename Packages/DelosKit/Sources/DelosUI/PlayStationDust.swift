import CoreGraphics
import DelosCore
import Foundation
import Metal

/// The nine depth layers of the approved Drift background, in 1920 × 1080 picture pixels.
/// Made off the main thread; ``PlayStationDust`` keeps it for the GPU.
struct PlayStationDustPopulation: Sendable {
    struct Layer: Sendable {
        let z: Double, index: Double, cell: Double, periodX: Double, periodY: Double, width: Double, sway: Double
        let cloudX: Int, cloudY: Int, clumpX: Int, clumpY: Int
        let range: Range<Int>
    }
    struct Mote: Sendable {
        let x: Double, y: Double, threshold: Double, swayA: Double, swayB: Double, twinkleSpeed: Double, twinklePhase: Double
        let brightness: Double, coreAmp: Double, sigma: Double, haloAmp: Double, haloSigma: Double, glint: Double
        let kind: Int, color: Int, coreSize: Int, haloInner: Int, haloOuter: Int
    }
    let width: Double, height: Double
    let layers: [Layer]
    let motes: [Mote]
    static let sizes = (0..<13).map { 1.4 * pow(1.25, Double($0)) }

    init(width: Double, height: Double) {
        self.width = width; self.height = height
        let spanX = ceil((width + 160) * 0.0012) / 0.0012
        let spanY = ceil((height + 640) * 0.0025) / 0.0025
        var layers: [Layer] = [], motes: [Mote] = []
        layers.reserveCapacity(9); motes.reserveCapacity(60000)
        for l in 0..<9 {
            let fine = l >= 6
            let z = fine ? Self.mix(0.8, 2.2, Double(l - 6) / 2) : Self.mix(0.45, 3.6, pow(Double(l) / 5, 1.3))
            let cell = (fine ? 15.0 : 46.0) / z
            let px = (spanX / cell).rounded() * cell, py = (spanY / cell).rounded() * cell
            let start = motes.count
            let weight = fine ? 0.75 : Self.mix(1, 0.6, Double(l) / 5)
            let blur = min(1, max(0.05, abs(1 / z - 1) * 0.8))
            for cy in 0..<Int((py / cell).rounded()) {
                for cx in 0..<Int((px / cell).rounded()) {
                    let rx = Self.hash(cx, cy, l * 8), hk = Self.hash(cx, cy, l * 8 + 1)
                    let k = fine ? hk * 0.3 : hk
                    let small = 1 - Self.smooth(0.15, 0.55, k)
                    let kind = fine ? 0 : small > 0.5 ? 1 : k > 0.55 ? 3 : 2
                    let most = kind == 0 ? 0.139 : kind == 1 ? 0.5956 : kind == 3 ? 0.364 : 0.05356
                    guard rx <= most else { continue }
                    let x = (Double(cx) + 0.2 + 0.6 * Self.hash(cx, cy, l * 8 + 2)) * cell
                    let y = (Double(cy) + 0.2 + 0.6 * Self.hash(cx, cy, l * 8 + 3)) * cell
                    let ry = Self.hash(cx, cy, l * 8 + 4), sparkle = Self.hash(cx, cy, l * 8 + 5)
                    let spark = pow(sparkle, 8) * 5
                    let size = Self.mix(0.3, 6, pow(k, 4)) / z
                    let sigma = min(max(size * (1 + blur * 1.6 * (1 - small)), 0.5), cell * 0.12)
                    let dim = Self.mix(0.65, 1, small) * weight
                    let amp = Self.mix(1 / (1 + blur * blur * 3), 1.6, small) * dim
                    let core = sigma <= 1.2 ? Self.sizeClass(sigma * 2.83) : -1
                    let coreAmp = core >= 0 ? amp * pow(sigma * 2.83 / Self.sizes[core], 2) : amp
                    let halo = min(size * 4 + 3, cell * 0.13)
                    motes.append(Mote(x: x, y: y, threshold: rx, swayA: ry * 30, swayB: x * 0.004 + rx * 50,
                        twinkleSpeed: 1 + 3 * ry, twinklePhase: rx * 60, brightness: 0.25 + 0.5 * k + 0.25 * ry + spark,
                        coreAmp: coreAmp, sigma: sigma, haloAmp: 0.14 * (1 - 0.7 * blur) * dim, haloSigma: halo,
                        glint: small * spark * 0.5 * dim, kind: kind,
                        color: Self.gilded(small >= 0.5 ? 0 : 1 + Self.tint(ry * 0.9 + 0.05), Self.hash(cx, cy, l * 8 + 6)),
                        coreSize: core, haloInner: Self.sizeClass(halo * 2.2), haloOuter: Self.sizeClass(halo * 4.4)))
                }
            }
            layers.append(Layer(z: z, index: fine ? Double(l - 6 + 10) : Double(l), cell: cell, periodX: px, periodY: py,
                width: 210 / sqrt(z), sway: min(40 / z, cell * 0.3), cloudX: max(1, Int((px * 0.0012).rounded())),
                cloudY: max(1, Int((py * 0.0025).rounded())), clumpX: max(1, Int((px * 0.0042).rounded())),
                clumpY: max(1, Int((py * 0.0062).rounded())), range: start..<motes.count))
        }
        self.layers = layers; self.motes = motes
    }
    static func mix(_ a: Double, _ b: Double, _ t: Double) -> Double { a + (b - a) * t }
    static func smooth(_ a: Double, _ b: Double, _ x: Double) -> Double {
        let t = min(1, max(0, (x - a) / (b - a))); return t * t * (3 - 2 * t)
    }
    static func tone(_ light: Double) -> Double { 1 - exp(-1.35 * light) }
    static func sizeClass(_ diameter: Double) -> Int { min(12, max(0, Int((log(diameter / 1.4) / log(1.25)).rounded()))) }
    static func tint(_ value: Double) -> Int { value < 0.45 ? 0 : value < 0.8 ? 1 : 2 }
    /// Colour class [c] with its share of gold ([gild] 0…1; `PsDust.kt · gilded`): of the near-white motes 62 % (half pale, half deep), of the violet 60 %.
    static func gilded(_ c: Int, _ gild: Double) -> Int { c == 0 && gild < 0.31 ? 4 : c == 0 && gild < 0.62 || c == 3 && gild < 0.6 ? 5 : c }
    static func hash(_ x: Int, _ y: Int, _ seed: Int) -> Double {
        var h = UInt32(truncatingIfNeeded: x) &* 374761393 &+ UInt32(truncatingIfNeeded: y) &* 668265263 &+ UInt32(truncatingIfNeeded: seed) &* 1274126177
        h = (h ^ (h >> 13)) &* 1274126177; h ^= h >> 16
        return Double(h & 0xFFFFFF) / 16777216
    }
    static func noise(_ x: Double, _ y: Double, _ nx: Int, _ ny: Int) -> Double {
        let fx = floor(x), fy = floor(y)
        let ix = (Int(fx) % nx + nx) % nx, iy = (Int(fy) % ny + ny) % ny
        let jx = (ix + 1) % nx, jy = (iy + 1) % ny
        let u = smooth(0, 1, x - fx), v = smooth(0, 1, y - fy)
        return mix(mix(hash(ix, iy, 977), hash(jx, iy, 977), u), mix(hash(ix, jy, 977), hash(jx, jy, 977), u), v)
    }
}

/// The dust of one picture size as the GPU takes it (PlayStationDust.metal): every mote of the ``PlayStationDustPopulation``, the parts drawn of each
/// and where they are in the picture under way. In the light theme the same motes and lights stand in the same places, laid over the pale veil
/// instead of added to the navy: white for the sharp and the violet ones, blue, cyan and gold as deep inks, each as opaque as it is bright
/// (`PsDust.kt`, "Light theme").
final class PlayStationDust: Sendable {
    private typealias Population = PlayStationDustPopulation
    /// The quads' shapes (PlayStationDust.metal): a sharp circle, a soft spot, a cross, and the discs of the large and the giant lights.
    enum Shape: UInt32 { case point, soft, glint, disc, giant }
    /// `DustMote` of the shader.
    private struct Mote {
        let x, y, threshold, swayA, swayB, twinkle, brightness: Float
        let pace, layer, kind: UInt32
    }
    /// `DustPart` of the shader: it shows while its light is over [least] and not over [most].
    private struct Part {
        let mote, shape, tint: UInt32
        let amp, radius, least, most: Float
    }
    /// The colour classes: the sharp motes' near-white, then the three tints (PlayStation blue, cyan, white-violet), a pale and a deep gold.
    static let tints = [RGBA(red: 0.92, green: 0.96, blue: 1), RGBA(red: 0.24, green: 0.569, blue: 1), RGBA(red: 0.259, green: 0.909, blue: 0.981),
                        RGBA(red: 0.582, green: 0.608, blue: 0.978), RGBA(red: 1, green: 0.80, blue: 0.40), RGBA(red: 1, green: 0.62, blue: 0.16)]
    /// The light theme's inks of the same classes, and how opaque a mote of full brightness is.
    static let inks = [RGBA.white, hsl(212, 100, 52), hsl(198, 100, 46), .white, RGBA(red: 0.80, green: 0.60, blue: 0.18), RGBA(red: 0.66, green: 0.46, blue: 0.08)]
    static let inkMotes = 0.9
    /// The points' colors, premultiplied, class by class in ``steps`` steps of 0.7, on the navy (without alpha they add up) and on the veil.
    private static let points = tints.flatMap { tint in
        (0..<steps).map { step in
            let light = pow(0.7, Double(step)), shown = generic(RGBA(red: tint.red * light, green: tint.green * light, blue: tint.blue * light))
            return SIMD4(shown.x, shown.y, shown.z, 0)
        }
    }
    private static let inkPoints = inks.flatMap { ink in (0..<steps).map { generic(ink) * Float(pow(0.7, Double($0)) * inkMotes) } }
    private static let steps = 14
    /// A halo over this light is one soft spot, under it two points.
    private static let softHalo = 0.12

    let width: Double, height: Double
    let moteCount: Int, partCount: Int
    /// Written once, before anything reads them.
    nonisolated(unsafe) let motes: any MTLBuffer, parts: any MTLBuffer
    /// Where the motes of the picture under way are; only the GPU reads and writes it, one picture after the other.
    nonisolated(unsafe) let places: any MTLBuffer
    private let layers: [PlayStationDustPopulation.Layer]

    init?(_ population: PlayStationDustPopulation, device: any MTLDevice) {
        var motes: [Mote] = [], soft: [Part] = [], points: [Part] = []
        motes.reserveCapacity(population.motes.count)
        for (number, layer) in population.layers.enumerated() {
            for i in layer.range {
                let mote = population.motes[i]
                motes.append(Mote(x: Float(mote.x), y: Float(mote.y), threshold: Float(mote.threshold), swayA: Self.phase(mote.swayA), swayB: Self.phase(mote.swayB),
                                  twinkle: Float(mote.twinklePhase / (2 * .pi)), brightness: Float(mote.brightness),
                                  pace: UInt32(((mote.twinkleSpeed - 1) / 3 * 16777216).rounded()), layer: UInt32(number), kind: UInt32(mote.kind)))
                // A part that is never bright enough to show is left out
                func part(_ shape: Shape, _ amp: Double, _ radius: Double, over least: Double = 0, upTo most: Double = .infinity) {
                    let brightest = min(amp * (shape == .glint ? 1 : mote.brightness), most)
                    guard brightest > least, Population.tone(brightest) >= 0.008 else { return }
                    let part = Part(mote: UInt32(i), shape: shape.rawValue, tint: UInt32(mote.color), amp: Float(amp), radius: Float(radius), least: Float(least), most: Float(most))
                    if shape == .point { points.append(part) } else { soft.append(part) }
                }
                if mote.coreSize >= 0 { part(.point, mote.coreAmp, Population.sizes[mote.coreSize] / 2) } else { part(.soft, mote.coreAmp, mote.sigma * 3.3) }
                part(.soft, mote.haloAmp, mote.haloSigma * 3.3, over: Self.softHalo)
                part(.point, mote.haloAmp * 0.6, Population.sizes[mote.haloInner] / 2, upTo: Self.softHalo * 0.6)
                part(.point, mote.haloAmp * 0.3, Population.sizes[mote.haloOuter] / 2, upTo: Self.softHalo * 0.3)
                part(.glint, mote.glint, min(2.5, 14 / layer.z), over: 0.06)
            }
        }
        // Over the veil the order shows: the points lie over the soft spots, color by color and the larger over the smaller
        points.sort { ($0.tint, $0.radius, $0.mote) < ($1.tint, $1.radius, $1.mote) }
        let parts = soft + points
        guard !motes.isEmpty, !parts.isEmpty,
              let moteBuffer = device.makeBuffer(bytes: motes, length: MemoryLayout<Mote>.stride * motes.count),
              let partBuffer = device.makeBuffer(bytes: parts, length: MemoryLayout<Part>.stride * parts.count),
              let places = device.makeBuffer(length: MemoryLayout<SIMD4<Float>>.stride * motes.count, options: .storageModePrivate) else { return nil }
        width = population.width; height = population.height
        layers = population.layers
        moteCount = motes.count; partCount = parts.count
        self.motes = moteBuffer; self.parts = partBuffer; self.places = places
    }

    /// An angle within one turn, taken in double precision: a float loses its steps after some hours.
    static func phase(_ angle: Double) -> Float { Float(angle.remainder(dividingBy: 2 * .pi)) }

    /// The sRGB values of [color] in Core Graphics' generic RGB, in which the points' and the large lights' colors are given: there they are a little lighter.
    static func generic(_ color: RGBA) -> SIMD4<Float> {
        let given = CGColor(red: color.red, green: color.green, blue: color.blue, alpha: 1)
        guard let space = CGColorSpace(name: CGColorSpace.sRGB), let c = given.converted(to: space, intent: .defaultIntent, options: nil)?.components, c.count == 4 else {
            return color.vector()
        }
        return SIMD4(Float(c[0]), Float(c[1]), Float(c[2]), 1)
    }

    /// `steps` of the shader: the colors of the points.
    static func points(dark: Bool) -> [SIMD4<Float>] { dark ? points : inkPoints }

    /// `DustFrame` of the shader: the picture, the clock, the colour classes and the layers at [time]; [scale]: pixels per picture pixel.
    func uniforms(time: Double, scale: Double, dark: Bool) -> [SIMD4<Float>] {
        let turns = time / (2 * .pi), whole = turns.rounded(.down)
        var values = [SIMD4(Float(width), Float(height), Float(scale), Float(bitPattern: UInt32(moteCount))),
                      SIMD4(Self.phase(time * 0.35), Self.phase(time * 0.5), Float(turns - whole), Float(bitPattern: UInt32(truncatingIfNeeded: Int(whole))))]
        values.reserveCapacity(8 + 4 * layers.count)
        for tint in dark ? Self.tints : Self.inks {
            values.append(dark ? SIMD4(Float(tint.red), Float(tint.green), Float(tint.blue), 0)
                          : SIMD4(Float(tint.red), Float(tint.green), Float(tint.blue), 1) * Float(Self.inkMotes))
        }
        for l in layers {
            values.append(SIMD4(Float(l.z), Float(l.index), Float(l.periodX), Float(l.periodY)))
            values.append(SIMD4(Float((34 * time / l.z).truncatingRemainder(dividingBy: l.periodX)), Float((6 * time / l.z).truncatingRemainder(dividingBy: l.periodY)),
                                Float(l.width), Float(l.sway)))
            values.append(SIMD4(Float(l.cloudX), Float(l.cloudY), Float(l.clumpX), Float(l.clumpY)))
            values.append(SIMD4(Self.phase(time * 0.09 + l.index * 0.4), Self.phase(l.index - time * 0.06),
                                Float((time * 0.015).truncatingRemainder(dividingBy: Double(l.cloudX))), Float((time * 0.03).truncatingRemainder(dividingBy: Double(l.clumpY)))))
        }
        return values
    }
}

extension PlayStationDust {
    /// The dust of the last picture size, made once for every background that shows it: the background leaves the
    /// view tree under a stream's picture and comes back as a new view, which takes the made dust at once instead of
    /// making it again. The making task is not tied to a view, so a view leaving early does not throw its result away.
    @MainActor static func shared(width: Double, height: Double, device: any MTLDevice) async -> PlayStationDust? {
        if let made = cached(width: width, height: height) { return made }
        if let making, making.width == width, making.height == height { return await making.task.value }
        let task = Task.detached(priority: .userInitiated) { PlayStationDust(PlayStationDustPopulation(width: width, height: height), device: device) }
        making = (width, height, task)
        let made = await task.value
        if making?.width == width, making?.height == height {
            last = made
            making = nil
            if let made { DiagLog.i("Background", "PlayStation dust: \(made.moteCount) motes, \(made.partCount) parts for \(Int(width))x\(Int(height))") }
        }
        return made
    }

    /// The made dust of this size, if there is one.
    @MainActor static func cached(width: Double, height: Double) -> PlayStationDust? {
        guard let last, last.width == width, last.height == height else { return nil }
        return last
    }

    @MainActor private static var last: PlayStationDust?
    @MainActor private static var making: (width: Double, height: Double, task: Task<PlayStationDust?, Never>)?
}

/// The large lights that drift among the dust: twelve discs, each in its glow, and five giant ones (`PsDust.kt`).
enum PlayStationLights {
    private typealias Population = PlayStationDustPopulation
    private struct Light {
        let z: Double, speed: Double, lane: Double, offset: Double, extent: Double, glow: Double
        /// Where the disc's edge begins and ends and its rim rises, in parts of its radius.
        let rim: SIMD4<Float>
        /// The disc's and the glow's premultiplied colors on the navy (without alpha they add up) and on the veil.
        let color: SIMD4<Float>, glowColor: SIMD4<Float>, ink: SIMD4<Float>, glowInk: SIMD4<Float>
    }
    private static let giants = 12
    /// How opaque a large light and a giant one of full brightness are on the veil.
    private static let inkLights = 0.34, inkGiants = inkLights * 1.6

    private static let all = (0..<17).map { index in
        let rand: (Int) -> Double = { Population.hash(index, $0, 20261123) }
        if index >= giants {
            let tint = 1 + Population.tint(rand(5)), peak = 0.115 * (0.6 + 0.4 * rand(6))
            return Light(z: 1, speed: 6 + 6 * rand(2), lane: rand(3), offset: rand(4), extent: 121 + 99 * rand(1), glow: 0,
                         rim: SIMD4(0.78, 1, 0.72, 0.94), color: lit(tint, peak), glowColor: .zero,
                         ink: ink(tint, Population.tone(peak) * inkGiants), glowInk: .zero)
        }
        let z = Population.mix(0.35, 3.2, rand(0)), r = (16 + 18 * rand(1)) / z
        let blur = min(1, max(0.04, abs(1 / z - 1) * 0.9)), edge = r * (0.12 + blur * 0.8), extent = r + edge
        let bright = 0.55 + 0.45 * rand(2), tint = 1 + Population.tint(rand(3))
        let body = bright * Population.mix(1, 0.45, blur) * min(1, max(0.22, z * z)), halo = bright * 0.35 * Population.mix(1, 0.5, blur)
        return Light(z: z, speed: (26 + 40 * rand(4)) / z, lane: rand(5), offset: rand(6), extent: extent, glow: (r * 2.4 + 6) * 3.3,
                     rim: SIMD4(Float((r - edge) / extent), 1, Float((r - edge * 1.6) / extent), Float(r / extent)),
                     color: lit(tint, body), glowColor: lit(tint, halo),
                     ink: ink(tint, Population.tone(body) * inkLights), glowInk: ink(tint, Population.tone(halo) * inkLights))
    }

    /// `DustLight` of the shader, three values each: every light of a picture of this size at [time].
    static func sprites(time: Double, width: Double, height: Double, dark: Bool) -> [SIMD4<Float>] {
        var values: [SIMD4<Float>] = []
        values.reserveCapacity(3 * (all.count + giants))
        func sprite(_ x: Double, _ y: Double, _ radius: Double, _ shape: PlayStationDust.Shape, _ color: SIMD4<Float>, _ rim: SIMD4<Float>) {
            guard x + radius > 0, x - radius < width, y + radius > 0, y - radius < height else { return }
            values += [SIMD4(Float(x), Float(y), Float(radius), Float(shape.rawValue)), color, rim]
        }
        for (i, light) in all.enumerated() {
            let giant = i >= giants
            let span = width + (giant ? 980 : 680)
            let x = (light.offset * span + time * light.speed).truncatingRemainder(dividingBy: span) - (giant ? 480 : 340)
            let y = giant ? (140 + 800 * light.lane) / 1080 * height + sin(time * 0.07 + Double(i - giants) + 40) * 60
                : light.lane * (height + 220) - 110 + sin(x * 0.004 / light.z + Double(i)) * 70 / light.z
                    + sin(time * 0.4 + Double(i) * 1.7) * 18 / light.z
            if !giant { sprite(x, y, light.glow, .soft, dark ? light.glowColor : light.glowInk, .zero) }
            sprite(x, y, light.extent, giant ? .giant : .disc, dark ? light.color : light.ink, light.rim)
        }
        return values
    }

    private static func lit(_ tint: Int, _ amp: Double) -> SIMD4<Float> {
        let t = PlayStationDust.tints[tint]
        let shown = PlayStationDust.generic(RGBA(red: Population.tone(t.red * amp), green: Population.tone(t.green * amp), blue: Population.tone(t.blue * amp)))
        return SIMD4(shown.x, shown.y, shown.z, 0)
    }

    private static func ink(_ tint: Int, _ opaque: Double) -> SIMD4<Float> {
        PlayStationDust.generic(PlayStationDust.inks[tint]) * Float(min(max(opaque, 0), 1))
    }
}
