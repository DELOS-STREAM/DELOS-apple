#if DELOS_XBOX_CLOUD
import DelosInput
import DelosXbox
import Observation
import SwiftUI

/// The focus ids of the cloud's page.
enum XboxCloudIDs {
    static let scope = "cloud-tool-scope", search = "cloud-tool-search", filter = "cloud-tool-filter"
    static let field = "cloud-search", others = "cloud-none-others", clear = "cloud-none-clear"
    static func game(_ id: String) -> String { "cloud-game-\(id)" }
    static func recent(_ id: String) -> String { "cloud-recent-\(id)" }
    /// A tab takes the focus on Apple TV alone, whose remote has no L1 and R1.
    static func tab(_ shelf: CloudShelf) -> String { "cloud-tab-\(shelf)" }

    enum Place: Equatable {
        case game(String), recent(String), tool, message, field
        /// The bar's own buttons.
        case bar
    }

    static func place(_ id: AnyHashable?) -> Place? {
        guard let id = id as? String else { return nil }
        if id.hasPrefix("cloud-game-") { return .game(String(id.dropFirst("cloud-game-".count))) }
        if id.hasPrefix("cloud-recent-") { return .recent(String(id.dropFirst("cloud-recent-".count))) }
        if id.hasPrefix("cloud-tool-") || id.hasPrefix("cloud-tab-") { return .tool }
        if id.hasPrefix("cloud-none-") { return .message }
        if id == field { return .field }
        return id.hasPrefix("nav-") ? .bar : nil
    }
}

/// Which covers of the grid are made, a run of the list. What is seen is there at once; what comes next is made before it is seen, one cover a frame, and what
/// is far behind goes the same way: a whole row in one frame took up to 83 ms on an iPhone 14 Pro Max.
enum CloudBuild {
    /// The rows that are kept made on each side of those in view.
    static let ahead = 2

    /// The covers made after one more step: `seen` are in view, `wanted` are to be there, `later` is the way the page moves.
    static func step(_ made: Range<Int>, seen: Range<Int>, wanted: Range<Int>, later: Bool) -> Range<Int> {
        guard !made.isEmpty, !seen.isEmpty, made.lowerBound <= seen.upperBound, seen.lowerBound <= made.upperBound else { return seen }
        var from = min(made.lowerBound, seen.lowerBound), to = max(made.upperBound, seen.upperBound)
        if from..<to == made {
            if to < wanted.upperBound, later || from <= wanted.lowerBound { to += 1 } else if from > wanted.lowerBound { from -= 1 }
        }
        if from < wanted.lowerBound { from += 1 }
        if to > wanted.upperBound { to -= 1 }
        return from..<to
    }
}

/// The page's one scroll view: where it stands (stage px), which rows are made, and the glide that follows the focus. Each list has its own.
@MainActor @Observable final class XboxCloudScroll {
    /// Read by the small views that move with the page alone.
    private(set) var y: Double
    private(set) var rows = 0..<0
    /// The covers that are made (``CloudBuild``).
    private(set) var covers = 0..<0
    @ObservationIgnored private var building: Task<Void, Never>?
    /// The way the page moved last: to the later rows.
    @ObservationIgnored private var later = true
    /// Far enough down for "To the top".
    private(set) var deep = false
    private(set) var top = true
    /// The page moves, until it has stood for ``RowSpots/stand``.
    private(set) var moving = false
    @ObservationIgnored private var moved = ContinuousClock.now
    @ObservationIgnored private var standing: Task<Void, Never>?
    /// How much of the fades under the tabs and over the hints shows, 0 to 1.
    private(set) var head = 0.0
    private(set) var more = 0.0
    @ObservationIgnored let row = RowAnchor()
    @ObservationIgnored let start: Double
    @ObservationIgnored private var layout: XboxCloudLayout?
    @ObservationIgnored private var height = 0.0
    @ObservationIgnored private var count = 0
    @ObservationIgnored private var unit = 1.0
    @ObservationIgnored private var target: Double?
    /// The covers under a finger that turns the tab (``TabSwipe``).
    let swipe = TabTurn(0)

    init(start: Double = 0) {
        self.start = start
        y = start
        row.glide.axis = .vertical
    }

    func configure(_ layout: XboxCloudLayout, stage: Stage, count: Int) {
        let same = layout == self.layout && count == self.count
        (self.layout, height, self.count, unit) = (layout, stage.height, count, stage.scale)
        update()
        // Another grid is there whole from its first frame
        if !same { covers = layout.covers(rows, count) }
    }

