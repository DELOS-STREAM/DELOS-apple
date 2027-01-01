import Foundation

/// The "Veil", the PlayStation side's background in the light theme (`ps/PsVeil.kt`; owner, 2026-12-27): the dark side's picture on a pale
/// ground. The gradient, the two wandering glows and the two lines stand and move exactly as ``PlayStationNavy`` has them, but light is
/// mixed in instead of added, and each line is the white edge of a soft blue sheet that falls away under it. The light dust
/// (``PlayStationDust``) goes over it.
///
/// It is laid out in the backgrounds' 960 × 540 units; the widths of the lines are measured in pixels, so their edges are as sharp on every
/// screen. It answers to nothing on the screen: no focus, text or press changes it.
enum PlayStationVeil {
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
    /// The shell's vignette over the veil and its dust.
    static let scrim = DelosColors.playStation(dark: false).scrim

    /// The colors and measures as PlayStationVeil.metal takes them after the moving part.
    private static let look = [
        top.vector(), bottom.vector(), glowBlue.vector(glowBlueShare), glowCyan.vector(glowCyanShare), line[0].vector(lineShare[0]), line[1].vector(lineShare[1]),
        sheet[0].vector(lineHalf[0]), sheet[1].vector(lineHalf[1]),
        SIMD4(Float(sheetShare), Float(sheetReach), Float(edge), Float(ends)), SIMD4(Float(shade), Float(edgeHalf), Float(shadeSpread), 0)]

    /// PlayStationVeil.metal's uniforms for [picture].
    static func uniforms(_ picture: PlayStationPicture) -> [SIMD4<Float>] {
        // A unit is two picture pixels
        let width = Float(picture.width / 2), height = Float(picture.height / 2)
        return [SIMD4(width, height, Float(picture.scale * 2), 0), picture.glows * SIMD4(width, height, width, height), picture.lines] + look
    }
}
