import DelosMercury
import Observation
import SwiftUI

/// Session memory, not a profile preference or a value restored after relaunch.
@MainActor
@Observable
final class SettingsSession {
    /// A PC's.
    static let shared = SettingsSession()
    private static var consoles: [PlatformSide: SettingsSession] = [:]
    /// Where the settings of [side] were left.
    static func of(_ side: PlatformSide) -> SettingsSession {
        if side == .pc { return shared }
        if let kept = consoles[side] { return kept }
        let made = SettingsSession()
        consoles[side] = made
        return made
    }
    var tab = SettingsTab.stream
    /// Where the screen stands inside that tab, for its return from a screen it opened.
    var place = SettingsPlace()

    func opening(_ explicit: SettingsTab? = nil, on side: PlatformSide = .pc) -> SettingsTab {
        let requested = explicit ?? tab
        return SettingsTab.on(side).contains(requested) ? requested : .stream
    }
}

enum SettingsPlateGeometry {
    static let duration = 0.520
    /// The focus lift of a settings row with the shared plate (``SettingRowView``, `ROW_FOCUS_SCALE` of DELOS for Android); the
    /// plate around it is this much bigger than the row ([target]: 1 % on every side).
    static let focusScale = 1.02

    /// The one movement of iPhone Duo's lists, whose focused row opens: the plate, the rows that open, close and make room, and the list's scroll.
    /// Every one of them starts in the same frame and goes the same share of its way in every frame, so none of them may have a curve of its own.
    static let opening = Animation.timingCurve(0.3, 1, 0.42, 1, duration: duration)

    /// RowGlide.focus: the ring fades in over 120 ms; blur waits 70 ms for the next row, then fades over Motion.FADE (CSS ease).
    static func fade(in shown: Bool) -> Animation {
        shown ? .timingCurve(0.25, 0.1, 0.25, 1, duration: 0.12) : .timingCurve(0.25, 0.1, 0.25, 1, duration: Motion.fade / 1000).delay(0.07)
    }

    static func target(_ row: CGRect) -> CGRect {
        guard row.width > 0, row.height > 0 else { return .zero }
        return row.insetBy(dx: -row.width * 0.01, dy: -row.height * 0.01)
    }

    /// The plate's own scale while its row is [pressed] (`RowGlideMotion.pressedScale` of DELOS for Android): the row drops its
    /// lift and squeezes to ``Motion/pressScale``, the plate around it shrinks from [focusScale] to the same size, so plate, ring
    /// and row press as one.
    static func pressScale(pressed: Bool) -> Double {
        pressed ? Motion.pressScale / focusScale : 1
    }
}

struct SettingsRowAnchor {
    let bounds: Anchor<CGRect>
    let entrance: EntrancePresentation?
    /// The row is pressed (``EnvironmentValues/pressed``): the plate presses with it.
    let pressed: Bool
    /// The row's own ring and glow colour (a risky setting's ``StatusColors/danger``); nil: the palette's accent (RowGlide.kt
    /// `tint`).
    var tint: RGBA? = nil
}

struct SettingsRowAnchors: PreferenceKey {
    static var defaultValue: [String: SettingsRowAnchor] { [:] }
    static func reduce(value: inout [String: SettingsRowAnchor], nextValue: () -> [String: SettingsRowAnchor]) {
        value.merge(nextValue(), uniquingKeysWith: { _, new in new })
    }
}

/// A row's own entrance, told out of it to its ``SettingsRowTarget``.
private struct SettingsRowEntrance: PreferenceKey {
    static var defaultValue: EntrancePresentation? { nil }
    static func reduce(value: inout EntrancePresentation?, nextValue: () -> EntrancePresentation?) { value = value ?? nextValue() }
}

/// Inside a row's entrance: tells it to the ``SettingsRowTarget`` around it.
struct SettingsRowEnters: ViewModifier {
    @Environment(\.entrancePresentation) private var entrance

    func body(content: Content) -> some View { content.preference(key: SettingsRowEntrance.self, value: entrance) }
}

