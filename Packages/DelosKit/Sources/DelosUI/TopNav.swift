import DelosData
import DelosInput
import SwiftUI

/// A button of the top navigation.
struct NavButton: Identifiable {
    let id: String
    let icon: String
    let label: String
    /// The screen it opens is the one shown.
    let current: Bool
    let action: @MainActor () -> Void
}

/// The top navigation in the middle of the status bar (`TopNav` of DELOS for Android): round buttons [buttonSize] wide
/// (64 px; 56 on a compact stage) and ``StatusBarLayout/navGap`` apart, in a glass capsule. The focused button lies on
/// the main color, grows by 12 % and shows its name under it; the current screen's button has its icon in the main color
/// and a small dot. The buttons are Settings, Profile and Devices, in Android's order.
///
/// [rail]: iPhone Duo's (``DuoRail``), one above the other. The name stands beside the focused button, and left goes back
/// to the content where the focus came from. A finger sees the current screen on the main color, as the selected item of
/// Apple's vertical bars; it needs no focus.
struct TopNav: View {
    let buttons: [NavButton]
    let focus: FocusModel
    var buttonSize = 64.0
    /// The rail's buttons are higher than wide; nil: round.
    var buttonHeight: Double?
    var rail = false
    @Environment(\.delosColors) private var colors
    @Environment(\.stage) private var stage
    @Environment(\.reducedMotion) private var reduceMotion

    static func buttons(current: Screen, onSettings: @escaping @MainActor () -> Void, onProfile: @escaping @MainActor () -> Void,
        onDevices: @escaping @MainActor () -> Void
    ) -> [NavButton] {
        [
            NavButton(id: "nav-settings", icon: Symbols.settings, label: L("shell_nav_settings"), current: current == .settings, action: onSettings),
            NavButton(id: "nav-profile", icon: Symbols.accountCircle, label: L("shell_nav_profile"), current: current == .profile, action: onProfile),
            NavButton(id: "nav-devices", icon: Symbols.devices, label: L("shell_nav_devices"), current: current == .devices, action: onDevices),
        ]
    }

    /// Left from the first button goes to the last, right from the last to the first (the navigation is a cycle).
    /// On tvOS the system focus engine decides and does not wrap.
    nonisolated static func wrap(_ index: Int, of ids: [String]) -> [FocusDirection: AnyHashable] {
        guard ids.count > 1 else { return [:] }
        if index == 0 { return [.left: AnyHashable(ids[ids.count - 1])] }
        if index == ids.count - 1 { return [.right: AnyHashable(ids[0])] }
        return [:]
    }

    /// The rail's: left, and down from the last button, lead back to [entry], the item the focus came from. No cycle: it would take the
    /// way back from a focus that went up one step too far.
    nonisolated static func railMoves(_ index: Int, of count: Int, entry: AnyHashable?) -> [FocusDirection: AnyHashable] {
        guard let entry else { return [:] }
        return index == count - 1 ? [.left: entry, .down: entry] : [.left: entry]
    }

    /// The pill that glides behind the buttons while the focus moves between two of them (`TransientPill`): both edges are
    /// springs, the one in the direction of travel the stiffer, and the focused button's own fill fades in over it at the
    /// end. Never drawn at rest.
    @State private var pill = NavPill()
    @State private var frames: [String: CGRect] = [:]
    @State private var handover: Task<Void, Never>?

    /// The button that has the focus, nil while the focus is elsewhere (``onFocusChange(_:perform:)``: a step elsewhere draws no button).
    @State private var focusedID: String?
    /// The rail: the item the focus came from, and the button a finger is held on (``RailName``).
    @State private var entry: AnyHashable?
    @State private var named: String?

