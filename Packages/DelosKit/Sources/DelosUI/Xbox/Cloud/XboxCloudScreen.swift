#if DELOS_XBOX_CLOUD
import DelosData
import DelosInput
import DelosXbox
import SwiftUI

/// What the shell's bars say for the cloud's page now (`XboxCloudBar`).
struct CloudBar: Equatable, Sendable {
    enum Zone: Sendable { case loading, message, game, tools }
    enum Sheet: Sendable { case filter, start }

    var zone = Zone.loading
    var searching = false
    /// B goes up to the page's top first.
    var up = false
    var sheet: Sheet?
    /// A game's own page is open: the bar has no buttons over it.
    var info = false
    /// A starts the game there.
    var starts = false
    /// A opens the page to download the game on the console.
    var downloads = false
    /// There is more than one number of covers a row.
    var sizes = true
    var note: CloudNote?
}

/// The pages of the cloud's library while the app runs: one for each library.
@MainActor enum XboxCloudStates {
    private static var last: XboxCloudState?

    static func of(_ library: any XboxLibrary) -> XboxCloudState {
        // Another account has a page of its own
        if let last, last.library === library, last.catalog.library.games.isEmpty || !library.state.games.isEmpty { return last }
        let state = XboxCloudState(library)
        last = state
        return state
    }
}

/// The cloud's games (owner, 2026-12-28; prototype C; `XboxCloudScreen.kt`): the player's strip, the box with the games played last, the tabs and the grid of
/// covers. Its first opening is ``XboxCloudOpening``. What is on the device shows in the first frame.
struct XboxCloudScreen: View {
    let world: XboxWorld
    let focus: FocusModel
    let actions: ShellActions
    let appearance: Appearance
    @State private var model: XboxCloudModel
    /// What the loader showed last, for its way out over the covers that come.
    @State private var waited: CloudLibrary
    @Environment(\.reducedMotion) private var reduced
    @Environment(\.xboxLauncher) private var launcher
    @Environment(ShellSide.self) private var side: ShellSide?
    @Environment(\.scenePhase) private var scene

    init(world: XboxWorld, focus: FocusModel, actions: ShellActions, appearance: Appearance) {
        (self.world, self.focus, self.actions, self.appearance) = (world, focus, actions, appearance)
        let state = XboxCloudStates.of(world.library)
        _model = State(initialValue: XboxCloudModel(world, state, focus: focus, actions: actions))
        _waited = State(initialValue: world.library.state)
    }

    var body: some View {
        let state = model.state, now = state.library.state
        // The page comes with its list already in order: an empty one would take the focus down to its message
        let ready = !now.games.isEmpty && now.opening == nil && !state.catalog.library.games.isEmpty
        FadeThrough(identity: ready, travel: 0) {
            if ready {
                XboxCloudDashboard(model: model, appearance: appearance).erased()
            } else {
                XboxCloudOpening(library: now.games.isEmpty || now.opening != nil ? now : waited, focus: focus, onRetry: { state.library.refresh() },
                                 onSignIn: { [actions] in go { actions.navigator.push(.xbox(.notice(.cloud))) } }, onBack: { [actions] in go { actions.navigator.back() } })
            }
        }
        .onChange(of: now) { _, now in if !ready { waited = now } }
        .task(id: now) { if !ready { await state.take(now) { true } } }
        .task(id: scene == .background) {
            guard scene != .background else { return }
            state.library.shown()
            // What a check changed settles while nobody looks
            if model.info == nil, model.sheet == nil { state.settle() }
        }
        .modifier(CloudAgain(library: state.library))
        .task(id: CloudCounting(ended: state.library.uncounted, looks: scene != .background)) { if scene != .background { await state.library.awaitCount() } }
        .onChange(of: reduced, initial: true) { _, now in model.reduced = now }
        .screenModal(model.sheet?.focus ?? model.info?.page.focus)
        .onAppear {
            side?.active = .xbox
            let model = model
            model.launcher = launcher
            focus.carry = { [weak model] item, direction in model?.steer(item, direction) }
            actions.navigator.takeInput(focus) { [weak model] command in model?.capture(command) ?? false }
        }
        .onDisappear {
            model.leave()
            actions.navigator.releaseInput(focus)
        }
        .modifier(XboxCloudChrome(model: model, ready: ready, navigator: actions.navigator))
    }
}

/// For as long as the plan's hours are looked at, a stream that ended since is waited for (``DelosXbox/XboxLibrary/awaitCount()``).
struct CloudCounting: Equatable {
    let ended: Int64?
    let looks: Bool
}

private struct XboxCloudDashboard: View {
    let model: XboxCloudModel
    let appearance: Appearance
    @Environment(\.stage) private var screenStage
    @Environment(\.duo) private var duo
    @Environment(\.textEntry) private var textEntry
    @Environment(\.reducedMotion) private var reduced

    /// An active fold has the covers on one half and the player with the games played last on the other, so neither stays empty.
    private var split: Bool { duo?.fold != nil && duo?.side != nil }

    private var stage: Stage {
        guard split, let duo else { return screenStage }
        var stage = duo.stage(in: duo.column)
        stage.barReach = screenStage.barReach
        return stage
    }

    /// The DELOS keyboard stands over the lower part; the results keep to what is left.
    private var keyboard: Double {
        guard model.searching, let rows = textEntry.flatMap({ $0.isOpen ? $0.state.rows : nil }), !rows.isEmpty, stage.duo == nil else { return 0 }
        return TextKeyboardMetrics(width: stage.width, height: stage.height, compact: stage.compact, units: TextKeyboardMetrics.units(rows),
                                   rows: rows.count, hintBar: 92 * BarZoom.factor + stage.safe.bottom).barHeight
    }

    private struct Shape: Equatable {
        let stage: Stage, keyboard: Double, split: Bool, columns: Int?, recent: Bool, searching: Bool, page: Int, count: Int
    }

