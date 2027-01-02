import CoreGraphics
import DelosMedia
import Foundation
import SwiftUI

/// A picture drawn at less than half its size (Android `data/SmallPictures.kt`, `docs/DESIGN_SYSTEM.md`, "Small picture"). Drawing reads the four
/// pixels nearest to each point, so a picture made much smaller skips the rest and looks jagged; neither SwiftUI's `.medium` nor `.high`
/// interpolation helps (measured on Apple TV, iPhone and iPad, 2026-12-28). Such a picture is halved first, off the main thread, as often as it stays as
/// large as it is drawn; drawing the last half takes the rest of the way in one step that reads every pixel, also while a focused cover grows.
enum SmallPictures {
    struct Size: Hashable, Sendable {
        var width: Int, height: Int
    }

    /// The half, quarter, … of [width] x [height] pixels to draw them from in [box] (pixels), cropped to fill it or ([fit]) whole: the smallest that is
    /// still larger than it is drawn there. Nil when that is the picture itself, at half its size or more, where drawing reads every pixel.
    static func target(width: Int, height: Int, box: Size, fit: Bool = false) -> Size? {
        guard width > 0, height > 0, box.width > 0, box.height > 0 else { return nil }
        let x = Double(box.width) / Double(width), y = Double(box.height) / Double(height)
        let scale = fit ? min(x, y) : max(x, y)
        var w = width, h = height
        while Double(w / 2) > max(Double(width) * scale, 1), Double(h / 2) > max(Double(height) * scale, 1) { (w, h) = (w / 2, h / 2) }
        return w == width ? nil : Size(width: w, height: h)
    }

    /// [image] scaled to [target], which halving reaches, so every pixel counts; nil when there is no memory for it.
    static func halved(_ image: CGImage, _ target: Size) -> CGImage? {
        var out = image
        while out.width / 2 >= target.width, out.height / 2 >= target.height {
            guard let half = scaled(out, Size(width: out.width / 2, height: out.height / 2)) else { return nil }
            out = half
        }
        return out
    }

    /// One step: at half the size its filter reads each pixel once.
    private static func scaled(_ image: CGImage, _ size: Size) -> CGImage? {
        let own = image.colorSpace.flatMap { $0.model == .rgb && $0.supportsOutput ? $0 : nil }
        let info = CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue
        guard let space = own ?? CGColorSpace(name: CGColorSpace.sRGB),
              let context = CGContext(data: nil, width: size.width, height: size.height, bitsPerComponent: 8, bytesPerRow: 0, space: space, bitmapInfo: info)
        else { return nil }
        context.interpolationQuality = .low
        context.setBlendMode(.copy)
        context.draw(image, in: CGRect(x: 0, y: 0, width: size.width, height: size.height))
        return context.makeImage()
    }

    /// The sizes made of a picture: they live as long as it does, at most ``sizes`` of each.
    @MainActor private final class Made { var pictures: [(size: Size, image: CGImage)] = [] }
    @MainActor private static let made = NSMapTable<CGImage, Made>.weakToStrongObjects()
    static let sizes = 3

    @MainActor static func cached(_ image: CGImage, _ target: Size) -> CGImage? { made.object(forKey: image)?.pictures.first { $0.size == target }?.image }

    /// [image] at [target], made off the main thread once.
    @MainActor static func of(_ image: CGImage, _ target: Size) async -> CGImage? {
        if let known = cached(image, target) { return known }
        guard let small = await Task.detached(priority: .userInitiated, operation: { halved(image, target) }).value else { return nil }
        if let known = cached(image, target) { return known }
        let made = made.object(forKey: image) ?? Made()
        made.pictures.append((target, small))
        if made.pictures.count > sizes { made.pictures.removeFirst() }
        Self.made.setObject(made, forKey: image)
        return small
    }
}

/// [image] as a resizable picture that is smooth at every size (``SmallPictures``): itself from half its size on and until the halved one is there. It is
/// laid out as the picture itself (`scaledToFill`, `scaledToFit`).
struct SmallPicture: View {
    let image: CGImage
    /// Where it comes to rest (points), cropped to fill it or ([fit]) whole, where that is known: the halved picture made before is there from the first
    /// frame then. Never a size that animates. Nil: as it is laid out.
    var box: CGSize?
    var fit = false
    @State private var laid: CGSize?
    @State private var small: Shown?
    @Environment(\.displayScale) private var displayScale

    private struct Shown {
        let source: ObjectIdentifier
        let size: SmallPictures.Size
        let image: CGImage
    }

    private struct Key: Hashable {
        let source: ObjectIdentifier
        let target: SmallPictures.Size?
    }

    init(_ image: CGImage, box: CGSize? = nil, fit: Bool = false) {
        self.image = image
        self.box = box
        self.fit = fit
    }

    /// Pixels per point as the screen shows a picture. A 4K Apple TV draws the interface's texts and shapes at 1× (``TVInterfaceScale``), its pictures
    /// in all their pixels.
    private static func pixels(_ displayScale: Double) -> Double {
        #if os(tvOS)
        AppScene.screen.map { Double($0.nativeScale) } ?? displayScale
        #else
        displayScale
        #endif
    }

    private var target: SmallPictures.Size? { (box ?? laid).flatMap { Self.target(image, $0, fit: fit, displayScale: displayScale) } }

    private static func target(_ image: CGImage, _ size: CGSize, fit: Bool, displayScale: Double) -> SmallPictures.Size? {
        let scale = pixels(displayScale)
        // A rounding of the layout is no larger picture
        let pixels = SmallPictures.Size(width: Int((size.width * scale).rounded()), height: Int((size.height * scale).rounded()))
        return SmallPictures.target(width: image.width, height: image.height, box: pixels, fit: fit)
    }

    /// Makes what [image] is drawn from in [box]: it is smooth from the first frame then, also in a picture taken of it.
    static func prepare(_ image: CGImage, box: CGSize, displayScale: Double) async {
        guard let target = target(image, box, fit: false, displayScale: displayScale) else { return }
        _ = await SmallPictures.of(image, target)
    }

    var body: some View {
        let source = ObjectIdentifier(image), target = target
        let drawn = target.flatMap { target in
            small.flatMap { $0.source == source && $0.size == target ? $0.image : nil } ?? SmallPictures.cached(image, target)
        }
        Image(decorative: drawn ?? image, scale: 1)
            .resizable()
            .onGeometryChange(for: CGSize?.self) { [measures = box == nil] in measures ? $0.size : nil } action: { laid = $0 }
            .task(id: Key(source: source, target: target)) {
                guard let target, let made = await SmallPictures.of(image, target), !Task.isCancelled else { return }
                small = Shown(source: source, size: target, image: made)
            }
    }
}
