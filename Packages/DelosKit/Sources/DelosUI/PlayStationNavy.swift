import Foundation

/// The PlayStation side's background in the dark theme (`ps/PsBackground.kt`): navy with two wandering glows and two slow lines of light, the first blue, the
/// second gold over a wide soft light. PlayStationNavy.metal draws it in 1920 × 1080 picture pixels.
enum PlayStationNavy {
    private static let gold = RGBA(red: 0.97, green: 0.77, blue: 0.38)
    private static let look = [
        lit(hsl(222, 82, 7)).vector(), lit(hsl(226, 88, 3)).vector(), lit(hsl(214, 100, 50), 0.24).vector(), lit(hsl(192, 90, 55), 0.16).vector(),
        lit(hsl(196, 85, 60), 0.1).vector(), lit(hsl(196, 85, 64), 0.62).vector(), lit(RGBA(red: 1, green: 0.68, blue: 0.3), 0.12).vector(),
        gold.vector(0.85), lit(RGBA(red: 0.97, green: 0.7, blue: 0.3)).vector()]

    /// Shows until the first picture is drawn.
    static let ground = lit(hsl(224, 85, 5))

    /// PlayStationNavy.metal's uniforms for [picture].
    static func uniforms(_ picture: PlayStationPicture) -> [SIMD4<Float>] {
        let width = Float(picture.width), height = Float(picture.height)
        return [SIMD4(width, height, Float(picture.scale), 0), picture.glows * SIMD4(width, height, width, height), picture.lines] + look
    }

    private static func lit(_ color: RGBA, _ strength: Double = 1) -> RGBA {
        let gain = -1.35 * 0.82 * strength
        return RGBA(red: 1 - exp(gain * color.red), green: 1 - exp(gain * color.green), blue: 1 - exp(gain * color.blue))
    }
}

extension RGBA {
    /// The color for a shader, straight, with [strength] in the place of its alpha.
    func vector(_ strength: Double = 1) -> SIMD4<Float> { SIMD4(Float(red), Float(green), Float(blue), Float(strength)) }
}
