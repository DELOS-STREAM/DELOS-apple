import DelosData
import DelosInput
import DelosMedia
import SwiftUI

/// Settings on iPhone Duo (docs/ARCHITECTURE.md, "iPhone Duo"): the numbers of the column, stage pixels. The list stands in ``Duo/column``; its
/// focused row carries its controls (``DuoSettingRow``) and, while the device is closed, its help. Unfolded, that help stands in the panel
/// (``SettingsDuoSide``) with what every choice means, previews, the cost and the benchmark, and nothing is said twice.
enum DuoSettings {
    static let titleSize = 46.0, titleLine = 60.0
    /// The tabs under the title (44 points high, a finger's target), and the list under the tabs.
    static let tabsGap = 14.0, tabsHeight = 77.0, listGap = 5.0
    static let headerHeight = titleLine + tabsGap + tabsHeight
    /// A row's first line, the gap between two rows, and what the focused row's plate and glow need beside the list.
    static let row = 88.0, rowGap = 8.0, plateRoom = 18.0
    /// The icon's column with the gap after it: the help and the controls stand under the name.
    static let icon = 38.0, iconGap = 22.0, textStart = icon + iconGap
    /// Between the parts of the focused row under its first line, and under the last one.
    static let linePad = 18.0, partGap = 16.0, rowBottom = 26.0
    /// The search's title, on one line with the count of its results.
    static let searchTitle = 38.0
    static let helpSize = 23.0, valueSize = 25.0, nameSize = 27.0
    /// The help dock under the list on the upright inner display: what a list [list] high leaves of [area], within bounds; an app's.
    static func tallDock(area: Double, list: Double) -> Double { min(max(area - dockGap - list, 300), 520) }
    static let gameDock = 420.0, dockGap = 24.0
    /// Free above a page without a rail: with the page's own gap its first line stands under the camera.
    static let cameraRoom = 86.0
    /// The panel: from the top (the logo's line), from the clamshell's fold, and its padding and corners.
    static let panelTop = 48.0, panelLowTop = 24.0, panelPad = 40.0, panelCorner = 34.0

    /// The panel's insets on [stage], beside the rail or, [low], under the fold: down to the content area's bottom, where the column ends too.
    static func panel(_ stage: Stage, low: Bool) -> EdgeInsets {
        let side = stage.duoSide ?? Duo.margin
        return EdgeInsets(top: low ? panelLowTop : panelTop, leading: side, bottom: stage.contentArea().bottom, trailing: side)
    }

    /// What a section's label adds to the rows' gap over and under it for ``FocusSpacing/air`` to a focused row's ring.
    static func labelAir(_ stage: Stage) -> Double { 20 - SettingsLayout.rowGap(stage) }

    /// How far a list whose rows keep ``plateRoom`` reaches past the content's sides. Unfolded the focused row's plate ends at them; closed it
    /// lies in the margins.
    static func listReach(_ stage: Stage) -> Double {
        guard stage.duoSide != nil || stage.duo?.top == Duo.openTop else { return plateRoom }
        let edges = SettingsHeaderLayout.edges(stage)
        // ``SettingsPlateGeometry/target(_:)``: 1 % of the row at each side
        return plateRoom - (stage.width - edges.left - edges.right) * 0.01 / 1.02
    }

    /// A tab's widths in a row [width] wide with [count] tabs: the selected one as wide as its label ([label]) needs, the others share the rest, at most
    /// ``tabMax`` and at least ``tabMin`` each; a label too long for that rest scrolls in its tab.
    /// ``tabSlack``: so much less room still leaves a title its place, the named tab's padding gives way.
    static let tabSlack = 20.0, tabGap = 4.0, tabMin = 48.0, tabMax = 66.0, tabIcon = 33.0, tabPad = 22.0, tabIconGap = 12.0
    /// The least width of a row whose selected tab shows its whole [label].
    static func tabsNeed(count: Int, label: Double) -> Double { tabIcon + tabIconGap + label + 2 * tabPad + Double(count - 1) * (tabMin + tabGap) }

    /// The width at which every tab has its full one (``tabMax``).
    static func tabsWant(count: Int, label: Double) -> Double { tabsNeed(count: count, label: label) + Double(count - 1) * (tabMax - tabMin) }

    static func tabs(width: Double, count: Int, label: Double) -> (selected: Double, other: Double) {
        guard count > 1 else { return (width, 0) }
        let room = width - tabGap * Double(count - 1), rest = Double(count - 1)
        let wanted = tabIcon + tabIconGap + label + 2 * tabPad
        let selected = min(wanted, room - rest * tabMin)
        return (selected, min((room - selected) / rest, tabMax))
    }
}

extension Stage {
    /// The stage of a page without the shell's bars (the intro, the tutorial, the benchmark) on iPhone Duo: the whole width, as there is no rail, under
    /// the closed display's camera. Unchanged on every other device and in the poses without a rail.
    var withoutRail: Stage {
        guard duo != nil else { return self }
        return Stage(duo: nil, size: CGSize(width: width * scale, height: height * scale), unit: scale,
                     safe: EdgeInsets(top: DuoSettings.cameraRoom, leading: 0, bottom: safe.bottom, trailing: 0))
    }
}

extension EnvironmentValues {
    /// The focused row of this list carries its help and controls (iPhone Duo's settings lists).
    @Entry var rowCarriesHelp = false
}

/// iPhone Duo's settings tabs, in every pose: icons in one row [width] stage px wide, the selected one named on the accent pill, which glides
/// (``SelectionPillHost``), so all of them are in sight. Touch only; L1 and R1 switch them, as on every other device.
struct DuoTabs<ID: Hashable>: View {
    let tabs: [TabSpec<ID>]
    let selected: ID
    let width: Double
    let onSelect: (ID) -> Void
    @Environment(\.delosColors) private var colors
    @Environment(\.stage) private var stage
    @Environment(\.reducedMotion) private var reduced

    var body: some View {
        let font = DelosFonts.figtreeFont(stage.tpx(DuoSettings.valueSize), weight: 600)
        let label = tabs.first { $0.id == selected }.map { Double(DelosFonts.width($0.label, font)) / stage.scale + ($0.badge > 0 ? 40 : 0) } ?? 0
        // On the way to another layout of iPhone Duo the row is as wide as it is at that moment
        DuoSized(rest: CGSize(width: stage.px(width), height: stage.px(DuoSettings.tabsHeight))) { size in
            row(DuoSettings.tabs(width: size.width / stage.scale, count: tabs.count, label: label.rounded(.up) + 1))
        }
        .duoTravel("tabs")
    }

    private func row(_ widths: (selected: Double, other: Double)) -> some View {
        SelectionPillHost(selected: AnyHashable(selected)) {
            HStack(spacing: stage.px(DuoSettings.tabGap)) {
                ForEach(tabs) { tab in
                    let on = tab.id == selected
                    Button { onSelect(tab.id) } label: { content(tab, on: on).frame(width: stage.px(on ? widths.selected : widths.other)) }
                        .pressButton()
                        .focusable(false)
                }
            }
            .animation(reduced ? nil : geometrySpring, value: selected)
        }
        .frame(height: stage.px(DuoSettings.tabsHeight))
    }

