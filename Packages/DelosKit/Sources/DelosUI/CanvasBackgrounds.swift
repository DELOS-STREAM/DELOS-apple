import DelosData
import SwiftUI

/// The backgrounds drawn as shapes on the canvas (Aurora, Tide, Silk): ports of `drawAurora`, `drawTide` and `drawSilk`
/// in DELOS for Android (`shell/ui/Backdrop.kt`), in canvas pixels; keep both in step. The context is already scaled
/// to canvas pixels and holds the base gradient. The shapes' values are worked out apart from their drawing: the interface draws them
/// with Metal (``AmbientCanvas``, AmbientCanvas.metal), this Canvas only where a layer effect lies over the backdrop
/// (``Backdrop/inEffect``).
enum CanvasBackgrounds {
    static func draw(_ kind: BackgroundKind, in context: inout GraphicsContext, _ p: BackgroundParams) {
        switch kind {
        case .aurora: aurora(&context, p)
        case .tide: tide(&context, p)
        case .silk: silk(&context, p)
        default: break
        }
    }

    /// Plus in the dark theme (the lights add up), over in the light one.
    private static func blend(_ p: BackgroundParams) -> GraphicsContext.BlendMode { p.dark ? .plusLighter : .normal }

    /// One light of Aurora: its center, where it is [color], and the radius it has faded out at.
    struct Light {
        let center: CGPoint
        let radius: Double
        let hue: Double
        let color: RGBA
    }

    static func auroraLights(_ p: BackgroundParams) -> [Light] {
        // The main color twice, the secondary and the accent once, the accent fainter: about 50 / 35 / 15
        let t = p.t
        return [p.acc, p.tint, p.acc, p.acc3].enumerated().map { i, h in
            let fi = Double(i)
            let sat = p.s(h)
            let w = i == 3 ? 0.6 : 1
            return Light(
                center: CGPoint(x: p.w * (0.5 + 0.38 * sin(t * 0.11 + fi * 1.9)), y: p.h * (0.45 + 0.32 * cos(t * 0.09 + fi * 1.3))),
                radius: p.w * (0.42 + 0.08 * sin(t * 0.2 + fi)), hue: h,
                color: p.dark ? hsl(h, 85 * sat, 52, 0.32 * w) : hsl(h, 80 * sat, 70, 0.45 * w))
        }
    }

    private static func aurora(_ context: inout GraphicsContext, _ p: BackgroundParams) {
        let rect = Path(CGRect(x: 0, y: 0, width: p.w, height: p.h))
        context.blendMode = blend(p)
        for light in auroraLights(p) {
            context.fill(rect, with: .radialGradient(
                Gradient(colors: [light.color.color, hsl(light.hue, 80, 50, 0).color]),
                center: light.center, startRadius: 0, endRadius: light.radius
            ))
        }
        context.blendMode = .normal
    }

    /// One wave of Tide around the height [y]: `sin(x · frequency + phase) · amplitude + sin(x · frequency · 2.3 + phase2) · amplitude · 0.35`.
    struct Wave {
        let y: Double
        let amplitude: Double
        let frequency: Double
        let phase: Double
        let phase2: Double
        let color: RGBA
    }

    static func tideWaves(_ p: BackgroundParams) -> [Wave] {
        (0..<6).map { i in
            let fi = Double(i)
            let sp = 0.35 + fi * 0.12
            // Three of the six waves in the main color, two in the secondary one, one in the accent
            let h = switch i {
            case 1, 3: p.tint
            case 4: p.acc3
            default: p.acc
            }
            let sat = 70 * p.s(h)
            // From a third of the height down: the waves fill the lower two thirds
            return Wave(y: p.h * (0.34 + fi * 0.11), amplitude: 14 + fi * 4, frequency: 0.006 + fi * 0.0015, phase: p.t * sp + fi,
                        phase2: -p.t * sp * 0.7,
                        color: p.dark ? hsl(h, sat, 30 + fi * 5, 0.2 + fi * 0.04) : hsl(h, sat, 70 - fi * 4, 0.22 + fi * 0.05))
        }
    }

