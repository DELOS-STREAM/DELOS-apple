import DelosInput
import SwiftUI

/// A TV remote's key in a hint (DELOS for Android `shell/ui/RemoteGlyphs.kt · RemoteCap`, owner 2026-12-01): a white disc like
/// the other cues, [size] stage pixels. OK is the centre key inside the ring of arrows (a dark ring with the four arrow tips,
/// the centre left white); Back an arrow pointing left; a colour key a smaller disc of its colour; Channel the letters CH over
/// or under its arrow; Menu and Play/Pause their symbols.
struct RemoteCap: View {
    let key: RemoteKey
    var size = GlyphLook.size
    @Environment(\.delosColors) private var colors
    @Environment(\.stage) private var stage

    /// The colour keys' own colours, as printed on remotes (Android `REMOTE_RED` …).
    static let red = RGBA(red: 0xE5 / 255.0, green: 0x48 / 255.0, blue: 0x4D / 255.0)
    static let green = RGBA(red: 0x30 / 255.0, green: 0xA4 / 255.0, blue: 0x6C / 255.0)
    static let yellow = RGBA(red: 0xF5 / 255.0, green: 0xC5 / 255.0, blue: 0x18 / 255.0)
    static let blue = RGBA(red: 0x3E / 255.0, green: 0x8B / 255.0, blue: 0xFF / 255.0)

    var body: some View {
        let side = stage.px(size)
        let k = size / GlyphLook.size
        ZStack {
            Circle().fill(colors.text.color)
            switch key {
            case .ok: OkMark(ink: colors.bg.color)
            case .red, .green, .yellow, .blue:
                Circle().fill(Self.color(key).color).frame(width: side * 0.52, height: side * 0.52)
            case .channelUp, .channelDown:
                VStack(spacing: 0) {
                    if key == .channelUp { arrow(k) }
                    Text(verbatim: "CH")
                        .font(DelosFonts.figtree(stage.px(11 * k), .heavy))
                        .foregroundStyle(colors.bg.color)
                    if key == .channelDown { arrow(k) }
                }
            case .back, .menu, .playPause:
                SymbolView(symbol: key == .back ? Symbols.arrowBack : key == .menu ? Symbols.menu : Symbols.resume,
                           size: 24 * k, color: colors.bg, filled: true)
            }
        }
        .frame(width: side, height: side)
        .accessibilityHidden(true)
    }

    private func arrow(_ k: Double) -> some View {
        SymbolView(symbol: key == .channelUp ? Symbols.expandLess : Symbols.expandMore, size: 12 * k, color: colors.bg, filled: true)
    }

    static func color(_ key: RemoteKey) -> RGBA {
        switch key {
        case .red: red
        case .green: green
        case .yellow: yellow
        default: blue
        }
    }

    /// The OK key: a dark ring at 56 % of the radius, stroked at 10 %, and four arrow tips at 80 % (Android's Canvas).
    private struct OkMark: View {
        let ink: Color

        var body: some View {
            Canvas { context, size in
                let r = min(size.width, size.height) / 2
                let c = CGPoint(x: size.width / 2, y: size.height / 2)
                let ring = Path(ellipseIn: CGRect(x: c.x - r * 0.56, y: c.y - r * 0.56, width: r * 1.12, height: r * 1.12))
                context.stroke(ring, with: .color(ink), lineWidth: r * 0.1)
                let tip = r * 0.14, reach = r * 0.8
                for (dx, dy) in [(0.0, -1.0), (1.0, 0.0), (0.0, 1.0), (-1.0, 0.0)] {
                    let apex = CGPoint(x: c.x + dx * reach, y: c.y + dy * reach)
                    let base = CGPoint(x: c.x + dx * (reach - tip * 1.2), y: c.y + dy * (reach - tip * 1.2))
                    var path = Path()
                    path.move(to: apex)
                    path.addLine(to: CGPoint(x: base.x - dy * tip, y: base.y + dx * tip))
                    path.addLine(to: CGPoint(x: base.x + dy * tip, y: base.y - dx * tip))
                    path.closeSubpath()
                    context.fill(path, with: .color(ink))
                }
            }
        }
    }
}