    /// The scroll view shows its content from `points`.
    func show(_ points: Double) {
        let now = points / unit
        if abs(now - y) > 0.01 {
            later = now > y
            y = now
            stir()
        }
        if let target, abs(target - now) < 1 { self.target = nil }
        update()
    }

    private func stir() {
        moved = .now
        if !moving { moving = true }
        guard standing == nil else { return }
        standing = Task { [weak self] in
            while let self {
                let left = RowSpots.stand - (ContinuousClock.now - moved)
                guard left > .zero else { break }
                try? await Task.sleep(for: left)
            }
            self?.standing = nil
            self?.moving = false
        }
    }

    /// Where the running glide comes to rest.
    var resting: Double { target ?? y }

    /// The page goes to `to`; `glides`: along the lists' spring, else at once.
    func rest(at to: Double, glides: Bool) {
        guard abs(to - resting) > 0.5 else { return }
        target = to
        update()
        // What moves with the page and is drawn beside it is there in the same frame
        if glides { row.glide.glide(to: to * unit, unit: unit) } else { y = to; row.glide.jump(to: to * unit); update() }
    }

    /// The page is at `to` for all that moves with it; the scroll view follows with ``settle()``, once the page has its new length.
    func stand(at to: Double) {
        target = to
        y = to
        update()
    }

    func settle() { row.glide.jump(to: resting * unit) }

    private func update() {
        guard let layout else { return }
        let (from, to) = (min(y, target ?? y), max(y, target ?? y))
        let shown = layout.shown(from, height + to - from, count)
        if shown != rows { rows = shown }
        build()
        // The head's fade comes as the tabs reach their place, the foot's leaves over its own height before the end
        let head = min(max((y - layout.fold + (layout.fold > 0 ? 40 : 0)) * 1.4 / 104, 0), 1), more = min(max((layout.end(count) - y) / layout.foot, 0), 1)
        if abs(head - self.head) >= 0.01 || head != self.head && (head == 0 || head == 1) { self.head = head }
        if abs(more - self.more) >= 0.01 || more != self.more && (more == 0 || more == 1) { self.more = more }
        if (y > 40) != deep { deep = y > 40 }
        if (y < 1) != top { top = y < 1 }
    }

    /// The covers in view and those the running glide passes.
    private func seen(_ layout: XboxCloudLayout) -> Range<Int> {
        let (from, to) = (min(y, target ?? y), max(y, target ?? y))
        return layout.covers(layout.shown(from, height + to - from, count, more: 0), count)
    }

    private func wanted(_ layout: XboxCloudLayout) -> Range<Int> {
        let (from, to) = (min(y, target ?? y), max(y, target ?? y))
        return layout.covers(layout.shown(from, height + to - from, count, more: CloudBuild.ahead), count)
    }

    private func build() {
        guard let layout else { return }
        let seen = seen(layout)
        if !(covers.lowerBound <= seen.lowerBound && covers.upperBound >= seen.upperBound) { covers = CloudBuild.step(covers, seen: seen, wanted: wanted(layout), later: later) }
        guard building == nil, covers != wanted(layout) else { return }
        building = Task { [weak self] in
            while (try? await Task.sleep(for: .milliseconds(16))) != nil, let self, let layout = self.layout {
                let next = CloudBuild.step(covers, seen: self.seen(layout), wanted: wanted(layout), later: later)
                if next == covers { break }
                covers = next
            }
            self?.building = nil
        }
    }
}

