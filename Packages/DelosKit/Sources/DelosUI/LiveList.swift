import DelosMercury
import SwiftUI

/// An entry of a ``RowList``: its label, what goes with it ([detail], quieter) and a measured value. [enabled] false: it is only shown.
struct LiveEntry: Equatable, Identifiable {
    let id: String
    let label: String
    var detail: String?
    var reading: Reading?
    var enabled = true
}

/// A settings row's list whose entries change while it is open (`RowPopup.Live`). [entries]: they, in their order now. [most]: how many there may be, for the
/// card's height. [selected]: the id of the current one. [whileOpen] runs each time the list comes on the screen.
@MainActor struct RowList {
    let most: Int
    let selected: String
    let entries: @MainActor () -> [LiveEntry]
    var willOpen: @MainActor () -> Void = {}
    let onPick: @MainActor (String) -> Void
    let whileOpen: @MainActor () -> Void

    /// The entry that has the focus first.
    var begins: String? {
        let entries = entries()
        return entries.first { $0.id == selected && $0.enabled }?.id ?? entries.first { $0.enabled }?.id
    }
}

/// How a row of a ``LiveList`` takes its new place, [from] stage px off it. The [steady] ones glide there. One that is out of their order would cross them: it
/// fades out where it stands before anything moves, and comes in at its new place once the others have all but arrived.
struct RowMove: Equatable {
    let from: Double
    let steady: Bool

    static let glide = 560.0
    /// From here on in the glide the rows are less than the gap between two of them from their places.
    static let clear = 400.0
    static func lead(_ moves: some Sequence<RowMove>) -> Double { moves.allSatisfy(\.steady) ? 0 : Motion.infoOut }

    /// [ms] since the change; [lead]: when the glide begins.
    func offset(_ ms: Double, _ lead: Double) -> Double {
        steady ? from * (1 - Motion.titleEase(min(max((ms - lead) / Self.glide, 0), 1))) : ms < lead ? from : 0
    }

    func alpha(_ ms: Double, _ lead: Double) -> Double {
        if steady { return 1 }
        if ms < lead { return 1 - Motion.ease(min(max(ms / lead, 0), 1)) }
        return Motion.ease(min(max((ms - lead - Self.clear) / (Self.glide - Self.clear), 0), 1))
    }

    /// The rows whose order among themselves is right already: the longest rising run of [was] (each new place's old one) that has the row at the new place
    /// [focused] in it, so that none glides across the one that stands still; nil: any.
    static func steady(_ was: [Int], focused: Int? = nil) -> Set<Int> {
        if let focused { return steady(was.enumerated().filter { i, old in i == focused || (old < was[focused]) == (i < focused) }.map(\.element)) }
        guard !was.isEmpty else { return [] }
        var best = Array(repeating: 1, count: was.count), before = Array(repeating: -1, count: was.count), end = 0
        for i in was.indices {
            for j in 0..<i where was[j] < was[i] && best[j] >= best[i] { (best[i], before[i]) = (best[j] + 1, j) }
            if best[i] > best[end] { end = i }
        }
        var run: Set<Int> = []
        while end >= 0 { run.insert(was[end]); end = before[end] }
        return run
    }
}

/// The entries of a list that changes while it is open, in the options' look (`LiveCard`). Another order comes once, and the focused row stays where it is on
/// the screen: the list scrolls by as much. The rows glide there; in the light look and with reduced motion what moves fades out and in.
struct LiveList: View {
    let title: String
    let list: RowList
    let focus: FocusModel
    let listHeight: Double
    let onClose: @MainActor () -> Void
    @Environment(\.delosColors) private var colors
    @Environment(\.stage) private var stage
    @Environment(\.reducedMotion) private var reduced
    @Environment(\.scenePhase) private var scene
    @State private var order: [String] = []
    @State private var moves: [String: RowMove] = [:]
    /// Since the change, ms.
    @State private var progress = 0.0
    /// The rows that move are seen (without the glide).
    @State private var seen = true
    @State private var position = ScrollPosition(y: 0)
    @State private var y = 0.0
    @State private var most = 0.0

