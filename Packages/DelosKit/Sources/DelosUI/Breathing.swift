import DelosCore
import SwiftUI

/// Breathing rows (Android `ui/Breathing.kt`; docs/DESIGN_SYSTEM.md, "Breathing row"; owner, 2026-12-15, prototype
/// `build/focus-row-protos`, variant A): a row or a stack of controls rests at its own design gap, never under the focus air
/// (``FocusSpacing/air``). When one of them takes the focus, the gaps beside it open just enough for its focus edge at the top
/// of its spring (``FocusLook/peakReach(_:)``) to keep the focus air from its neighbours; the group splits there and its parts
/// slide apart (``BreathAnchor``). Each element has one progress (0 at rest, 1 open) that opens in ``open`` ms on
/// ``Motion/easeOut`` and closes in ``close`` ms on ``Motion/easeInOut``, neither overshooting; a gap opens by the larger of
/// its two elements' progress times their ``target(_:size:rest:)``. The opening leads the element's own lit look (its ring
/// fades in over ``Motion/ringIn`` and it grows on the focus spring over ``Motion/focus``) and the closing trails it
/// shrinking back, so the focus air holds in every frame (`BreathingTests`).
enum Breathing {
    /// How fast a gap opens for a newly focused element: with its ring's fade-in, ahead of its lift.
    static let open = Motion.ringIn

    /// How fast it closes again: the focus spring's time, on ``Motion/easeInOut``, so it starts slower than the element
    /// shrinks back.
    static let close = Motion.focus

    /// A breathing group's resting gap: its design [gap], never under the focus air.
    static func rest(_ gap: Double) -> Double { max(gap, FocusSpacing.air) }

    /// How far a gap resting [rest] apart opens beside an element with [look], [size] long along the group's axis, when it
    /// has the focus: its edge at the spring's top keeps the focus air, whole stage pixels.
    static func target(_ look: FocusLook, size: Double, rest: Double) -> Double {
        max(0, (look.peakReach(size) + FocusSpacing.air - rest - 1e-3).rounded(.up))
    }

    /// The shift of each of a group's elements along its axis (stage px) when its gaps open by [openings] (one per gap,
    /// n − 1 for n elements): the group splits at every opened gap and keeps its [anchor] in place.
    static func shifts(_ openings: [Double], anchor: BreathAnchor) -> [Double] {
        let total = openings.reduce(0, +)
        var out: [Double] = []
        out.reserveCapacity(openings.count + 1)
        var before = 0.0
        for i in 0...openings.count {
            switch anchor {
            case .start: out.append(before)
            case .center: out.append(before - total / 2)
            case .end: out.append(before - total)
            }
            if i < openings.count { before += openings[i] }
        }
        return out
    }

    /// The openings of a group's gaps: gap j (between elements j and j + 1) opens by the larger of element j's [progress]
    /// times its target toward that gap ([after]) and element j + 1's toward it ([before]).
    static func openings(_ progress: [Double], before: [Double], after: [Double]) -> [Double] {
        guard progress.count > 1 else { return [] }
        return (0..<(progress.count - 1)).map { j in max(progress[j] * after[j], progress[j + 1] * before[j + 1]) }
    }

    /// Label slide-away (docs/DESIGN_SYSTEM.md, Patterns): how far a label that rests [air] stage px from where its element's
    /// focused outer edge will reach slides away while the element has the focus, so it keeps the focus air; 0 where it
    /// already does. Animate it with ``View/labelSlide(_:distance:duration:)``.
    static func labelSlide(air: Double) -> Double { max(0, FocusSpacing.air - air) }

    /// The animation of an element's breath toward [lit]: ``open`` on ease-out, ``close`` on ease-in-out; nil (a jump) with
    /// reduced motion.
    static func animation(lit: Bool, reduced: Bool) -> Animation? {
        if reduced { return nil }
        return lit ? Motion.out(open) : .timingCurve(0.42, 0, 0.58, 1, duration: close / 1000)
    }
}

/// Two neighbours of a breathing group that are not one ``FocusRow`` or ``FocusColumn`` (a dialog's last field over its
/// buttons; Android `BreathingPair`): the focus look of the one [before] and of the one [after] (nil: none, it never opens
/// the gap), their sizes along the axis and their design [gap].
struct BreathingPair: Equatable, Sendable {
    var before: FocusLook?
    var beforeSize: Double
    var after: FocusLook?
    var afterSize: Double
    var gap: Double

    /// The gap at rest.
    var rest: Double { Breathing.rest(gap) }

    /// How far the gap opens with the element before it at [beforeProgress] and the one after it at [afterProgress].
    func opening(_ beforeProgress: Double, _ afterProgress: Double) -> Double {
        max(before.map { beforeProgress * Breathing.target($0, size: beforeSize, rest: rest) } ?? 0,
            after.map { afterProgress * Breathing.target($0, size: afterSize, rest: rest) } ?? 0)
    }
}

