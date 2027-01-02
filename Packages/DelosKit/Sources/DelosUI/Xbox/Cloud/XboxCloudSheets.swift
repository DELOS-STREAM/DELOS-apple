#if DELOS_XBOX_CLOUD
import DelosInput
import DelosXbox
import Observation
import SwiftUI

/// A layer over the cloud's page (`XboxCloudSheets.kt`): the filter from the right, or the start card in the middle. It has every command while it is open.
@MainActor @Observable final class XboxCloudSheet: Identifiable {
    enum Kind {
        case filter
        /// The start of `game`, whose pressed cover flies from `from` (global points) into the card.
        case start(game: CloudGame, from: CGRect?)
    }

    let kind: Kind
    let focus: FocusModel
    /// It is on the screen, or comes; false: on its way out.
    var shown = false
    /// What the service says of a start now; nil while it is asked.
    var answer: CloudAnswer?
    /// What its button does now, and since when it does something else than play: a press meant for "Play" must neither end another device's game nor lead
    /// elsewhere, when the answer comes under the thumb.
    @ObservationIgnored private var verdict = CloudStart.unknown
    @ObservationIgnored private var turnedAt: ContinuousClock.Instant?
    /// So long the button takes no press after that change.
    static let settles = Duration.milliseconds(700)
    /// The clock of that; a test sets its own.
    @ObservationIgnored var now: () -> ContinuousClock.Instant = { .now }
    @ObservationIgnored var asking: Task<CloudAnswer, Never>?
    /// The service is asked, or another game is being closed, before the start.
    var busy = false

    init(_ kind: Kind, focus first: String) {
        self.kind = kind
        focus = FocusModel(initial: first)
    }

    var isFilter: Bool { if case .filter = kind { true } else { false } }

    /// The service says `answer` of a start of `game`.
    func tell(_ answer: CloudAnswer?, _ game: CloudGame, _ library: CloudLibrary) {
        self.answer = answer
        turns(to: CloudStart.of(game, library, answer))
    }

    /// The card says `verdict` now, by an answer or as the plan's hours ran out.
    func turns(to verdict: CloudStart) {
        guard verdict != self.verdict else { return }
        self.verdict = verdict
        turnedAt = verdict.starts && verdict != .other ? nil : now()
    }

    /// The button takes a press: it plays, or has said for a while what it does instead.
    var settled: Bool { turnedAt.map { now() - $0 >= Self.settles } ?? true }

    /// How long it leaves, milliseconds.
    static let leaves = 240
}

/// The focus ids of the layers.
enum XboxCloudSheetIDs {
    static let clear = "cloud-filter-clear", search = "cloud-filter-search", start = "cloud-start", back = "cloud-start-back"
    static func way(_ id: String) -> String { "cloud-way-\(id)" }
    static func scope(_ all: Bool) -> String { "cloud-filter-scope-\(all ? "all" : "mine")" }
}

extension View {
    /// Draws the cover on its way between `from` (global points, a cover or a wide card) and its own place (`cloudFlight`), `landed` there. A wide card
    /// shows another picture: the cover grows out of its middle and fades in, never stretched.
    func cloudFlight(from: CGRect?, landed: Bool) -> some View {
        visualEffect { content, proxy in
            let to = proxy.frame(in: .global)
            guard let from, to.height > 0 else { return content.scaleEffect(1, anchor: .topLeading).offset(.zero).opacity(1) }
            let scale = landed ? 1 : from.height / to.height
            return content.scaleEffect(scale, anchor: .topLeading)
                .offset(landed ? .zero : CGSize(width: from.minX + (from.width - to.width * scale) / 2 - to.minX, height: from.minY - to.minY))
                .opacity(landed || from.width <= from.height ? 1 : 0)
        }
    }
}

/// A panel over the scrim: there is nothing behind it for glass to blur, so it is its tint, dense enough to read on (`layerPanel`).
private struct CloudLayerPanel: View {
    @Environment(\.delosColors) private var colors
    @Environment(\.stage) private var stage

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: stage.px(40), style: .continuous)
        ZStack {
            shape.fill(colors.bg.color)
            shape.fill(colors.surface3.color)
            shape.strokeBorder(colors.line.color, lineWidth: stage.px(1))
        }
        .contentShape(shape)
        .onTapGesture {}
    }
}