    var body: some View {
        let stage = stage, state = model.state
        let shape = Shape(stage: stage, keyboard: keyboard, split: split, columns: state.columns(XboxCloudLayout.kind(stage)), recent: !state.catalog.recentGames.isEmpty,
                          searching: model.searching, page: state.page.number, count: state.page.games.count)
        ZStack(alignment: .topLeading) {
            ZStack(alignment: .topLeading) {
                if split, let duo {
                    main.environment(\.stage, stage).frame(width: duo.column.width, height: duo.column.height, alignment: .topLeading).clipped().duoPlaced(duo.column, in: duo)
                    if let side = duo.side { CloudDuoPanel(model: model).environment(\.stage, duo.stage(in: side)).duoPlaced(side, in: duo) }
                } else {
                    main
                }
            }
            .erased()
            .modifier(LayerBackdropBlur(active: model.sheet?.shown == true))
            // A game's own page stands on the same background: the covers make way for it
            .opacity(model.info?.page.shown == true ? 0 : 1)
            .animation(LightLook.on ? nil : .easeOut(duration: (model.info == nil || model.info?.page.phase == .closing ? Motion.fade : Motion.exit) / 1000), value: model.info?.page.shown == true)
            .accessibilityHidden(model.info != nil || model.sheet != nil)
            if let info = model.info { XboxCloudInfo(model: model, info: info).id(ObjectIdentifier(info)).modifier(LayerBackdropBlur(active: model.sheet?.shown == true)).erased().zIndex(1) }
            if let sheet = model.sheet { layer(sheet).wavesOver().erased().zIndex(2) }
        }
        .wavesStill(under: model.sheet?.shown == true)
        .background(alignment: .topLeading) { CloudHero(library: state.library, game: state.info ?? model.current, appearance: appearance) }
        .onChange(of: shape, initial: true) { old, now in
            model.configure(now.stage, keyboard: now.keyboard, split: now.split)
            if old.page != now.page { model.turned() }
        }
        .onAppear { model.open() }
        .onFocusChange(model.focus) { model.focused($0) }
        .modifier(CloudTakes(model: model))
        .modifier(CloudVisible(model: model))
        .modifier(CloudRail(model: model))
    }

    /// What comes over the covers later than the page itself.
    private struct Coming: Equatable { let search, nothing: Bool }

    @ViewBuilder private var main: some View {
        let layout = model.layout, state = model.state
        ZStack(alignment: .topLeading) {
            #if os(tvOS)
            CloudGrid(model: model).erased()
            if model.searching { CloudSearchField(model: model).transition(.opacity) }
            #else
            FadeThrough(identity: state.page.number, travel: reduced || LightLook.on ? 0 : state.page.travel) {
                CloudGrid(model: model, page: state.page, scroll: model.scroll(of: state.page))
            }
            .erased()
            if model.searching {
                CloudSearchField(model: model).transition(.opacity)
            } else {
                CloudTabs(model: model)
                    #if os(iOS)
                    .gesture(PagePanGesture(glide: model.scroll.row.glide))
                    #endif
                    .staggerEntrance(index: 2)
                    .modifier(CloudStanding(scroll: model.scroll, layout: layout))
            }
            #endif
            if state.page.games.isEmpty { CloudNothing(model: model).transition(.opacity) }
            CloudScrollbar(scroll: model.scroll, layout: layout, count: state.page.games.count)
            CloudLetter(letter: model.letter)
        }
        .entranceScope()
        .animation(LightLook.on ? nil : .easeOut(duration: Motion.fade / 1000), value: Coming(search: model.searching, nothing: state.page.games.isEmpty))
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }

    private func startCard(_ sheet: XboxCloudSheet, _ game: CloudGame, _ from: CGRect?) -> some View {
        CloudStartCard(state: model.state, sheet: sheet, game: game, from: from, ways: { model.ways(game, $0) }, account: model.account, onWay: { model.take($0, game) }, onPlay: { model.play(game) }, onAsk: { model.ask(game, sheet) },
                       onSimilar: { model.closeSheet(nil); model.closeInfo(); model.similar(game) },
                       onConsoles: { model.closeSheet(nil); XboxHandOver.toConsoles(model.world, model.actions) }, onBack: { model.closeSheet() })
    }

    @ViewBuilder private func layer(_ sheet: XboxCloudSheet) -> some View {
        ZStack {
            if sheet.shown { LayerScrim(onTap: { model.closeSheet() }) }
            switch sheet.kind {
            case .filter:
                if sheet.shown {
                    CloudFilterSheet(state: model.state, sheet: sheet, layout: model.layout, onColumns: { model.setColumns($0) }, onClear: { model.clearFilter() }, onSearch: { model.searchFromFilter() })
                        .transition(.asymmetric(insertion: reduced ? .opacity : .offset(x: 120).combined(with: .opacity), removal: reduced ? .opacity : .offset(x: 80).combined(with: .opacity)))
                }
            case .start(let game, let from):
                #if os(tvOS)
                // Nothing flies here, and the focus engine passes over what is not seen: the card comes whole
                if sheet.shown { startCard(sheet, game, from).transition(.opacity) }
                #else
                startCard(sheet, game, from)
                #endif
            }
        }
        .duoLayer()
        .animation(LightLook.on ? nil : sheet.shown ? Motion.out(320) : .easeIn(duration: Double(XboxCloudSheet.leaves) / 1000), value: sheet.shown)
    }
}

// MARK: The covers

#if os(tvOS)
/// On Apple TV one scroll view holds all: the focus engine looks for the next item inside the scroll view it is in before anywhere else, so tabs beside it
/// would never get the focus on the way from the box down to the covers. The covers' fades go along inside it, the tabs stand in the fade's gap.
private struct CloudGrid: View {
    let model: XboxCloudModel
    @Environment(\.stage) private var stage

    var body: some View {
        let layout = model.layout, page = model.state.page, scroll = model.scroll, end = layout.end(page.games.count)
        CloudScrollHost(scroll: scroll, stage: stage) {
            ZStack(alignment: .topLeading) {
                FadeThrough(identity: page.number, travel: 0) { CloudSheets(model: model, page: page, scroll: scroll) }
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                    .modifier(CloudFades(scroll: scroll, layout: layout, end: end))
                if !model.searching {
                    CloudHead(model: model, scroll: scroll)
                    CloudTabs(model: model).staggerEntrance(index: 2).modifier(CloudStanding(scroll: scroll, layout: layout))
                }
            }
            .frame(width: stage.px(stage.width), height: stage.px(stage.height + end), alignment: .topLeading)
        }
    }
}
#else
/// One list: the strip and the box over it scroll with its covers.
private struct CloudGrid: View {
    let model: XboxCloudModel
    let page: XboxCloudPage
    let scroll: XboxCloudScroll
    @Environment(\.stage) private var stage

