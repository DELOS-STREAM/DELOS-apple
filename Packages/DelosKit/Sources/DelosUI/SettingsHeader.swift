import SwiftUI

/// The header row of the settings family (Settings, the PlayStation settings, the per-app settings; owner, 2026-12-18; Android
/// `screens/SettingsHeader.kt · SettingsHeaderLayout`): ONE row at the content area's top (``SettingsLayout/top(_:)``) with the
/// screen's title flush with the content's left edge, the tab row in the middle and a round button (Search; per app Reset all)
/// flush with the content's right edge. The tabs keep their labels; a row wider than its room scrolls in it, and only a room too
/// narrow to show ``minVisibleTabs`` whole labelled tabs shows the unselected ones as icons (``collapses(room:tabWidths:)``).
enum SettingsHeaderLayout {
    /// The title on the row (Unbounded SemiBold): smaller than the old 46 px title over the tabs.
    static let titleSize = 34.0
    /// The title on [stage]: iPhone Duo's stands on a line of its own over the tabs (``DuoSettings/titleSize``).
    static func titleSize(_ stage: Stage) -> Double { stage.duo == nil ? titleSize : DuoSettings.titleSize }
    /// Between the title's end and the L1 badge's visible edge.
    static let titleGap = 32.0
    /// A scrolling row shows at least this many whole labelled tabs; a narrower room collapses the unselected tabs to their icons.
    static let minVisibleTabs = 3
    /// A tab's own padding at each end and between its icon, label and count (``TabRow``'s pill); the padding scales with a
    /// compact stage.
    static let tabPad = 25.0, tabContentGap = 14.0

    /// The count beside a tab's label: 9 px at each side of 16 px bold digits (about 10 px each).
    static func badgeWidth(_ count: Int) -> Double { count <= 0 ? 0 : 18 + 10 * Double(String(count).count) }

    /// The width of a labelled tab (stage px) whose label is [labelWidth] wide, with the room ``TabRow`` keeps around it.
    static func tabWidth(_ stage: Stage, labelWidth: Double, icon: Bool, badge: Int) -> Double {
        let caller = (stage.compact ? TabRowLayout.compactTabGap : TabRowLayout.tabGap) * stage.compactScale
        let count = badgeWidth(badge)
        return caller + 2 * tabPad * stage.compactScale + (icon ? SettingsLayout.tabIcon + tabContentGap : 0) + labelWidth
            + (count > 0 ? tabContentGap + count : 0)
    }

    /// Whether a row of labelled tabs [tabWidths] wide shows its unselected tabs as icons alone: only where its [room] (stage px,
    /// between the title and the button) is too narrow to show ``minVisibleTabs`` of them even while it scrolls.
    static func collapses(room: Double, tabWidths: [Double]) -> Bool {
        tabWidths.count > minVisibleTabs && room < Double(minVisibleTabs) * tabWidths.reduce(0, +) / Double(tabWidths.count)
    }

    /// ``collapses(room:tabWidths:)`` for [tabs] whose labels are [labelWidths] wide (``TabLabelWidths``).
    static func collapses<ID: Hashable>(_ stage: Stage, room: Double, tabs: [TabSpec<ID>], labelWidths: [ID: Double]) -> Bool {
        collapses(room: room, tabWidths: tabs.map { tabWidth(stage, labelWidth: labelWidths[$0.id] ?? 0, icon: $0.icon != nil, badge: $0.badge) })
    }

    /// The content's left and right edges' distances from the stage's sides: the margin, and on a stage that is not compact the
    /// safe area too.
    /// iPhone Duo's main area: ``Duo/margin`` at both sides, the rail on top at the trailing one.
    static func edges(_ stage: Stage) -> (left: Double, right: Double) {
        if stage.duo != nil { return (Duo.margin + stage.safe.leading, Duo.margin + stage.safe.trailing) }
        let margin = SettingsLayout.margin(stage)
        return stage.compact ? (margin, margin) : (margin + stage.safe.leading, margin + stage.safe.trailing)
    }

    /// The moves of the list's row at [index] under a header row whose button is the focus item [button]: Up from the first row
    /// reaches the button (Search, Reset all), which stands at the content's right edge, out of the row's beam, so the nearest
    /// item above would be the navigation's (Android `FocusedListNavigation.exitUp`); Down from the button returns to the row
    /// focused last (its own move). A button that is not a focus item (Reset all with nothing to reset) leaves Up to the geometry.
    static func rowMoves(index: Int, button: String) -> [FocusDirection: AnyHashable] {
        index == 0 ? [.up: AnyHashable(button)] : [:]
    }