    private func content(_ tab: TabSpec<ID>, on: Bool) -> some View {
        HStack(spacing: stage.px(DuoSettings.tabIconGap)) {
            if let icon = tab.icon {
                SymbolView(symbol: icon, size: DuoSettings.tabIcon, color: on ? colors.onFill : colors.text2, filled: on)
                    .overlay(alignment: .topTrailing) {
                        // The count of the app's own values on a tab that is not named
                        if tab.badge > 0, !on { Circle().fill(colors.accent3.color).frame(width: stage.px(12), height: stage.px(12)).offset(x: stage.px(5), y: -stage.px(3)) }
                    }
            }
            if on {
                MarqueeLabel(text: tab.label, active: true)
                    .font(DelosFonts.figtree(stage.tpx(DuoSettings.valueSize), .semibold))
                    .foregroundStyle(colors.onFill.color)
                if tab.badge > 0 {
                    Text(verbatim: "\(tab.badge)")
                        .font(DelosFonts.figtree(stage.tpx(18), .bold))
                        .foregroundStyle(colors.onFill.color)
                        .fixedSize()
                }
            }
        }
        .padding(.horizontal, stage.px(on ? DuoSettings.tabPad - 2 : 0))
        .frame(maxWidth: .infinity)
        .frame(height: stage.px(DuoSettings.tabsHeight))
        .contentShape(Rectangle())
        .selectionPillTarget(tab.id)
        .accessibilityElement()
        .accessibilityLabel(tab.label)
        .accessibilityValue(tab.badge > 0 ? "\(tab.badge)" : "")
        .accessibilityAddTraits(on ? [.isButton, .isSelected] : .isButton)
    }
}

/// The content of a settings row on iPhone Duo. At rest one line: the icon, the name, the value (under the name where both do not fit). With the focus
/// the row opens under that line: its help, the cost, and the control across the row (a choice between its arrows, a slider's track), so nothing is
/// cramped beside the name. A switch and a chevron keep their place at the right.
struct DuoSettingRow: View {
    let row: SettingRow
    let focused: Bool
    var danger = false
    let onSlide: (Int) -> Void
    let onStep: ((Int) -> Void)?
    let onReset: (() -> Void)?
    @Environment(\.delosColors) private var colors
    @Environment(\.stage) private var stage
    @Environment(\.duo) private var duo

    /// The panel beside the list says what the row is for.
    private var told: Bool { duo?.side != nil }
    /// There is something under the first line.
    private var opens: Bool { focused && (!told || opensControl || row.customLine != nil && onReset != nil) }

    /// A choice's or a slider's value stands in the control while the row has the focus.
    private var opensControl: Bool {
        switch row.value {
        case .choice, .slider: focused
        default: false
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: stage.px(DuoSettings.iconGap)) {
                SymbolView(symbol: row.icon, size: 34, color: focused ? colors.accent2Text : colors.accent2Text.opacity(0.62), filled: focused)
                    .duoTravel(row.element("icon"))
                    .frame(width: stage.px(DuoSettings.icon))
                line
            }
            // A badge under the name keeps the focus air from the ring unfolded
            .padding(.vertical, stage.px(DuoSettings.linePad + (told && (row.isBeta || !row.scopes.isEmpty) ? 6 : 0)))
            .frame(minHeight: stage.px(DuoSettings.row))
            .modifier(Greyed(on: !row.enabled))
            if opens {
                opened
                    .padding(.leading, stage.px(DuoSettings.textStart))
                    .padding(.bottom, stage.px(DuoSettings.rowBottom))
                    // Once the plate, which is still on its way, stands around it; gone before the plate has left it
                    .transition(.duoFade(in: .easeOut(duration: 0.2).delay(0.2), out: .easeOut(duration: 0.05), travels: true))
            }
        }
        // What the row opens with moves with it and shows as far as the row is open
        .modifier(CutByRow())
        .geometryGroup()
    }

    // MARK: The first line

    @ViewBuilder private var line: some View {
        switch row.value {
        case .toggle(let on):
            HStack(spacing: stage.px(DuoSettings.iconGap)) {
                texts.frame(maxWidth: .infinity, alignment: .leading)
                dot
                SettingSwitch(on: on).touchStep(onStep).duoTravel(row.element("value"))
            }
        case .action, .text, .appSettings, .list:
            HStack(spacing: stage.px(12)) {
                nameAndValue
                SymbolView(symbol: Symbols.chevronRight, size: 30, color: focused ? colors.accent2Text : colors.text3).duoTravel(row.element("open"))
            }
        case .choice, .slider, .info:
            nameAndValue
        }
    }

    /// The name with the value at the right, or under it where they do not fit beside each other. The name is one view in both, so it moves to its
    /// other place as the row opens.
    private var nameAndValue: some View {
        DuoNameValue(gap: stage.px(DuoSettings.iconGap), lineGap: stage.px(4), room: closedRoom) {
            texts
            if opensControl { dot } else if let text = valueText { value(text) }
        }
    }

    /// The room for both on the closed display, which decides in the wider unfolded column too: no value changes its place as the picture unfolds.
    private var closedRoom: CGFloat? {
        guard told, stage.duo != nil else { return nil }
        let chevron = switch row.value {
        case .action, .text, .appSettings, .list: 42.0
        default: 0.0
        }
        return stage.px(Duo.closedWidth - 2 * RowValueFit.padding - DuoSettings.textStart - chevron - (row.attached ? AttachedConnector.indent : 0))
    }

    private func value(_ text: String) -> some View {
        HStack(spacing: stage.px(12)) {
            dot
            HStack(spacing: stage.px(12)) {
                if let swatch = row.swatch { Circle().fill(swatch.color).frame(width: stage.px(24), height: stage.px(24)) }
                Text(text)
                    .font(DelosFonts.figtree(stage.tpx(DuoSettings.valueSize)))
                    .foregroundStyle(colors.text2.color)
                    .lineLimit(2)
                if case .list(_, let reading?) = row.value { ReadingView(reading: reading, size: DuoSettings.valueSize, weight: .regular) }
            }
            .duoTravel(row.element("value"), size: DuoSettings.valueSize, wraps: true, anchor: .topTrailing)
        }
    }

    @ViewBuilder private var dot: some View {
        if let note = row.gpuFit, StreamSettingsForm.showsGpuFitDot(row.id) { ToneDot(tone: note.state.tone).duoTravel(row.element("tone")) }
    }

    /// The value as the row shows it at rest; nil for a switch and for an action that says nothing.
    private var valueText: String? {
        let text = if case .list(let label, _) = row.value { label } else { row.accessibilityValue }
        return row.value.isToggle || text.isEmpty ? nil : text
    }

    /// The name, what stands under it (a product's subtitle, the profile's value, a note) and its badges.
    private var texts: some View {
        VStack(alignment: .leading, spacing: stage.px(5)) {
            Text(row.label)
                .font(DelosFonts.figtree(stage.tpx(DuoSettings.nameSize), .semibold))
                .foregroundStyle(colors.text.color)
                .lineLimit(2)
                .fixedSize(horizontal: false, vertical: true)
                .duoTravel(row.element("name"), size: DuoSettings.nameSize, wraps: true)
            if let subtitle = row.productSubtitle { small(subtitle, "subtitle") }
            if row.isBeta || !row.scopes.isEmpty || row.customLine != nil || row.inside != nil {
                HStack(spacing: stage.px(10)) {
                    if row.isBeta { BetaBadge().duoTravel(row.element("beta")) }
                    ForEach(row.scopes.indices, id: \.self) { ScopeBadge(scope: row.scopes[$0]).duoTravel(row.element("scope-\($0)")) }
                    if row.customLine != nil || row.inside != nil { CustomBadge().duoTravel(row.element("custom")) }
                }
                .padding(.top, stage.px(2))
            }
            if let line = row.customLine ?? row.inside ?? row.note { small(line, "note") }
        }
    }

    private func small(_ text: String, _ part: String) -> some View {
        Text(text)
            .font(DelosFonts.figtree(stage.tpx(21)))
            .foregroundStyle(colors.text3.color)
            .lineLimit(2)
            .fixedSize(horizontal: false, vertical: true)
            .duoTravel(row.element(part), wraps: true)
    }

    // MARK: Under it, with the focus

    private var opened: some View {
        VStack(alignment: .leading, spacing: stage.px(DuoSettings.partGap)) {
            if !told {
                Group {
                if !help.isEmpty {
                    Text(help)
                        .font(DelosFonts.figtree(stage.tpx(DuoSettings.helpSize)))
                        .lineSpacing(stage.tpx(DuoSettings.helpSize) * 0.25)
                        .foregroundStyle(colors.text2.color)
                        .fixedSize(horizontal: false, vertical: true)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .duoTravel(row.element("help"), wraps: true)
                }
                if !row.enabled { small(L("settings_screen_unavailable"), "unavailable") }
                // Why DELOS Pearl or DELOS Tide is grey must be readable on the closed device too
                if let note = row.gpuFit, note.state != .fits { GpuFitHelp(note: note).duoTravel(row.element("fit")) }
                if let impact = row.impact { ImpactChips(impact: impact, focused: true).duoTravel(row.element("chips")).modifier(Greyed(on: !row.enabled)) }
                }
                // Gone before the control under it moves up
                .transition(.duoFade(in: .easeOut(duration: 0.24).delay(0.1), out: .easeOut(duration: 0.1), travels: true))
            }
            // The value moves with its pill as the picture unfolds
            control.geometryGroup().modifier(Greyed(on: !row.enabled))
            if row.customLine != nil, let onReset { RowResetButton(focused: row.enabled, onReset: onReset).duoTravel(row.element("reset")) }
        }
    }

    private var help: String { DuoHelp.text(of: row) }

    @ViewBuilder private var control: some View {
        switch row.value {
        case let .choice(label, options, selected):
            SelectorPill(focused: true, element: row.element("pill")) {
                ChoiceValue(index: selected ?? 0, count: options.count, arrows: colors.accent2Text, onStep: onStep, spread: true, element: row.element("value")) {
                    HStack(spacing: stage.px(12)) {
                        if let swatch = row.swatch { Circle().fill(swatch.color).frame(width: stage.px(24), height: stage.px(24)) }
                        MarqueeLabel(text: label, active: true)
                            .font(DelosFonts.figtree(stage.tpx(DuoSettings.valueSize), .semibold))
                            .foregroundStyle(colors.text.color)
                    }
                }
            }
        case let .slider(value, range, step, divisor, unit):
            SelectorPill(focused: true, element: row.element("pill")) {
                SettingSlider(value: value, range: range, step: step, divisor: divisor, unit: unit, minText: row.sliderMinText, zones: row.sliderZones,
                              focused: true, fill: true, element: row.element("value"), onChange: onSlide)
            }
        default:
            EmptyView()
        }
    }
}