    private static func tide(_ context: inout GraphicsContext, _ p: BackgroundParams) {
        for shape in tideWaves(p) {
            var path = Path()
            path.move(to: CGPoint(x: 0, y: p.h))
            let wave = { (x: Double) in
                shape.y + sin(x * shape.frequency + shape.phase) * shape.amplitude
                    + sin(x * shape.frequency * 2.3 + shape.phase2) * shape.amplitude * 0.35
            }
            var x = 0.0
            while x < p.w {
                path.addLine(to: CGPoint(x: x, y: wave(x)))
                x += 12
            }
            // Android samples up to x <= w only, which ends on the edge at 16:9 (960 = 80 × 12); on a wider canvas the
            // last sample falls short and the wave would slope down to the corner, so the edge is always sampled
            path.addLine(to: CGPoint(x: p.w, y: wave(p.w)))
            path.addLine(to: CGPoint(x: p.w, y: p.h))
            path.closeSubpath()
            context.fill(path, with: .color(shape.color.color))
        }
    }

    /// Silk samples every 16 px from -80 to w + 80.
    static func silkPoints(_ w: Double) -> Int { Int((w + 160) / 16) + 1 }

    /// One ribbon of Silk around the height [y]: its middle `sin(x · 0.006 + phase) · 46 + sin(x · 0.013 + phase2) · 18`, its width
    /// `64 · sin(x · 0.0042 + width) + 10 · sin(x · 0.02 + t)`; its color at 30 % and at 70 % of the canvas and its sheen's.
    struct Ribbon {
        let y: Double
        let phase: Double
        let phase2: Double
        let width: Double
        let start: RGBA
        let end: RGBA
        let sheen: RGBA
    }

    static func silkRibbons(_ p: BackgroundParams) -> [Ribbon] {
        // Flowing satin ribbons; a band twists where its width crosses zero
        let t = p.t
        return [p.acc, p.tint, p.acc, p.acc3].enumerated().map { i, h in
            let fi = Double(i)
            let sat = p.s(h)
            let ph = fi * 1.7
            let sp = 0.18 + fi * 0.05
            let a = (p.dark ? 0.26 : 0.3) * (i == 3 ? 0.6 : 1)
            let l = p.dark ? 60.0 : 62.0
            return Ribbon(y: p.h * (0.22 + fi * 0.18), phase: t * sp + ph, phase2: -t * sp * 1.3 + ph * 2, width: t * 0.22 + ph,
                          start: hsl(h, 85 * sat, l, a), end: hsl(h + 30, 85 * sat, l + 8, a),
                          sheen: hsl(h + 30, 90 * sat, p.dark ? 80 : 45, p.dark ? 0.18 : 0.22))
        }
    }

    private static func silk(_ context: inout GraphicsContext, _ p: BackgroundParams) {
        let t = p.t
        var c = context
        c.blendMode = blend(p)
        c.translateBy(x: p.w / 2, y: p.h / 2)
        c.rotate(by: .radians(-0.21))
        c.translateBy(x: -p.w / 2, y: -p.h / 2)
        let count = silkPoints(p.w)
        for ribbon in silkRibbons(p) {
            var top: [CGPoint] = []
            var bottom: [CGPoint] = []
            top.reserveCapacity(count)
            bottom.reserveCapacity(count)
            for j in 0..<count {
                let x = -80 + Double(j) * 16
                let y = ribbon.y + sin(x * 0.006 + ribbon.phase) * 46 + sin(x * 0.013 + ribbon.phase2) * 18
                let w = 64 * sin(x * 0.0042 + ribbon.width) + 10 * sin(x * 0.02 + t)
                top.append(CGPoint(x: x, y: y - w / 2))
                bottom.append(CGPoint(x: x, y: y + w / 2))
            }
            var sheen = Path()
            sheen.addLines(top)
            var fill = sheen
            for point in bottom.reversed() { fill.addLine(to: point) }
            fill.closeSubpath()
            let clear = ribbon.start.opacity(0).color
            let gradient = Gradient(stops: [
                .init(color: clear, location: 0),
                .init(color: ribbon.start.color, location: 0.3),
                .init(color: ribbon.end.color, location: 0.7),
                .init(color: clear, location: 1),
            ])
            c.fill(
                fill,
                with: .linearGradient(gradient, startPoint: .zero, endPoint: CGPoint(x: p.w, y: 0)),
                style: FillStyle(eoFill: true)
            )
            // Sheen along one edge of the ribbon
            c.stroke(
                sheen,
                with: .color(ribbon.sheen.color),
                style: StrokeStyle(lineWidth: 1.2)
            )
        }
    }
}