/// What the cloud's page does with the commands and the focus (`XboxCloudScreen.kt · CloudDashboard`). The view tells it the layout it is drawn in.
@MainActor @Observable final class XboxCloudModel {
    let state: XboxCloudState
    let world: XboxWorld
    let focus: FocusModel
    let actions: ShellActions
    private(set) var layout: XboxCloudLayout
    private(set) var stage: Stage
    /// The strip and the box stand on iPhone Duo's other half.
    private(set) var split = false
    /// The scroll of the page shown.
    private(set) var scroll = XboxCloudScroll()
    @ObservationIgnored private var scrolls: [Int: XboxCloudScroll] = [:]
    @ObservationIgnored let recents = RowAnchor()
    /// The sheet of covers before the last change of their number a row, as it was, while it leaves.
    struct Sheet: Equatable {
        let number: Int, layout: XboxCloudLayout, covers: Range<Int>
        /// How far it lies from its place in the page since that jumped to the new sheet's, stage px.
        var shift: Double
    }
    private(set) var left: Sheet?
    private(set) var zoom: SheetZoom?
    @ObservationIgnored private var leaving: Task<Void, Never>?
    /// The page jumps for the new sheet once its layout is there.
    @ObservationIgnored private var jumps = false
    /// The sheets of the page now, the one that leaves under the one that comes.
    var sheets: [Int] { [left?.number, state.sheet].compactMap(\.self) }
    var sheet: XboxCloudSheet?
    var info: XboxCloudInfoSession?
    /// Steps of a held direction so far; ``running`` while it goes on.
    private(set) var held = 0
    @ObservationIgnored private var letGo: Task<Void, Never>?
    @ObservationIgnored var reduced = false
    @ObservationIgnored var launcher: (any XboxLauncher)?
    /// The row of tabs and tools takes no focus: a controller has L1 and R1 for the tabs and Y for the tools, and a keyboard follows it. On Apple TV
    /// everything takes it, whatever is used there (owner, 2026-12-29).
    @ObservationIgnored var skips = XboxCloudModel.skipsTools
    static var skipsTools: Bool {
        #if os(tvOS)
        false
        #else
        true
        #endif
    }
    /// The page has shown; before that nothing takes the focus.
    @ObservationIgnored private var opened = false

    init(_ world: XboxWorld, _ state: XboxCloudState, focus: FocusModel, actions: ShellActions) {
        (self.world, self.state, self.focus, self.actions) = (world, state, focus, actions)
        let stage = Stage(size: CGSize(width: Stage.designWidth, height: Stage.designHeight))
        (self.stage, layout) = (stage, XboxCloudLayout(stage, hasRecent: false))
        scroll = scroll(of: state.page)
    }

    private var library: any XboxLibrary { state.library }
    var player: XboxPlayer { world.source.player ?? XboxPlayer(world.source.account) }
    var games: [CloudGame] { state.page.games }
    /// The games of the box "Continue playing", none where a low stage needs its room for the message of an empty list.
    var recentGames: [CloudGame] { boxed ? state.catalog.recentGames : [] }
    private var boxed = true
    var searching: Bool { state.search != nil }
    private var feedback: Feedback? { actions.layers.feedback }
    /// Nothing glides on Apple TV or with reduced motion: the page stands where it goes.
    private var glides: Bool { !reduced && !LightLook.on }
    /// A direction or a button moves the focus; a finger and the pointer point at things where they are.
    private var follows: Bool { ![.touch, .pointer].contains(ControllerGlyphs.shared.kind) }

    /// The page's scroll: kept for the list on its way out.
    func scroll(of page: XboxCloudPage) -> XboxCloudScroll {
        #if os(tvOS)
        // One scroll view with the tabs in it, whose focus outlives the list
        if let shown = scrolls.first {
            if shown.key != page.number {
                scrolls = [page.number: shown.value]
                shown.value.rest(at: page.start, glides: false)
            }
            return shown.value
        }
        #endif
        if let known = scrolls[page.number] { return known }
        let new = XboxCloudScroll(start: scrolls.isEmpty ? state.scrolled : page.start)
        scrolls = scrolls.filter { $0.key == page.number - 1 }
        scrolls[page.number] = new
        return new
    }

    func configure(_ stage: Stage, keyboard: Double, split: Bool) {
        let recent = !state.catalog.recentGames.isEmpty
        let layout = XboxCloudLayout.of(stage, recent: recent, empty: games.isEmpty, columns: state.columns(XboxCloudLayout.kind(stage)), searching: searching, keyboard: keyboard, bare: split)
        let boxed = split || !recent || layout.hasRecent
        if boxed != self.boxed { self.boxed = boxed }
        let turned = layout != self.layout || stage != self.stage
        // A check may have put other games before the one under the focus
        if case .recent(let id)? = XboxCloudIDs.place(focus.focused), let at = recentGames.firstIndex(where: { $0.id == id }) { state.recent = at }
        if turned { (self.layout, self.stage, self.split) = (layout, stage, split) }
        scroll = scroll(of: state.page)
        scroll.configure(layout, stage: stage, count: games.count)
        if jumps {
            jumps = false
            return scroll.settle()
        }
        // Another number of covers a row, another pose: the focused row is in its place at once
        if turned, opened, state.zone == .grid, let index = index(of: state.focused) { scroll.rest(at: layout.rest(index / layout.columns, scroll.y, games.count), glides: false) }
    }

