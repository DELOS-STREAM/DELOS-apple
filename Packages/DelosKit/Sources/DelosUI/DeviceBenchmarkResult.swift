import DelosData
import DelosInput
import SwiftUI

/// What the result slide shows besides its table that the page's hint bar names: the SDR | HDR [rangeSwitch] (X), C2's [scroll]
/// (D-pad ↑ / ↓), the pager's [pages] (D-pad ← →) (DeviceBenchmarkScreen.kt `ResultControls`).
struct ResultControls: Equatable, Sendable {
    var rangeSwitch = false
    var scroll = false
    var pages = false

    static let none = ResultControls()
}

/// Which results a table shows: SDR above HDR in each cell (E1, W), or one range, one line per cell (A1–A3, and every table without
/// HDR) (DeviceBenchmarkScreen.kt `TableRange`).
private enum TableRange { case both, sdr, hdr }

/// The result slide's texts: [budget] is 2A2's short note (a frame's time and the screen's rate), [own] the own size's tag.
private struct ResultTexts {
    let title: String, note: String, budget: String, ranges: [String], own: String
}

/// What a result table shows: [rows], whether they carry HDR results ([twoRanges]) and the own size's tag ([own]).
private struct ResultTableData {
    let rows: [DeviceBenchmark.Row]
    let twoRanges: Bool
    let own: String
}

/// The tools of the table's columns: DELOS Pearl, DELOS Tide and both together.
private let resultTools: [(icon: String, name: String)] = [(Symbols.delosPearl, "title_sgsr"), (Symbols.delosTide, "title_frame_generation"),
                                                           (Symbols.upscaler, "device_benchmark_both")]

/// A row's three cells in [range] (SDR, or HDR where it was measured).
private func resultCells(_ row: DeviceBenchmark.Row, _ range: TableRange) -> [DeviceBenchmark.Cell] {
    if range == .hdr, let hdr = row.hdr { return [hdr.pearl, hdr.tide, hdr.both] }
    return [row.pearl, row.tide, row.both]
}

/// The result's parts rise in one after another, 80 ms apart (the prototype's `.rise` delays).
private let resultEntranceStep = 80.0

/// The result slide (DeviceBenchmarkScreen.kt `ResultSlide`): what was measured, the frame rate tabs (L2 / R2), the table, heat and Run
/// again ([onAgain]); R1 is the device slide. Its layout is the first of ``BenchmarkResultFit/Layout`` that fits the slide's area with
/// full gaps (owner, 2026-12-14; prototype `build/bench-fit-proto/a.html`): each is laid out exactly as it would be shown, with its gaps
/// at their floors, and measured hidden (its size follows the fonts, the text and the interface size); when none fits, the one reaching
/// least past the area is shown, never squeezed. In the A layouts the table shows one range, [hdr] or SDR, switched by the SDR | HDR
/// switch ([onRange]; X on the page); C2 scrolls its groups (D-pad ↑ / ↓ from Run again, [scroll]); 2A and 2A2 show one size per page
/// ([page], D-pad ← →), opening on the own size. [onControls] tells the page which of these is shown (their hints).
struct DeviceBenchmarkResultSlide: View {
    let outcome: DeviceBenchmarkOutcome
    let shown: Int
    let hdr: Bool
    let page: Int
    let focus: FocusModel
    let scroll: DpadScroll
    let onShown: (Int) -> Void
    let onRange: (Bool) -> Void
    let onPage: (Int) -> Void
    let onControls: (ResultControls) -> Void
    let onAgain: @MainActor () -> Void
    @Environment(\.stage) private var stage
    /// The measured widths of the probes (stage px, ``Probe``), the layouts' sizes with their gaps at their floors and C2's groups.
    @State private var probes: [Probe: Double] = [:]
    @State private var needs: [BenchmarkResultFit.Layout: CGSize] = [:]
    @State private var groups: [Int: Double] = [:]

    /// The profile's frame rate (a stream that never chose one is measured as 60 fps).
    static func ownFps(_ outcome: DeviceBenchmarkOutcome) -> Int { Int((outcome.stream?.fps ?? 60).rounded()) }

    /// The frame rates the result offers (``DeviceBenchmark/frameRates(own:refreshHz:)``).
    static func frameRates(_ outcome: DeviceBenchmarkOutcome) -> [Int] {
        DeviceBenchmark.frameRates(own: ownFps(outcome), refreshHz: outcome.display.refreshHz)
    }

    /// The rows at [shown] fps.
    static func rows(_ outcome: DeviceBenchmarkOutcome, shown: Int) -> [DeviceBenchmark.Row] {
        let store = GpuFitStore()
        return DeviceBenchmark.rows(outcome.plan, costs: outcome.result.costs, slowdown: outcome.result.slowdown, fps: Double(shown),
                                    refreshHz: outcome.display.refreshHz, multiplier: max(2, outcome.stream?.frameGenerationMultiplier ?? 2),
                                    choices: frameRates(outcome)) {
            store.base(tenBit: $0)
        }
    }

    /// What the layouts' columns are sized by, for measuring only (DeviceBenchmarkScreen.kt `ResultProbes`).
    private enum Probe: Hashable { case oneCells, sizes, pagerFixed, sizeLines, bothCells }

    private struct Plan: Equatable {
        let need: BenchmarkResultFit.Need
        let above: Double
        let below: Double
        let body: Double?
        let controls: ResultControls
    }

