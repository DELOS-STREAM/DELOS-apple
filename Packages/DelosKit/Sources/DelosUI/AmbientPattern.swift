import DelosData
import Foundation

/// The light look's still background as a pattern (owner, 2026-12-24; `Backdrop.kt · TvPatternBackground` of DELOS for Android): the
/// picture is drawn once in code colours, pure red, green and blue for its three lights, and kept as a texture; another game or palette
/// only takes a linear map of those colours (``Recolour``, `delosAmbientRecolour` in Contour.metal). The backgrounds only mix their lights,
/// so the picture is the same as drawn anew.
enum AmbientPattern {
    /// The kinds that come apart into three lights, and how many times smaller than the screen their texture is: soft clouds alone, half;
    /// what has edges is as sharp as the screen (`TV_PATTERNS`). Tide and Silk come apart in the dark theme alone: in the light one their
    /// shades of a colour are no multiples of each other. Nil: drawn again for a game (``share(_:dark:)`` of Aurora: only soft gradients,
    /// `TV_CANVAS`), once the focus has rested on it (``recolourAfter``).
    static func share(_ style: BackgroundStyle, dark: Bool) -> Double? {
        switch style {
        case .contour: 1
        case .shader("delosNebula"), .shader("delosLava"): 2
        case .shader("delosPlasma"): 4
        case .shader: 1
        case .canvas(.tide), .canvas(.silk): dark ? 1 : nil
        case .canvas, .still: nil
        }
    }

    /// How many times smaller than the screen a background without a pattern is drawn (`TV_CANVAS`).
    static func canvasShare(_ style: BackgroundStyle) -> Double { style == .canvas(.aurora) ? 4 : 1 }

    /// How long the focus rests on a game before a background without a pattern takes its colours, ms (`TV_RECOLOUR_MS`): nothing moves
    /// then that could stutter.
    static let recolourAfter = 420

    /// What the pattern's texture shows, beside its own size: nothing of it depends on the colours.
    struct Key: Equatable {
        let style: BackgroundStyle
        let dark: Bool
        let size: CGSize
        let scale: Double
    }

    private static let red = RGBA(red: 1, green: 0, blue: 0), green = RGBA(red: 0, green: 1, blue: 0), blue = RGBA(red: 0, green: 0, blue: 1)

    /// The fragment function and its uniforms for each part of the pattern: the background's own function on nothing (the base gradient at
    /// no opacity), its lights in code colours. Silk has two parts: its ribbons run into a second, lighter shade, whose share is a part of
    /// its own, with the sheen (`Backdrop.kt · drawSilk(coded)`).
    @MainActor static func parts(_ key: Key) -> [(name: String, values: [Float])] {
        let (unit, canvas) = BackgroundParams.canvas(for: key.size)
        let p = BackgroundParams(colors: DelosColors(palette: .delos, dark: key.dark), canvas: canvas, t: AmbientMetalBackground.stillTime)
        var head = AmbientRenderer.head(p, size: key.size, scale: key.scale, unit: unit, baseAlpha: 0)
        let clear = [Float](repeating: 0, count: 4)
        switch key.style {
        case .contour:
            // The lines alone: the glow under them is a gradient the recolouring draws as it is
            head[9] = 1
            return [("delosAmbientContour", head + rgba(red) + rgba(green) + clear + clear)]
        case let .shader(name):
            guard let index = AmbientRenderer.shaderIndex[name] else { return [] }
            head[9] = Float(p.glow)
            head[10] = Float(index)
            return [("delosAmbientLights", head + rgba(red) + rgba(green) + rgba(blue) + clear)]
        case .canvas(.tide):
            let waves = CanvasBackgrounds.tideWaves(p).enumerated().map { i, wave in
                // As strong as the wave is light: hsl() grows in proportion with the lightness up to 50 %
                let strength = min((30 + Double(i) * 5) / 50, 1)
                let code = i == 1 || i == 3 ? green : i == 4 ? blue : red
                return CanvasBackgrounds.Wave(y: wave.y, amplitude: wave.amplitude, frequency: wave.frequency, phase: wave.phase, phase2: wave.phase2,
                                              color: RGBA(red: code.red * strength, green: code.green * strength, blue: code.blue * strength, alpha: wave.color.alpha))
            }
            return [("delosAmbientTide", head + AmbientCanvas.tide(waves))]
        case .canvas(.silk):
            return [false, true].map { turned in
                let ribbons = CanvasBackgrounds.silkRibbons(p).enumerated().map { i, ribbon in
                    let code = i == 1 ? green : i == 3 ? blue : red, alpha = ribbon.start.alpha
                    return CanvasBackgrounds.Ribbon(y: ribbon.y, phase: ribbon.phase, phase2: ribbon.phase2, width: ribbon.width,
                                                    start: code.opacity(turned ? 0 : alpha), end: code.opacity(turned ? alpha : 0),
                                                    sheen: code.opacity(turned ? sheen : 0))
                }
                return ("delosAmbientSilk", head + AmbientCanvas.silk(ribbons, t: p.t))
            }
        case .canvas, .still:
            return []
        }
    }