    private typealias L = RowPopoverLayout
    static func id(_ entry: String) -> String { "list-\(entry)" }
    private var pitch: Double { L.option + L.optionGap }
    private var calm: Bool { reduced || LightLook.on }

    var body: some View {
        let entries = list.entries(), byID = Dictionary(entries.map { ($0.id, $0) }) { first, _ in first }, wanted = entries.map(\.id)
        let shown = order.count == wanted.count && Set(order) == Set(wanted) ? order : wanted
        VStack(alignment: .leading, spacing: stage.px(L.gap)) {
            Text(title).font(DelosFonts.figtree(stage.tpx(21), .semibold)).foregroundStyle(colors.text3.color).lineLimit(1)
                .padding(.horizontal, stage.px(36)).frame(height: stage.px(L.title), alignment: .top)
            ScrollView(.vertical, showsIndicators: false) {
                VStack(spacing: stage.px(L.optionGap)) {
                    ForEach(shown, id: \.self) { id in
                        if let entry = byID[id] {
                            row(entry)
                                .modifier(RowMoving(ms: progress, move: calm ? nil : moves[id], lead: RowMove.lead(moves.values)))
                                .opacity(calm && moves[id] != nil && !seen ? 0 : 1)
                        }
                    }
                }
                .padding(.horizontal, stage.px(L.listSide))
                .padding(.vertical, stage.px(L.listRoom))
                .edgeDissolveItem(room: EdgeDissolve.focusRoom)
                .focusDrivenScroll()
            }
            .scrollPosition($position)
            .onScrollGeometryChange(for: [Double].self) { [$0.contentOffset.y, max($0.contentSize.height - $0.containerSize.height, 0)] } action: { _, now in (y, most) = (now[0], now[1]) }
            .focusable(false)
            .scrollEdgeFade(.vertical, .menu)
            .frame(height: stage.px(listHeight))
        }
        .padding(.vertical, stage.px(L.pad))
        .padding(.top, stage.px(L.gap))
        .task(id: scene == .background) { if scene != .background { list.whileOpen() } }
        .task {
            order = wanted
            // The room is known with the first layout
            await Task.yield()
            if let begins = list.begins, let at = wanted.firstIndex(of: begins) { reveal(at, animated: false) }
        }
        .onChange(of: focus.focused) { _, now in
            if !focus.pointerMoved, let at = shown.firstIndex(where: { AnyHashable(Self.id($0)) == now }) { reveal(at, animated: true) }
        }
        .task(id: wanted) { await take(wanted) }
    }

    /// The focused row comes into view clear of the fades, ring and all.
    private func reveal(_ index: Int, animated: Bool) {
        #if !os(tvOS)
        let clear = stage.px(36 + 3), top = stage.px(L.listRoom + Double(index) * pitch), bottom = top + stage.px(L.option), height = stage.px(listHeight)
        let to = min(max(y, bottom + clear - height), top - clear), end = max(stage.px(Double(order.count) * pitch + 2 * L.listRoom) - height, 0)
        let target = min(max(to, 0), max(end, most))
        guard abs(target - y) > 0.5 else { return }
        if animated, !calm { withAnimation(Motion.out(280)) { position.scrollTo(y: target) } } else { position.scrollTo(y: target) }
        #endif
    }