    var body: some View {
        let rows = Self.rows(outcome, shown: shown)
        let twoRanges = rows.contains { $0.hdr != nil }
        let ownFps = Self.ownFps(outcome)
        let frameRates = Self.frameRates(outcome)
        let refresh = Int(outcome.display.refreshHz.rounded())
        let frame = String(format: "%.1f", locale: .current, 1000 / Double(shown))
        let note = L("device_benchmark_done_note", shown, refresh, frame)
        let own = L("device_benchmark_your_setting")
        let texts = ResultTexts(
            title: L("device_benchmark_done"),
            note: shown == ownFps ? note : note + " " + L("device_benchmark_your_fps", ownFps),
            budget: L("device_benchmark_budget", frame, refresh),
            ranges: [L("device_benchmark_sdr_short"), L("device_benchmark_hdr_short")],
            // The own row names its range when the result has both
            own: twoRanges && outcome.plan.own?.tenBit == true ? own + " · " + L("device_benchmark_hdr_short") : own) // l10n-ignore: a separator
        let table = ResultTableData(rows: rows, twoRanges: twoRanges, own: texts.own)
        let range: TableRange = twoRanges && hdr ? .hdr : .sdr
        // Pearl's slow-down under sustained load: the line under the table (DeviceBenchmarkScreen.kt)
        let heat = outcome.result.slowdown.pearl
        GeometryReader { proxy in
            let k = stage.scale
            let width = proxy.size.width / k - 2 * Compact.side - stage.safe.leading - stage.safe.trailing
            let height = proxy.size.height / k
            let noteMax = min(BenchmarkResultFit.noteMax, width)
            let cells = cells(twoRanges)
            let fits = cells.map { cells in BenchmarkResultFit.Layout.allCases.compactMap { BenchmarkResultFit.build($0, cells: cells, width: width) } } ?? []
            let groupHeights = rows.indices.compactMap { groups[$0] }
            let plan = plan(fits, groups: groupHeights.count == rows.count ? groupHeights : nil, rows: rows, twoRanges: twoRanges,
                            width: width, height: height)
            ZStack(alignment: .top) {
                if let plan {
                    if BenchmarkResultFit.scrolls(plan.need, height: height) {
                        // When nothing fits (the Retroid Mini, the Pocket Micro) the slide scrolls, the last resort (L12), as the device
                        // page does: it opens at its end, Run again (the focus) whole with its focus room, the heading scrolling back in;
                        // never squeezed (DeviceBenchmarkScreen.kt `ResultSlide`)
                        ScrollView(.vertical, showsIndicators: false) {
                            layout(plan.need.fit, above: plan.above, below: plan.below, slideHeight: nil, body: plan.body, groups: groupHeights,
                                   texts: texts, noteMax: noteMax, frameRates: frameRates, table: table, range: range, heat: heat, measuring: false)
                                // Run again's focus ring keeps the focus air from the scroll's cut edges (L13)
                                .padding(.vertical, stage.px(FocusSpacing.pillReach() + FocusSpacing.air))
                                .frame(width: proxy.size.width)
                                // In the dissolve's layer glass sees no backdrop: it blurred the page's own texts into blotches
                                .environment(\.glassFlat, true)
                                .edgeDissolveItem(room: EdgeDissolve.focusRoom)
                        }
                        .focusable(false)
                        .defaultScrollAnchor(.bottom)
                        .scrollEdgeFade(.vertical, FadeEdges(DeviceDetailsPage.overflowFade))
                        .frame(width: proxy.size.width, height: proxy.size.height)
                    } else {
                        layout(plan.need.fit, above: plan.above, below: plan.below, slideHeight: height, body: plan.body, groups: groupHeights,
                               texts: texts, noteMax: noteMax, frameRates: frameRates, table: table, range: range, heat: heat, measuring: false)
                            .frame(width: proxy.size.width)
                    }
                }
            }
            .frame(width: proxy.size.width, height: proxy.size.height, alignment: .top)
            .background(alignment: .topLeading) {
                measuring(fits, groups: groupHeights, texts: texts, noteMax: noteMax, frameRates: frameRates, table: table, range: range, heat: heat)
                    .hidden()
                    .environment(\.glassFlat, true)
                    .accessibilityHidden(true)
                    .allowsHitTesting(false)
            }
            .onChange(of: plan?.controls ?? .none, initial: true) { _, controls in onControls(controls) }
        }
        .onDisappear { onControls(.none) }
    }

    /// The measured cells, once every probe has its width.
    private func cells(_ twoRanges: Bool) -> BenchmarkResultFit.Cells? {
        guard let one = probes[.oneCells], let sizes = probes[.sizes], let fixed = probes[.pagerFixed], let lines = probes[.sizeLines] else { return nil }
        let both = probes[.bothCells]
        if twoRanges && both == nil { return nil }
        return BenchmarkResultFit.Cells(sizeColumn: sizes, oneCell: one, bothCell: twoRanges ? both : nil, fixedColumn: fixed, sizeLine: lines)
    }

    /// The shown layout with its gaps, once every built layout and C2's groups are measured (DeviceBenchmarkScreen.kt `ResultSlide`'s
    /// SubcomposeLayout).
    private func plan(_ fits: [BenchmarkResultFit.Fit], groups: [Double]?, rows: [DeviceBenchmark.Row], twoRanges: Bool,
                      width: Double, height: Double) -> Plan? {
        guard !fits.isEmpty, let groups else { return nil }
        var list: [BenchmarkResultFit.Need] = []
        for fit in fits {
            guard let size = needs[fit.layout] else { return nil }
            let give = fit.layout == .c2 && !groups.isEmpty ? BenchmarkResultFit.minBody(groups) - groups[0] : 0
            list.append(BenchmarkResultFit.Need(fit: fit, width: size.width, height: size.height, give: give))
        }
        guard let need = BenchmarkResultFit.choose(list, width: width, height: height) else { return nil }
        // C2's body takes the height left (whole groups and a peek); the rest of it goes to the gaps
        let c2 = need.fit.layout == .c2
        let least = c2 ? BenchmarkResultFit.minBody(groups) : 0
        let body = c2 ? BenchmarkResultFit.body(groups, room: least + height - need.height) : nil
        let gaps = BenchmarkResultFit.gaps(need: need.height - least + (body ?? 0), height: height)
        let controls = ResultControls(rangeSwitch: twoRanges && need.fit.layout.oneRange, scroll: body.map { $0 < groups.reduce(0, +) } ?? false,
                                      pages: need.fit.layout.pager && rows.count > 1)
        return Plan(need: need, above: gaps.above, below: gaps.below, body: body, controls: controls)
    }

