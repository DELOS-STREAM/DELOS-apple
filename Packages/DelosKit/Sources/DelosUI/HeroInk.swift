import SwiftUI

extension EnvironmentValues {
    /// The game background is shown right behind this view, without glass between them (the status bar on Home).
    @Entry var standsOnHero = false
    /// The tags here lie on the game background with only their own glass between; nil: on something else.
    @Entry var tagGround: TagGround? = nil
}

/// What lies over the game background where the tags are.
enum TagGround {
    case home
    /// The overview's shades too.
    case overview
}

/// Which ink stands over the picture, kept while the next picture is measured; a game without one has nothing to be judged by.
private final class InkChoice {
    var other = false
    var ink: RGBA?
    /// The words of a tag it was made for.
    var words: RGBA?
}

/// Colors for signs that stand on the game background itself, in the stage's rectangle [place] (stage px): where the theme's text would melt into the picture
/// there, texts and icons take the opposite ink in the picture's own hue (``Legibility/otherInk(_:background:dark:)``; owner, 2026-12-30), and glide between
/// the two as the picture changes (`HeroInk.kt · overHero`).
struct HeroInk: ViewModifier {
    let place: CGRect
    @Environment(HomeArt.self) private var art: HomeArt?
    @Environment(\.standsOnHero) private var stands
    @Environment(\.heroLook) private var look
    @Environment(\.stage) private var stage
    @Environment(\.delosColors) private var colors
    @Environment(\.reducedMotion) private var reduced
    @State private var choice = InkChoice()

    /// As long as one game background takes to give way to the next, about.
    static let glide = 0.6
    static func ease(_ seconds: Double) -> Animation { .timingCurve(0.25, 0.1, 0.25, 1, duration: seconds) }

    func body(content: Content) -> some View {
        let _ = BodyCount.note("ink \(art?.hero?.id ?? "")")
        let ink = ink
        content
            .modifier(InkGlide(ink: ink, colors: colors))
            .animation(reduced || LightLook.on ? nil : Self.ease(Self.glide), value: ink)
    }

    private var ink: RGBA {
        guard stands, let look, art?.hero?.image != nil else {
            choice.other = false
            return colors.text
        }
        if let luma = art?.heroLuma {
            let at = HeroArea.fractions(of: place, stage: stage)
            // Under Game info's scrolled page its copy of the picture hides what lies below, whole and darkened
            let deep = art?.heroDeep == true
            let behind = luma.over(left: at.minX, top: at.minY, right: at.maxX, bottom: at.maxY, under: Legibility.luminance(colors.bg), opacity: deep ? 1 : look.opacity)
                * (deep ? OverviewMotion.deepLight : 1)
            choice.other = Legibility.givesWay(colors.text, background: behind, other: choice.other)
            if choice.other { choice.ink = luma.color(left: at.minX, top: at.minY, right: at.maxX, bottom: at.maxY).map { Legibility.otherInk($0, background: behind, dark: colors.dark) } }
        }
        return choice.other ? choice.ink ?? colors.text : colors.text
    }
}

/// The colors with their texts in [ink] on its way.
private struct InkGlide: ViewModifier, Animatable {
    nonisolated var ink: RGBA
    let colors: DelosColors

    nonisolated var animatableData: AnimatablePair<Double, AnimatablePair<Double, Double>> {
        get { .init(ink.red, .init(ink.green, ink.blue)) }
        set { (ink.red, ink.green, ink.blue) = (newValue.first, newValue.second.first, newValue.second.second) }
    }

    func body(content: Content) -> some View {
        var over = colors
        if ink != colors.text { (over.text, over.text2, over.text3) = (ink, ink, ink) }
        return content.environment(\.delosColors, over)
    }
}

/// A tag on the game background (``TagGround``): its [words] as far as they have to change to read there (``Legibility/readable(_:background:dark:other:)``;
/// owner, 2026-12-30), measured against what the pill shows, the picture through its glass under its colors. Where they turned to the opposite ink the [rim]
/// turns with them, a quiet line of the same ink. Elsewhere, on Apple TV (its tags are plates) and until the picture is measured both are the look's own
/// (`HeroInk.kt · rememberTagInk`, `tagRim`).
struct TagInk<Content: View>: View {
    let words, rim: RGBA
    /// The tint and the share of its ``GlassShape``, and the tag's own color over that.
    let glass: RGBA
    var share: Double?
    var fill: RGBA?
    @ViewBuilder let content: (_ ink: RGBA, _ rim: RGBA) -> Content
    @Environment(HomeArt.self) private var art: HomeArt?
    @Environment(\.tagGround) private var ground
    @Environment(\.glassFlat) private var flat
    @Environment(\.heroLook) private var look
    @Environment(\.stage) private var stage
    @Environment(\.duo) private var duo
    @Environment(\.delosColors) private var colors
    @Environment(\.reducedMotion) private var reduced
    @State private var choice = InkChoice()
    /// Where the pill is in the window in ``step``s: a row that scrolls by itself asks again a few times on its way, not in every frame.
    @State private var place: CGRect?