private struct CutByRow: ViewModifier {
    func body(content: Content) -> some View { content.clipShape(RowOpening(open: DuoTravel.shared.travelling)) }
}

/// All of a row's height, and past its sides and top, where a slider's glow and a focus lift reach.
private struct RowOpening: Shape {
    /// Its parts travel between two layouts, in from outside of it.
    let open: Bool
    func path(in rect: CGRect) -> Path {
        Path(open ? rect.insetBy(dx: -4000, dy: -4000) : CGRect(x: rect.minX - 200, y: rect.minY - 200, width: rect.width + 400, height: rect.height + 200))
    }
}

/// A row's name and its value, the value at the trailing edge, or under the name where both have no room beside each other; [room]: at most so much
/// counts as room. The name alone has the whole width.
struct DuoNameValue: Layout {
    let gap: CGFloat
    let lineGap: CGFloat
    var room: CGFloat? = nil

    private func beside(_ width: CGFloat, _ subviews: Subviews) -> Bool {
        subviews.count > 1 && subviews[0].sizeThatFits(.unspecified).width + gap + subviews[1].sizeThatFits(.unspecified).width <= min(width, room ?? .infinity) + 0.5
    }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let ideal = subviews.map { $0.sizeThatFits(.unspecified) }, width = proposal.width ?? ideal.reduce(-gap) { $0 + gap + $1.width }
        if beside(width, subviews) { return CGSize(width: width, height: max(ideal[0].height, ideal[1].height)) }
        let under = subviews.map { $0.sizeThatFits(ProposedViewSize(width: width, height: nil)).height }
        return CGSize(width: width, height: under.reduce(-lineGap) { $0 + lineGap + $1 })
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        if beside(bounds.width, subviews) {
            subviews[0].place(at: CGPoint(x: bounds.minX, y: bounds.midY), anchor: .leading, proposal: .unspecified)
            subviews[1].place(at: CGPoint(x: bounds.maxX, y: bounds.midY), anchor: .trailing, proposal: .unspecified)
        } else {
            let whole = ProposedViewSize(width: bounds.width, height: nil)
            subviews[0].place(at: bounds.origin, proposal: whole)
            if subviews.count > 1 {
                subviews[1].place(at: CGPoint(x: bounds.minX, y: bounds.minY + subviews[0].sizeThatFits(whole).height + lineGap), proposal: whole)
            }
        }
    }
}

/// The rows of a list whose focused row opens (``EnvironmentValues/rowCarriesHelp``), and the plate behind that row. The plate is laid out with them
/// (``DuoRowsLayout``), and so is the list's scroll (``SettingsListTravel``): with the focus the layout changes once, and the row that opens, the one
/// that closes, those that make room and the plate all go to their new places in that one movement (``SettingsPlateGeometry/opening``). A glide of the
/// plate's own cannot keep up: a row's anchor is where the row is in this frame, so it would begin anew in every frame and stand still, then fly past.
struct DuoRows<Content: View>: View {
    let rows: [SettingRow]
    let focus: FocusModel
    @ViewBuilder let content: Content
    /// The row that had the focus last: without one the plate fades out there.
    @State private var last: String?
    @State private var step = Step()
    @Environment(\.settingsListTravel) private var travel
    @Environment(\.stage) private var stage
    @Environment(\.displayScale) private var displayScale
    @Environment(\.reducedMotion) private var reduced

    /// What the focused row's height comes from: where one of these changes with a value, the row opens or closes that much with its plate.
    private struct Lines: Equatable {
        let id: String, help: String, note: String?, custom: String?, impact: Bool, enabled: Bool, fits: Bool

        init(_ row: SettingRow) {
            id = row.id
            help = DuoHelp.text(of: row)
            note = row.note
            custom = row.customLine
            impact = row.impact != nil
            enabled = row.enabled
            fits = row.gpuFit.map { $0.state == .fits } ?? true
        }
    }

    /// The last move of the focus, known before the rows are laid out for it.
    private final class Step {
        var row: String?
        /// The list goes with it: not on the first row (the list opens there) nor on the pointer's (``FocusModel/pointerMoved``).
        var follows = false
        /// ``SettingsListTravel/touches`` then: the player has scrolled since where they differ.
        var touches = 0
    }

    var body: some View {
        let row = (focus.focused as? String).flatMap { id in rows.contains { $0.id == id } ? id : nil }, on = row ?? last
        let scroll = scroll(to: row), opening = reduced ? nil : SettingsPlateGeometry.opening
        DuoRowsLayout(spacing: stage.px(SettingsLayout.rowGap(stage)), on: on, scroll: scroll) {
            Color.clear.anchorPreference(key: SettingsRowAnchors.self, value: .bounds) {
                [DuoRowsLayout.plate: SettingsRowAnchor(bounds: $0, entrance: nil, pressed: false)]
            }
            Color.clear.onGeometryChange(for: Double.self) { -$0.frame(in: .named(DuoRowsLayout.space)).minY } action: { travel?.land($0) }
            content
        }
        .coordinateSpace(.named(DuoRowsLayout.space))
        .backgroundPreferenceValue(SettingsRowAnchors.self) { anchors in
            let inset = rows.filter(\.inset).compactMap { anchors[$0.id] }
            if !inset.isEmpty { GeometryReader { proxy in DuoInsetBox(frame: inset.map { proxy[$0.bounds] }.reduce(.null) { $0.union($1) }) } }
            if let on, let focused = anchors[on], let plate = anchors[DuoRowsLayout.plate] {
                GeometryReader { DuoFocusPlate(frame: $0[plate.bounds], id: on, row: focused, shown: row != nil) }
            }
        }
        .animation(opening, value: row)
        .animation(opening, value: rows.first { $0.id == row }.map(Lines.init))
        // At once, as the scroll view
        .offset(y: scroll.distance)
        .nativeScroll { travel?.scroll = $0 }
        .onChange(of: row, initial: true) { if let row { last = row } }
    }

