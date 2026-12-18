import DelosInput
import SwiftUI

/// One tab of a ``TabRow``: its icon (none: its label alone, the device benchmark's frame rates), its label and, on the per-app
/// settings, how many of its settings the app overrides.
struct TabSpec<ID: Hashable>: Identifiable {
    let id: ID
    let icon: String?
    let label: String
    var badge = 0
}

/// The tabs between the L1 and R1 badges (`TabPill` in a `TabRow` of DELOS for Android) of Settings and of the per-app settings,
/// placed by ``TabRowLayout``. On the controller they are never focused: L1 and R1 switch them; a tap selects one and squeezes
/// it. On tvOS the Siri Remote has no L1 and R1, so each tab is also an item of the screen's focus (up from the first row):
/// select picks it; with ``focusRest`` the tabs take the focus on every device (the start screen's PC | PlayStation switch).
/// The selected one sits on the accent pill (``SelectionPillHost``), which glides to the next.
struct TabRow<ID: Hashable>: View {
    let tabs: [TabSpec<ID>]
    let selected: ID
    let focus: FocusModel
    /// The focus id of a tab (tvOS, and with ``focusRest``).
    let focusID: (ID) -> String
    /// Only the selected tab keeps its label: where the room cannot show three labelled tabs even scrolling
    /// (``SettingsHeaderLayout/collapses(room:tabWidths:)``).
    var collapse = false
    /// The content's edges in stage px (what a title or a button beside the row leaves): see ``TabRowLayout``.
    var left = SettingsLayout.titleX
    var right = Stage.designWidth - SettingsLayout.titleX
    /// Exactly centred on the stage, or (false) flush with [right] (the artwork screen's).
    var centred = true
    /// Between the status bar's clusters ([left] and [right]): centred on the stage while that stays inside them, else in the
    /// middle of the room (Android `TabRow(between)`).
    var between = false
    /// Where the row went (stage px), for a title beside it that takes the rest (the compact App settings header).
    var onPlace: ((TabRowLayout.Placement) -> Void)? = nil
    /// The buttons that switch the tabs, named by the badges at the row's ends: L1 / R1, or L2 / R2 for a second row of tabs
    /// (the device benchmark's frame rate, ``MenuCommand/previousSubTab``).
    var buttons = (previous: GlyphRole.leftShoulder, next: GlyphRole.rightShoulder)
    /// The row at its natural width where its parent puts it, not placed on the stage (the device benchmark's frame rates in a
    /// heading or beside the title; Android `FrameRateTabs`, a `TabRow` in a box as wide as its tabs).
    var inline = false
    /// The tabs take the focus on every device, as on tvOS, their side room breathing from this gap to their neighbours at rest
    /// (stage px; Android `TabPill(focusRest)`): the start screen's `PC | PlayStation` switch, the only control above its column, so
    /// Up from the circles lands on a visible ring (owner, 2026-12-18).
    var focusRest: Double? = nil
    /// Where a row of the given natural width (stage px) goes, instead of ``TabRowLayout/place`` from [left], [right], [centred]
    /// and [between] (the settings header's row, ``SettingsHeaderLayout/place(_:rowWidth:left:right:)``).
    var place: ((Double) -> TabRowLayout.Placement)? = nil
    /// An anchored row (docs/DESIGN_SYSTEM.md, "Anchored row inertia"; ``RowAnchor``) whose badges stand outside the scroll: the
    /// settings header's (Android `SettingsHeader`). Where it scrolls, L1 stays at its start and R1 at its end, and the selected tab
    /// glides to the first slot (just clear of the start fade) until the row reaches its end; from there only the selection moves.
    var anchored = false
    let onSelect: (ID) -> Void
    @Environment(\.delosColors) private var colors
    @Environment(\.stage) private var stage
    @Environment(\.reducedMotion) private var reduceMotion
    /// The row's natural width in points.
    @State private var natural = 0.0
    /// Each tab's width (stage px), for its breath on tvOS.
    @State private var tabWidths: [ID: Double] = [:]
    /// An anchored row: its glide, its scroll, each tab's start in the scrolled tabs (points), its badges' widths (points) and
    /// whether it has come to rest at its first selection yet (that one is placed at once, where the screen opens).
    @State private var anchor = RowAnchor()
    @State private var position = ScrollPosition(x: 0)
    @State private var starts: [ID: Double] = [:]
    @State private var badges = (previous: 0.0, next: 0.0)
    @State private var anchoredOnce = false