    // MARK: Focus

    private func index(of id: String?) -> Int? { id.flatMap { id in games.firstIndex { $0.id == id } } }

    /// The focus is on the bar's own buttons.
    var inBar: Bool { XboxCloudIDs.place(focus.focused) == .bar }

    /// The game under the focus, for the background, X and the note.
    var current: CloudGame? {
        state.zone == .box ? recentGames.indices.contains(state.recent) ? recentGames[state.recent] : nil : index(of: state.focused).map { games[$0] } ?? games.first
    }

    /// The first game played last, or the first cover; later where the player left.
    func open() {
        guard !opened else { return }
        opened = true
        if state.zone == nil || state.zone == .box { state.zone = recentGames.isEmpty || searching ? .grid : .box }
        if state.zone == .grid, let index = index(of: state.focused) { scroll.rest(at: layout.rest(index / layout.columns, scroll.y, games.count), glides: false) }
        focus.focus(landing)
        if let asked = state.asked {
            state.asked = nil
            state.info = nil
            if let game = state.catalog.library.byID[asked] { return start(game, nil) }
        }
        if let game = state.info { info = XboxCloudInfoSession(game, from: nil, instant: true, begins: firstWay(game)) }
    }

    /// The element that takes the focus of the list shown.
    private var landing: AnyHashable {
        switch state.zone {
        case .box where !recentGames.isEmpty: XboxCloudIDs.recent(recentGames[min(state.recent, recentGames.count - 1)].id)
        case .search: XboxCloudIDs.field
        case .bar where !skips: XboxCloudIDs.scope
        default: cover(0)
        }
    }

    /// The focused cover, or the first one's neighbour in `column`; without games the message's button.
    private func cover(_ column: Int) -> AnyHashable {
        if let index = index(of: state.focused) { return XboxCloudIDs.game(games[index].id) }
        return first(column)
    }

    private func first(_ column: Int) -> AnyHashable {
        guard !games.isEmpty else { return message }
        return XboxCloudIDs.game(games[min(max(column, 0), min(layout.columns, games.count) - 1)].id)
    }

    private var message: AnyHashable { searching ? XboxCloudIDs.field : outside > 0 ? XboxCloudIDs.others : XboxCloudIDs.clear }

    /// How many games the whole catalogue would add to an empty list.
    var outside: Int { searching || state.filter.everything ? 0 : state.catalog.count(state.filter.with { $0.everything = true }) }

    func focused(_ id: AnyHashable?) {
        switch XboxCloudIDs.place(id) {
        case .game(let id):
            if state.zone == .box { state.camePast = id } else if state.camePast != id { state.camePast = nil }
            state.zone = .grid
            state.focused = id
            guard let index = index(of: id), opened, follows, !focus.pointerMoved else { return }
            scroll.rest(at: layout.rest(index / layout.columns, scroll.resting, games.count), glides: glides)
        case .recent(let id):
            state.zone = .box
            guard let index = recentGames.firstIndex(where: { $0.id == id }) else { return }
            state.recent = index
            guard follows, !focus.pointerMoved else { return }
            if !split { scroll.rest(at: 0, glides: glides) }
            recents.anchor(at: Double(index) * (layout.cardWidth + layout.cardGap) * stage.scale, unit: stage.scale, reduced: !glides)
        case .tool:
            if state.zone != .bar, follows { scroll.rest(at: 0, glides: glides) }
            state.zone = .bar
        case .message: state.zone = .message
        case .field: state.zone = .search
        case .bar, nil: break
        }
    }