    private func scroll(to row: String?) -> DuoRowsLayout.Scroll {
        guard let travel else { return .init() }
        if let row, row != step.row {
            step.follows = step.row != nil && !focus.pointerMoved
            step.row = row
            step.touches = travel.touches
            travel.leads = step.follows
        }
        var scroll = DuoRowsLayout.Scroll(distance: travel.distance)
        guard row != nil, step.follows, step.touches == travel.touches else { return scroll }
        scroll.list = .init(offset: travel.offset, viewport: travel.viewport, room: stage.px(SettingsLayout.listRoom(stage.compact)),
                            top: stage.px(SettingsRowsRoom.top), bottom: stage.px(SettingsRowsRoom.bottom), pixels: displayScale)
        return scroll
    }
}

/// The faint group behind a subpage's advanced rows (``InsetGroup``), where the rows are laid out one by one.
private struct DuoInsetBox: View {
    let frame: CGRect
    @Environment(\.delosColors) private var colors
    @Environment(\.stage) private var stage

    var body: some View {
        let box = frame.insetBy(dx: 0, dy: -stage.px(InsetGroupLayout.paddingY))
        let shape = RoundedRectangle(cornerRadius: stage.px(InsetGroupLayout.radius), style: .continuous)
        shape.fill(colors.insetFill.color)
            .overlay(shape.strokeBorder(colors.line.color, lineWidth: stage.px(InsetGroupLayout.line)))
            .frame(width: box.width, height: box.height)
            .position(x: box.midX, y: box.midY)
            .allowsHitTesting(false)
            .accessibilityHidden(true)
    }
}

/// A column of rows, after two views of its own: the focus plate, around the row [on] (``SettingsPlateGeometry/target(_:)``), and a mark that says how
/// far up the rows were taken. Neither takes room.
struct DuoRowsLayout: Layout {
    /// The plate's place among the rows' anchors.
    static let plate = ""
    static let space = "duo-rows"

    struct Scroll: Equatable {
        /// The rows stand this much higher already (``SettingsListTravel/distance``).
        var distance = 0.0
        /// The list that goes with the focused row; nil: it stays where it is.
        var list: List?

        struct List: Equatable {
            var offset: Double, viewport: Double
            /// Free over and under the focused row, and the content's own room over and under all rows.
            var room: Double, top: Double, bottom: Double
            /// Pixels a point: the scroll view stops on whole ones.
            var pixels: Double
        }

        /// How much higher the rows stand for a focused row from [rowTop] to [rowBottom] in a column [height] high.
        func taken(rowTop: Double, rowBottom: Double, height: Double) -> Double {
            guard let list, list.viewport > 0, let goal = SettingsScrollMotion.target(
                rowTop: list.top + rowTop, rowBottom: list.top + rowBottom, current: list.offset, viewport: list.viewport,
                maxOffset: max(list.top + height + list.bottom - list.viewport, 0), room: list.room, opens: true)
            else { return distance }
            return distance + ((goal - list.offset) * list.pixels).rounded() / list.pixels
        }
    }

    let spacing: CGFloat
    let on: String?
    let scroll: Scroll

    private func heights(_ width: CGFloat?, _ subviews: Subviews) -> [CGFloat] {
        subviews.dropFirst(2).map { $0.sizeThatFits(ProposedViewSize(width: width, height: nil)).height }
    }

    private func height(_ rows: [CGFloat]) -> CGFloat { rows.reduce(0, +) + spacing * CGFloat(max(rows.count - 1, 0)) }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        CGSize(width: proposal.width ?? 0, height: height(heights(proposal.width, subviews)))
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        let rows = subviews.dropFirst(2), heights = heights(bounds.width, subviews)
        var tops: [CGFloat] = [], top = 0.0, focused = CGRect.zero
        for (row, height) in zip(rows, heights) {
            if let place = row[SettingsRowPlace.self], place.id == on {
                focused = CGRect(x: place.indent, y: top, width: bounds.width - place.indent, height: height)
            }
            tops.append(top)
            top += height + spacing
        }
        let first = bounds.minY - scroll.taken(rowTop: focused.minY, rowBottom: focused.maxY, height: height(heights))
        for (row, top) in zip(rows, tops) {
            row.place(at: CGPoint(x: bounds.minX, y: first + top), proposal: ProposedViewSize(width: bounds.width, height: nil))
        }
        let plate = SettingsPlateGeometry.target(focused).offsetBy(dx: bounds.minX, dy: first)
        subviews[0].place(at: plate.origin, proposal: ProposedViewSize(plate.size))
        subviews[1].place(at: CGPoint(x: bounds.minX, y: first), proposal: .zero)
    }
}

/// Which row a view of ``DuoRowsLayout`` is, and how far its plate stands in from its leading edge (an attached row's connector).
struct SettingsRowPlace: LayoutValueKey {
    static let defaultValue: SettingsRowPlace? = nil
    let id: String
    let indent: CGFloat
}

extension View {
    /// This view of ``SettingsRows`` is [row]. The outermost modifier: the layout sees nothing that lies deeper.
    func rowPlace(_ row: SettingRow, _ stage: Stage) -> some View {
        layoutValue(key: SettingsRowPlace.self, value: SettingsRowPlace(id: row.id, indent: row.attached ? stage.px(AttachedConnector.indent) : 0))
    }
}

/// The focus plate where ``DuoRowsLayout`` has it in this frame: it is on its way there already, so nothing here may animate its place or its size.
private struct DuoFocusPlate: View {
    let frame: CGRect
    let id: String
    let row: SettingsRowAnchor
    let shown: Bool
    /// The entrances of its rows that have ended (``EntrancePresentation/whenFinished(_:)``).
    @State private var ended = 0
    @Environment(\.reducedMotion) private var reduced

    var body: some View {
        let _ = ended
        PlateSurface(size: frame.size, tint: row.tint, row: id, shown: shown)
            // The row's press, on the row's own spring (``View/pressLook(_:)``)
            .animation(.focusScale(pressed: row.pressed, reduced: reduced)) { $0.scaleEffect(SettingsPlateGeometry.pressScale(pressed: row.pressed)) }
            .position(x: frame.midX, y: frame.midY)
            .transaction { $0.animation = nil }
            .opacity(shown ? 1 : 0)
            .animation(SettingsPlateGeometry.fade(in: shown), value: shown)
            .modifier(SettingsPlateEntrance(entrance: row.entrance))
            .onChange(of: row.entrance.map(ObjectIdentifier.init), initial: true) { row.entrance?.whenFinished { ended += 1 } }
            .allowsHitTesting(false)
            .accessibilityHidden(true)
    }
}

// MARK: The panel

/// What the panel says about the focused row, which beside it shows only its name, its value and its controls.
struct DuoHelp: Equatable {
    struct Option: Equatable {
        var label: String
        /// What it means; nil where there is nothing to say.
        var help: String?
        var current: Bool
        var swatch: RGBA?
        /// A frame rate's pictures a second, drawn as a strip.
        var frames: Int?
    }
    enum Preview: Equatable {
        case palette, background(Appearance), ambient(AmbientSettings, reduced: Bool)
    }
    enum Drawing: Equatable {
        /// A slider's value between its ends, and where other values lie on the same scale (the measured link, the recommended bitrate).
        case dial(SliderSpec, minText: String?, marks: [Mark])
        /// The sizes the row offers, one inside the other, the current one filled.
        case sizes([CGSize], current: CGSize)
    }
    struct Mark: Equatable { var value: Int, label: String, icon: String }
    /// Where an app's value comes from (the app settings).
    struct Source: Equatable { var custom = false; var icon = Symbols.accountCircle; var title: String; var text: String }