    var body: some View {
        let layout = model.layout, end = layout.end(page.games.count)
        CloudScrollHost(scroll: scroll, stage: stage) {
            ZStack(alignment: .topLeading) {
                // The covers alone zoom: the head over them stands still
                CloudSheets(model: model, page: page, scroll: scroll)
                if !model.searching, !model.split { CloudHead(model: model, scroll: scroll) }
            }
            .frame(width: stage.px(stage.width), height: stage.px(stage.height + end), alignment: .topLeading)
        }
        .modifier(CloudFades(scroll: scroll, layout: layout, end: end))
        // A sideways swipe over the page turns the tab, as L1 and R1 do; over the games played last it moves their row
        .tabSwipe(turn: scroll.swipe, selected: 0, place: { $0 }, count: 1, wraps: false, canStep: { !model.searching && model.state.shelf($0) != nil },
                  starts: { [recents = model.recents, split = model.split] in split || !recents.glide.viewport.contains($0) }) { model.turnShelf($0) }
        #if os(iOS)
        .simultaneousGesture(MagnifyGesture().onEnded { pinch in
            if pinch.magnification > 1.15 { model.resize(-1) } else if pinch.magnification < 0.87 { model.resize(1) }
        })
        #endif
    }
}
#endif

/// The covers, and while their number a row changes the sheet before.
private struct CloudSheets: View {
    let model: XboxCloudModel
    let page: XboxCloudPage
    let scroll: XboxCloudScroll
    @Environment(\.stage) private var stage

    var body: some View {
        ZStack(alignment: .topLeading) {
            ForEach(model.sheets, id: \.self) { sheet in
                let left = model.left.flatMap { $0.number == sheet ? $0 : nil }
                CloudCovers(model: model, page: page, scroll: scroll, sheet: sheet, left: left)
                    .modifier(SheetTurn(zoom: model.zoom, leaves: left != nil, arrives: model.left != nil))
                    // Where it was on the screen, in the very frame the page jumps. Without the group its covers would take the new place on the turn's animation
                    .geometryGroup()
                    .offset(y: stage.px(left?.shift ?? 0))
                    .allowsHitTesting(left == nil)
            }
        }
    }
}

/// The covers: only those of the rows in sight and near it are made (``CloudBuild``).
private struct CloudCovers: View {
    let model: XboxCloudModel
    let page: XboxCloudPage
    let scroll: XboxCloudScroll
    let sheet: Int
    /// One that leaves keeps its own covers a row.
    let left: XboxCloudModel.Sheet?
    @Environment(\.stage) private var stage

    var body: some View {
        let layout = left?.layout ?? model.layout, made = (left?.covers ?? scroll.covers).clamped(to: 0..<page.games.count)
        CloudPlaces {
            ForEach(made, id: \.self) { i in
                let at = layout.place(i)
                CloudCell(model: model, game: page.games[i], index: i, layout: layout, scroll: scroll, sheet: sheet)
                    .id(page.games[i].id)
                    .layoutValue(key: CloudPlaces.At.self, value: CGPoint(x: stage.px(at.x), y: stage.px(at.y)))
            }
        }
    }
}

/// The player's strip and the box with the games played last, over the covers.
private struct CloudHead: View {
    let model: XboxCloudModel
    let scroll: XboxCloudScroll
    @Environment(\.stage) private var stage

    var body: some View {
        let layout = model.layout
        if layout.stripHeight > 0 {
            CloudPlayerStrip(player: model.player, library: model.state.library.state, layout: layout)
                .environment(\.scrollDissolve, nil)
                .staggerEntrance(index: 0)
                .modifier(CloudLeaving(scroll: scroll, y: 0, height: layout.stripHeight))
                .offset(x: stage.px(layout.left), y: stage.px(layout.top))
        }
        if !model.recentGames.isEmpty {
            CloudRecentBox(model: model, layout: layout)
                .staggerEntrance(index: 1)
                .modifier(CloudLeaving(scroll: scroll, y: layout.boxY, height: layout.boxHeight))
                .padding(.leading, stage.px(layout.left))
                .padding(.top, stage.px(layout.top + layout.boxY))
        }
    }
}

/// Puts its covers where the layout says.
private struct CloudPlaces: Layout {
    struct At: LayoutValueKey { static let defaultValue = CGPoint.zero }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize { proposal.replacingUnspecifiedDimensions() }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        for view in subviews { view.place(at: CGPoint(x: bounds.minX + view[At.self].x, y: bounds.minY + view[At.self].y), proposal: .unspecified) }
    }
}

/// The scroll view: its position and its geometry are read here alone, so a glide's frame runs none of the covers.
private struct CloudScrollHost<Content: View>: View {
    let scroll: XboxCloudScroll
    let stage: Stage
    @ViewBuilder let content: Content
    @State private var position: ScrollPosition

    init(scroll: XboxCloudScroll, stage: Stage, @ViewBuilder content: () -> Content) {
        (self.scroll, self.stage) = (scroll, stage)
        self.content = content()
        _position = State(initialValue: ScrollPosition(y: stage.px(scroll.start)))
    }

    var body: some View {
        ScrollView(.vertical, showsIndicators: false) {
            content.anchoredRowContent(scroll.row)
        }
        .scrollGlide(scroll.row.glide, axis: .vertical, position: $position)
        .scrollDismissesKeyboard(.immediately)
        #if os(tvOS)
        .scrollDisabled(true)
        #endif
        .scrollClipDisabled()
        .environment(\.focusReveal, nil)
        .onScrollGeometryChange(for: Double.self) { $0.contentOffset.y + $0.contentInsets.top } action: { _, now in scroll.show(now) }
    }
}

