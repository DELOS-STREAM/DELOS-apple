#if DELOS_XBOX_CLOUD
import DelosData
import DelosHost
import DelosInput
import DelosXbox
import Observation
import SwiftUI

/// One opening of a cloud game's own page (`XboxCloudInfo.kt`): Game info's session carries its focus, ring, scroll and viewer.
@MainActor @Observable final class XboxCloudInfoSession {
    let game: CloudGame
    /// Where the cover was pressed (global points); nil: it does not fly.
    let from: CGRect?
    let page: OverviewSession
    let instant: Bool
    /// The way to play the page begins on; nil without a choice.
    let begins: String?

    /// How long the page comes and leaves, milliseconds.
    static let opens = 610.0, leaves = 240

    init(_ game: CloudGame, from: CGRect?, instant: Bool, begins: String? = nil) {
        self.begins = begins
        (self.game, self.from, self.instant) = (game, from.flatMap { $0.width < $0.height ? $0 : nil }, instant)
        page = OverviewSession(hostID: "xbox", app: HostApp(id: 0, title: game.name), coverID: XboxCloudIDs.game(game.id), source: .zero, details: nil)
    }

    /// The focus id of a way's button.
    func part(_ way: CloudWay) -> String { way.id == begins ? OverviewNavigation.play : "\(Self.way)\(way.id)" }
    static let way = "ov-way-"

    func open() async {
        guard !page.shown else { return }
        // The first frame has the cover where it was pressed
        try? await Task.sleep(for: .milliseconds(16))
        guard page.phase != .closing else { return }
        page.shown = true
        page.buttonsVisible = true
        if !instant { try? await Task.sleep(for: .milliseconds(Int(Self.opens))) }
        guard page.phase != .closing else { return }
        page.phase = .open
        page.landed = true
    }

    func close(reduced: Bool) async {
        page.phase = .closing
        if page.scroll > 1 { page.position.scrollTo(y: 0) }
        page.shown = false
        try? await Task.sleep(for: .milliseconds(reduced ? Int(Motion.exit) : Self.leaves))
    }
}

/// A cloud game's own page, built from Game info's parts (``GameOverview``): the cover flies from where it was pressed into the header beside the name, the
/// tags in the cover's hues, the ratings, the start and the times; About with its facts, and the pictures and trailers with their viewer. A value nobody
/// gave leaves its place out.
struct XboxCloudInfo: View {
    let model: XboxCloudModel
    let info: XboxCloudInfoSession
    @Environment(HomeArt.self) private var art
    @Environment(\.stage) private var screenStage
    @Environment(\.delosColors) private var colors
    @Environment(\.reducedMotion) private var reduced
    @Environment(\.duo) private var duo
    @Namespace private var ring
    @State private var facts: CloudFacts?
    /// While the ratings and the time to beat are looked up their places are kept; the ratings come first.
    @State private var looking = true
    @State private var rating = true
    /// The age rating stands, whatever of the rest is still looked up.
    @State private var aged = false
    @State private var answer: CloudAnswer?
    @State private var time: CloudPlayTime?
    @State private var media: [OverviewContent.Media] = []
    /// The pictures' addresses by the media's ids.
    @State private var addresses: [String: String] = [:]
    @State private var globalTop = 0.0

    private var session: OverviewSession { info.page }
    /// As the last check knows it.
    private var game: CloudGame { library.state.byID[info.game.id] ?? info.game }
    private var library: any XboxLibrary { model.state.library }
    private var details: CloudDetails? { XboxCloudRecords.shared[game.id] }
    /// Nothing flies or fades across the screen.
    private var still: Bool { reduced || LightLook.on || info.instant }

    /// The page's stage: the screen's; with an active fold the half the page's head stands on.
    private var stage: Stage {
        guard let duo, model.split else { return screenStage }
        var stage = duo.stage(in: duo.column)
        stage.barReach = screenStage.barReach
        return stage
    }

