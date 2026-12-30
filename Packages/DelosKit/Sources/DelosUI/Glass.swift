import SwiftUI

/// What a glass surface is, by its size (owner, 2026-12-19; DELOS for Android's docs/DESIGN_SYSTEM.md, rule G1 "Glass by size").
/// A small element is clear, refracting glass; a large surface is the regular glass that blurs what is behind it, as the system's
/// own menus, with only a light DELOS tint: the blur makes its text readable, a heavy tint would only make it a plate. Each kind has one
/// look, so the same kind of element looks the same everywhere (docs/ARCHITECTURE.md, "Glass").
enum GlassRole {
    /// A small element to press or to focus: icon circles, chips, small pills, the back button, small round buttons, tabs, key
    /// caps, text fields. Clear glass that reacts to touch (`interactive`), tinted with the surface token.
    case control
    /// A small element that is only read: badges, status and info pills, the pills over cover art, the PIN boxes, the page dots.
    /// Clear glass as ``control``, not interactive.
    case badge
    /// A large surface with text to read: hint bubbles, the help panel and help dock, cards, dialogs, context menus and popovers,
    /// the side menu, sheets, the stream's panels and stats, the PIN pad's body. Regular glass, not interactive, with a light
    /// surface tint: the blur behind it keeps its text legible.
    case panel
    /// A large bar of the app's own (``ChromeGlass``: the top navigation, the volume dial's body): the panel's glass and tint,
    /// interactive on iPhone and iPad.
    case bar

    /// A large surface: regular glass.
    var large: Bool { self == .panel || self == .bar }
}

extension EnvironmentValues {
    /// True over the stream's video: small glass there is clear (the picture shows through) and large glass regular, both in
    /// the scrim token instead of the surface's.
    @Entry var glassOverMedia = false
    /// Interface motion is reduced: the profile's Animations setting (Settings → Appearance) or the system's Reduce
    /// Motion (``DelosRoot`` sets it; `LocalReducedMotion` of DELOS for Android). The animated background keeps its
    /// pace, as on Android, and slows down only for the system setting.
    @Entry var reducedMotion = false
    /// The surfaces here lie over a backdrop that is blurred already (the game overview's page): the tint alone, no Liquid
    /// Glass. One glass pass per pill, chip and card over a playing game background cost the page its smoothness, and over
    /// a blurred backdrop the glass shows nothing the tint does not. Also inside a layer effect (an edge dissolve,
    /// ``EdgeFadeMask``): glass in a layer of its own sees no backdrop and draws a dark grey plate whatever the theme. The root
    /// sets it for the whole shell while the interface test compares without glass and blur (``InterfaceTestEffect/glass``).
    @Entry var glassFlat = false
    /// What is in here lies on a large glass surface (``View/onGlassPanel()``).
    @Entry var glassPanel = false
    /// Counts the Liquid Glass drawn in here (the tests); nil in the app.
    @Entry var glassProbe: GlassProbe?
}

/// How often Liquid Glass was drawn with its backdrop ([live]) and in a layer of its own, where it turns grey: the edge dissolve's
/// or an entering element's ([layered]).
@MainActor final class GlassProbe {
    private(set) var live = 0, layered = 0

    func note(inLayer: Bool) { if inLayer { layered += 1 } else { live += 1 } }
}

extension View {
    /// The content of a panel of large glass: a large surface in it (a list's focus plate, a card) is its tint alone, as DELOS for Android
    /// gives its overlays no backdrop to blur (Shell.kt:1031, RowGlide.kt:322-325). Regular glass over regular glass takes the panel for its
    /// picture and lifts its colour past white: in the light theme the side menu's focused row came out bright yellow, magenta or cyan by
    /// palette. Put it on the content, never on the panel's own glass.
    func onGlassPanel() -> some View { environment(\.glassPanel, true) }
}

/// A surface of Liquid Glass where DELOS for Android blurs the background (`Modifier.glass`); iOS, iPadOS and tvOS 26
/// and later. Before 26 the tint token is a plain fill, as Android's look without blur.
///
/// Not glass: primary buttons (solid main color, as on Android), focus rings, progress bars, cover art.
///
/// Apple TV draws a plate in its place (``GlassPlate``, ``LightLook/on``).
struct GlassShape<S: Shape>: View {
    /// What of the surface is drawn: in a ``GlassGroup`` the glass lies under all plates' tints and contents.
    enum Part { case whole, glass, tint }