/// Where the shared plate goes for a row while it has the focus. Outside of the row's entrance, whose rise would move the plate's target: the plate rises with the row by
/// itself (``SettingsPlateEntrance``). The bounds are the row's at rest: the focus item's press (``View/pressLook(_:)``) squeezes the row around them,
/// which would move the plate's target and send the plate gliding after it (520 ms, behind the row's 120 ms squeeze), so the press is undone here on the
/// same spring and the plate presses itself with the row (``SettingsPlateGeometry/pressScale(pressed:)``).
struct SettingsRowTarget: ViewModifier {
    let id: String
    var tint: RGBA? = nil
    @Environment(\.pressed) private var pressed
    @Environment(\.itemFocused) private var focused
    @Environment(\.reducedMotion) private var reduced
    @Environment(\.rowCarriesHelp) private var opens

    func body(content: Content) -> some View {
        content.backgroundPreferenceValue(SettingsRowEntrance.self) { entrance in
            // The focused row alone: an anchor is another one at every frame of a scroll, and with it all that gathers them. Where the focused
            // row opens, the list draws a group behind the others too (``DuoRows``)
            if opens || focused != false {
                Color.clear
                    .anchorPreference(key: SettingsRowAnchors.self, value: .bounds) {
                        [id: SettingsRowAnchor(bounds: $0, entrance: entrance, pressed: pressed, tint: tint)]
                    }
                    // Of the press alone: a tap that also opens the row (iPhone Duo) must not open it on the press's spring
                    .animation(.focusScale(pressed: pressed, reduced: reduced)) { $0.scaleEffect(pressed ? 1 / Motion.pressScale : 1) }
            }
        }
    }
}

/// The plate of a row whose list has no shared one.
struct SettingsRowPlate: View {
    let focused: Bool
    var tint: RGBA? = nil
    @Environment(\.delosColors) private var colors
    @Environment(\.stage) private var stage

    var body: some View {
        RowPlateFill()
            .background { GeometryReader { PlateGlow(size: $0.size, tint: tint) } }
            .opacity(focused ? 1 : 0)
            .overlay { FocusBorder(corner: stage.px(24), band: 3, drops: Mercury.row, color: tint, shown: focused) }
    }
}

/// The shared plate comes in with the row it stands on, on the row's own clock: it rises and fades as the row does, but outside of the row. In the row's
/// fading layer Liquid Glass sees no background and is dark until the layer is gone (owner, 2026-12-30: the first row's plate was dark, then
/// changed to the palette's).
struct SettingsPlateEntrance: ViewModifier {
    let entrance: EntrancePresentation?
    /// The entrance the plate has come in with.
    @State private var came: ObjectIdentifier?
    @Environment(\.reducedMotion) private var reduced
    @Environment(\.stage) private var stage

    func body(content: Content) -> some View {
        let id = entrance.map(ObjectIdentifier.init), shown = entrance?.active != true || came == id
        content
            .opacity(shown ? 1 : 0)
            .offset(y: shown || reduced ? 0 : stage.px(Motion.rise))
            .onChange(of: entrance?.starts, initial: true) { _, starts in
                guard let starts, entrance?.active == true, came != id else { return }
                withAnimation(Motion.rowEntrance.delay(max(starts - EntranceWindow.uptime(), 0) / 1000)) { came = id }
            }
    }
}

/// The face of a settings row's plate: glass, on iPhone Duo a plain one. Inside the list, whose edges dissolve and whose tabs turn, Liquid Glass
/// now and then showed its raw picture there (red, green or yellow) or nothing.
private struct RowPlateFill: View {
    @Environment(\.duo) private var duo
    @Environment(\.delosColors) private var colors
    @Environment(\.stage) private var stage

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: stage.px(24))
        if duo == nil { GlidingGlass(shape: shape, tint: colors.surface2) } else { shape.fill(GlassDetail.plate(colors.surface2, role: .panel, scrim: nil).color) }
    }
}

/// The focus plate as drawn: its glass, the ring and the glow, [size] points large.
struct PlateSurface: View {
    let size: CGSize
    let tint: RGBA?
    /// The row it is on (``FocusBorder/key``), and whether a row has it at all.
    let row: String?
    let shown: Bool
    @Environment(\.stage) private var stage