    /// The probes, C2's groups and every built layout at its natural size with its gaps at their floors, for measuring only.
    private func measuring(_ fits: [BenchmarkResultFit.Fit], groups groupHeights: [Double], texts: ResultTexts, noteMax: Double, frameRates: [Int],
                           table: ResultTableData, range: TableRange, heat: Double) -> some View {
        let k = stage.scale
        return ZStack(alignment: .topLeading) {
            probe(.oneCells) {
                ForEach(resultTools, id: \.name) { ResultToolHeading(icon: $0.icon, name: $0.name) }
                ForEach(Array(table.rows.enumerated()), id: \.offset) { _, row in
                    ForEach(table.twoRanges ? [TableRange.sdr, .hdr] : [.sdr], id: \.self) { r in
                        ForEach(Array(resultCells(row, r).enumerated()), id: \.offset) { ResultCellView(cell: $0.element) }
                    }
                }
            }
            probe(.sizes) {
                ForEach(Array(table.rows.enumerated()), id: \.offset) { ResultSizeText(row: $0.element) }
                ResultTag(text: table.own)
            }
            probe(.pagerFixed) {
                PagerCorner(count: table.rows.count, page: 0, onPage: nil)
                ForEach(resultTools, id: \.name) { ResultToolHeading(icon: $0.icon, name: $0.name) }
            }
            probe(.sizeLines) {
                ForEach(Array(table.rows.enumerated()), id: \.offset) { ResultSizeLine(row: $0.element, own: table.own) }
            }
            if table.twoRanges {
                probe(.bothCells) {
                    ForEach(resultTools, id: \.name) { ResultToolHeading(icon: $0.icon, name: $0.name) }
                    ForEach(Array(table.rows.enumerated()), id: \.offset) { _, row in
                        ForEach(0..<3, id: \.self) { i in
                            ResultRangeLine(range: texts.ranges[0], cell: resultCells(row, .sdr)[i])
                            ResultRangeLine(range: texts.ranges[1], cell: resultCells(row, .hdr)[i])
                        }
                    }
                }
            }
            if let c2 = fits.first(where: { $0.layout == .c2 }) {
                ForEach(Array(table.rows.enumerated()), id: \.offset) { i, row in
                    ResultGroup(row: row, index: i, table: table, ranges: texts.ranges, column: c2.column)
                        .fixedSize()
                        .onGeometryChange(for: Double.self) { $0.size.height / k } action: { self.groups[i] = $0 }
                }
            }
            ForEach(fits, id: \.layout) { fit in
                let body = fit.layout == .c2 && !groupHeights.isEmpty ? BenchmarkResultFit.minBody(groupHeights) : nil
                layout(fit, above: BenchmarkResultFit.floorHead, below: BenchmarkResultFit.floorFoot, slideHeight: nil, body: body, groups: groupHeights,
                       texts: texts, noteMax: noteMax, frameRates: frameRates, table: table, range: range, heat: heat, measuring: true)
                    .fixedSize()
                    .onGeometryChange(for: CGSize.self) { CGSize(width: $0.size.width / k, height: $0.size.height / k) } action: {
                        needs[fit.layout] = $0
                    }
            }
        }
    }

    private func probe(_ key: Probe, @ViewBuilder _ content: () -> some View) -> some View {
        VStack(alignment: .leading, spacing: 0, content: content)
            .fixedSize()
            .onGeometryChange(for: Double.self) { [scale = stage.scale] in $0.size.width / scale } action: { probes[key] = $0 }
    }

    private func layout(_ fit: BenchmarkResultFit.Fit, above: Double, below: Double, slideHeight: Double?, body: Double?, groups: [Double],
                        texts: ResultTexts, noteMax: Double, frameRates: [Int], table: ResultTableData, range: TableRange, heat: Double,
                        measuring: Bool) -> some View {
        ResultLayout(
            fit: fit, above: above, below: below, slideHeight: slideHeight, scrollBody: body, groups: groups, texts: texts, noteMax: noteMax,
            frameRates: frameRates, shown: shown, onShown: onShown, table: table, range: range, heat: heat, hdr: hdr, onRange: onRange,
            page: page, onPage: onPage, focus: measuring ? nil : focus, scroll: measuring ? nil : scroll, onAgain: onAgain)
    }
}

/// The result slide as [fit] builds it (DeviceBenchmarkScreen.kt `ResultLayout`): E1, 1C, the A layouts, 2A, 2A2 and C2 stacked
/// (heading, [above], table, [below], the foot), W side by side, centred in [slideHeight]. The table's range is [range] in the A
/// layouts, both elsewhere. C2's groups ([groups] high) scroll in a [scrollBody] that high; the pager (2A, 2A2) shows [page] and
/// turns with [onPage]. [focus] nil: laid out only to be measured (no slide height, no focus, no entrance, the switch at its widest).
private struct ResultLayout: View {
    let fit: BenchmarkResultFit.Fit
    let above: Double
    let below: Double
    let slideHeight: Double?
    let scrollBody: Double?
    let groups: [Double]
    let texts: ResultTexts
    let noteMax: Double
    let frameRates: [Int]
    let shown: Int
    let onShown: (Int) -> Void
    let table: ResultTableData
    let range: TableRange
    let heat: Double
    let hdr: Bool
    let onRange: (Bool) -> Void
    let page: Int
    let onPage: (Int) -> Void
    let focus: FocusModel?
    let scroll: DpadScroll?
    let onAgain: @MainActor () -> Void
    @Environment(\.delosColors) private var colors
    @Environment(\.stage) private var stage

    private var measuring: Bool { focus == nil }
    private var layout: BenchmarkResultFit.Layout { fit.layout }
    /// A1 and A2 put the switch in the heading's frame rate row; A3 beside Run again.
    private var switchInHeadingRow: Bool { layout == .a1 || layout == .a2 }

    var body: some View {
        if layout.sideBySide {
            HStack(alignment: .center, spacing: stage.px(BenchmarkResultFit.splitGap)) {
                VStack(alignment: .leading, spacing: 0) {
                    heading(start: true, withSwitch: false, small: layout == .w2A, note: layout == .w)
                    Color.clear.frame(height: stage.px(BenchmarkResultFit.splitStack))
                    again
                }
                VStack(spacing: 0) {
                    resultTable
                    Color.clear.frame(height: stage.px(BenchmarkResultFit.heatGap))
                    if layout == .w2A { footStack(texts.budget) } else { heatLine }
                }
            }
            .frame(maxWidth: measuring ? nil : .infinity, minHeight: slideHeight.map { stage.px($0) })
        } else {
            // Stacked: the free height shared between the two gaps (as SpaceBetween), neither below its floor
            VStack(spacing: 0) {
                switch layout {
                case .p1C: headlineRow
                case .p2A, .p2A2: heading(start: false, withSwitch: false, small: true, note: layout == .p2A)
                default: heading(start: false, withSwitch: switchInHeadingRow)
                }
                Color.clear.frame(height: stage.px(above))
                resultTable
                if layout == .e1 || layout == .a3 || layout == .c2 {
                    Color.clear.frame(height: stage.px(BenchmarkResultFit.heatGap))
                    heatLine
                }
                Color.clear.frame(height: stage.px(below))
                HStack(spacing: stage.px(BenchmarkResultFit.footGap)) {
                    switch layout {
                    case .a1, .a2, .p2A: heatLine
                    case .a3: if let rangeSwitch { rangeSwitch.staggerEntrance(index: entrance(3), base: 0, step: resultEntranceStep) }
                    case .p1C: footStack(texts.note)
                    case .p2A2: footStack(texts.budget)
                    default: EmptyView()
                    }
                    again
                }
            }
            .frame(maxWidth: measuring ? nil : .infinity)
        }
    }