    var id: String
    var icon: String
    /// The tab, and the row's section in it.
    var place: String
    var title: String
    /// What the setting is for.
    var about: String?
    var options: [Option] = []
    var preview: Preview?
    /// The value's effect, drawn.
    var drawing: Drawing?
    /// The value a fresh profile has, while the row has another one.
    var standard: String?
    /// Technical details, set in a monospaced font (Debug info).
    var details: String?
    var impact: SettingImpact?
    var gpuFit: GpuFitNote?
    var source: Source?
    /// The last lines: what the tab is about, when a change counts.
    var foot: String?
    var enabled = true
}

extension DuoHelp {
    /// The help of [row] of any settings list: [tab] and its [foot]; [explanations] are the choices' own texts, in their order, [about] the setting's.
    static func row(_ row: SettingRow, tab: String, foot: String?, about: String? = nil, explanations: [String?] = []) -> DuoHelp {
        var help = DuoHelp(id: row.id, icon: row.icon, place: (row.section.isEmpty || row.section == tab ? [tab] : [tab, row.section]).joined(separator: " · "), title: row.label, foot: foot)
        var explained = ""
        if case let .choice(_, options, selected) = row.value, options.count > 1 {
            let texts = explanations.count == options.count ? explanations : Array(repeating: nil, count: options.count)
            help.options = options.enumerated().map { Option(label: $1, help: texts[$0], current: $0 == selected) }
            explained = selected.flatMap { texts.indices.contains($0) ? texts[$0] : nil } ?? ""
        }
        help.about = Self.about(about ?? "", row: text(of: row), explained: explained)
        if let spec = SliderSpec(row.value) { help.drawing = .dial(spec, minText: row.sliderMinText, marks: []) }
        help.impact = row.impact
        help.gpuFit = row.gpuFit
        help.enabled = row.enabled
        return help
    }

    /// A row's help without the chosen value in its first line, which its control names.
    static func text(of row: SettingRow) -> String {
        // An entry's line stands whole under its name
        if SettingsPage.isEntry(row.id), let line = row.line { return String(row.help.dropLast(("\n\n" + L("settings_page_now", line)).count)) }
        guard case .choice(let label, _, _) = row.value, row.help.hasPrefix(label + "\n") else { return row.help }
        return row.help.dropFirst(label.count).trimmingCharacters(in: .newlines)
    }

    /// [row] for the dock of the upright inner display, whose help does not name the value the row shows.
    static func unnamed(_ row: SettingRow) -> SettingRow {
        var row = row
        row.help = text(of: row)
        return row
    }

    /// What the setting is for ([about]) and what its row says now ([row]), each once and without what the chosen value's card says ([explained]).
    static func about(_ about: String, row: String, explained: String) -> String? {
        let rest = (explained.isEmpty ? row : row.replacingOccurrences(of: explained, with: "")).trimmingCharacters(in: .whitespacesAndNewlines)
        let parts = about.isEmpty || rest.contains(about) ? [rest] : explained.contains(rest) || about.contains(rest) ? [about] : [about, rest]
        let text = parts.filter { !$0.isEmpty }.joined(separator: "\n\n")
        return text.isEmpty ? nil : text
    }

    /// Settings: the focused [row], or the [tab] while none has the focus. [link]: the guidance for the bitrate.
    static func settings(_ row: SettingRow?, tab: SettingsTab, form: StreamSettingsForm, appearance: AppearanceForm?, link: LinkGuidance? = nil) -> DuoHelp {
        guard let row else { return DuoHelp(id: "tab-\(tab)", icon: tab.icon, place: L("settings_screen_title"), title: tab.label, about: tab.help) }
        let spec = SettingsCatalog.spec(row.id)
        var help = Self.row(row, tab: tab.label, foot: tab.help, about: spec?.help ?? appearance?.about(row.id),
                            explanations: form.explanations(row.id) ?? appearance?.explanations(row.id) ?? [])
        if row.id == AppearanceForm.palette {
            help.preview = .palette
            for (index, palette) in PaletteName.allCases.enumerated() where help.options.indices.contains(index) { help.options[index].swatch = AppearanceForm.swatch(palette) }
        }
        if let appearance, [AppearanceForm.heroBackground, AppearanceForm.heroBlur, AppearanceForm.heroOpacity].contains(row.id) { help.preview = .background(appearance.appearance) }
        if AmbientPreview.rows.contains(row.id) { help.preview = .ambient(form.settings.ambientSettings, reduced: appearance?.appearance.reducedMotion ?? false) }
        if row.id == StreamSettingsForm.resolution {
            let sizes = form.resolutionOptions.compactMap(\.value).map { CGSize(width: $0.width, height: $0.height) }, now = form.effectiveResolution
            help.drawing = .sizes(sizes, current: CGSize(width: now.width, height: now.height))
        }
        if row.id == StreamSettingsForm.frameRate {
            for (index, option) in form.frameRateOptions.enumerated() where help.options.indices.contains(index) { help.options[index].frames = option.value.fps }
        }
        if row.id == StreamSettingsForm.bitrate, case let .dial(spec, minText, _) = help.drawing, let link {
            var marks = [Mark(value: link.recommendation.kbps, label: L("link_recommended_plain", link.recommendation.kbps / 1000), icon: Symbols.recommend)]
            if let tested = link.tested { marks.append(Mark(value: tested.wireKbps, label: tested.transport.label + " · " + linkMbps(tested.wireKbps), icon: Symbols.linkTest)) }
            help.drawing = .dial(spec, minText: minText, marks: marks)
        }
        if let standard = Self.standard(row, form: form, appearance: appearance), standard.value != row.value, row.enabled { help.standard = standard.accessibilityValue }
        return help
    }

    /// A row of a console's settings by its own texts; without a [row] the console's [note].
    static func console(_ row: SettingRow?, tab: SettingsTab, note: String?, ambient: AmbientSettings) -> DuoHelp {
        guard let row else { return DuoHelp(id: "tab-\(tab)", icon: tab.icon, place: L("settings_screen_title"), title: tab.label, about: note ?? tab.help) }
        var help = Self.row(row, tab: tab.label, foot: note)
        if AmbientPreview.rows.contains(row.id) { help.preview = .ambient(ambient, reduced: false) }
        return help
    }

    /// Row [row] as a fresh profile on this device has it; nil for a row that holds no value.
    static func standard(_ row: SettingRow, form: StreamSettingsForm, appearance: AppearanceForm?) -> SettingRow? {
        switch row.value {
        case .toggle, .choice, .slider: break
        default: return nil
        }
        if AppearanceForm.ids.contains(row.id) {
            guard var fresh = appearance else { return nil }
            fresh.appearance = Appearance()
            return fresh.rows(row.tab).first { $0.id == row.id }
        }
        var fresh = form
        fresh.settings = StreamSettings()
        // What the row offers depends on the other settings: they stay as they are where the row's own value is one key
        if let key = SettingKey(rawValue: row.id) {
            fresh.settings = form.settings
            fresh.settings.set(key, StreamSettings().value(key))
        }
        return fresh.catalogRow(row.id)
    }
}

extension StreamSettingsForm {
    /// What each choice of row [id] means, in the order the row lists them; nil for a row whose choices have no texts.
    func explanations(_ id: String) -> [String?]? {
        switch id {
        case Self.aspectRatio: return aspectRatioOptions.map { Self.aspectRatioHelp($0.value) }
        case Self.codec: return codecOptions.map { Self.codecHelp($0.value) }
        case Self.framePacing: return framePacingOptions.map { Self.pacingHelp($0.value) }
        case SettingKey.upscalerSupersampling.rawValue:
            let plan = upscalerSizePlan, mode = settings.upscalerSettings.mode
            guard let spec = SettingsCatalog.spec(id) else { return nil }
            return choices(spec).map { UpscalerSizeText.levelHelp(Int($0.value) ?? 1, plan: plan, mode: mode) }
        default:
            guard let spec = SettingsCatalog.spec(id), case .choice = spec.kind else { return nil }
            return choices(spec).map(\.help)
        }
    }
}