    private static var step: Double { 48 }
    /// The rim's share of the ink once that has turned.
    private static var turnedRim: Double { 0.32 }

    var body: some View {
        if ground == nil || LightLook.on {
            content(words, rim)
        } else {
            let ink = ink, line = choice.other ? ink.opacity(Self.turnedRim) : rim, still = reduced
            ColorGlide(color: ink) { ink in
                ColorGlide(color: line) { content(ink, $0) }
                    .animation(still ? nil : HeroInk.ease(HeroInk.glide / 2), value: line)
            }
            .animation(still ? nil : HeroInk.ease(HeroInk.glide), value: ink)
            .onGeometryChange(for: CGRect.self) { [scale = stage.scale] proxy in
                let frame = proxy.frame(in: .global), step = Self.step * scale
                return CGRect(x: (frame.minX / step).rounded(), y: (frame.minY / step).rounded(), width: max((frame.width / step).rounded(), 1), height: 1)
            } action: { place = $0 }
        }
    }

    private var ink: RGBA {
        if choice.words != words || art?.hero?.image == nil { (choice.words, choice.other, choice.ink) = (words, false, nil) }
        guard let ground, let look, let place, let luma = art?.heroLuma else { return choice.ink ?? words }
        let seen = TagGround.seen(ground, luma, place.applying(.init(scaleX: Self.step, y: Self.step)), look: look, stage: stage, duo: duo, colors: colors)
        var shown = GlassShare.shown(seen, tint: glass, share: share, flat: flat)
        if let fill { shown = fill.over(shown) }
        let (ink, other) = Legibility.readable(words, background: Legibility.luminance(shown), dark: colors.dark, other: choice.other)
        (choice.ink, choice.other) = (ink, other)
        return ink
    }
}

extension TagGround {
    /// The color of the background as it is drawn at [place] (window, stage px): the picture over the theme color, under the fades that lie on it.
    static func seen(_ ground: TagGround, _ luma: HeroLuma, _ place: CGRect, look: HeroLook, stage: Stage, duo: Duo?, colors: DelosColors) -> RGBA {
        // iPhone Duo's background has a place of its own in the window
        let whole = duo.map { CGRect(x: $0.backdrop.minX / $0.unit, y: $0.backdrop.minY / $0.unit, width: $0.backdrop.width / $0.unit, height: $0.backdrop.height / $0.unit) }
            ?? CGRect(x: 0, y: 0, width: stage.width, height: stage.height)
        let area = HeroArea.of(stageWidth: whole.width, stageHeight: whole.height)
        let x = place.minX - whole.minX + (area.width - whole.width) / 2, y = place.minY - whole.minY + (area.height - whole.height) / 2
        let picture = luma.seen(left: x / area.width, top: y / area.height, right: (x + place.width) / area.width, bottom: (y + place.height) / area.height,
                                under: colors.bg, opacity: look.opacity)
        let at = (x: (place.midX - whole.minX) / whole.width, y: (place.midY - whole.minY) / whole.height)
        var shade = HeroFade.share(at.x, at.y, duo: duo?.rail != nil)
        if ground == .overview { shade = 1 - (1 - shade) * (1 - OverviewBackdrop.share(at.x, at.y, height: whole.height, duo: duo, dark: colors.dark)) }
        return colors.bg.opacity(shade).over(picture)
    }
}

/// Draws [content] with [color] on its way to a new one.
private struct ColorGlide<Content: View>: View, Animatable {
    nonisolated var color: RGBA
    @ViewBuilder let content: (RGBA) -> Content

    nonisolated var animatableData: AnimatablePair<AnimatablePair<Double, Double>, AnimatablePair<Double, Double>> {
        get { .init(.init(color.red, color.green), .init(color.blue, color.alpha)) }
        set { color = RGBA(red: newValue.first.first, green: newValue.first.second, blue: newValue.second.first, alpha: newValue.second.second) }
    }

    var body: some View { content(color) }
}

extension HeroArea {
    /// Where [place] of the stage (stage px) is in the hero area, which is the stage with a margin round it, centred on it; 0 to 1.
    static func fractions(of place: CGRect, stage: Stage) -> CGRect {
        let area = of(stageWidth: stage.width, stageHeight: stage.height)
        return CGRect(x: (place.minX + (area.width - stage.width) / 2) / area.width, y: (place.minY + (area.height - stage.height) / 2) / area.height,
                      width: place.width / area.width, height: place.height / area.height)
    }
}
