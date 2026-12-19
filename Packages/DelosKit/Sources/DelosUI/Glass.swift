import SwiftUI

/// What a glass surface is, by its size (owner, 2026-12-19; DELOS for Android's docs/DESIGN_SYSTEM.md, rule G1 "Glass by size").
/// A small element is clear, refracting glass; a large surface is the regular glass that blurs what is behind it, as the system's
/// own menus: a panel in the DELOS tint, so its text reads over any background, the app's bars almost untinted. Each kind has one
/// look, so the same kind of element looks the same everywhere (docs/ARCHITECTURE.md, "Glass").
enum GlassRole {
    /// A small element to press or to focus: icon circles, chips, small pills, the back button, small round buttons, tabs, key
    /// caps, text fields. Clear glass that reacts to touch (`interactive`), tinted with the surface token.
    case control
    /// A small element that is only read: badges, status and info pills, the pills over cover art, the PIN boxes, the page dots.
    /// Clear glass as ``control``, not interactive.
    case badge
    /// A large surface with text to read: hint bubbles, the help panel and help dock, cards, dialogs, context menus and popovers,
    /// the side menu, sheets, the stream's panels and stats, the PIN pad's body. Regular glass, not interactive, with the surface
    /// token over it: the blur behind it and the tint keep its text legible.
    case panel
    /// A large bar of the app's own (``ChromeGlass``: the top navigation, the volume dial's body): regular glass with almost no
    /// tint, interactive on iPhone and iPad, so the background still shows through and refracts; its icons need no panel's tint.
    case bar

    /// A large surface: regular glass.
    var large: Bool { self == .panel || self == .bar }
}

extension EnvironmentValues {
    /// True over the stream's video: small glass there is clear (the picture shows through) and large glass regular, both in
    /// the scrim token for contrast.
    @Entry var glassOverMedia = false
    /// Interface motion is reduced: the profile's Animations setting (Settings → Appearance) or the system's Reduce
    /// Motion (``DelosRoot`` sets it; `LocalReducedMotion` of DELOS for Android). The animated background keeps its
    /// pace, as on Android, and slows down only for the system setting.
    @Entry var reducedMotion = false
    /// The surfaces here lie over a backdrop that is blurred already (the game overview's page): the tint alone, no Liquid
    /// Glass. One glass pass per pill, chip and card over a playing game background cost the page its smoothness, and over
    /// a blurred backdrop the glass shows nothing the tint does not.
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
    /// The share of the tint token's alpha the glass gets; nil: the role's. 1 keeps Android's fill color (the token's own
    /// alpha) on the glass, for the surfaces whose color the Android screenshots fix (the circles, the profile chip).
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
            // Over the stream's video: the scrim token instead of the surface's, darker on the small glass, whose picture
            // shows through
            let scrim = colors.scrim.opacity(tint.alpha * (share ?? GlassShare.overMedia(role)))
            return (interactive(large ? base : base.tint(scrim.color)), large ? scrim : nil)
        }
        // The token's alpha is meant for a flat fill; glass has its own body, so it gets a share of it. The tint lies over the
        // glass as a plain translucent fill: as the glass's own tint (`Glass.tint`) it turned the glass into a solid grey plate
        let share = self.share ?? GlassShare.surface(role)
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

/// The share of a glass surface's tint token alpha that lies over the glass (the token's alpha is meant for a flat fill; glass
/// has its own body), by the surface's kind.
enum GlassShare {
    /// Over the app's backgrounds: on a panel the regular glass's blur does part of the tint's work; the small clear glass needs a
    /// denser tint for its label (owner, 2026-12-16: 0.55 / 0.4 left the text hard to read); a bar keeps almost none, so it stays
    /// see-through (lead, 2026-12-19: at 0.7 the top bar turned a heavy navy plate).
    static func surface(_ role: GlassRole) -> Double {
        switch role {
        case .control, .badge: 0.65
        case .panel: 0.7
        case .bar: 0.1
        }
    }
    /// Over the stream's video, of the scrim token: darker on the small clear glass, whose picture shows through.
    static func overMedia(_ role: GlassRole) -> Double { role.large ? 0.7 : 0.85 }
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

/// The panel glass of a card with a caret (``CaretCard``): Liquid Glass in the card's rounded body only, the caret drawn over the
/// glass's edge in its blur and tint (a material as the regular glass, in the body's tint; over the stream's video in the scrim). Glass in any
/// other outline (the body with its caret) has the system work out that outline first, which held the first opening of a context
/// menu 300-480 ms without a frame on a fresh iPad simulator. Before 26 the tint fills the whole outline, as ``GlassShape`` does.
struct CaretCardGlass<S: CaretCard>: View {
    let shape: S
    let tint: RGBA
    @Environment(\.glassOverMedia) private var overMedia
    @Environment(\.delosColors) private var colors

    var body: some View {
        if #available(iOS 26, tvOS 26, macOS 26, *) {
            let caret = shape.only(.caret)
            ZStack {
                GlassShape(shape.only(.body), tint: tint, role: .panel)
                caret.fill(.regularMaterial)
                caret.fill(overMedia ? colors.scrim.opacity(tint.alpha * GlassShare.overMedia(.panel)).color
                                     : tint.opacity(tint.alpha * GlassShare.surface(.panel)).color)
            }
        } else {
            GlassShape(shape, tint: tint, role: .panel)
        }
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
