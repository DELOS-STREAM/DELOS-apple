import CoreText
import SwiftUI
import Synchronization

/// The look of the on-screen controls in the DELOS style (`OscStyle` of DELOS for Android): thin light outlines over a faint
/// dark glass, labels in Figtree capitals, and the main colour of the stream's side filling whatever is pressed (with its contrasting
/// colour for the label). Everything is drawn in pixels of the panel; [stroke] is one point (Android's one dp) in pixels.
struct OscStyle {
    /// The main colour and the colour on it, of what lies over the stream's video (``SwiftUI/View/overVideoColors()``): the platform's own in a console's
    /// stream, the profile's in a PC's.
    let accent: RGBA
    let onAccent: RGBA
    let stroke: CGFloat

    init(colors: DelosColors, stroke: CGFloat) {
        accent = colors.accent
        onAccent = colors.onAccent
        self.stroke = stroke
    }

    static let glass = RGBA(red: 0x0B / 255, green: 0x12 / 255, blue: 0x20 / 255)
    static let glassAlpha = 0.34
    static let lineAlpha = 0.72
    static let white = RGBA(red: 1, green: 1, blue: 1)

    /// Whatever is pressed shows clearly, however transparent the controls are set.
    static func pressedAlpha(_ opacity: Double) -> Double { max(opacity, 0.92) }

    private static func c(_ rgba: RGBA, _ alpha: Double) -> Color { rgba.opacity(min(max(alpha, 0), 1)).color }

    /// A button: a circle when it is about square (face buttons, L3 / R3), else a pill. Pressed: filled with the main colour, with a soft halo.
    func button(_ g: inout GraphicsContext, width: CGFloat, height: CGFloat, label: String?, pressed: Bool, opacity: Double) {
        let s = stroke
        let rect = CGRect(x: s, y: s, width: width - 2 * s, height: height - 2 * s)
        let round = abs(width - height) < max(width, height) * 0.15
        let radius = round ? min(rect.width, rect.height) / 2 : rect.height / 2
        let shape = Path(roundedRect: rect, cornerRadius: max(0, radius))
        if pressed { g.stroke(shape, with: .color(Self.c(accent, 0.28 * opacity)), lineWidth: s * 3) }
        g.fill(shape, with: .color(pressed ? Self.c(accent, Self.pressedAlpha(opacity)) : Self.c(Self.glass, Self.glassAlpha * opacity)))
        g.stroke(shape, with: .color(pressed ? Self.c(accent, Self.pressedAlpha(opacity)) : Self.c(Self.white, Self.lineAlpha * opacity)), lineWidth: s)
        guard let label, !label.isEmpty else { return }
        if let glyph = Self.glyph(label) {
            // The icon fitted inside: on a round button about the size of its letters, in a pill about half of its height
            let target = round ? min(rect.width, rect.height) * 0.36 : rect.height * 0.56
            let k = min(target / max(glyph.bounds.height, 0.001), (round ? target : rect.width * 0.7) / max(glyph.bounds.width, 0.001))
            let place = CGAffineTransform(translationX: rect.midX, y: rect.midY).scaledBy(x: k, y: -k)
                .translatedBy(x: -glyph.bounds.midX, y: -glyph.bounds.midY)
            g.fill(glyph.path.applying(place), with: .color(pressed ? Self.c(onAccent, Self.pressedAlpha(opacity)) : Self.c(Self.white, 0.92 * opacity)))
            return
        }
        // Letters about a third of a circle; longer labels smaller, fitted to the pill's width
        var size = round || label.count <= 2 ? min(rect.width, rect.height) * 0.32 : rect.height * 0.26
        let color = pressed ? Self.c(onAccent, Self.pressedAlpha(opacity)) : Self.c(Self.white, 0.92 * opacity)
        func text(_ size: CGFloat) -> GraphicsContext.ResolvedText {
            g.resolve(Text(label).font(DelosFonts.figtree(max(size, 1), .semibold)).foregroundStyle(color))
        }
        let measured = text(size).measure(in: CGSize(width: CGFloat.infinity, height: .infinity)).width
        let fit = rect.width * 0.64
        if measured > fit { size *= fit / measured }
        g.draw(text(size), at: CGPoint(x: rect.midX, y: rect.midY), anchor: .center)
    }

