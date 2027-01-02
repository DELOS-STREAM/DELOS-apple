import SwiftUI

/// The fade of one edge of a scrolling row or list at full strength, stage pixels from the edge inwards (`fadeMask` of
/// DELOS for Android): what lies beyond the edge is cut, the content is transparent up to [clear] and opaque from [solid].
struct FadeEdge: Equatable, Sendable {
    var solid: Double
    var clear = 0.0

    /// No fade at this edge.
    static let none = FadeEdge(solid: 0)

    /// The same edge in points.
    func points(_ stage: Stage) -> FadeEdge { FadeEdge(solid: stage.px(solid), clear: stage.px(clear)) }
}

/// The two fades of a scrolling row or list.
struct FadeEdges: Equatable, Sendable {
    var start: FadeEdge
    var end: FadeEdge

    init(start: FadeEdge, end: FadeEdge) {
        self.start = start
        self.end = end
    }

    /// Both edges fade over [length] stage pixels.
    init(_ length: Double) { self.init(start: FadeEdge(solid: length), end: FadeEdge(solid: length)) }

    /// A row of chips or pills (`ScrollRow`'s `edge` of DELOS for Android).
    static let row = FadeEdges(24)
    /// A row of tabs that does not fit (`tabScroll`).
    static let tabs = FadeEdges(40)
    /// The rows of a menu that is taller than its room (the context menu's `fadeMask`, 34 px beyond the glow's room).
    static let menu = FadeEdges(34)
}

/// The arithmetic of the fading edges (`fadeEdges(stage, scroll, …)` and `fadeMask` of DELOS for Android): an edge fades
/// only while content is hidden beyond it, and the fade grows with how much is hidden, from nothing to its full length once
/// that much is hidden; an edge with nothing beyond it is not faded at all, so the first and the last item's ring and glow
/// stay whole. All lengths are points.
enum EdgeFadeMath {
    /// The scroll distance (stage pixels) over which a row's edge thins out towards its end (`EdgeFadeShow.ZONE`, EdgeDissolve.kt):
    /// about one cover of the home row.
    static let zone = 300.0

    /// A change of strength this large between two updates is a jump, not a glide (`EdgeFadeShow.JUMP`).
    static let jump = 0.34

    /// The strength of an edge with [distance] points of scroll left to its end over a zone of [zone] points
    /// (`EdgeFadeShow.strength`): 0 at the end, 1 a zone away, eased (``Motion/ease``).
    static func linked(distance: Double, zone: Double) -> Double {
        if distance <= 0 { return 0 }
        if zone <= 0 || distance >= zone { return 1 }
        return Motion.ease(distance / zone)
    }

    /// How far an edge's fade has grown, 0 to 1: [hidden] points lie beyond it and the fade is [length] long.
    static func strength(hidden: Double, length: Double) -> Double {
        guard hidden > 0, length > 0 else { return 0 }
        return min(hidden / length, 1)
    }

    /// How much content lies hidden beyond the start and the end of a scroll view along its axis: the visible part spans
    /// [visibleStart] to [visibleEnd] of content [contentLength] long (content coordinates; a content inset puts the start
    /// below 0 and the end beyond the content at rest). Each is capped at [cap], beyond which no fade changes any more, so
    /// a long scroll through the middle reports no change.
    static func hidden(visibleStart: Double, visibleEnd: Double, contentLength: Double, cap: (start: Double, end: Double))
        -> (start: Double, end: Double)
    {
        (min(max(visibleStart, 0), cap.start), min(max(contentLength - visibleEnd, 0), cap.end))
    }

    /// The mask's gradient along an axis [length] points long that the mask exceeds by [bleed] points at both ends (room
    /// for a ring, glow or scale-up that reaches out of the scroll view, which is shown while nothing is hidden there):
    /// locations 0 to 1 over the mask's whole `length + 2 bleed`, and the opacity at each. At full strength an edge is clear
    /// through the bleed and its [FadeEdge/clear] and opaque from its [FadeEdge/solid]; the strength scales both, so a
    /// fade grows out of the edge as content scrolls behind it. Each edge keeps to its half of the mask.
    static func stops(length: Double, bleed: Double, start: FadeEdge, end: FadeEdge, strength: (start: Double, end: Double))
        -> [(location: Double, opacity: Double)]
    {
        let total = max(length + 2 * bleed, 1)
        func at(_ points: Double) -> Double { min(max(points / total, 0), 0.5) }
        let startClear = at((bleed + start.clear) * strength.start), startSolid = max(at((bleed + start.solid) * strength.start), startClear)
        let endClear = at((bleed + end.clear) * strength.end), endSolid = max(at((bleed + end.solid) * strength.end), endClear)
        return [
            (0, strength.start > 0 ? 0 : 1), (startClear, strength.start > 0 ? 0 : 1), (startSolid, 1),
            (1 - endSolid, 1), (1 - endClear, strength.end > 0 ? 0 : 1), (1, strength.end > 0 ? 0 : 1),
        ]
    }
}