    private func entrance(_ index: Int) -> Int? { measuring ? nil : index }

    /// The SDR | HDR switch (X), nil without HDR.
    private var rangeSwitch: SegmentedSwitch? {
        guard table.twoRanges else { return nil }
        return SegmentedSwitch(options: texts.ranges, selected: hdr ? 1 : 0, onSelect: { onRange($0 == 1) }, glyph: .west, keepGlyphRoom: measuring)
    }

    private func heading(start: Bool, withSwitch: Bool, small: Bool = false, note: Bool = true) -> some View {
        ResultHeading(texts: texts, noteMax: noteMax, start: start, frameRates: frameRates, shown: shown, onShown: onShown, focus: focus,
                      small: small, note: note, rangeSwitch: withSwitch ? rangeSwitch : nil)
    }

    /// 1C's heading on one line: the title at the start, the frame rate tabs at the end (``BenchmarkResultFit/headlineGap`` apart at
    /// least), the line at least the table wide; the R2 badge's border ends on the line's edge (`HeadlineRow`).
    private var headlineRow: some View {
        HStack(spacing: 0) {
            ResultTitle(text: texts.title, start: true)
                .staggerEntrance(index: entrance(0), base: 0, step: resultEntranceStep)
            Spacer(minLength: stage.px(BenchmarkResultFit.headlineGap))
            FrameRateTabs(frameRates: frameRates, shown: shown, onShown: onShown, focus: focus)
                .offset(x: stage.px(ShoulderLabel.outset))
                .staggerEntrance(index: entrance(1), base: 0, step: resultEntranceStep)
        }
        .frame(minWidth: stage.px(fit.tableWidth))
        .fixedSize()
    }

    @ViewBuilder private var resultTable: some View {
        Group {
            if let scrollBody {
                ResultScrollTable(table: table, ranges: texts.ranges, fit: fit, bodyHeight: scrollBody, groups: groups, scroll: scroll)
            } else if layout.pager {
                ResultPager(table: table, ranges: texts.ranges, fit: fit, page: page, onPage: measuring ? nil : onPage)
            } else {
                ResultTable(table: table, range: layout.oneRange ? range : table.twoRanges ? .both : .sdr, first: fit.first, column: fit.column,
                            padding: fit.padding)
            }
        }
        .staggerEntrance(index: entrance(2), base: 0, step: resultEntranceStep)
    }

    private var heatLine: some View {
        ResultHeatLine(heat: heat).staggerEntrance(index: entrance(3), base: 0, step: resultEntranceStep)
    }

    /// A note stacked over the heat line beside Run again (1C: the full note; 2A2: the short one).
    private func footStack(_ note: String) -> some View {
        VStack(alignment: .leading, spacing: stage.px(BenchmarkResultFit.footStack)) {
            Text(note)
                .font(DelosFonts.figtree(stage.tpx(24)))
                .foregroundStyle(colors.text2.color)
                .lineLimit(1)
                .fixedSize()
            ResultHeatLine(heat: heat)
        }
        .staggerEntrance(index: entrance(3), base: 0, step: resultEntranceStep)
    }

    /// Run again; no button glyph in the pill (owner, 2026-12-14): the hint bar names A and B; no Continue, R1 is the device slide.
    /// The groups of C2 scroll and the pager turns with the D-pad while it keeps the focus (``DeviceBenchmarkScreen``).
    @ViewBuilder private var again: some View {
        if let focus {
            FocusItem(id: DeviceBenchmarkScreen.againID, model: focus, action: onAgain) { focused in
                PillButton(label: L("device_benchmark_again"), icon: Symbols.refresh, focused: focused)
            }
            .tvFocusSection()
            .popEntrance(index: 4, base: 0, step: resultEntranceStep)
        } else {
            PillButton(label: L("device_benchmark_again"), icon: Symbols.refresh, focused: false)
        }
    }
}

/// The result's title: 56 px, or [small] the start screen's small heading (44, compact 42; owner 2026-12-14, 2A) (`titleStyle`).
private struct ResultTitle: View {
    let text: String
    let start: Bool
    var small = false
    @Environment(\.delosColors) private var colors
    @Environment(\.stage) private var stage

    var body: some View {
        let size: Double = !small ? 56 : stage.compact ? 42 : 44
        Text(text)
            .font(DelosFonts.unbounded(stage.tpx(size)))
            .tracking(-stage.tpx(size) * 0.01)
            .foregroundStyle(colors.text.color)
            .multilineTextAlignment(start ? .leading : .center)
            // Its own width, never a truncated "hoto…": while the slides moved under a finger the title flickered between its
            // whole width and a narrower proposal (owner, 2026-12-16, iPhone 14 Pro Max). The layout choice keeps the room for it.
            .fixedSize(horizontal: true, vertical: false)
            .accessibilityAddTraits(.isHeader)
    }
}

/// The title ([small]: 2A and 2A2), the [note] (wrapped at [noteMax]) and the frame rate tabs, centred or along the [start] edge
/// (W); [rangeSwitch] stands after the tabs behind a thin divider (A1, A2) (`ResultHeading`).
private struct ResultHeading: View {
    let texts: ResultTexts
    let noteMax: Double
    let start: Bool
    let frameRates: [Int]
    let shown: Int
    let onShown: (Int) -> Void
    let focus: FocusModel?
    var small = false
    var note = true
    var rangeSwitch: SegmentedSwitch?
    @Environment(\.delosColors) private var colors
    @Environment(\.stage) private var stage

    private func entrance(_ index: Int) -> Int? { focus == nil ? nil : index }

    var body: some View {
        VStack(alignment: start ? .leading : .center, spacing: 0) {
            ResultTitle(text: texts.title, start: start, small: small)
                .staggerEntrance(index: entrance(0), base: 0, step: resultEntranceStep)
            if note {
                Text(texts.note)
                    .font(DelosFonts.figtree(stage.tpx(24)))
                    .foregroundStyle(colors.text2.color)
                    .multilineTextAlignment(start ? .leading : .center)
                    .modifier(MaxWidthLayout.Modifier(max: stage.px(noteMax)))
                    .padding(.top, stage.px(BenchmarkResultFit.titleNote))
                    .staggerEntrance(index: entrance(1), base: 0, step: resultEntranceStep)
            }
            HStack(spacing: 0) {
                FrameRateTabs(frameRates: frameRates, shown: shown, onShown: onShown, focus: focus)
                if let rangeSwitch {
                    Rectangle().fill(colors.line.color)
                        .frame(width: stage.px(BenchmarkResultFit.switchDivider), height: stage.px(40))
                        .padding(.horizontal, stage.px(BenchmarkResultFit.switchMargin))
                    rangeSwitch
                }
            }
            .padding(.top, stage.px(BenchmarkResultFit.noteTabs))
            .staggerEntrance(index: entrance(2), base: 0, step: resultEntranceStep)
        }
    }
}

