#if DELOS_XBOX_CLOUD
import CoreGraphics
import Foundation

/// A game's picture as it lies over the wave, made for the `dark` or the light theme and for `area` (`XboxCloudTint.kt`).
struct CloudTinted: Equatable {
    let image: CGImage
    let dark: Bool
    let area: HeroArea

    static func == (a: CloudTinted, b: CloudTinted) -> Bool { a.image === b.image && a.dark == b.dark && a.area == b.area }
}

/// The focused game in the background of the Game Pass library and its Game info (owner, 2026-12-29): its wide picture, softly blurred, in the wave's green
/// alone, faint over the wave. Everything is worked out once into a small picture; a frame only draws it.
enum XboxCloudTint {
    /// How strong the picture is over the wave.
    static let strength = 0.15
    /// Its blur, stage px, as the app background's own setting counts it (``HeroRender``).
    static let blur = 5
    private static let greenDark = SIMD3<Double>(0x6F, 0xC2, 0x1C) / 255, greenLight = SIMD3<Double>(0x4F, 0x9A, 0x12) / 255
    /// How far the picture gives way to the ground at the bottom and on the left, behind the texts.
    private static let fades = 0.6

    /// `source` prepared for a stage of `width` x `height` stage px; call off the main thread.
    static func prepare(_ source: CGImage, width: Double, height: Double, dark: Bool) -> CloudTinted? {
        let area = HeroArea.of(stageWidth: width, stageHeight: height)
        guard let drawn = HeroRender.render(source, blur: blur, area: area)?.image, var bitmap = Bitmap(width: drawn.width, height: drawn.height) else { return nil }
        bitmap.draw(drawn, in: CGRect(x: 0, y: 0, width: drawn.width, height: drawn.height))
        var pixels = bitmap.argb()
        tint(&pixels, drawn.width, drawn.height, area, width, height, HeroGeometry.layout(area, width: source.width, height: source.height), dark: dark)
        return image(pixels, drawn.width, drawn.height).map { CloudTinted(image: $0, dark: dark, area: area) }
    }

    /// Turns `pixels`, a picture over the whole `area` whose opacity is its diagonal fade, into the green one on a ground that adds nothing to the wave: black,
    /// which `screen` leaves alone, or white, which `multiply` does. Each pixel keeps its light. `layout`: under a wide picture's band lies its dark extension,
    /// which the light theme takes for a light one.
    static func tint(_ pixels: inout [UInt32], _ width: Int, _ height: Int, _ area: HeroArea, _ stageWidth: Double, _ stageHeight: Double, _ layout: HeroGeometry.Layout, dark: Bool) {
        let greens = (0..<256).map { shade(dark ? greenDark : greenLight, Double($0) / 255) }, ground = dark ? 0.0 : 1
        func unit(_ value: Double) -> Double { min(max(value, 0), 1) }
        for y in 0..<height {
            let at = (Double(y) + 0.5) / Double(height) * area.height
            let down = unit(((at - (area.height - stageHeight) / 2) / stageHeight - 0.42) / 0.58)
            let under = unit((at - layout.bottom + layout.fade) / max(layout.fade, 1))
            let lift = dark || !layout.extended ? 0 : HeroGeometry.extensionTintAmount * 0.93 * under * under * (3 - 2 * under)
            for x in 0..<width {
                let across = ((Double(x) + 0.5) / Double(width) * area.width - (area.width - stageWidth) / 2) / stageWidth
                let keep = (1 - fades * down) * (1 - fades * unit(1 - across / 0.38)), c = pixels[y * width + x]
                let light = min((Double(c >> 16 & 255) * 0.3 + Double(c >> 8 & 255) * 0.59 + Double(c & 255) * 0.11) / 255 + lift, 1)
                let green = greens[Int((unit(ground + (light - ground) * Double(c >> 24) / 255) * 255).rounded())], base = SIMD3<Double>(repeating: ground)
                let shown = ((base + (green - base) * keep) * 255).rounded(.toNearestOrAwayFromZero)
                pixels[y * width + x] = 255 << 24 | UInt32(shown.x) << 16 | UInt32(shown.y) << 8 | UInt32(shown.z)
            }
        }
    }

    /// `colour` as bright as `light`, as the `color` blend mode makes it: moved by the same amount in every part, then drawn back into the range towards that
    /// light.
    private static func shade(_ colour: SIMD3<Double>, _ light: Double) -> SIMD3<Double> {
        let moved = colour + (light - (colour.x * 0.3 + colour.y * 0.59 + colour.z * 0.11)), grey = SIMD3<Double>(repeating: light)
        let low = moved.min(), high = moved.max()
        var to = moved
        if low < 0 { to = grey + (to - grey) * light / (light - low) }
        if high > 1 { to = grey + (to - grey) * (1 - light) / (high - light) }
        return to.clamped(lowerBound: .zero, upperBound: .one)
    }

    private static func image(_ pixels: [UInt32], _ width: Int, _ height: Int) -> CGImage? {
        let data = pixels.withUnsafeBytes { Data($0) }
        guard let provider = CGDataProvider(data: data as CFData), let space = CGColorSpace(name: CGColorSpace.sRGB) else { return nil }
        return CGImage(width: width, height: height, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: width * 4, space: space,
                       bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.noneSkipFirst.rawValue).union(.byteOrder32Little), provider: provider, decode: nil,
                       shouldInterpolate: true, intent: .defaultIntent)
    }
}
#endif