    /// Where `direction` leads from `item`: to an element, nowhere, or (nil) wherever it lies.
    func step(from item: AnyHashable, _ direction: FocusDirection) -> Step? {
        let columns = layout.columns
        switch XboxCloudIDs.place(item) {
        case .game(let id):
            guard let i = index(of: id) else { return nil }
            func game(_ to: Int) -> Step { .to(XboxCloudIDs.game(games[to].id)) }
            switch direction {
            case .left: return i % columns > 0 ? game(i - 1) : split ? nil : .stay
            // Past the last cover of a row iPhone Duo has its rail or its other half
            case .right: return i % columns < columns - 1 && i + 1 < games.count ? game(i + 1) : stage.duo != nil || split ? nil : .stay
            case .down: return i / columns < (games.count - 1) / columns ? game(min(i + columns, games.count - 1)) : split ? nil : .stay
            case .up: return i >= columns ? game(i - columns) : searching ? .to(XboxCloudIDs.field) : skips ? above(i) : .to(XboxCloudIDs.scope)
            }
        case .tool:
            switch direction {
            case .up: return recentGames.isEmpty || split ? nil : .to(XboxCloudIDs.recent(recentGames[min(state.recent, recentGames.count - 1)].id))
            case .down: return .to(first(columns - (item == AnyHashable(XboxCloudIDs.scope) ? 2 : 1)))
            default: return nil
            }
        case .recent(let id):
            guard !split, let i = recentGames.firstIndex(where: { $0.id == id }) else { return nil }
            switch direction {
            case .left: return i > 0 ? .to(XboxCloudIDs.recent(recentGames[i - 1].id)) : .stay
            case .right: return i + 1 < recentGames.count ? .to(XboxCloudIDs.recent(recentGames[i + 1].id)) : stage.duo != nil ? nil : .stay
            case .down: return .to(skips ? below : XboxCloudIDs.scope)
            case .up: return nil
            }
        case .message: return direction != .up ? nil : skips ? above(nil) : .to(XboxCloudIDs.scope)
        case .field: return direction == .down && !games.isEmpty ? .to(cover(0)) : nil
        case .bar:
            guard direction == .down, stage.duo == nil else { return nil }
            if searching { return .to(XboxCloudIDs.field) }
            return .to(recentGames.isEmpty || scroll.y > layout.fold || skips && split ? (skips ? cover(0) : XboxCloudIDs.scope) : XboxCloudIDs.recent(recentGames[min(state.recent, recentGames.count - 1)].id))
        case nil: return nil
        }
    }

    /// Up from the cover in `column` of the first row, or from the message (nil): the card Down came from, else the nearest one. Without games played last
    /// the page's head shows first and the focus stays; once it does: on to the status bar's buttons.
    private func above(_ column: Int?) -> Step? {
        guard !recentGames.isEmpty, !split else {
            guard scroll.resting >= 1 else { return nil }
            scroll.rest(at: 0, glides: glides)
            return .stay
        }
        var card = min(state.recent, recentGames.count - 1)
        if let column, state.camePast == nil || state.camePast != state.focused {
            // Where the row comes to rest
            let row = (recents.origin.x - recents.remaining) / stage.scale, x = layout.place(column).x + layout.coverWidth / 2
            func away(_ i: Int) -> Double { abs(row + layout.left + Double(i) * (layout.cardWidth + layout.cardGap) + layout.cardWidth / 2 - x) }
            card = recentGames.indices.min { away($0) < away($1) } ?? card
        }
        return .to(XboxCloudIDs.recent(recentGames[card].id))
    }

    /// Down from the box: the cover of the first row left last, else its first.
    private var below: AnyHashable { first(index(of: state.focused).flatMap { $0 < layout.columns ? $0 : nil } ?? 0) }

    enum Step: Equatable { case to(AnyHashable), stay }

    /// Takes the step the page knows better than the geometry; nil: the focus finds its way.
    func steer(_ item: AnyHashable, _ direction: FocusDirection) -> Bool? {
        switch step(from: item, direction) {
        case .to(let id):
            focus.focus(id)
            return true
        case .stay: return false
        case nil: return nil
        }
    }

    /// Another list: the focus goes along into it where it was in the grid. The tools and a layer keep theirs.
    func turned() {
        guard opened, sheet == nil, info == nil, state.zone == .grid || state.zone == .message else { return }
        focus.focus(games.isEmpty ? message : cover(0))
        // The focus may keep its game, whose row is another one now
        if follows, let index = index(of: state.focused) { scroll.rest(at: layout.rest(index / layout.columns, scroll.resting, games.count), glides: false) }
    }

    // MARK: The ways to play

    @ObservationIgnored var memory = CloudWayMemory()
    var account: XboxAccountState { world.source.account }

    /// The ways to play `game` now, or nil without a console.
    func ways(_ game: CloudGame, _ verdict: CloudStart) -> [CloudWay]? {
        let kept = world.source.kept
        if kept.isEmpty { return nil }
        return CloudWay.of(game, verdict, xboxEntries(kept, listed: account.listed, unreachable: account.unreachable), account, world.consoleGames.installed)
    }

