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
}

/// A surface of Liquid Glass where DELOS for Android blurs the background (`Modifier.glass`); iOS, iPadOS and tvOS 26
/// and later. Before 26 the tint token is a plain fill, as Android's look without blur.
///
/// Not glass: primary buttons (solid main color, as on Android), focus rings, progress bars, cover art.
struct GlassShape<S: Shape>: View {
    let shape: S
    let tint: RGBA
    let role: GlassRole
    /// The share of the tint's alpha the glass gets; nil: the one glass share (``GlassShare/tint``). Only for a colour that is not
    /// the surface tint (an accent wash, the dark navy over cover art): 1 keeps that colour's own alpha. Never for the surface
    /// tokens, whose share is the one for all glass (owner, 2026-12-19).
    let share: Double?
    @Environment(\.glassOverMedia) private var overMedia
    @Environment(\.glassFlat) private var flat
    @Environment(\.delosColors) private var colors

    init(_ shape: S, tint: RGBA, role: GlassRole = .control, share: Double? = nil) {
        self.shape = shape
        self.share = share
        self.tint = tint
        self.role = role
    }

    var body: some View {
        ZStack {
            if #available(iOS 26, tvOS 26, macOS 26, *), !flat {
                Color.clear.glassEffect(look.glass, in: shape)
                // The tint lies over the glass as a plain translucent fill. As the glass's own tint (`Glass.tint`) it turned the
                // glass into a solid grey plate that showed nothing of the background (owner, 2026-12-15)
                if let fill = look.fill { shape.fill(fill.color) }
            } else {
                shape.fill(tint.color)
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

extension RGBA {
    /// The dark navy of the glass pills and bands over cover art and over the hero (Android's `Color(0x..050A14)`), at [alpha].
    static func overArt(_ alpha: Double) -> RGBA { RGBA(red: 5 / 255, green: 10 / 255, blue: 20 / 255, alpha: alpha) }
}

/// Many glass surfaces side by side (a grid of keys, a row of chips): one `GlassEffectContainer`, so they share one pass that
/// samples the background instead of one each. Before 26 the content as it is.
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