    var body: some View {
        DuoSized(rest: size) { size in
            RowPlateFill()
                .overlay { FocusBorder(corner: stage.px(24), band: 3, drops: Mercury.row, color: tint, shown: shown, key: row) }
                .background { PlateGlow(size: size, tint: tint) }
                .frame(width: size.width, height: size.height)
        }
        .duoTravel("plate", told: true)
    }
}

/// Over the first row and under the last one in a settings list's content, stage pixels: room for the plate and its glow, and for the last row to come
/// up from the faded edge. ``side``: the plate's room at both sides of the rows. ``layer``: what a row draws beyond itself in its dissolve's layer, its
/// lift and an attached row's connector: the plate, its ring and its glow are the list's, and each larger layer is drawn anew at every frame of a scroll.
enum SettingsRowsRoom {
    static let layer = 24.0
    static let top = 14.0, bottom = 140.0, side = 18.0
}

/// The rows of a settings list with the plate behind the focused one, which follows the focus by itself: a gliding plate
/// (``SettingsFocusPlate``), or, where the focused row opens, one that is laid out with the rows (``DuoRows``).
struct SettingsRows<Content: View>: View {
    let rows: [SettingRow]
    let focus: FocusModel
    /// Whether anybody sees the list (``SettingsTabPages``): unseen, the plate is on its row at once.
    var seen: @MainActor () -> Bool = { true }
    @ViewBuilder let content: Content
    @Environment(\.rowCarriesHelp) private var rowCarriesHelp
    @Environment(\.stage) private var stage

    var body: some View {
        list.duoRoom(SettingsListScroll.room)
    }

    @ViewBuilder private var list: some View {
        if rowCarriesHelp {
            DuoRows(rows: rows, focus: focus) { content }
        } else {
            VStack(alignment: .leading, spacing: stage.px(SettingsLayout.rowGap(stage))) { content }
                .backgroundPreferenceValue(SettingsRowAnchors.self) { anchors in
                    GeometryReader { proxy in GlidingPlate(focus: focus, seen: seen, anchors: anchors, proxy: proxy) }
                }
        }
    }

    /// Only this follows the focus, not the rows.
    private struct GlidingPlate: View {
        let focus: FocusModel
        let seen: @MainActor () -> Bool
        let anchors: [String: SettingsRowAnchor]
        let proxy: GeometryProxy

        var body: some View { SettingsFocusPlate(focus.focused as? String, anchors, in: proxy, glides: seen()) }
    }
}

/// Lives in the scrolling content's coordinate system: scrolling carries the plate with its target row.
struct SettingsFocusPlate: View {
    let row: String?
    let target: CGRect?
    let entrance: EntrancePresentation?
    let pressed: Bool
    let tint: RGBA?
    /// False: it is on its row at once.
    let glides: Bool
    @State private var previous: CGRect?
    /// The entrances of its rows that have ended (``EntrancePresentation/whenFinished(_:)``).
    @State private var ended = 0
    /// On its way to another row, and what ends it (``GlidingGlass``).
    @State private var gliding = false
    @State private var arrival: Task<Void, Never>?
    /// iPhone Duo's layout the plate came to rest in. In another one its row changes with the picture, and a glide of the plate's own would lag.
    @State private var rested: Duo?
    @Environment(\.duo) private var duo
    @Environment(\.delosColors) private var colors
    @Environment(\.stage) private var stage
    @Environment(\.reducedMotion) private var reduced

    /// The plate on the focused row [id] of [anchors] (nil: no row has the focus), in the scrolling content's [proxy].
    init(_ id: String?, _ anchors: [String: SettingsRowAnchor], in proxy: GeometryProxy, glides: Bool = true) {
        let anchor = id.flatMap { anchors[$0] }
        self.glides = glides
        row = id
        target = anchor.map { SettingsPlateGeometry.target(proxy[$0.bounds]) }
        entrance = anchor?.entrance
        pressed = anchor?.pressed == true
        tint = anchor?.tint
    }