    var body: some View {
        let layout = rail ? AnyLayout(VStackLayout(spacing: stage.px(DuoRailLayout.navGap))) : AnyLayout(HStackLayout(spacing: stage.px(StatusBarLayout.navGap)))
        // A finger's tap leaves the focus on the button; in the rail that is no focus to show
        let touch = rail && ControllerGlyphs.shared.kind == .touch
        layout {
            ForEach(Array(buttons.enumerated()), id: \.element.id) { index, button in
                let ids = buttons.map(\.id)
                FocusItem(id: button.id, model: focus, moves: rail ? Self.railMoves(index, of: ids.count, entry: entry) : Self.wrap(index, of: ids),
                          action: { if named != button.id { button.action() } }) { focused in
                    buttonView(button, focused: focused && !touch, selected: touch && button.current)
                }
                .modifier(RailName(label: button.label, on: touch, named: Binding(get: { named == button.id }, set: { named = $0 ? button.id : nil })))
                .zIndex(named == button.id ? 1 : 0)
                // The layout bounds the pill glides between, before the focus scale
                .onGeometryChange(for: CGRect.self) { $0.frame(in: .named(Self.space)) } action: { frames[button.id] = $0 }
            }
        }
        .coordinateSpace(name: Self.space)
        .background(alignment: .topLeading) {
            if pill.visible {
                let length = max(pill.end - pill.start, 0)
                Capsule().fill(colors.fill.color)
                    .frame(width: rail ? pill.thickness : length, height: rail ? length : pill.thickness)
                    .offset(x: rail ? pill.cross : pill.start, y: rail ? pill.start : pill.cross)
                    .allowsHitTesting(false)
            }
        }
        .padding(stage.px(StatusBarLayout.navPadding))
        .background { ChromeGlass(Capsule()) }
        .onFocusChange(focus) { now in
            let new = (now as? String).flatMap { id in buttons.contains { $0.id == id } ? id : nil }, old = focusedID
            if rail, new == nil, entry != now { entry = now }
            guard new != old else { return }
            focusedID = new
            move(from: old, to: new)
        }
    }

    private nonisolated static let space = "topnav"
    /// What a focused button is scaled to (`NAV_FOCUS_SCALE`).
    private static let focusScale = 1.12

    /// A button's bounds as it looks focused: scaled about its centre (`TransientPillMotion.scaled`).
    private func scaled(_ frame: CGRect) -> CGRect {
        frame.insetBy(dx: -frame.width * (Self.focusScale - 1) / 2, dy: -frame.height * (Self.focusScale - 1) / 2)
    }

    /// The focus moved from one button to another: the pill starts as the old one looks focused and glides to the new
    /// one. Focus entering from outside, leaving, and reduced motion show no pill.
    private func move(from old: String?, to new: String?) {
        handover?.cancel()
        guard let new, let old, old != new, !reduceMotion, let from = frames[old].map(scaled), let to = frames[new].map(scaled) else {
            pill.visible = false
            return
        }
        // Along the bar and across it
        let (start, end) = rail ? (to.minY, to.maxY) : (to.minX, to.maxX)
        // A pill still on its way carries on from where it is
        if !pill.visible { (pill.start, pill.end) = rail ? (from.minY, from.maxY) : (from.minX, from.maxX) }
        (pill.cross, pill.thickness) = rail ? (to.minX, to.width) : (to.minY, to.height)
        pill.handover = 0
        pill.visible = true
        let onwards = start + end >= pill.start + pill.end
        withAnimation(NavPill.edge(leading: !onwards)) { pill.start = start }
        withAnimation(NavPill.edge(leading: onwards)) { pill.end = end }
        // The button's own focus scale comes to rest after `Motion.focus`: pill and button then have the same bounds
        handover = Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(Motion.focus))
            guard !Task.isCancelled else { return }
            withAnimation(.linear(duration: 0.14)) { pill.handover = 1 }
            try? await Task.sleep(for: .milliseconds(140))
            guard !Task.isCancelled else { return }
            pill.visible = false
        }
    }

    /// [selected]: the current screen's button on the main color without the focus (the rail).
    private func buttonView(_ button: NavButton, focused: Bool, selected: Bool) -> some View {
        let size = buttonSize, filled = focused || selected
        // The icon's color follows the pill under it (dark while the accent pill is there); at rest the primary text color, full
        // white on the dark palettes (owner, 2026-12-19: the muted text2 read greyish on the bar's glass)
        let iconColor = filled ? colors.onFill : button.current ? colors.accentText : colors.text
        return ZStack {
            // The glow of a round element (`focusEffects`' circle branch: full up to the circle with the spread, then fading), 10 / 30 / -8
            GlowDisc(radius: stage.px(size / 2), spread: stage.px(-8), blur: stage.px(30), color: colors.glow)
                .opacity(focused ? 1 : 0)
                .animation(.focusRing(focused: focused), value: focused)
            // The accent fill is the focus itself; while the pill is on its way it shows instead, and this fades in over it
            Capsule().fill(colors.fill.color)
                .opacity(filled ? (pill.visible && !selected ? pill.handover : 1) : 0)
                .animation(nil, value: filled)
            SymbolView(symbol: button.icon, size: rail ? DuoRailLayout.icon : 34, color: iconColor, filled: filled)
                .animation(reduceMotion ? nil : .timingCurve(0.25, 0.1, 0.25, 1, duration: Motion.fade / 1000), value: filled)
            if button.current && !filled {
                Circle().fill(colors.accent3.color)
                    .frame(width: stage.px(6), height: stage.px(6))
                    .frame(maxHeight: .infinity, alignment: .bottom)
                    .padding(.bottom, stage.px(5))
            }
        }
        .frame(width: stage.px(size), height: stage.px(buttonHeight ?? size))
        .focusLift(focused, scale: Self.focusScale)
        .animation(.focusScale(pressed: false, reduced: reduceMotion), value: focused)
        // The name under the focused button (`.nav-btn .tip`), without widening the bar: it fades in over 280 ms and slides
        // down from a quarter of its height above its place over 560 ms, and leaves in 240 ms
        .overlay(alignment: rail ? .trailing : .top) {
            if focused {
                NavTip(label: button.label)
                    .offset(x: rail ? -stage.px(DuoRailLayout.tipX) : 0, y: rail ? 0 : stage.px(size + 20))
                    .transition(NavTip.transition(reduced: reduceMotion, slide: rail ? .offset(x: stage.px(Motion.rise)) : AnyTransition(SlideByHeight(fraction: -0.25))))
            }
        }
        .zIndex(focused ? 1 : 0)
        .accessibilityElement()
        .accessibilityLabel(button.label)
        .accessibilityAddTraits(button.current ? .isSelected : [])
    }

}

