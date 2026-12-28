import CoreGraphics
import SwiftUI

// Shadows that are drawn once (DELOS-apple#93). A `shadow` is a blur the render server makes again at every frame while the picture behind
// it moves (over a stream, over the animated background), one for each text and each plate: the stream menu's 43 were a quarter of its GPU
// time a frame. A still shadow is a texture that is only put there. Not for content that moves or changes its text often: drawing a
// texture anew waits for the GPU on the main thread.

enum StillShadowRoom {
    /// How far beyond its element a shadow is seen, in whole points (the element keeps its place on the pixels).
    static func points(radius: Double, y: Double) -> Double { (2.5 * radius + abs(y)).rounded(.up) }
}

extension View {
    /// This still text or shape with its shadow as one texture, drawn again when anything in it changes.
    func stillShadow(color: Color, radius: Double, y: Double) -> some View {
        // The texture is as large as the view: with room for the shadow, which the layout does not see
        let room = StillShadowRoom.points(radius: radius, y: y)
        return shadow(color: color, radius: radius, y: y).padding(room).drawingGroup().padding(-room)
    }

    /// The shadow of this view behind it, drawn again only for another [key] (what its shape comes from: the text, the size): its color may
    /// change and animate without a new shadow.
    func stillShadow<Key: Equatable>(key: Key, color: Color, radius: Double, y: Double) -> some View {
        background { StillContentShadow(key: key, color: color, radius: radius, y: y, content: self).equatable() }
    }
}

private struct StillContentShadow<Key: Equatable, Content: View>: View, @MainActor Equatable {
    let key: Key
    let color: Color
    let radius: Double
    let y: Double
    let content: Content

    static func == (a: Self, b: Self) -> Bool { a.key == b.key && a.color == b.color && a.radius == b.radius && a.y == b.y }

    var body: some View {
        Canvas { context, size in
            guard let symbol = context.resolveSymbol(id: 0) else { return }
            context.addFilter(.shadow(color: color, radius: radius, x: 0, y: y, options: .shadowOnly))
            context.draw(symbol, at: CGPoint(x: size.width / 2, y: size.height / 2))
        } symbols: {
            content.tag(0)
        }
        .padding(-StillShadowRoom.points(radius: radius, y: y))
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

/// The shadow of a rounded rectangle without the rectangle, for a surface that is glass itself: beside the glass, so the glass never has
/// to be drawn for its shadow. Under the shape only [under] of it is left, which the glass shows. All of the same measures share one picture.
struct StillShadow: View {
    /// Nil: a circle or a capsule.
    let corner: Double?
    let color: RGBA
    let radius: Double
    let y: Double
    var under = 0.0
    /// The shape that casts the shadow is this much larger on every side (CSS box-shadow's spread; negative: smaller).
    var spread = 0.0
    @Environment(\.displayScale) private var scale

    var body: some View {
        GeometryReader { proxy in
            let room = StillShadowRoom.points(radius: radius, y: y)
            let measures = StillShadowPicture.Measures(size: proxy.size, corner: corner, color: color, radius: radius, y: y, under: under,
                                                       scale: min(scale, 2), spread: spread)
            if let picture = StillShadowPicture.of(measures) {
                Image(decorative: picture, scale: 1).resizable()
                    .frame(width: proxy.size.width + 2 * room, height: proxy.size.height + 2 * room)
                    .offset(x: -room, y: -room)
            }
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

/// The soft shadow a small glass element (a circle, a pill) stands on at rest where the theme has one (``DelosColors/restShadow``): white glass
/// on a pale ground would be lost without it (`Focus.kt · restShadow`). CSS box-shadow 0 10 26 -18; it gives way to the ring and the glow while
/// [focused] and lies outside the shape only (glass is clear). None in the light look (``DelosColors/pillLine`` instead).
struct RestShadow: View {
    var focused = false
    @Environment(\.delosColors) private var colors
    @Environment(\.stage) private var stage
    @Environment(\.reducedMotion) private var reduced

    var body: some View {
        if colors.restShadow.alpha > 0, !LightLook.on {
            StillShadow(corner: nil, color: colors.restShadow.opacity(1), radius: stage.px(13), y: stage.px(10), spread: -stage.px(18))
                .opacity(focused ? 0 : colors.restShadow.alpha)
                .animation(reduced ? nil : Motion.out(Motion.focus), value: focused)
        }
    }
}

/// The pictures of ``StillShadow``, kept: a few measures exist at a time (a window that is resized makes others).
@MainActor
enum StillShadowPicture {
    struct Measures: Hashable {
        let size: CGSize
        let corner: Double?
        let color: RGBA
        let radius: Double
        let y: Double
        let under: Double
        let scale: Double
        var spread = 0.0

        /// The shape grown by [spread] in the picture, whose shadow has [room] around it.
        func path(room: Double, spread: Double) -> CGPath {
            let rect = CGRect(x: room * scale, y: room * scale, width: size.width * scale, height: size.height * scale)
                .insetBy(dx: -spread * scale, dy: -spread * scale)
            guard !rect.isNull, rect.width > 0, rect.height > 0 else { return CGPath(rect: .zero, transform: nil) }
            guard let corner else { return (rect.width == rect.height ? Circle().path(in: rect) : Capsule().path(in: rect)).cgPath }
            return RoundedRectangle(cornerRadius: max(corner + spread, 0) * scale, style: .continuous).path(in: rect).cgPath
        }
    }

    private static let limit = 24
    private static var kept: [Measures: CGImage] = [:]

    static func of(_ measures: Measures) -> CGImage? {
        if let picture = kept[measures] { return picture }
        guard let picture = draw(measures) else { return nil }
        if kept.count >= limit { kept.removeAll() }
        kept[measures] = picture
        return picture
    }

    static func draw(_ m: Measures) -> CGImage? {
        guard m.size.width > 0, m.size.height > 0 else { return nil }
        let room = StillShadowRoom.points(radius: m.radius, y: m.y)
        let width = (m.size.width + 2 * room) * m.scale, height = (m.size.height + 2 * room) * m.scale
        guard let context = CGContext(
            data: nil, width: Int(width.rounded(.up)), height: Int(height.rounded(.up)), bitsPerComponent: 8, bytesPerRow: 0,
            space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        let path = m.path(room: room, spread: 0)
        // Only the shadow: the shape itself lies beside the picture. Core Graphics' blur is twice the radius, its y runs up
        context.saveGState()
        context.setShadow(offset: CGSize(width: width, height: -m.y * m.scale), blur: 2 * m.radius * m.scale, color: m.color.cgColor)
        context.translateBy(x: -width, y: 0)
        context.addPath(m.path(room: room, spread: m.spread))
        context.setFillColor(gray: 0, alpha: 1)
        context.fillPath()
        context.restoreGState()
        context.setBlendMode(.destinationOut)
        context.addPath(path)
        context.setFillColor(gray: 0, alpha: 1 - m.under)
        context.fillPath()
        return context.makeImage()
    }
}

private extension RGBA {
    var cgColor: CGColor { CGColor(srgbRed: red, green: green, blue: blue, alpha: alpha) }
}
