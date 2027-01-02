import DelosData
import DelosInput
import Foundation
import Observation

/// What a settings search looks through, made off the main thread (``SettingsSearchModel``): the row each result shows, the texts it
/// is found by, folded once and not at every letter, and the widest result as drawn.
struct SettingsSearchIndex: Sendable {
    /// A row with the name of its tab (the PlayStation settings' own tabs, `SettingsSearchEntry.place`).
    struct Placed: Equatable, Sendable {
        let row: SettingRow
        let place: String
    }

    /// The type sizes a result is drawn in, points: its name and its place.
    struct Sizes: Equatable, Sendable {
        let name: Double
        let place: Double
    }

    /// The results' rows, in the order of the rows they stand for: an action row with the setting's id, icon and name and, under it,
    /// where the setting is.
    let rows: [SettingRow]
    /// The widest name (28 px SemiBold) or place (21 px), points.
    let widest: Double
    private let texts: [SettingsSearchText.Folded]

    init(_ placed: [Placed], language: String = SettingsSearch.language, sizes: Sizes? = nil) {
        rows = placed.map { item in
            SettingRow(id: item.row.id, tab: item.row.tab, section: item.row.section, icon: item.row.icon, label: item.row.label,
                       value: .action(label: nil), help: "", note: SettingsPageText.joined([item.place, item.row.section]), scopes: item.row.scopes)
        }
        texts = placed.map { SettingsSearch.folded($0.row, place: $0.place, language: language) }
        guard let sizes else { widest = 0; return }
        let name = DelosFonts.figtreeFont(sizes.name, weight: 600), place = DelosFonts.figtreeFont(sizes.place, weight: 400)
        widest = rows.map { Double(max(DelosFonts.width($0.label, name), DelosFonts.width($0.note ?? "", place))) }.max() ?? 0
    }

    /// The rows whose texts contain every word of [query], in any order and case (`searchSettings`).
    func results(_ query: String) -> [SettingRow] {
        let words = query.lowercased().split(whereSeparator: \.isWhitespace).map { SettingsSearchText.Word(String($0)) }
        if words.isEmpty { return rows }
        return rows.indices.compactMap { index in words.allSatisfy(texts[index].contains) ? rows[index] : nil }
    }
}

/// Where the rows a search looks through come from.
enum SettingsSearchSource: Equatable, Sendable {
    /// Settings: every tab's rows are made with the index.
    case settings(SettingsRowSource)
    /// The PlayStation settings: rows made by their screen.
    case rows([SettingsSearchIndex.Placed])

    fileprivate func placed() -> [SettingsSearchIndex.Placed] {
        switch self {
        case .settings(let source): source.allRows().map { .init(row: $0, place: $0.tab.label) }
        case .rows(let rows): rows
        }
    }
}

/// Which elements of the search's views exist. They are made a few in each frame the display shows, unseen: the keys in reading order, the
/// actions beside or under them, the results from the first. All of them in one turn of the main thread held an iPhone 14 Pro Max for 110 ms.
@MainActor
final class SettingsSearchBuild {
    /// The keys made in one step: each is a focus item with its glass.
    static let keysAtOnce = 2

    @MainActor @Observable
    fileprivate final class Part {
        var built = false
    }

    private let keys: [Part]
    private let actions = Part()
    private let results: Results
    /// The results in view and the ones made ahead of a step, as the list has them (``SettingsSearchResults``).
    var inView = 0, ahead = 0
    /// The steps taken.
    private var step = 0

    @MainActor @Observable
    fileprivate final class Results {
        var count = 0
    }

    init(keys: Int) {
        self.keys = (0..<(keys + Self.keysAtOnce - 1) / Self.keysAtOnce).map { _ in Part() }
        results = Results()
    }

    func hasKey(_ index: Int) -> Bool { keys[index / Self.keysAtOnce].built }
    var hasActions: Bool { actions.built }
    /// How many results may exist; all those the list wants once it is ``done``.
    var rows: Int { results.count }

    /// Everything in view is there: the search can be shown.
    private(set) var ready = false
    private(set) var done = false

    /// The next elements; [found]: how many results there are.
    func advance(found: Int) {
        guard !done else { return }
        if step < keys.count {
            keys[step].built = true
        } else if step == keys.count {
            actions.built = true
        } else {
            results.count += 1
        }
        step += 1
        guard step > keys.count else { return }
        ready = results.count >= min(inView, found) && step > keys.count + 1
        if results.count >= min(inView + ahead, found), ready {
            results.count = .max
            done = true
        }
    }

    func finish() {
        while !done { advance(found: 0) }
    }
}

/// A settings search: its query, its index and what it found. The index is made off the main thread, ahead of the first opening while
/// the settings rest (``prepare(_:urgent:)``): making every tab's rows and texts, measuring them and drawing all results at once
/// blocked an Apple TV 4K (2nd generation) for 1.4 s when the search opened (DELOS-apple#93).
@MainActor @Observable
final class SettingsSearchModel {
    /// The focus of the search, the same at every opening: its views stay.
    let focus = {
        let focus = FocusModel(initial: AnyHashable(SettingsSearchView.initialFocus))
        focus.fillsScreen = true
        focus.parked = true
        return focus
    }()
    /// What a press on a result does: the screen's handler of its latest drawing.
    let action = SettingsResultAction()
    /// The commands are the search's.
    private(set) var isOpen = false
    /// The search is on screen: as soon as it is open and everything in view is made (``SettingsSearchBuild/ready``).
    private(set) var shown = false
    /// What of its views exists; nil: there are none. They are made ahead while the settings rest and stay until the screen goes, so that
    /// opening and closing only shows and hides them.
    private(set) var build: SettingsSearchBuild?
    /// Counts the times the views go back to their start.
    private(set) var starts = 0
    /// It was open since it last went back to its start.
    @ObservationIgnored private var used = false
    @ObservationIgnored private var stage: Stage?
    /// The commands that came before the search was shown: some of what they lead to was not made yet.
    @ObservationIgnored private var waiting: [MenuCommand] = []
    @ObservationIgnored private var lastMove = ContinuousClock.now
    @ObservationIgnored private let display = DisplayFrames()
    /// Which ``makeViews()`` is the last one: a cancelled one ends after the next has begun.
    @ObservationIgnored private var turn = 0