/// Wraps its child at [max] at most, at its own width below that (Compose's `widthIn(max)`), also where no width is proposed.
private struct MaxWidthLayout: Layout {
    let max: CGFloat

    struct Modifier: ViewModifier {
        let max: CGFloat
        func body(content: Content) -> some View { MaxWidthLayout(max: max) { content } }
    }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        guard let child = subviews.first else { return .zero }
        return child.sizeThatFits(ProposedViewSize(width: Swift.min(proposal.width ?? max, max), height: nil))
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        subviews.first?.place(at: bounds.origin, proposal: ProposedViewSize(width: bounds.width, height: nil))
    }
}

/// The settings' tab row for the frame rates: L2 / R2 badges and the gliding selection (owner, 2026-12-14: the same look as
/// everywhere else), at its natural width (`FrameRateTabs`). [focus] nil: a row only to be measured.
private struct FrameRateTabs: View {
    let frameRates: [Int]
    let shown: Int
    let onShown: (Int) -> Void
    let focus: FocusModel?
    @State private var measuring = FocusModel()

    var body: some View {
        TabRow(tabs: frameRates.map { TabSpec(id: $0, icon: nil, label: L("device_benchmark_fps", $0)) }, selected: shown, focus: focus ?? measuring,
               focusID: { "bench-fps-\($0)" }, buttons: (.leftTrigger, .rightTrigger), inline: true) { onShown($0) }
    }
}

/// The result's glass table (`ResultTable`): the size column [first] wide, three result columns [column] wide, [padding] at the sides;
/// rows grow with the interface size. [range] both: SDR above HDR in each cell (owner, 2026-12-14, prototype E1); else one line per cell.
private struct ResultTable: View {
    let table: ResultTableData
    let range: TableRange
    let first: Double
    let column: Double
    let padding: Double
    @Environment(\.delosColors) private var colors
    @Environment(\.stage) private var stage

    var body: some View {
        let ranges = [L("device_benchmark_sdr_short"), L("device_benchmark_hdr_short")]
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 0) {
                Text(L("device_benchmark_stream_size"))
                    .font(DelosFonts.figtree(stage.tpx(22), .semibold)).foregroundStyle(colors.text2.color).lineLimit(1).fixedSize()
                    .frame(width: stage.px(first), alignment: .leading)
                ForEach(resultTools, id: \.name) { ResultToolHeading(icon: $0.icon, name: $0.name).frame(width: stage.px(column), alignment: .leading) }
            }
            .frame(minHeight: stage.px(58))
            ForEach(Array(table.rows.enumerated()), id: \.offset) { _, row in
                Rectangle().fill(colors.line.color).frame(width: stage.px(first + 3 * column), height: stage.px(1))
                HStack(spacing: 0) {
                    // The own tag under the size (owner, 2026-12-14: beside it, it was squeezed against the first result)
                    VStack(alignment: .leading, spacing: stage.px(6)) {
                        ResultSizeText(row: row)
                        if row.own { ResultTag(text: table.own) }
                    }
                    .frame(width: stage.px(first), alignment: .leading)
                    if range == .both {
                        ForEach(0..<3, id: \.self) { i in
                            VStack(alignment: .leading, spacing: stage.px(8)) {
                                ResultRangeLine(range: ranges[0], cell: resultCells(row, .sdr)[i])
                                ResultRangeLine(range: ranges[1], cell: resultCells(row, .hdr)[i])
                            }
                            .frame(width: stage.px(column), alignment: .leading)
                        }
                    } else {
                        ForEach(Array(resultCells(row, range).enumerated()), id: \.offset) {
                            ResultCellView(cell: $0.element).frame(width: stage.px(column), alignment: .leading)
                        }
                    }
                }
                .frame(minHeight: stage.px(range == .both ? 104 : 80))
            }
        }
        .padding(.horizontal, stage.px(padding))
        .padding(.vertical, stage.px(16))
        .resultCard()
    }
}

extension View {
    /// The result's glass card: 34 px corners, a line.
    fileprivate func resultCard() -> some View { modifier(ResultCard()) }
}

private struct ResultCard: ViewModifier {
    @Environment(\.delosColors) private var colors
    @Environment(\.stage) private var stage

    func body(content: Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: stage.px(34), style: .continuous)
        content.background {
            GlassShape(shape, tint: colors.surface, role: .panel)
                .overlay(shape.strokeBorder(colors.line.color, lineWidth: stage.px(1)))
        }
    }
}

/// One size of C2 (`ResultGroup`): a line above all but the first, the size and its own tag, its three cells under it ([column] wide each).
private struct ResultGroup: View {
    let row: DeviceBenchmark.Row
    let index: Int
    let table: ResultTableData
    let ranges: [String]
    let column: Double
    @Environment(\.delosColors) private var colors
    @Environment(\.stage) private var stage

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            if index > 0 { Rectangle().fill(colors.line.color).frame(height: stage.px(1)) }
            VStack(alignment: .leading, spacing: 0) {
                HStack(spacing: stage.px(16)) {
                    ResultSizeText(row: row)
                    if row.own { ResultTag(text: table.own) }
                }
                .frame(minHeight: stage.px(34))
                HStack(spacing: 0) {
                    ForEach(0..<3, id: \.self) { i in
                        Group {
                            if table.twoRanges {
                                VStack(alignment: .leading, spacing: stage.px(8)) {
                                    ResultRangeLine(range: ranges[0], cell: resultCells(row, .sdr)[i])
                                    ResultRangeLine(range: ranges[1], cell: resultCells(row, .hdr)[i])
                                }
                            } else {
                                ResultCellView(cell: resultCells(row, .sdr)[i])
                            }
                        }
                        .frame(width: stage.px(column), alignment: .leading)
                    }
                }
                .padding(.top, stage.px(8))
            }
            .padding(.vertical, stage.px(12))
        }
        .frame(width: stage.px(3 * column), alignment: .leading)
    }
}

