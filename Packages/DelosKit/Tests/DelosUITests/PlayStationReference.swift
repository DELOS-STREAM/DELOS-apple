#if os(macOS)
import CoreGraphics
import Foundation
import SwiftUI
import Testing
@testable import DelosUI

/// The PlayStation side's background as it was drawn on the CPU before Metal took it over: SwiftUI's `Canvas` for the navy, Core Graphics for the dust, and
/// the veil's and the gold light's shader functions written out. ``PlayStationPictureTests`` compares the GPU's picture with it.
@MainActor enum PlayStationReference {
    /// Blue, green, red and alpha of each pixel, row by row from the top.
    static func picture(dark: Bool, time: Double, size: CGSize, density: Double) throws -> [UInt8] {
        let point = min(size.width / 1920, size.height / 1080), width = Int(size.width * density), height = Int(size.height * density)
        var bytes = dark ? [UInt8](repeating: 0, count: width * height * 4) : veil(width: width, height: height, unit: Float(point * 2 * density), time: Float(time))
        if dark {
            try draw(on: &bytes, width, height) { try $0.draw(image(ReferenceNavy(time: time), size, density), in: CGRect(x: 0, y: 0, width: width, height: height)) }
            addGoldLight(to: &bytes, width: width, height: height, scale: Float(point * density), time: Float(time))
        }
        let dust = ReferenceDust(PlayStationDustPopulation(width: size.width / point, height: size.height / point))
        try draw(on: &bytes, width, height) { context in
            context.saveGState()
            context.translateBy(x: 0, y: Double(height))
            context.scaleBy(x: point * density, y: -point * density)
            dust.draw(in: context, time: time, light: !dark)
            context.restoreGState()
            if !dark { try context.draw(image(Vignette(scrim: PlayStationVeil.scrim.color), size, density), in: CGRect(x: 0, y: 0, width: width, height: height)) }
        }
        return bytes
    }

    private static func image(_ view: some View, _ size: CGSize, _ density: Double) throws -> CGImage {
        let renderer = ImageRenderer(content: view.frame(width: size.width, height: size.height))
        renderer.scale = density
        return try #require(renderer.cgImage)
    }