    /// The sheen in the ribbons' lighter shade, as bright as in its own (.18 at 80 % lightness).
    private static let sheen = 0.21

    /// The lights a pattern's code colours stand for, red, green, blue; Silk's second three are its turned shade's (`lightsMatrix`,
    /// `contourLights`, `silkLights`).
    static func lights(_ style: BackgroundStyle, _ p: BackgroundParams) -> [RGBA] {
        let black = RGBA(red: 0, green: 0, blue: 0)
        switch style {
        case .contour:
            let l = p.dark ? 68.0 : 40.0
            return [hsl(p.acc, 80 * p.s(p.acc), l), hsl(p.tint, 80 * p.s(p.tint), l), black]
        case .shader:
            let (c1, c2, c3) = p.lights
            return [c1, c2, c3]
        case .canvas(.tide):
            return [hsl(p.acc, 70 * p.sat1, 50), hsl(p.tint, 70 * p.sat2, 50), hsl(p.acc3, 70 * p.sat3, 50)]
        case .canvas(.silk):
            return [(0.0, 60.0), (30.0, 68.0)].flatMap { turn, light in
                [hsl(p.acc + turn, 85 * p.sat1, light), hsl(p.tint + turn, 85 * p.sat2, light), hsl(p.acc3 + turn, 85 * p.sat3, light)]
            }
        case .canvas, .still:
            return []
        }
    }

    /// The uniforms of `delosAmbientRecolour`: the head every background has (the base gradient at its opacity), 9 Contour's glow radius
    /// (0: none), 10 the pattern's parts, 11 whether the lights add up, 20-31 the lights, 32-43 the second part's, 44-51 the glow.
    @MainActor static func recolour(_ style: BackgroundStyle, _ p: BackgroundParams, size: CGSize, scale: Double, unit: Double, baseAlpha: Double) -> [Float] {
        var values = AmbientRenderer.head(p, size: size, scale: scale, unit: unit, baseAlpha: baseAlpha)
        let lights = lights(style, p), glow = style == .contour ? AmbientRenderer.contourGlow(p) : []
        values[9] = glow.isEmpty ? 0 : Float(size.width * 0.55)
        values[10] = Float(lights.count / 3)
        values[11] = p.dark && style != .canvas(.tide) ? 1 : 0
        for light in lights { values += rgba(light) }
        values += [Float](repeating: 0, count: 44 - values.count)
        for color in glow { values += rgba(color) }
        values += [Float](repeating: 0, count: 52 - values.count)
        return values
    }

    private static func rgba(_ c: RGBA) -> [Float] { [Float(c.red), Float(c.green), Float(c.blue), Float(c.alpha)] }
}