    var body: some View {
        let follows = duo != rested, _ = ended
        Group {
            if let frame = target ?? previous {
                PlateSurface(size: frame.size, tint: tint, row: row, shown: target != nil)
                    // The row's press, on the row's own spring (``View/pressLook(_:)``): plate, ring and row squeeze as one
                    .scaleEffect(SettingsPlateGeometry.pressScale(pressed: pressed))
                    .animation(.focusScale(pressed: pressed, reduced: reduced), value: pressed)
                    .position(x: frame.midX, y: frame.midY)
                    // RowGlide.kt and Motion.kt: ROW_FOCUS / Glide, not the per-item focus spring.
                    .animation(!glides || reduced || follows || entrance?.active == true ? nil : .timingCurve(0.3, 1.22, 0.42, 1, duration: SettingsPlateGeometry.duration), value: target)
                    .opacity(target == nil ? 0 : 1)
                    .animation(glides ? SettingsPlateGeometry.fade(in: target != nil) : nil, value: target != nil)
            }
        }
        .modifier(SettingsPlateEntrance(entrance: entrance))
        .transformEnvironment(\.gliding) { [gliding] in $0 = $0 || gliding }
        .task(id: duo) {
            if rested != nil { try? await Task.sleep(for: .seconds(DuoMotion.longest)) }
            if !Task.isCancelled { rested = duo }
        }
        .onChange(of: entrance.map(ObjectIdentifier.init), initial: true) { entrance?.whenFinished { ended += 1 } }
        .onChange(of: target, initial: true) { _, frame in
            guard let frame else { return }
            if previous != nil, glides { glide() }
            previous = frame
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }

    private func glide() {
        guard LightLook.on, !reduced else { return }
        if !gliding { gliding = true }
        arrival?.cancel()
        arrival = Task {
            try? await Task.sleep(for: .seconds(SettingsPlateGeometry.duration))
            if !Task.isCancelled { gliding = false }
        }
    }
}

extension EnvironmentValues {
    /// The surfaces here glide now (``GlidingGlass``).
    @Entry var gliding = false
}

/// The panel glass of a surface that glides at times (``EnvironmentValues/gliding``): the settings' focus plate, whose size changes at
/// every frame between rows of unlike height, and their help panel, which slides with a tab's turn. At rest a ``GlassShape``. An Apple
/// TV's ``GlassPlate`` strokes its edge with a gradient, which Core Graphics draws on the main thread, anew at every size and place
/// (DELOS-apple#93): while it glides the same edge is a plain stroke under a gradient mask, which the render server sizes and places by
/// itself.
struct GlidingGlass<S: InsettableShape>: View {
    let shape: S
    let tint: RGBA
    @Environment(\.gliding) private var gliding
    @Environment(\.glassFlat) private var flat
    @Environment(\.glassOverMedia) private var overMedia
    @Environment(\.stage) private var stage

    var body: some View {
        if gliding, LightLook.on, !flat, !overMedia {
            let line = Double(stage.px(1.5))
            // How far the mask reaches past the shape: half of the line lies outside it, and the mask's own soft ends stay off the line
            let past = line / 2 + 2
            shape.fill(GlassDetail.plate(tint, role: .panel, scrim: nil).color)
                .overlay {
                    shape.stroke(.white, lineWidth: line).mask {
                        // As ``GlassPlate``'s edge, whose gradient spans the shape
                        GeometryReader { proxy in
                            let whole = max(proxy.size.height, 1)
                            LinearGradient(stops: GlassDetail.edge.map {
                                .init(color: .black.opacity($0.opacity), location: ($0.location * (whole - 2 * past) + past) / whole)
                            }, startPoint: .top, endPoint: .bottom)
                        }
                        .padding(-past)
                    }
                }
                .transition(.identity)
        } else {
            GlassShape(shape, tint: tint, role: .panel).transition(.identity)
        }
    }
}

/// The glow of a focused settings row (`FocusGlow(offsetY = 20, blur = 50, spread = -24)` of DELOS for Android): the plate
/// shrunk by the spread, blurred (CSS blur 50 = a Gaussian of 25), moved 20 down, and drawn only outside the plate, so its
/// translucent fill is not darkened.
struct PlateGlow: View {
    let size: CGSize
    var corner = 24.0
    /// The glow's colour at the palette glow's alpha; nil: the palette's glow.
    var tint: RGBA? = nil
    @Environment(\.delosColors) private var colors
    @Environment(\.stage) private var stage