private struct CloudCell: View {
    let model: XboxCloudModel
    let game: CloudGame
    let index: Int
    let layout: XboxCloudLayout
    let scroll: XboxCloudScroll
    /// Covers of another number a row arrive as one sheet, not one after another.
    let sheet: Int
    @Environment(\.stage) private var stage

    var body: some View {
        let state = model.state, id = XboxCloudIDs.game(game.id), place = layout.place(index)
        FocusItem(id: id, model: model.focus, menu: { model.menu(game, id) }, clickCue: nil, action: { model.start(game, id) }) { focused in
            CloudCover(library: state.library, game: game, mark: .of(game.id, state.catalog, state.changes), width: layout.coverWidth, height: layout.coverHeight, focused: focused,
                       hint: true, onInfo: { model.openInfo(game, id) })
        }
        .focusingOnFirstTap()
        .environment(\.anchoredRow, scroll.row)
        .environment(\.focusPlace, CGRect(x: stage.px(place.x), y: stage.px(place.y), width: stage.px(layout.coverWidth), height: stage.px(layout.coverHeight)))
        .environment(\.focusRun, model.held > 1)
        .frame(width: stage.px(layout.coverWidth), height: stage.px(layout.coverHeight))
        .staggerEntrance(index: sheet > 0 ? nil : 3 + index / layout.columns)
        // Its place is empty while the cover is in a layer
        .opacity(state.lent == game.id ? 0 : 1)
    }
}

// MARK: What moves with the page

/// The strip and the box leave with the covers, each fading by itself under the bar.
private struct CloudLeaving: ViewModifier {
    let scroll: XboxCloudScroll
    let y: Double, height: Double

    func body(content: Content) -> some View { content.opacity(1 - min(max((scroll.y - y) / (height * 0.7), 0), 1)) }
}

/// The tabs' row stops at the content area's top.
private struct CloudStanding: ViewModifier {
    let scroll: XboxCloudScroll
    let layout: XboxCloudLayout
    @Environment(\.stage) private var stage

    func body(content: Content) -> some View {
        #if os(tvOS)
        // Inside the scroll view, whose content goes along with the page
        let y = stage.px(max(layout.top + scroll.y, layout.tabsY))
        // The focus engine looks for a section where the layout puts it, not where an offset shows it; the page moves at once here
        content.padding(.top, y)
        #else
        let y = stage.px(max(layout.top, layout.tabsY - scroll.y))
        content.offset(y: y)
        #endif
    }
}

/// The covers dissolve under the tabs once they stand still, and over the hints while more of them follow. On Apple TV they only fade.
private struct CloudFades: ViewModifier {
    let scroll: XboxCloudScroll
    let layout: XboxCloudLayout
    let end: Double
    @State private var items = SpotFade(.vertical)
    @State private var blur = 1.0
    @Environment(\.stage) private var stage

    func body(content: Content) -> some View {
        let fades = layout.fades(stage.height), start = fades.start.points(stage), foot = fades.end.points(stage)
        #if os(tvOS)
        // Inside the scroll view the fade goes along with the page
        content.mask(alignment: .topLeading) {
            Color.black.modifier(EdgeFadeMask(hiddenStart: scroll.head * start.solid, hiddenEnd: scroll.more * foot.solid, axis: .vertical, start: start, end: foot, dissolve: false))
                .frame(width: stage.px(stage.width), height: stage.px(stage.height))
                .offset(y: stage.px(scroll.y))
        }
        #else
        content.modifier(EdgeFadeMask(hiddenStart: scroll.head * start.solid, hiddenEnd: scroll.more * foot.solid, axis: .vertical, start: start, end: foot,
                                      outset: stage.px(400), items: items, blur: blur))
            // Blurring the covers at both edges in every frame of a scroll took two thirds of the frames an iPhone 14 Pro Max missed
            .onChange(of: scroll.moving) { _, moving in
                if moving { blur = 0 } else { withAnimation(.easeOut(duration: Motion.fade / 1000)) { blur = 1 } }
            }
        #endif
    }
}

/// How far the page is, at its right edge.
private struct CloudScrollbar: View {
    let scroll: XboxCloudScroll
    let layout: XboxCloudLayout
    let count: Int
    @Environment(\.stage) private var stage
    @Environment(\.delosColors) private var colors

    var body: some View {
        let end = layout.end(count), height = layout.bottom - layout.pinnedY
        // Beside iPhone Duo's rail there is no room for it
        if end > 40, stage.duo == nil {
            let thumb = max(60, height * height / (height + end))
            ZStack(alignment: .top) {
                Capsule().fill(colors.text.opacity(0.12).color)
                Capsule().fill(colors.text.opacity(0.46).color).frame(height: stage.px(thumb)).offset(y: stage.px((height - thumb) * min(max(scroll.y / end, 0), 1)))
            }
            .frame(width: stage.px(6), height: stage.px(height))
            .offset(x: stage.px(stage.width - 34 - stage.safe.trailing), y: stage.px(layout.pinnedY))
            .allowsHitTesting(false)
            .accessibilityHidden(true)
        }
    }
}

/// The first letter of the focused name, large, while a held key runs through the names.
private struct CloudLetter: View {
    let letter: String?
    @State private var last = ""
    @Environment(\.stage) private var stage
    @Environment(\.delosColors) private var colors

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: stage.px(40), style: .continuous)
        Text(letter ?? last).font(DelosFonts.unbounded(stage.tpx(78), .semibold)).foregroundStyle(colors.text.color)
            .frame(width: stage.px(150), height: stage.px(150))
            .background { ZStack { shape.fill(colors.bg.color); shape.fill(colors.surface3.color); shape.strokeBorder(colors.line.color, lineWidth: stage.px(1)) } }
            .padding(.trailing, stage.px(90))
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .trailing)
            .opacity(letter == nil ? 0 : 1)
            .animation(.easeOut(duration: letter == nil ? Motion.exit / 1000 : 0.09), value: letter == nil)
            .onChange(of: letter) { _, now in if let now { last = now } }
            .allowsHitTesting(false)
            .accessibilityHidden(true)
    }
}

// MARK: The box