    var body: some View {
        ZStack(alignment: .topLeading) {
            // The library's own background stays under the page. The dark theme's bright ribbons step back behind its texts as it opens; the light one's never
            // need to
            if colors.dark {
                colors.bg.color.opacity(session.shown ? Self.dim : 0).ignoresSafeArea().allowsHitTesting(false)
                    .animation(still ? nil : .easeOut(duration: (session.shown ? XboxCloudInfoSession.opens : Double(XboxCloudInfoSession.leaves)) / 1000), value: session.shown)
            }
            page.erased().environment(\.glassFlat, true)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .overlay {
            if let index = session.viewer, session.viewerMedia.indices.contains(index) {
                OverviewViewer(session: session, media: session.viewerMedia, index: index, onControlsVisibilityChanged: { session.viewerControlsVisible = $0 })
                    .modifier(DuoWholeWindow())
            }
        }
        .task { await info.open() }
        .task(id: game.id) {
            await XboxCloudRecords.shared.load(library, game.id)
            // Its badge pops once it is there
            try? await Task.sleep(for: .milliseconds(16))
            aged = true
        }
        .task(id: game.id) {
            time = library.played(game.id)
            let found = await library.facts(game.id) { if looking { rated($0) } }
            if Task.isCancelled { return }
            rated(found)
            looking = false
        }
        .task(id: rating) {
            guard !rating else { return }
            // The rings fill once they are there
            try? await Task.sleep(for: .milliseconds(16))
            session.ratingsOn = true
        }
        .task(id: details) { await loadMedia() }
        .task(id: session.viewer) { await loadLarge() }
        .task(id: game.id) {
            guard game.playable else { return }
            answer = await CloudAnswer.of(library, game) { answer = $0 }
        }
    }

    /// The ratings are answered: the age rating, which may stand there by itself, glides to its place after the rings.
    private func rated(_ found: CloudFacts?) {
        withAnimation(still ? nil : .timingCurve(0.25, 0.1, 0.25, 1, duration: Motion.rowFocus / 1000)) {
            facts = found
            rating = false
        }
    }

    // MARK: Page

    @ViewBuilder private var page: some View {
        let fit = Self.fit(stage, ways: ways != nil)
        if let duo, model.split, let side = duo.side {
            // An active fold: the head on one half, what the game is and its pictures on the other
            scroll(fit) { header(fit) }
                .environment(\.stage, stage).environment(\.overviewLayout, fit).duoPlaced(duo.column, in: duo)
            let half = duo.stage(in: side)
            ScrollView(.vertical, showsIndicators: false) {
                VStack(alignment: .leading, spacing: half.px(Self.sectionGap)) { sections(Self.fit(half), stacked: true) }
                    .padding(.top, half.px(half.contentArea(.statusBar, .hintBar).top))
                    .padding(.bottom, half.px(half.contentArea(.statusBar, .hintBar).bottom))
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .overviewRingHost(session.sideRing, hidden: session.viewer != nil || !session.shown)
            }
            .scrollEdgeFade(.vertical, FadeEdges(start: FadeEdge(solid: 46), end: .overHints(half)), dissolve: false)
            .modifier(PageLeave(shown: session.shown))
            .environment(\.stage, half).environment(\.overviewLayout, Self.fit(half)).duoPlaced(side, in: duo)
        } else {
            scroll(fit) {
                header(fit)
                VStack(alignment: .leading, spacing: stage.px(Self.sectionGap)) {
                    sections(fit, stacked: stage.width < XboxCloudLayout.narrowStage || stage.height > stage.width)
                }
                .padding(.top, fit.compact ? 0 : stage.px(Self.sectionGap))
                // It comes in the second half of the cover's flight
                .opacity(session.shown ? 1 : 0)
                .animation(still ? nil : session.shown ? .easeOut(duration: XboxCloudInfoSession.opens / 2000).delay(XboxCloudInfoSession.opens / 2000)
                           : .easeOut(duration: Double(XboxCloudInfoSession.leaves) / 2000), value: session.shown)
            }
            .environment(\.overviewLayout, fit)
        }
    }

    private static let sectionGap = 70.0
    private static let dim = 0.6
    /// What stands under a way's button.
    private static let wayFact = 72.0
    /// How high the ratings and the times are: the places kept for them.
    private static let ratingsRow = 104.0, timesRow = 64.0

    private func scroll(_ fit: OverviewHeaderFit, @ViewBuilder content: () -> some View) -> some View {
        let area = stage.contentArea(.statusBar, .hintBar)
        return ScrollView(.vertical, showsIndicators: false) {
            VStack(alignment: .leading, spacing: 0) { content() }
                .erased()
                .padding(.bottom, stage.px(area.bottom + 80))
                .frame(maxWidth: .infinity, alignment: .leading)
                .overviewRingHost(session.ring, hidden: session.viewer != nil || !session.shown)
                .erased()
        }
        .scrollPosition(Binding(get: { session.position }, set: { session.position = $0 }))
        .erased()
        .onGeometryChange(for: Double.self) { $0.frame(in: .global).minY } action: { globalTop = $0 }
        .onScrollGeometryChange(for: Double.self) { $0.contentOffset.y + $0.contentInsets.top } action: { _, now in
            session.scroll = now
        }
        .mask {
            GeometryReader { proxy in
                let h = max(proxy.size.height, 1)
                let clear = ScreenInsets.headerContent(.statusBar, safeTop: stage.safe.top)
                let foot = ScreenInsets.footerContent(stage.footerless ? .edge : .hintBar, safeBottom: stage.safe.bottom)
                LinearGradient(stops: [.init(color: .clear, location: 0), .init(color: .clear, location: stage.px(clear) / h), .init(color: .black, location: stage.px(area.top) / h),
                                       .init(color: .black, location: 1 - stage.px(area.bottom) / h), .init(color: .clear, location: 1 - stage.px(foot) / h)],
                               startPoint: .top, endPoint: .bottom)
            }
        }
        .onChange(of: session.focus.focused) { _, now in focused(now) }
        .environment(\.focusReveal, nil)
        .erased()
    }

    private func focused(_ id: AnyHashable?) {
        guard let id = id as? String, ![.pointer, .touch].contains(ControllerGlyphs.shared.kind) else { return }
        let k = max(stage.scale, 0.01)
        let section: OverviewContent.Section? = id.hasPrefix("ov-media-") ? .media : id == OverviewNavigation.play ? nil : id == OverviewNavigation.glance ? .glance : .about
        var target = 0.0
        if id == OverviewNavigation.play || id.hasPrefix(XboxCloudInfoSession.way) {
            // Several ways may stand under each other on a small stage: only as far as the focused one needs with what stands under it
            if ways != nil, let item = session.focus.registeredFrames[AnyHashable(id)] {
                let area = stage.contentArea(.statusBar, .hintBar)
                target = max((item.maxY - globalTop + session.scroll) / k + Self.wayFact - (area.top + area.height), 0)
            }
        } else if let section, let frame = session.sectionFrames[section.rawValue] {
            let item = session.focus.registeredFrames[AnyHashable(id)]
            target = OverviewNavigation.scrollTarget(
                header: false, sectionTop: frame.minY / k, sectionHeight: frame.height / k, itemTop: item.map { ($0.minY - globalTop + session.scroll) / k } ?? frame.minY / k,
                itemHeight: (item?.height ?? 0) / k, viewport: stage.height, maximum: .infinity, current: session.scroll / k, anchor: OverviewNavigation.sectionAnchor(stage),
                room: stage.contentArea(.statusBar, .hintBar).height)
        } else if section != nil {
            return
        }
        let scroll = { session.position.scrollTo(y: stage.px(target)) }
        if still { scroll() } else { withAnimation(.timingCurve(0.16, 1, 0.3, 1, duration: 0.62)) { scroll() } }
    }

    // MARK: Header

    /// The header's measures: Game info's own, on a compact stage its variant C, the ratings and the times under the cover (`cloudInfoFit`).
    /// `ways`: there is more than one way to play, which stand under the cover on a low stage (iPhone Duo's tent), so it is small there.
    static func fit(_ stage: Stage, ways: Bool = false) -> OverviewHeaderFit {
        let layout = XboxCloudLayout(stage, hasRecent: false), compact = layout.compact && !layout.flat
        let cover = compact ? ways && Self.low(stage) ? 130.0 : layout.stripRows ? 200.0 : layout.narrow ? 250 : 270 : layout.flat ? 290 : 340
        let side = stage.duo != nil ? Duo.margin : compact ? OverviewSize.compactSide : OverviewSize.side
        let gap = compact ? OverviewSize.compactCoverGap : OverviewSize.coverGap
        return OverviewHeaderFit(layout: compact ? .c : .today, side: side, cover: cover, coverHeight: cover * 1.5,
                                 column: stage.width - stage.safe.leading - stage.safe.trailing - 2 * side - cover - gap, roundSettings: false)
    }

    /// The page shows little more than its head.
    private static func low(_ stage: Stage) -> Bool { stage.contentArea(.statusBar, .hintBar).height < 500 }

    /// The ways stand under the cover and the texts, on the page's whole width: beside the cover they have no room, or would hide each other.
    private func waysBelow(_ fit: OverviewHeaderFit) -> Bool {
        guard fit.compact, let ways else { return false }
        return Self.low(stage) || CloudWayButtons.widths(ways, wayTexts(ways), model.account, stage).contains { $0.button > fit.column }
    }

    private func wayTexts(_ ways: [CloudWay]) -> [WayText] {
        let verdict = CloudStart.of(game, library.state, answer)
        return ways.map { WayText($0, model.account, verdict, answer, library.state.time) }
    }

    /// The title's size: a long name, or one with a long word, is set smaller instead of being cut.
    static func titleSize(_ name: String, _ fit: OverviewHeaderFit) -> Double {
        let word = name.split { $0 == " " || $0 == "-" }.map(\.count).max() ?? 1
        // Unbounded is about .74 of its size wide a letter; two lines hold the name
        return max(min(fit.compact ? 52 : 68, fit.column / (Double(word) * 0.78), 2 * fit.column / (Double(max(name.count, 1)) * 0.74)).rounded(.down), 34)
    }

    private var verdict: CloudStart { CloudStart.of(game, library.state, answer?.silent == true ? nil : answer) }

    private var ways: [CloudWay]? { model.ways(game, CloudStart.of(game, library.state, answer)) }

    /// The ways to play where there is a choice, else the one button.
    @ViewBuilder private func start(_ column: Double) -> some View {
        if let ways {
            let verdict = CloudStart.of(game, library.state, answer)
            // The way the page begins on, or the next that is open once an answer closed that one
            let lead = info.part(ways.first { $0.id == info.begins && $0.open } ?? CloudWay.next(ways)), open = ways.filter(\.open).map(info.part)
            CloudWayButtons(ways: ways, texts: wayTexts(ways), account: model.account, session: session, id: info.part, lead: lead,
                            column: column, active: session.buttonsVisible && session.shown && session.viewer == nil && model.sheet == nil, ring: ring) { go($0, verdict) }
                .onChange(of: open) { before, now in
                    // The button that closed is gone, and nothing else on the page can lose the focus here
                    if let focused = session.focus.focused as? String, before.contains(focused), !now.contains(focused) { session.focus.focus(lead) }
                }
        } else {
            play.padding(.vertical, stage.px(18))
        }
    }

    private func go(_ way: CloudWay, _ verdict: CloudStart) {
        if let console = way.console {
            model.memory.use(game, way)
            model.play(game, on: console)
        } else if verdict == .now || verdict == .wait {
            model.memory.use(game, way)
            XboxHandOver.start(game, model.world, model.launcher, model.actions)
        } else {
            // What speaks against it, or is not known yet, is said and asked on the start card
            model.start(game, nil)
        }
    }

    /// Over the bright ribbons all of the head reads as its title does.
    private var headColors: DelosColors {
        var head = colors
        (head.text2, head.text3) = (head.text, head.text)
        return head
    }

    private func header(_ fit: OverviewHeaderFit) -> some View { head(fit).environment(\.delosColors, headColors) }

    private func head(_ fit: OverviewHeaderFit) -> some View {
        let flat = !fit.compact && fit.cover < 340, below = waysBelow(fit)
        // A stage about 4:3 has room for what follows: the header is no page of its own there
        let page = !fit.compact && stage.width > stage.height * 1.5
        return VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .top, spacing: stage.px(fit.compact ? OverviewSize.compactCoverGap : OverviewSize.coverGap)) {
                let shape = RoundedRectangle(cornerRadius: stage.px(30), style: .continuous)
                CloudCoverArt(library: library, game: game, width: fit.cover)
                    .frame(width: stage.px(fit.cover), height: stage.px(fit.coverHeight))
                    .clipShape(shape)
                    .overlay(shape.strokeBorder(Color.white.opacity(0.08), lineWidth: stage.px(1)))
                    .cloudFlight(from: still ? nil : info.from, landed: session.shown)
                    .opacity(info.from == nil || still ? session.shown ? 1 : 0 : 1)
                    .animation(still ? nil : session.shown ? .easeOut(duration: XboxCloudInfoSession.opens / 1000)
                               : .timingCurve(0.65, 0, 0.35, 1, duration: Double(XboxCloudInfoSession.leaves) / 1000), value: session.shown)
                    .zIndex(1)
                VStack(alignment: .leading, spacing: stage.px(flat || below && Self.low(stage) ? 18 : 24)) {
                    let year = (details?.released ?? game.released).map { String($0.year) }
                    let eyebrow = [year, details?.developer ?? details?.publisher ?? game.publisher].compactMap(\.self).joined(separator: " · ")
                    if !eyebrow.isEmpty {
                        label(eyebrow, colors.accentText).modifier(rise(0))
                    }
                    Text(game.name).font(DelosFonts.unbounded(stage.tpx(Self.titleSize(game.name, fit)), .bold)).foregroundStyle(colors.text.color)
                        .lineLimit(3).fixedSize(horizontal: false, vertical: true).modifier(rise(1))
                    tags.modifier(rise(2))
                    VStack(alignment: .leading, spacing: 0) {
                        if !fit.compact { CloudAwaited(waiting: rating, reserve: Self.ratingsRow + 24, early: true) { ratings.padding(.bottom, stage.px(24)) } }
                        if !below { start(fit.column).modifier(rise(4)) }
                    }
                    if !fit.compact { times.modifier(rise(5)) }
                }
                .erased()
                .padding(.top, stage.px(4))
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .erased()
            if below {
                start(stage.width - stage.safe.leading - stage.safe.trailing - 2 * fit.side).modifier(rise(4)).padding(.top, stage.px(24))
            }
            if page {
                Spacer(minLength: stage.px(FocusSpacing.air))
                HStack(spacing: stage.px(12)) {
                    SymbolView(symbol: Symbols.expandMore, size: 24, color: colors.accentText, filled: true)
                    Text([L("overview_section_about"), media.isEmpty ? nil : L("overview_cue_media")].compactMap(\.self).joined(separator: " · "))
                        .font(DelosFonts.figtree(stage.tpx(22), .semibold)).foregroundStyle(headColors.text2.color)
                }
                .frame(maxWidth: .infinity)
                .padding(.bottom, stage.px(18))
                .modifier(rise(6))
            } else if fit.compact {
                VStack(alignment: .leading, spacing: 0) {
                    CloudAwaited(waiting: rating, reserve: Self.ratingsRow + 24, early: true) { ratings.padding(.bottom, stage.px(24)) }
                    times
                }
                    .padding(.top, stage.px(model.split ? 18 : 40))
                    .padding(.bottom, stage.px(34))
                    .modifier(rise(5))
            }
        }
        .padding(.top, stage.px(stage.contentArea(.statusBar, .hintBar).top))
        .padding(.leading, stage.px(fit.side + stage.safe.leading))
        .padding(.trailing, stage.px(fit.side + stage.safe.trailing))
        .frame(minHeight: page ? stage.px(stage.height - stage.safe.bottom - OverviewSize.headerRoom) : nil, alignment: .top)
        .erased()
    }

