import Foundation

/// Text that stays legible over what lies under it (owner, 2026-12-21: the grey labels under the ratings and in the facts card read
/// poorly over a bright game background; Legibility.kt): a dim text color moves towards the strong one just as far as a contrast of
/// ``minContrast`` against the measured background needs (``HeroLuma``); over a dark background it stays as it is.
enum Legibility {
    /// WCAG 2's contrast for normal text (AA).
    static let minContrast = 4.5

    /// WCAG 2's contrast for a shape that carries meaning (an icon, a mark).
    static let minMark = 3.0

    /// WCAG 2's contrast ratio of two relative luminances.
    static func contrast(_ a: Double, _ b: Double) -> Double { (max(a, b) + 0.05) / (min(a, b) + 0.05) }

    /// The relative luminance of an sRGB color given as 0...1 channels.
    static func luminance(red: Double, green: Double, blue: Double) -> Double {
        func linear(_ c: Double) -> Double { c <= 0.04045 ? c / 12.92 : pow((c + 0.055) / 1.055, 2.4) }
        return 0.2126 * linear(red) + 0.7152 * linear(green) + 0.0722 * linear(blue)
    }

    static func luminance(_ color: RGBA) -> Double { luminance(red: color.red, green: color.green, blue: color.blue) }

    /// [dim] moved towards [strong] by the least share that reads at ``minContrast`` over a background of luminance [background];
    /// all the way to [strong] when even that does not reach it (then [strong] is the most legible it can be).
    static func toward(_ dim: RGBA, _ strong: RGBA, background: Double) -> RGBA {
        if contrast(luminance(dim), background) >= minContrast { return dim }
        if contrast(luminance(strong), background) < minContrast { return strong }
        func mix(_ t: Double) -> RGBA {
            RGBA(red: dim.red + (strong.red - dim.red) * t, green: dim.green + (strong.green - dim.green) * t,
                 blue: dim.blue + (strong.blue - dim.blue) * t, alpha: dim.alpha + (strong.alpha - dim.alpha) * t)
        }
        var low = 0.0, high = 1.0
        for _ in 0..<14 {
            let mid = (low + high) / 2
            if contrast(luminance(mix(mid)), background) >= minContrast { high = mid } else { low = mid }
        }
        return mix(high)
    }

    /// [text] made [lighter] (or darker) in its own hue and saturation until it reads over a background of luminance [background];
    /// itself where it already does (`Legibility.kt · lifted`).
    static func lifted(_ text: RGBA, background: Double, lighter: Bool) -> RGBA {
        if contrast(luminance(text), background) >= minContrast { return text }
        let (hue, saturation, lightness) = text.hslParts
        var l = lightness
        while l > 0, l < 100 {
            l = min(max(l + (lighter ? step : -step), 0), 100)
            let lifted = hsl(hue, saturation, l)
            if contrast(luminance(lifted), background) >= minContrast { return lifted }
        }
        return lighter ? .white : .black
    }

    /// What is written on a [fill]: the design's [ink] where it reads; else white or the dark ink of [hue], whichever stands out more,
    /// the dark one darkened as far as it needs. One of the two always reads: no fill is too close to both black and white
    /// (`Legibility.kt · inkOn`).
    static func inkOn(_ fill: RGBA, ink: RGBA, hue: Double) -> RGBA {
        let under = luminance(fill)
        if contrast(luminance(ink), under) >= minContrast { return ink }
        let dark = hsl(hue, 60, 12)
        if contrast(1, under) >= max(minContrast, contrast(luminance(dark), under)) { return .white }
        return lifted(dark, background: under, lighter: false)
    }

    /// A mark (a tick, a knob) that lies on all of [fills], a gradient's ends: the design's [ink] where it holds ``minMark`` on each,
    /// else white, the dark ink of [hue] or black, whichever does best (`Legibility.kt · markOn`).
    static func markOn(_ fills: [RGBA], ink: RGBA, hue: Double) -> RGBA {
        func worst(_ c: RGBA) -> Double { fills.map { contrast(luminance(c), luminance($0)) }.min() ?? 0 }
        return worst(ink) >= minMark ? ink : [.white, hsl(hue, 60, 12), .black].max { worst($0) < worst($1) } ?? ink
    }

    /// Large bold signs over a picture: under ``leaves`` the ink changes, from ``returns`` on it changes back.
    static let leaves = 2.8, returns = 3.6
    private static let inkSaturation = 34.0

    /// Whether the theme's ink [text] gives way to the other one (``otherInk(_:background:dark:)``) over a picture of luminance [background]. [other]: it has
    /// given way; a picture near the limit does not make it flicker.
    static func givesWay(_ text: RGBA, background: Double, other: Bool) -> Bool { contrast(luminance(text), background) < (other ? returns : leaves) }

    /// The ink opposite to the theme's over a picture whose mean color there is [picture], its luminance [background]: very dark (in a light theme very
    /// light) with a breath of the picture's own hue, never black, never colorful, and as far as it needs to read.
    static func otherInk(_ picture: RGBA, background: Double, dark: Bool) -> RGBA {
        let (hue, saturation, _) = picture.hslParts
        return lifted(hsl(hue, min(saturation, inkSaturation), dark ? 14 : 94), background: background, lighter: !dark)
    }