/// C2's glass table (prototype `c.html`, C2; `ResultScrollTable`): the tool headings fixed on top, the groups ([groups] high) scrolling
/// in a body [bodyHeight] high with a fade at the edge that has more behind it and a thin thumb. The groups take no focus: D-pad ↑ / ↓
/// on Run again scroll them smoothly ([scroll], ``DpadScroll``, owner 2026-12-14), a drag or the wheel scrolls too.
private struct ResultScrollTable: View {
    let table: ResultTableData
    let ranges: [String]
    let fit: BenchmarkResultFit.Fit
    let bodyHeight: Double
    let groups: [Double]
    let scroll: DpadScroll?
    @Environment(\.delosColors) private var colors
    @Environment(\.stage) private var stage
    @Environment(\.reducedMotion) private var reduced
    @State private var position = ScrollPosition(y: 0)
    @State private var offset = 0.0

    /// How far the body reaches past its columns on both sides (its fade would cut the cells' tags at the edges); the thumb's width,
    /// least height and distance from the body's edge.
    static let bleed = 30.0, thumbWidth = 4.0, thumbMin = 28.0, thumbInset = 8.0

    var body: some View {
        let inner = 3 * fit.column
        let total = groups.reduce(0, +)
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 0) {
                ForEach(resultTools, id: \.name) { ResultToolHeading(icon: $0.icon, name: $0.name).frame(width: stage.px(fit.column), alignment: .leading) }
            }
            .frame(minHeight: stage.px(58))
            Rectangle().fill(colors.line.color).frame(width: stage.px(inner), height: stage.px(1))
            ScrollView(.vertical, showsIndicators: false) {
                VStack(alignment: .leading, spacing: 0) {
                    ForEach(Array(table.rows.enumerated()), id: \.offset) { i, row in
                        ResultGroup(row: row, index: i, table: table, ranges: ranges, column: fit.column)
                    }
                }
                .padding(.horizontal, stage.px(Self.bleed))
                // The result rows dissolve in the faded edges (``EdgeDissolve``)
                .edgeDissolveItem()
            }
            .scrollPosition($position)
            .onScrollGeometryChange(for: Double.self) { max(0, $0.contentOffset.y) } action: { _, value in
                offset = value
                scroll?.useObservedOffset(value)
            }
            .onScrollGeometryChange(for: Double.self) { max(0, $0.contentSize.height - $0.containerSize.height) } action: { _, value in
                scroll?.limit = value
            }
            .onChange(of: scroll?.target) { _, target in
                guard let target else { return }
                withAnimation(reduced ? nil : .spring) { position.scrollTo(y: target) }
            }
            .onDisappear { scroll?.reset() }
            .scrollEdgeFade(.vertical, FadeEdges(start: FadeEdge(solid: BenchmarkResultFit.fadeTop), end: FadeEdge(solid: BenchmarkResultFit.fadeBottom)),
                            outset: 0)
            .frame(width: stage.px(inner + 2 * Self.bleed), height: stage.px(bodyHeight))
            .padding(.horizontal, -stage.px(Self.bleed))
            .overlay(alignment: .topTrailing) {
                // The position: a thin thumb at the body's edge (while there is more than fits)
                if total > bodyHeight {
                    let thumb = max(Self.thumbMin, bodyHeight * bodyHeight / total)
                    Capsule().fill(colors.text3.opacity(0.7).color)
                        .frame(width: stage.px(Self.thumbWidth), height: stage.px(thumb))
                        .offset(y: offset / (total * stage.scale) * stage.px(bodyHeight))
                        .padding(.trailing, stage.px(Self.thumbInset))
                        .allowsHitTesting(false)
                }
            }
        }
        .padding(.horizontal, stage.px(fit.padding))
        .padding(.vertical, stage.px(16))
        .resultCard()
    }
}

/// Where the pager is while it turns: [at] the animated page, [rest] the page it settles on (DeviceBenchmarkScreen.kt `PagerTurn`).
struct PagerTurn: Equatable, Sendable {
    let at: Double
    let rest: Double

    /// 0 at rest, 1 from a third of a page away: how strongly the edges fade.
    var moving: Double { min(max(abs(at - rest) * 3, 0), 1) }

    /// A page's opacity: whole where it stands, gone a page away, so the leaving page fades out as the next fades in.
    func alpha(_ i: Int) -> Double { min(max(1 - abs(Double(i) - at), 0), 1) }
}

/// The pager's fade at the page clip's left and right edge while it turns (stage px; owner, 2026-12-14: a turn should fade at the
/// sides). It grows with how far the pages are from rest, so the card stands crisp when still (`PAGER_EDGE_FADE`).
let pagerEdgeFade = 72.0

extension View {
    /// A pager's page clip (`pagerClip`): cuts what lies beyond it and, while the pager [turn]s, fades its left and right edge over
    /// ``pagerEdgeFade`` (the benchmark's 2A pager, the device details' pages).
    func pagerClip(_ turn: PagerTurn) -> some View { modifier(PagerClip(turn: turn)) }
}

private struct PagerClip: ViewModifier {
    let turn: PagerTurn
    @Environment(\.stage) private var stage
    @Environment(\.edgeBlur) private var edgeBlur

    func body(content: Content) -> some View {
        let fade = FadeEdge(solid: stage.px(pagerEdgeFade) * turn.moving)
        content
            .clipped()
            // The turning pages dissolve in the faded edges (``EdgeDissolve``; the benchmark pager's `edgeFade`, 14f620dbf)
            .edgeDissolve(.fixed(.horizontal, start: fade, end: fade, edgeBlur: edgeBlur, stage: stage))
            .mask {
                GeometryReader { proxy in
                    let fade = stage.px(pagerEdgeFade) * turn.moving
                    if fade > 0.5, proxy.size.width > 0 {
                        let edge = min(fade / proxy.size.width, 0.5)
                        LinearGradient(stops: [.init(color: .clear, location: 0), .init(color: .black, location: edge),
                                               .init(color: .black, location: 1 - edge), .init(color: .clear, location: 1)],
                                       startPoint: .leading, endPoint: .trailing)
                    } else {
                        Rectangle()
                    }
                }
            }
    }
}

/// The physical geometry spring (Android `Motion.GEO_STIFFNESS` 190, `GEO_DAMPING` .8): the pages glide and settle like the rest of
/// the app's moving geometry.
let geometrySpring = Animation.spring(Spring(mass: 1, stiffness: 190, damping: 2 * 0.8 * (190.0).squareRoot()))