/// Fades the two edges of [axis] by how much is hidden beyond each ([hiddenStart], [hiddenEnd], points), see
/// ``EdgeFadeMath``. Lengths are points. The mask reaches [bleed] beyond the edges along the axis and [outset] beyond the
/// sides across it, so a focused item's ring, glow and scale-up that reach out of the view are not cut while nothing is
/// hidden there. The hidden amounts animate, for a row that is moved by an animated offset (a marquee).
///
/// The faded content also dissolves (``EdgeDissolve``) unless [dissolve] is false: inside elements yes, whole-screen scroll no
/// (`edgeFade`'s `dissolve`, EdgeDissolve.kt:144). On a scroll view ([items]) each item dissolves itself
/// (``EnvironmentValues/scrollDissolve``); anything else is dissolved as a whole.
struct EdgeFadeMask: ViewModifier, Animatable {
    var hiddenStart: Double
    var hiddenEnd: Double
    let axis: Axis
    let start: FadeEdge
    let end: FadeEdge
    var bleed = 0.0
    var outset = 0.0
    var dissolve = true
    /// The content is a scroll view, whose items dissolve themselves (``View/edgeDissolveItem(room:)``) by what this tells them.
    var items: SpotFade?
    /// The scroll view's name among what travels between iPhone Duo's layouts (``DuoRoom``).
    var room: String?
    /// How much of their blur the items show, 0 to 1. At 0 no item has a layer to draw: a list that moves only fades, and blurs again once it rests.
    var blur = 1.0
    @Environment(\.duoScene) private var scene
    @Environment(\.edgeBlur) private var edgeBlur
    @Environment(\.stage) private var stage

    nonisolated var animatableData: AnimatablePair<AnimatablePair<Double, Double>, Double> {
        get { AnimatablePair(AnimatablePair(hiddenStart, hiddenEnd), blur) }
        set { (hiddenStart, hiddenEnd, blur) = (newValue.first.first, newValue.first.second, newValue.second) }
    }

    func body(content: Content) -> some View {
        let horizontal = axis == .horizontal
        let strength = (start: EdgeFadeMath.strength(hidden: hiddenStart, length: start.solid),
                        end: EdgeFadeMath.strength(hidden: hiddenEnd, length: end.solid))
        // On the way to another layout of iPhone Duo the items' parts are outside of their items, whose layers would cut them
        let travels = room != nil && scene != nil && DuoTravel.shared.travelling
        let fade = dissolve && edgeBlur > 0
            ? FadeDissolve(axis: axis, start: start, end: end, strengthStart: travels ? 0 : strength.start, strengthEnd: travels ? 0 : strength.end, bleed: bleed,
                           sigma: stage.px(edgeBlur) * blur)
            : nil
        // [items] is fixed for each use, so the view stays the same whatever the fade does
        Group {
            if let items {
                content.environment(\.scrollDissolve, fade == nil ? nil : items)
                    .onChange(of: blur > 0 ? fade : nil, initial: true) { _, now in items.dissolve = now }
            } else {
                // The dissolve draws the content into a layer of its own (even while it is off), and Liquid Glass inside a layer sees
                // no backdrop: a light-theme chip came out a dark grey plate under its dark text (Home's info chips, 2026-12-19).
                // The glass there is its tint token alone, the theme's own colour (``EnvironmentValues/glassFlat``)
                let flat = content.environment(\.glassFlat, true)
                // Where no edge ever blurs (Apple TV, the setting off) no layer either: Home's badges were drawn into it
                // again at every frame they faded or moved (DELOS-apple#93). The setting makes the content anew, a rare change
                if dissolve, edgeBlur > 0 { flat.edgeDissolve(fade, along: bleed, across: outset) } else { flat }
            }
        }
        .duoRoomWindow(room, axis, start: start.solid * strength.start, end: end.solid * strength.end)
        .mask {
            if travels, let room {
                DuoRoomGate(name: room)
            } else {
                GeometryReader { proxy in
                    let stops = EdgeFadeMath.stops(
                        length: Double(horizontal ? proxy.size.width : proxy.size.height), bleed: bleed, start: start, end: end,
                        strength: strength)
                    LinearGradient(
                        stops: stops.map { .init(color: .black.opacity($0.opacity), location: $0.location) },
                        startPoint: horizontal ? .leading : .top, endPoint: horizontal ? .trailing : .bottom)
                        .padding(horizontal ? .horizontal : .vertical, -bleed)
                        .padding(horizontal ? .vertical : .horizontal, -outset)
                }
            }
        }
    }
}