/// The row of games played last as wide pictures (`XboxCloudHead.kt · CloudRecentBox`).
struct CloudRecentBox: View {
    let model: XboxCloudModel
    let layout: XboxCloudLayout
    @Environment(\.stage) private var stage
    @Environment(\.delosColors) private var colors
    @State private var position = RowPosition(ScrollPosition(x: 0))

    /// The cards' room inside the row for the focus: growth, ring and glow.
    private static let room = 30.0

    var body: some View {
        let side = layout.left, end = stage.width - layout.left - layout.width
        ZStack(alignment: .topLeading) {
            Text(L("xbox_cloud_continue")).font(DelosFonts.unbounded(stage.tpx(layout.compact || layout.flat ? 26 : 30), .semibold)).foregroundStyle(colors.text.color).lineLimit(1)
                .frame(height: stage.px(layout.boxTitleHeight))
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: stage.px(layout.cardGap)) {
                    ForEach(Array(model.recentGames.enumerated()), id: \.element.id) { i, game in
                        CloudRecentCell(model: model, game: game, width: layout.cardWidth, height: layout.cardHeight)
                            .environment(\.focusPlace, CGRect(x: stage.px(side + Double(i) * (layout.cardWidth + layout.cardGap)), y: stage.px(Self.room),
                                                              width: stage.px(layout.cardWidth), height: stage.px(layout.cardHeight)))
                    }
                }
                .padding(.leading, stage.px(side))
                .padding(.trailing, stage.px(end))
                .padding(.vertical, stage.px(Self.room))
                .anchoredRowContent(model.recents)
            }
            .anchoredRow(model.recents, position: position)
            #if os(tvOS)
            .scrollDisabled(true)
            #endif
            // The row runs from edge to edge of the stage, so the card at its start has room for its ring; what goes on is gone at the content's end
            .scrollEdgeFade(.horizontal, FadeEdges(start: FadeEdge(solid: side - XboxCloudLayout.cardReach(layout.cardWidth)), end: FadeEdge(solid: end + layout.cardWidth * 0.5, clear: end)), growth: .row)
            .frame(width: stage.px(stage.width), height: stage.px(layout.cardHeight + 2 * Self.room))
            .offset(x: -stage.px(side), y: stage.px(layout.cardY - Self.room))
        }
        .frame(width: stage.px(layout.width), height: stage.px(layout.boxHeight), alignment: .topLeading)
        // The focus comes back into the box to the card it left
        .onChange(of: model.recentGames.map(\.id), initial: true) { _, ids in model.focus.restoreFocus(in: "cloud-recents", items: ids.map { AnyHashable(XboxCloudIDs.recent($0)) }) }
        #if os(tvOS)
        .focusSection()
        #endif
    }
}

struct CloudRecentCell: View {
    let model: XboxCloudModel
    let game: CloudGame
    let width: Double, height: Double
    @State private var time: CloudPlayTime?
    @Environment(\.stage) private var stage

    var body: some View {
        let id = XboxCloudIDs.recent(game.id), library = model.state.library
        FocusItem(id: id, model: model.focus, menu: { model.menu(game, id) }, clickCue: nil, action: { model.start(game, id) }) { focused in
            CloudRecentCard(library: library, game: game, played: model.state.lastPlayed(game.id, time).map(cloudDayText), time: time.map(cloudPlayedText), width: width, height: height,
                            focused: focused, onInfo: { model.openInfo(game, id) })
        }
        .focusingOnFirstTap()
        .frame(width: stage.px(width), height: stage.px(height))
        .task(id: "\(game.id)#\(library.playedChanges)") { time = library.played(game.id) }
    }
}

extension FadeEdge {
    /// The end of a list that goes on behind the hint bar: gone at the glyphs' top.
    static func overHints(_ stage: Stage) -> FadeEdge {
        FadeEdge(solid: stage.contentArea(.statusBar, .hintBar).bottom, clear: ScreenInsets.footerContent(.hintBar, safeBottom: stage.safe.bottom))
    }
}

/// iPhone Duo's other half: the player, and the games played last under each other.
private struct CloudDuoPanel: View {
    let model: XboxCloudModel
    @Environment(\.stage) private var stage
    @Environment(\.delosColors) private var colors

    var body: some View {
        let layout = XboxCloudLayout(stage, hasRecent: false), area = stage.contentArea(.statusBar, .hintBar), upper = area.top
        ScrollView(.vertical, showsIndicators: false) {
            VStack(alignment: .leading, spacing: 0) {
                CloudPlayerStrip(player: model.player, library: model.state.library.state, layout: layout).edgeDissolveItem()
                if !model.recentGames.isEmpty {
                    Text(L("xbox_cloud_continue")).font(DelosFonts.unbounded(stage.tpx(26), .semibold)).foregroundStyle(colors.text.color).edgeDissolveItem()
                        .padding(.top, stage.px(layout.gap)).padding(.bottom, stage.px(FocusSpacing.air + XboxCloudLayout.cardReach(layout.width / 2)))
                    let columns = layout.width > 1100 ? 3 : layout.width > 800 ? 2 : 1, width = (layout.width - Double(columns - 1) * layout.cardGap) / Double(columns)
                    LazyVGrid(columns: Array(repeating: GridItem(.fixed(stage.px(width)), spacing: stage.px(layout.cardGap)), count: columns), alignment: .leading,
                              spacing: stage.px(layout.cardGap)) {
                        ForEach(model.recentGames) { CloudRecentCell(model: model, game: $0, width: width, height: width * 9 / 16) }
                    }
                }
            }
            .padding(.leading, stage.px(layout.left))
            .padding(.top, stage.px(upper))
            .padding(.bottom, stage.px(area.bottom))
        }
        .scrollEdgeFade(.vertical, FadeEdges(start: FadeEdge(solid: 46), end: .overHints(stage)))
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }
}

// MARK: Tabs and tools

/// The tabs and the tools at their end (`CloudTabs`). Where the room is short the shoulder badges go first, then the switch's words, then the tabs scroll.
private struct CloudTabs: View {
    let model: XboxCloudModel
    @Environment(\.stage) private var stage
    @Environment(\.delosColors) private var colors

