import CoreGraphics
import CoreText
import DelosShelf
import Foundation
import ImageIO
import UniformTypeIdentifiers

/// The 16:9 card of a game in the Top Shelf (`TvProgramArt` of DELOS for Android, TvProgramArt.kt): the wide art the
/// library's first tile shows (a host utility's built-in art, else the SteamGridDB wide cover), whole, on a blur of its own
/// colors (wide covers are 920 × 430, wider than 16:9, and often carry the game's name at an edge); without one the library's
/// placeholder colors with the game's name and, when the PC sent one, its box art. A 960 × 540 JPEG.
enum TopShelfCard {
    static let width = 960
    static let height = 540
    private static let inset: CGFloat = 48
    /// The width the backdrop of ``widen(_:)`` is reduced to before it is drawn back up (`BLUR_WIDTH`).
    private static let blurWidth = 24
    /// Black at 40 % over the backdrop, so the image itself stands out (`BACKDROP_DIM` 0x66000000).
    private static let backdropDim: CGFloat = 0x66 / 255
    /// The widest the box art of a title card may be, as a share of the card (`POSTER_SHARE`).
    private static let posterShare: CGFloat = 0.4

    /// What a card can be drawn from: a host utility's built-in wide art, the SteamGridDB wide cover and the PC's box art.
    struct Sources: Sendable {
        var bundledWide: URL?
        var wide: Data?
        var poster: Data?
    }

    /// The card of the game [title] as a JPEG and where its picture came from (`TvProgramArt.render`). An image that cannot be
    /// decoded counts as missing, so the next source is tried. Nil only when the JPEG cannot be written.
    static func render(title: String, sources: Sources) -> (jpeg: Data, source: RecentGames.ArtSource)? {
        var source = RecentGames.artSource(bundled: sources.bundledWide != nil, hasWide: sources.wide != nil, hasPoster: sources.poster != nil)
        var card: CGImage?
        switch source {
        case .bundledWide: card = sources.bundledWide.flatMap { CGImageSourceCreateWithURL($0 as CFURL, nil) }.flatMap(decode).flatMap(widen)
        case .wide: card = sources.wide.flatMap { CGImageSourceCreateWithData($0 as CFData, nil) }.flatMap(decode).flatMap(widen)
        case .posterCard, .titleCard: break
        }
        if card == nil {
            let poster = sources.poster.flatMap { CGImageSourceCreateWithData($0 as CFData, nil) }.flatMap(decode)
            source = poster == nil ? .titleCard : .posterCard
            card = titleCard(title, poster: poster)
        }
        guard let card, let jpeg = encode(card) else { return nil }
        return (jpeg, source)
    }

    /// The first image of [source], no larger than twice the card's width (an animated cover gives its first frame).
    private static func decode(_ source: CGImageSource) -> CGImage? {
        CGImageSourceCreateThumbnailAtIndex(source, 0, [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: 2 * width,
        ] as CFDictionary)
    }

    private static func context(_ width: Int, _ height: Int) -> CGContext? {
        let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                                space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
        context?.interpolationQuality = .high
        return context
    }