    /// The way the page or the card of `game` begins on; asks the consoles what they have.
    func firstWay(_ game: CloudGame) -> String? {
        world.consoleGames.look(world.source.kept.map(\.id))
        return ways(game, CloudStart.of(game, library.state, nil)).map { CloudWay.first($0) { memory.last(game, $0) }.id }
    }

    /// Plays `game` on a console.
    func play(_ game: CloudGame, on console: XboxEntry) { XboxHandOver.startOnConsole(console, game, world, launcher, actions) }

    // MARK: What the player does

    func start(_ game: CloudGame, _ item: AnyHashable?) {
        guard sheet == nil else { return }
        let from = item.flatMap(focus.frameNow)
        show(XboxCloudSheet(.start(game: game, from: from), focus: firstWay(game).map(XboxCloudSheetIDs.way) ?? XboxCloudSheetIDs.start))
        if let from, from.width < from.height, glides { state.lent = game.id }
    }

    func openFilter() {
        guard sheet == nil else { return }
        show(XboxCloudSheet(.filter, focus: XboxCloudSheetIDs.scope(state.filter.everything)))
    }

    private func show(_ next: XboxCloudSheet) {
        feedback?.play(.open)
        actions.navigator.armInputGate()
        sheet = next
        Task {
            // The first frame has the cover where it was pressed
            try? await Task.sleep(for: .milliseconds(16))
            next.shown = true
        }
    }

    func closeSheet(_ cue: Cue? = .back) {
        guard let sheet, sheet.shown else { return }
        if let cue { feedback?.play(cue) }
        sheet.shown = false
        Task {
            try? await Task.sleep(for: .milliseconds(glides ? XboxCloudSheet.leaves : 0))
            guard self.sheet === sheet else { return }
            self.sheet = nil
            state.lent = nil
            if info == nil {
                // What the filter left may no longer hold the focused cover
                if sheet.isFilter { turned() }
                if focus.focused.flatMap(focus.frameNow) == nil { focus.focus(landing) }
            }
        }
    }

    /// The search from the filter's title line: a controller's way to it.
    func searchFromFilter() {
        guard let sheet, sheet.shown else { return }
        closeSheet(nil)
        openSearch()
    }

    func clearFilter() {
        guard state.filter != state.filter.cleared() else { return }
        feedback?.play(.select)
        state.filter { $0 = $0.cleared() }
    }

    func openInfo(_ game: CloudGame, _ item: AnyHashable?) {
        guard info == nil, sheet == nil else { return }
        feedback?.play(.open)
        let from = item.flatMap(focus.frameNow)
        state.info = game
        info = XboxCloudInfoSession(game, from: glides ? from : nil, instant: false, begins: firstWay(game))
        if let from, from.width < from.height, glides { state.lent = game.id }
    }

    func closeInfo() {
        guard let info, info.page.phase != .closing else { return }
        feedback?.play(.back)
        Task {
            await info.close(reduced: !glides)
            guard self.info === info else { return }
            self.info = nil
            state.info = nil
            state.lent = nil
            if focus.focused.flatMap(focus.frameNow) == nil { focus.focus(landing) }
        }
    }

    func similar(_ game: CloudGame) {
        state.zone = .grid
        state.look(for: nil)
        state.filter { $0 = CloudFilter(everything: $0.everything, genres: Set(game.categories.prefix(1)), sort: $0.sort) }
        turned()
    }

    func pick(_ shelf: CloudShelf) {
        let tabs = state.catalog.shelves(everything: state.filter.everything), from = tabs.firstIndex(of: state.filter.shelf) ?? 0
        guard shelf != state.filter.shelf else { return }
        let keep = scroll.y >= layout.fold - 1 ? layout.fold : 0
        state.focused = nil
        state.filter(travel: (tabs.firstIndex(of: shelf) ?? 0) > from ? 1 : -1, scroll: keep) { $0.shelf = shelf }
        turned()
    }

    func turnShelf(_ step: Int) {
        guard !searching, let shelf = state.shelf(step) else { return }
        feedback?.play(.tab)
        pick(shelf)
    }

    /// More covers a row (+1) or fewer (−1): L2 and R2, and two fingers.
    func resize(_ step: Int) {
        let to = min(max(layout.columns + step, layout.choices.lowerBound), layout.choices.upperBound)
        guard to != layout.columns, !searching else { return }
        feedback?.play(.tab)
        setColumns(to)
        actions.toasts.show(L("xbox_cloud_columns_tip", to), icon: Symbols.gridView)
    }