// MARK: The filter

struct CloudFilterSheet: View {
    let state: XboxCloudState
    let sheet: XboxCloudSheet
    let layout: XboxCloudLayout
    let onColumns: @MainActor (Int) -> Void
    let onClear: @MainActor () -> Void
    let onSearch: @MainActor () -> Void
    @Environment(\.delosColors) private var colors
    @Environment(\.stage) private var stage

    var body: some View {
        let filter = state.filter, count = state.page.games.count
        let top = (stage.compact ? 24.0 : 40) + stage.safe.top, foot = stage.duo == nil || ControllerGlyphs.shared.kind != .touch ? ScreenInsets.footerContent(.hintBar, safeBottom: stage.safe.bottom) : stage.safe.bottom
        let width = min(layout.flat ? 760 : 690, XboxCloudLayout(stage, hasRecent: false).width)
        VStack(alignment: .leading, spacing: stage.px(14)) {
            HStack(spacing: 0) {
                Text(L("shell_hint_filter")).font(DelosFonts.unbounded(stage.tpx(38), .semibold)).foregroundStyle(colors.text.color).lineLimit(1).fixedSize()
                // It takes no height: the questions start where they would without it
                FocusItem(id: XboxCloudSheetIDs.search, model: sheet.focus, clickCue: nil, action: onSearch) {
                    CloudTool(icon: Symbols.search, label: L("shell_hint_search"), words: searchWords(width - 2 * Self.side), focused: $0)
                }
                .padding(.leading, stage.px(Self.searchAir))
                .frame(height: 0)
                Spacer(minLength: stage.px(Self.searchAir))
                Text(XP("xbox_cloud_games", count, groupedNumber(count))).font(DelosFonts.figtree(stage.tpx(24), .semibold))
                    .foregroundStyle((filter.count > 0 ? colors.accentText : colors.text2).color).lineLimit(1).fixedSize()
            }
            FocusScroll(axis: .vertical, fades: FadeEdges(46), outset: 60, dissolves: .items) {
                ChipGlideHost {
                    CloudFilterQuestions(state: state, sheet: sheet, layout: layout, onColumns: onColumns)
                    .padding(stage.px(12))
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
            }
            .padding(.horizontal, -stage.px(12))
            let changed = !filter.plain || filter.everything
            Group {
                if changed {
                    FocusItem(id: XboxCloudSheetIDs.clear, model: sheet.focus, clickCue: nil, action: onClear) { clear(focused: $0) }
                } else {
                    clear(focused: false).opacity(0.4)
                }
            }
        }
        .padding(EdgeInsets(top: stage.px(32), leading: stage.px(Self.side), bottom: stage.px(38), trailing: stage.px(Self.side)))
        .frame(width: stage.px(width), height: stage.px(stage.height - top - foot - 20))
        .background { CloudLayerPanel() }
        .padding(.top, stage.px(top))
        .padding(.trailing, stage.px(28 + stage.safe.trailing))
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topTrailing)
        // A chip that went with a change (a genre without games) leaves the focus on what is left
        .onChange(of: changedID) { _, gone in if gone { sheet.focus.focus(XboxCloudSheetIDs.scope(state.filter.everything)) } }
    }

    /// "Clear filters" had the focus and has nothing more to clear.
    private var changedID: Bool { state.filter.plain && !state.filter.everything && sheet.focus.isFocused(AnyHashable(XboxCloudSheetIDs.clear)) }

    private static let side = 38.0
    /// Beside the search button: the focus air from its ring, at its usual width.
    private static let searchAir = (FocusSpacing.air + FocusSpacing.reach(size: 190, scale: FocusSpacing.pillScale, outset: 3, ring: 4, ringScales: true)).rounded(.up)

    /// Whether the search button has its word beside it, by the largest number there can be, so a choice does not change it.
    private func searchWords(_ room: Double) -> Bool {
        let whole = state.catalog.library.games.count
        func width(_ text: String) -> Double { Double(DelosFonts.width(text, DelosFonts.figtreeFont(stage.tpx(24), weight: 600))) / stage.scale }
        let title = Double(DelosFonts.width(L("shell_hint_filter"), DelosFonts.unboundedFont(stage.tpx(38), weight: 600))) / stage.scale
        return title + width(L("shell_hint_search")) + width(XP("xbox_cloud_games", whole, groupedNumber(whole))) + 2 * 24 + 30 + 12 + 2 * Self.searchAir <= room
    }