    private func rise(_ index: Int) -> Rise { Rise(index: index, delay: OverviewMotion.headerDelay, shown: session.shown) }

    private func label(_ text: String, _ color: RGBA) -> some View {
        Text(text.uppercased()).font(DelosFonts.figtree(stage.tpx(22), .bold)).tracking(stage.tpx(22) * 0.1).foregroundStyle(color.color).lineLimit(1)
    }

    @ViewBuilder private var tags: some View {
        let hues = art.gameColors(GameArt.cloudKey(game.id))?.hues ?? [], players = details?.players ?? game.players
        WrapLayout(spacing: stage.px(OverviewSpacing.tagGap)) {
            // Each genre in its own of the cover's hues
            ForEach(Array(game.categories.prefix(3).enumerated()), id: \.offset) { i, genre in
                OverviewTag(icon: Symbols.genreUnknown, label: genre, genre: true, hue: hues.indices.contains(i) ? hues[i] : 112)
            }
            if let players {
                if players.contains(.local) { OverviewTag(icon: Symbols.switchAccount, label: L("xbox_cloud_players_local")) }
                else if players.contains(.online) { OverviewTag(icon: Symbols.switchAccount, label: L("xbox_cloud_players_online")) }
                else if players.contains(.solo) { OverviewTag(icon: Symbols.person, label: L("xbox_cloud_players_solo")) }
            }
            if game.touch { OverviewTag(icon: Symbols.touchApp, label: L("xbox_cloud_touch_tag")) }
            if !game.playable { OverviewTag(icon: Symbols.plan, label: L("xbox_cloud_not_in_plan")) }
        }
    }

