import DelosData
import SwiftUI

/// The device page's table: the label column and the value column, as in the prototype (the values narrower on a compact stage),
/// the card's padding (DeviceDetailsScreen.kt `LABEL_COLUMN`, `VALUE_COLUMN`, `CARD_PADDING_X`, `CARD_PADDING_Y`).
enum DeviceDetailsTable {
    static let labelColumn = 320.0, valueColumn = 620.0, cardPaddingX = 40.0, cardPaddingY = 8.0

    /// The table's columns on a stage; iPhone Duo's beside its rail and over its fold are narrower, so the whole table stands there without pages.
    struct Columns: Equatable {
        var label = labelColumn, value = valueColumn, pad = cardPaddingX
        /// The rows' least height.
        var row = 74.0

        init(_ stage: Stage, _ duo: Duo?) {
            if duo != nil, stage.width < Stage.minStageWidth {
                (label, pad) = (216, 28)
                value = stage.width - stage.safe.leading - stage.safe.trailing - 2 * Duo.margin - label - 2 * pad
            } else if duo?.low == true {
                (label, value, pad) = duo?.pose == .tent ? (210, 270, 24) : (230, 300, 28)
            } else {
                value = DeviceDetailsTable.value(stage)
            }
        }

        /// ``DeviceDetailsFit/Layout/sideLow``'s, beside a heading [head] wide in an area [area] wide.
        init(low stage: Stage, area: Double, head: Double) {
            (label, pad, row) = (DeviceDetailsFit.lowLabel, DeviceDetailsFit.lowPad, DeviceDetailsFit.lowRow)
            value = DeviceDetailsFit.lowValue(area: area, head: head, most: DeviceDetailsTable.value(stage))
        }

        var card: Double { 2 * pad + label + value }
    }

    /// The value column on [stage]: ``valueColumn``, narrower where the stage is.
    static func value(_ stage: Stage) -> Double { min(valueColumn, stage.width - 2 * Compact.side - 2 * cardPaddingX - labelColumn) }

    /// The card's width on [stage].
    static func card(_ stage: Stage) -> Double { 2 * cardPaddingX + labelColumn + value(stage) }

    static func label(_ row: DeviceDetails.Row) -> String {
        switch row {
        case .device: "device_details_device"
        case .platform: "device_details_platform"
        case .processor: "device_details_processor"
        case .graphicsChip: "device_details_graphics_chip"
        case .graphicsDriver: "device_details_graphics_driver"
        case .display: "device_details_display"
        case .memory: "device_details_memory"
        }
    }

    /// The prototype's icons: a device, a stack, a chip, an image, a terminal, a monitor and a database (DeviceDetailsScreen.kt `icon`).
    static func icon(_ row: DeviceDetails.Row) -> String {
        switch row {
        case .device: Symbols.deviceModel
        case .platform: Symbols.upscalerMode
        case .processor: Symbols.memory
        case .graphicsChip: Symbols.image
        case .graphicsDriver: Symbols.terminal
        case .display: Symbols.monitor
        case .memory: Symbols.providerIgdb
        }
    }
}

/// The pages of the device page's table and whether it shows them (``DeviceDetailsFit``), for its host: the hint bar names D-pad ← →
/// (Browse) while [paged], and the host turns the pages while OK keeps the focus (DeviceDetailsScreen.kt `onPages`, `dpadPages`).
@MainActor @Observable final class DeviceDetailsPages {
    var page = 0
    var count = 1
    var paged = false

    /// The page [by] pages on, or false when there is none (the press passes on to the focus).
    func turn(by: Int) -> Bool {
        guard paged, let next = BenchmarkResultFit.turn(page, by: by, count: count) else { return false }
        page = next
        return true
    }
}

/// One row of the table: the accent2 icon and the label in text2, the value beside them (at most two lines) (`DetailsRow`).
private struct DetailsRow: View {
    let row: DeviceDetails.Row
    let text: String
    let columns: DeviceDetailsTable.Columns
    @Environment(\.duo) private var duo
    @Environment(\.delosColors) private var colors
    @Environment(\.stage) private var stage