    var body: some View {
        // The light look has the plate and its ring alone: the blur and its mask were drawn again at every frame the plate glides
        if !LightLook.on { glow }
    }

    private var glow: some View {
        let spread = stage.px(24), radius = stage.px(corner)
        let glow = tint.map { RGBA(red: $0.red, green: $0.green, blue: $0.blue, alpha: colors.glow.alpha) } ?? colors.glow
        return RoundedRectangle(cornerRadius: max(radius - spread, 0))
            .fill(glow.color)
            .frame(width: max(size.width - 2 * spread, 0), height: max(size.height - 2 * spread, 0))
            .blur(radius: stage.px(25))
            .offset(y: stage.px(20))
            .frame(width: size.width, height: size.height)
            .mask {
                ZStack {
                    Rectangle().fill(.black).frame(width: size.width + stage.px(400), height: size.height + stage.px(400))
                    RoundedRectangle(cornerRadius: radius).fill(.black).frame(width: size.width, height: size.height).blendMode(.destinationOut)
                }
                .compositingGroup()
            }
            .allowsHitTesting(false)
    }
}

enum ScreenMotion {
    static let enter = 0.560
    static let fade = 0.280
    static let exit = 0.240
    static let scale = 1.035

    // MotionKit.kt:553–558: separate opacity/scale clocks, including the outward exit scale.
    static var fadeIn: Animation { .timingCurve(0.25, 0.1, 0.25, 1, duration: fade) }
    static var fadeOut: Animation { .timingCurve(0.25, 0.1, 0.25, 1, duration: exit) }
    static var scaleIn: Animation { .timingCurve(0.16, 1, 0.3, 1, duration: enter) }
    static var scaleOut: Animation { .timingCurve(0.5, 0, 0.75, 0, duration: exit) }

    /// A screen that stays goes out and comes in by the same clocks (``KeptScreenMotion``).
    static func transition(reduced: Bool) -> AnyTransition {
        let enters = AnyTransition.opacity.animation(fadeIn), leaves = AnyTransition.opacity.animation(fadeOut)
        if reduced { return .asymmetric(insertion: enters, removal: leaves) }
        return .asymmetric(
            insertion: enters.combined(with: .scale(scale: scale).animation(scaleIn)),
            removal: leaves.combined(with: .scale(scale: scale).animation(scaleOut)))
    }
}

extension Stage {
    /// Stage pixels of a non-text element, scaled by ``compactScale`` (`cpx` of DELOS for Android: the same as `px` on every
    /// shape but the compact one).
    func cpx(_ value: Double) -> CGFloat { px(value * compactScale) }

    /// Like ``cpx(_:)`` but never under 64 stage px: for a row or a button that is touched or focused (`targetPx`).
    func targetPx(_ value: Double) -> CGFloat { px(max(value * compactScale, min(value, 64))) }
}

/// What a scrolling settings list reports of itself.
struct SettingsScrollMetrics: Equatable {
    var offset = 0.0
    var viewport = 0.0
    var content = 0.0
    var maxOffset: Double { max(content - viewport, 0) }
}

/// The bring-into-view scroll of the focus-driven lists (`MarginBringIntoView` and `ListScrollMotion` of DELOS for Android):
/// the focused row is kept [before] / [after] stage pixels inside the viewport's edges (clear of the faded edges) and the
/// list scrolls only when the row would leave that safe area, on a critically damped spring whose rate follows the distance
/// still to go: a step of one row settles in 600 ms, a jump of 700 px or more in 950 ms.
enum SettingsScrollMotion {
    static let nearMs = 600.0, farMs = 950.0, nearPx = 90.0, farPx = 700.0
    /// ωt at which a critically damped spring is within 2 % of its target.
    static let settleTurns = 5.83

    static func settleMillis(distance: Double) -> Double {
        let t = min(max((distance - nearPx) / (farPx - nearPx), 0), 1)
        return nearMs + (farMs - nearMs) * t
    }

