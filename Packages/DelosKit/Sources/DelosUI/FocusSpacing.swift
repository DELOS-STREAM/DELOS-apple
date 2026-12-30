import DelosMercury
/// The spacing rule of every focusable element (docs/ENGINEERING_RULES.md, "Focus never touches the neighbour"; Android
/// `ui/FocusSpacing.kt`): a focused element's growth and ring never touch or overlap the next element. Between two focusable
/// siblings, on the axis they are neighbours on, there is at least twice the reach of a focused one (the one leaving and the
/// one arriving both show it while the focus moves) and ``clearance`` of clear space, and never less than the reach and the
/// focus ``air``. A group with a fixed gap takes it from here; rows and stacks of controls breathe instead (``Breathing``:
/// they rest at their own gap and open beside the focused element). Stage pixels.
enum FocusSpacing {
    /// The clear space that stays between the two reaches.
    static let clearance = 8.0

    /// Focus air (Android `FocusSpacing.AIR`, docs/DESIGN_SYSTEM.md L11, owner 2026-12-15): a focused element's outer focus
    /// edge (its growth and ring, not the soft glow) keeps at least this far from a neighbour at rest in the same row or column
    /// and from its own label. Stage pixels, so 24 × the interface size on the screen.
    static let air = 24.0

    /// ``View/focusLook(_:scale:ring:glowBlur:glowY:corner:anchor:sweep:glowSpread:gap:)``'s tile look (Android
    /// `FocusSpacing.TILE`): 1.055, a 5 px band 5 px outside (the covers).
    static let tile = FocusLook(scale: 1.055, outset: 5, band: 5)

    /// A ``PillButton`` (Android `FocusSpacing.PILL`): 1.08, a 4 px band 4 px outside.
    static let pill = FocusLook(scale: pillScale, outset: pillRing, band: pillRing)

    /// How far a focused element reaches beyond its layout edge on one side: its growth on that side ([size] is its
    /// extent on the axis; an element that grows from the opposite edge, [oneSided], grows on this side by all of it),
    /// then the band between it and its ring ([outset]) and the ring ([ring] wide). A ring drawn inside the element's
    /// scale ([ringScales], ``View/focusLook(_:scale:ring:glowBlur:glowY:corner:anchor:sweep:glowSpread:gap:)``) grows
    /// with it.
    static func reach(size: Double, scale: Double, outset: Double, ring: Double, ringScales: Bool, oneSided: Bool = false) -> Double {
        let growth = size * (scale - 1) * (oneSided ? 1 : 0.5)
        return growth + (outset + ring) * (ringScales ? scale : 1)
    }

    /// The least gap between two siblings that each reach [reach] when focused (Android `FocusLook.minGap`): a focused one and
    /// one growing or shrinking beside it keep ``clearance`` apart, and the focused one's edge keeps ``air`` from one at rest.
    static func gap(reach: Double) -> Double { max(clearGap(reach: reach), reach + air) }

    /// The gap of a dense group that keeps only the clear space, not the focus air (Android `FocusLook.clearGap`): a list
    /// whose rows share one gliding plate and a grid of keys (docs/DESIGN_SYSTEM.md, "Focus air"; exempt until the owner
    /// decides).
    static func clearGap(reach: Double) -> Double { 2 * reach + clearance }

    /// The least gap between two ``View/focusLook(_:scale:ring:glowBlur:glowY:corner:anchor:sweep:glowSpread:gap:)``
    /// siblings [size] long on the axis, with their [scale], [ring] and band [outset] (the default band is the ring's width).
    static func focusLookGap(size: Double, scale: Double, ring: Double, outset: Double? = nil) -> Double {
        gap(reach: reach(size: size, scale: scale, outset: outset ?? ring, ring: ring, ringScales: true))
    }