    private var row: some View {
        SelectionPillHost(selected: AnyHashable(selected)) {
            HStack(spacing: 0) {
                ShoulderLabel(role: buttons.previous)
                ForEach(tabs) { tab in
                    tabView(tab)
                        // What a scrolling row brings into view for the selected tab: the tab with 56 px to spare, out of the fade at the
                        // cut edges (Android `TabPill`)
                        .background { Color.clear.padding(.horizontal, -stage.px(TabRowLayout.scrollSpare)).id(TabScrollTarget(id: tab.id)) }
                }
                ShoulderLabel(role: buttons.next)
            }
        }
        .fixedSize()
        // An anchored row measures itself with ``measuringRow`` in either form, so its form never flips with the measurement
        .onGeometryChange(for: Double.self) { $0.size.width } action: { if !anchored { natural = $0 } }
        #if os(tvOS)
        // Up from the list returns to the tab the focus went down from, not to the tab nearest the row (Android's row-first
        // rule remembers the element the last vertical move left, RowNavigation.kt); before any tab had the focus, a new row
        // starts at its first tab
        .onChange(of: tabs.map(\.id), initial: true) { _, ids in
            guard let first = ids.first else { return }
            focus.restoreFocus(in: "tab-row:\(focusID(first))", items: ids.map { AnyHashable(focusID($0)) },
                               entry: AnyHashable(focusID(first)))
        }
        #endif
    }

    var body: some View {
        if inline { row } else { placed }
    }

    @ViewBuilder private var placed: some View {
        // Exactly centred on the stage, or flush with the right edge; a row wider than the room between the edges scrolls in it
        let placement = place?(natural / stage.scale) ?? TabRowLayout.place(
            stageWidth: stage.width, rowWidth: natural / stage.scale, outset: ShoulderLabel.outset, left: left, right: right, centred: centred,
            spill: !stage.compact && !between, between: between)
        ZStack(alignment: .topLeading) {
            if placement.scrolls && anchored {
                anchoredRow(width: stage.px(placement.width))
                    .offset(x: stage.px(placement.x))
            } else if placement.scrolls {
                // Fading at the edge that has more tabs behind it, fade and blur coming and going animated (`tabScroll`); the selected tab is brought into
                // view (Android `TabPill`'s bringIntoView), so L1 / R1 never select a tab out of sight
                ScrollViewReader { proxy in
                    ScrollView(.horizontal, showsIndicators: false) { row }
                        .scrollEdgeFade(.horizontal, .tabs, growth: .row)
                        .onChange(of: selected, initial: true) { _, now in
                            withAnimation(reduceMotion ? nil : .timingCurve(0.25, 0.1, 0.25, 1, duration: Motion.fade / 1000)) {
                                proxy.scrollTo(TabScrollTarget(id: now))
                            }
                        }
                }
                .frame(width: stage.px(placement.width))
                .offset(x: stage.px(placement.x))
            } else {
                row.offset(x: stage.px(placement.x))
            }
        }
        .frame(maxWidth: .infinity, alignment: .topLeading)
        .background(alignment: .topLeading) { if anchored { measuringRow } }
        .opacity(natural > 0 ? 1 : 0)
        .onChange(of: placement, initial: true) { _, now in if natural > 0 { onPlace?(now) } }
    }