    var body: some View {
        HStack(spacing: 0) {
            HStack(spacing: stage.px(14)) {
                SymbolView(symbol: DeviceDetailsTable.icon(row), size: 28, color: colors.accent2Text).duoTravel(element("icon"), pair: "table")
                Text(L(DeviceDetailsTable.label(row)))
                    .font(DelosFonts.figtree(stage.tpx(22), .semibold))
                    .foregroundStyle(colors.text2.color)
                    .lineLimit(1)
                    .duoTravel(element("label"), wraps: true, pair: "table")
            }
            .frame(width: stage.px(columns.label), alignment: .leading)
            Text(verbatim: text)
                .font(DelosFonts.figtree(stage.tpx(25), .medium))
                .foregroundStyle(colors.text.color)
                .lineLimit(2)
                .fixedSize(horizontal: false, vertical: true)
                .duoTravel(element("value"), wraps: true, pair: "table")
                .frame(width: stage.px(columns.value), alignment: .leading)
        }
        .padding(.vertical, stage.px(8))
        .frame(minHeight: stage.px(duo?.pose == .tent ? 58 : columns.row))
        .accessibilityElement(children: .combine)
    }

    /// Its [part] among what travels between iPhone Duo's layouts (in the pages of ``DetailsPager``, which is an element itself, a part of that).
    private func element(_ part: String) -> String { "\(part)-\(row)" }
}

/// The line between two rows, as wide as the table; [row]: the one under it, where the lines travel by themselves.
private struct DetailsRowLine: View {
    var row: DeviceDetails.Row?
    let columns: DeviceDetailsTable.Columns
    @Environment(\.delosColors) private var colors
    @Environment(\.stage) private var stage

    var body: some View {
        DuoSurface { Rectangle().fill(colors.line.color) }.frame(width: stage.px(columns.label + columns.value), height: stage.px(1)).duoTravel(row.map { "line-\($0)" }, pair: "table")
    }
}

extension View {
    /// The result's glass card around the table or the pager (`detailsCard`).
    fileprivate func detailsCard(_ columns: DeviceDetailsTable.Columns) -> some View { modifier(DetailsCard(pad: columns.pad)) }
}

private struct DetailsCard: ViewModifier {
    let pad: Double
    @Environment(\.delosColors) private var colors
    @Environment(\.stage) private var stage

    func body(content: Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: stage.px(34), style: .continuous)
        content
            .padding(.horizontal, stage.px(pad))
            .padding(.vertical, stage.px(DeviceDetailsTable.cardPaddingY))
            .background {
                DuoSurface {
                    GlassShape(shape, tint: colors.surface, role: .panel)
                        .overlay(shape.strokeBorder(colors.line.color, lineWidth: stage.px(1)))
                }
                .duoTravel("table")
            }
    }
}

/// The [rows] in the benchmark result's glass table (`DetailsTable`).
private struct DetailsTable: View {
    let rows: [(row: DeviceDetails.Row, value: String)]
    let columns: DeviceDetailsTable.Columns

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            ForEach(Array(rows.enumerated()), id: \.offset) { index, entry in
                if index > 0 { DetailsRowLine(row: entry.row, columns: columns) }
                DetailsRow(row: entry.row, text: entry.value, columns: columns)
            }
        }
        .detailsCard(columns)
    }
}

/// The table in pages of ``DeviceDetailsFit/pageRows`` rows in the same card (owner, 2026-12-15; prototype `p2-device.html`, A on a
/// compact stage; `DetailsPager`): a strip at its top (the benchmark pager's arrows around a position bar per page, ``PagerCorner``)
/// and, clipped to one page, the pages side by side, as high as the fullest one, moved to [page] on the geometry spring and fading at
/// the clip's sides and page by page while they turn (``PagerTurn``). [onPage] nil: laid out only to be measured.
private struct DetailsPager: View {
    let rows: [(row: DeviceDetails.Row, value: String)]
    let page: Int
    let onPage: ((Int) -> Void)?
    @Environment(\.reducedMotion) private var reduced

    var body: some View {
        DetailsPagerCard(at: Double(page), rows: rows, page: page, onPage: onPage)
            .animation(reduced || onPage == nil ? nil : geometrySpring, value: page)
    }
}

/// The pager card at [at], the page the spring has reached.
private struct DetailsPagerCard: View, Animatable {
    var at: Double
    let rows: [(row: DeviceDetails.Row, value: String)]
    let page: Int
    let onPage: ((Int) -> Void)?
    @Environment(\.stage) private var stage
    @Environment(\.duo) private var duo

