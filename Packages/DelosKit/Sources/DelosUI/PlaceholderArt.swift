import CoreText
import SwiftUI

/// Procedural art for a game without artwork (`PlaceholderArt` of DELOS for Android, the prototype's `.art`): a dark
/// diagonal gradient of its two hues with two glows, its icon large and faint at the top right, and optionally its
/// title at the bottom left. Used as a cover and as the game background.
struct PlaceholderArt: View {
    /// The title's size where the cover is one picture in every pose (iPhone Duo, ``CoverTitle/whole(_:wide:)``); nil: ``titleSize`` there too.
    var whole: Double?
    /// The glyph's share of its size and place there, for a cover whose glyph is as large at every size elsewhere (the tutorial's).
    var wholeGlyph = 1.0
    let hue: Double
    let hue2: Double
    let icon: String
    /// The icon's size, its distance from the right edge (negative: overflowing) in stage pixels, and its top as a
    /// fraction of the height.
    var glyphSize = 320.0
    var glyphRight = -36.0
    var glyphTop = 0.24
    var glyphAlpha = 0.16
    /// Left out on a cover too small to read it (``CoverTitle/shown(_:)``).
    var title: String?
    var titleSize = 34.0
    var titleInset = 26.0
    var titleBottom = 26.0
    /// A small cover (a compact stage's): the title is set smaller, down to 0.4 of [titleSize], until its longest word fits
    /// a line, so no word is broken (`titleFit`).
    var titleFit = false
    /// The focused cover's "Game info" chip (``GameInfoHint``), centred on its lower edge: the title rises clear of it while it shows
    /// (``CoverChipClear``); nil on every other cover.
    var chip: CoverChip?
    @Environment(\.stage) private var stage
    @Environment(\.duo) private var duo
    /// The title's text as laid out (points): at the bottom-leading corner, inside its inset and bottom.
    @State private var laidTitle: CGSize?

    var body: some View {
        GeometryReader { proxy in
            let size = proxy.size, onePicture = duo != nil && duo?.pose != .tent, share = onePicture ? wholeGlyph : 1
            ZStack(alignment: .topLeading) {
                // linear-gradient(165deg, hsl(hue 58% 24%), hsl(hue2 50% 10%))
                Rectangle().fill(Self.cssLinear(165, size: size, [hsl(hue, 58, 24).color, hsl(hue2, 50, 10).color]))
                Rectangle().fill(Self.cssRadial(UnitPoint(x: 0.18, y: 0.92), size: size,
                                                [.init(color: hsl(hue, 85, 48, 0.9).color, location: 0), .init(color: hsl(hue, 85, 48, 0).color, location: 0.58)]))
                Rectangle().fill(Self.cssRadial(UnitPoint(x: 0.74, y: 0.22), size: size,
                                                [.init(color: hsl(hue2, 90, 66, 0.95).color, location: 0), .init(color: hsl(hue2, 90, 66, 0).color, location: 0.42)]))
                SymbolView(symbol: icon, size: glyphSize * share, color: RGBA(red: 1, green: 1, blue: 1, alpha: glyphAlpha), filled: true)
                    .fixedSize()
                    .frame(width: size.width, alignment: .trailing)
                    .offset(x: -stage.px(glyphRight * share), y: size.height * glyphTop)
                if let title, CoverTitle.shown(size.width / stage.scale) {
                    let full = stage.tpx(onePicture ? whole ?? titleSize : titleSize)
                    let fitted = titleFit
                        ? CoverTitle.fitSize(full, room: size.width - 2 * stage.px(titleInset), widest: PlaceholderTitle.widestWord(title, size: full))
                        : full
                    // Before it is laid out (a copy of the cover appears) as wide as its text
                    let laid = laidTitle?.width ?? min(DelosFonts.width(title, DelosFonts.unboundedFont(fitted, weight: 700)), size.width - 2 * stage.px(titleInset))
                    let lift = chip.flatMap { chip -> Double? in
                        guard chip.shown, chip.size.width > 0 else { return nil }
                        return CoverChipClear.lift(lines: [(stage.px(titleInset) + laid, stage.px(titleBottom))], chipLeft: (size.width - chip.size.width) / 2,
                                                   chipTop: stage.px(chip.bottom) + chip.size.height, gap: stage.px(CoverChipClear.gap))
                    } ?? 0
                    Text(title)
                        .font(DelosFonts.unbounded(fitted))
                        .foregroundStyle(.white)
                        .lineSpacing(0)
                        .textShadow(color: .black.opacity(0.45), radius: stage.px(12), y: stage.px(4))
                        .onGeometryChange(for: CGSize.self) { $0.size } action: { laidTitle = $0 }
                        .padding(.horizontal, stage.px(titleInset))
                        .padding(.bottom, stage.px(titleBottom))
                        .frame(width: size.width, height: size.height, alignment: .bottomLeading)
                        // The lift's own animation is not the title's, whose size comes at once in another pose
                        .transaction(value: size) { if duo != nil { $0.animation = nil } }
                        .modifier(ChipLift(lift: lift, turn: chip?.turn ?? CoverTurn()))
                        .animation(.timingCurve(0.25, 0.1, 0.25, 1, duration: Motion.fade / 1000), value: lift)
                }
            }
        }
        .clipped()
    }