    /// [image] whole, as large as the card allows, centered on the same image cropped to fill the card, blurred and dimmed, so
    /// the bands beside it carry its colors (`TvProgramArt.widen`).
    private static func widen(_ image: CGImage) -> CGImage? {
        guard let card = context(width, height) else { return nil }
        let full = CGRect(x: 0, y: 0, width: width, height: height)
        // Halving step by step averages the pixels; drawn back up with filtering, the tiny image is a soft blur
        var small = image
        while small.width / 2 >= blurWidth, small.height >= 2 {
            guard let half = context(small.width / 2, small.height / 2) else { break }
            half.draw(small, in: CGRect(x: 0, y: 0, width: half.width, height: half.height))
            guard let next = half.makeImage() else { break }
            small = next
        }
        let fill = max(CGFloat(width) / CGFloat(small.width), CGFloat(height) / CGFloat(small.height))
        let w = min(max(Int(CGFloat(width) / fill), 1), small.width)
        let h = min(max(Int(CGFloat(height) / fill), 1), small.height)
        if let crop = small.cropping(to: CGRect(x: (small.width - w) / 2, y: (small.height - h) / 2, width: w, height: h)) {
            card.draw(crop, in: full)
        }
        card.setFillColor(CGColor(gray: 0, alpha: backdropDim))
        card.fill(full)
        let fit = min(CGFloat(width) / CGFloat(image.width), CGFloat(height) / CGFloat(image.height))
        let fw = CGFloat(image.width) * fit, fh = CGFloat(image.height) * fit
        card.draw(image, in: CGRect(x: (CGFloat(width) - fw) / 2, y: (CGFloat(height) - fh) / 2, width: fw, height: fh))
        return card.makeImage()
    }

    /// The library's placeholder art (``PlaceholderArt``) with [title] and, at the right, [poster] (`TvProgramArt.titleCard`).
    /// Core Graphics draws with y up; the positions below are the Android card's, mirrored.
    private static func titleCard(_ title: String, poster: CGImage?) -> CGImage? {
        guard let card = context(width, height) else { return nil }
        let w = CGFloat(width), h = CGFloat(height)
        let hue = GameArt.placeholderHue(title)
        let hue2 = (hue + 35).truncatingRemainder(dividingBy: 360)
        // CSS linear-gradient(165deg, …): the gradient line through the center reaches the corners
        let a = 165 * Double.pi / 180
        let dx = CGFloat(sin(a)), dy = CGFloat(-cos(a))
        let half = (abs(w * dx) + abs(h * dy)) / 2
        if let gradient = gradient([hsl(hue, 58, 24), hsl(hue2, 50, 10)], [0, 1]) {
            card.drawLinearGradient(gradient, start: CGPoint(x: w / 2 - dx * half, y: h / 2 + dy * half),
                                    end: CGPoint(x: w / 2 + dx * half, y: h / 2 - dy * half),
                                    options: [.drawsBeforeStartLocation, .drawsAfterEndLocation])
        }
        glow(card, x: w * 0.18, y: h * (1 - 0.92), inner: hsl(hue, 85, 48, 0.9), outer: hsl(hue, 85, 48, 0), stop: 0.58)
        glow(card, x: w * 0.74, y: h * (1 - 0.22), inner: hsl(hue2, 90, 66, 0.95), outer: hsl(hue2, 90, 66, 0), stop: 0.42)

        var textRight = w - inset
        if let poster {
            // As tall as the card allows, at most ``posterShare`` of its width (a landscape box art leaves room for the name)
            let scale = min(w * posterShare / CGFloat(poster.width), (h - 2 * inset) / CGFloat(poster.height))
            let pw = CGFloat(poster.width) * scale, ph = CGFloat(poster.height) * scale
            let box = CGRect(x: w - inset - pw, y: (h - ph) / 2, width: pw, height: ph)
            card.saveGState()
            card.addPath(CGPath(roundedRect: box, cornerWidth: 16, cornerHeight: 16, transform: nil))
            card.clip()
            card.draw(poster, in: box)
            card.restoreGState()
            textRight = box.minX - inset
        }
        drawTitle(title, in: card, width: max(1, textRight - inset), size: poster == nil ? 64 : 52)
        return card.makeImage()
    }