    nonisolated var animatableData: Double {
        get { at }
        set { at = newValue }
    }

    var body: some View {
        let columns = DeviceDetailsTable.Columns(stage, duo)
        let width = columns.label + columns.value
        let pages = stride(from: 0, to: rows.count, by: DeviceDetailsFit.pageRows).map { Array(rows[$0..<min($0 + DeviceDetailsFit.pageRows, rows.count)]) }
        let turn = PagerTurn(at: at, rest: Double(page))
        VStack(alignment: .leading, spacing: 0) {
            if pages.count > 1 {
                PagerCorner(count: pages.count, page: page, onPage: onPage)
                    .frame(width: stage.px(width), height: stage.px(DeviceDetailsFit.strip))
                DetailsRowLine(columns: columns)
            }
            HStack(alignment: .top, spacing: 0) {
                ForEach(Array(pages.enumerated()), id: \.offset) { i, shown in
                    VStack(alignment: .leading, spacing: 0) {
                        ForEach(Array(shown.enumerated()), id: \.offset) { index, entry in
                            if index > 0 { DetailsRowLine(columns: columns) }
                            DetailsRow(row: entry.row, text: entry.value, columns: columns)
                        }
                    }
                    .frame(width: stage.px(width), alignment: .topLeading)
                    .opacity(turn.alpha(i))
                }
            }
            .fixedSize()
            .offset(x: -stage.px(turn.at * width))
            .frame(width: stage.px(width), alignment: .topLeading)
            .pagerClip(turn)
        }
        .detailsCard(columns)
    }
}

/// The device page (owner, 2026-12-14, prototype F2; DeviceDetailsScreen.kt `DeviceDetailsPage`): [title], [note], the table of
/// [details] and OK. The device benchmark's second slide and Settings → About → Device details show it alike; [first] is the entrance
/// index of the title; [fill]: the heading, the table and OK spread over the whole height (the benchmark's device slide, as tall as
/// its result slide).
///
/// Its layout is the first of ``DeviceDetailsFit/Layout`` that fits the page's area (owner, 2026-12-15; prototype `p2-device.html`,
/// A): F2 where it fits, else the heading beside the table, else the table in pages (D-pad ← → while OK keeps the focus, [pages]),
/// else the pages with the note beside OK. Each is laid out as it would be shown and measured hidden.
struct DeviceDetailsPage: View {
    let title: String
    let note: String
    let details: DeviceDetails
    let focus: FocusModel
    let pages: DeviceDetailsPages
    let onOk: @MainActor () -> Void
    var first = 0
    var fill = false
    @Environment(\.stage) private var stage
    @Environment(\.duo) private var duo
    @State private var needs: [DeviceDetailsFit.Layout: CGSize] = [:]
    @State private var titleWidth: Double?

    static let okID = "details-ok"
    /// The parts rise in one after another, 80 ms apart, like the benchmark result.
    static let entranceStep = 80.0
    /// The fade at a page's cut edges while its last layout scrolls because no layout fits (L12; Android `OVERFLOW_FADE`): the device
    /// page, the benchmark's result slide, "Who's playing?".
    static let overflowFade = 32.0