/// The name of a navigation button (`.nav-btn .tip`).
struct NavTip: View {
    let label: String
    @Environment(\.delosColors) private var colors
    @Environment(\.stage) private var stage

    /// It fades in with a [slide] from the button and leaves the same way.
    static func transition(reduced: Bool, slide: AnyTransition) -> AnyTransition {
        func fade(_ ms: Double) -> AnyTransition { .opacity.animation(.timingCurve(0.25, 0.1, 0.25, 1, duration: ms / 1000)) }
        if reduced { return .asymmetric(insertion: fade(Motion.fade), removal: fade(Motion.exit)) }
        return .asymmetric(insertion: fade(Motion.fade).combined(with: slide.animation(Motion.out(Motion.popIn))),
                           removal: fade(Motion.exit).combined(with: slide.animation(LayerHost.easeIn(Motion.exit))))
    }

    var body: some View {
        Text(label)
            .font(DelosFonts.figtree(stage.tpx(18), .semibold))
            .foregroundStyle(colors.text.color)
            .lineLimit(1)
            .fixedSize()
            .padding(.horizontal, stage.px(14))
            .padding(.vertical, stage.px(6))
            .background(GlassShape(Capsule(), tint: colors.surface3, role: .badge))
    }
}

/// The pill's edges along the bar, its place and thickness across it, and its visibility (`PillGeometry`).
struct NavPill {
    var start = 0.0
    var end = 0.0
    var cross = 0.0
    var thickness = 0.0
    var visible = false
    /// How much of the focused button's own fill shows over the pill.
    var handover = 0.0

    /// An edge's spring (`SelectionPillMotion.edgeSpec`): damping ratio 0.8 and `GEO_STIFFNESS` 190, 1.5 times that for the
    /// edge in the direction of travel and 0.75 times for the one behind it.
    static func edge(leading: Bool) -> Animation {
        let stiffness = 190.0 * (leading ? 1.5 : 0.75)
        return .interpolatingSpring(mass: 1, stiffness: stiffness, damping: 2 * 0.8 * stiffness.squareRoot())
    }
}

/// The glow of a round element: the accent's glow color up to a circle of [radius] + [spread], fading to a third and then to
/// nothing over [blur] beyond it (the radial gradient `focusEffects` draws for round elements).
struct GlowDisc: View {
    let radius: Double
    let spread: Double
    let blur: Double
    let color: RGBA

    /// The gradient's stops as (location, share of the glow color's alpha): full up to the circle of [inner], a third of it
    /// halfway to [outer], nothing at [outer] (`focusEffects` of DELOS for Android).
    static func stops(inner: Double, outer: Double) -> [(location: Double, share: Double)] {
        [(0, 1), (inner / outer, 1), ((inner / outer + 1) / 2, 0.32), (1, 0)]
    }