    /// ``PillButton``s: 76 px pills that grow by 8 % with a 4 px ring 4 px out, inside their scale. Rows and stacks of them
    /// breathe (``FocusRow``, ``FocusColumn``).
    static let pillScale = 1.08, pillRing = 4.0, pillHeight = 76.0
    /// A compact pill (Android `PILL_HEIGHT_COMPACT`).
    static let pillCompactHeight = 64.0
    /// One pill above the other in a column whose gap does not breathe (a ``CenterColumn``'s floor): the pill's least gap with
    /// the focus air.
    static var pillLineGap: Double { pillMinGap() }

    /// How far a focused ``PillButton`` [size] long on the axis reaches past its edge (Android `FocusSpacing.PILL.reach`): 11.68 for
    /// a 76 px pill's height.
    static func pillReach(_ size: Double = pillHeight) -> Double {
        reach(size: size, scale: pillScale, outset: pillRing, ring: pillRing, ringScales: true)
    }

    /// The least gap between two pills, the longer [size] on the axis (Android `FocusSpacing.PILL.minGap`).
    static func pillMinGap(_ size: Double = pillHeight) -> Double { gap(reach: pillReach(size)) }

    /// Their clear space alone (Android `FocusSpacing.PILL.clearGap`): the floor a fit gives way to.
    static func pillClearGap(_ size: Double = pillHeight) -> Double { clearGap(reach: pillReach(size)) }
}

/// How far a focused element's look reaches past its edge at rest (Android `ui/FocusSpacing.kt · FocusLook`): it grows to
/// [scale] around its center and draws a ring [band] wide, [outset] outside its edge (a negative outset: inside it).
/// [ringScales]: the ring is drawn inside the element's scaled layer and grows with it (``View/focusLook``); otherwise it
/// is drawn around the scaled bounds (a gliding ring or plate). Sizes in stage pixels.
struct FocusLook: Equatable, Sendable {
    var scale: Double
    var outset = 0.0
    var band = 0.0
    var ringScales = true
    /// The share of a whole drop of its liquid ring (``Mercury``); nil: the largest that keeps ``Mercury/air`` of the focus air.
    var drops: Double?

    /// The ``reach(_:)`` with the ring's highest drop on it: it runs into the focus air, but leaves at least ``Mercury/air`` of it, and in a
    /// dense group touches neither a neighbour nor the list's clip.
    func tip(_ size: Double) -> Double {
        reach(size) + (band > 0 ? Mercury.past(band: (ringScales ? scale : 1) * band, drops: drops ?? Mercury.fitting(band)) : 0)
    }

    /// The reach toward a neighbour of an element [size] long along that axis (an inset ring: negative).
    func reach(_ size: Double) -> Double {
        let ring = band > 0 ? outset + band : 0
        return (scale - 1) * size / 2 + (ringScales ? scale : 1) * ring
    }

    /// The smallest gap between two such elements, the longer one [size] long along the axis: a focused one and one growing
    /// or shrinking beside it keep ``FocusSpacing/clearance`` apart, and the focused one's edge keeps ``FocusSpacing/air``
    /// from one at rest.
    func minGap(_ size: Double) -> Double { max(clearGap(size), reach(size) + FocusSpacing.air) }

    /// The gap of a dense group that keeps only the clear space, not the focus air.
    func clearGap(_ size: Double) -> Double { 2 * reach(size) + FocusSpacing.clearance }

    /// What stays between the focused element's outer focus edge, [size] long along the axis, and a neighbour at rest [gap]
    /// away.
    func air(_ size: Double, gap: Double) -> Double { gap - reach(size) }

    /// The ``reach(_:)`` at the top of the focus spring (``Motion/easeSpring`` overshoots by ``Motion/springPeak`` of its way):
    /// how far the edge gets before it settles, also when the focus comes back while the element still springs back below its
    /// size at rest. A breathing row opens by this (``Breathing/target(_:size:rest:)``), so its neighbours never follow the
    /// overshoot back (Android `FocusLook.peakReach`).
    func peakReach(_ size: Double) -> Double {
        let p = Motion.springPeak
        var peak = self
        peak.scale = 1 + (scale - 1) * (1 + p + p * p)
        return peak.reach(size)
    }
}