    private func take(_ wanted: [String]) async {
        let was = order
        guard was != wanted else { return }
        guard was.count == wanted.count, Set(was) == Set(wanted) else { return order = wanted }
        let focused = (focus.focused as? String).flatMap { id in wanted.first { Self.id($0) == id } }
        let step = focused.map { id in Double((wanted.firstIndex(of: id) ?? 0) - (was.firstIndex(of: id) ?? 0)) } ?? 0
        let to = min(max(y + step * stage.px(pitch), 0), most), by = (to - y) / stage.scale
        let places = wanted.map { was.firstIndex(of: $0) ?? 0 }, steady = RowMove.steady(places, focused: focused.flatMap(wanted.firstIndex))
        let next = Dictionary(uniqueKeysWithValues: wanted.enumerated().map { i, id in (id, RowMove(from: Double(places[i] - i) * pitch + by, steady: steady.contains(places[i]))) })
        var still = Transaction()
        still.disablesAnimations = true
        if calm {
            moves = next.filter { abs($0.value.from) > 0.5 }
            withAnimation(.timingCurve(0.25, 0.1, 0.25, 1, duration: Motion.infoOut / 1000)) { seen = false }
            try? await Task.sleep(for: .milliseconds(Motion.infoOut))
            withTransaction(still) { order = wanted; position.scrollTo(y: to) }
            try? await Task.sleep(for: .milliseconds(20))
            withAnimation(.timingCurve(0.25, 0.1, 0.25, 1, duration: Motion.fade / 1000)) { seen = true }
            try? await Task.sleep(for: .milliseconds(Motion.fade))
        } else {
            let all = RowMove.lead(next.values) + RowMove.glide
            withTransaction(still) { (order, moves, progress) = (wanted, next, 0); position.scrollTo(y: to) }
            try? await Task.sleep(for: .milliseconds(20))
            withAnimation(.linear(duration: all / 1000)) { progress = all }
            try? await Task.sleep(for: .milliseconds(all))
        }
        withTransaction(still) { (order, moves, seen) = (wanted, [:], true) }
    }

    @ViewBuilder private func row(_ entry: LiveEntry) -> some View {
        let id = Self.id(entry.id)
        // One that is turned off under the thumb keeps the focus until it is moved on, or the list would be left without any
        if entry.enabled || focus.isFocused(AnyHashable(id)) {
            FocusItem(id: id, model: focus, action: { if entry.enabled { list.onPick(entry.id); onClose() } }) { content(entry, focused: $0).opacity(entry.enabled ? 1 : 0.45) }
        } else {
            content(entry, focused: false).opacity(0.45).accessibilityElement(children: .combine)
        }
    }

    private func content(_ entry: LiveEntry, focused: Bool) -> some View {
        HStack(spacing: stage.px(18)) {
            MarqueeLabel(text: entry.label, active: focused).font(DelosFonts.figtree(stage.tpx(25), .semibold)).foregroundStyle(colors.text.color).layoutPriority(1)
            Spacer(minLength: 0)
            // On iPhone Duo's narrow parts the detail is what gives way
            if let detail = entry.detail { Text(detail).font(DelosFonts.figtree(stage.tpx(23))).foregroundStyle(colors.text2.color).lineLimit(1) }
            if let reading = entry.reading { ReadingView(reading: reading, size: 24, weight: .medium) }
            // The check keeps its room, so the numbers stand under each other
            SymbolView(symbol: Symbols.check, size: 30, color: focused ? colors.accentText : colors.text2).opacity(entry.id == list.selected ? 1 : 0).frame(width: stage.px(30))
                .accessibilityHidden(true)
        }
        .padding(.leading, stage.px(24)).padding(.trailing, stage.px(22))
        .frame(height: stage.px(L.option))
        .contentShape(Rectangle())
        .background {
            RoundedRectangle(cornerRadius: stage.px(28)).fill(colors.accent.opacity(0.17).color)
                .opacity(focused ? 1 : 0)
                .overlay { FocusBorder(corner: stage.px(28), band: 3, drops: Mercury.option, shown: focused) }
        }
    }
}

private struct RowMoving: ViewModifier, Animatable {
    var ms: Double
    let move: RowMove?
    let lead: Double
    @Environment(\.stage) private var stage

    nonisolated var animatableData: Double {
        get { ms }
        set { ms = newValue }
    }

    func body(content: Content) -> some View { content.offset(y: stage.px(move?.offset(ms, lead) ?? 0)).opacity(move?.alpha(ms, lead) ?? 1) }
}