    private static func draw(on bytes: inout [UInt8], _ width: Int, _ height: Int, _ drawing: (CGContext) throws -> Void) throws {
        let space = try #require(CGColorSpace(name: CGColorSpace.sRGB))
        try bytes.withUnsafeMutableBytes { raw in
            try drawing(#require(CGContext(
                data: raw.baseAddress, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4, space: space,
                bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue)))
        }
    }

    /// Sets every pixel's color from the one it has, the rows on every core.
    private nonisolated static func shade(_ bytes: inout [UInt8], width: Int, height: Int, _ color: @Sendable (_ x: Float, _ y: Float, _ under: SIMD3<Float>) -> SIMD3<Float>) {
        bytes.withUnsafeMutableBufferPointer { buffer in
            nonisolated(unsafe) let pixels = buffer.baseAddress!
            DispatchQueue.concurrentPerform(iterations: height) { y in
                for x in 0..<width {
                    let at = pixels + (y * width + x) * 4
                    let c = color(Float(x) + 0.5, Float(y) + 0.5, SIMD3(Float(at[2]), Float(at[1]), Float(at[0])) / 255)
                    let level = (c.clamped(lowerBound: .zero, upperBound: .one) * 255).rounded(.toNearestOrAwayFromZero)
                    at[2] = UInt8(level.x); at[1] = UInt8(level.y); at[0] = UInt8(level.z); at[3] = 255
                }
            }
        }
    }

    private nonisolated static func mix(_ a: SIMD3<Float>, _ b: SIMD3<Float>, _ t: Float) -> SIMD3<Float> { a + (b - a) * t }
    private nonisolated static func smooth(_ a: Float, _ b: Float, _ x: Float) -> Float {
        let t = min(max((x - a) / (b - a), 0), 1)
        return t * t * (3 - 2 * t)
    }
    private nonisolated static func rgb(_ c: RGBA) -> SIMD3<Float> { SIMD3(Float(c.red), Float(c.green), Float(c.blue)) }

    /// The two sines of a line and how steep they are, with [phase] and [back] on the clock.
    private nonisolated static func curve(_ x: Float, _ phase: Float, _ back: Float, _ frequency: SIMD2<Float>, _ swing: SIMD2<Float>) -> (y: Float, slope: Float) {
        let a: Float = x * frequency.x + phase, b: Float = x * frequency.y - back
        let y: Float = sin(a) * swing.x + sin(b) * swing.y
        let slope: Float = cos(a) * swing.x * frequency.x + cos(b) * swing.y * frequency.y
        return (y, slope)
    }

    /// The gold line's wide soft light; [scale]: pixels per picture pixel.
    private nonisolated static func addGoldLight(to bytes: inout [UInt8], width: Int, height: Int, scale: Float, time: Float) {
        let light = SIMD3<Float>(0.97, 0.7, 0.3), color = SIMD3(light.indices.map { 1 - exp(-1.35 * 0.82 * light[$0]) })
        let across: Float = Float(width) / scale, middle: Float = Float(height) / scale * 0.74, phase: Float = time * 0.23 + 2.1, back: Float = time * 0.23 * 1.4
        let edge: Float = exp(-300 / 70)
        shade(&bytes, width: width, height: height) { px, py, under in
            let x: Float = px / scale
            let y: Float = middle + curve(x, phase, back, SIMD2(0.0026, 0.0055), SIMD2(104, 32)).y
            let s: Float = (py / scale - y) / 2
            guard s > -24, s < 300 else { return under }
            let fall: Float = s > 0 ? exp(-s / 70) - edge * s / 300 : exp(-s * s / 60)
            let share: Float = max(0, 1 - abs(2 * x / across - 1))
            return under + color * (min(max(fall, 0), 1) * 0.34 * share)
        }
    }

    /// The veil; [unit]: pixels per unit.
    private nonisolated static func veil(width: Int, height: Int, unit: Float, time: Float) -> [UInt8] {
        struct Line {
            let ink: SIMD3<Float>, sheet: SIMD3<Float>, share: Float, half: Float, middle: Float, phase: Float, back: Float
        }
        var bytes = [UInt8](repeating: 0, count: width * height * 4)
        let size = SIMD2(Float(width), Float(height)) / unit, top = rgb(PlayStationVeil.top), bottom = rgb(PlayStationVeil.bottom)
        let blue = rgb(PlayStationVeil.glowBlue), cyan = rgb(PlayStationVeil.glowCyan)
        let blueAt: SIMD2<Float> = size * SIMD2(0.62 + 0.14 * sin(time * 0.07), 0.42 + 0.12 * cos(time * 0.05))
        let cyanAt: SIMD2<Float> = size * SIMD2(0.22 + 0.1 * cos(time * 0.06), 0.8 + 0.08 * sin(time * 0.08))
        let lines = (0..<2).map { i in
            let lane = Float(i), speed: Float = 0.16 + lane * 0.07
            return Line(ink: rgb(PlayStationVeil.line[i]), sheet: rgb(PlayStationVeil.sheet[i]), share: Float(PlayStationVeil.lineShare[i]),
                        half: Float(PlayStationVeil.lineHalf[i]) * unit, middle: size.y * (0.58 + lane * 0.16), phase: time * speed + lane * 2.1, back: time * speed * 1.4)
        }
        let reach: Float = 64 * unit, edge: Float = 1.6 * unit, spread: Float = 2 * 81 * unit * unit
        shade(&bytes, width: width, height: height) { px, py, _ in
            let p = SIMD2(px, py) / unit
            func far(_ centre: SIMD2<Float>) -> Float { ((p - centre) * (p - centre)).sum().squareRoot() }
            var c = mix(top, bottom, p.y / size.y)
            c = mix(c, blue, smooth(0, 1, 1 - far(blueAt) / (size.x * 0.55)) * 0.4)
            c = mix(c, cyan, smooth(0, 1, 1 - far(cyanAt) / (size.x * 0.42)) * 0.36)
            let fade: Float = smooth(0, 0.55, 1 - abs(p.x / size.x * 2 - 1))
            for line in lines {
                let (y, slope) = curve(p.x, line.phase, line.back, SIMD2(0.0052, 0.011), SIMD2(52, 16))
                let s: Float = (p.y - line.middle - y) / (1 + slope * slope).squareRoot() * unit, d: Float = abs(s)
                let under: Float = s > 0 ? exp(-s / reach) : 0
                c = mix(c, line.sheet, under * smooth(-0.8, 0.8, s) * 0.54 * fade)
                c = mix(c, line.ink, exp(-d * d / spread) * 0.1 * fade)
                let white: Float = min(max(edge - abs(s + edge) + 0.5, 0), 1), ink: Float = min(max(line.half - d + 0.5, 0), 1)
                c = mix(c, .one, white * 0.95 * fade)
                c = mix(c, line.ink, ink * line.share * fade)
            }
            let grain: Float = sin(px * 12.9898 + py * 78.233) * 43758.5453
            return c + (grain - grain.rounded(.down) - 0.5) / 255
        }
        return bytes
    }
}

/// The dark picture without the gold line's wide light, which was a shader, and the dust.
private struct ReferenceNavy: View {
    let time: Double