    /// The critics' and the players' rings from DELOS's metadata and the age rating from the catalogue; only what is known. The age rating is there with
    /// the page's record; ratings that come after it push it aside.
    @ViewBuilder private var ratings: some View {
        let critics = facts?.critics, players = facts?.players, age = details?.rating
        if critics != nil || players != nil || age != nil {
            RatingsFlow(gap: stage.px(OverviewRatingsFit.gap), lineGap: stage.px(OverviewRatingsFit.lineGap)) {
                if let critics { rating(critics.percent, L("overview_critics"), LPlural("overview_reviews", critics.count, groupedNumber(critics.count)), \.accent, 0).transition(Self.fades) }
                if let players { rating(players.percent, L("overview_players"), LPlural("overview_ratings", players.count, groupedNumber(players.count)), \.accent2, OverviewMotion.ratingStagger).transition(Self.fades) }
                if let age {
                    let name = age.name.split(separator: " ", maxSplits: 1).map(String.init)
                    AgeBadge(rating: .init(organization: name[0], rating: name.count > 1 ? name[1] : name[0], descriptors: age.reasons), note: age.description ?? "")
                        .modifier(ChipPop(active: aged))
                        .transition(Self.fades)
                }
            }
        }
    }

    private static let fades = AnyTransition.opacity.animation(.timingCurve(0.25, 0.1, 0.25, 1, duration: Motion.fade / 1000))

