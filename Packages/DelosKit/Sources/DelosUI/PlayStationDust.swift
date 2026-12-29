import DelosCore
import CoreGraphics
import Foundation
import SwiftUI

/// The nine depth layers of the approved Drift background, in 1920 × 1080 picture pixels.
/// Population construction is detached from the UI; frame storage is retained and reused by the renderer.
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

/// Draws the dust. In the light theme the same motes and lights stand in the same places, laid over the pale veil instead of added to the
/// navy: white for the sharp and the violet ones, blue, cyan and gold as deep inks, each as opaque as it is bright (`PsDust.kt`, "Light theme").
@MainActor final class PlayStationDustRenderer {
    private typealias Population = PlayStationDustPopulation
    private let population: Population
    private var kept: [Bool], stream: [Double]
    private var frame = 0
    private var batches = [[CGPoint]](repeating: [], count: PlayStationDustRenderer.tints.count * 13 * 14)
    private let colors: [CGColor], inks: [CGColor]
    private let soft: CGImage
    private let bokeh: [Light]
    private struct Light {
        let z: Double, speed: Double, lane: Double, offset: Double, extent: Double, glow: Double
        let color: CGColor, glowColor: CGColor, image: CGImage
        let ink: CGColor, glowInk: CGColor
    }
    /// The colour classes: the sharp motes' near-white, then the three tints (PlayStation blue, cyan, white-violet), a pale and a deep gold.
    private static let tints: [(Double, Double, Double)] = [(0.92, 0.96, 1), (0.24, 0.569, 1), (0.259, 0.909, 0.981), (0.582, 0.608, 0.978),
                                                             (1, 0.80, 0.40), (1, 0.62, 0.16)]
    /// The light theme's inks of the same classes, and how opaque a mote, a large light and a giant one of full brightness are.
    static let lightInks = [RGBA.white, hsl(212, 100, 52), hsl(198, 100, 46), .white, RGBA(red: 0.80, green: 0.60, blue: 0.18), RGBA(red: 0.66, green: 0.46, blue: 0.08)]
    static let inkMotes = 0.9, inkLights = 0.34, inkGiants = inkLights * 1.6
    init(_ population: PlayStationDustPopulation) {
        self.population = population
        kept = .init(repeating: false, count: population.motes.count)
        stream = .init(repeating: 0, count: population.motes.count)
        for i in batches.indices { batches[i].reserveCapacity(128) }
        colors = (0..<Self.tints.count * 14).map { Self.grey($0 / 14, pow(0.7, Double($0 % 14))) }
        inks = (0..<Self.tints.count * 14).map { Self.ink($0 / 14, pow(0.7, Double($0 % 14)) * Self.inkMotes) }
        soft = Self.mask(size: 128) { x, y in
            let floor = exp(-3.3 * 3.3 / 2)
            return (exp(-(x * x + y * y) * 3.3 * 3.3 / 2) - floor) / (1 - floor)
        }
        bokeh = (0..<17).map { index in
            let rand: (Int) -> Double = { Population.hash(index, $0, 20261123) }
            if index >= 12 {
                let radius = 121 + 99 * rand(1)
                let image = Self.mask(size: 128) { x, y in
                    let d = sqrt(x * x + y * y), disc = 1 - Population.smooth(0.78, 1, d)
                    let rim = Population.smooth(0.72, 0.94, d) * disc
                    return (disc * 0.065 + rim * 0.05) / 0.115
                }
                let tint = 1 + Population.tint(rand(5)), peak = 0.115 * (0.6 + 0.4 * rand(6))
                return Light(z: 1, speed: 6 + 6 * rand(2), lane: rand(3), offset: rand(4), extent: radius, glow: 0,
                             color: Self.lit(tint, peak), glowColor: Self.grey(0, 0), image: image,
                             ink: Self.ink(tint, Population.tone(peak) * Self.inkGiants), glowInk: Self.ink(0, 0))
            }
            let z = Population.mix(0.35, 3.2, rand(0)), r0 = 16 + 18 * rand(1), r = r0 / z
            let blur = min(1, max(0.04, abs(1 / z - 1) * 0.9)), edge = r * (0.12 + blur * 0.8)
            let bright = 0.55 + 0.45 * rand(2), tint = 1 + Population.tint(rand(3))
            let image = Self.mask(size: 128) { x, y in
                let d = sqrt(x * x + y * y) * (r + edge)
                let disc = 1 - Population.smooth(r - edge, r + edge, d)
                let rim = Population.smooth(r - edge * 1.6, r, d) * disc
                return disc * (0.55 + 0.45 * rim)
            }
            let body = bright * Population.mix(1, 0.45, blur) * min(1, max(0.22, z * z)), halo = bright * 0.35 * Population.mix(1, 0.5, blur)
            return Light(z: z, speed: (26 + 40 * rand(4)) / z, lane: rand(5), offset: rand(6), extent: r + edge, glow: (r * 2.4 + 6) * 3.3,
                color: Self.lit(tint, body), glowColor: Self.lit(tint, halo), image: image,
                ink: Self.ink(tint, Population.tone(body) * Self.inkLights), glowInk: Self.ink(tint, Population.tone(halo) * Self.inkLights))
        }
        for layer in population.layers { for i in layer.range { test(layer, i, 0) } }
    }
    /// [light]: over the light theme's veil.
    func draw(in graphics: inout GraphicsContext, time: Double, light: Bool = false) {
        graphics.withCGContext { context in
            context.setBlendMode(light ? .normal : .plusLighter)
            drawLights(context, time, light)
            for i in batches.indices { batches[i].removeAll(keepingCapacity: true) }
            let round = frame & 31; frame &+= 1
            for layer in population.layers {
                let flowX = (34 * time / layer.z).truncatingRemainder(dividingBy: layer.periodX)
                let flowY = (6 * time / layer.z).truncatingRemainder(dividingBy: layer.periodY)
                for i in layer.range {
                    if i & 31 == round { test(layer, i, time) }
                    guard kept[i] else { continue }
                    let mote = population.motes[i]
                    var x = mote.x + flowX
                    if x >= layer.periodX { x -= layer.periodX }
                    x += cos(time * 0.35 + mote.swayA) * layer.sway - 80
                    guard x >= -40, x <= population.width + 40 else { continue }
                    var v = mote.y + flowY
                    if v >= layer.periodY { v -= layer.periodY }
                    let y = v - 320 + sin(time * 0.5 + mote.swayB) * layer.sway
                        + 170 * sin(x * 0.0022 / layer.z + time * 0.09 + layer.index * 0.4)
                        + 70 * sin(x * 0.0057 - time * 0.06 + layer.index)
                    guard y >= -40, y <= population.height + 40 else { continue }
                    let twinkle = 0.5 + 0.5 * sin(time * mote.twinkleSpeed + mote.twinklePhase)
                    let bright = stream[i] * mote.brightness * twinkle
                    if mote.coreSize >= 0 { point(mote.color, mote.coreSize, mote.coreAmp * bright, x, y) }
                    else { moteSprite(context, x, y, mote.sigma * 3.3, mote.color, Population.tone(mote.coreAmp * bright), light) }
                    let halo = mote.haloAmp * bright
                    if halo > 0.12 { moteSprite(context, x, y, mote.haloSigma * 3.3, mote.color, Population.tone(halo), light) }
                    else { point(mote.color, mote.haloInner, halo * 0.6, x, y); point(mote.color, mote.haloOuter, halo * 0.3, x, y) }
                    let flare = mote.glint * twinkle
                    if flare > 0.06 {
                        let half = min(2.5, 14 / layer.z)
                        let bright = Population.tone(flare * 0.6)
                        if light {
                            let ink = Self.lightInks[mote.color]
                            context.setStrokeColor(red: ink.red, green: ink.green, blue: ink.blue, alpha: bright * Self.inkMotes)
                        } else {
                            let tint = Self.tints[mote.color]
                            context.setStrokeColor(red: tint.0 * bright, green: tint.1 * bright, blue: tint.2 * bright, alpha: 1)
                        }
                        context.setLineWidth(1.4); context.beginPath()
                        context.move(to: CGPoint(x: x - half, y: y)); context.addLine(to: CGPoint(x: x + half, y: y))
                        context.move(to: CGPoint(x: x, y: y - half)); context.addLine(to: CGPoint(x: x, y: y + half)); context.strokePath()
                    }
                }
            }
            drawPoints(context, light)
            // Diagnostics for the dust that vanishes on the iPad after a while: once every 300 drawings (10 s at 30 fps)
            if frame % 300 == 1 {
                let kept = self.kept.lazy.filter { $0 }.count
                let points = batches.reduce(0) { $0 + $1.count } / 2
                let box = context.boundingBoxOfClipPath
                DiagLog.d("Background", "PlayStation dust draw: t=\(Int(time)) s, kept \(kept)/\(population.motes.count), "
                    + "points \(points), clip \(Int(box.width))x\(Int(box.height)), ctm \(context.ctm.a)")
            }
        }
    }
    private func test(_ l: Population.Layer, _ i: Int, _ time: Double) {
        let m = population.motes[i]
        var v = m.y + (6 * time / l.z).truncatingRemainder(dividingBy: l.periodY)
        if v >= l.periodY { v -= l.periodY }
        v -= population.height * (600 / 1080) + 320
        let main = exp(-v * v / (2 * l.width * l.width))
        let second = exp(-pow(v + 330 / l.z, 2) / (2 * pow(l.width * 0.55, 2))) * 0.8
        let inStream = max(main, second)
        let clump = Population.noise(m.x * Double(l.clumpX) / l.periodX + l.index * 7.1,
                                     m.y * Double(l.clumpY) / l.periodY + time * 0.03, l.clumpX, l.clumpY)
        let cloudField = Population.noise(m.x * Double(l.cloudX) / l.periodX + time * 0.015,
                                         m.y * Double(l.cloudY) / l.periodY + l.index * 3, l.cloudX, l.cloudY)
        let cloud = pow(Population.smooth(0.3, 0.78, cloudField), 1.6)
        let keep: Double
        switch m.kind {
        case 0: keep = 0.139 * (0.2 + 0.8 * inStream) * pow(Population.smooth(0.62, 0.84, clump), 2)
        case 1: keep = 0.0026 + 0.593 * (0.3 + 0.7 * inStream) * pow(Population.smooth(0.3, 0.62, clump), 1.2) * (0.6 + 0.4 * cloud)
        case 3: keep = (0.02 + 0.5 * inStream * cloud) * 0.7
        default: keep = (0.02 + 0.5 * inStream * cloud) * 0.103
        }
        kept[i] = m.threshold <= keep; stream[i] = 0.2 + 0.8 * inStream
    }
    private func point(_ color: Int, _ size: Int, _ amp: Double, _ x: Double, _ y: Double) {
        let light = Population.tone(amp)
        guard light >= 0.008 else { return }
        let level = min(13, max(0, Int((log(light) / log(0.7)).rounded())))
        let batch = (color * 13 + size) * 14 + level
        let position = CGPoint(x: x, y: y)
        batches[batch].append(position); batches[batch].append(position)
    }
    private func drawPoints(_ context: CGContext, _ light: Bool) {
        context.setLineCap(.round)
        for b in batches.indices where !batches[b].isEmpty {
            context.setLineWidth(Population.sizes[b / 14 % 13])
            context.setStrokeColor((light ? inks : colors)[b / (14 * 13) * 14 + b % 14])
            context.strokeLineSegments(between: batches[b])
        }
    }
    private func drawLights(_ context: CGContext, _ time: Double, _ onVeil: Bool) {
        for (i, light) in bokeh.enumerated() {
            let giant = i >= 12
            let span = population.width + (giant ? 980 : 680)
            let x = (light.offset * span + time * light.speed).truncatingRemainder(dividingBy: span) - (giant ? 480 : 340)
            let y = giant ? (140 + 800 * light.lane) / 1080 * population.height + sin(time * 0.07 + Double(i - 12) + 40) * 60
                : light.lane * (population.height + 220) - 110 + sin(x * 0.004 / light.z + Double(i)) * 70 / light.z
                    + sin(time * 0.4 + Double(i) * 1.7) * 18 / light.z
            if !giant { sprite(context, soft, x, y, light.glow, onVeil ? light.glowInk : light.glowColor) }
            sprite(context, light.image, x, y, light.extent, onVeil ? light.ink : light.color)
        }
    }
    private func moteSprite(_ context: CGContext, _ x: Double, _ y: Double, _ half: Double, _ tint: Int, _ light: Double, _ onVeil: Bool) {
        guard light >= 0.008 else { return }
        let rect = CGRect(x: x - half, y: y - half, width: half * 2, height: half * 2)
        context.saveGState(); context.clip(to: rect, mask: soft)
        if onVeil {
            let ink = Self.lightInks[tint]
            context.setFillColor(red: ink.red, green: ink.green, blue: ink.blue, alpha: light * Self.inkMotes)
        } else {
            let color = Self.tints[tint]
            context.setFillColor(red: color.0 * light, green: color.1 * light, blue: color.2 * light, alpha: 1)
        }
        context.fill(rect); context.restoreGState()
    }
    private func sprite(_ context: CGContext, _ mask: CGImage, _ x: Double, _ y: Double, _ half: Double, _ color: CGColor) {
        let rect = CGRect(x: x - half, y: y - half, width: half * 2, height: half * 2)
        context.saveGState(); context.clip(to: rect, mask: mask); context.setFillColor(color); context.fill(rect); context.restoreGState()
    }
    private static func grey(_ tint: Int, _ light: Double) -> CGColor {
        let t = tints[tint]; return CGColor(red: t.0 * light, green: t.1 * light, blue: t.2 * light, alpha: 1)
    }
    private static func ink(_ tint: Int, _ opaque: Double) -> CGColor {
        let ink = lightInks[tint]; return CGColor(red: ink.red, green: ink.green, blue: ink.blue, alpha: min(max(opaque, 0), 1))
    }
    private static func lit(_ tint: Int, _ amp: Double) -> CGColor {
        let t = tints[tint]; return CGColor(red: Population.tone(t.0 * amp), green: Population.tone(t.1 * amp), blue: Population.tone(t.2 * amp), alpha: 1)
    }
    private static func mask(size: Int, value: (Double, Double) -> Double) -> CGImage {
        var bytes = [UInt8](repeating: 0, count: size * size)
        for y in 0..<size { for x in 0..<size {
            let dx = (Double(x) + 0.5 - Double(size) / 2) / (Double(size) / 2)
            let dy = (Double(y) + 0.5 - Double(size) / 2) / (Double(size) / 2)
            // CGImage masks use 0 for fully opaque and 255 for fully transparent.
            bytes[y * size + x] = UInt8((1 - min(1, max(0, value(dx, dy)))) * 255)
        } }
        let provider = CGDataProvider(data: Data(bytes) as CFData)!
        return CGImage(maskWidth: size, height: size, bitsPerComponent: 8, bitsPerPixel: 8, bytesPerRow: size,
                       provider: provider, decode: nil, shouldInterpolate: true)!
    }
}