    /// Another number of covers a row: the grid zooms to it as one sheet round the focused cover, which stays in view, and a page whose tabs stand stays so.
    func setColumns(_ to: Int) {
        guard to != layout.columns else { return }
        let old = layout, new = XboxCloudLayout(stage, hasRecent: !recentGames.isEmpty, columns: to, bare: split), from = scroll.y, count = games.count
        let focused = state.zone == .grid ? index(of: state.focused) : nil
        let y = focused.map { new.rest($0 / new.columns, from, count) } ?? (from >= old.fold ? min(max(from, new.fold), max(new.end(count), new.fold)) : from)
        // A press during the change goes on from what is seen: while that is still the sheet before, the one in between was never really there
        let out = left.map { Sheet(number: $0.number, layout: $0.layout, covers: $0.covers, shift: $0.shift + y - from) } ?? Sheet(number: state.sheet, layout: old, covers: scroll.covers, shift: y - from)
        left = out
        // The middle of the focused cover, or of the grid's upper edge, in the sheet itself
        let page = stage.height + new.end(count)
        func pivot(_ layout: XboxCloudLayout, _ shift: Double) -> UnitPoint {
            guard let focused else { return UnitPoint(x: 0.5, y: max(layout.pinnedY + y - shift, layout.gridY) / page) }
            let at = layout.place(focused)
            return UnitPoint(x: (at.x + layout.coverWidth / 2) / stage.width, y: (at.y + layout.coverHeight / 2) / page)
        }
        zoom = glides ? SheetZoom(ratio: new.coverWidth / out.layout.coverWidth, leaves: pivot(out.layout, out.shift), comes: pivot(new, 0)) : nil
        layout = new
        scroll.configure(new, stage: stage, count: count)
        // No jump before all of this is changed: its transaction draws what has changed so far, and that would be two sheets of one number
        scroll.stand(at: y)
        jumps = true
        state.setColumns(XboxCloudLayout.kind(stage), to)
        leaving?.cancel()
        leaving = Task {
            try? await Task.sleep(for: .milliseconds(Motion.infoOut))
            if !Task.isCancelled { left = nil }
        }
    }

    func openSearch() {
        feedback?.play(.open)
        state.zone = .search
        state.look(for: "")
        focus.focus(XboxCloudIDs.field)
    }

    func closeSearch() {
        feedback?.play(.back)
        state.zone = .grid
        state.look(for: nil)
        state.focused = state.focused ?? games.first?.id
        focus.focus(cover(0))
    }

    /// Asks the service what a start of `game` means now.
    func ask(_ game: CloudGame, _ sheet: XboxCloudSheet) {
        guard game.playable else { return }
        sheet.tell(nil, game, library.state)
        sheet.asking = Task {
            let answer = await CloudAnswer.of(library, game) { sheet.tell($0, game, library.state) }
            sheet.tell(answer, game, library.state)
            return answer
        }
    }

    /// A row of the start card was pressed.
    func take(_ way: CloudWay, _ game: CloudGame) {
        guard let sheet, sheet.shown, !sheet.busy else { return }
        if let console = way.console {
            memory.use(game, way)
            closeSheet(nil)
            return play(game, on: console)
        }
        guard sheet.settled else { return }
        if CloudStart.of(game, library.state, sheet.answer) == .offline { return ask(game, sheet) }
        memory.use(game, way)
        play(game)
    }

    /// Starts `game` once the service said what runs; what it says then and the player did not see yet, he sees first.
    func play(_ game: CloudGame) {
        guard let sheet, sheet.shown, !sheet.busy, sheet.settled else { return }
        sheet.busy = true
        Task {
            defer { sheet.busy = false }
            let seen = CloudStart.of(game, library.state, sheet.answer)
            if sheet.answer?.asking != false { _ = await sheet.asking?.value }
            let verdict = CloudStart.of(game, library.state, sheet.answer)
            guard verdict.starts, verdict != .other || seen == .other else { return }
            let ended = verdict == .other ? await library.endRunning() : true
            // Closed meanwhile: he does not want it any more
            guard self.sheet === sheet, sheet.shown else { return }
            guard ended else {
                actions.toasts.show(L("xbox_cloud_other_failed"), icon: Symbols.error)
                return
            }
            closeSheet(nil)
            XboxHandOver.start(game, world, launcher, actions)
        }
    }