/// Which part of a breathing group stays in place while its gaps open: its start (a column's top), its centre, or its end.
enum BreathAnchor: Sendable { case start, center, end }

// MARK: - Shared SwiftUI API

/// One element's breath as its group reads it: its focus look and its progress (0 at rest, 1 open), interpolated per frame.
struct BreathItem: Equatable {
    let look: FocusLook
    let progress: Double
}

private struct BreathItemKey: LayoutValueKey {
    static let defaultValue: BreathItem? = nil
}

private struct GapBeforeKey: LayoutValueKey {
    static let defaultValue: Double? = nil
}

/// What a breathing element tells its group: its focus look and whether it looks focused. A preference, not a layout value: it
/// reaches the group through every wrapper (``FocusItem`` reads its geometry, which stops layout values); the group's own
/// ``BreathChild`` turns it into the layout value its layout reads. A lit element wins over the others in the same child.
struct BreathSignal: Equatable {
    let look: FocusLook
    let lit: Bool
}

private struct BreathSignalKey: PreferenceKey {
    static let defaultValue: BreathSignal? = nil
    static func reduce(value: inout BreathSignal?, nextValue: () -> BreathSignal?) {
        if value?.lit != true, let next = nextValue() { value = next }
    }
}

/// Animates [progress] (0 or 1) and hands its value of each frame to [apply].
private struct BreathProgress<Out: View>: ViewModifier, Animatable {
    var progress: Double
    let apply: (AnyView, Double) -> Out
    nonisolated var animatableData: Double {
        get { progress }
        set { progress = newValue }
    }

    func body(content: Content) -> some View { apply(AnyView(content), progress) }
}

extension View {
    /// Makes this element one of a breathing group's (Android `Modifier.breathingItem`): [look] is its focus look, [lit]
    /// whether it looks focused. ``View/focusLook(_:scale:ring:glowBlur:glowY:corner:anchor:sweep:glowSpread:gap:)`` applies
    /// it itself.
    func breathingItem(_ look: FocusLook, lit: Bool) -> some View {
        preference(key: BreathSignalKey.self, value: BreathSignal(look: look, lit: lit))
    }

    /// The gap before this element in a ``FocusRow`` or ``FocusColumn`` (its rest, stage px), instead of the group's own
    /// (Android `Modifier.gapBefore`).
    func gapBefore(_ gap: Double) -> some View { layoutValue(key: GapBeforeKey.self, value: gap) }

    /// Runs [body] with the breath of [lit] of each frame (0 at rest, 1 open; ``Breathing/open`` / ``Breathing/close``):
    /// for a group placed by its own code (a dialog's footer under its last field, a strip under a toolbar). Android reads a
    /// `FocusBreath`'s progress; a SwiftUI view animates its own copy of the same curve.
    func breath<Out: View>(_ lit: Bool, @ViewBuilder _ body: @escaping (AnyView, Double) -> Out) -> some View {
        modifier(BreathReaderModifier(lit: lit, apply: body))
    }

    /// Moves this view by a [pair]'s opening along [axis] ([sign] −1: up or toward the start) while the element before the
    /// gap ([beforeLit]) or after it ([afterLit]) has the focus, each on its own breath curve (Android
    /// `BreathingPair.opening` read in placement).
    func breathingOffset(_ pair: BreathingPair, beforeLit: Bool, afterLit: Bool, axis: Axis = .vertical, sign: Double = 1) -> some View {
        modifier(BreathingPairModifier(pair: pair, beforeLit: beforeLit, afterLit: afterLit, axis: axis, sign: sign, space: nil))
    }

    /// Adds a [pair]'s opening as space on [edge] of this view (Android `Modifier.breathingSpace`): layout gives way, so
    /// what follows moves on.
    func breathingSpace(_ pair: BreathingPair, beforeLit: Bool, afterLit: Bool, edge: Edge) -> some View {
        modifier(BreathingPairModifier(pair: pair, beforeLit: beforeLit, afterLit: afterLit, axis: edge == .top || edge == .bottom ? .vertical : .horizontal,
                                       sign: 1, space: edge))
    }

    /// Label slide-away (Android `animateLabelSlide`): this label is drawn moved by [distance] stage px along [axis] while its
    /// element is [focused], in step with the element's growth ([duration], its focus duration) on ease-out, never
    /// overshooting; at once with reduced motion. Nothing else shifts.
    func labelSlide(_ focused: Bool, distance: Double, duration: Double = Motion.focus, axis: Axis = .vertical) -> some View {
        modifier(LabelSlideModifier(focused: focused, distance: distance, duration: duration, axis: axis))
    }
}

