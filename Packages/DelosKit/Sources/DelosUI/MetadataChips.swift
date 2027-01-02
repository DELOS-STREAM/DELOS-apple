import DelosData
import SwiftUI

/// The shape and size of every info pill (`Pill` of DELOS for Android): the [entries] (icon and label each) in one
/// capsule, set apart by a thin bar in the text color; [fill] lies over the glass, [border] is its 1 px outline.
struct InfoPill: View {
    struct Entry {
        let icon: String
        let label: String
    }

    let entries: [Entry]
    let text: RGBA
    let icon: RGBA
    var fill: RGBA?
    let border: RGBA
    @Environment(\.delosColors) private var colors
    @Environment(\.stage) private var stage

    var body: some View {
        TagInk(words: text, rim: border, glass: colors.surface, fill: fill) { ink, rim in
            HStack(spacing: 0) {
                ForEach(Array(entries.enumerated()), id: \.offset) { index, entry in
                    if index > 0 {
                        Capsule().fill(ink.opacity(0.55).color)
                            .frame(width: stage.px(1.5), height: stage.px(18))
                            .padding(.horizontal, stage.px(12))
                    }
                    HStack(spacing: stage.px(8)) {
                        SymbolView(symbol: entry.icon, size: 23, color: icon == text || ink != text ? ink : icon)
                        Text(entry.label)
                            .font(DelosFonts.figtree(stage.tpx(20)))
                            .foregroundStyle(ink.color)
                            .lineLimit(1)
                    }
                }
            }
            .padding(.horizontal, stage.px(16))
            .padding(.vertical, stage.px(6))
            .background {
                GlassShape(Capsule(), tint: colors.surface, role: .badge)
                    .overlay { if let fill { Capsule().fill(fill.color) } }
                    .overlay(Capsule().strokeBorder(rim.color, lineWidth: stage.px(1)))
            }
        }
    }
}

/// The colors of a genre or theme pill: a soft tint of one hue, its text and icon a light shade of it.
struct TagTint: Equatable {
    let fill: RGBA
    let border: RGBA
    let content: RGBA

    /// The genre pill's recipe: the row's accent.
    static func genre(hue: Double, saturation: Double, dark: Bool) -> TagTint {
        let s = min(max(saturation, 20), 95)
        return dark
            ? TagTint(fill: hsl(hue, s, 34, 0.35), border: hsl(hue, s, 55, 0.55), content: hsl(hue, s, 85))
            : TagTint(fill: hsl(hue, s, 50, 0.2), border: hsl(hue, s, 40, 0.5), content: hsl(hue, s, 24))
    }

    /// The theme pill's recipe: the same in the game's second color, but fainter, so the genre stays the accent.
    static func theme(hue: Double, saturation: Double, dark: Bool) -> TagTint {
        let s = min(max(saturation, 20), 95)
        return dark
            ? TagTint(fill: hsl(hue, s, 30, 0.16), border: hsl(hue, s, 55, 0.45), content: hsl(hue, s, 80, 0.9))
            : TagTint(fill: hsl(hue, s, 50, 0.14), border: hsl(hue, s, 40, 0.45), content: hsl(hue, s, 26, 0.92))
    }

    /// How far the theme's hue lies from the genre's when the game has no second color.
    static let themeHueShift = 40.0
}

/// The game's genres (one or two, in one pill), filled with a tint of the game's main color (the accent's while the
/// game's colors are off or unknown), so it is the row's accent.
struct GenrePill: View {
    let genres: [GameGenre]
    let gameColors: GameColors?
    @Environment(\.delosColors) private var colors

    var body: some View {
        let hue = gameColors?.hues.first ?? colors.accentHue
        // How vivid the game's color is (1 = as the palette's) sets the pill's saturation; the accent's is 1
        let vividness = gameColors?.saturations.first ?? 1
        let tint = TagTint.genre(hue: hue, saturation: vividness * 80, dark: colors.dark)
        InfoPill(entries: genres.map { .init(icon: TagLook.genreIcon($0.id), label: TagLook.genreName($0)) },
                 text: tint.content, icon: tint.content, fill: tint.fill, border: tint.border)
    }
}

/// The game's themes (one or two, in one pill), tinted with the game's second cover color (its main color shifted along
/// the hue wheel when it has only one, the palette's accent color while the colors are off or unknown).
struct ThemePill: View {
    let themes: [GameGenre]
    let gameColors: GameColors?
    @Environment(\.delosColors) private var colors

    var body: some View {
        let hues = gameColors?.hues ?? []
        let hue = hues.count > 1 ? hues[1] : hues.first.map { $0 + TagTint.themeHueShift } ?? colors.accent3Hue
        let saturations = gameColors?.saturations ?? []
        let vividness = saturations.count > 1 ? saturations[1] : saturations.first ?? 1
        let tint = TagTint.theme(hue: hue, saturation: vividness * 80 * 0.7, dark: colors.dark)
        InfoPill(entries: themes.map { .init(icon: TagLook.themeIcon($0.id), label: TagLook.themeName($0)) },
                 text: tint.content, icon: tint.content, fill: tint.fill, border: tint.border)
    }
}

/// The native HDR badge (`NativeHdrChip`): cyan to indigo to fuchsia under a light scrim, with a soft glow.
struct NativeHDRChip: View {
    @Environment(\.stage) private var stage