    private func rating(_ value: Int, _ label: String, _ sub: String, _ color: KeyPath<DelosColors, RGBA>, _ delay: Double) -> some View {
        HStack(spacing: stage.px(18)) {
            RatingRing(value: Double(value), size: 104, color: colors[keyPath: color], active: session.ratingsOn, delay: delay)
            VStack(alignment: .leading, spacing: stage.px(4)) {
                Text(label).font(DelosFonts.figtree(stage.tpx(24), .bold)).foregroundStyle(colors.text.color).lineLimit(1)
                Text(sub).font(DelosFonts.figtree(stage.tpx(20))).foregroundStyle(headColors.text3.color).lineLimit(1)
            }
        }
        .fixedSize(horizontal: false, vertical: true)
    }

    private var play: some View {
        let verdict = verdict, wait = answer?.wait
        let line: String? = verdict == .outside ? L("xbox_cloud_not_in_plan") : !verdict.starts ? nil : wait.map { $0 == 0 ? L("xbox_cloud_no_wait") : L("xbox_cloud_queue", $0) }
        let icon = verdict == .outside ? Symbols.plan : wait == 0 ? Symbols.check : Symbols.hourglassTop
        let button = OverviewButton(id: OverviewNavigation.play, focus: session.focus, icon: verdict.starts ? Symbols.playArrow : Symbols.info,
                                    label: L(verdict.starts ? "xbox_cloud_start" : "xbox_cloud_why_not"), primary: true,
                                    active: session.buttonsVisible && session.shown && session.viewer == nil && model.sheet == nil, ringNamespace: ring) { model.start(game, nil) }
        let words = line.map { line in
            HStack(spacing: stage.px(9)) {
                SymbolView(symbol: icon, size: 26, color: colors.accentText)
                Text(line).font(DelosFonts.figtree(stage.tpx(24))).foregroundStyle(colors.text.color).lineLimit(2).fixedSize(horizontal: false, vertical: true)
            }
        }
        // One drawing of the button, whichever way they stand: two would share one focus
        return CloudBeside(gap: stage.px(46), under: stage.px(20)) { button.fixedSize(); words }
    }