/// How an edge's fade of a scrolling row or list comes and goes.
enum FadeGrowth {
    /// It grows with the first pixels scrolled away behind the edge, to its full length once that much is hidden
    /// (`fadeEdges(stage, scroll, …)` of DELOS for Android: the lists).
    case scrolled
    /// It thins out with the scroll left to the edge over [zone] stage pixels (at most the row's whole scroll), eased
    /// (``EdgeFadeMath/linked(distance:zone:)``), in step with the glide; a jump eases over ``FadeGrowth/jumpAnimation``.
    /// DELOS for Android's rows (`ScrollRow`, the stream dock, the home row, `tabScroll`: `edgeShows`). The edge's blur scales
    /// with its strength, so it never jumps off at an end.
    case linked(zone: Double)
    /// It is always whole, whatever the scroll (the compact letter picker's `fadeMask`).
    case always

    /// DELOS for Android's rows: `edgeShows()` over `EdgeFadeShow.ZONE`.
    static let row = FadeGrowth.linked(zone: EdgeFadeMath.zone)

    /// A jump's ease (`EdgeFadeShow.JUMP_SPEC`: `Motion.FADE` on `Motion.Ease`).
    static let jumpAnimation = Animation.timingCurve(0.25, 0.1, 0.25, 1, duration: Motion.fade / 1000)

    /// The fade a scroll view along [axis] gets unless told otherwise: DELOS for Android's rows thin theirs out with the
    /// scroll left to each end, its lists grow theirs with the scroll.
    static func standard(_ axis: Axis) -> FadeGrowth { axis == .horizontal ? .row : .scrolled }
}

/// The fading edges of a scroll view along [axis] (stage pixels): each edge fades where content lies behind it, as
/// [growth] says (``EdgeFadeMath``). Put on the `ScrollView` itself, whose geometry it reads.
private struct ScrollEdgeFade: ViewModifier {
    let axis: Axis
    let fades: FadeEdges
    let growth: FadeGrowth
    let bleed: Double
    let outset: Double
    let dissolve: Bool
    /// A layered glide of this scroll view (``ScrollGlide/layered``): while it runs the fade follows where it shows the content,
    /// which SwiftUI's scroll geometry does not see.
    let shift: GlideShift?
    /// The scroll view jumps with its focus and its content follows (``SettingsListTravel``): so does the fade.
    let travel: SettingsListTravel?
    let room: String?
    /// What its items dissolve by.
    @State var items: SpotFade
    @Environment(\.stage) private var stage
    @Environment(\.reducedMotion) private var reducedMotion
    @State private var hidden = Hidden()

    private struct Hidden: Equatable {
        var start = 0.0
        var end = 0.0
    }