/// A group of focusable siblings with a fixed [gap]: their [look] and the longest of them, [size], along the axis (Android
/// `FocusGap`).
struct FocusGap: Equatable, Sendable {
    let look: FocusLook
    let size: Double
    let gap: Double

    var minGap: Double { look.minGap(size) }

    /// The focus air of the group: what stays between the focused one's edge and its neighbour at rest.
    var air: Double { look.air(size, gap: gap) }
}

extension Mercury {
    /// The largest drops of a [band] wide border that leave ``air`` of the focus air.
    static func fitting(_ band: Double) -> Double { min(1, (FocusSpacing.air - air + (0.5 - Double(film)) * band) / Double(drop)) }
}

/// The gaps between the overview's focusable siblings (``FocusSpacing``), stage pixels. The overview's ring
/// (``View/overviewRingTarget(focused:corner:pad:scale:)``) is 4 px wide around the grown element and does not grow
/// itself; Play and App settings carry their own ring, 4 px wide 3–7 px out, and Play's sweep band 4 px wide 7–11 px out,
/// both inside the pill's scale.
enum OverviewSpacing {
    /// The overview ring's width.
    static let ring = 4.0

    /// Noninteractive tags and age badges share their group's spacing across and between wrapped rows.
    static let tagGap = 10.0, badgeGap = 28.0

    /// Screenshots and videos: 520 px thumbnails that grow by 6 %.
    static let mediaWidth = 520.0, mediaScale = 1.06, mediaGap = 48.0
    /// Their look (Android `OverviewGaps.MEDIA.look`): 1.06, the overview's ring around the grown tile (pad 0 here, the ring
    /// ``OverviewFocusable`` draws for the media).
    static let mediaLook = FocusLook(scale: mediaScale, outset: 0, band: ring, ringScales: false)
    /// Similar games: 260 px covers that grow by 6 %.
    /// 36: a focused cover's growth and ring and the focus air (L11) to its neighbour at rest.
    static let similarScale = 1.06, similarGap = 36.0
    /// Links: 64 px pills, up to ``linkMaxWidth`` wide in any language, that grow by 5 %.
    static let linkHeight = 64.0, linkMaxWidth = 480.0, linkScale = 1.05, linkGap = 40.0
    /// Play and App settings: 86 px pills that grow by 6 % with their ring ``buttonGap`` out, its outer edge ``buttonRingOut`` out; Play also has
    /// its sweep band reaching ``playReachOut`` out.
    static let buttonScale = 1.06, buttonGap = 3.0, buttonRingOut = 7.0, playReachOut = 11.0
    /// Their look (Android `OverviewGaps.BUTTONS`): 1.06, and Play's sweep band 7–11 px outside the pill, inside its scale; a
    /// breathing ``FocusRow`` resting ``buttonsGap`` (at the focus air), ``buttonHeight`` high.
    static let buttonLook = FocusLook(scale: buttonScale, outset: 7, band: 4)
    static let buttonsGap = 20.0, buttonHeight = 86.0
    /// The header's column (a breathing ``FocusColumn``, Android `OverviewGaps.HEADER_GAP`, `HEADER_BREATH`): its parts
    /// ``headerGap`` apart at rest; the gaps above and below the buttons open by ``headerBreath`` while one of them has the
    /// focus, so the ratings, tags or title above and the stats below keep the focus air.
    static let headerGap = 24.0
    static let headerBreath = Breathing.target(buttonLook, size: buttonHeight, rest: Breathing.rest(headerGap))
    /// The summary's ring stands 14 px out (it does not grow); Read the story, a 52 px pill growing by 6 %, keeps this
    /// far below it.
    static let summaryPad = 14.0, storyHeight = 52.0, storyScale = 1.06, storyGap = 44.0
}
