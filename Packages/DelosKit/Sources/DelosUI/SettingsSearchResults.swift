import SwiftUI
import Synchronization

/// Which rows of a long list exist: those in view, ``ahead`` more on each side, and those that just left it, up to ``keep`` away (a
/// scroll there and back does not make them again). Around the focused row ``ahead`` rows exist too, wherever the list is scrolled:
/// the controller moves only to a row that is there, and a held arrow runs ahead of the scroll that follows it.
struct RowWindow: Equatable {
    static let ahead = 3, keep = 6

    /// The rows in and around the view.
    private(set) var shown = 0..<0
    /// The rows around the focused one.
    private(set) var focused = 0..<0

    /// The list shows [offset] to [offset] + [viewport] of rows that start at [tops] (one more than the rows: where the next would).
    mutating func show(offset: Double, viewport: Double, tops: [Double]) {
        let count = tops.count - 1
        guard count > 0, viewport > 0 else { shown = 0..<0; return }
        let first = min(max(tops.partitionIndex { $0 > offset } - 1, 0), count - 1)
        let last = min(max(tops.partitionIndex { $0 >= offset + viewport } - 1, first), count - 1)
        func around(_ rows: Int) -> Range<Int> { max(first - rows, 0)..<min(last + 1 + rows, count) }
        let near = around(Self.ahead), far = around(Self.keep)
        shown = shown.overlaps(near)
            ? min(near.lowerBound, max(shown.lowerBound, far.lowerBound))..<max(near.upperBound, min(shown.upperBound, far.upperBound)) : near
    }

    /// The focus is on row [index] of [count]; nil: on none.
    mutating func focus(_ index: Int?, count: Int) {
        focused = index.map { max($0 - Self.ahead, 0)..<min($0 + 1 + Self.ahead, count) } ?? 0..<0
    }

    /// The rows that exist of a list of [count], in order.
    func rows(_ count: Int) -> [Int] {
        let shown = shown.clamped(to: 0..<count), focused = focused.clamped(to: 0..<count)
        if focused.isEmpty { return Array(shown) }
        if shown.isEmpty { return Array(focused) }
        if shown.upperBound >= focused.lowerBound, focused.upperBound >= shown.lowerBound {
            return Array(min(shown.lowerBound, focused.lowerBound)..<max(shown.upperBound, focused.upperBound))
        }
        return shown.lowerBound < focused.lowerBound ? Array(shown) + Array(focused) : Array(focused) + Array(shown)
    }
}

private extension Array where Element == Double {
    /// The first index of this ascending array whose element fulfils [test] (its count: none).
    func partitionIndex(_ test: (Double) -> Bool) -> Int {
        var low = 0, high = count
        while low < high {
            let middle = (low + high) / 2
            if test(self[middle]) { high = middle } else { low = middle + 1 }
        }
        return low
    }
}

/// The heights of a windowed list's rows as laid out, by id: a row that does not exist (``RowWindow``) keeps its place. A row never
/// laid out yet counts as high as the first one that was; only rows further down than the view ever are. Behind a lock: SwiftUI may
/// lay out away from the main thread.
final class RowHeights: Sendable {
    private struct State {
        var known: [String: Double] = [:]
        var typical: Double?
        var width = 0.0
        var text = 0.0
    }

    private let state = Mutex(State())

    /// The rows [measured] (id and height) were laid out [width] points wide with a type of [text] points: heights at another width or
    /// type size are forgotten.
    func set(_ measured: [(id: String, height: Double)], width: Double, text: Double) {
        state.withLock { state in
            if width != state.width || text != state.text { state = State(width: width, text: text) }
            for row in measured { state.known[row.id] = row.height }
            if state.typical == nil { state.typical = measured.first?.height }
        }
    }

    /// Where each of the rows [ids] starts, [gap] points apart, and where the next one would; [estimate]: a row's height before any was
    /// laid out.
    func tops(_ ids: [String], gap: Double, estimate: Double) -> [Double] {
        state.withLock { state in
            var tops: [Double] = []
            tops.reserveCapacity(ids.count + 1)
            var y = 0.0
            for id in ids {
                tops.append(y)
                y += (state.known[id] ?? state.typical ?? estimate) + gap
            }
            tops.append(y)
            return tops
        }
    }
}

/// A column of rows of which only some exist (``RowWindow``): each stands where it would with all of them there, as in a `VStack`, and
/// the column is as high.
private struct WindowedColumn: Layout {
    struct Row: LayoutValueKey { static let defaultValue = 0 }