    var body: some View {
        let rows = details.rows(.localized).map { (row: $0.row, value: $0.value) }
        GeometryReader { proxy in
            let k = stage.scale
            // iPhone Duo: the whole table always, under its heading beside the rail, right of it over the fold of the clamshell; the heading wraps
            let upright = duo != nil && stage.width < Stage.minStageWidth, low = duo?.low == true
            let areaWidth = proxy.size.width / k - 2 * (upright ? Duo.margin : low ? Compact.margin : Compact.side) - stage.safe.leading - stage.safe.trailing
            let offered: [DeviceDetailsFit.Layout] = upright || duo?.pose == .tall ? [.today] : low ? [.side] : DeviceDetailsFit.Layout.allCases
            let height = proxy.size.height / k
            let parts = DetailsParts(title: title, note: note, rows: rows, headWidth: low ? areaWidth - DeviceDetailsFit.sideGap - DeviceDetailsTable.Columns(stage, duo).card : max(DeviceDetailsFit.headMin, titleWidth ?? 0),
                                     wraps: duo != nil,
                                     areaWidth: areaWidth, reach: FocusSpacing.pillReach(), first: first)
            let list = offered.compactMap { layout in
                needs[layout].map { DeviceDetailsFit.Need(layout: layout, width: $0.width, height: $0.height) }
            }
            let need = titleWidth != nil && list.count == offered.count
                ? DeviceDetailsFit.choose(list, width: areaWidth, height: height) : nil
            let gaps = need.map { $0.layout.pages ? DeviceDetailsFit.gaps(need: $0.height, height: height) : (head: DeviceDetailsFit.head, foot: DeviceDetailsFit.foot) }
            ZStack {
                if let need, let gaps {
                    // When not even the last layout fits (a small stage, a large interface), the page scrolls in the area, the last
                    // resort (L12), instead of running into the hint bar; never squeezed (DeviceDetailsScreen.kt:290-304)
                    if DeviceDetailsFit.scrolls(need, height: height) {
                        ScrollView(.vertical, showsIndicators: false) {
                            DetailsLayout(layout: need.layout, parts: parts, head: gaps.head, foot: gaps.foot, fillHeight: nil,
                                          page: pages.page, onPage: turn, onOk: onOk, focus: focus)
                                // OK's focus ring keeps the focus air from the scroll's cut edges (L13)
                                .padding(.vertical, stage.px(parts.reach + FocusSpacing.air))
                                .frame(maxWidth: .infinity)
                                // In the dissolve's layer glass sees no backdrop: it blurred the page's own texts into blotches
                                .environment(\.glassFlat, true)
                                .edgeDissolveItem(room: EdgeDissolve.focusRoom)
                        }
                        .focusable(false)
                        // It opens at its end: OK, the page's only focus, whole with its room (the title above scrolls back in)
                        .defaultScrollAnchor(.bottom)
                        .scrollEdgeFade(.vertical, FadeEdges(Self.overflowFade))
                    } else {
                        DetailsLayout(layout: need.layout, parts: parts, head: gaps.head, foot: gaps.foot, fillHeight: fill ? height : nil,
                                      page: pages.page, onPage: turn, onOk: onOk, focus: focus)
                    }
                }
            }
            // Centred in the area
            .frame(width: proxy.size.width, height: proxy.size.height)
            .background(alignment: .topLeading) {
                ZStack(alignment: .topLeading) {
                    Text(title).font(DelosFonts.unbounded(stage.tpx(56))).fixedSize()
                        .onGeometryChange(for: Double.self) { $0.size.width / k } action: { titleWidth = $0 }
                    ForEach(DeviceDetailsFit.Layout.allCases, id: \.self) { layout in
                        DetailsLayout(layout: layout, parts: parts, head: layout.pages ? DeviceDetailsFit.floorHead : DeviceDetailsFit.head,
                                      foot: layout.pages ? DeviceDetailsFit.floorFoot : DeviceDetailsFit.foot, fillHeight: nil, page: 0,
                                      onPage: { _ in }, onOk: onOk, focus: nil)
                            .fixedSize()
                            .onGeometryChange(for: CGSize.self) { CGSize(width: $0.size.width / k, height: $0.size.height / k) } action: {
                                needs[layout] = $0
                            }
                    }
                }
                .hidden()
                .environment(\.glassFlat, true)
                .accessibilityHidden(true)
                .allowsHitTesting(false)
                .environment(\.duoScene, nil)
            }
            .onChange(of: need?.layout, initial: true) { _, layout in
                pages.count = DeviceDetailsFit.pageCount(rows.count)
                pages.paged = (layout?.pages ?? false) && pages.count > 1
                if pages.page >= pages.count { pages.page = 0 }
            }
        }
        .onDisappear { pages.paged = false }
    }

    private func turn(_ next: Int) {
        guard next != pages.page else { return }
        pages.page = next
    }
}

/// What every layout of the device page shows: [rows], the heading column's [headWidth] (``DeviceDetailsFit/Layout/side``), the
/// content area's [areaWidth] and OK's focus [reach] (`DetailsParts`).
private struct DetailsParts {
    let title: String
    let note: String
    let rows: [(row: DeviceDetails.Row, value: String)]
    let headWidth: Double
    /// The title, smaller, and the note wrap in their column (iPhone Duo).
    var wraps = false
    let areaWidth: Double
    let reach: Double
    let first: Int
}

