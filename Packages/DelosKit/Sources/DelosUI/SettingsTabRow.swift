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
/// select picks it. No row is an exception, the start screen's PC | PlayStation switch neither (docs/DESIGN_SYSTEM.md, Tabs).
/// The selected one sits on the accent pill (``SelectionPillHost``), which glides to the next.
struct TabRow<ID: Hashable>: View {
    let tabs: [TabSpec<ID>]
    let selected: ID
    let focus: FocusModel
    /// The focus id of a tab (tvOS).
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
    /// Whether the row shows them: the header of three sides gives them up last (``HeaderStep/noShoulders``).
    var badged = true
    /// The row at its natural width where its parent puts it, not placed on the stage (the device benchmark's frame rates in a
    /// heading or beside the title; Android `FrameRateTabs`, a `TabRow` in a box as wide as its tabs).
    var inline = false
    /// Where a row of the given natural width (stage px) goes, instead of ``TabRowLayout/place`` from [left], [right], [centred]
    /// and [between] (the settings header's row, ``SettingsHeaderLayout/place(_:rowWidth:left:right:)``).
    var place: ((Double) -> TabRowLayout.Placement)? = nil
    /// An anchored row (docs/DESIGN_SYSTEM.md, "Anchored row inertia"; ``RowAnchor``) whose badges stand outside the scroll: the
    /// settings header's (Android `SettingsHeader`). Where it scrolls, L1 stays at its start and R1 at its end, and the selected tab
    /// glides to the first slot (just clear of the start fade) until the row reaches its end; from there only the selection moves.
    /// On tvOS the focus walks the tabs, so they stand still: the row moves only as far as the focused tab (else the selected one)
    /// needs to be seen whole (``TabRowLayout/intoView(offset:start:end:room:spare:)``).
    var anchored = false
    let onSelect: (ID) -> Void
    @Environment(\.delosColors) private var colors
    @Environment(\.stage) private var stage
    @Environment(\.reducedMotion) private var reduceMotion
    /// The row's natural width in points.
    @State private var natural = 0.0
    #if os(tvOS)
    /// Where an anchored row rests or glides to, and the room its tabs show in (points).
    @State private var rest = 0.0
    @State private var room = 0.0
    #endif
    /// An anchored row: its glide, its scroll, each tab's start in the scrolled tabs (points), its badges' widths (points) and
    /// whether it has come to rest at its first selection yet (that one is placed at once, where the screen opens).
    @State private var anchor = RowAnchor()
    @State private var position = RowPosition(ScrollPosition(x: 0))
    @State private var starts: [ID: Double] = [:]
    #if os(tvOS)
    @State private var ends: [ID: Double] = [:]
    #endif
    @State private var badges = (previous: 0.0, next: 0.0)
    @State private var anchoredOnce = false

