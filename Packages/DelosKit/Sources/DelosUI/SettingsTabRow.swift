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
    let onSelect: (ID) -> Void
    @Environment(\.delosColors) private var colors
    @Environment(\.stage) private var stage
    @Environment(\.reducedMotion) private var reduceMotion
    /// The row's natural width in points.
    @State private var natural = 0.0
    /// Each tab's width (stage px), for its breath on tvOS.
    @State private var tabWidths: [ID: Double] = [:]

    private var row: some View {
        SelectionPillHost(selected: AnyHashable(selected)) {
            HStack(spacing: 0) {
                ShoulderLabel(role: buttons.previous)
                ForEach(tabs) { tab in
                    tabView(tab)
                }
                ShoulderLabel(role: buttons.next)
            }
        }
        .fixedSize()
        .onGeometryChange(for: Double.self) { $0.size.width } action: { natural = $0 }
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
        let placement = TabRowLayout.place(
            stageWidth: stage.width, rowWidth: natural / stage.scale, outset: ShoulderLabel.outset, left: left, right: right, centred: centred,
            spill: !stage.compact && !between, between: between)
        ZStack(alignment: .topLeading) {
            if placement.scrolls {
                // Fading at the edge that has more tabs behind it, switching at once (`tabScroll`)
                ScrollView(.horizontal, showsIndicators: false) { row }
                    .scrollEdgeFade(.horizontal, .tabs, growth: .whileHidden(nil))
                    .frame(width: stage.px(placement.width))
                    .offset(x: stage.px(placement.x))
            } else {
                row.offset(x: stage.px(placement.x))
            }
        }
        .frame(maxWidth: .infinity, alignment: .topLeading)
        .opacity(natural > 0 ? 1 : 0)
        .onChange(of: placement, initial: true) { _, now in if natural > 0 { onPlace?(now) } }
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
        return HStack(spacing: stage.px(14)) {
            if let icon = tab.icon { SymbolView(symbol: icon, size: SettingsLayout.tabIcon, color: on ? colors.onAccent : colors.text2, filled: on) }
            if on || !collapse {
                Text(tab.label)
                    .font(DelosFonts.figtree(stage.tpx(SettingsLayout.tabLabel), .semibold))
                    .foregroundStyle((on ? colors.onAccent : colors.text2).color)
                    .lineLimit(1)
            }
            // The count of this tab's custom per-app settings: a quiet accent3 pill, dark on the selected tab's accent pill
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
            }
        }
        .animation(fade, value: on)
        .padding(.horizontal, stage.cpx(collapse && !on ? 18 : 25))
        .frame(height: stage.targetPx(SettingsLayout.tabsHeight))
        .selectionPillTarget(tab.id)
        .accessibilityElement()
        .accessibilityLabel(tab.label)
        .accessibilityValue(tab.badge > 0 ? "\(tab.badge)" : "")
        .accessibilityAddTraits(on ? [.isButton, .isSelected] : .isButton)
    }
}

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