    /// The anchored row [width] points wide: L1, the tabs scrolling between the badges as an anchored row, R1 (``anchored``).
    private func anchoredRow(width: Double) -> some View {
        HStack(spacing: 0) {
            ShoulderLabel(role: buttons.previous)
                .onGeometryChange(for: Double.self) { $0.size.width } action: { badges.previous = $0 }
            ScrollView(.horizontal, showsIndicators: false) {
                SelectionPillHost(selected: AnyHashable(selected)) {
                    HStack(spacing: 0) {
                        ForEach(tabs) { tab in
                            tabView(tab)
                                .onGeometryChange(for: Double.self) { $0.frame(in: .named(TabRowLayout.anchoredSpace)).minX } action: { starts[tab.id] = $0 }
                        }
                    }
                    .coordinateSpace(.named(TabRowLayout.anchoredSpace))
                }
            }
            .anchoredRow(anchor, position: $position)
            .scrollEdgeFade(.horizontal, .tabs, growth: .row)
            .frame(width: max(width - badges.previous - badges.next, 0))
            ShoulderLabel(role: buttons.next)
                .onGeometryChange(for: Double.self) { $0.size.width } action: { badges.next = $0 }
        }
        .onChange(of: selected, initial: true) { _, _ in anchorSelected() }
        .onChange(of: starts[selected]) { _, _ in if !anchoredOnce { anchorSelected() } }
    }

    /// An anchored row's natural width, measured the same whether it scrolls or not: its badges and its tabs' pills with their
    /// rest gaps, unseen and without their focus items.
    private var measuringRow: some View {
        HStack(spacing: 0) {
            ShoulderLabel(role: buttons.previous)
            ForEach(tabs) { tab in
                pillView(tab)
                    .padding(.horizontal, focusGap.map { stage.px($0 / 2) }
                             ?? stage.cpx((stage.compact ? TabRowLayout.compactTabGap : TabRowLayout.tabGap) / 2))
            }
            ShoulderLabel(role: buttons.next)
        }
        .fixedSize()
        .onGeometryChange(for: Double.self) { $0.size.width } action: { natural = $0 }
        .hidden()
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }

    /// Glides the selected tab to the anchored row's first slot, clear of the start fade (Android `SettingsHeader`'s
    /// `ScrollAnchor.anchor`, `TAB_SCROLL_FADE`); the first time at once.
    private func anchorSelected() {
        guard let start = starts[selected] else { return }
        anchor.anchor(at: start - stage.px(TabRowLayout.scrollFade), unit: stage.scale, reduced: reduceMotion || !anchoredOnce)
        anchoredOnce = true
    }

    /// The gap a focusable tab rests from its neighbours: tvOS's focus air, else ``focusRest``; nil: the tabs are touch only.
    private var focusGap: Double? {
        #if os(tvOS)
        TabFocus.tvRest
        #else
        focusRest
        #endif
    }

    @ViewBuilder private func tabView(_ tab: TabSpec<ID>) -> some View {
        if let gap = focusGap {
            // A breathing row (Android SettingsScreen.kt `TabPill`): tabs rest [gap] apart and a focused tab's own side room opens by
            // what its focus edge needs
            let side = BreathingPair(before: nil, beforeSize: 0, after: TabFocus.look, afterSize: tabWidths[tab.id] ?? 0, gap: gap)
            let lit = focus.focused == AnyHashable(focusID(tab.id))
            FocusItem(id: focusID(tab.id), model: focus, action: { onSelect(tab.id) }) { focused in
                pillView(tab)
                    .focusLook(focused, scale: TabRowLayout.tabScale, ring: TabRowLayout.tabRing, glowBlur: 0, glowY: 0)
            }
            .onGeometryChange(for: Double.self) { $0.size.width } action: { tabWidths[tab.id] = $0 / stage.px(1) }
            .padding(.horizontal, stage.px(gap / 2))
            .breathingSpace(side, beforeLit: false, afterLit: lit, edge: .leading)
            .breathingSpace(side, beforeLit: false, afterLit: lit, edge: .trailing)
        } else {
            Button { onSelect(tab.id) } label: {
                pillView(tab).contentShape(Capsule())
            }
            .pressButton()
            .focusable(false)
            .padding(.horizontal, stage.cpx((stage.compact ? TabRowLayout.compactTabGap : TabRowLayout.tabGap) / 2))
        }
    }