    // MARK: Commands

    /// B from deep in the covers goes up to the box first.
    var inRows: Bool { state.zone == .grid && !inBar && (scroll.deep || (index(of: state.focused) ?? 0) >= layout.columns) }

    private func up() {
        feedback?.play(.back)
        scroll.rest(at: 0, glides: glides)
        if !recentGames.isEmpty {
            state.recent = 0
            focus.focus(XboxCloudIDs.recent(recentGames[0].id))
        } else {
            state.focused = games.first?.id
            focus.focus(first(0))
        }
    }

    /// Whether the page took `command`.
    func capture(_ command: MenuCommand) -> Bool {
        if let sheet { return capture(command, sheet) }
        if let info { return capture(command, info) }
        let navigator = actions.navigator
        note(navigator.commandRepeat)
        switch command {
        case .back:
            if searching { closeSearch() }
            else if inBar || navigator.commandFromArrow { return false }
            else if state.zone == .bar, !games.isEmpty { feedback?.play(.back); focus.focus(first(0)) }
            else if inRows { up() }
            else { return false }
        case .options:
            // X, and any other way to the options of what has none
            guard navigator.commandFromX || !focus.focusedHasMenu else { return false }
            if searching, state.zone != .grid || games.isEmpty { return true }
            if !inBar, state.zone == .grid || state.zone == .box, let current { openInfo(current, focus.focused) } else if !skips { openSearch() }
        case .toastAction:
            guard !searching, actions.toasts.current?.action == nil else { return false }
            openFilter()
        case .previousTab: turnShelf(-1)
        case .nextTab: turnShelf(1)
        case .previousSubTab: resize(1)
        case .nextSubTab: resize(-1)
        default: return false
        }
        return true
    }

    private func capture(_ command: MenuCommand, _ sheet: XboxCloudSheet) -> Bool {
        guard sheet.shown else { return true }
        switch command {
        case .back: closeSheet()
        case .toastAction where sheet.isFilter: closeSheet()
        case .options where sheet.isFilter: clearFilter()
        case .accept, .up, .down, .left, .right: hand(command, sheet.focus)
        default: break
        }
        return true
    }

    private func capture(_ command: MenuCommand, _ info: XboxCloudInfoSession) -> Bool {
        let page = info.page
        guard page.phase != .closing else { return true }
        if let index = page.viewer {
            OverviewViewer.handle(command, session: page, media: page.viewerMedia)
            if page.viewer != index { feedback?.play(.move) }
            return true
        }
        switch command {
        case .back: closeInfo()
        case .accept, .up, .down, .left, .right: hand(command, page.focus)
        default: break
        }
        return true
    }

    private func hand(_ command: MenuCommand, _ focus: FocusModel) {
        if command == .accept {
            guard !actions.navigator.swallowsAccept() else { return }
            if let feedback { feedback.activate(focus.acceptCue) { focus.handle(.accept) } } else { focus.handle(.accept) }
        } else if focus.handle(command) {
            feedback?.play(.move)
        }
    }

    private func note(_ repeats: Int) {
        held = repeats
        letGo?.cancel()
        guard repeats > 0 else { return }
        letGo = Task {
            try? await Task.sleep(for: .milliseconds(320))
            if !Task.isCancelled { held = 0 }
        }
    }

    /// The first letter of the focused name, while a held key runs through the names.
    var letter: String? {
        guard held > 6, state.zone == .grid, state.filter.sort == .name, let current else { return nil }
        return CloudCatalog.withoutArticle(current.name).first.map { $0.uppercased() }
    }

    func menu(_ game: CloudGame, _ item: String) -> ContextMenu {
        var items = [
            MenuItem(icon: Symbols.playArrow, label: L("xbox_cloud_start")) { [weak self] in self?.start(game, item) },
            MenuItem(icon: Symbols.info, label: L("overview_game_info")) { [weak self] in self?.openInfo(game, item) },
        ]
        if !game.categories.isEmpty { items.append(MenuItem(icon: Symbols.genreUnknown, label: L("xbox_cloud_similar")) { [weak self] in self?.similar(game) }) }
        items.append(MenuItem(icon: Symbols.settings, label: L("xbox_settings_title")) { [actions] in go { actions.navigator.push(.xboxSettings, focus: XboxSettings.firstRow) } })
        return ContextMenu(title: game.name, items: items)
    }

    func leave() { state.scrolled = scroll.y }
}
#endif