/// The device page as [layout] builds it (`DetailsLayout`), [head] between the heading and the table and [foot] above OK's row;
/// [fillHeight]: at least that high, its parts spread over it. [focus] nil: laid out only to be measured (no focus, no entrance, the
/// pager standing still).
private struct DetailsLayout: View {
    let layout: DeviceDetailsFit.Layout
    let parts: DetailsParts
    let head: Double
    let foot: Double
    let fillHeight: Double?
    let page: Int
    let onPage: (Int) -> Void
    let onOk: @MainActor () -> Void
    let focus: FocusModel?
    @Environment(\.delosColors) private var colors
    @Environment(\.stage) private var stage
    @Environment(\.duo) private var duo

    private var measuring: Bool { focus == nil }
    private func entrance(_ index: Int) -> Int? { measuring ? nil : parts.first + index }

    var body: some View {
        switch layout {
        case .today:
            VStack(spacing: 0) {
                VStack(spacing: 0) {
                    titleText(start: false)
                    noteText(start: false).padding(.top, stage.px(DeviceDetailsFit.titleNote))
                }
                spread
                table.padding(.top, stage.px(head))
                spread
                ok.padding(.top, stage.px(foot))
            }
            .frame(minHeight: fillHeight.map { stage.px($0) })
        case .side, .sideLow:
            // The heading as a start-aligned column (the note wrapping in it, OK under it) left of the unchanged table, centred on
            // each other
            HStack(alignment: .center, spacing: stage.px(DeviceDetailsFit.sideGap)) {
                VStack(alignment: .leading, spacing: 0) {
                    titleText(start: true)
                    noteText(start: true).padding(.top, stage.px(DeviceDetailsFit.titleNote))
                    ok.padding(.top, stage.px(foot))
                }
                .frame(width: stage.px(parts.headWidth), alignment: .leading)
                table
            }
            .frame(minHeight: fillHeight.map { stage.px($0) })
        case .pages:
            VStack(spacing: 0) {
                VStack(spacing: 0) {
                    titleText(start: false)
                    // The note wraps inside the content area
                    noteText(start: false)
                        .frame(maxWidth: stage.px(parts.areaWidth))
                        .fixedSize(horizontal: false, vertical: true)
                        .padding(.top, stage.px(DeviceDetailsFit.titleNote))
                }
                spread
                table.padding(.top, stage.px(head))
                spread
                ok.padding(.top, stage.px(foot))
            }
            .frame(minHeight: fillHeight.map { stage.px($0) })
        case .pagesFoot, .pagesSmall:
            // The note beside OK, the row as wide as the card (at least footMin), inside the area with OK's reach; pagesSmall with the
            // small title
            VStack(spacing: 0) {
                titleText(start: false)
                spread
                table.padding(.top, stage.px(head))
                spread
                HStack(spacing: stage.px(DeviceDetailsFit.footGap)) {
                    noteText(start: true)
                        .frame(maxWidth: .infinity, alignment: .leading)
                    ok
                }
                .frame(width: stage.px(DeviceDetailsFit.footWidth(area: parts.areaWidth, card: DeviceDetailsTable.card(stage), reach: parts.reach)))
                .padding(.top, stage.px(foot))
            }
            .frame(minHeight: fillHeight.map { stage.px($0) })
        }
    }

    /// The room that spreads the parts over the page's height when it fills it.
    @ViewBuilder private var spread: some View {
        if fillHeight != nil { Spacer(minLength: 0) }
    }