    /// [content], a tag's words, readable over [background]: itself where it reads, else lighter (in a light theme darker) in its own hue; where not even that
    /// reads, the opposite ink of its hue. [other]: it is that already, and stays so until the theme's side reads clearly (`Legibility.kt · readable`).
    static func readable(_ content: RGBA, background: Double, dark: Bool, other: Bool) -> (ink: RGBA, other: Bool) {
        // What white (in a light theme black) would hold: whether this side can read at all, with room to spare on the way back
        let own = contrast(dark ? 1 : 0, background), opposite = contrast(dark ? 0 : 1, background)
        if own >= minContrast, !other || own >= minContrast * 1.2 || opposite < minContrast {
            let whole = content.opacity(1), lift = lifted(whole, background: background, lighter: dark)
            return (lift == whole ? content : lift, false)
        }
        let (hue, saturation, _) = content.hslParts
        return (lifted(hsl(hue, min(saturation, 60), dark ? 16 : 92), background: background, lighter: !dark), true)
    }

    /// The lightness step of ``lifted(_:background:lighter:)``, percent: under what the eye tells apart.
    private static let step = 0.5
}

/// How bright a game background is where, as drawn (blurred and faded, before the theme color under it): a coarse grid of the
/// relative luminance times the coverage, of the coverage and of the color, ``columns`` × ``rows`` cells over the hero area (HeroBitmap.kt
/// `HeroLuma`). Text over the background reads it to stay legible (``Legibility``).
struct HeroLuma: Equatable, Sendable {
    let columns: Int
    let rows: Int
    private let premultiplied: [Double]
    private let alpha: [Double]
    /// Premultiplied.
    private let colors: [SIMD3<Double>]

    /// One cell per this many pixels each way.
    private static let cell = 12

    /// What it takes in memory.
    var bytes: Int { columns * rows * (2 * MemoryLayout<Double>.stride + MemoryLayout<SIMD3<Double>>.stride) }

    /// The grid of straight ARGB [pixels], [width] × [height].
    init(argb pixels: [UInt32], width: Int, height: Int) {
        columns = (width + Self.cell - 1) / Self.cell
        rows = (height + Self.cell - 1) / Self.cell
        var premultiplied = [Double](repeating: 0, count: columns * rows)
        var alpha = [Double](repeating: 0, count: columns * rows)
        var colors = [SIMD3<Double>](repeating: .zero, count: columns * rows)
        var counts = [Int](repeating: 0, count: columns * rows)
        for y in stride(from: 0, to: height, by: 2) {
            for x in stride(from: 0, to: width, by: 2) {
                let argb = pixels[y * width + x]
                let a = Double(argb >> 24 & 0xFF) / 255
                let cell = (y / Self.cell) * columns + x / Self.cell
                let color = SIMD3(Double(argb >> 16 & 0xFF), Double(argb >> 8 & 0xFF), Double(argb & 0xFF)) / 255
                premultiplied[cell] += a * Legibility.luminance(red: color.x, green: color.y, blue: color.z)
                colors[cell] += a * color
                alpha[cell] += a
                counts[cell] += 1
            }
        }
        for i in counts.indices where counts[i] > 0 {
            premultiplied[i] /= Double(counts[i])
            alpha[i] /= Double(counts[i])
            colors[i] /= Double(counts[i])
        }
        self.premultiplied = premultiplied
        self.alpha = alpha
        self.colors = colors
    }

    /// The luminance over the hero area's fractions [left]…[right] × [top]…[bottom] with [under] (the luminance of what lies under the
    /// background, the theme color) where the background does not cover it, at [opacity].
    func over(left: Double, top: Double, right: Double, bottom: Double, under: Double, opacity: Double) -> Double {
        var p = 0.0, a = 0.0, n = 0.0
        cells(left, top, right, bottom) { i in
            p += premultiplied[i]
            a += alpha[i]
            n += 1
        }
        let covered = p / n + (1 - a / n) * under
        return opacity * covered + (1 - opacity) * under
    }

    /// The color that shows there: the background at [opacity] over [under], the theme color.
    func seen(left: Double, top: Double, right: Double, bottom: Double, under: RGBA, opacity: Double) -> RGBA {
        var sum = SIMD3<Double>.zero, a = 0.0, n = 0.0
        cells(left, top, right, bottom) { i in
            a += alpha[i]
            sum += colors[i]
            n += 1
        }
        let mixed = (opacity * sum / n + (1 - opacity * a / n) * SIMD3(under.red, under.green, under.blue)).clamped(lowerBound: .zero, upperBound: .one)
        return RGBA(red: mixed.x, green: mixed.y, blue: mixed.z)
    }

    /// The background's own mean color there; nil where it does not cover anything.
    func color(left: Double, top: Double, right: Double, bottom: Double) -> RGBA? {
        var sum = SIMD3<Double>.zero, a = 0.0
        cells(left, top, right, bottom) { i in
            a += alpha[i]
            sum += colors[i]
        }
        guard a > 0 else { return nil }
        sum = (sum / a).clamped(lowerBound: .zero, upperBound: .one)
        return RGBA(red: sum.x, green: sum.y, blue: sum.z)
    }

    private func cells(_ left: Double, _ top: Double, _ right: Double, _ bottom: Double, each: (Int) -> Void) {
        let c0 = min(max(Int(left * Double(columns)), 0), columns - 1), c1 = min(max(Int(right * Double(columns)), c0 + 1), columns)
        let r0 = min(max(Int(top * Double(rows)), 0), rows - 1), r1 = min(max(Int(bottom * Double(rows)), r0 + 1), rows)
        for r in r0..<r1 { for c in c0..<c1 { each(r * columns + c) } }
    }
}
