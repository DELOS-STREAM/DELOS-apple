import SwiftUI

/// The "Veil", the PlayStation side's background in the light theme (`ps/PsVeil.kt`; owner, 2026-12-27): the dark side's picture on a pale
/// ground. The gradient, the two wandering glows and the two lines stand and move exactly as ``PlayStationBackground`` has them, but light is
/// mixed in instead of added, and each line is the white edge of a soft blue sheet that falls away under it. The light dust
/// (``PlayStationDustRenderer``) goes over it.
///
/// It is laid out in the backgrounds' 960 × 540 units; the widths of the lines are measured in pixels, so their edges are as sharp on every
/// screen. It answers to nothing on the screen: no focus, text or press changes it.
struct PlayStationVeil: View {
    /// How strong the two glows, a line and the soft shade along it are.
    static let glowBlueShare = 0.4, glowCyanShare = 0.36, lineShare = [0.5, 0.95], shade = 0.1
    /// The sheet under a line: its strength at the line and how far it reaches, in units.
    static let sheetShare = 0.54, sheetReach = 64.0
    /// The white upper edge: its strength and half its width, in units; the shade's spread and half the line's width.
    static let edge = 0.95, edgeHalf = 1.6, shadeSpread = 9.0, lineHalf = [0.7, 1.05]
    /// The lines come in over this share of the half width from the screen's sides.
    static let ends = 0.55

    static let top = hsl(208, 100, 98.5), bottom = hsl(213, 80, 92)
    static let glowBlue = hsl(212, 96, 80), glowCyan = hsl(195, 88, 82)
    /// The first line and its sheet are blue, the second gold and stronger.
    static let line = [hsl(210, 100, 46), RGBA(red: 0.74, green: 0.53, blue: 0.10)]
    static let sheet = [hsl(212, 94, 72), RGBA(red: 1, green: 0.87, blue: 0.6)]

    /// Seconds on the background's clock.
    let time: Double
    @Environment(\.displayScale) private var displayScale

    var body: some View {
        GeometryReader { proxy in
            Rectangle().fill(Self.top.color).colorEffect(shader(size: proxy.size))
        }
    }

    private func shader(size: CGSize) -> Shader {
        func color(_ rgba: RGBA) -> Shader.Argument { .float3(rgba.red, rgba.green, rgba.blue) }
        let point = max(min(size.width / 960, size.height / 540), 0.0001)
        return ShaderLibrary.bundle(.module).delosVeil(
            .float2(size.width / point, size.height / point), .float2(point, point * displayScale), .float(time),
            color(Self.top), color(Self.bottom), color(Self.glowBlue), color(Self.glowCyan),
            color(Self.line[0]), color(Self.line[1]), color(Self.sheet[0]), color(Self.sheet[1]),
            .float3(Self.glowBlueShare, Self.glowCyanShare, Self.shade),
            .float4(Self.sheetShare, Self.sheetReach, Self.edge, Self.ends),
            .float2(Self.edgeHalf, Self.shadeSpread),
            .float2(Self.lineShare[0], Self.lineHalf[0]), .float2(Self.lineShare[1], Self.lineHalf[1]))
    }
}