    var body: some View {
        Canvas { context, size in
            let scale = min(size.width / 1920, size.height / 1080)
            let w = size.width / scale, h = size.height / scale
            context.scaleBy(x: scale, y: scale)
            context.fill(Path(CGRect(x: 0, y: 0, width: w, height: h)), with: .linearGradient(
                Gradient(colors: [Self.lit(hsl(222, 82, 7)), Self.lit(hsl(226, 88, 3))]), startPoint: .zero, endPoint: CGPoint(x: 0, y: h)))
            context.blendMode = .plusLighter
            for lane in 0..<2 {
                let center = lane == 0
                    ? CGPoint(x: w * (0.62 + 0.14 * sin(time * 0.07)), y: h * (0.42 + 0.12 * cos(time * 0.05)))
                    : CGPoint(x: w * (0.22 + 0.1 * cos(time * 0.06)), y: h * (0.8 + 0.08 * sin(time * 0.08)))
                let radius = w * (lane == 0 ? 0.55 : 0.42)
                let color = lane == 0 ? Self.lit(hsl(214, 100, 50), 0.24) : Self.lit(hsl(192, 90, 55), 0.16)
                context.fill(Path(CGRect(x: center.x - radius, y: center.y - radius, width: radius * 2, height: radius * 2)),
                             with: .radialGradient(Gradient(colors: [color, .clear]), center: center, startRadius: 0, endRadius: radius))
            }
            for lane in 0..<2 {
                let y0 = h * (0.58 + Double(lane) * 0.16)
                let speed = 0.16 + Double(lane) * 0.07
                var ribbon = Path()
                ribbon.move(to: CGPoint(x: -80, y: y0))
                for x in stride(from: -80.0, through: w + 80, by: 32) {
                    ribbon.addLine(to: CGPoint(x: x, y: y0 + sin(x * 0.0026 + time * speed + Double(lane) * 2.1) * 104
                        + sin(x * 0.0055 - time * speed * 1.4) * 32))
                }
                let glow = lane == 0 ? Self.lit(hsl(196, 85, 60), 0.1) : Self.lit(RGBA(red: 1, green: 0.68, blue: 0.3), 0.12)
                context.stroke(ribbon, with: .linearGradient(Gradient(colors: [.clear, glow, .clear]),
                    startPoint: .zero, endPoint: CGPoint(x: w, y: 0)), lineWidth: 14)
                if lane == 0 {
                    context.stroke(ribbon, with: .linearGradient(Gradient(colors: [.clear, Self.lit(hsl(196, 85, 64), 0.62), .clear]),
                        startPoint: .zero, endPoint: CGPoint(x: w, y: 0)), lineWidth: 2.8)
                } else {
                    // The second line is gold: it covers what is under it, for gold added to the blue turns white
                    context.blendMode = .normal
                    context.stroke(ribbon, with: .linearGradient(Gradient(stops: [
                        .init(color: Self.gold.opacity(0), location: 0), .init(color: Self.gold, location: 0.435),
                        .init(color: Self.gold, location: 0.565), .init(color: Self.gold.opacity(0), location: 1)]),
                        startPoint: .zero, endPoint: CGPoint(x: w, y: 0)), lineWidth: 3.2)
                }
            }
        }
    }
    private static let gold = Color(.sRGB, red: 0.97, green: 0.77, blue: 0.38, opacity: 0.85)
    private static func lit(_ color: RGBA, _ strength: Double = 1) -> Color { litParts(color, strength).color }
    private static func litParts(_ color: RGBA, _ strength: Double = 1) -> RGBA {
        let gain = -1.35 * 0.82 * strength
        return RGBA(red: 1 - exp(gain * color.red), green: 1 - exp(gain * color.green), blue: 1 - exp(gain * color.blue))
    }
}

/// The dust drawn with Core Graphics. Every mote is tested in every picture; the background tested one in 32 each time.
@MainActor private final class ReferenceDust {
    private typealias Population = PlayStationDustPopulation
    private let population: Population
    private var kept: [Bool], stream: [Double]
    private var batches = [[CGPoint]](repeating: [], count: ReferenceDust.tints.count * 13 * 14)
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
    }
    /// [light]: over the light theme's veil.
    func draw(in context: CGContext, time: Double, light: Bool = false) {
        context.setBlendMode(light ? .normal : .plusLighter)
        drawLights(context, time, light)
        for i in batches.indices { batches[i].removeAll(keepingCapacity: true) }
        for layer in population.layers {
            let flowX = (34 * time / layer.z).truncatingRemainder(dividingBy: layer.periodX)
            let flowY = (6 * time / layer.z).truncatingRemainder(dividingBy: layer.periodY)
            for i in layer.range {
                test(layer, i, time)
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
#endif