    private func pillView(_ tab: TabSpec<ID>) -> some View {
        let on = tab.id == selected
        // The content fades between the quiet and the dark color over Motion.FADE (CSS ease); reduced motion jumps
        let fade: Animation? = reduceMotion ? nil : .timingCurve(0.25, 0.1, 0.25, 1, duration: Motion.fade / 1000)
        // Icon, label and count 14 px apart; each gap belongs to what follows it, so the count's gap comes and goes with the count
        let gap = stage.px(14)
        let labelShown = on || !collapse
        return HStack(spacing: 0) {
            if let icon = tab.icon { SymbolView(symbol: icon, size: SettingsLayout.tabIcon, color: on ? colors.onAccent : colors.text2, filled: on) }
            if labelShown {
                Text(tab.label)
                    .font(DelosFonts.figtree(stage.tpx(SettingsLayout.tabLabel), .semibold))
                    .foregroundStyle((on ? colors.onAccent : colors.text2).color)
                    .lineLimit(1)
                    .padding(.leading, tab.icon != nil ? gap : 0)
            }
            // The count of this tab's custom per-app settings: a quiet accent3 pill, dark on the selected tab's accent pill. It pops in
            // and out (``AnyTransition/pop(anchor:reduced:)``, M1) while the tab opens or closes its room on the geometry spring
            // (SettingsScreen.kt `TabPill`)
            if tab.badge > 0 {
                Text("\(tab.badge)")
                    .font(DelosFonts.figtree(stage.tpx(16), .bold))
                    .foregroundStyle((on ? colors.onAccent : colors.accent3).color)
                    .padding(.horizontal, stage.px(9))
                    .padding(.vertical, stage.px(2))
                    .background {
                        // On the selected tab it lies on the solid accent pill: a flat tint, nothing behind it to blur
                        if on { Capsule().fill(colors.onAccent.opacity(0.16).color) } else { GlassShape(Capsule(), tint: colors.accent3.opacity(0.22), share: 1) }
                    }
                    .padding(.leading, tab.icon != nil || labelShown ? gap : 0)
                    .transition(.pop(reduced: reduceMotion))
            }
        }
        .animation(fade, value: on)
        .animation(reduceMotion ? nil : geometrySpring, value: tab.badge > 0)
        .padding(.horizontal, stage.cpx(collapse && !on ? 18 : 25))
        .frame(height: stage.targetPx(SettingsLayout.tabsHeight))
        .selectionPillTarget(tab.id)
        .accessibilityElement()
        .accessibilityLabel(tab.label)
        .accessibilityValue(tab.badge > 0 ? "\(tab.badge)" : "")
        .accessibilityAddTraits(on ? [.isButton, .isSelected] : .isButton)
    }
}

/// The id a scrolling ``TabRow`` brings into view for its selected tab.
private struct TabScrollTarget<ID: Hashable>: Hashable { let id: ID }

/// The previous / next tab hint beside a row of tabs (the connected controller's L1 / R1, LB / RB, L / R; the keyboard's [ and
/// ], ``KeyCap/of(_:)``); its border sits ``outset`` inside the room it takes (`ShoulderLabel`). A trigger's badge (L2 / R2) has
/// no key: the keyboard shows only its room.
struct ShoulderLabel: View {
    /// The room outside the border: the visible ends of a tab row sit this far inside the row (stage px, `SHOULDER_OUTSET`).
    static let outset = 10.0
    let role: GlyphRole
    @Environment(\.delosColors) private var colors
    @Environment(\.stage) private var stage

    var body: some View {
        let keyboard = ControllerGlyphs.shared.kind == .keyboard
        let trigger = role == .leftTrigger || role == .rightTrigger
        Text(keyboard ? (role == .leftShoulder ? "[" : "]") : ControllerGlyphs.shared.mark(role).text ?? "")
            .font(DelosFonts.figtree(stage.tpx(SettingsLayout.tabShoulder), .bold))
            .foregroundStyle(colors.text3.color)
            .padding(.horizontal, stage.px(14))
            .padding(.vertical, stage.px(7))
            .overlay(RoundedRectangle(cornerRadius: stage.px(12)).strokeBorder(colors.line.color, lineWidth: stage.px(1)))
            .opacity(keyboard && trigger ? 0 : 1)
            .padding(.horizontal, stage.px(Self.outset))
    }
}