    private func clear(focused: Bool) -> some View {
        PillButton(label: L("xbox_cloud_clear"), icon: Symbols.refresh, focused: focused, glyph: ControllerGlyphs.shared.kind == .controller ? .west : nil, compact: true)
    }
}

/// The filter's questions with their chips, a view of its own: while the chips are made (``make(_:)``), the sheet around them is not drawn again.
private struct CloudFilterQuestions: View {
    let state: XboxCloudState
    let sheet: XboxCloudSheet
    let layout: XboxCloudLayout
    let onColumns: @MainActor (Int) -> Void
    @Environment(\.delosColors) private var colors
    @Environment(\.stage) private var stage
    /// How many chips are made (``make(_:)``): with the sheet come those of the first question, one of which has the focus.
    @State private var made = Self.atOnce
    private static let batch = 3
    private static let atOnce: Int = {
        #if os(macOS)
        .max
        #else
        2
        #endif
    }()

    /// From a chip to the row under it and to its heading: the focus air beside the focused one.
    private static let gap = (FocusSpacing.air + GlideLook.chip.reach(width: 60)).rounded(.up)

    var body: some View {
        let questions = questions, starts = questions.reduce(into: [0]) { $0.append($0.last! + $1.answers.count) }
        VStack(alignment: .leading, spacing: stage.px(36)) {
            ForEach(Array(zip(questions, starts)), id: \.0.title) { question, start in
                if start < made { group(question, answers: question.answers.prefix(made - start)) }
            }
        }
        .task { await make(starts.last!) }
    }

    /// A question and its answers; `count`: the games an answer would leave.
    private struct Question {
        let icon: String, title: String
        let answers: [Answer]
    }

    private struct Answer: Identifiable {
        let id: String, label: String
        let on: Bool
        var count: Int?
        let choose: @MainActor () -> Void
    }

    private var questions: [Question] {
        let filter = state.filter, (counts, genres) = state.answers
        func answer(_ id: String, _ label: String, _ on: Bool, count: Int?, _ change: @escaping (inout CloudFilter) -> Void) -> Answer {
            Answer(id: id, label: label, on: on, count: count) { state.filter(change) }
        }
        var all = [Question(icon: Symbols.cloud, title: "xbox_cloud_filter_scope", answers: [
            answer(XboxCloudSheetIDs.scope(false), L("xbox_cloud_scope_mine"), !filter.everything, count: counts.mine) { $0.everything = false },
            answer(XboxCloudSheetIDs.scope(true), L("xbox_cloud_scope_all"), filter.everything, count: counts.everything) { $0.everything = true },
        ])]
        let shelves = state.catalog.shelves(everything: filter.everything)
        if shelves.count > 1 {
            all.append(Question(icon: Symbols.sparkle, title: "xbox_cloud_filter_shelf", answers: shelves.map { shelf in
                answer("cloud-filter-shelf-\(shelf)", shelf.label, shelf == filter.shelf, count: counts.shelves[shelf]) { $0.shelf = $0.shelf == shelf ? .all : shelf }
            }))
        }
        if !genres.isEmpty {
            all.append(Question(icon: Symbols.genreUnknown, title: "xbox_cloud_filter_genre", answers: genres.map { genre in
                answer("cloud-filter-genre-\(genre.name)", genre.name, filter.genres.contains(genre.name), count: genre.count) { $0.genres.formSymmetricDifference([genre.name]) }
            }))
        }
        all.append(Question(icon: Symbols.switchAccount, title: "xbox_cloud_filter_players", answers: CloudPlayers.allCases.map { players in
            answer("cloud-filter-players-\(players)", players.label, filter.players.contains(players), count: counts.players[players]) { $0.players.formSymmetricDifference([players]) }
        }))
        all.append(Question(icon: Symbols.touchApp, title: "xbox_cloud_filter_controls", answers: [
            answer("cloud-filter-touch", L("xbox_cloud_touch"), filter.touch, count: counts.touch) { $0.touch.toggle() },
        ]))
        all.append(Question(icon: Symbols.sort, title: "xbox_cloud_filter_sort", answers: CloudSort.allCases.map { sort in
            answer("cloud-filter-sort-\(sort)", sort.label, sort == filter.sort, count: nil) { $0.sort = sort }
        }))
        if layout.choices.count > 1 {
            all.append(Question(icon: Symbols.gridView, title: "xbox_cloud_filter_columns", answers: layout.choices.map { n in
                Answer(id: "cloud-filter-columns-\(n)", label: "\(n)", on: n == layout.columns) { onColumns(n) }
            }))
        }
        return all
    }