    /// The share of the glow color's alpha at [distance] from the center (linear between the stops).
    static func share(at distance: Double, inner: Double, outer: Double) -> Double {
        let t = distance / outer
        let stops = stops(inner: inner, outer: outer)
        guard t < 1 else { return 0 }
        for (a, b) in zip(stops, stops.dropFirst()) where t <= b.location {
            return b.location > a.location ? a.share + (b.share - a.share) * (t - a.location) / (b.location - a.location) : b.share
        }
        return 0
    }

    var body: some View {
        // The light look shows the focus by the ring or the accent fill alone
        if !LightLook.on { glow }
    }

    private var glow: some View {
        let inner = max(radius + spread, 1)
        let outer = inner + blur
        return Circle()
            .fill(RadialGradient(
                stops: Self.stops(inner: inner, outer: outer).map { .init(color: color.opacity(color.alpha * $0.share).color, location: $0.location) },
                center: .center, startRadius: 0, endRadius: outer))
            .frame(width: outer * 2, height: outer * 2)
            // Not under the element itself: its glass would show the glow through it (Android's glass is a blurred copy of
            // the background, which lies over the glow)
            .mask {
                ZStack {
                    Rectangle().fill(.white)
                    Circle().fill(.black).frame(width: radius * 2, height: radius * 2).blendMode(.destinationOut)
                }
                .compositingGroup()
            }
            .frame(width: radius * 2, height: radius * 2)
            .allowsHitTesting(false)
    }
}

/// The side menu (`SideMenuLayer` of DELOS for Android), which the left menu button (View, Select, Create) opens on the
/// start screen and the screens of the top navigation: a 680 px panel from the left with its header (``SideMenuHeader``), the
/// quick settings (``QuickSettings``: theme, background, interface sounds, haptics; A or a tap steps one, left and right step it
/// either way) and, under a rule, a side's own rows. Every side has the same header and the same first rows.
/// A tap beside the panel, B or the menu button again closes it.
struct SideMenu: View {
    let header: SideHeader
    let focus: FocusModel
    /// The current profile's appearance, whose values the quick settings show.
    let appearance: Appearance
    /// A quick setting [id] was stepped by a direction (1 or -1).
    let onStep: @MainActor (_ id: String, _ direction: Int) -> Void
    /// The "Show hidden apps" row, while a game of the open library is hidden or it is on (nil: no row).
    var hidden: HiddenRow? = nil
    /// The rows of a side of the start screen that has its own.
    var own: Own? = nil
    /// While a touch drag owns the menu, its opening progress (``SideMenuDrag``): the panel follows it instead of its
    /// transitions.
    var progress: Double? = nil
    @Environment(\.delosColors) private var colors
    @Environment(\.stage) private var stage
    @Environment(\.reducedMotion) private var reduceMotion
    @Environment(\.duo) private var duo
    /// The panel and what is on it travel between iPhone Duo's layouts.
    @State private var scene = DuoTravelScene()
    /// The panel's width in stage pixels (the safe area on its left comes on top of the edge panel's).
    static let width = SideMenuStyle.width
    /// How far the focused row's scale, ring and glow reach beyond the rows' place at the sides and above and below.
    static let glowSide = 40.0, glowVertical = 56.0
    static let hiddenID = "side-hidden"
    /// How a reading that comes later opens its room.
    static let grows = Animation.timingCurve(0.25, 0.1, 0.25, 1, duration: Motion.fade / 1000)

    /// What the "Show hidden apps" row shows: its switch and the count of hidden games under its label.
    struct HiddenRow: Equatable {
        let showing: Bool
        let note: String
    }

    /// A side's own rows, under the ones every side has; a row runs with the menu closed.
    struct Own {
        let rows: [SettingRow]
        let run: @MainActor (String) -> Void
    }