/// 2A's and 2A2's pager card (owner, 2026-12-14; prototype `build/bench-fit2-proto/p2.html`, 2A; `ResultPager`): a fixed first column
/// ([fit]'s first: the corner with the arrows and the position bars, the tool headings) and, clipped to one page, every size's page side
/// by side (its size and own tag, the SDR | HDR tags, one line per cell in each range's column), moved to [page] on the geometry spring,
/// fading at the clip's sides and page by page while it turns (``PagerTurn``); a page starts after the gutter, so the next page's
/// tone-dot glow never shows at the edge. [onPage] nil: laid out only to be measured.
private struct ResultPager: View {
    let table: ResultTableData
    let ranges: [String]
    let fit: BenchmarkResultFit.Fit
    let page: Int
    let onPage: ((Int) -> Void)?
    @Environment(\.reducedMotion) private var reduced

    var body: some View {
        ResultPagerCard(at: Double(page), table: table, ranges: ranges, fit: fit, page: page, onPage: onPage)
            .animation(reduced || onPage == nil ? nil : geometrySpring, value: page)
    }
}

/// The pager card at [at], the page the spring has reached (animated between pages).
private struct ResultPagerCard: View, Animatable {
    var at: Double
    let table: ResultTableData
    let ranges: [String]
    let fit: BenchmarkResultFit.Fit
    let page: Int
    let onPage: ((Int) -> Void)?
    @Environment(\.delosColors) private var colors
    @Environment(\.stage) private var stage

    nonisolated var animatableData: Double {
        get { at }
        set { at = newValue }
    }

    var body: some View {
        let count = table.rows.count
        let turn = PagerTurn(at: at, rest: Double(page))
        let shownRanges: [TableRange] = table.twoRanges ? [.sdr, .hdr] : [.sdr]
        VStack(alignment: .leading, spacing: 0) {
            PagerRow(fit: fit, count: count, turn: turn, vertical: 0) {
                PagerCorner(count: count, page: page, onPage: onPage)
            } cell: { i in
                ResultSizeLine(row: table.rows[i], own: table.own)
            }
            .frame(minHeight: stage.px(56))
            if table.twoRanges {
                PagerRow(fit: fit, count: count, turn: turn, vertical: 0) {
                    // A real view: an EmptyView drops its frame, so the first column took no width and SDR / HDR slid one column left
                    Color.clear.frame(height: 0)
                } cell: { _ in
                    HStack(spacing: 0) {
                        ForEach(ranges, id: \.self) { ResultTag(text: $0, small: true).frame(width: stage.px(fit.column), alignment: .leading) }
                    }
                }
                .padding(.bottom, stage.px(8))
            }
            ForEach(Array(resultTools.enumerated()), id: \.offset) { tool, entry in
                HStack(spacing: 0) {
                    Rectangle().fill(colors.line.color).frame(width: stage.px(fit.first), height: stage.px(1))
                    Rectangle().fill(colors.line.color).frame(width: stage.px(Double(fit.columns) * fit.column), height: stage.px(1))
                        .padding(.leading, stage.px(fit.gutter))
                }
                PagerRow(fit: fit, count: count, turn: turn, vertical: 10) {
                    ResultToolHeading(icon: entry.icon, name: entry.name)
                } cell: { i in
                    HStack(spacing: 0) {
                        ForEach(shownRanges, id: \.self) { range in
                            ResultCellView(cell: resultCells(table.rows[i], range)[tool]).frame(width: stage.px(fit.column), alignment: .leading)
                        }
                    }
                }
            }
        }
        .padding(.horizontal, stage.px(fit.padding))
        .padding(.vertical, stage.px(12))
        .resultCard()
    }
}

/// One row of the pager card (`PagerRow`): its [fixed] cell [fit]'s first column wide and, clipped to one page, every page's [cell]
/// side by side at the turn's place. While it turns the clip fades at both sides (``pagerEdgeFade``) and each page fades with its
/// distance. [vertical] pads inside the clip, so a tone dot's glow is not cut at the row's edges.
private struct PagerRow<Fixed: View, Cell: View>: View {
    let fit: BenchmarkResultFit.Fit
    let count: Int
    let turn: PagerTurn
    let vertical: Double
    @ViewBuilder let fixed: () -> Fixed
    @ViewBuilder let cell: (Int) -> Cell
    @Environment(\.stage) private var stage

    var body: some View {
        let pageWidth = fit.gutter + Double(fit.columns) * fit.column
        HStack(spacing: 0) {
            fixed()
                .padding(.vertical, stage.px(vertical))
                .frame(width: stage.px(fit.first), alignment: .leading)
            HStack(spacing: 0) {
                ForEach(0..<count, id: \.self) { i in
                    cell(i)
                        .padding(.leading, stage.px(fit.gutter))
                        .padding(.vertical, stage.px(vertical))
                        .frame(width: stage.px(pageWidth), alignment: .leading)
                        .opacity(turn.alpha(i))
                }
            }
            .fixedSize()
            .offset(x: -stage.px(turn.at * pageWidth))
            .frame(width: stage.px(pageWidth), alignment: .leading)
            .pagerClip(turn)
        }
    }
}

/// The pager's corner (`PagerCorner`): a glass arrow each way (``arrow`` px, faint where the pager ends) around a position bar per page
/// (``bar`` × 6, ``barGap`` apart), the shown one gold; a tap on an arrow turns the page ([onPage]; nil: not tappable).
struct PagerCorner: View {
    let count: Int
    let page: Int
    let onPage: ((Int) -> Void)?
    @Environment(\.delosColors) private var colors
    @Environment(\.stage) private var stage
    @Environment(\.reducedMotion) private var reduced

    static let arrow = 44.0, cornerGap = 12.0, bar = 18.0, barGap = 6.0
    /// An arrow at the end the pager cannot turn past is drawn this faint; a position bar of a page not shown this.
    static let arrowOff = 0.28, barOff = 0.45