    /// Makes the chips of the questions further down, a few in each frame: all of them in the one the sheet appears in held a phone's screen for it.
    private func make(_ total: Int) async {
        if made < total {
            let display = DisplayFrames()
            defer { display.stop() }
            var frames = display.frames()?.makeAsyncIterator()
            while made < total, frames != nil {
                guard await frames?.next() != nil, !Task.isCancelled else { return }
                made += Self.batch
            }
        }
        made = .max
    }

    private func group(_ question: Question, answers: ArraySlice<Answer>) -> some View {
        VStack(alignment: .leading, spacing: stage.px(Self.gap)) {
            HStack(spacing: stage.px(12)) {
                SymbolView(symbol: question.icon, size: 27, color: colors.accent2Text)
                Text(L(question.title)).font(DelosFonts.figtree(stage.tpx(24), .semibold)).foregroundStyle(colors.text2.color)
            }
            .edgeDissolveItem()
            WrapLayout(spacing: stage.px(GlideLook.chipGap), lineSpacing: stage.px(Self.gap)) {
                ForEach(answers) { answer in
                    FocusItem(id: answer.id, model: sheet.focus, action: answer.choose) { focused in
                        LibraryFilterChip(label: answer.label, selected: answer.on, focused: focused, count: answer.count).fixedSize()
                    }
                }
            }
        }
    }
}

extension CloudPlayers {
    var label: String {
        switch self {
        case .solo: L("xbox_cloud_players_solo")
        case .online: L("xbox_cloud_players_online")
        case .local: L("xbox_cloud_players_local")
        }
    }
}

// MARK: The start

/// The start card (`StartCard`): the pressed cover flies into it; what the start means, and the buttons.
struct CloudStartCard: View {
    let state: XboxCloudState
    let sheet: XboxCloudSheet
    let game: CloudGame
    let from: CGRect?
    /// The ways to play and the account, where there is a choice.
    let ways: (CloudStart) -> [CloudWay]?
    let account: XboxAccountState
    let onWay: @MainActor (CloudWay) -> Void
    let onPlay: @MainActor () -> Void
    let onAsk: @MainActor () -> Void
    let onSimilar: @MainActor () -> Void
    let onConsoles: @MainActor () -> Void
    let onBack: @MainActor () -> Void
    @Environment(\.delosColors) private var colors
    @Environment(\.stage) private var stage
    @Environment(\.reducedMotion) private var reduced

    /// The place of the buttons among what comes in. Apple TV's focus engine passes over what is not seen yet, so there they come with the card.
    private static let buttonsEnter: Int? = {
        #if os(tvOS)
        nil
        #else
        4
        #endif
    }()
    /// A focused button keeps its air to the card's edge.
    private static func pad(_ layout: XboxCloudLayout) -> Double { layout.narrow ? 36 : 40 }
    /// A wait longer than this many minutes is said to come from many players.
    private static let busyFrom = 9

    private func flying(_ cover: Double) -> some View {
        let still = reduced || LightLook.on
        return CloudCoverArt(library: state.library, game: game, width: cover)
            .frame(width: stage.px(cover), height: stage.px(cover * XboxCloudLayout.coverRatio))
            .clipShape(RoundedRectangle(cornerRadius: stage.px(24), style: .continuous))
            .cloudFlight(from: still ? nil : from, landed: sheet.shown)
            .animation(still ? nil : sheet.shown ? .timingCurve(0.3, 1.22, 0.42, 1, duration: 0.46) : .timingCurve(0.25, 0.1, 0.25, 1, duration: 0.23), value: sheet.shown)
    }