    /// [title] in white Unbounded SemiBold, at most three lines (the last cut with an ellipsis), from the bottom left inset, with
    /// the placeholder's shadow (`setShadowLayer(20, 0, 4, 0x73000000)`).
    private static func drawTitle(_ title: String, in card: CGContext, width: CGFloat, size: CGFloat) {
        let font = unbounded(size)
        let white = CGColor(gray: 1, alpha: 1)
        let attributes: [NSAttributedString.Key: Any] = [.init(kCTFontAttributeName as String): font, .init(kCTForegroundColorAttributeName as String): white]
        let text = NSAttributedString(string: title, attributes: attributes)
        let setter = CTFramesetterCreateWithAttributedString(text)
        let frame = CTFramesetterCreateFrame(setter, CFRange(location: 0, length: 0),
                                             CGPath(rect: CGRect(x: 0, y: 0, width: width, height: 100_000), transform: nil), nil)
        var lines = (CTFrameGetLines(frame) as? [CTLine]) ?? []
        if lines.count > 3 {
            let start = CTLineGetStringRange(lines[2]).location
            let rest = CTLineCreateWithAttributedString(text.attributedSubstring(from: NSRange(location: start, length: text.length - start)))
            let token = CTLineCreateWithAttributedString(NSAttributedString(string: "…", attributes: attributes))
            lines = Array(lines[0..<2]) + [CTLineCreateTruncatedLine(rest, Double(width), .end, token) ?? rest]
        }
        let ascent = CTFontGetAscent(font), descent = CTFontGetDescent(font)
        let lineHeight = ascent + descent + CTFontGetLeading(font)
        card.saveGState()
        card.setShadow(offset: CGSize(width: 0, height: -4), blur: 20, color: CGColor(gray: 0, alpha: 0x73 / 255))
        for (index, line) in lines.enumerated() {
            card.textPosition = CGPoint(x: inset, y: inset + descent + CGFloat(lines.count - 1 - index) * lineHeight)
            CTLineDraw(line, card)
        }
        card.restoreGState()
    }

    /// Unbounded at its SemiBold weight, read from the bundled font file (the Top Shelf card is drawn without the fonts the
    /// interface registers).
    private static func unbounded(_ size: CGFloat) -> CTFont {
        guard let url = Bundle.module.url(forResource: "unbounded", withExtension: "ttf"),
              let descriptor = (CTFontManagerCreateFontDescriptorsFromURL(url as CFURL) as? [CTFontDescriptor])?.first else {
            return CTFontCreateWithName("Helvetica-Bold" as CFString, size, nil)
        }
        let semibold = CTFontDescriptorCreateCopyWithVariation(descriptor, NSNumber(value: 0x7767_6874), 600)
        return CTFontCreateWithFontDescriptor(semibold, size, nil)
    }

    /// A CSS radial-gradient(circle at [x] [y], [inner], [outer] at [stop]) reaching the farthest corner.
    private static func glow(_ card: CGContext, x: CGFloat, y: CGFloat, inner: RGBA, outer: RGBA, stop: CGFloat) {
        let w = CGFloat(card.width), h = CGFloat(card.height)
        let r = max(hypot(x, y), hypot(w - x, y), hypot(x, h - y), hypot(w - x, h - y))
        guard let gradient = gradient([inner, outer], [0, stop]) else { return }
        card.drawRadialGradient(gradient, startCenter: CGPoint(x: x, y: y), startRadius: 0, endCenter: CGPoint(x: x, y: y),
                                endRadius: r, options: [.drawsAfterEndLocation])
    }

    private static func gradient(_ colors: [RGBA], _ locations: [CGFloat]) -> CGGradient? {
        let space = CGColorSpace(name: CGColorSpace.sRGB)!
        let cgColors = colors.map { CGColor(colorSpace: space, components: [$0.red, $0.green, $0.blue, $0.alpha])! }
        return CGGradient(colorsSpace: space, colors: cgColors as CFArray, locations: locations)
    }

    /// [card] as a JPEG at quality 0.88 (`compress(JPEG, 88)`).
    private static func encode(_ card: CGImage) -> Data? {
        let data = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(data, UTType.jpeg.identifier as CFString, 1, nil) else { return nil }
        CGImageDestinationAddImage(destination, card, [kCGImageDestinationLossyCompressionQuality: 0.88] as CFDictionary)
        return CGImageDestinationFinalize(destination) ? data as Data : nil
    }
}