    var body: some View {
        let indigo = Color(.sRGB, red: 0x63 / 255, green: 0x66 / 255, blue: 0xF1 / 255)
        HStack(spacing: stage.px(8)) {
            SymbolView(symbol: Symbols.hdrOn, size: 23, color: RGBA(red: 1, green: 1, blue: 1))
            Text("HDR")
                .font(DelosFonts.figtree(stage.tpx(20)))
                .foregroundStyle(.white)
        }
        .padding(.horizontal, stage.px(16))
        .padding(.vertical, stage.px(6))
        .background {
            Capsule()
                .fill(LinearGradient(
                    colors: [Color(.sRGB, red: 0x22 / 255, green: 0xD3 / 255, blue: 0xEE / 255), indigo,
                             Color(.sRGB, red: 0xD9 / 255, green: 0x46 / 255, blue: 0xEF / 255)],
                    startPoint: .topLeading, endPoint: .bottomTrailing))
                .overlay(Capsule().fill(Color.black.opacity(0.12)))
                .overlay(Capsule().strokeBorder(Color.white.opacity(0.35), lineWidth: stage.px(1)))
                .softShadow(color: indigo.opacity(0.35), radius: stage.px(8))
        }
        .accessibilityElement(children: .combine)
    }
}

/// The badges of the info row in one line: the facts, a thin divider, the tag pills; 12 px apart, the divider 16 px
/// from each side. When they do not fit in the room they scroll back and forth in it, the edge with badges behind it
/// fading (the fade glides with them). The bounce is a function of the ambient clock (``BadgeBounce``), not an endless
/// SwiftUI animation: that one moved the strip's layout at the display's full rate and remade every badge, its text and
/// its glass on every refresh (a 144 Hz TV: ~12,000 text updates a second at rest; DELOS-apple#102). It bounces in a graph of its own
/// (``OwnGraph``), but for iPhone Duo's, whose badges travel between the poses.
struct BadgeStrip<Facts: View, Tags: View>: View {
    let hasFacts: Bool
    let hasTags: Bool
    @ViewBuilder let facts: () -> Facts
    @ViewBuilder let tags: () -> Tags
    @Environment(\.duo) private var duo

    var body: some View {
        if duo == nil { OwnGraph { strip } } else { strip }
    }

    private var strip: some View { BouncingBadges(hasFacts: hasFacts, hasTags: hasTags, facts: facts, tags: tags) }
}

private struct BouncingBadges<Facts: View, Tags: View>: View {
    let hasFacts: Bool
    let hasTags: Bool
    @ViewBuilder let facts: () -> Facts
    @ViewBuilder let tags: () -> Tags
    @Environment(\.delosColors) private var colors
    @Environment(\.stage) private var stage
    @Environment(\.reducedMotion) private var reduceMotion
    @State private var content = 0.0
    @State private var room = 0.0

    private var overflow: Double { max(content - room, 0) }

    var body: some View {
        HStack(spacing: stage.px(12)) {
            facts()
            if hasTags {
                // Clearly visible but light: a short rounded bar in the dim text color
                if hasFacts {
                    Capsule().fill(colors.text3.opacity(0.55).color)
                        .frame(width: stage.px(2), height: stage.px(28))
                        .padding(.horizontal, stage.px(4))
                }
                tags()
            }
        }
        .fixedSize()
        .onGeometryChange(for: Double.self) { $0.size.width } action: { content = $0 }
        .modifier(BadgeBounce(overflow: overflow, moving: overflow > 0 && !reduceMotion) { room = $0 })
    }
}

/// The bounce of an overflowing ``BadgeStrip`` (MarqueeMotion.bounceOffset, MarqueeText.kt:53-68): still 0.7 s, linear to the
/// end at 56 stage px/s, a 0.9 s pause, back at the same speed, a 0.9 s pause, and again
/// (``SettingsReadingMotion/bounceOffset(elapsed:travel:speed:)``). Each tick of the ambient clock moves the badges by a geometry
/// effect and the fade with them; the badges themselves are this modifier's content, so a tick neither lays them out nor
/// remakes their text and glass. Still with reduced motion or when they fit; a new overflow starts over.
private struct BadgeBounce: ViewModifier {
    /// Points the badges are wider than their room.
    let overflow: Double
    let moving: Bool
    /// The room's width (points), as laid out.
    let onRoom: (Double) -> Void
    @Environment(\.stage) private var stage
    @Environment(\.covered) private var asleep
    @State private var started = Date.now

    func body(content: Content) -> some View {
        TimelineView(.ambient(paused: !moving || asleep)) { clock in
            let shift = moving
                ? SettingsReadingMotion.bounceOffset(elapsed: clock.date.timeIntervalSince(started), travel: overflow,
                                                     speed: Double(stage.px(SettingsReadingMotion.speed)))
                : 0
            content
                .offset(x: -shift)
                .modifier(DuoStripReturn(run: .init(started: started, overflow: overflow)))
                // minWidth 0: without it the frame's minimum is the fixed-size badges' own width, so the strip grew to them,
                // measured no overflow and ran to the screen's edge without its fade or its motion (owner's iPhone, Home
                // variant B, 2026-12-16)
                .frame(minWidth: 0, maxWidth: .infinity, alignment: .leading)
                .onGeometryChange(for: Double.self) { $0.size.width } action: { onRoom($0) }
                // MarqueeContent's fade (FADE_START 28, FADE_END 36), cut at the strip's own ends like its `clipToBounds`;
                // its badges' glass is the flat tint there (EdgeFadeMask)
                .modifier(EdgeFadeMask(
                    hiddenStart: shift, hiddenEnd: max(overflow - shift, 0), axis: .horizontal,
                    start: FadeEdge(solid: stage.px(28)), end: FadeEdge(solid: stage.px(36)), outset: stage.px(40)))
        }
        .onChange(of: moving, initial: true) { _, _ in started = .now }
        .onChange(of: overflow) { _, _ in started = .now }
        .onScreenCovered { if !$0 { started = .now } }
    }
}