    func body(content: Content) -> some View {
        let start = fades.start.points(stage), end = fades.end.points(stage)
        let horizontal = axis == .horizontal
        let whole = Hidden(start: start.solid, end: end.solid)
        if case .always = growth {
            content.modifier(EdgeFadeMask(
                hiddenStart: whole.start, hiddenEnd: whole.end, axis: axis, start: start, end: end,
                bleed: stage.px(bleed), outset: stage.px(outset), dissolve: dissolve, items: items, room: room))
        } else {
            // A layered glide's own frame: as the scroll geometry would give it there (the viewport's length cancels out)
            let gliding = shift.flatMap { $0.active ? $0 : nil }
            let shown = gliding.map { hidden(visibleStart: $0.offset, visibleEnd: $0.offset, contentLength: $0.maxOffset, whole: whole, start: start, end: end) }
            content
                .onScrollGeometryChange(for: Hidden.self) { geometry in
                    let visible = geometry.visibleRect
                    return hidden(visibleStart: horizontal ? visible.minX : visible.minY, visibleEnd: horizontal ? visible.maxX : visible.maxY,
                                  contentLength: horizontal ? geometry.contentSize.width : geometry.contentSize.height,
                                  whole: whole, start: start, end: end)
                } action: { old, now in
                    let jumps = abs(EdgeFadeMath.strength(hidden: now.start, length: whole.start) - EdgeFadeMath.strength(hidden: old.start, length: whole.start)) > EdgeFadeMath.jump
                        || abs(EdgeFadeMath.strength(hidden: now.end, length: whole.end) - EdgeFadeMath.strength(hidden: old.end, length: whole.end)) > EdgeFadeMath.jump
                    if case .linked = growth, jumps, !reducedMotion {
                        // A jump (a programmatic one, a wrap round the row) eases there; a glide is followed as it goes
                        withAnimation(FadeGrowth.jumpAnimation) { hidden = now }
                    } else if travel?.leads == true {
                        withAnimation(SettingsPlateGeometry.opening) { hidden = now }
                    } else {
                        // The fade follows the scroll as it is, never on an animation of its own
                        var still = Transaction()
                        still.disablesAnimations = true
                        withTransaction(still) { hidden = now }
                    }
                }
                // What the glide showed is where the scroll geometry takes over when it stops: no jump to ease there
                .onChange(of: shown) { _, now in
                    guard let now else { return }
                    var still = Transaction()
                    still.disablesAnimations = true
                    withTransaction(still) { hidden = now }
                }
                .modifier(EdgeFadeMask(
                    hiddenStart: (shown ?? hidden).start, hiddenEnd: (shown ?? hidden).end, axis: axis, start: start, end: end,
                    bleed: stage.px(bleed), outset: stage.px(outset), dissolve: dissolve, items: items, room: room))
        }
    }

    /// How much of each edge's fade shows for a viewport from [visibleStart] to [visibleEnd] over content [contentLength] long
    /// (points along the axis), as [growth] says.
    private func hidden(visibleStart: Double, visibleEnd: Double, contentLength: Double, whole: Hidden, start: FadeEdge, end: FadeEdge)
        -> Hidden
    {
        guard case .linked(let zone) = growth else {
            let amount = EdgeFadeMath.hidden(
                visibleStart: visibleStart, visibleEnd: visibleEnd, contentLength: contentLength, cap: (start.solid, end.solid))
            // Whole points: a fade that grows by less shows no difference, and the mask is not redrawn for it
            return Hidden(start: amount.start.rounded(), end: amount.end.rounded())
        }
        // A row that scrolls less than the zone reaches its full fade at its far end all the same
        let range = max(contentLength - (visibleEnd - visibleStart), 0)
        let zoneNow = min(stage.px(zone), range)
        let amount = EdgeFadeMath.hidden(
            visibleStart: visibleStart, visibleEnd: visibleEnd, contentLength: contentLength, cap: (zoneNow, zoneNow))
        // The edge's strength as the part of its whole fade shown (EdgeFadeMask's hidden), in hundredths
        func shown(_ distance: Double, _ solid: Double) -> Double {
            (EdgeFadeMath.linked(distance: distance.rounded(), zone: zoneNow) * 100).rounded() / 100 * solid
        }
        return Hidden(start: shown(amount.start, whole.start), end: shown(amount.end, whole.end))
    }
}

extension View {
    /// Fades the edges of the scroll view this is put on where content lies behind them (stage pixels; see
    /// ``EdgeFadeMath``), coming and going as [growth] says (by default a row's switches, a list's grows with the scroll):
    /// [bleed] is how far the mask reaches beyond the edges along [axis] (a scroll view that does not clip its content shows
    /// a ring or glow there), [outset] how far beyond its sides across it. Its items dissolve where they fade (``EdgeDissolve``,
    /// each by ``View/edgeDissolveItem(room:)``) unless [dissolve] is false: a whole-screen scroll (inside elements yes,
    /// whole-screen scroll no). [items]: a fade the items know already (Home's row).
    func scrollEdgeFade(_ axis: Axis, _ fades: FadeEdges, growth: FadeGrowth? = nil, bleed: Double = 0, outset: Double = 400,
                        dissolve: Bool = true, shift: GlideShift? = nil, travel: SettingsListTravel? = nil, room: String? = nil, items: SpotFade? = nil) -> some View
    {
        modifier(ScrollEdgeFade(axis: axis, fades: fades, growth: growth ?? .standard(axis), bleed: bleed, outset: outset,
                                dissolve: dissolve, shift: shift, travel: travel, room: room, items: items ?? SpotFade(axis)))
    }
}
