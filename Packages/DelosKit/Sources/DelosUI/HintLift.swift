import SwiftUI

/// The element a first-use hint points at, lifted above its scrim (`HintLift.kt · HintLifts`; docs/DESIGN_SYSTEM.md, Patterns, "Lift
/// above a scrim"; owner, 2026-12-18: elements are lifted, never cut out): its bounds as laid out (none of its own effects applied) and
/// a second rendering of it, which the hint layer draws again above its scrim at those bounds. SwiftUI cannot draw a view's rendering a
/// second time (Compose records it into a layer), so the copy is a second instance made from the element's current values: the element
/// gives it ([HintLift]'s `copy`) with no state of its own that could lag (Home's cover passes its decoded art and its animation's state).
struct HintLiftValue {
    /// Which element it is: a new one (the focus moved to the next cover) is a new copy.
    let id: AnyHashable
    let bounds: Anchor<CGRect>
    let copy: AnyView
    /// Where the card aims, from the bounds resolved in the hint layer (points); Home's cover grows them by its focus scale once.
    let aim: (CGRect) -> CGRect
}

/// What an element is lifted for (`HintLift.kt · HintLifts.Slot`): a kind's hint, as its anchor or as the anchor it points at instead
/// while its own is out of sight ([alternate]: Game info's About heading where the cue lies below a tablet's screen).
struct HintLiftSlot: Hashable {
    let kind: HintKind
    var alternate = false

    init(_ kind: HintKind, alternate: Bool = false) {
        self.kind = kind
        self.alternate = alternate
    }
}

/// The lifted elements on screen, by what they are lifted for (`HintLift.kt · HintLifts`).
struct HintLiftKey: PreferenceKey {
    static var defaultValue: [HintLiftSlot: HintLiftValue] { [:] }
    static func reduce(value: inout [HintLiftSlot: HintLiftValue], nextValue: () -> [HintLiftSlot: HintLiftValue]) {
        value.merge(nextValue(), uniquingKeysWith: { _, new in new })
    }
}

extension EnvironmentValues {
    /// Inside a lifted copy (``HintLift``): an element skips what only the original may do (its own lift, writes to shared state).
    @Entry var hintLiftCopy = false
    /// The copy is of an element that took the hint's lift while the hint shows (the focus moved on): it enters as the original does.
    @Entry var hintLiftEnters = false
}

/// A lifted copy of a focusable element: [content] gets the focus look's state. Where the element took the lift while the hint shows
/// (``EnvironmentValues/hintLiftEnters``), the copy starts unfocused and takes the focus at once, so its focus spring runs with the
/// original's instead of jumping to its end; else it starts focused, as the original stands.
struct HintLiftFocus<Content: View>: View {
    @ViewBuilder let content: (Bool) -> Content
    @Environment(\.hintLiftEnters) private var enters
    @State private var entered = false

    var body: some View {
        content(!enters || entered)
            .onAppear { entered = true }
    }
}

/// Marks the element the first-use hint of [kind] points at (`HintLift.kt · Modifier.hintLift`): while [enabled], the hint layer draws
/// [copy] again above its scrim, exactly over [content] (its bounds as laid out: wrap the element outside its own focus look, so the
/// look's scale is applied once, by the copy itself). The copy takes no input and is hidden from accessibility; the original stays
/// where it is, keeps the focus and takes the input. The element must lie fully in view (the copy is not clipped by its parents).
struct HintLift<Content: View, Copy: View>: View {
    let kind: HintKind
    var alternate = false
    var enabled = true
    var id: AnyHashable
    var aim: (CGRect) -> CGRect = { $0 }
    let content: Content
    let copy: Copy
    @Environment(\.hintLiftCopy) private var inCopy

    init(_ kind: HintKind, alternate: Bool = false, enabled: Bool = true, id: AnyHashable = 0, aim: @escaping (CGRect) -> CGRect = { $0 },
         @ViewBuilder content: () -> Content, @ViewBuilder copy: () -> Copy) {
        self.kind = kind
        self.alternate = alternate
        self.enabled = enabled
        self.id = id
        self.aim = aim
        self.content = content()
        self.copy = copy()
    }

    var body: some View {
        content.anchorPreference(key: HintLiftKey.self, value: .bounds) { bounds in
            guard enabled, !inCopy else { return [:] }
            return [HintLiftSlot(kind, alternate: alternate): HintLiftValue(id: id, bounds: bounds, copy: AnyView(copy.environment(\.hintLiftCopy, true)), aim: aim)]
        }
    }
}

extension HintLift where Copy == Content {
    /// An element without state of its own: its copy is the same view again.
    init(_ kind: HintKind, alternate: Bool = false, enabled: Bool = true, id: AnyHashable = 0, aim: @escaping (CGRect) -> CGRect = { $0 },
         @ViewBuilder content: () -> Content) {
        self.init(kind, alternate: alternate, enabled: enabled, id: id, aim: aim, content: content, copy: content)
    }
}

/// The hint layer's scrim with the lifted element above it (`HintLift.kt · HintLiftLayer`; the order is the pattern's: scrim, copy,
/// then the card over both): [dim] black over the whole layer and [lift]'s copy at its element's bounds, ring and glow included.
struct HintLiftLayer: View {
    let dim: Double
    let lift: HintLiftValue?
    /// The element lifted when the layer appeared: another one later is one the focus moved to (``HintLiftFocus``).
    @State private var first: AnyHashable?

    var body: some View {
        GeometryReader { proxy in
            ZStack(alignment: .topLeading) {
                Color.black.opacity(dim).duoBleed()
                if let lift {
                    let r = proxy[lift.bounds]
                    lift.copy
                        .environment(\.hintLiftEnters, first != nil && lift.id != first)
                        // The original's border under the scrim stands still, and this one as that does
                        .wavesStill(under: true)
                        .frame(width: r.width, height: r.height)
                        .offset(x: r.minX, y: r.minY)
                        .id(lift.id)
                }
            }
        }
        .onAppear { first = lift?.id }
        .onChange(of: lift?.id) { _, id in if first == nil { first = id } }
        .ignoresSafeArea()
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}