    /// Where the header's tab row [rowWidth] wide goes between the title's gap ([left]) and the button's ([right]): centred on the
    /// stage while its visible ends stay in that room, else flush against the button, and scrolling in the room where wider. Never
    /// spilling past the room as a free-standing row may on a large stage (Android `SettingsHeader` places it without spill): on an
    /// iPad the centred row overlapped the title and the Search circle (2026-12-18).
    static func place(_ stage: Stage, rowWidth: Double, left: Double, right: Double) -> TabRowLayout.Placement {
        TabRowLayout.place(stageWidth: stage.width, rowWidth: rowWidth, outset: ShoulderLabel.outset, left: left, right: right)
    }

    /// The room the tabs get between a title [titleWidth] wide and a button [buttonWidth] wide (0: none) on [stage].
    static func tabsRoom(_ stage: Stage, titleWidth: Double, buttonWidth: Double) -> Double {
        let e = edges(stage)
        return stage.width - e.left - e.right - titleWidth - titleGap - (buttonWidth > 0 ? buttonWidth + SettingsLayout.searchGap : 0)
    }
}

/// A settings screen's title on its header row (``SettingsHeaderLayout/titleSize``, one line).
struct HeaderTitle: View {
    let text: String
    @Environment(\.delosColors) private var colors
    @Environment(\.stage) private var stage

    var body: some View {
        Text(text).font(DelosFonts.unbounded(stage.tpx(SettingsHeaderLayout.titleSize(stage)))).foregroundStyle(colors.text.color).lineLimit(1)
    }
}

/// The settings family's header row (``SettingsHeaderLayout``; Android `SettingsHeader`), [height] high: [title] at the content's
/// left edge (it keeps its whole width, or at most [titleKeeps] stage px where the tabs need the room: an app's name), the [tabs]
/// placed by ``TabRowLayout`` between it and [button] (centred on the stage while that leaves them in their room, else flush
/// against the button; scrolling where wider), and [button] (``SettingsLayout/searchSize(_:)`` across) flush with the content's
/// right edge. A breathing row: while the button, the item [buttonID] of [focus], has the focus the tabs give way toward the start
/// (``SettingsLayout/circleGive(_:gap:)``).
struct SettingsHeader<ID: Hashable, Title: View, Button: View>: View {
    let tabs: [TabSpec<ID>]
    let selected: ID
    let focus: FocusModel
    let focusID: (ID) -> String
    var height = SettingsLayout.tabsHeight
    var titleKeeps = Double.infinity
    let buttonID: String
    let onSelect: (ID) -> Void
    @ViewBuilder let title: () -> Title
    @ViewBuilder let button: () -> Button
    @Environment(\.stage) private var stage
    @Environment(\.duo) private var duo
    @Environment(\.reducedMotion) private var reduced
    /// The title's and the labels' own widths (stage px), measured: the room and the collapse rule are worked out from them.
    @State private var titleWidth = 0.0
    /// The title's width as the tabs follow it: a change glides.
    @State private var tabsAfter = 0.0
    @State private var labelWidths: [ID: Double] = [:]
    /// The tab row's x (stage px), for the title that takes what the row leaves.
    @State private var tabsX = 0.0

    var body: some View {
        if stage.duo != nil { duoHeader } else { row }
    }