/// One child of a breathing group: it reads the child's ``BreathSignal`` and hands the group its breath of each frame as a layout
/// value (``Breathing/open`` on ease-out, ``Breathing/close`` on ease-in-out; reduced motion jumps).
private struct BreathChild: View {
    let subview: Subview
    @State private var signal: BreathSignal?
    @Environment(\.reducedMotion) private var reduced

    var body: some View {
        let lit = signal?.lit == true
        subview
            .onPreferenceChange(BreathSignalKey.self) { signal = $0 }
            .modifier(BreathItemValue(look: signal?.look, progress: lit ? 1 : 0))
            .animation(Breathing.animation(lit: lit, reduced: reduced), value: lit)
    }
}

/// The breath of a child as its group's layout value, interpolated per frame.
private struct BreathItemValue: ViewModifier, Animatable {
    let look: FocusLook?
    var progress: Double
    nonisolated var animatableData: Double {
        get { progress }
        set { progress = newValue }
    }

    func body(content: Content) -> some View {
        content.layoutValue(key: BreathItemKey.self, value: look.map { BreathItem(look: $0, progress: progress) })
    }
}

private struct BreathReaderModifier<Out: View>: ViewModifier {
    let lit: Bool
    let apply: (AnyView, Double) -> Out
    @Environment(\.reducedMotion) private var reduced

    func body(content: Content) -> some View {
        content.animation(Breathing.animation(lit: lit, reduced: reduced)) {
            $0.modifier(BreathProgress(progress: lit ? 1 : 0, apply: apply))
        }
    }
}

private struct BreathingPairModifier: ViewModifier {
    let pair: BreathingPair
    let beforeLit: Bool
    let afterLit: Bool
    let axis: Axis
    let sign: Double
    let space: Edge?
    @Environment(\.stage) private var stage

    func body(content: Content) -> some View {
        content.breath(beforeLit) { view, before in
            view.breath(afterLit) { inner, after in
                let open = stage.px(pair.opening(before, after))
                if let space {
                    inner.padding(Edge.Set(space), open)
                } else {
                    inner.offset(x: axis == .horizontal ? sign * open : 0, y: axis == .vertical ? sign * open : 0)
                }
            }
        }
    }
}

private struct LabelSlideModifier: ViewModifier {
    let focused: Bool
    let distance: Double
    let duration: Double
    let axis: Axis
    @Environment(\.stage) private var stage
    @Environment(\.reducedMotion) private var reduced

    func body(content: Content) -> some View {
        let d = focused ? stage.px(distance) : 0
        content
            .offset(x: axis == .horizontal ? d : 0, y: axis == .vertical ? d : 0)
            .animation(reduced ? nil : Motion.out(duration), value: focused)
    }
}

/// A breathing row (Android `FocusRow`, ui/Breathing.kt): its children [gap] apart at rest (never under the focus air where
/// one has a focus look; a child's own ``View/gapBefore(_:)`` overrides it), centred vertically; a child with a focus look
/// (``View/focusLook(_:scale:ring:glowBlur:glowY:corner:anchor:sweep:glowSpread:gap:)``, ``View/breathingItem(_:lit:)``)
/// opens the gaps beside it while it has the focus, and the row keeps its [anchor] in place. The row as a whole is a
/// breathing element of the group it stands in with [look].
struct FocusRow<Content: View>: View {
    var look: FocusLook = FocusSpacing.pill
    let gap: Double
    var anchor: BreathAnchor = .center
    @ViewBuilder let content: Content

    init(_ look: FocusLook = FocusSpacing.pill, gap: Double, anchor: BreathAnchor = .center, @ViewBuilder content: () -> Content) {
        self.look = look
        self.gap = gap
        self.anchor = anchor
        self.content = content()
    }

    var body: some View {
        BreathingGroup(horizontal: true, look: look, gap: gap, anchor: anchor, alignment: .center) { content }
    }
}

/// A breathing column (Android `FocusColumn`): ``FocusRow`` on the vertical axis. A gap between two children without a focus
/// look keeps its own value, under the focus air too (a title over its note); by default its top stays, so only what is
/// under a focused element moves down.
struct FocusColumn<Content: View>: View {
    let gap: Double
    var alignment: HorizontalAlignment = .center
    var anchor: BreathAnchor = .start
    var look: FocusLook = FocusSpacing.pill
    @ViewBuilder let content: Content

    init(gap: Double, alignment: HorizontalAlignment = .center, anchor: BreathAnchor = .start, look: FocusLook = FocusSpacing.pill,
         @ViewBuilder content: () -> Content) {
        self.gap = gap
        self.alignment = alignment
        self.anchor = anchor
        self.look = look
        self.content = content()
    }

    var body: some View {
        BreathingGroup(horizontal: false, look: look, gap: gap, anchor: anchor, alignment: alignment) { content }
    }
}