    private var badges: Bool {
        #if os(tvOS)
        false
        #else
        !model.layout.narrow && ![.touch, .pointer].contains(ControllerGlyphs.shared.kind)
        #endif
    }

    /// A layer or a game's page is open over it. A `Button` stays readable when only the page around it is hidden: its label hides.
    private var covered: Bool { model.info != nil || model.sheet != nil }

    /// A focused tab's room on Apple TV.
    private var tabGap: Double {
        #if os(tvOS)
        12
        #else
        0
        #endif
    }

    /// iPhone Duo's rail has the search and the filter for a finger and the pointer; with a controller it shows neither.
    private var railed: Bool { stage.duo != nil && [.touch, .pointer].contains(ControllerGlyphs.shared.kind) }

    private func width(_ text: String) -> Double { Double(DelosFonts.width(text, DelosFonts.figtreeFont(stage.tpx(24), weight: 600))) / stage.scale }

    var body: some View {
        let state = model.state, layout = model.layout, filter = state.filter, catalog = state.catalog
        let tabs = catalog.shelves(everything: filter.everything).filter(\.tab), scope = L(layout.narrow ? "xbox_cloud_only_mine_short" : "xbox_cloud_only_mine")
        let padding = layout.narrow ? 16.0 : 24, counts = state.answers.counts.shelves, count = groupedNumber(counts[filter.shelf]!)
        let counted = !layout.compact
        // The tabs are never cut: where they need the room the badges go, then the switch's words, then they scroll
        let row = tabs.reduce(0.0) { sum, shelf in
            sum + width(shelf.label) + 2 * padding + (shelf == (filter.shelf.tab ? filter.shelf : .all) ? 10 + width(count)
                : counted ? 10 + width(groupedNumber(counts[shelf]!)) : 0) + tabGap
        }
        let rest = 24 + (railed ? 0.0 : 2 * (FocusSpacing.air + 60)), words = 48 + 42 + width(scope), shoulders = 130.0
        let badges = badges && tabs.count > 1 && row + shoulders + rest + words <= layout.width
        let worded = row + rest + words <= layout.width
        let room = layout.width - rest - (worded ? words : 60)
        HStack(spacing: 0) {
            Group {
                if row > room { ScrollView(.horizontal, showsIndicators: false) { pills(tabs, padding, counts, badges) }.scrollEdgeFade(.horizontal, .tabs, growth: .row) }
                else { pills(tabs, padding, counts, badges) }
            }
            // The badge's border stands on the content's edge, on Apple TV the first tab's pill, inside the room its focus keeps
            .offset(x: -stage.px(badges ? ShoulderLabel.outset : tabGap / 2))
            Spacer(minLength: stage.px(16))
            FocusRow(gap: FocusSpacing.air, anchor: .end) {
                tool(XboxCloudIDs.scope, filter.everything ? Symbols.cloud : Symbols.check, scope, on: !filter.everything, words: worded) { state.filter { $0.everything.toggle() } }
                if !railed {
                    tool(XboxCloudIDs.search, Symbols.search, L("shell_hint_search"), cue: nil) { model.openSearch() }
                    tool(XboxCloudIDs.filter, Symbols.filter, L("shell_hint_filter"), on: filter.count > 0, count: filter.count, cue: nil) { model.openFilter() }
                }
            }
        }
        .frame(width: stage.px(layout.width), height: stage.px(XboxCloudLayout.tabsHeight))
        #if os(tvOS)
        .focusSection()
        #endif
        .padding(.leading, stage.px(layout.left))
    }

    private func pills(_ tabs: [CloudShelf], _ padding: Double, _ counts: [CloudShelf: Int], _ badges: Bool) -> some View {
        let state = model.state, filter = state.filter, selected = filter.shelf.tab ? filter.shelf : .all
        return SelectionPillHost(selected: AnyHashable(selected)) {
            HStack(spacing: 0) {
                if badges { ShoulderLabel(role: .leftShoulder) }
                ForEach(tabs, id: \.self) { shelf in
                    let on = shelf == selected
                    let note: String? = on ? groupedNumber(counts[filter.shelf]!) : model.layout.compact ? nil : groupedNumber(counts[shelf]!)
                    #if os(tvOS)
                    FocusItem(id: XboxCloudIDs.tab(shelf), model: model.focus, clickCue: .tab, action: { model.pick(shelf) }) { focused in
                        pill(shelf, on, note, padding).focusLook(focused, scale: 1.04, ring: 4, glowBlur: 0, glowY: 0, gap: 3)
                    }
                    .padding(.horizontal, stage.px(6))
                    #else
                    Button { model.actions.layers.feedback?.play(.tab); model.pick(shelf) } label: { pill(shelf, on, note, padding).accessibilityHidden(covered).contentShape(Capsule()).edgeDissolveItem() }
                        .pressButton()
                        .focusable(false)
                    #endif
                }
                if badges { ShoulderLabel(role: .rightShoulder) }
            }
        }
        .fixedSize()
        .frame(height: stage.px(XboxCloudLayout.tabsHeight))
    }

    private func pill(_ shelf: CloudShelf, _ on: Bool, _ note: String?, _ padding: Double) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: stage.px(10)) {
            Text(shelf.label).font(DelosFonts.figtree(stage.tpx(24), .semibold)).foregroundStyle((on ? colors.onFill : colors.text2).color)
            if let note { Text(note).font(DelosFonts.figtree(stage.tpx(22), .medium)).monospacedDigit().foregroundStyle((on ? colors.onFill.opacity(0.8) : colors.text3).color) }
        }
        .lineLimit(1)
        .fixedSize()
        .padding(.horizontal, stage.px(padding))
        .frame(height: stage.px(60))
        .selectionPillTarget(shelf)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(shelf.label)
        .accessibilityValue(note ?? "")
        .accessibilityAddTraits(on ? .isSelected : [])
    }

    private func tool(_ id: String, _ icon: String, _ label: String, on: Bool = false, words: Bool = false, count: Int = 0, cue: Cue? = .select, action: @escaping @MainActor () -> Void) -> some View {
        Group {
            if model.skips {
                Button { if let cue { model.actions.layers.feedback?.play(cue) }; action() } label: { CloudTool(icon: icon, label: label, on: on, words: words, count: count, focused: false).accessibilityHidden(covered) }
                    .pressButton()
                    .focusable(false)
            } else {
                FocusItem(id: id, model: model.focus, clickCue: cue, action: action) { CloudTool(icon: icon, label: label, on: on, words: words, count: count, focused: $0) }
            }
        }
    }
}