    /// iPhone Duo: the title on its own line, the tabs under it as icons with the selected one named (``DuoTabs``). The button is in the rail
    /// (``View/duoRailActions(_:)``).
    private var duoHeader: some View {
        let _ = BodyCount.note("header", of: focus)
        let edges = SettingsHeaderLayout.edges(stage)
        let titleHeight = max(height - DuoSettings.tabsGap - DuoSettings.tabsHeight, DuoSettings.titleLine)
        return VStack(alignment: .leading, spacing: stage.px(DuoSettings.tabsGap)) {
            title().duoTravel("title", size: SettingsHeaderLayout.titleSize(stage)).frame(maxWidth: .infinity, minHeight: stage.px(titleHeight), maxHeight: stage.px(titleHeight), alignment: .leading)
            DuoTabs(tabs: tabs, selected: selected, width: stage.width - edges.left - edges.right, onSelect: onSelect)
        }
        .padding(.leading, stage.px(edges.left))
        .padding(.trailing, stage.px(edges.right))
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var row: some View {
        let _ = BodyCount.note("header", of: focus)
        let edges = SettingsHeaderLayout.edges(stage)
        let size = SettingsLayout.searchSize(stage)
        // Upright and bent iPhone Duo's focused button ends at the content's side with its ring
        let end = edges.right + (stage.duoSide == nil ? 0 : FocusSpacing.pillReach())
        let right = stage.width - end - size - SettingsLayout.searchGap
        // iPhone Duo's tent: where a long title leaves the named tab no room it steps out, the bar over it names the place already. Unfolded it does so
        // for the longest name: it does not come and go from tab to tab
        let untitled = duo != nil && titleKeeps == .infinity
            && right - edges.left - titleWidth - SettingsHeaderLayout.titleGap < DuoSettings.tabsNeed(count: tabs.count, label: (duo?.unfolded == true ? labelWidths.values.max() : labelWidths[selected]) ?? 0) - DuoSettings.tabSlack
        let free = duo == nil ? 0 : right - edges.left - SettingsHeaderLayout.titleGap - DuoSettings.tabsWant(count: tabs.count, label: labelWidths[selected] ?? 0)
        let kept = untitled ? 0 : min(titleWidth, max(titleKeeps, free))
        let left = edges.left + (untitled ? 0 : min(tabsAfter, max(titleKeeps, free)) + SettingsHeaderLayout.titleGap)
        let collapse = SettingsHeaderLayout.collapses(stage, room: right - left, tabs: tabs, labelWidths: labelWidths)
        // The title has what the placed row leaves it, never less than it keeps (a row may overhang its room by TabRowLayout.overhang)
        let titleRoom = duo != nil ? kept : max(kept, tabsX + ShoulderLabel.outset - SettingsHeaderLayout.titleGap - edges.left)
        return ZStack(alignment: .leading) {
            if duo != nil {
                // iPhone Duo upright, half folded or as a tent: one line as on a phone, all tabs in sight
                DuoTabs(tabs: tabs, selected: selected, width: right - left, onSelect: onSelect)
                    .offset(x: stage.px(left))
            } else {
            TabRow(tabs: tabs, selected: selected, focus: focus, focusID: focusID, collapse: collapse, left: left, right: right,
                   onPlace: { tabsX = $0.x }, place: { SettingsHeaderLayout.place(stage, rowWidth: $0, left: left, right: right) },
                   anchored: true, onSelect: onSelect)
                .frame(height: stage.targetPx(SettingsLayout.tabsHeight))
                .tvFocusSection()
                .breathingOffset(SettingsLayout.circleGive(size, gap: SettingsLayout.searchGap), beforeLit: false,
                                 afterLit: focus.isFocused(AnyHashable(buttonID)), axis: .horizontal, sign: -1)
            }
            title()
                .duoTravel(untitled ? nil : "title", size: SettingsHeaderLayout.titleSize(stage))
                .frame(width: stage.px(titleRoom), alignment: .leading)
                .opacity(untitled ? 0 : 1)
                .offset(x: stage.px(edges.left))
            button()
                .duoTravel("header-button")
                .offset(x: stage.px(stage.width - end - size))
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .frame(height: stage.px(height))
        .background(alignment: .topLeading) { measures }
    }

    /// The title and the labels at their own widths, unseen.
    private var measures: some View {
        ZStack(alignment: .topLeading) {
            title()
                .fixedSize()
                .environment(\.titleMeasured, true)
                .onGeometryChange(for: Double.self) { $0.size.width } action: { width in
                    // A title of another width (a subpage's): the tabs glide to their new place, they never jump
                    let first = titleWidth == 0
                    titleWidth = width / stage.px(1)
                    withAnimation(first || reduced ? nil : geometrySpring) { tabsAfter = titleWidth }
                }
                .opacity(0)
                .allowsHitTesting(false)
                .accessibilityHidden(true)
            TabLabelWidths(tabs: tabs, widths: $labelWidths)
        }
    }
}

/// The labels of [tabs] at their own widths, unseen: their widths (stage px) into [widths], for
/// ``SettingsHeaderLayout/collapses(_:room:tabs:labelWidths:)`` (Android `rememberTabWidths`).
struct TabLabelWidths<ID: Hashable>: View {
    let tabs: [TabSpec<ID>]
    @Binding var widths: [ID: Double]
    @Environment(\.stage) private var stage

    var body: some View {
        ZStack(alignment: .topLeading) {
            ForEach(tabs) { tab in
                Text(tab.label)
                    .font(DelosFonts.figtree(stage.tpx(SettingsLayout.tabLabel), .semibold))
                    .lineLimit(1)
                    .fixedSize()
                    .onGeometryChange(for: Double.self) { $0.size.width } action: { widths[tab.id] = $0 / stage.px(1) }
            }
        }
        .opacity(0)
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}