    /// The title: 56, or in ``DeviceDetailsFit/Layout/pagesSmall`` the small heading's size (42 compact / 44; Android
    /// `titleStyle(small)`). The paged layouts keep a title wider than the area inside it (it wraps; Czech at 120 / 130 %).
    private func titleText(start: Bool) -> some View {
        let narrow = parts.wraps && (layout == .side || parts.areaWidth < 900)
        let size = parts.wraps && layout == .side && parts.headWidth < 340 ? 34 : layout == .pagesSmall || narrow ? (stage.compact ? 42.0 : 44) : 56
        let room: Double? = parts.wraps ? (layout == .side ? parts.headWidth : parts.areaWidth) : layout.pages ? parts.areaWidth : nil
        return Text(parts.title)
            .font(DelosFonts.unbounded(stage.tpx(size)))
            .tracking(-stage.tpx(size) * 0.01)
            .foregroundStyle(colors.text.color)
            .multilineTextAlignment(start ? .leading : .center)
            .frame(maxWidth: room.map { stage.px($0) })
            .fixedSize(horizontal: false, vertical: room != nil)
            .accessibilityAddTraits(.isHeader)
            .duoTravel("heading", look: [size, room ?? 0], yields: true, anchor: start ? .topLeading : .top)
            .staggerEntrance(index: entrance(0), base: 0, step: DeviceDetailsPage.entranceStep)
    }

    private func noteText(start: Bool) -> some View {
        Text(parts.note)
            .font(DelosFonts.figtree(stage.tpx(24)))
            .foregroundStyle(colors.text2.color)
            .multilineTextAlignment(start ? .leading : .center)
            .frame(maxWidth: parts.wraps && layout == .today ? stage.px(parts.areaWidth) : nil)
            .fixedSize(horizontal: false, vertical: parts.wraps)
            .duoTravel("note", wraps: true, yields: true, anchor: start ? .topLeading : .top)
            .staggerEntrance(index: entrance(1), base: 0, step: DeviceDetailsPage.entranceStep)
    }

    @ViewBuilder private var table: some View {
        Group {
            if layout.pages {
                DetailsPager(rows: parts.rows, page: page, onPage: measuring ? nil : onPage).duoTravel("table", look: stage.width, surface: true)
            } else {
                DetailsTable(rows: parts.rows, columns: layout == .sideLow ? .init(low: stage, area: parts.areaWidth, head: parts.headWidth) : .init(stage, duo))
            }
        }
        .staggerEntrance(index: entrance(2), base: 0, step: DeviceDetailsPage.entranceStep)
    }

    /// OK; the pages turn with D-pad ← → while it keeps the focus (the host's ``DeviceDetailsPages``).
    @ViewBuilder private var ok: some View {
        if let focus {
            FocusItem(id: DeviceDetailsPage.okID, model: focus, action: onOk) { focused in
                PillButton(label: L("device_details_ok"), icon: Symbols.check, primary: true, focused: focused)
            }
            // The table is the page: it keeps its way free
            .duoTravel("ok", yields: true)
            .popEntrance(index: parts.first + 3, base: 0, step: DeviceDetailsPage.entranceStep)
        } else {
            PillButton(label: L("device_details_ok"), icon: Symbols.check, primary: true, focused: false)
        }
    }
}

/// Settings → About → Device details (DeviceDetailsScreen.kt `DeviceDetailsScreen`): the device page alone; OK and B go back to its
/// row in Settings. D-pad ← → turn its pages while OK keeps the focus; the hint bar then names them (Browse).
struct DeviceDetailsScreen: View {
    let focus: FocusModel
    let onOk: @MainActor () -> Void
    @State private var details = DeviceDetails.read()
    @State private var pages = DeviceDetailsPages()
    @State private var owner = InputOwner()
    @Environment(Navigator.self) private var navigator
    @Environment(\.stage) private var stage

    private final class InputOwner {}

    var body: some View {
        DeviceDetailsPage(title: L("device_details_title"), note: L("device_details_note"), details: details, focus: focus, pages: pages, onOk: onOk)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            // Centred in the content area (L1–L3), the OK button's focus ring counted (DeviceDetailsScreen.kt)
            .contentAreaPadding(reach: FocusSpacing.pillReach())
            .entranceScope()
            .duoTravels(.shell)
            .onAppear {
                focus.focus(AnyHashable(DeviceDetailsPage.okID))
                navigator.takeInput(owner) { command in
                    guard focus.focused == AnyHashable(DeviceDetailsPage.okID) else { return false }
                    switch command {
                    case .left: return pages.turn(by: -1)
                    case .right: return pages.turn(by: 1)
                    default: return false
                    }
                }
            }
            .onDisappear { navigator.releaseInput(owner) }
            .onChange(of: pages.paged, initial: true) { _, paged in
                navigator.setHints(ScreenHints(deviceDetailsPages: paged), from: owner)
            }
    }
}