/// The search field in the place of the tabs; it opens its keyboard at once.
private struct CloudSearchField: View {
    let model: XboxCloudModel
    @State private var text = ""
    @State private var activation = 0
    @FocusState private var editing: Bool
    @Environment(\.stage) private var stage
    @Environment(Navigator.self) private var navigator

    var body: some View {
        let layout = model.layout
        // The field's growth and its ring keep to the content area
        let room = layout.width - (closes ? 76 : 0), width = (room - 2 * (4 + 4)) / 1.05
        HStack(spacing: stage.px(16)) {
            FocusItem(id: XboxCloudIDs.field, model: model.focus, action: { activation += 1 }) { focused in
                TextPill(label: nil, icon: Symbols.search, placeholder: L("xbox_cloud_search_field"), text: $text, editing: $editing, focused: focused,
                         width: width, onSubmit: done, maxLength: 60, activation: activation)
            }
            .holdingField()
            .frame(width: stage.px(room))
            if closes {
                Button { model.closeSearch() } label: { CloudTool(icon: Symbols.close, label: L("shell_hint_back"), focused: false) }.pressButton().focusable(false)
            }
        }
        .offset(x: stage.px(layout.left), y: stage.px(layout.top))
        .onAppear { text = model.state.search ?? "" }
        .task {
            try? await Task.sleep(for: .milliseconds(80))
            if !Task.isCancelled, text.isEmpty { activation += 1 }
        }
        .onChange(of: text) { _, now in model.state.look(for: now) }
        .onChange(of: editing) { _, now in navigator.textEditing(now) }
        .onDisappear { navigator.textEditing(false) }
    }

    /// A finger and the pointer have no B: a button ends the search.
    private var closes: Bool { [.touch, .pointer].contains(ControllerGlyphs.shared.kind) }

    private func done() {
        editing = false
        if let first = model.games.first { model.focus.focus(XboxCloudIDs.game(first.id)) }
    }
}

/// Nothing to show: which question left nothing, and the way back.
private struct CloudNothing: View {
    let model: XboxCloudModel
    @Environment(\.stage) private var stage
    @Environment(\.delosColors) private var colors

    var body: some View {
        let state = model.state, layout = model.layout, outside = model.outside
        if state.search?.allSatisfy(\.isWhitespace) != true {
            let top = model.searching ? layout.pinnedY : layout.gridY
            VStack(spacing: stage.px(16)) {
                Text(model.searching ? L("xbox_cloud_search_none") : state.filter.shelf != .all ? L("xbox_cloud_empty_shelf", state.filter.shelf.label)
                    // Nothing was asked for: the account itself has none
                    : L(!state.filter.everything && state.filter.count == 0 ? "xbox_cloud_empty_plan" : "xbox_cloud_empty"))
                    .font(DelosFonts.unbounded(stage.tpx(38), .semibold)).foregroundStyle(colors.text.color)
                if model.searching || outside > 0 {
                    Text(model.searching ? L("xbox_cloud_search_none_note") : XP("xbox_cloud_empty_outside", outside, groupedNumber(outside)))
                        .font(DelosFonts.figtree(stage.tpx(26))).foregroundStyle(colors.text2.color)
                }
                if !model.searching {
                    let buttons = Group {
                        if outside > 0 {
                            FocusItem(id: XboxCloudIDs.others, model: model.focus, action: { state.filter { $0.everything = true } }) {
                                PillButton(label: L("xbox_cloud_show_others"), icon: Symbols.cloud, primary: true, focused: $0)
                            }
                        }
                        if outside == 0 || state.filter != state.filter.cleared() {
                            FocusItem(id: XboxCloudIDs.clear, model: model.focus, action: { state.filter { $0 = $0.cleared() } }) {
                                PillButton(label: L("xbox_cloud_clear"), icon: Symbols.refresh, primary: outside == 0, focused: $0)
                            }
                        }
                    }
                    Group { if layout.stripRows { FocusColumn(gap: 24) { buttons } } else { FocusRow(gap: 24) { buttons } } }
                        .padding(.top, stage.px(FocusSpacing.pillLineGap - 16))
                }
            }
            .multilineTextAlignment(.center)
            .frame(width: stage.px(layout.width), height: stage.px(max(layout.bottom - top, 300)))
            .offset(x: stage.px(layout.left), y: stage.px(top))
        }
    }
}

// MARK: What the shell knows of the page

/// A check that failed, or in which not every offering answered, is tried again while the page is open (the library itself waits a minute between two tries).
private struct CloudAgain: ViewModifier {
    let library: any XboxLibrary

    private var again: Bool {
        let state = library.state
        return state.failure.map { $0 != .signedOut } ?? (state.checkedAt == nil && state.opening == nil && !state.games.isEmpty)
    }

    func body(content: Content) -> some View {
        content.task(id: again) {
            guard again else { return }
            while (try? await Task.sleep(for: .seconds(30))) != nil { library.shown() }
        }
    }
}

/// Takes over what a check changed; it settles while the player is at the page's top, or on no cover. Its own view: the library also says every cover that
/// came, which draws nothing of the page.
private struct CloudTakes: ViewModifier {
    let model: XboxCloudModel

    func body(content: Content) -> some View {
        let state = model.state, now = state.library.state, rests = model.scroll.top && state.zone != .grid && state.info == nil
        content
            .task(id: now) { await state.take(now) { model.scroll.top && state.zone != .grid } }
            .onChange(of: rests) { _, rests in if rests { state.settle() } }
    }
}

/// The pictures of what is in sight come first, the focused one's before all.
private struct CloudVisible: ViewModifier {
    let model: XboxCloudModel