    /// What an index is made from; equal ones make the same index.
    struct Key: Equatable, Sendable {
        let source: SettingsSearchSource
        let sizes: SettingsSearchIndex.Sizes?
    }

    /// What is looked for, ``SettingsSearch/maxLength`` characters at most (a hardware keyboard types past the picker's limit).
    var query = "" {
        didSet {
            if query.count > SettingsSearch.maxLength { query = String(query.prefix(SettingsSearch.maxLength)) } else if query != oldValue { find() }
        }
    }
    /// Nil until the first index is made. A new one takes the place of the old when it is ready.
    private(set) var index: SettingsSearchIndex?
    /// The results of ``query``; written only when they change, so a letter that changes nothing redraws nothing.
    private(set) var found: [SettingRow] = []

    @ObservationIgnored private var prepared: Key?
    @ObservationIgnored private var making: (key: Key, task: Task<SettingsSearchIndex, Never>)?

    /// How long the settings rest before their index is made ahead: past the screen's entrance and a run of steps.
    static let rest = Duration.milliseconds(700)

    func open() {
        if used { start() }
        used = true
        if build == nil { build = SettingsSearchBuild(keys: SettingsSearchView.letters.count) }
        #if os(macOS)
        // A Mac makes what is missing at once (``PacedRows``)
        build?.finish()
        #endif
        isOpen = true
        if build?.ready == true { show() }
    }

    private func show() {
        shown = true
        // tvOS: the system's focus first lands on any of the items that can take it now
        focus.parked = false
    }

    func close() {
        isOpen = false
        shown = false
        focus.parked = true
        waiting = []
        if let stage, !Self.keepsViews(stage) { build = nil }
    }

    func wait(_ command: MenuCommand) { waiting.append(command) }

    func takeWaiting() -> [MenuCommand] {
        defer { waiting = [] }
        return waiting
    }

    /// The views as a new search would begin.
    private func start() {
        used = false
        clear()
        focus.focus(AnyHashable(SettingsSearchView.initialFocus))
        starts += 1
    }

    /// iPhone Duo's poses would take unseen views along on their ways (``DuoTravelScene/shell``): there they are made for each opening.
    static func keepsViews(_ stage: Stage) -> Bool { stage.duo == nil }

    /// The focus of the settings moved: nothing is made ahead while the player is on the way.
    func settingsMoved() { lastMove = .now }

    /// Keeps the index of [key] and the views on [stage] ready: at once when the search is open, else once the settings have rested.
    func keepReady(_ key: Key, on stage: Stage) async {
        // Unseen views are not laid out again at every step of a window's new size
        if self.stage != stage, !isOpen { build = nil }
        self.stage = stage
        let urgent = isOpen
        if !urgent {
            try? await Task.sleep(for: Self.rest)
            guard !Task.isCancelled else { return }
            if used { start() }
        }
        await prepare(key, urgent: urgent)
        guard !Task.isCancelled, urgent || Self.keepsViews(stage) else { return }
        await makeViews()
    }

    private func makeViews() async {
        let build = build ?? SettingsSearchBuild(keys: SettingsSearchView.letters.count)
        if self.build == nil { self.build = build }
        guard !build.done else { return }
        turn += 1
        let mine = turn
        guard let frames = display.frames() else {
            build.finish()
            if isOpen { show() }
            return
        }
        // A 60 Hz display has twice the time in each frame
        let steps = AmbientSchedule.displayRefresh > 60 ? 1 : 2
        for await _ in frames {
            guard !Task.isCancelled, mine == turn else { break }
            if !isOpen, moving { continue }
            for _ in 0..<(isOpen ? steps : 1) { build.advance(found: found.count) }
            if isOpen, build.ready, !shown { show() }
            if build.done { break }
        }
        if mine == turn { display.stop() }
    }

    /// The player moves in the settings: with the controller, or a finger scrolls them.
    private var moving: Bool {
        #if os(macOS)
        let tracking = RunLoop.Mode.eventTracking
        #else
        let tracking = RunLoop.Mode.tracking
        #endif
        return ContinuousClock.now - lastMove < Self.rest || RunLoop.main.currentMode == tracking
    }

    /// Makes the index of [key] unless it is there already; [urgent]: the search is open.
    func prepare(_ key: Key, urgent: Bool) async {
        guard prepared != key else { return }
        let task: Task<SettingsSearchIndex, Never>
        if let making, making.key == key {
            task = making.task
        } else {
            task = Task.detached(priority: urgent ? .userInitiated : .utility) { SettingsSearchIndex(key.source.placed(), sizes: key.sizes) }
            making = (key, task)
        }
        let index = await task.value
        // Another index was asked for meanwhile
        guard making?.key == key else { return }
        making = nil
        prepared = key
        self.index = index
        find()
    }

    private func find() {
        BodyCount.note("searched")
        let next = index?.results(query) ?? []
        if next != found { found = next }
    }

    // MARK: The letter picker

    func type(_ text: String) { query += text.lowercased() }
    func delete() { query = String(query.dropLast()) }
    func clear() { query = "" }
}