    let ids: [String]
    let heights: RowHeights
    let gap: Double
    let estimate: Double
    let text: Double

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let width = proposal.replacingUnspecifiedDimensions().width
        return CGSize(width: width, height: max((tops(subviews, width: width).last ?? 0) - gap, 0))
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        let tops = tops(subviews, width: bounds.width)
        for row in subviews where ids.indices.contains(row[Row.self]) {
            row.place(at: CGPoint(x: bounds.minX, y: bounds.minY + tops[row[Row.self]]), proposal: ProposedViewSize(width: bounds.width, height: nil))
        }
    }

    /// Where every row starts with the rows there measured [width] wide (SwiftUI keeps a row's size for a width it was asked before).
    private func tops(_ subviews: Subviews, width: Double) -> [Double] {
        heights.set(subviews.compactMap { row in
            let index = row[Row.self]
            return ids.indices.contains(index) ? (ids[index], row.sizeThatFits(ProposedViewSize(width: width, height: nil)).height) : nil
        }, width: width, text: text)
        return heights.tops(ids, gap: gap, estimate: estimate)
    }
}

/// What a press on a result does, behind one reference that stays the same: a result is drawn again only when it changes.
@MainActor
final class SettingsResultAction {
    var open: (SettingRow) -> Void = { _ in }
}

/// One result of the settings search: the focus item and its row. Equal while its row is (``SettingsListRow``).
private struct SettingsResultRow: View, Equatable {
    let row: SettingRow
    let focus: FocusModel
    let action: SettingsResultAction

    nonisolated static func == (a: Self, b: Self) -> Bool { a.row == b.row && a.focus === b.focus && a.action === b.action }

    var body: some View {
        FocusItem(id: SettingsSearchView.resultID(row.id), model: focus, clickCue: .open, action: { [action, row] in action.open(row) }) { [row, focus] focused in
            let _ = BodyCount.note("row \(row.id)", of: focus)
            SettingRowView(row: row, focused: focused)
        }
    }
}

/// The results of the settings search, one action row each; no results: a line saying so. Only the rows in and around the view exist
/// (``RowWindow``): with all of them there, opening and closing the search made and removed some ninety rows at once.
struct SettingsSearchResults: View {
    let model: SettingsSearchModel
    let build: SettingsSearchBuild
    let focus: FocusModel
    let action: SettingsResultAction
    /// The list's height before it is laid out, about, stage px: the rows made in the frame the search opens.
    let room: Double
    /// The fade at both ends, stage px.
    let fade: Double
    /// The room the focused result keeps to both ends, stage px (``SettingsLayout/listRoom(_:)``); less in a list too low for it.
    let margin: Double
    @Environment(\.delosColors) private var colors
    @Environment(\.stage) private var stage
    @Environment(\.reducedMotion) private var reduceMotion
    @State private var window = RowWindow()
    @State private var heights = RowHeights()
    /// Where the list is scrolled to and its height, points.
    @State private var view = ScrolledTo()
    @State private var position = ScrollPosition(y: 0)
    @State private var glide = ScrollGlide()

    /// The room above the first row and under the last, stage px.
    private static let top = 14.0, bottom = 48.0
    /// A result's height before one was laid out, stage px: a settings row's least height.
    private static let rowHeight = 92.0

    /// Not observed: it changes at every frame of a scroll, the rows only with the ``RowWindow``.
    private final class ScrolledTo {
        var now = Visible(offset: 0, viewport: 0, content: 0)
        /// Where the list is scrolling to (nil: at rest): a new focus is judged against it.
        var goal: Double?
    }

    private struct Visible: Equatable {
        var offset: Double
        var viewport: Double
        var content: Double
    }