    private struct Key: Equatable { let rows: Range<Int>, columns: Int, page: Int, focused: String? }

    func body(content: Content) -> some View {
        let key = Key(rows: model.scroll.rows, columns: model.layout.columns, page: model.state.page.number, focused: model.state.focused)
        content.task(id: key) {
            try? await Task.sleep(for: .milliseconds(60))
            guard !Task.isCancelled else { return }
            let games = model.games, first = min(key.rows.lowerBound * key.columns, games.count), last = min(key.rows.upperBound * key.columns, games.count)
            let shown = games[first..<max(first, last)].map(\.id), focused = key.focused.flatMap { shown.contains($0) ? $0 : nil }
            model.state.library.visible([focused].compactMap(\.self) + shown.filter { $0 != focused } + model.recentGames.map(\.id))
        }
    }
}

/// iPhone Duo's rail has the search and the filter where the hint bar names them elsewhere.
private struct CloudRail: ViewModifier {
    let model: XboxCloudModel

    func body(content: Content) -> some View { content.duoRailActions(actions) }

    private var actions: [DuoRailAction] {
        guard model.info == nil, model.sheet == nil, !model.searching else { return [] }
        return [DuoRailAction(id: "search", icon: Symbols.search, label: L("shell_hint_search")) { [model] in model.openSearch() },
                DuoRailAction(id: "filter", icon: Symbols.filter, label: L("shell_hint_filter")) { [model] in model.openFilter() }]
    }
}

/// The page's hints and its note for the shell's bar, and what the bar has to give way to (`XboxCloudScreen.kt · CloudBarTexts`).
private struct XboxCloudChrome: ViewModifier {
    let model: XboxCloudModel
    let ready: Bool
    let navigator: Navigator
    @State private var time: CloudPlayTime?

    func body(content: Content) -> some View {
        content
            .onChange(of: hints, initial: true) { _, now in navigator.setHints(now, from: model.focus) }
            .task(id: "\(model.current?.id ?? "")#\(model.state.library.playedChanges)") {
                time = nil
                if let game = model.current { time = model.state.library.played(game.id) }
            }
    }

    private var hints: ScreenHints {
        var hints = ScreenHints()
        hints.cloud = ready ? bar : CloudBar(zone: XboxCloudOpening.Face(model.state.library.state) == .works ? .loading : .message)
        hints.sheetOpen = model.sheet?.shown == true
        guard ready, let page = model.info?.page else { return hints }
        hints.overview = page.phase != .closing
        if let index = page.viewer, page.viewerMedia.indices.contains(index) {
            hints.overviewViewer = page.viewerMedia[index].kind != .video ? .screenshot
                : page.video.error == nil ? .video(playing: page.video.playing, muted: page.video.muted, focus: page.video.controls.focus) : .unplayable
            hints.overviewViewerControlsVisible = page.viewerControlsVisible
        }
        return hints
    }

    private var bar: CloudBar {
        let state = model.state, onGame = !model.inBar && (state.zone == .grid && !model.games.isEmpty || state.zone == .box)
        var bar = CloudBar(zone: onGame ? .game : .tools, searching: model.searching, up: model.inRows && !model.searching)
        bar.sizes = model.layout.choices.count > 1
        if let sheet = model.sheet, sheet.shown {
            bar.sheet = sheet.isFilter ? .filter : .start
            if case .start(let game, _) = sheet.kind, let way = model.ways(game, .unknown)?.first(where: { sheet.focus.focused == AnyHashable(XboxCloudSheetIDs.way($0.id)) }) {
                (bar.starts, bar.downloads) = (true, way.download)
            }
        } else if let info = model.info {
            bar.info = true
            if let ways = model.ways(info.game, .unknown) {
                let way = ways.first { info.page.focus.focused == AnyHashable(info.part($0)) }
                (bar.starts, bar.downloads) = (way != nil, way?.download == true)
            } else {
                bar.starts = info.page.focus.focused == AnyHashable(OverviewNavigation.play) && CloudStart.of(info.game, state.library.state, nil).starts
            }
        } else if bar.sheet == nil {
            bar.note = note(onGame)
        }
        return bar
    }

    private func note(_ onGame: Bool) -> CloudNote {
        let state = model.state, library = state.library.state, changes = state.changes, count = state.page.games.count
        let games = XP("xbox_cloud_games", count, groupedNumber(count))
        if let failure = library.failure {
            // Only a missing network is one
            let text = failure == .noNetwork ? "xbox_cloud_offline_note" : failure == .signedOut ? "xbox_problem_sign_in_title" : "xbox_cloud_failed_note"
            return CloudNote(text: L(text), icon: failure == .noNetwork ? Symbols.wifiOff : Symbols.warning, warns: true)
        }
        if let ahead = library.ahead, !ahead.finished, ahead.pause != .stream, ahead.pause != .metered {
            return CloudNote(text: L("xbox_cloud_covers", groupedNumber(ahead.kept), groupedNumber(ahead.total)), busy: true)
        }
        if changes.any {
            let parts = [changes.came.isEmpty ? nil : XP("xbox_cloud_came", changes.came.count, groupedNumber(changes.came.count)),
                         changes.going.isEmpty ? nil : XP("xbox_cloud_going", changes.going.count, groupedNumber(changes.going.count))]
            return CloudNote(strong: parts.compactMap(\.self).joined(separator: " · "), text: L("xbox_cloud_settles"), icon: Symbols.sparkle)
        }
        if let search = state.search {
            return search.allSatisfy(\.isWhitespace) ? CloudNote(text: L("xbox_cloud_search_all")) : CloudNote(strong: games, text: L("xbox_cloud_in_catalogue"))
        }
        if onGame, let game = model.current {
            let text = [game.categories.first, time.map(cloudPlayedText)].compactMap(\.self).joined(separator: " · ")
            return CloudNote(strong: game.name, text: text.isEmpty ? nil : text)
        }
        return CloudNote(strong: games, text: state.filter.genres.isEmpty ? L(state.filter.everything ? "xbox_cloud_in_catalogue" : "xbox_cloud_in_plan") : state.filter.genres.sorted().joined(separator: ", "))
    }
}
#endif