    /// The scroll offset that brings a row spanning [rowTop]…[rowBottom] (content points) into the safe area, or nil when
    /// it is inside already. [current] is the offset the list is scrolling to (or rests at). A scroll that would stop
    /// less than its margin short of the list's end goes to the end, and one that would stop less than [before] short of
    /// the start goes to the start, as long as the row keeps its margins there: the list then has nothing left behind that
    /// edge, so its fade is gone and the row's plate and glow show whole (owner, 2026-12-13: the last row's glow sat in the
    /// bottom fade, the list stopping 30 px short of its end; `MarginBringIntoView.toEnds` of DELOS for Android).
    static func target(rowTop: Double, rowBottom: Double, current: Double, viewport: Double, maxOffset: Double, before: Double, after: Double) -> Double? {
        var next = current
        if rowTop - before < current {
            next = rowTop - before
            if next < before, rowBottom + after <= viewport { next = 0 }
        } else if rowBottom + after > current + viewport {
            next = rowBottom + after - viewport
            if maxOffset - next < after, rowTop - before >= maxOffset { next = maxOffset }
        }
        next = min(max(next, 0), maxOffset)
        return abs(next - current) < 0.5 ? nil : next
    }

    /// ``target(rowTop:rowBottom:current:viewport:maxOffset:before:after:)`` with the same [room] at both ends; a row that [opens] and is taller than
    /// what lies between them gives up the room under it. [heading]: more over a row whose heading stays in view with it, as far as the list has it.
    static func target(rowTop: Double, rowBottom: Double, current: Double, viewport: Double, maxOffset: Double, room: Double, heading: Double = 0, opens: Bool) -> Double? {
        target(rowTop: rowTop, rowBottom: rowBottom, current: current, viewport: viewport, maxOffset: maxOffset,
               before: room + min(heading, max(viewport - (rowBottom - rowTop) - 2 * room, 0)),
               after: opens ? min(room, max(viewport - (rowBottom - rowTop) - room, 0)) : room)
    }

    /// The spring for a scroll of [distance] stage pixels.
    static func animation(distance: Double) -> Animation {
        let omega = settleTurns / (settleMillis(distance: distance) / 1000)
        return .interpolatingSpring(mass: 1, stiffness: omega * omega, damping: 2 * omega)
    }
}

private struct SelectionPillKey: PreferenceKey {
    static var defaultValue: [AnyHashable: Anchor<CGRect>] { [:] }
    static func reduce(value: inout [AnyHashable: Anchor<CGRect>], nextValue: () -> [AnyHashable: Anchor<CGRect>]) {
        value.merge(nextValue(), uniquingKeysWith: { _, new in new })
    }
}

extension View {
    /// Marks a tab of a ``SelectionPillHost``: while it is selected, the pill glides to it. Put it before any scale or other
    /// transform on the tab (its bounds are those of the layout, not of the press squeeze).
    func selectionPillTarget(_ id: some Hashable) -> some View {
        anchorPreference(key: SelectionPillKey.self, value: .bounds) { [AnyHashable(id): $0] }
    }
}

/// A row of tabs with one accent pill behind the selected tab, which glides to the next selected one (`SelectionPillHost` of
/// DELOS for Android). The pill's two edges are two springs (stiffness 190 and damping ratio 0.8, the geometry spring of the
/// app; the edge in the direction of travel 1.5 times as stiff, the one behind it 0.75 times), so the pill stretches over the
/// gap between the old and the new tab and squashes into the new one: it follows the new tab's width as well as its place.
/// The first tab is placed without animation, and reduced motion jumps.
struct SelectionPillHost<Content: View>: View {
    let selected: AnyHashable
    @ViewBuilder let content: () -> Content

    var body: some View {
        content()
            .backgroundPreferenceValue(SelectionPillKey.self) { anchors in
                GeometryReader { proxy in
                    SelectionPillBody(target: anchors[selected].map { proxy[$0] })
                }
            }
    }
}

enum SelectionPillMotion {
    static let geometryStiffness = 190.0, geometryDamping = 0.8
    static let leadingStiffness = 1.5, trailingStiffness = 0.75