    /// How long it was streamed here, when it was played last and how long it takes; nothing where neither is known.
    @ViewBuilder private var times: some View {
        let played = model.state.lastPlayed(game.id, time).map(cloudDayText)
        let beat = facts?.beatMinutes.map { TagLook.completionText(CompletionLength(seconds: Int64($0) * 60)) }
        // Only a game that was never played waits for its one time here; beside others it just joins them
        let nothing = time == nil && played == nil
        CloudAwaited(waiting: looking && nothing, reserve: Self.timesRow) {
            if !nothing || beat != nil {
                WrapLayout(spacing: stage.px(40)) {
                    if let time { value(L("playtime_eyebrow_time"), cloudPlayedText(time)) }
                    if let played { value(L("xbox_cloud_last_played"), played) }
                    if let beat { value("HowLongToBeat", beat) } // l10n-ignore
                }
            }
        }
    }

    private func value(_ name: String, _ text: String) -> some View {
        VStack(alignment: .leading, spacing: stage.px(2)) {
            label(name, headColors.text2)
            Text(text).font(DelosFonts.figtree(stage.tpx(28), .semibold)).monospacedDigit().foregroundStyle(colors.text.color).lineLimit(1)
        }
    }

    // MARK: Sections

    /// What the game is, beside its facts; its pictures and trailers.
    @ViewBuilder private func sections(_ fit: OverviewHeaderFit, stacked: Bool) -> some View {
        XboxCloudAbout(session: session, game: game, details: details, stacked: stacked)
            .onGeometryChange(for: CGRect.self) { $0.frame(in: .named(OverviewRing.space)) } action: { session.sectionFrames[OverviewContent.Section.about.rawValue] = $0 }
        if !media.isEmpty {
            XboxCloudMedia(session: session, media: media)
                .onGeometryChange(for: CGRect.self) { $0.frame(in: .named(OverviewRing.space)) } action: { session.sectionFrames[OverviewContent.Section.media.rawValue] = $0 }
        }
    }