    /// CSS linear-gradient(angle, …) over a box of [size].
    static func cssLinear(_ degrees: Double, size: CGSize, _ colors: [Color]) -> LinearGradient {
        let a = degrees * .pi / 180
        let dx = sin(a), dy = -cos(a)
        let half = (abs(size.width * dx) + abs(size.height * dy)) / 2
        func unit(_ sign: Double) -> UnitPoint {
            UnitPoint(x: size.width > 0 ? (size.width / 2 + sign * dx * half) / size.width : 0.5,
                      y: size.height > 0 ? (size.height / 2 + sign * dy * half) / size.height : 0.5)
        }
        return LinearGradient(colors: colors, startPoint: unit(-1), endPoint: unit(1))
    }

    /// CSS radial-gradient(circle at x y, …): the ray reaches the farthest corner.
    static func cssRadial(_ center: UnitPoint, size: CGSize, _ stops: [Gradient.Stop]) -> RadialGradient {
        let cx = center.x * size.width, cy = center.y * size.height
        let r = max(hypot(cx, cy), hypot(size.width - cx, cy), hypot(cx, size.height - cy), hypot(size.width - cx, size.height - cy))
        return RadialGradient(stops: stops, center: center, startRadius: 0, endRadius: max(r, 1))
    }
}

/// The "Game info" chip on a focused cover's lower edge as the cover's placeholder title sees it (`Art.kt · CoverChip`): its [size]
/// (points), its distance from the cover's lower edge ([bottom], stage px) and whether it shows.
struct CoverChip: Equatable {
    var size: CGSize
    var bottom: Double
    var shown: Bool
    /// The chip keeps its size while iPhone Duo's row is scaled, and the title its distance from it.
    var turn = CoverTurn()
}

/// A cover's placeholder title never runs under its "Game info" chip (2026-12-18; `Art.kt · CoverChipClear`, ported 1:1). Pure, measured
/// from the cover's left and lower edges: each of the title's [lines] is its right end and its lower edge's height over the cover's lower
/// edge. A line that reaches within [gap] of the chip's start ([chipLeft]) and lies lower than [gap] over the chip's top ([chipTop]) lifts
/// the whole title until it clears the chip; a title that ends before the chip stays where it is.
enum CoverChipClear {
    /// The air between the title and the chip (stage px).
    static let gap = 12.0

    static func lift(lines: [(right: Double, bottom: Double)], chipLeft: Double, chipTop: Double, gap: Double) -> Double {
        max(lines.filter { $0.right + gap > chipLeft }.map { chipTop + gap - $0.bottom }.max() ?? 0, 0)
    }
}

/// The longest word of a small cover's title, which ``CoverTitle/fitSize(_:room:widest:)`` fits to a line (`titleFit` of `PlaceholderArt`).
enum PlaceholderTitle {
    /// The width of the longest word of [title] set in Unbounded at [size] points on one line.
    static func widestWord(_ title: String, size: Double) -> Double {
        let font = CTFontCreateWithName("Unbounded" as CFString, size, nil)
        return title.split(separator: " ").map { word in
            let line = CTLineCreateWithAttributedString(NSAttributedString(string: String(word), attributes: [NSAttributedString.Key(kCTFontAttributeName as String): font]))
            return CTLineGetTypographicBounds(line, nil, nil, nil)
        }.max() ?? 0
    }
}