    /// Whether the pill moves to the right (its centre does); one that stays put counts as rightwards.
    static func travelsRight(fromLeft: Double, fromRight: Double, toLeft: Double, toRight: Double) -> Bool {
        toLeft + toRight >= fromLeft + fromRight
    }

    static func spring(leading: Bool) -> Animation {
        let stiffness = geometryStiffness * (leading ? leadingStiffness : trailingStiffness)
        return .interpolatingSpring(mass: 1, stiffness: stiffness, damping: 2 * geometryDamping * stiffness.squareRoot())
    }
}

private struct SelectionPillBody: View {
    let target: CGRect?
    @State private var left = 0.0
    @State private var right = 0.0
    @State private var top = 0.0
    @State private var height = 0.0
    @State private var visible = false
    /// iPhone Duo's layout the pill came to rest in.
    @State private var rested: Duo?
    @Environment(\.duo) private var duo
    @Environment(\.delosColors) private var colors
    @Environment(\.reducedMotion) private var reduced

    /// While iPhone Duo's picture unfolds or turns the pill lies on its tab and moves with it.
    private var riding: CGRect? { duo == rested && !DuoTravel.shared.travelling || !visible ? nil : target }

    var body: some View {
        Capsule()
            .fill(colors.fill.color)
            .frame(width: riding?.width ?? CGFloat(max(right - left, 0)), height: riding?.height ?? CGFloat(height))
            .offset(x: riding?.minX ?? CGFloat(left), y: riding?.minY ?? CGFloat(top))
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .opacity(visible ? 1 : 0)
            .allowsHitTesting(false)
            .onChange(of: target, initial: true) { _, new in move(to: new) }
            .task(id: duo) {
                if visible, rested != nil { try? await Task.sleep(for: .seconds(DuoMotion.longest)) }
                if !Task.isCancelled { rested = duo }
            }
    }

    private func move(to bounds: CGRect?) {
        var still = Transaction(animation: nil)
        still.disablesAnimations = true
        guard let bounds else {
            withTransaction(still) { visible = false }
            return
        }
        // Row geometry never glides: only the two edges do
        withTransaction(still) {
            top = bounds.minY
            height = bounds.height
        }
        guard visible, !reduced, riding == nil else {
            withTransaction(still) {
                left = bounds.minX
                right = bounds.maxX
                visible = true
            }
            return
        }
        let rightwards = SelectionPillMotion.travelsRight(fromLeft: left, fromRight: right, toLeft: bounds.minX, toRight: bounds.maxX)
        withAnimation(SelectionPillMotion.spring(leading: !rightwards)) { left = bounds.minX }
        withAnimation(SelectionPillMotion.spring(leading: rightwards)) { right = bounds.maxX }
    }
}

/// Where a row of tabs (its L1 / R1 badges included) sits (`TabRowLayout` of DELOS for Android): exactly centred on the stage,
/// or with its outer edge exactly flush with the content's edge; nothing in between. A row wider than the room between the
/// content's edges neither tightens nor overhangs: it becomes one row that scrolls inside that room. Stage pixels throughout.
enum TabRowLayout {
    /// How far a centred row may overhang the content's edges before it scrolls instead.
    static let overhang = 12.0
    /// Half a pixel of the row's own rounding does not push a centred row out of the content.
    static let rounding = 0.5
    /// A tab focused on tvOS (where the tabs are items of the focus) grows by ``tabScale`` with its ``tabRing`` px ring as far
    /// out, inside its scale; tabs are up to ``tabMaxWidth`` wide in any language (a label of about 18 characters, or a label
    /// and its count of custom settings). On tvOS two tabs stand ``tvTabGap`` apart, enough for a focused one, and never move aside.
    /// The other platforms never focus a tab and keep ``tabGap``, scaled with the compact stage there.
    static let tabScale = 1.06, tabRing = 3.0, tabMaxWidth = 340.0
    static let tvTabGap = TabFocus.tvRest + Breathing.target(TabFocus.look, size: tabMaxWidth, rest: TabFocus.tvRest)
    static let tabGap = 10.0, compactTabGap = 6.0
    /// A scrolling row brings its selected tab into view with this much to spare at each side (Android `TabPill`, 56 px).
    static let scrollSpare = 56.0
    /// How far a scrolling tab row fades at a cut edge (``FadeEdges/tabs``): an anchored row's first slot starts there (Android
    /// SettingsScreen.kt `TAB_SCROLL_FADE`).
    static let scrollFade = 40.0
    /// The coordinate space an anchored row measures its tabs' starts in.
    static let anchoredSpace = "anchored-tab-row"