    /// The outline of [label] when it is one icon of the icon font (a private-use character), in a font of one point.
    private static func glyph(_ label: String) -> (path: Path, bounds: CGRect)? {
        guard label.count == 1, let scalar = label.unicodeScalars.first, (0xE000...0xF8FF).contains(scalar.value) else { return nil }
        if let known = glyphs.withLock({ $0[label] }) { return known }
        let font = CTFontCreateWithName("Phosphor" as CFString, 1, nil)
        var character = UniChar(scalar.value), glyph = CGGlyph()
        guard CTFontGetGlyphsForCharacters(font, &character, &glyph, 1), let outline = CTFontCreatePathForGlyph(font, glyph, nil) else { return nil }
        let made = (path: Path(outline), bounds: outline.boundingBoxOfPath)
        glyphs.withLock { $0[label] = made }
        return made
    }

    private static let glyphs = Mutex<[String: (path: Path, bounds: CGRect)]>([:])

    /// The arrow of a round direction button of [radius], pointing to ([dx], [dy]); the drawing starts at the button's corner.
    func arrow(_ g: inout GraphicsContext, radius: CGFloat, dx: CGFloat, dy: CGFloat, pressed: Bool, opacity: Double) {
        let tip = radius * 0.42, back = radius * 0.26
        var path = Path()
        path.move(to: CGPoint(x: radius + dx * tip, y: radius + dy * tip))
        path.addLine(to: CGPoint(x: radius - dx * back - dy * tip, y: radius - dy * back - dx * tip))
        path.addLine(to: CGPoint(x: radius - dx * back + dy * tip, y: radius - dy * back + dx * tip))
        path.closeSubpath()
        g.fill(path, with: .color(pressed ? Self.c(onAccent, Self.pressedAlpha(opacity)) : Self.c(Self.white, 0.85 * opacity)))
    }

    /// The ring around a round button that stays down by itself (DELOS Geranos).
    func latch(_ g: inout GraphicsContext, center: CGPoint, radius: CGFloat, opacity: Double) {
        let r = radius + stroke * 4
        g.stroke(Path(ellipseIn: CGRect(x: center.x - r, y: center.y - r, width: 2 * r, height: 2 * r)),
                 with: .color(Self.c(accent, Self.pressedAlpha(opacity))), lineWidth: stroke * 2)
    }

    /// An analog stick: a thin ring for its reach and the knob, which takes the main colour while the stick is held ([active]).
    func stick(_ g: inout GraphicsContext, center: CGPoint, outer: CGFloat, knob: CGPoint, knobRadius: CGFloat, active: Bool, opacity: Double) {
        let s = stroke
        func circle(_ p: CGPoint, _ r: CGFloat) -> Path { Path(ellipseIn: CGRect(x: p.x - r, y: p.y - r, width: 2 * r, height: 2 * r)) }
        let ring = circle(center, max(0, outer - s))
        g.fill(ring, with: .color(Self.c(Self.glass, Self.glassAlpha * 0.8 * opacity)))
        g.stroke(ring, with: .color(Self.c(Self.white, Self.lineAlpha * opacity)), lineWidth: s)
        let k = circle(knob, max(0, knobRadius))
        if active { g.stroke(k, with: .color(Self.c(accent, 0.28 * opacity)), lineWidth: s * 3) }
        g.fill(k, with: .color(active ? Self.c(accent, Self.pressedAlpha(opacity)) : Self.c(Self.glass, 0.5 * opacity)))
        g.stroke(k, with: .color(active ? Self.c(accent, Self.pressedAlpha(opacity)) : Self.c(Self.white, 0.85 * opacity)), lineWidth: s)
    }
}