/// The row or column of ``FocusRow`` and ``FocusColumn``, itself a breathing element lit while anything in it is.
private struct BreathingGroup<Content: View>: View {
    let horizontal: Bool
    let look: FocusLook
    let gap: Double
    let anchor: BreathAnchor
    let alignment: HorizontalAlignment
    @ViewBuilder let content: Content
    @Environment(\.stage) private var stage
    @State private var lit = false

    var body: some View {
        BreathingLayout(horizontal: horizontal, gap: gap, anchor: anchor, alignment: alignment, unit: stage.px(1)) {
            ForEach(subviews: content) { BreathChild(subview: $0) }
        }
        .onPreferenceChange(BreathSignalKey.self) { lit = $0?.lit == true }
        // The group as a whole is a breathing element of the group around it (its own signal replaces its children's)
        .breathingItem(look, lit: lit)
    }
}

/// The arithmetic of a breathing group for laid-out children of [along] stage px with the breath [items] and own gaps
/// [gapsBefore] (Android `BreathingGroup`'s measure block): each gap's rest, and each child's shift now.
struct BreathingPlan: Equatable {
    let rests: [Double]
    let shifts: [Double]

    init(along: [Double], items: [BreathItem?], gapsBefore: [Double?], gap: Double, anchor: BreathAnchor) {
        let n = along.count
        rests = (0..<max(n - 1, 0)).map { j in
            let own = gapsBefore[j + 1] ?? gap
            return items[j] != nil || items[j + 1] != nil ? Breathing.rest(own) : own
        }
        let rests = self.rests
        let before = (0..<n).map { i in i == 0 ? 0 : items[i].map { Breathing.target($0.look, size: along[i], rest: rests[i - 1]) } ?? 0 }
        let after = (0..<n).map { i in i == n - 1 ? 0 : items[i].map { Breathing.target($0.look, size: along[i], rest: rests[i]) } ?? 0 }
        let progress = items.map { $0?.progress ?? 0 }
        shifts = n == 0 ? [] : Breathing.shifts(Breathing.openings(progress, before: before, after: after), anchor: anchor)
    }
}

private struct BreathingLayout: Layout {
    let horizontal: Bool
    let gap: Double
    let anchor: BreathAnchor
    let alignment: HorizontalAlignment
    /// Points per stage pixel.
    let unit: Double

    private func plan(_ sizes: [CGSize], _ subviews: Subviews) -> BreathingPlan {
        BreathingPlan(along: sizes.map { (horizontal ? $0.width : $0.height) / unit }, items: subviews.map { $0[BreathItemKey.self] },
                      gapsBefore: subviews.map { $0[GapBeforeKey.self] }, gap: gap, anchor: anchor)
    }

    private func spaces(_ plan: BreathingPlan) -> [Double] { plan.rests.map { ($0 * unit).rounded(.up) } }

    /// The children's sizes: a column offers each its own width, so a child that wraps (the overview's ratings, a tag flow) is
    /// measured at the lines it is drawn in. Measured unbounded, the ratings counted one line, were placed at that line's width,
    /// wrapped the age badge to a second line in placement and ran under Play (owner's Mac, 2026-12-16).
    private func measure(_ subviews: Subviews, width: CGFloat?) -> [CGSize] {
        let offer = horizontal || width == nil || !(width?.isFinite ?? false) ? ProposedViewSize.unspecified : ProposedViewSize(width: width, height: nil)
        return subviews.map { $0.sizeThatFits(offer) }
    }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let sizes = measure(subviews, width: proposal.width)
        let main = (horizontal ? sizes.map(\.width) : sizes.map(\.height)).reduce(0, +) + spaces(plan(sizes, subviews)).reduce(0, +)
        let cross = (horizontal ? sizes.map(\.height) : sizes.map(\.width)).max() ?? 0
        return horizontal ? CGSize(width: main, height: cross) : CGSize(width: cross, height: main)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        let sizes = measure(subviews, width: bounds.width)
        // Read here, in placement: a frame of the breath places the children again
        let plan = plan(sizes, subviews)
        let spaces = spaces(plan)
        var at = horizontal ? bounds.minX : bounds.minY
        for (i, s) in subviews.enumerated() {
            let size = sizes[i]
            let moved = at + plan.shifts[i] * unit
            if horizontal {
                s.place(at: CGPoint(x: moved, y: bounds.midY - size.height / 2), proposal: ProposedViewSize(size))
                at += size.width + (i < spaces.count ? spaces[i] : 0)
            } else {
                let x: Double = switch alignment {
                case .leading: bounds.minX
                case .trailing: bounds.maxX - size.width
                default: bounds.midX - size.width / 2
                }
                s.place(at: CGPoint(x: x, y: moved), proposal: ProposedViewSize(size))
                at += size.height + (i < spaces.count ? spaces[i] : 0)
            }
        }
    }
}