    var body: some View {
        let library = state.library.state, verdict = CloudStart.of(game, library, sheet.answer)
        Group {
            if let ways = ways(verdict) {
                CloudWaysCard(sheet: sheet, game: game, ways: ways, texts: ways.map { WayText($0, account, verdict, sheet.answer, library.time) }, account: account,
                              asking: verdict == .unknown && sheet.answer?.asking != false, onWay: onWay, cover: flying)
            } else {
                single(library, verdict)
            }
        }
        .background { CloudLayerPanel().opacity(sheet.shown ? 1 : 0).animation(fade, value: sheet.shown) }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .contentAreaPadding()
        .onChange(of: verdict) { _, now in sheet.turns(to: now) }
        .onAppear(perform: onAsk)
    }

    /// Without a console there is one button.
    private func single(_ library: CloudLibrary, _ verdict: CloudStart) -> some View {
        let layout = XboxCloudLayout(stage, hasRecent: false), stacked = layout.stripRows
        let cover = stacked ? 170.0 : layout.narrow ? 200 : layout.flat ? 210 : 250, pad = stage.px(Self.pad(layout))
        let card = min(layout.narrow ? 900 : 1010, stage.width - (stacked ? 2 * Duo.margin : 80))
        let arrange = stacked ? AnyLayout(VStackLayout(alignment: .leading, spacing: stage.px(24))) : AnyLayout(HStackLayout(spacing: stage.px(layout.narrow ? 30 : 44)))
        return arrange {
            flying(cover)
            VStack(alignment: .leading, spacing: stage.px(16)) {
                Text(game.name).font(DelosFonts.unbounded(stage.tpx(game.name.count > 40 || layout.narrow ? 32 : 42), .semibold)).foregroundStyle(colors.text.color)
                    .lineLimit(3).fixedSize(horizontal: false, vertical: true).staggerEntrance(index: 0, base: Motion.menuDelay)
                verdictLine(verdict).staggerEntrance(index: 1, base: Motion.menuDelay)
                if let note = note(verdict, library.time) {
                    Text(note).font(DelosFonts.figtree(stage.tpx(25))).lineSpacing(stage.tpx(25) * 0.2).foregroundStyle(colors.text2.color)
                        .fixedSize(horizontal: false, vertical: true).staggerEntrance(index: 2, base: Motion.menuDelay)
                }
                if verdict.starts, let time = library.time { hours(time).staggerEntrance(index: 3, base: Motion.menuDelay) }
                buttons(verdict, small: layout.narrow, stacked: stacked, room: card - 2 * Self.pad(layout) - cover - (layout.narrow ? 30 : 44)).padding(.top, stage.px(20)).staggerEntrance(index: Self.buttonsEnter, base: Motion.menuDelay)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .opacity(sheet.shown ? 1 : 0)
            .animation(fade, value: sheet.shown)
        }
        .padding(pad)
        .frame(width: stage.px(card))
    }

    private var fade: Animation? { LightLook.on ? nil : .timingCurve(0.25, 0.1, 0.25, 1, duration: (sheet.shown ? 300 : Motion.exit) / 1000) }

    /// Its line stands there while the service is asked, so the buttons stay where they are.
    private func verdictLine(_ verdict: CloudStart) -> some View {
        HStack(spacing: stage.px(12)) {
            if let title = title(verdict) {
                SymbolView(symbol: verdict.icon, size: 34, color: verdict.warns ? StatusColors.warnText(colors.dark) : colors.accentText)
                Text(title).font(DelosFonts.figtree(stage.tpx(28), .semibold)).foregroundStyle(colors.text.color).lineLimit(2).fixedSize(horizontal: false, vertical: true)
            } else if sheet.answer?.asking != false {
                RingSpinner(size: 30)
            }
        }
        .frame(maxWidth: .infinity, minHeight: stage.px(40), alignment: .leading)
    }

    /// The one session there is plays this very game, on another device.
    private var same: Bool { sheet.answer?.running.map { $0.sessions == 1 && $0.game?.id == game.id } ?? false }

    private func title(_ verdict: CloudStart) -> String? {
        let running = sheet.answer?.running
        return switch verdict {
        case .outside: L("xbox_cloud_outside_title")
        case .noHours: L(state.library.state.time?.resets == .monthly ? "xbox_problem_playtime_title" : "xbox_cloud_hours_none")
        case .offline: L("xbox_sign_in_failed_title")
        case .other: (running?.sessions ?? 0) > 1 ? L("xbox_cloud_other_several") : same ? L("xbox_cloud_same") : running?.game.map { L("xbox_cloud_other", $0.name) } ?? L("xbox_cloud_other_unknown")
        case .wait: sheet.answer?.wait.map { L("xbox_cloud_queue", $0) }
        case .now: L("xbox_cloud_no_wait")
        case .unknown: nil
        }
    }

    private func note(_ verdict: CloudStart, _ time: CloudTime?) -> String? {
        switch verdict {
        case .outside: L("xbox_cloud_outside_text")
        case .noHours: L(time?.resets == .monthly ? "xbox_cloud_none_text" : "xbox_cloud_none_text_unknown")
        case .offline: L("xbox_sign_in_failed")
        case .other: L((sheet.answer?.running?.sessions ?? 0) > 1 ? "xbox_cloud_other_several_text" : same ? "xbox_cloud_same_text" : "xbox_cloud_other_text")
        case .wait: (sheet.answer?.wait ?? 0) > Self.busyFrom ? L("xbox_cloud_wait_text") : nil
        case .now, .unknown: nil
        }
    }

    private func hours(_ time: CloudTime) -> some View {
        let low = !time.unlimited && time.leftMinutes < cloudLowMinutes, ink = low ? StatusColors.warnText(colors.dark) : colors.text2
        return HStack(spacing: stage.px(12)) {
            SymbolView(symbol: Symbols.timer, size: 30, color: ink)
            Text(time.unlimited ? L("xbox_cloud_hours_free") : L(time.resets == .monthly ? "xbox_cloud_hours_left_month" : "xbox_cloud_hours_left", xboxTime(time.leftMinutes)))
                .font(DelosFonts.figtree(stage.tpx(24))).foregroundStyle(ink.color).lineLimit(1)
        }
    }

    private func buttons(_ verdict: CloudStart, small: Bool, stacked: Bool, room: Double) -> some View {
        // Long words in some languages have no room beside each other. Measured, not tried out: two drawings of a button would share one focus
        let font = DelosFonts.figtreeFont(stage.tpx(small ? 24 : 26), weight: 600)
        let labels = [lead(verdict)?.label, L("shell_hint_back")].compactMap(\.self)
        let row = labels.reduce(FocusSpacing.air * Double(labels.count - 1)) { $0 + Double(DelosFonts.width($1, font)) / stage.scale + (small ? 98 : 126) }
        return Group {
            if !stacked, row <= room { FocusRow(gap: FocusSpacing.air, anchor: .start) { choices(verdict, small: small) } }
            else { FocusColumn(gap: FocusSpacing.air, alignment: .leading) { choices(verdict, small: small) } }
        }
    }

    private func lead(_ verdict: CloudStart) -> (label: String, icon: String, run: @MainActor () -> Void)? {
        switch verdict {
        case .outside: game.categories.isEmpty ? nil : (L("xbox_cloud_similar_mine"), Symbols.sportsEsports, onSimilar)
        case .noHours: (L("xbox_problem_playtime_action"), Symbols.consoleXbox, onConsoles)
        case .offline: (L("stream_result_try_again"), Symbols.refresh, onAsk)
        case .other: (L("xbox_cloud_other_go"), Symbols.playArrow, onPlay)
        default: (L("xbox_cloud_start"), Symbols.playArrow, onPlay)
        }
    }

    @ViewBuilder private func choices(_ verdict: CloudStart, small: Bool) -> some View {
        let lead = lead(verdict)
        if let lead {
            FocusItem(id: XboxCloudSheetIDs.start, model: sheet.focus, clickCue: verdict.starts ? nil : .select, action: { if sheet.settled { lead.run() } }) { focused in
                PillButton(label: lead.label, icon: lead.icon, primary: true, focused: focused, compact: small)
                    .overlay(alignment: .trailing) {
                        if sheet.busy { RingSpinner(size: 28, color: colors.onFill).padding(.trailing, stage.px(small ? 12 : 20)) }
                    }
            }
        }
        FocusItem(id: XboxCloudSheetIDs.back, model: sheet.focus, clickCue: nil, action: onBack) { focused in
            PillButton(label: L("shell_hint_back"), icon: Symbols.arrowBack, primary: lead == nil, focused: focused, compact: small)
        }
        // The way back is the only button there is: it has the focus
        .onChange(of: lead == nil, initial: true) { _, alone in
            if alone { sheet.focus.focus(XboxCloudSheetIDs.back) }
        }
    }
}
#endif