    private var row: some View {
        SelectionPillHost(selected: AnyHashable(selected)) {
            HStack(spacing: 0) {
                if badged { ShoulderLabel(role: buttons.previous) }
                ForEach(tabs) { tab in
                    tabView(tab)
                        // What a scrolling row brings into view for the selected tab: the tab with 56 px to spare, out of the fade at the
                        // cut edges (Android `TabPill`)
                        .background { Color.clear.padding(.horizontal, -stage.px(TabRowLayout.scrollSpare)).id(TabScrollTarget(id: tab.id)) }
                }
                if badged { ShoulderLabel(role: buttons.next) }
            }
        }
        .fixedSize()
        // A new row once the labels go or come. They can do both within one frame (iPhone Duo's poses measure the header anew), and SwiftUI then
        // drops the second change of the places: the pill and the row's width stayed those of the icons
        .id(collapse)
        // In a scrolling row's faded edges the tabs and the selected tab's pill dissolve as one (``EdgeDissolve``): a touch tab is
        // no ``FocusItem``, which would dissolve itself, and the pill lies behind the tabs
        .edgeDissolveItem(room: EdgeDissolve.focusRoom)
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
            // One view whether it scrolls or not: with a title of another width it glides from one to the other
            if anchored {
                anchoredRow(width: stage.px(placement.width))
                    .offset(x: stage.px(placement.x))
            } else if placement.scrolls {
                // Fading and dissolving at the edge that has more tabs behind it, thinning out with the scroll left to that end
                // (`tabScroll`); the selected tab is brought into view (Android `TabPill`'s bringIntoView), so L1 / R1 never select
                // a tab out of sight
                ScrollViewReader { proxy in
                    ScrollView(.horizontal, showsIndicators: false) { row }
                        .scrollClipDisabled(Self.focusableTabs)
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
        // Every placed row measures itself with ``measuringRow``, whatever form it is drawn in: measured from the drawn row, the
        // artwork's tabs kept a placement from their collapsed width while they drew their labels and ran off the iPhone's screen
        .background(alignment: .topLeading) { measuringRow }
        .opacity(natural > 0 ? 1 : 0)
        .onChange(of: placement, initial: true) { _, now in if natural > 0 { onPlace?(now) } }
    }

    /// The anchored row [width] points wide: L1, the tabs scrolling between the badges as an anchored row, R1 (``anchored``).
    private func anchoredRow(width: Double) -> some View {
        HStack(spacing: 0) {
            // The badges at their own widths, never squeezed: the scroll view takes what they leave, and measured squeezed they left it too much
            // and were squeezed again, over the button beside the row
            ShoulderLabel(role: buttons.previous)
                .fixedSize()
                .onGeometryChange(for: Double.self) { $0.size.width } action: { badges.previous = $0 }
            ScrollView(.horizontal, showsIndicators: false) {
                SelectionPillHost(selected: AnyHashable(selected)) {
                    HStack(spacing: 0) {
                        ForEach(tabs) { tab in
                            tabView(tab)
                                .onGeometryChange(for: Double.self) { $0.frame(in: .named(TabRowLayout.anchoredSpace)).minX } action: { starts[tab.id] = $0 }
                                #if os(tvOS)
                                .onGeometryChange(for: Double.self) { $0.frame(in: .named(TabRowLayout.anchoredSpace)).maxX } action: { ends[tab.id] = $0 }
                                #endif
                        }
                    }
                    .coordinateSpace(.named(TabRowLayout.anchoredSpace))
                }
                // The tabs and the pill dissolve in the row's faded edges as one, as the scrolling row's do; at their own size, never
                // squeezed by the dissolve's room
                .fixedSize()
                .edgeDissolveItem(room: EdgeDissolve.focusRoom)
                .anchoredRowContent(anchor)
            }
            // The focused tab's ring reaches above and below the row; along it the edge fade's mask ends the tabs
            .scrollClipDisabled(Self.focusableTabs)
            .anchoredRow(anchor, position: position)
            .scrollEdgeFade(.horizontal, .tabs, growth: .row)
            #if os(tvOS)
            // The row alone moves its tabs: the focus engine scrolled them to its own place at each step, against the row's glide
            .scrollDisabled(true)
            .onGeometryChange(for: Double.self) { $0.size.width } action: { room = $0 }
            #endif
            .frame(width: max(width - badges.previous - badges.next, 0))
            ShoulderLabel(role: buttons.next)
                .fixedSize()
                .onGeometryChange(for: Double.self) { $0.size.width } action: { badges.next = $0 }
        }
        .onChange(of: selected, initial: true) { _, _ in anchorSelected() }
        // The row or its room got another length (a subpage's title, a count on a tab): the selected tab stays whole
        .onChange(of: width) { _, _ in anchorSelected() }
        .onChange(of: natural) { _, _ in anchorSelected() }
        .onChange(of: starts[selected]) { _, _ in if !anchoredOnce { anchorSelected() } }
        #if os(tvOS)
        .onChange(of: focusedTab) { _, _ in anchorSelected() }
        .onChange(of: room) { _, _ in anchorSelected() }
        #endif
    }

    /// Whether the tabs take the focus and its ring (``tabView(_:)``).
    #if os(tvOS)
    private static var focusableTabs: Bool { true }
    #else
    private static var focusableTabs: Bool { false }
    #endif

    /// A placed row's natural width, measured the same whether it scrolls or not, anchored or not: its badges and its tabs' pills
    /// with their rest gaps, unseen and without their focus items.
    private var measuringRow: some View {
        HStack(spacing: 0) {
            if badged { ShoulderLabel(role: buttons.previous) }
            ForEach(tabs) { tab in
                pillView(tab)
                    .padding(.horizontal, tabSide)
            }
            if badged { ShoulderLabel(role: buttons.next) }
        }
        .fixedSize()
        .onGeometryChange(for: Double.self) { $0.size.width } action: { natural = $0 }
        .id(collapse)
        .hidden()
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }

    /// Glides the selected tab to the anchored row's first slot, clear of the start fade (Android `SettingsHeader`'s
    /// `ScrollAnchor.anchor`, `TAB_SCROLL_FADE`); the first time at once.
    private func anchorSelected() {
        #if os(tvOS)
        let shown = focusedTab ?? selected
        guard let start = starts[shown], let end = ends[shown], room > 0 else { return }
        let target = TabRowLayout.intoView(offset: rest, start: start + tabSide, end: end - tabSide, room: room, spare: stage.px(TabRowLayout.scrollSpare),
                                           length: ends.values.max() ?? end)
        guard target != rest || !anchoredOnce else { return }
        rest = target
        anchor.anchor(at: target, unit: stage.scale, reduced: reduceMotion || !anchoredOnce)
        anchoredOnce = true
        #else
        guard let start = starts[selected] else { return }
        anchor.anchor(at: start - stage.px(TabRowLayout.scrollFade), unit: stage.scale, reduced: reduceMotion || !anchoredOnce)
        anchoredOnce = true
        #endif
    }

    #if os(tvOS)
    /// The tab that has the focus, if one has.
    private var focusedTab: ID? { tabs.first { focus.isFocused(AnyHashable(focusID($0.id))) }?.id }
    #endif

    /// The room on each side of a tab: half of what a focused tab needs on tvOS, else half the touch row's gap.
    private var tabSide: CGFloat {
        #if os(tvOS)
        stage.px(TabRowLayout.tvTabGap / 2)
        #else
        stage.cpx((stage.compact ? TabRowLayout.compactTabGap : TabRowLayout.tabGap) / 2)
        #endif
    }

    @ViewBuilder private func tabView(_ tab: TabSpec<ID>) -> some View {
        #if os(tvOS)
        // The room of a focused tab is always there: opening it at each step (a breathing row, Android `TabPill`) pushed every tab
        // behind it aside and let them creep back
        FocusItem(id: focusID(tab.id), model: focus, action: { onSelect(tab.id) }) { focused in
            pillView(tab)
                .focusLook(focused, scale: TabRowLayout.tabScale, ring: TabRowLayout.tabRing, glowBlur: 0, glowY: 0)
        }
        .padding(.horizontal, tabSide)
        #else
        // Touch and mouse only: never a focus stop (Android `TabPill`)
        Button { onSelect(tab.id) } label: {
            pillView(tab).contentShape(Capsule())
        }
        .pressButton()
        .focusable(false)
        .padding(.horizontal, tabSide)
        #endif
    }

    private func pillView(_ tab: TabSpec<ID>) -> some View {
        let on = tab.id == selected
        // The content fades between the quiet and the dark color over Motion.FADE (CSS ease); reduced motion jumps
        let fade: Animation? = reduceMotion ? nil : .timingCurve(0.25, 0.1, 0.25, 1, duration: Motion.fade / 1000)
        // Icon, label and count 14 px apart; each gap belongs to what follows it, so the count's gap comes and goes with the count
        let gap = stage.px(14)
        let labelShown = on || !collapse
        return HStack(spacing: 0) {
            if let icon = tab.icon { SymbolView(symbol: icon, size: SettingsLayout.tabIcon, color: on ? colors.onFill : colors.text2, filled: on) }
            if labelShown {
                Text(tab.label)
                    .font(DelosFonts.figtree(stage.tpx(SettingsLayout.tabLabel), .semibold))
                    .foregroundStyle((on ? colors.onFill : colors.text2).color)
                    .lineLimit(1)
                    // The row takes its tabs' own widths: a label is never cut for a fraction of a point ("PC" on Apple TV's stage)
                    .fixedSize()
                    .padding(.leading, tab.icon != nil ? gap : 0)
            }
            // The count of this tab's custom per-app settings: a quiet accent3 pill, dark on the selected tab's accent pill. It pops in
            // and out (``AnyTransition/pop(anchor:reduced:)``, M1) while the tab opens or closes its room on the geometry spring
            // (SettingsScreen.kt `TabPill`)
            if tab.badge > 0 {
                Text("\(tab.badge)")
                    .font(DelosFonts.figtree(stage.tpx(16), .bold))
                    .foregroundStyle((on ? colors.onFill : colors.accent3Text).color)
                    .padding(.horizontal, stage.px(9))
                    .padding(.vertical, stage.px(2))
                    .background {
                        // On the selected tab it lies on the solid accent pill: a flat tint, nothing behind it to blur
                        if on { Capsule().fill(colors.onFill.opacity(0.16).color) } else { GlassShape(Capsule(), tint: colors.accent3.opacity(0.22), share: 1) }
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
/// no key: the keyboard shows only its room. On touch without a controller there is nothing to press: only the room too.
struct ShoulderLabel: View {
    /// The room outside the border: the visible ends of a tab row sit this far inside the row (stage px, `SHOULDER_OUTSET`).
    static let outset = 10.0
    let role: GlyphRole
    @Environment(\.delosColors) private var colors
    @Environment(\.stage) private var stage

    /// The badge's text for [role] now: the keyboard's [ or ] (a trigger has no key), else the controller's own name for it.
    @MainActor static func text(_ role: GlyphRole) -> String {
        ControllerGlyphs.shared.kind == .keyboard ? (role == .leftShoulder ? "[" : "]") : ControllerGlyphs.shared.mark(role).text ?? ""
    }

    var body: some View {
        let keyboard = ControllerGlyphs.shared.kind == .keyboard
        let trigger = role == .leftTrigger || role == .rightTrigger
        let touch = ControllerGlyphs.shared.kind == .touch && !ControllerGlyphs.shared.hasGamepad
        Text(Self.text(role))
            .font(DelosFonts.figtree(stage.tpx(SettingsLayout.tabShoulder), .bold))
            .foregroundStyle(colors.text3.color)
            .padding(.horizontal, stage.px(14))
            .padding(.vertical, stage.px(7))
            .overlay(RoundedRectangle(cornerRadius: stage.px(12)).strokeBorder(colors.line.color, lineWidth: stage.px(1)))
            .opacity(keyboard && trigger || touch ? 0 : 1)
            .padding(.horizontal, stage.px(Self.outset))
    }
}