    let shape: S
    let tint: RGBA
    let role: GlassRole
    /// The share of the tint's alpha the glass gets; nil: the one glass share (``GlassShare/tint``). Only for a colour that is not
    /// the surface tint (an accent wash, the dark navy over cover art): 1 keeps that colour's own alpha. Never for the surface
    /// tokens, whose share is the one for all glass (owner, 2026-12-19).
    let share: Double?
    let part: Part
    @Environment(\.glassOverMedia) private var overMedia
    @Environment(\.glassFlat) private var flat
    @Environment(\.glassPanel) private var onPanel
    @Environment(\.inDissolveLayer) private var inLayer
    @Environment(\.entrancePresentation) private var entrance
    @Environment(\.glassProbe) private var probe
    @Environment(\.delosColors) private var colors

    init(_ shape: S, tint: RGBA, role: GlassRole = .control, share: Double? = nil, part: Part = .whole) {
        self.shape = shape
        self.part = part
        self.share = share
        self.tint = tint
        self.role = role
    }

    var body: some View {
        ZStack {
            if #available(iOS 26, tvOS 26, macOS 26, *), !flat, !LightLook.on, !GlassDetail.stacked(role, onPanel: onPanel) {
                if part != .tint {
                    let _ = probe?.note(inLayer: inLayer || entrance?.active == true)
                    Color.clear.glassEffect(look.glass, in: shape)
                }
                // The tint lies over the glass as a plain translucent fill. As the glass's own tint (`Glass.tint`) it turned the
                // glass into a solid grey plate that showed nothing of the background (owner, 2026-12-15)
                if part != .glass, let fill = look.fill { shape.fill(fill.color) }
            } else if part != .glass {
                if flat || !LightLook.on {
                    shape.fill(tint.color)
                } else {
                    GlassPlate(shape: shape, fill: GlassDetail.plate(tint, role: role, scrim: overMedia ? colors.scrim : nil))
                }
            }
        }
    }

    @available(iOS 26, tvOS 26, macOS 26, *)
    private var look: (glass: Glass, fill: RGBA?) {
        let large = role.large
        // Small: clear glass, the background showing through with the system's lensing and highlights. Large: regular glass, which
        // blurs what is behind it and adapts its shade to it (clear glass does not), so its text reads over a bright game
        // background as over a dark one (owner, 2026-12-19: the hint and the help panel read poorly on clear glass)
        let base: Glass = large ? .regular : .clear
        if overMedia {
            // Over the stream's video: the scrim token instead of the surface's, at the same one share
            let scrim = colors.scrim.opacity(tint.alpha * (share ?? GlassShare.tint))
            return (interactive(large ? base : base.tint(scrim.color)), large ? scrim : nil)
        }
        // The token's alpha is meant for a flat fill; glass has its own body, so it gets a share of it. The tint lies over the
        // glass as a plain translucent fill: as the glass's own tint (`Glass.tint`) it turned the glass into a solid grey plate
        let share = self.share ?? GlassShare.tint
        return (interactive(base), share > 0 ? tint.opacity(tint.alpha * share) : nil)
    }

    @available(iOS 26, tvOS 26, macOS 26, *)
    private func interactive(_ glass: Glass) -> Glass {
        #if os(iOS)
        role == .control || role == .bar ? glass.interactive() : glass
        #else
        glass
        #endif
    }
}

/// The share of the tint token's alpha that lies over the glass (the token's alpha is meant for a flat fill; glass has its own
/// body): ONE light share for every glass element, small and large, over the app's backgrounds (the surface tokens) and over the
/// stream's video (the scrim token) (owner, 2026-12-19: the small glass's 0.65 blue covered the Start screen's circles, the
/// large glass's 0.7 made panels heavy plates; at 0.1 the large panels had almost no blue): 0.5, between the two (the owner's
/// choice on the devices). A contrast problem moves this one value for all, never one element's.
enum GlassShare {
    static let tint = 0.5
}

extension GlassShare {
    /// What a small ``GlassShape`` with [tint] shows of a ground of color [behind], as it draws itself: clear glass under [share] of the tint, or where it is
    /// [flat] (``SwiftUI/EnvironmentValues/glassFlat``, an older system) the tint alone.
    static func shown(_ behind: RGBA, tint: RGBA, share: Double?, flat: Bool) -> RGBA {
        guard #available(iOS 26, tvOS 26, macOS 26, *), !flat else { return tint.over(behind) }
        return tint.opacity(tint.alpha * (share ?? Self.tint)).over(clear(behind))
    }