    /// The trailers, then the pictures, as the media row and the viewer take them; each shows as soon as it is there.
    private func loadMedia() async {
        guard let details else { return }
        let game = game, library = library
        let trailers = details.trailers.map { (address: $0.poster, trailer: Optional($0)) }, shots = details.screenshots.map { (address: Optional($0), trailer: CloudTrailer?.none) }
        let all = trailers + shots
        addresses = Dictionary(uniqueKeysWithValues: all.enumerated().compactMap { i, item in item.address.map { ("\(game.id)-\(i)", $0) } })
        var small = [URL?](repeating: nil, count: all.count)
        func show() {
            media = all.enumerated().compactMap { i, item in
                guard small[i] != nil || item.trailer != nil else { return nil }
                return .init(kind: item.trailer == nil ? .screenshot : .video, id: "\(game.id)-\(i)", name: item.trailer?.title,
                             steam: .init(thumb: small[i], full: small[i], stream: item.trailer.flatMap { URL(string: $0.stream) }))
            }
        }
        for (i, item) in all.enumerated() { small[i] = item.address.flatMap { library.kept($0, .shot) } }
        if small.contains(where: { $0 != nil }) { show() }
        let (files, feed) = AsyncStream.makeStream(of: (Int, URL?).self)
        let missing = all.indices.filter { small[$0] == nil && all[$0].address != nil }
        for i in missing { Task { @MainActor [address = all[i].address!] in feed.yield((i, await library.picture(address, .shot))) } }
        var left = missing.count
        if left == 0 { feed.finish() }
        for await (i, file) in files {
            small[i] = file
            if file != nil { show() }
            left -= 1
            if left == 0 { feed.finish() }
        }
        if !Task.isCancelled { show() }
    }

    /// The large pictures are for the viewer alone: the one it shows, then its neighbours.
    private func loadLarge() async {
        guard let index = session.viewer else { return }
        for i in [index, index + 1, index - 1] where session.viewerMedia.indices.contains(i) {
            guard let address = addresses[session.viewerMedia[i].id], let file = await library.picture(address, .shotLarge), !Task.isCancelled,
                  session.viewerMedia.indices.contains(i), let old = session.viewerMedia[i].steam, old.full != file else { continue }
            session.viewerMedia[i].steam = .init(thumb: old.thumb, full: file, stream: old.stream, still: old.still)
        }
    }
}

/// Its views beside each other, under each other where the row has no room.
private struct CloudBeside: Layout {
    let gap: Double, under: Double

    private func row(_ proposal: ProposedViewSize, _ subviews: Subviews) -> [CGSize]? {
        let sizes = subviews.map { $0.sizeThatFits(.unspecified) }
        return sizes.reduce(gap * Double(max(sizes.count - 1, 0))) { $0 + $1.width } <= (proposal.width ?? .infinity) ? sizes : nil
    }

    private func column(_ proposal: ProposedViewSize, _ subviews: Subviews) -> [CGSize] { subviews.map { $0.sizeThatFits(ProposedViewSize(width: proposal.width, height: nil)) } }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let gaps = Double(max(subviews.count - 1, 0))
        if let sizes = row(proposal, subviews) { return CGSize(width: sizes.reduce(gap * gaps) { $0 + $1.width }, height: sizes.map(\.height).max() ?? 0) }
        let sizes = column(proposal, subviews)
        return CGSize(width: sizes.map(\.width).max() ?? 0, height: sizes.reduce(under * gaps) { $0 + $1.height })
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        var (x, y) = (bounds.minX, bounds.minY)
        if let sizes = row(ProposedViewSize(bounds.size), subviews) {
            for (view, size) in zip(subviews, sizes) {
                view.place(at: CGPoint(x: x, y: bounds.midY), anchor: .leading, proposal: ProposedViewSize(size))
                x += size.width + gap
            }
        } else {
            for (view, size) in zip(subviews, column(ProposedViewSize(bounds.size), subviews)) {
                view.place(at: CGPoint(x: x, y: y), proposal: ProposedViewSize(size))
                y += size.height + under
            }
        }
    }
}

/// Keeps `reserve` stage px free while its content is still looked up (`early`: a part of it may be there already); what does not come lets its place go softly, so nothing below jumps
/// (`XboxCloudInfo.kt · Awaited`).
private struct CloudAwaited<Content: View>: View {
    let waiting: Bool
    let reserve: Double
    var early = false
    @ViewBuilder let content: () -> Content
    @Environment(\.stage) private var stage
    @Environment(\.reducedMotion) private var reduced

    var body: some View {
        ZStack(alignment: .topLeading) {
            if !waiting || early { content().transition(.opacity.animation(.timingCurve(0.25, 0.1, 0.25, 1, duration: Motion.fade / 1000))) }
        }
        .frame(minHeight: waiting ? stage.px(reserve) : 0, alignment: .topLeading)
        .animation(reduced || LightLook.on ? nil : .timingCurve(0.25, 0.1, 0.25, 1, duration: Motion.fade / 1000), value: waiting)
    }
}

private struct SectionTitle: View {
    let icon: String
    let title: String
    @Environment(\.delosColors) private var colors
    @Environment(\.stage) private var stage