extension AppearanceForm {
    func explanations(_ id: String) -> [String?]? {
        switch id {
        case Self.theme: Self.themes.map { Self.help($0) }
        case Self.palette: PaletteName.allCases.map { L("settings_native_help_palette_\($0.rawValue)") }
        case Self.background: BackgroundKind.allCases.map { Self.help($0) }
        case Self.clock: ClockFormat.allCases.map { Self.help($0) }
        case Self.motion: Self.motions.map { L($0 ? "settings_native_help_motion_reduced" : "settings_native_help_motion_full") }
        default: nil
        }
    }

    /// What a row is for, where its own help explains the chosen value.
    func about(_ id: String) -> String? {
        switch id {
        case Self.theme: L("settings_native_theme_description")
        case Self.palette: L("settings_native_palette_description")
        case Self.clock: L("settings_native_clock_description")
        case Self.motion: L("settings_native_animations_description")
        default: nil
        }
    }
}

/// The help the shown settings screen gives to the panel. The screen writes it while closed too, so it is there in the first frame after opening.
@MainActor @Observable final class DuoHelpModel {
    static let shared = DuoHelpModel()
    private(set) var help: DuoHelp?
    /// A tap on a choice in the panel picks it.
    @ObservationIgnored private(set) var pick: (Int) -> Void = { _ in }
    /// "Reset" in the panel.
    @ObservationIgnored private(set) var reset: () -> Void = {}

    func show(_ help: DuoHelp, from source: DuoHelpSource) {
        (pick, reset) = (source.pick, source.reset)
        if self.help != help { self.help = help }
    }
}

extension View {
    /// The glass under a settings list's help dock. The help travels from the dock of iPhone Duo's upright inner display into the panel under the fold.
    func duoHelpDock() -> some View { modifier(DuoHelpDock()).duoTravel("help", look: "dock", surface: true) }
}

private struct DuoHelpDock: ViewModifier {
    @Environment(\.delosColors) private var colors
    @Environment(\.stage) private var stage

    func body(content: Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: stage.px(28))
        content
            .duoInk()
            .background {
                DuoSurface {
                    GlassShape(shape, tint: colors.surface, role: .panel)
                        .overlay(shape.strokeBorder(colors.line.color, lineWidth: stage.px(1)))
                }
            }
    }
}

/// Stands unseen in a settings screen and passes its focused row's [help] to the panel. Under the open search the screen is ``EnvironmentValues/covered``
/// and passes nothing; it passes its help again when the search closes, although that help has not changed.
struct DuoHelpSource: View {
    let help: DuoHelp
    let pick: (Int) -> Void
    var reset: () -> Void = {}
    @Environment(\.duo) private var duo
    @Environment(\.covered) private var covered

    var body: some View {
        if duo != nil {
            Color.clear.onChange(of: covered ? nil : help, initial: true) { _, now in if let now { DuoHelpModel.shared.show(now, from: self) } }.accessibilityHidden(true)
        }
    }
}

/// Settings, an app's settings, the PlayStation settings and Debug info in the panel of the unfolded iPhone Duo: the focused row's help (``DuoHelp``) in
/// one glass card over the whole panel, its last lines at the card's foot; it scrolls where the help is longer.
struct SettingsDuoSide: View {
    let focus: FocusModel
    let actions: ShellActions
    @Environment(\.delosColors) private var colors
    /// The apps with a value of their own for the focused row (App settings).
    @State private var custom: [String] = []

    var body: some View {
        let help = DuoHelpModel.shared.help
        // The console's settings keep the PlayStation side's colours
        let console = if case .playStationSettings = actions.navigator.current { true } else { false }
        DuoHelpPanel(help: help, custom: custom)
            .playStationColors(console)
            .task(id: help?.id) { custom = help.map { apps(owning: $0.id) } ?? [] }
    }

    private func apps(owning id: String) -> [String] {
        guard actions.navigator.current == .settings, let key = GameSettingsOverride.Key(rawValue: id), let host = actions.libraryHostID,
              let profile = actions.profiles.current?.id else { return [] }
        let store = GameSettingsStore()
        return (actions.hosts.apps[host] ?? []).filter { store.load(profile: profile, hostID: host, appID: $0.id).keys.contains(key) }.map(\.title)
    }
}

private struct DuoHelpPanel: View {
    let help: DuoHelp?
    let custom: [String]
    @Environment(\.duo) private var duo
    @Environment(\.stage) private var stage

    var body: some View {
        let low = duo?.pose == .clamshell, insets = DuoSettings.panel(stage, low: low)
        ZStack(alignment: .topLeading) {
            if let help {
                DuoHelpCard(help: help, custom: custom, low: low)
                    .id(help.id)
                    .transition(.opacity.animation(.easeInOut(duration: Motion.fade / 1000)))
            }
        }
        .animation(.easeInOut(duration: Motion.fade / 1000), value: help?.id)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .padding(EdgeInsets(top: stage.px(insets.top), leading: stage.px(insets.leading), bottom: stage.px(insets.bottom), trailing: stage.px(insets.trailing)))
    }
}

/// The search in the panel: the focused result's whole help, since a result shows only its name and its tab; else what the search is for.
struct DuoSearchHelp: View {
    let model: SettingsSearchModel
    let focus: FocusModel

    var body: some View {
        let row = model.found.first { focus.isFocused(AnyHashable(SettingsSearchView.resultID($0.id))) }
        DuoHelpSource(help: row.map { row in
            DuoHelp(id: row.id, icon: row.icon, place: row.note ?? L("settings_screen_title"), title: row.label, about: row.help, impact: row.impact, gpuFit: row.gpuFit, enabled: row.enabled)
        } ?? DuoHelp(id: "search", icon: Symbols.search, place: L("settings_screen_title"), title: L("settings_screen_search_placeholder"), about: L("settings_screen_search_hint")), pick: { _ in })
    }
}