    /// Where a row goes: its [x], the [width] it is given (the room between the edges when it [scrolls]).
    struct Placement: Equatable {
        var x: Double
        var width: Double
        var scrolls: Bool
    }

    /// The placement of a row [rowWidth] wide whose first and last visible edges sit [outset] inside it, between the content's [left]
    /// and [right] edges. A centred row stays centred on the stage while its visible ends stay inside the edges (or overhang them by
    /// ``overhang`` in all); otherwise its visible right edge is at [right]. With [spill] (not compact) the row only scrolls when it
    /// does not fit the stage. [between]: a centred row that would leave the edges goes in the middle of the room instead.
    static func place(stageWidth: Double, rowWidth: Double, outset: Double, left: Double, right: Double, centred: Bool = true, spill: Bool = false,
                      between: Bool = false) -> Placement {
        if spill {
            let x = centred ? (stageWidth - rowWidth) / 2 : flushRight(rowWidth, outset: outset, right: right)
            if x >= 0, x + rowWidth <= stageWidth { return Placement(x: x, width: rowWidth, scrolls: false) }
        }
        let allowed = centred ? overhang : 0
        if rowWidth - 2 * outset > right - left + allowed + rounding {
            return Placement(x: left - outset, width: max(right - left + 2 * outset, 0), scrolls: true)
        }
        if between {
            let centre = (stageWidth - rowWidth) / 2
            let inside = centre + outset >= left - rounding && centre + rowWidth - outset <= right + rounding
            return Placement(x: inside ? centre : left - outset + (right - left - (rowWidth - 2 * outset)) / 2, width: rowWidth, scrolls: false)
        }
        let placed = centred ? x(stageWidth: stageWidth, rowWidth: rowWidth, outset: outset, left: left, right: right, slack: allowed / 2) : flushRight(rowWidth, outset: outset, right: right)
        return Placement(x: placed, width: rowWidth, scrolls: false)
    }

    /// Where a row resting at [offset] goes so that its tab from [start] to [end] is seen whole with [spare] on both sides in [room]:
    /// nowhere while it already is, else the shortest way, inside the row's [length]. A tab wider than that shows its start.
    static func intoView(offset: Double, start: Double, end: Double, room: Double, spare: Double, length: Double) -> Double {
        var target = offset
        if end + spare > target + room { target = end + spare - room }
        if start - spare < target { target = start - spare }
        return min(max(target, 0), max(length - room, 0))
    }

    /// The x of a row centred on the stage when the visible row then stays inside [left]…[right] (less [slack] at each end), else
    /// its visible right edge is at [right].
    static func x(stageWidth: Double, rowWidth: Double, outset: Double, left: Double, right: Double, slack: Double = 0) -> Double {
        let centred = (stageWidth - rowWidth) / 2
        return centred + outset >= left - slack - rounding && centred + rowWidth - outset <= right + slack + rounding
            ? centred : flushRight(rowWidth, outset: outset, right: right)
    }

    /// The x of a row whose visible right edge is exactly at [right].
    static func flushRight(_ rowWidth: Double, outset: Double, right: Double) -> Double { right - rowWidth + outset }
}

/// A tab's focus on a TV, the one place tabs take the focus (Android `TabFocus`, SettingsScreen.kt): its look, and how far
/// apart two tabs would rest there without one: the focus air (``TabRowLayout/tvTabGap`` adds the focused tab's room).
enum TabFocus {
    static let look = FocusLook(scale: TabRowLayout.tabScale, outset: TabRowLayout.tabRing, band: TabRowLayout.tabRing)
    static let tvRest = FocusSpacing.air
}