    var body: some View {
        HStack(spacing: stage.px(14)) {
            SymbolView(symbol: icon, size: 32, color: colors.accent2Text)
            Text(title).font(DelosFonts.unbounded(stage.tpx(30), .semibold)).foregroundStyle(colors.text.color).lineLimit(1)
        }
    }
}

private struct XboxCloudAbout: View {
    let session: OverviewSession
    let game: CloudGame
    let details: CloudDetails?
    let stacked: Bool
    @Environment(\.delosColors) private var colors
    @Environment(\.stage) private var stage
    @Environment(\.overviewLayout) private var fit

    var body: some View {
        let arrange = stacked ? AnyLayout(VStackLayout(alignment: .leading, spacing: stage.px(OverviewSize.aboutGap)))
            : AnyLayout(HStackLayout(alignment: .top, spacing: stage.px(OverviewSize.aboutGap)))
        VStack(alignment: .leading, spacing: stage.px(28)) {
            SectionTitle(icon: Symbols.overviewAbout, title: L("overview_section_about"))
            arrange {
                if let text = cloudStory(details) {
                    OverviewFocusable(id: OverviewNavigation.summary, focus: session.focus, corner: 18, pad: 14, scale: 1) {
                        Text(text).font(DelosFonts.figtree(stage.tpx(28))).lineSpacing(stage.px(8)).foregroundStyle(colors.text.color).lineLimit(10)
                            .fixedSize(horizontal: false, vertical: true)
                    } action: {}
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                OverviewFocusable(id: OverviewNavigation.facts, focus: session.focus, corner: 34, pad: 8, scale: 1) {
                    FactsCard(facts: facts, columns: single ? 1 : 2)
                        .frame(width: stacked ? nil : stage.px(OverviewSize.factsW), alignment: .leading)
                        .frame(maxWidth: stacked ? .infinity : nil, alignment: .leading)
                        .background(OverviewCard())
                } action: {}
            }
        }
        .padding(.leading, stage.px(fit.side + stage.safe.leading))
        .padding(.trailing, stage.px(fit.side + stage.safe.trailing))
    }

    /// No word breaks inside a tile: where the longest does not fit beside another tile, each has the card's whole width.
    private var single: Bool {
        let label = DelosFonts.figtreeFont(stage.tpx(FactTile.label), weight: 700), value = DelosFonts.figtreeFont(stage.tpx(FactTile.value), weight: 500)
        func wide(_ text: String, _ font: CTFont, spaced: Double = 0) -> Double {
            text.split(separator: " ").map { Double(DelosFonts.width(String($0), font)) / stage.scale + Double($0.count) * spaced }.max() ?? 0
        }
        let page = stage.width - 2 * fit.side - stage.safe.leading - stage.safe.trailing
        let card = stacked ? page : OverviewSize.factsW
        let room = (card - 2 * FactTile.cardPad - FactTile.gap) / 2 - 2 * FactTile.padH - FactTile.disc - FactTile.iconGap
        return facts.contains { wide($0.label.uppercased(), label, spaced: stage.textStagePx(FactTile.label) * 0.16) > room || wide($0.value, value) > room }
    }

    private var facts: [OverviewContent.Fact] {
        let released = (details?.released ?? game.released).flatMap { day in
            Calendar(identifier: .gregorian).date(from: DateComponents(year: day.year, month: day.month, day: day.day))?.formatted(date: .long, time: .omitted)
        }
        return [
            details?.developer.map { .init(icon: Symbols.factDeveloper, label: L("overview_fact_developer"), value: $0) },
            (details?.publisher ?? game.publisher).map { .init(icon: Symbols.factPublisher, label: L("overview_fact_publisher"), value: $0) },
            released.map { .init(icon: Symbols.factReleased, label: L("overview_fact_released"), value: $0) },
            .init(icon: Symbols.sportsEsports, label: L("xbox_cloud_filter_controls"), value: L(game.touch ? "xbox_cloud_pad_touch" : "xbox_cloud_pad")),
        ].compactMap(\.self)
    }
}

private struct XboxCloudMedia: View {
    let session: OverviewSession
    let media: [OverviewContent.Media]
    @Environment(\.stage) private var stage
    @Environment(\.overviewLayout) private var fit

    var body: some View {
        VStack(alignment: .leading, spacing: stage.px(28)) {
            SectionTitle(icon: Symbols.overviewMedia, title: L("overview_section_media"))
            OverviewCarousel(session: session, media: media)
        }
        .padding(.leading, stage.px(fit.side + stage.safe.leading))
        .padding(.trailing, stage.px(fit.side + stage.safe.trailing))
    }
}
#endif