    var body: some View {
        let _ = BodyCount.note("results", of: focus)
        let found = model.found
        let rows = rows(of: found)
        ScrollView(.vertical, showsIndicators: false) {
            Group {
                if found.isEmpty {
                    if model.index != nil {
                        Text(L("settings_screen_search_none"))
                            .font(DelosFonts.figtree(stage.tpx(26)))
                            .foregroundStyle(colors.text2.color)
                    }
                } else {
                    WindowedColumn(ids: found.map(\.id), heights: heights, gap: stage.px(SettingsLayout.rowGap),
                                   estimate: stage.targetPx(Self.rowHeight), text: stage.tpx(28)) {
                        ForEach(rows.map { Result(index: $0, row: found[$0]) }) { result in
                            SettingsResultRow(row: result.row, focus: focus, action: action)
                                .equatable()
                                .id(SettingsSearchView.resultID(result.id))
                                .layoutValue(key: WindowedColumn.Row.self, value: result.index)
                        }
                    }
                }
            }
            .padding(.horizontal, stage.px(18))
            .padding(.top, stage.px(Self.top))
            .padding(.bottom, stage.px(Self.bottom))
            .focusDrivenScroll()
        }
        .scrollGlide(glide, axis: .vertical, position: $position)
        // The player scrolls: a later focus is judged from where the list is then
        .onScrollPhaseChange { [view] _, phase in
            if ScrollGlide.isPlayers(phase) { view.goal = nil }
            #if os(tvOS)
            // The focus engine scrolls to the focused result too and ends the glide, but only just into the list, under its fade:
            // the glide goes the rest of the way
            if phase == .idle, let id = focus.focused as? String { bringIntoView(id) }
            #endif
        }
        .leavesFocusToItems()
        .scrollClipDisabled()
        // Alike at the top and the bottom (SettingsLayout.listFade)
        .scrollEdgeFade(.vertical, FadeEdges(fade))
        .onScrollGeometryChange(for: Visible.self) { geometry in
            Visible(offset: geometry.contentOffset.y + geometry.contentInsets.top, viewport: geometry.containerSize.height, content: geometry.contentSize.height)
        } action: { _, now in
            view.now = now
            if let goal = view.goal, abs(goal - now.offset) < 1 { view.goal = nil }
            follow(model.found)
        }
        .onChange(of: found) { _, now in
            view.goal = nil
            follow(now)
        }
        // From the top again, as a new search
        .onChange(of: model.starts) {
            view.goal = nil
            glide.jump(to: 0)
        }
        .onAppear {
            focus.nextRow = { [model] item, direction in
                guard direction == .up || direction == .down, let id = item as? String,
                      let index = model.found.firstIndex(where: { SettingsSearchView.resultID($0.id) == id }) else { return nil }
                let next = index + (direction == .down ? 1 : -1)
                return model.found.indices.contains(next) ? AnyHashable(SettingsSearchView.resultID(model.found[next].id)) : nil
            }
        }
        .onFocusChange(focus) { now in
            follow(model.found)
            guard let id = now as? String, id.hasPrefix(SettingsSearchView.resultID("")), !focus.pointerMoved else { return }
            bringIntoView(id)
        }
    }

    private struct Result: Identifiable {
        let index: Int
        let row: SettingRow
        var id: String { row.id }
    }

    /// The rows of [found] that exist now; before the list was laid out, or when its rows are all gone from under the view (a letter
    /// shortened the list), the first ones. While the search is made, no more than it has come to (``SettingsSearchBuild/rows``).
    private func rows(of found: [SettingRow]) -> [Int] {
        let rows = window.rows(found.count)
        guard rows.isEmpty || build.rows < .max, !found.isEmpty else { return rows }
        var first = RowWindow()
        first.show(offset: 0, viewport: stage.px(room), tops: tops(found))
        let all = first.rows(found.count)
        build.ahead = RowWindow.ahead
        build.inView = max(all.count - RowWindow.ahead, 0)
        return Array((rows.isEmpty ? all : rows).prefix(build.rows))
    }

    private func tops(_ found: [SettingRow]) -> [Double] {
        heights.tops(found.map(\.id), gap: stage.px(SettingsLayout.rowGap), estimate: stage.targetPx(Self.rowHeight))
    }

    /// Keeps the focused result clear of the faded ends, as ``SettingsListScroll`` does a row of the tabs.
    private func bringIntoView(_ id: String) {
        let found = model.found, now = view.now
        guard let index = found.firstIndex(where: { SettingsSearchView.resultID($0.id) == id }), now.viewport > 0 else { return }
        let tops = tops(found), inset = Double(stage.px(Self.top))
        let top = tops[index] + inset, bottom = tops[index + 1] - Double(stage.px(SettingsLayout.rowGap)) + inset
        let room = max(min(Double(stage.px(margin)), (now.viewport - (bottom - top)) / 2), 0)
        guard let next = SettingsScrollMotion.target(
            rowTop: top, rowBottom: bottom, current: view.goal ?? now.offset, viewport: now.viewport, maxOffset: max(now.content - now.viewport, 0),
            before: room, after: room)
        else { return }
        view.goal = next
        if reduceMotion { glide.jump(to: next) } else { glide.glide(to: next, unit: stage.scale) }
    }

    /// The window follows the scroll and the focus.
    private func follow(_ found: [SettingRow]) {
        var next = window
        next.show(offset: view.now.offset - stage.px(Self.top), viewport: view.now.viewport, tops: tops(found))
        let id = focus.focused as? String
        next.focus(id.flatMap { id in found.firstIndex { SettingsSearchView.resultID($0.id) == id } }, count: found.count)
        if next != window { window = next }
    }
}

/// How many results there are ("94 settings"); nothing before the first index is made.
struct SettingsSearchCount: View {
    let model: SettingsSearchModel
    @Environment(\.delosColors) private var colors
    @Environment(\.stage) private var stage

    var body: some View {
        Text(model.index == nil ? "" : LPlural("settings_screen_search_count", model.found.count))
            .font(DelosFonts.figtree(stage.tpx(22)))
            .foregroundStyle(colors.text3.color)
            .lineLimit(1)
    }
}