private struct DuoHelpCard: View {
    let help: DuoHelp
    let custom: [String]
    /// Under the fold of the clamshell: low and wide, what the setting is for beside its choices.
    let low: Bool
    @Environment(\.delosColors) private var colors
    @Environment(\.stage) private var stage

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: stage.px(DuoSettings.panelCorner))
        ViewThatFits(in: .vertical) {
            ForEach(drawings, id: \.self) { content(fills: true, drawing: $0) }
            // The tab's own line is the first to go before the help scrolls
            if help.foot != nil { content(fills: true, drawing: drawings.last ?? 0, footed: false) }
            AutoScrollingHelp(identity: help.id, edgeFade: 28, firstPause: SettingsReadingMotion.dockFirstPause) { content(fills: false, drawing: drawings.last ?? 0) }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .clipShape(shape)
        .duoInk()
        .background {
            DuoSurface {
                GlassShape(shape, tint: colors.surface, role: .panel)
                    .overlay(shape.strokeBorder(colors.line.color, lineWidth: stage.px(1)))
            }
        }
        .duoTravel("help", look: [stage.width, low ? 1 : 0], surface: true)
    }

    /// The heights the sizes' drawing may have, stage pixels: it gets smaller before the panel scrolls (L12).
    private var drawings: [Double] {
        guard case .sizes = help.drawing else { return [0] }
        return low ? [260, 200, 150] : [380, 300, 220]
    }

    /// The help has something to show beside its texts.
    private var shows: Bool { help.preview != nil || help.drawing != nil || !help.options.isEmpty || help.details != nil }

    /// [fills]: as high as the card, the last lines at its foot.
    private func content(fills: Bool, drawing: Double, footed: Bool = true) -> some View {
        Group {
            if low, shows {
                HStack(alignment: .top, spacing: stage.px(DuoSettings.panelPad)) {
                    VStack(alignment: .leading, spacing: stage.px(28)) {
                        head
                        words
                        effect
                        if footed { last.frame(maxHeight: fills ? .infinity : nil, alignment: .bottom) }
                    }
                    .frame(maxWidth: .infinity, alignment: .topLeading)
                    VStack(alignment: .leading, spacing: stage.px(28)) { shown(drawing) }.frame(maxWidth: .infinity, alignment: .topLeading)
                }
            } else {
                VStack(alignment: .leading, spacing: stage.px(28)) {
                    head
                    words
                    shown(drawing)
                    effect
                    if footed { last.frame(maxHeight: fills ? .infinity : nil, alignment: .bottom) }
                }
            }
        }
        .padding(stage.px(DuoSettings.panelPad))
        .frame(maxWidth: .infinity, alignment: .topLeading)
    }

    @ViewBuilder private var words: some View {
        if let source = help.source { sourceBox(source) }
        if let about = help.about { paragraph(about) }
        if !help.enabled { paragraph(L("settings_screen_unavailable")) }
        if let note = help.gpuFit { GpuFitHelp(note: note) }
    }

    @ViewBuilder private func shown(_ height: Double) -> some View {
        preview
        switch help.drawing {
        case let .dial(spec, minText, marks): DuoDial(spec: spec, minText: minText, marks: marks).modifier(Greyed(on: !help.enabled))
        case let .sizes(sizes, current): DuoSizes(sizes: sizes, current: current, height: height)
        case nil: EmptyView()
        }
        if !help.options.isEmpty { options }
        if let details = help.details {
            Text(details)
                .font(.system(size: stage.tpx(20), design: .monospaced))
                .lineSpacing(stage.tpx(20) * 0.35)
                .foregroundStyle(colors.text2.color)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    @ViewBuilder private var effect: some View {
        if let impact = help.impact { cost(impact) }
        if let standard = help.standard { standardLine(standard) }
        if !custom.isEmpty { sourceBox(.init(custom: true, title: L("settings_game_panel_title"), text: custom.joined(separator: ", "))) }
    }

    @ViewBuilder private var last: some View {
        if let foot = help.foot { footer(foot) }
    }

    /// "Default · Automatic" with Reset, while the row has another value.
    private func standardLine(_ value: String) -> some View {
        HStack(spacing: stage.px(16)) {
            Text(L("settings_screen_dot_join", L("devices_status_default"), value))
                .font(DelosFonts.figtree(stage.tpx(23)))
                .foregroundStyle(colors.text2.color)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
            Button { DuoHelpModel.shared.reset() } label: {
                HStack(spacing: stage.px(10)) {
                    SymbolView(symbol: Symbols.reset, size: 26, color: colors.accentText)
                    Text(L("row_reset")).font(DelosFonts.figtree(stage.tpx(23), .semibold)).foregroundStyle(colors.text.color)
                }
                .fixedSize()
                .padding(.horizontal, stage.px(26))
                .frame(height: stage.px(77))
                .background(Capsule().fill(colors.text.opacity(0.07).color))
                .overlay(Capsule().strokeBorder(colors.line.color, lineWidth: stage.px(1)))
                .contentShape(Capsule())
            }
            .pressButton()
            .focusable(false)
        }
    }

    private var head: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: stage.px(24)) {
                ZStack {
                    Circle().fill(colors.fill.color)
                    SymbolView(symbol: help.icon, size: 50, color: colors.onFill, filled: true)
                }
                .frame(width: stage.px(92), height: stage.px(92))
                DotLines(help.place.uppercased(with: .current))
                    .font(DelosFonts.figtree(stage.tpx(19.5), .semibold))
                    .tracking(stage.tpx(19.5) * 0.08)
                    .foregroundStyle(colors.accentText.color)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            Text(help.title)
                .font(DelosFonts.unbounded(stage.tpx(36)))
                .foregroundStyle(colors.text.color)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.top, stage.px(28))
        }
    }

    private func paragraph(_ text: String) -> some View {
        Text(text)
            .font(DelosFonts.figtree(stage.tpx(25)))
            .lineSpacing(stage.tpx(25) * 0.3)
            .foregroundStyle(colors.text2.color)
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading)
    }

    @ViewBuilder private var preview: some View {
        switch help.preview {
        case .palette: HelpExtras.swatches(colors: colors, stage: stage)
        case .background(let appearance): BackgroundPreview(appearance: appearance, large: true).fixedSize(horizontal: false, vertical: true).layoutPriority(1)
        case let .ambient(settings, reduced): AmbientPreview(settings: settings, reducedMotion: reduced)
        case nil: EmptyView()
        }
    }

    // MARK: Choices

    /// Every value the row offers: with a text of its own a card across the panel, without one a cell of two columns. A tap picks it.
    private var options: some View {
        let explained = help.options.contains { $0.help != nil }
        let columns = explained ? 1 : 2, all = Array(help.options.enumerated())
        return Grid(horizontalSpacing: stage.px(24), verticalSpacing: stage.px(24)) {
            ForEach(Array(stride(from: 0, to: all.count, by: columns)), id: \.self) { start in
                GridRow {
                    ForEach(all[start..<min(start + columns, all.count)], id: \.offset) { index, option in
                        Button { DuoHelpModel.shared.pick(index) } label: { card(option, wide: explained) }
                            .pressButton()
                            .focusable(false)
                            .disabled(!help.enabled || option.current)
                            .accessibilityAddTraits(option.current ? .isSelected : [])
                    }
                    if all.count - start < columns { Color.clear.gridCellUnsizedAxes([.horizontal, .vertical]) }
                }
            }
        }
        // Each row as high as its own cards, however little room the half has
        .fixedSize(horizontal: false, vertical: true)
    }

    private func card(_ option: DuoHelp.Option, wide: Bool) -> some View {
        let shape = RoundedRectangle(cornerRadius: stage.px(24))
        return VStack(alignment: .leading, spacing: stage.px(6)) {
            HStack(spacing: stage.px(12)) {
                if let swatch = option.swatch { Circle().fill(swatch.color).frame(width: stage.px(24), height: stage.px(24)) }
                DotLines(option.label)
                    .font(DelosFonts.figtree(stage.tpx(25), .semibold))
                    .foregroundStyle(colors.text.color)
                    .multilineTextAlignment(.leading)
                    .frame(maxWidth: .infinity, alignment: .leading)
                // A cell of two columns has no room for it: its frame marks the chosen value
                if option.current, wide { SymbolView(symbol: Symbols.check, size: 28, color: colors.accentText) }
            }
            if let frames = option.frames { DuoFrames(fps: frames, on: option.current) }
            if let text = option.help {
                Text(text)
                    .font(DelosFonts.figtree(stage.tpx(22)))
                    .lineSpacing(stage.tpx(22) * 0.25)
                    .foregroundStyle(colors.text2.color)
                    .multilineTextAlignment(.leading)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(.horizontal, stage.px(24))
        .padding(.vertical, stage.px(18))
        .frame(maxWidth: .infinity, minHeight: stage.px(77), maxHeight: .infinity, alignment: .leading)
        .background(shape.fill((option.current ? colors.accent.opacity(0.14) : colors.text.opacity(0.05)).color))
        .overlay(shape.strokeBorder((option.current ? colors.accent : colors.line).color, lineWidth: stage.px(option.current ? 2 : 1)))
        .contentShape(shape)
    }

    // MARK: Cost, source, foot

    private func cost(_ impact: SettingImpact) -> some View {
        VStack(alignment: .leading, spacing: stage.px(14)) {
            HStack(spacing: stage.px(24)) {
                ForEach(Array(ImpactAxes.all.enumerated()), id: \.offset) { index, axis in
                    VStack(alignment: .leading, spacing: stage.px(8)) {
                        ImpactChip(glyph: axis.glyph, level: impact.levels[index], glyphColor: colors.text2)
                        Text(axis.name).font(DelosFonts.figtree(stage.tpx(21))).foregroundStyle(colors.text3.color)
                        Text(ImpactAxes.levelWord(impact.levels[index])).font(DelosFonts.figtree(stage.tpx(25), .semibold)).foregroundStyle(colors.text.color)
                    }
                    .lineLimit(1)
                    .padding(stage.px(20))
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(RoundedRectangle(cornerRadius: stage.px(24)).fill(colors.text.opacity(0.05).color))
                    .overlay(RoundedRectangle(cornerRadius: stage.px(24)).strokeBorder(colors.line.color, lineWidth: stage.px(1)))
                }
            }
            Text(L("impact_legend")).font(DelosFonts.figtree(stage.tpx(20))).foregroundStyle(colors.text3.color)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(ImpactAxes.description(impact))
    }

    private func sourceBox(_ source: DuoHelp.Source) -> some View {
        let shape = RoundedRectangle(cornerRadius: stage.px(24)), tint = colors.accent3
        return VStack(alignment: .leading, spacing: stage.px(8)) {
            HStack(spacing: stage.px(12)) {
                SymbolView(symbol: source.custom ? Symbols.tune : source.icon, size: 28, color: source.custom ? colors.accent3Text : colors.text2, filled: true)
                Text(source.title)
                    .font(DelosFonts.figtree(stage.tpx(24), .bold))
                    .foregroundStyle((source.custom ? colors.accent3Text : colors.text2).color)
            }
            Text(source.text).font(DelosFonts.figtree(stage.tpx(22))).foregroundStyle(colors.text2.color).fixedSize(horizontal: false, vertical: true)
        }
        .padding(stage.px(24))
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(shape.fill((source.custom ? tint.opacity(0.22) : colors.text.opacity(0.06)).color))
        .overlay(shape.strokeBorder((source.custom ? tint.opacity(0.5) : colors.line).color, lineWidth: stage.px(1)))
    }

    private func footer(_ text: String) -> some View {
        VStack(alignment: .leading, spacing: stage.px(20)) {
            Rectangle().fill(colors.line.color).frame(height: stage.px(1))
            Text(text)
                .font(DelosFonts.figtree(stage.tpx(21)))
                .lineSpacing(stage.tpx(21) * 0.25)
                .foregroundStyle(colors.text3.color)
                .fixedSize(horizontal: false, vertical: true)
        }
    }
}

// MARK: Drawings

/// A slider's value on three quarters of a ring, from the lowest at the left foot to the highest at the right one, with the [marks] on the same scale and
/// named beside it.
private struct DuoDial: View {
    let spec: SliderSpec
    let minText: String?
    let marks: [DuoHelp.Mark]
    @Environment(\.delosColors) private var colors
    @Environment(\.stage) private var stage
    @Environment(\.reducedMotion) private var reduced
    private static let side = 330.0, line = 18.0, arc = 0.75

    var body: some View {
        VStack(spacing: stage.px(20)) {
            ring.frame(width: stage.px(Self.side), height: stage.px(Self.side)).frame(maxWidth: .infinity)
            if !marks.isEmpty {
                VStack(alignment: .leading, spacing: stage.px(10)) {
                    ForEach(marks, id: \.icon) { mark in
                        HStack(spacing: stage.px(14)) {
                            SymbolView(symbol: mark.icon, size: 28, color: colors.accent3Text)
                            Text(mark.label).font(DelosFonts.figtree(stage.tpx(23))).foregroundStyle(colors.text2.color)
                        }
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .accessibilityElement(children: .combine)
    }

    private var ring: some View {
        let line = stage.px(Self.line)
        return ZStack {
            Circle().trim(from: 0, to: Self.arc).stroke(colors.text.opacity(0.12).color, style: StrokeStyle(lineWidth: line, lineCap: .round)).rotationEffect(.degrees(135)).padding(line)
            Circle().trim(from: 0, to: max(Self.arc * spec.fraction(spec.value), 0.001))
                .stroke(LinearGradient(colors: [colors.gradientEnd.color, colors.accent.color], startPoint: .top, endPoint: .bottom), style: StrokeStyle(lineWidth: line, lineCap: .round))
                .rotationEffect(.degrees(135))
                .padding(line)
                .animation(reduced ? nil : Motion.out(160), value: spec.value)
            ForEach(marks, id: \.icon) { mark in
                SymbolView(symbol: mark.icon, size: 24, color: colors.accent3Text)
                    .rotationEffect(.degrees(-(135 + 360 * Self.arc * spec.fraction(mark.value))))
                    .offset(x: stage.px(Self.side / 2 - Self.line - 34))
                    .rotationEffect(.degrees(135 + 360 * Self.arc * spec.fraction(mark.value)))
            }
            VStack(spacing: stage.px(2)) {
                Text(spec.numberText(spec.value)).font(DelosFonts.unbounded(stage.tpx(58))).monospacedDigit().foregroundStyle(colors.text.color)
                Text(spec.unit.trimmingCharacters(in: .whitespaces)).font(DelosFonts.figtree(stage.tpx(25), .semibold)).foregroundStyle(colors.text2.color)
            }
            HStack {
                Text(minText ?? spec.numberText(spec.min))
                Spacer(minLength: stage.px(24))
                Text(spec.numberText(spec.max))
            }
            .font(DelosFonts.figtree(stage.tpx(22), .semibold))
            .foregroundStyle(colors.text3.color)
            .padding(.horizontal, stage.px(40))
            .frame(maxHeight: .infinity, alignment: .bottom)
        }
        .lineLimit(1)
    }
}

/// The picture sizes a row offers in their true proportion, all from one corner, the current one filled.
private struct DuoSizes: View {
    let sizes: [CGSize]
    let current: CGSize
    let height: Double
    @Environment(\.delosColors) private var colors
    @Environment(\.stage) private var stage

    var body: some View {
        GeometryReader { proxy in
            let all = Array(Set(sizes.map(Key.init) + [Key(current)])).sorted { $0.area > $1.area }
            let k = min(proxy.size.width / (all.map(\.width).max() ?? 1), proxy.size.height / (all.map(\.height).max() ?? 1))
            ZStack(alignment: .bottomLeading) {
                ForEach(all, id: \.self) { size in
                    let on = size == Key(current), shape = RoundedRectangle(cornerRadius: stage.px(14))
                    shape.fill((on ? colors.accent.opacity(0.2) : colors.text.opacity(0.03)).color)
                        .overlay(shape.strokeBorder((on ? colors.accent : colors.line).color, lineWidth: stage.px(on ? 3 : 1.5)))
                        .frame(width: size.width * k, height: size.height * k)
                        .zIndex(on ? 1 : 0)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottom)
        }
        .frame(height: stage.px(height))
        .accessibilityHidden(true)
    }

    private struct Key: Hashable {
        let width: Double, height: Double
        init(_ size: CGSize) { (width, height) = (size.width, size.height) }
        var area: Double { width * height }
    }
}

/// The pictures of a sixth of a second at [fps] on one time axis: more of them stand closer.
private struct DuoFrames: View {
    let fps: Int
    let on: Bool
    @Environment(\.delosColors) private var colors
    @Environment(\.stage) private var stage

    var body: some View {
        Canvas { context, size in
            let count = max(Double(fps) / 6, 1), width = stage.px(5)
            for frame in 0..<Int(count.rounded(.up)) {
                let x = Double(frame) / count * (size.width - width)
                context.fill(Path(roundedRect: CGRect(x: x, y: 0, width: width, height: size.height), cornerRadius: width / 2), with: .color((on ? colors.accent : colors.text3).color))
            }
        }
        .frame(height: stage.px(22))
        .accessibilityHidden(true)
    }
}