    var body: some View {
        let fade: Animation? = reduced ? nil : .timingCurve(0.25, 0.1, 0.25, 1, duration: Motion.fade / 1000)
        HStack(spacing: stage.px(Self.cornerGap)) {
            arrow(Symbols.chevronLeft, target: BenchmarkResultFit.turn(page, by: -1, count: count))
            HStack(spacing: stage.px(Self.barGap)) {
                ForEach(0..<count, id: \.self) { i in
                    let on = i == page
                    // A small mark, not a surface: the bar fades whole, from text3 at .45 to the gold of the shown page
                    ZStack {
                        RoundedRectangle(cornerRadius: stage.px(3)).fill(colors.text3.color).opacity(on ? 0 : Self.barOff)
                        RoundedRectangle(cornerRadius: stage.px(3)).fill(colors.accent.color).opacity(on ? 1 : 0)
                    }
                    .frame(width: stage.px(Self.bar), height: stage.px(6))
                }
            }
            arrow(Symbols.chevronRight, target: BenchmarkResultFit.turn(page, by: 1, count: count))
        }
        .animation(fade, value: page)
    }

    /// One of the pager's arrows: it turns to [target] on a tap, faint when there is none.
    private func arrow(_ icon: String, target: Int?) -> some View {
        SymbolView(symbol: icon, size: 24, color: colors.text)
            .frame(width: stage.px(Self.arrow), height: stage.px(Self.arrow))
            .background {
                GlassShape(Circle(), tint: colors.surface2)
                    .overlay(Circle().strokeBorder(colors.line.color, lineWidth: stage.px(1)))
            }
            .opacity(target != nil ? 1 : Self.arrowOff)
            .contentShape(Circle())
            .onTapGesture { if let onPage, let target { onPage(target) } }
            .accessibilityAddTraits(.isButton)
    }
}

/// A size with its own tag on one line (the pager's page heading; `SizeLine`).
private struct ResultSizeLine: View {
    let row: DeviceBenchmark.Row
    let own: String
    @Environment(\.stage) private var stage

    var body: some View {
        HStack(spacing: stage.px(14)) {
            ResultSizeText(row: row)
            if row.own { ResultTag(text: own) }
        }
    }
}

/// A tool's column heading: its accent2 icon and name (`ToolHeading`).
private struct ResultToolHeading: View {
    let icon: String
    let name: String
    @Environment(\.delosColors) private var colors
    @Environment(\.stage) private var stage

    var body: some View {
        HStack(spacing: stage.px(14)) {
            SymbolView(symbol: icon, size: 28, color: colors.accent2Text)
            Text(L(name)).font(DelosFonts.figtree(stage.tpx(22), .semibold)).foregroundStyle(colors.text2.color).lineLimit(1).fixedSize()
        }
    }
}

/// A row's stream size (`SizeText`).
private struct ResultSizeText: View {
    let row: DeviceBenchmark.Row
    @Environment(\.delosColors) private var colors
    @Environment(\.stage) private var stage

    var body: some View {
        Text(verbatim: "\(row.size.streamWidth) × \(row.size.streamHeight)") // l10n-ignore: a resolution's numbers
            .font(DelosFonts.figtree(stage.tpx(26), .semibold))
            .foregroundStyle(colors.text.color)
            .lineLimit(1)
            .fixedSize()
    }
}

/// One range's line of an E1 cell: its SDR / HDR tag and the result (`RangeLine`).
private struct ResultRangeLine: View {
    let range: String
    let cell: DeviceBenchmark.Cell
    @Environment(\.stage) private var stage

    var body: some View {
        HStack(spacing: stage.px(10)) {
            ResultTag(text: range, small: true)
            ResultCellView(cell: cell)
        }
    }
}

/// Whether the chip holds its speed once warm, or how much slower it gets (`HeatLine`).
private struct ResultHeatLine: View {
    let heat: Double
    @Environment(\.delosColors) private var colors
    @Environment(\.stage) private var stage

    var body: some View {
        let holds = heat <= DeviceBenchmark.heatHolds
        HStack(spacing: stage.px(12)) {
            ToneDot(tone: holds ? .ok : .warn)
            Text(holds ? L("device_benchmark_heat_holds") : L("device_benchmark_heat_slower", Int(((heat - 1) * 100).rounded())))
                .font(DelosFonts.figtree(stage.tpx(22)))
                .foregroundStyle(colors.text2.color)
                .lineLimit(1)
                .fixedSize()
        }
    }
}

/// A small pill tag (the own size's "Your setting", a cell's SDR / HDR; `Tag`): nested in the glass card, a flat fill, not glass in
/// glass; a [small] one at least ``rangeTag`` wide.
private struct ResultTag: View {
    let text: String
    var small = false
    @Environment(\.delosColors) private var colors
    @Environment(\.stage) private var stage

    /// The SDR / HDR tag's least width in a two-range cell (it grows to fit its text; `RANGE_TAG`).
    static let rangeTag = 52.0

    var body: some View {
        Text(text)
            .font(DelosFonts.figtree(stage.tpx(16), .semibold))
            .foregroundStyle(colors.text2.color)
            .multilineTextAlignment(.center)
            .lineLimit(1)
            .fixedSize()
            .padding(.horizontal, stage.px(small ? 8 : 12))
            .padding(.vertical, stage.px(3))
            .frame(minWidth: small ? stage.px(Self.rangeTag) : nil)
            .background(Capsule().fill(colors.surface3.color))
    }
}

/// A result in one line at its natural width (E1's cell line, 21 / 17 px; `ResultCell`): the tone dot, the verdict, its ms or the
/// highest frame rate where it fits.
private struct ResultCellView: View {
    let cell: DeviceBenchmark.Cell
    @Environment(\.delosColors) private var colors
    @Environment(\.stage) private var stage

    var body: some View {
        let tone = cell.fit.tone
        HStack(spacing: stage.px(10)) {
            ToneDot(tone: tone)
            Text(word).font(DelosFonts.figtree(stage.tpx(21), .medium)).foregroundStyle(tone.color(colors.status).color).lineLimit(1).fixedSize()
            if let ms = cell.ms, cell.fit != .tooSlow || cell.maxFps == nil {
                Text(L("device_benchmark_ms", String(format: "%.1f", locale: .current, ms)))
                    .font(DelosFonts.figtree(stage.tpx(17))).foregroundStyle(colors.text3.color).lineLimit(1).fixedSize()
            }
            // What helps: the highest frame rate offered where it fits
            if let max = cell.maxFps {
                Text(L("device_benchmark_max_fps", max))
                    .font(DelosFonts.figtree(stage.tpx(17), .semibold)).foregroundStyle(colors.text2.color).lineLimit(1).fixedSize()
            }
        }
    }

    private var word: String {
        if cell.ms == nil { return L("device_benchmark_no_room") }
        return switch cell.fit {
        case .fits: L("device_benchmark_fits")
        case .edge: L("device_benchmark_edge")
        case .tooSlow: L("device_benchmark_too_slow")
        }
    }
}