    /// What small, clear glass shows of a flat ground of color [behind], before its tint: measured on the system's own glass in both themes (iPadOS 27.2
    /// simulator, 2026-12-30; 16 greys and 16 colors, off by 0.01 at most). It lifts the dark, keeps the bright and strengthens the color a little.
    static func clear(_ behind: RGBA) -> RGBA {
        let light = 0.2126 * behind.red + 0.7152 * behind.green + 0.0722 * behind.blue
        func shown(_ c: Double) -> Double { min(max(0.125 + 0.955 * light + 1.052 * (c - light), 0), 1) }
        return RGBA(red: shown(behind.red), green: shown(behind.green), blue: shown(behind.blue))
    }
}

/// How the glass is drawn: in groups, and as plates in the light look (``LightLook``). An A12 at 4K drew the stream menu at 22 fps with
/// Liquid Glass and at 54 without glass and blur (DELOS-apple#93; docs/ARCHITECTURE.md, "Glass").
enum GlassDetail {
    /// Neighbouring glass is drawn in one pass (``GlassGroup``). Not on iPhone and iPad, where each small glass reacts to the touch on it
    /// (`interactive`), which a glass drawn away from its element does not get; not where there is no glass.
    static let grouped: Bool = {
        #if os(iOS)
        return false
        #else
        if #available(tvOS 26, macOS 26, *) { return !LightLook.on } else { return false }
        #endif
    }()

    /// Large glass on large glass, which is never drawn as glass (``View/onGlassPanel()``).
    static func stacked(_ role: GlassRole, onPanel: Bool) -> Bool { onPanel && role.large }

    /// The fill of a plate for a surface with this [tint]. The tokens' alphas are meant for a flat fill, so a small plate has its own; a
    /// large one has a text to read over a picture nothing blurs, so it is at least ``readable``. Over the stream's video ([scrim]) both are
    /// near the scrim's dark, as the glass is there, and a small one lets the picture's colours through.
    static func plate(_ tint: RGBA, role: GlassRole, scrim: RGBA?) -> RGBA {
        guard let scrim else { return role.large ? tint.opacity(max(tint.alpha, readable)) : tint }
        func mix(_ dark: Double, _ surface: Double) -> Double { dark + (surface - dark) * lift }
        return RGBA(red: mix(scrim.red, tint.red), green: mix(scrim.green, tint.green), blue: mix(scrim.blue, tint.blue),
                    alpha: role.large ? tint.alpha : tint.alpha * overMedia)
    }

    /// The light on a plate's edge, from its top to its bottom: white at these opacities.
    static let edge: [(location: Double, opacity: Double)] = [(0, 0.24), (0.35, 0.05), (0.65, 0.05), (1, 0.14)]

    static let readable = 0.84
    static let overMedia = 0.7
    /// How far the plate over the video stands off the scrim's black toward its surface.
    static let lift = 0.3
}

/// Glass without its blur (``LightLook/on``): the surface's tint (``GlassDetail/plate(_:role:scrim:)``) and the light the glass has
/// on its edge.
private struct GlassPlate<S: Shape>: View {
    let shape: S
    let fill: RGBA
    @Environment(\.stage) private var stage

    var body: some View {
        shape.fill(fill.color)
            .overlay {
                shape.stroke(LinearGradient(stops: GlassDetail.edge.map { .init(color: .white.opacity($0.opacity), location: $0.location) },
                                            startPoint: .top, endPoint: .bottom), lineWidth: stage.px(1.5))
            }
    }
}

extension RGBA {
    /// The dark navy of the glass pills and bands over cover art and over the hero (Android's `Color(0x..050A14)`), at [alpha].
    static func overArt(_ alpha: Double) -> RGBA { RGBA(red: 5 / 255, green: 10 / 255, blue: 20 / 255, alpha: alpha) }
}

/// Many glass surfaces side by side (a grid of keys, the stream menu's tiles): one `GlassEffectContainer`, so they share one pass that
/// samples the background instead of one each (DELOS-apple#93: nine tiles over a moving picture cost half of the GPU's frame).
/// The container draws its glass over everything else in it and leaves out an opacity inside it, so [content] holds the bare glass only:
/// tints, texts and icons lie over the group, shadows under it, and a fade is a mask on it. Only where ``GlassDetail/grouped`` says so;
/// elsewhere every element draws its whole ``GlassShape``.
struct GlassGroup<Content: View>: View {
    var spacing: Double = 0
    @ViewBuilder let content: () -> Content