    var body: some View {
        let need = header.stats.need(stage)
        // The scrim under it is the root's (`LayerScrim`, with the blur of the screen), as Android's `Scrim` is the shell's
        let style = SideMenuStyle(stage: stage)
        let frame = style.frame(stage, need: need), insets = style.contentInsets(stage)
        // The layer fills the window and the panel is placed by its frame in it (docked left: a fixed-width view alone would
        // be centered by the root's stack)
        return ZStack(alignment: .topLeading) {
            VStack(alignment: .leading, spacing: stage.px(10)) {
                // The places of the entrance are handed out top-down, as Android composes them: the header first, then
                // the rows (the order views appear in is not the order they stand in)
                SideMenuHeader(header: header)
                    .staggerEntrance(index: 0)
                // What does not fit scrolls, with its edges fading: the focus brings a row into view. The scroll view reaches
                // the glow's room beyond the rows, which is clear while rows continue behind that edge (`SideMenuLayer`)
                FocusScroll(axis: .vertical, fades: FadeEdges(
                    start: FadeEdge(solid: Self.glowVertical + 16, clear: Self.glowVertical),
                    end: FadeEdge(solid: Self.glowVertical + 40, clear: Self.glowVertical)), room: duo == nil ? nil : "rows") {
                    VStack(alignment: .leading, spacing: stage.px(SettingsLayout.rowGap)) {
                        let quick = QuickSettings.rows(appearance, canVibrate: DeviceHardware.interfaceHaptics)
                        ForEach(Array(quick.enumerated()), id: \.element.id) { index, row in
                            sideRow(row, place: index + 1) { onStep(row.id, 1) }
                        }
                        // No settings row (#179): the start screen's PC settings pill and the top navigation open Settings
                        if let hidden {
                            sideRow(SettingRow(
                                id: Self.hiddenID, tab: .stream, section: "", icon: Symbols.visibility, label: L("shell_side_show_hidden"),
                                value: .toggle(hidden.showing), help: "", note: hidden.note), place: quick.count + 1) { onStep(Self.hiddenID, 1) }
                        }
                        if let own {
                            DuoSurface { Rectangle().fill(colors.line.color) }.frame(height: stage.px(1)).duoTravel("line-own")
                                .padding(.vertical, stage.px(14))
                                .staggerEntrance(index: min(quick.count + 1, Motion.staggerCap))
                            ForEach(Array(own.rows.enumerated()), id: \.element.id) { index, row in
                                sideRow(row, place: quick.count + (hidden == nil ? 1 : 2) + index) { onStep(row.id, 1) }
                            }
                        }
                    }
                    // One plate glides between the rows (`SettingRowList`'s `RowGlideHost`), as in Settings
                    .backgroundPreferenceValue(SettingsRowAnchors.self) { anchors in
                        GeometryReader { proxy in
                            SettingsFocusPlate(focus.focused as? String, anchors, in: proxy)
                        }
                    }
                    .padding(.horizontal, stage.px(14 + Self.glowSide))
                    .padding(.vertical, stage.px(18 + Self.glowVertical))
                }
                .focusable(false)
                .scrollClipDisabled(duo != nil)
                .padding(.horizontal, -stage.px(Self.glowSide))
                .padding(.vertical, -stage.px(Self.glowVertical))
                .frame(maxHeight: .infinity)
            }
            .onGlassPanel()
            .padding(.top, stage.px(insets.top))
            .padding(.bottom, stage.px(insets.bottom))
            .padding(.leading, stage.px(insets.leading))
            .padding(.trailing, stage.px(insets.trailing))
            .frame(width: stage.px(frame.width), height: stage.px(frame.height))
            .background {
                // backdropBlur(haze, 28f, surface3): the panel glass
                // A tap on the panel stays on it (only a tap beside it reaches the scrim and closes the menu)
                if duo != nil {
                    // One surface at the edge and floating over the fold: it changes its size and its corners on the way
                    let shape = RoundedRectangle(cornerRadius: stage.px(style.kind == .box ? style.cornerRadius : 0), style: .continuous)
                    DuoSurface {
                        GlassShape(shape, tint: colors.surface3, role: .panel)
                            .overlay(alignment: .trailing) { if style.kind == .edge { Rectangle().fill(colors.line.color).frame(width: stage.px(1)) } }
                            .padding(.leading, style.kind == .edge ? -Self.overhang(frame, stage) : 0)
                            .contentShape(shape)
                            .onTapGesture {}
                    }
                    .duoTravel("panel")
                    .ignoresSafeArea()
                } else if style.kind == .box {
                    let shape = RoundedRectangle(cornerRadius: stage.px(style.cornerRadius), style: .continuous)
                    GlassShape(shape, tint: colors.surface3, role: .panel)
                        .contentShape(shape)
                        .onTapGesture {}
                } else {
                    GlassShape(Rectangle(), tint: colors.surface3, role: .panel)
                        .overlay(alignment: .trailing) { Rectangle().fill(colors.line.color).frame(width: stage.px(1)) }
                        // The glass reaches this far past the left edge, so a panel pulled beyond fully open shows more of
                        // itself, never a gap
                        .padding(.leading, -Self.overhang(frame, stage))
                        .contentShape(Rectangle())
                        .onTapGesture {}
                        .ignoresSafeArea()
                }
            }
            .padding(.leading, stage.px(frame.minX))
            .padding(.top, stage.px(frame.minY))
            .offset(x: Self.dragOffset(progress, frame: frame, stage: stage))
            // A reading that comes while the menu is open lets the panel grow, never jump
            .animation(reduceMotion ? nil : Self.grows, value: need)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .duoTravels(scene)
        // `sideEnter` / `sideExit` (``transition(kind:reducedMotion:stage:)``) on the whole layer, which is what the root
        // inserts; none while a drag moves the panel
        .transition(progress != nil ? .identity : Self.transition(kind: style.kind, reducedMotion: reduceMotion, stage: stage))
    }

    /// How far a drag at [progress] moves the panel from its place: fully off the left edge at 0, a damped pull of at most
    /// ``SideMenuSwipe/rubber`` of the travel past fully open.
    static func dragOffset(_ progress: Double?, frame: CGRect, stage: Stage) -> CGFloat {
        guard let progress else { return 0 }
        return CGFloat(min(progress - 1, SideMenuSwipe.rubber)) * stage.px(frame.maxX)
    }

    /// How far the edge panel's glass reaches past the left edge: as far as the rubber band pulls it.
    static func overhang(_ frame: CGRect, _ stage: Stage) -> CGFloat { stage.px(frame.maxX * SideMenuSwipe.rubber) }

    /// How far left of its place the panel starts and ends: a tenth of its width.
    static func slideShift(_ stage: Stage) -> CGFloat { -stage.px(width) / 10 }

    /// How blurred the floating box is when it begins to materialise and when it has dissolved, in stage pixels.
    static let materialBlur = 24.0
    /// The floating box's scale when it begins to materialise from the left edge and when it has gone back into it.
    static let materialScale = 0.9

    /// `sideEnter` / `sideExit` as a transition. The edge panel slides in from a tenth of the width to the left over 560 ms
    /// (ease-out) with a 280 ms fade, and out over 240 ms (ease-in). The floating glass box materialises from the left
    /// edge instead: it grows from ``materialScale`` towards the edge, sharpens from ``materialBlur`` and comes the same
    /// tenth of the width, on the geometry spring, with the fade; it leaves the same way back over 240 ms (ease-in). With
    /// reduced motion both only fade.
    static func transition(kind: SideMenuStyle.Kind, reducedMotion: Bool, stage: Stage) -> AnyTransition {
        if reducedMotion { return .asymmetric(insertion: fade(Motion.fade), removal: fade(Motion.exit)) }
        let shift = slideShift(stage)
        switch kind {
        case .edge:
            return .asymmetric(
                insertion: fade(Motion.fade).combined(with: .offset(x: shift).animation(Motion.out(Motion.popIn))),
                removal: fade(Motion.exit).combined(with: .offset(x: shift).animation(LayerHost.easeIn(Motion.exit))))
        case .box:
            let material = AnyTransition(SideBoxMaterialize(shift: shift, blur: stage.px(materialBlur), scale: materialScale))
            let spring = SettleSpring(from: 0, to: 1, velocity: 0, began: .now).animation
            return .asymmetric(
                insertion: fade(Motion.fade).combined(with: material.animation(spring)),
                removal: fade(Motion.exit).combined(with: material.animation(LayerHost.easeIn(Motion.exit))))
        }
    }

    /// A quick-setting row: its content and temporary local plate enter together, then the shared plate takes over.
    private func sideRow(_ row: SettingRow, place: Int, action: @escaping @MainActor () -> Void) -> some View {
        FocusItem(id: row.id, model: focus, action: action) { focused in
            SettingRowView(row: row, focused: focused, compact: true, hostedPlate: true, entrance: min(place, Motion.staggerCap))
        }
    }


    private static func fade(_ ms: Double) -> AnyTransition {
        .opacity.animation(.timingCurve(0.25, 0.1, 0.25, 1, duration: ms / 1000))
    }
}

/// The floating side menu box materialising from the left edge: scaled down towards the edge, shifted towards it and
/// blurred until it is there.
struct SideBoxMaterialize: Transition {
    let shift: CGFloat
    let blur: CGFloat
    let scale: Double

    func body(content: Content, phase: TransitionPhase) -> some View {
        content
            .scaleEffect(phase.isIdentity ? 1 : scale, anchor: .leading)
            .offset(x: phase.isIdentity ? 0 : shift)
            .softBlur(radius: phase.isIdentity ? 0 : blur)
    }
}