    var body: some View {
        if #available(iOS 26, tvOS 26, macOS 26, *) {
            GlassEffectContainer(spacing: spacing) { content() }
        } else {
            content()
        }
    }
}

/// A surface of a ``GlassGroup`` that finds its members by itself (``View/glassGroupHost(_:)``).
private struct GlassGroupMember {
    let bounds: Anchor<CGRect>
    let tint: RGBA
    let pressed: Bool
}

private struct GlassGroupMembers: PreferenceKey {
    static var defaultValue: [GlassGroupMember] { [] }
    static func reduce(value: inout [GlassGroupMember], nextValue: () -> [GlassGroupMember]) { value += nextValue() }
}

private struct GlassGroupTint<S: Shape>: ViewModifier {
    let shape: S
    let tint: RGBA
    @Environment(\.pressed) private var pressed

    func body(content: Content) -> some View {
        content
            .background(GlassShape(shape, tint: tint, part: GlassDetail.grouped ? .tint : .whole))
            .anchorPreference(key: GlassGroupMembers.self, value: .bounds) {
                GlassDetail.grouped ? [GlassGroupMember(bounds: $0, tint: tint, pressed: pressed)] : []
            }
    }
}

extension View {
    /// Small pressable glass (``GlassRole/control``) behind this view: here its tint, the glass with its neighbours' in the one group of
    /// the ``glassGroupHost(_:)`` around them.
    func groupedGlass<S: Shape>(_ shape: S, tint: RGBA) -> some View { modifier(GlassGroupTint(shape: shape, tint: tint)) }

    /// Draws the glass of every ``groupedGlass(_:tint:)`` in here behind them, in one ``GlassGroup``; all have this [shape].
    func glassGroupHost<S: Shape>(_ shape: S) -> some View {
        backgroundPreferenceValue(GlassGroupMembers.self) { members in
            if !members.isEmpty {
                GeometryReader { proxy in
                    GlassGroup {
                        ZStack(alignment: .topLeading) {
                            ForEach(members.indices, id: \.self) { index in
                                let frame = proxy[members[index].bounds]
                                GlassShape(shape, tint: members[index].tint, part: .glass)
                                    .frame(width: frame.width, height: frame.height)
                                    .pressLook(members[index].pressed)
                                    .offset(x: frame.minX, y: frame.minY)
                            }
                        }
                    }
                }
            }
        }
    }
}

/// The panel glass of a card with a caret (``CaretCard``): ONE Liquid Glass in the card's outline with its caret (owner, 2026-12-19: a
/// caret of another material read as a piece stuck onto the card; `Layers.kt · CaretCardGlass`), as the hint's (``LiquidGlass``). In
/// November glass in this outline held a context menu's first opening 300-480 ms on a fresh iPad simulator, so the glass went in the
/// rounded body and the caret was a material; on iOS 27.2 the first row popover opens as fast either way (fresh iPad Pro 13 simulator,
/// a loaded Mac: 180-212 ms with the outline, 158-850 ms with body and material). Liquid Glass ignores a clip (`clipShape`), so it
/// cannot be a larger glass cut to the outline as on Android. Before 26 the tint fills the outline, as ``GlassShape`` does.
struct CaretCardGlass<S: CaretCard>: View {
    let shape: S
    let tint: RGBA

    var body: some View {
        GlassShape(shape, tint: tint, role: .panel)
    }
}

/// The glass of the app's own bars (the top navigation's pill) with its rim: ``GlassRole/bar`` glass and the line token's 1 px
/// edge. The volume dial's body wears it too, so it reads as pronounced as the bar.
/// [tint] defaults to the surface token (the dial passes its palette's).
struct ChromeGlass<S: InsettableShape>: View {
    let shape: S
    var tint: RGBA?
    @Environment(\.delosColors) private var colors
    @Environment(\.stage) private var stage

    init(_ shape: S, tint: RGBA? = nil) {
        self.shape = shape
        self.tint = tint
    }

    var body: some View {
        GlassShape(shape, tint: tint ?? colors.surface, role: .bar)
            .overlay(shape.strokeBorder(colors.line.color, lineWidth: stage.px(1)))
    }
}
