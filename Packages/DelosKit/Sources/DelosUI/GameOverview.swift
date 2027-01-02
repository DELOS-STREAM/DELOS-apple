import DelosMercury
import DelosData
import DelosHost
import DelosInput
import SwiftUI

/// The flight's progress as its frame was last drawn: written by the drawing, read when a closing turns the flight
/// around mid-way.
final class FlightProbe: @unchecked Sendable {
    private let lock = NSLock()
    private var stored = 0.0

    var value: Double {
        get { lock.withLock { stored } }
        set { lock.withLock { stored = newValue } }
    }
}

/// Where the flight lands, as it is now (the home's space, points): the overview's header cover slot ([header], from its
/// ``OverviewHeaderFit``) and the card at rest in its row ([rest]). Written on the main actor when either moves, read by the flying
/// cover's outline in every frame it draws (Android a109add1f: the flight back asks a live rest rect every frame).
final class FlightTargets: @unchecked Sendable {
    private let lock = NSLock()
    private var storedHeader: CGRect?
    private var storedRest: CGRect?

    var header: CGRect? {
        get { lock.withLock { storedHeader } }
        set { lock.withLock { storedHeader = newValue } }
    }

    var rest: CGRect? {
        get { lock.withLock { storedRest } }
        set { lock.withLock { storedRest = newValue } }
    }
}

/// One opening of the game overview (variant A · Descent, DELOS-android#107): the dashboard continues downward into the
/// game's page. Owned by ``HomeScreen``; [flight] runs the shared-element cover from the card (0) to the header (1) and
/// back, [shown] drives everything else that moves with it (the other covers lifting away, the page rising, the
/// sections' staggered entrance). The overview takes input from its first frame.
@MainActor
@Observable
final class OverviewSession {
    enum Phase: Equatable { case opening, open, closing }

    let hostID: String
    let app: HostApp
    /// The library's focus id of the game's cover, which keeps the focus underneath.
    let coverID: AnyHashable
    /// The card's frame where the flight starts (the home's space, points, as it shows: focused, and lifted and grown when
    /// a finger swiped it up).
    var source: CGRect
    /// The card's frame at rest, where the closing flight lands (nil: [source]); the flight reads ``targets``' live one first.
    var back: CGRect? { didSet { targets.rest = back } }
    /// The header cover's slot as the page lays it out (its ``OverviewHeaderFit``; nil until the page has measured it).
    var headerSlot: CGRect? { didSet { targets.header = headerSlot } }
    /// The live header slot and card at rest for the flight's every frame.
    @ObservationIgnored let targets = FlightTargets()
    /// The flight's progress where the closing began (1 from the open overview, less when Back turned the opening
    /// around): the flight's start turns from [source] into [back] over it (``OverviewMotion/closingFrom``).
    var closeStart = 1.0
    /// The swiped card's opacity where the opening flight starts (``OverviewMotion/flightOpacity``).
    var fromOpacity = 1.0
    /// The flight's progress as it was last drawn (its animation's own value, for a closing that turns it around).
    let drawn = FlightProbe()
    var phase = Phase.opening
    var flight = 0.0
    var shown = false
    /// The flight has landed: the header's own cover shows instead of the flying one.
    var landed = false
    /// The flight back has landed: the card shows again under the flying cover, which fades out before the overview goes.
    var handedBack = false
    /// Where the closing flight starts at the header when the page was pulled down to close it: the pulled cover's frame
    /// (nil: the header slot).
    var flightSlot: CGRect?
    /// How the finger let go of the page it pulled down to close the overview: how far it was pulled and how fast it was
    /// moving down (points, points per second); nil when Back closed it.
    @ObservationIgnored var release: (pull: Double, speed: Double)?
    /// The page's pull past its top over its last moves (``SwipeVelocity``), for the speed a finger lets go of it at.
    @ObservationIgnored var pullSpeed = SwipeVelocity()
    /// The card is the library's wide first cover (its own wide art in a landscape frame).
    @ObservationIgnored var wide = false
    /// The header cover's still picture (the card art: the SteamGridDB cover, else the PC's box art), from memory when the
    /// overview opens; nil until loaded when it was not there.
    @ObservationIgnored var coverStill: CGImage?
    /// What the flight shows at its two ends, taken as it starts so nothing loads or restarts during the motion: the card's
    /// picture ([flightFrom], the wide art for the wide cover) and the header's ([flightTo]); each the frame its animation
    /// showed at that moment when it plays.
    @ObservationIgnored var flightFrom: CGImage?
    @ObservationIgnored var flightTo: CGImage?
    /// The ratings fill and count up.
    var ratingsOn = false
    /// The sections below the header are composed: from the flight's landing on (nothing below the fold is laid out
    /// while the cover flies), then for the rest of the session.
    var belowFold = false {
        didSet { if belowFold, !oldValue, paced { parts = 0 } }
    }
    /// How many of its parts are there (``OverviewPart``): all, or one more in each frame after the landing.
    var parts = Int.max
    /// The sections come one in a frame: all in the frame the flight lands in held it for 70 to 190 ms.
    @ObservationIgnored var paced = false
    /// The details' lookup has finished (the page says "not available" instead of "loading" when none came).
    var detailsSettled = false
    /// The viewer's last step: 1 to the next item, -1 to the previous one (the side the new picture comes from).
    var viewerDirection = 1.0
    /// B asked the viewer to close (it zooms back into the thumbnail first).
    var viewerClosing = false
    /// The streaming section's numbers have counted up.
    var streamingOn = false
    var details: GameDetails?
    let focus = FocusModel(initial: OverviewNavigation.initialFocus)
    let ring = OverviewRing()
    /// The ring of iPhone Duo's panel (``OverviewDuoSide``) and what stands there.
    let sideRing = OverviewRing()
    @ObservationIgnored let duoMemo = OverviewDuoMemo()
    /// The viewer's item, nil when it is closed: an index into [viewerMedia].
    var viewer: Int?
    var viewerControlsVisible = true
    var buttonsVisible = false
    /// The owned Similar target is focused only after the current reverse flight finishes.
    var jumpTarget: HostApp?
    /// The card's place in the library's row.
    @ObservationIgnored var place = 0
    /// The screenshots and videos as they were when the viewer opened: its indices stay put while it is open, even when
    /// the carousel leaves out a video that turned out not to play.
    var viewerMedia: [OverviewContent.Media] = []
    /// The viewer's video player.
    let video = OverviewVideo()
    /// The page's scroll position (page pixels, points), new in every frame of a scroll: nothing is drawn by it. What is follows ``left``.
    @ObservationIgnored var scroll = 0.0
    /// The page is scrolled past ``OverviewMotion/cueLeaves``: its cue is out of sight.
    var left = false
    /// How far the page is pulled down past its top (points): changes only while pulled, so the header cover is not
    /// re-evaluated on every scroll frame.
    var pull = 0.0
    /// The request to scroll the page.
    var position = ScrollPosition(y: 0)

    /// Frames (in the page's space) of the sections and items, for the focus scroll.
    @ObservationIgnored var sectionFrames: [String: CGRect] = [:]
    /// The thumbnails' frames in the home's space by media id, for the viewer's zoom.
    @ObservationIgnored var thumbFrames: [String: CGRect] = [:]
    /// The viewer was opened from a tablet's launch trailer in the band: it zooms back into that tile (``bandFrame``, the item
    /// ``bandItem``), the carousel stays where it is (GameOverview.kt `viewerFromBand`).
    var viewerFromBand = false
    @ObservationIgnored var bandFrame: CGRect?
    @ObservationIgnored var bandItem: String?
    /// The tile [item] zooms out of and back into: the band's trailer when the viewer was opened there, else the carousel's.
    func tileFrame(_ item: OverviewContent.Media) -> CGRect? {
        if viewerFromBand { return item.id == bandItem ? bandFrame : nil }
        // iPhone Duo's panel has the first ones; the others' frames are from the carousel that was on the page
        if let tiles = duoMemo.plan?.media, !tiles.isEmpty, viewerMedia.firstIndex(of: item).map({ $0 >= tiles.count }) == true { return nil }
        return thumbFrames[item.id]
    }
    var storyOpen = false

    init(hostID: String, app: HostApp, coverID: AnyHashable, source: CGRect, details: GameDetails?) {
        self.hostID = hostID
        self.app = app
        self.coverID = coverID
        self.source = source
        self.details = details
    }

    @ObservationIgnored private let display = DisplayFrames()
    /// More turns than a page has parts.
    private static let turns = 12

    /// The parts come, one in each frame the display shows.
    func grow() async {
        guard belowFold, parts < .max else { return }
        if let frames = display.frames() {
            for await _ in frames {
                guard !Task.isCancelled, parts < Self.turns else { break }
                parts += 1
            }
            display.stop()
        }
        if !Task.isCancelled { parts = .max }
    }
}

extension EnvironmentValues {
    /// Opens the overview from the dashboard (the hint, a swipe of the cover).
    @Entry var overviewLauncher: OverviewLauncher?
    /// The overview's header layout (Android `LocalOverviewLayout`): its sides, the cover's size and the compact sections.
    @Entry var overviewLayout = OverviewHeaderFit.today
}

extension OverviewHeaderFit {
    /// The carousels' pictures (screenshots, similar covers) scale with the stage on a compact layout (L7).
    func pictureScale(_ stage: Stage) -> Double { compact ? stage.compactScale : 1 }
}

/// The header's fit as the overview's body last measured it, with what it was measured for.
@MainActor
final class OverviewHeaderMemo {
    var key: [AnyHashable] = []
    var fit = OverviewHeaderFit.today
}

/// The overview's descent as the dashboard sees it (``HomeSight/descent``): whether it is open (the other covers lift away, the info rises) and which
/// game's card is flying (hidden in the row meanwhile), from which place in the row.
struct OverviewDescent: Equatable {
    var active = false
    /// The app whose card is in the overview.
    var appID: Int?
    var place = 0
}

/// How a finger let go of a swiped cover past the open threshold: how far it had lifted it (points, negative: up), its
/// rubber band's share (the cover's growth), its opacity there and how fast the finger moved (points per second,
/// negative: up). The flight starts from all of them.
struct OverviewSwipeRelease: Equatable {
    var offset = 0.0
    var share = 0.0
    var opacity = 1.0
    var velocityY = 0.0

    /// The swiped cover's scale on top of its focus scale (it grows by up to 3 % with the rubber band).
    var scale: Double { 1 + OverviewMotion.swipeGrow * share }
}

/// What the dashboard's covers and hint ask of the overview: open it for a game, and the finger's drag of the focused
/// cover (swipe up), which the cover follows on a rubber band before the flight starts from where the finger left it.
/// Only the focused cover swipes; that is asked when the finger starts ([isFocused]), never kept from an earlier focus.
@MainActor
@Observable
final class OverviewLauncher {
    /// The cover a finger is swiping.
    var dragApp: Int?
    /// The cover that shows the drag: the swiped one, also while it springs back.
    var shownApp: Int?
    /// How far the cover follows the finger (points, negative: up), how much of its rubber band that is (0…1) and how
    /// near the swipe is to opening the overview on release (0…1).
    var dragOffset = 0.0
    var dragShare = 0.0
    var dragReady = 0.0
    @ObservationIgnored var open: (HostApp, OverviewSwipeRelease?) -> Void = { _, _ in }
    @ObservationIgnored var canOpen: (HostApp) -> Bool = { _ in false }
    /// Whether [app]'s cover has the library's focus now.
    @ObservationIgnored var isFocused: (HostApp) -> Bool = { _ in false }
    /// The covers' row moved (its content's origin): an open overview's flight back lands where the card is now. A cover's
    /// frame at rest is its place in the row's content moved by the content's origin (``FocusModel/frameNow(_:)``), so no
    /// cover reads its own global frame: 64 of them did on every frame of a glide (#102).
    @ObservationIgnored var restMoved: () -> Void = {}
    /// The picture each cover of the row shows now, by app id (its own decoded image, the wide art of the wide first cover): the
    /// flight starts from it and lands on it. The art's memory cache may have let it go meanwhile; the row's cover still holds it.
    @ObservationIgnored var pictures: [Int: CGImage] = [:]

    /// Whether a finger may swipe [app]'s cover now: it has an overview and the focus.
    func canSwipe(_ app: HostApp) -> Bool { canOpen(app) && isFocused(app) }

    /// A drag of [app]'s focused cover moved by [translation] (points); [cap] is the most the cover rises and
    /// [threshold] the finger's travel that opens the overview (points).
    func drag(_ app: HostApp, translation: CGSize, slop: CGFloat, cap: CGFloat, threshold: CGFloat) {
        guard translation.height < 0 || dragApp == app.id else { return }
        guard dragApp == app.id || (canSwipe(app) && CoverDragDirection.of(translation: translation, minimumDistance: slop) == .verticalSwipe) else { return }
        dragApp = app.id
        shownApp = app.id
        dragOffset = OverviewMotion.swipeFollow(translation.height, cap: cap)
        dragShare = cap > 0 ? min(max(-dragOffset / cap, 0), 1) : 0
        dragReady = threshold > 0 ? min(max(-translation.height / threshold, 0), 1) : 0
    }

    /// How far [appID]'s cover follows a drag (points), how much of its rubber band that is and how ready it is to open.
    func follow(_ appID: Int) -> (offset: Double, share: Double, ready: Double) {
        shownApp == appID ? (dragOffset, dragShare, dragReady) : (0, 0, 0)
    }

    /// The drag ended with the finger moving [velocityY] points per second: far enough up opens the overview from where
    /// the cover is (its lift, growth, opacity and speed), else the cover springs back.
    func end(_ app: HostApp, translation: CGSize, velocityY: Double = 0, threshold: CGFloat) {
        guard dragApp == app.id else { return }
        if -translation.height > threshold {
            let release = OverviewSwipeRelease(offset: dragOffset, share: dragShare, opacity: OverviewMotion.swipeOpacity(dragShare),
                                               velocityY: min(velocityY, 0))
            open(app, release)
            reset()
        } else {
            cancel(app)
        }
    }

    /// A recognizer lost its touch: settle only its own cover (the settle spring) and never turn a cancelled swipe into
    /// an open.
    func cancel(_ app: HostApp) {
        guard dragApp == app.id else { return }
        dragApp = nil
        withAnimation(OverviewMotion.settle) {
            dragOffset = 0
            dragShare = 0
            dragReady = 0
        }
    }

    /// No cover follows a drag any more (the overview took the swiped one, or it closed).
    func reset() {
        dragApp = nil
        shownApp = nil
        dragOffset = 0
        dragShare = 0
        dragReady = 0
    }
}

/// The overview's page: the header (the cover beside the eyebrow, the title, tags and HDR, the rings with the age rating,
/// Play and App settings, the streaming time and HowLongToBeat), then About, Screenshots and videos, Details, Your
/// streaming, Links, Similar games and the data credit. Everything moves up together; scrolling deepens the hero's blur,
/// drifts it slower than the page and zooms it slightly.
struct GameOverview: View {
    let session: OverviewSession
    let actions: ShellActions
    let library: [HostApp]
    let onClose: @MainActor () -> Void
    let onJump: (HostApp) -> Void
    /// The library's focus model (Play offers the running game's menu through it, on the cover that keeps the focus).
    let libraryFocus: FocusModel
    @Environment(GameMetadataModel.self) var metadata
    @Environment(HomeArt.self) var art
    @Environment(\.heroLook) private var heroLook
    @Environment(HostStore.self) private var hosts
    @Environment(\.stage) private var screenStage
    @Environment(\.delosColors) var colors
    @Environment(\.reducedMotion) private var reduced
    @Environment(\.openURL) private var openURL
    @Environment(\.duo) var duo
    @Namespace var buttonRing
    @State private var headerMemo = OverviewHeaderMemo()
    /// Game info's first-use hint (owner, 2026-12-16; GameOverview.kt:500): over the cue once the page has opened, the cue lifted above
    /// its scrim (``HintLift``); scrolling down is what it teaches. Whether the cue is on the page.
    @State private var firstUse = FirstUseHintState(.gameInfo)
    @State var cueShown = false
    /// What travels between iPhone Duo's layouts: the page and the panel are one scene.
    @State private var scene = DuoTravelScene()

    /// The page's stage: the screen's; on iPhone Duo that of ``Duo/column``, while this screen has the whole of ``Duo/main``.
    var stage: Stage {
        guard let duo else { return screenStage }
        var stage = duo.stage(in: duo.column)
        stage.barReach = screenStage.barReach
        return stage
    }

    /// The name of the PC the game runs on.
    var runningOn: String? { hosts.host(session.hostID).flatMap { $0.runningAppID == session.app.id ? $0.name : nil } }

    /// The cue still shows (GameOverview.kt `cueVisible`).
    private var cueVisible: Bool { !session.left }

    /// The page's fade at the bottom (distances from the bottom edge, stage px): solid until the content area's bottom, clear at the
    /// hint glyphs' top, so nothing runs behind the hint labels on any layout (L1; GameOverview.kt `pageFade`; the Steam Deck's hint
    /// bar stood over the streaming card's text).
    private var fadeBottom: (solid: Double, clear: Double) {
        // Beside iPhone Duo's rail there is no hint bar with touch: the page runs on to the home indicator
        if stage.duo != nil { return OverviewDuoSize.pageFade(stage, unfolded: duo?.unfolded == true, hints: kind != .touch) }
        return (stage.contentArea(.statusBar, .hintBar).bottom,
                ScreenInsets.footerContent(stage.footerless ? .edge : .hintBar, safeBottom: stage.safe.bottom))
    }

    private var kind: InputKind { ControllerGlyphs.shared.kind }
    private var travelling: Bool { DuoTravel.shared.travelling }

    var body: some View {
        let _ = BodyCount.note("overview", of: session.focus)
        let content = session.details.map {
            OverviewContent(details: $0, library: library, region: Locale.current.region?.identifier)
        }
        // The header's layout (C / C2 on a compact stage: the ratings and stats open the page as the glance strip)
        let fit = OverviewHeaderMeasure.fit(stage: stage, app: session.app, content: content, data: metadata.data(for: session.app), memo: headerMemo,
                                            duo: OverviewDuoShape(duo))
        let side = OverviewDuoMeasure.plan(content, duo: duo, memo: session.duoMemo)
        ZStack(alignment: .topLeading) {
            OverviewBackdrop(session: session).duoBackdrop()
            ZStack(alignment: .topLeading) {
                // The unfolded iPhone Duo's panel, beside or under the page
                if let duo, let rect = duo.side {
                    OverviewDuoSide(session: session, content: content, plan: side, actions: actions, onJump: onJump)
                        .environment(\.stage, duo.stage(in: rect))
                        .duoPlaced(rect, in: duo)
                        .transition(.identity)
                }
                // Its own view: the flight's start and the swap of covers do not evaluate the page again
                OverviewFlightLayer(session: session)
                    // Never wider than the screen, as the wide first cover's picture is: iPhone Duo's panel hangs on the trailing edge
                    .frame(minWidth: duo == nil ? nil : 0, maxWidth: .infinity, minHeight: duo == nil ? nil : 0, maxHeight: .infinity, alignment: .topLeading)
                // The page rises with the flight (the settle spring) and sinks back as it closes (`page.animate`), transforms
                // only; its parts fade in and out on their own (``Rise``), the title flies and the cover lands
                // Its surfaces are tinted, not glass: the backdrop under them is blurred already (``glassFlat``)
                page(content, side: side)
                    .environment(\.glassFlat, true)
                    // What an animation drives glides by it to a new place too: on the way to another layout of iPhone Duo nothing does but its elements
                    .animation(travelling ? nil : session.shown ? OverviewMotion.settle
                               : .timingCurve(0.65, 0, 0.35, 1, duration: OverviewMotion.pageSink / 1000)) {
                        $0.offset(y: session.shown || reduced || duo != nil ? 0 : stage.px(OverviewMotion.pageRise))
                    }
                    .environment(\.stage, stage)
                    .frame(width: duo?.column.width, height: duo?.column.height)
            }
            .duoTravels(scene)
        }
        .erased()
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .environment(\.overviewLayout, fit)
        // Centred over the cue it points at, its caret down at it; its text says "below" (owner, 2026-12-18: anchored, it moves off
        // nothing). A tablet's cue lies under its band, below the screen: then it points at About's heading, lifted as the alternate anchor
        .firstUseHint(firstUse, host: actions.hints, ready: session.landed && cueShown, content: FirstUseHintTexts.gameInfo(),
                      place: cueVisible && session.viewer == nil && !actions.layers.isOpen && session.phase != .closing ? .above : nil)
        .onChange(of: cueVisible) { _, visible in if !visible { firstUse.finish() } }
        // The header cover's slot as laid out now: the flight lands there, also when the details changed the layout meanwhile
        .onChange(of: OverviewMotion.headerSlot(stage, fit), initial: true) { _, slot in session.headerSlot = slot }
        .modifier(OverviewDuoOpening(session: session, side: side) { focused($0, content: content, animated: false) })
        .task(id: session.shown) {
            session.buttonsVisible = false
            guard session.shown else { return }
            if !reduced {
                do { try await Task.sleep(for: .milliseconds(Int(OverviewMotion.buttonsDelay))) } catch { return }
            }
            guard !Task.isCancelled else { return }
            session.buttonsVisible = true
        }
        .task(id: session.belowFold) { await session.grow() }
        .task(id: session.app.id) {
            // Load the cached details or fetch them now; media images load where they are displayed.
            if session.details == nil, let details = await metadata.loadDetails(session.app) {
                withAnimation(.easeOut(duration: 0.3)) { session.details = details }
            }
            session.detailsSettled = true
        }
    }

    // MARK: Page

    /// [side]: what stands on the unfolded iPhone Duo's panel instead of here.
    private func page(_ content: OverviewContent?, side: OverviewDuoPlan?) -> some View {
        let start = layout.side + stage.safe.leading, duo = layout.duo != nil
        return ScrollView(.vertical, showsIndicators: false) {
            VStack(alignment: .leading, spacing: 0) {
                if duo { duoFirstPage(content).erased() } else { header(content) }
                // A compact header's ratings and stats open the page (the glance strip)
                if layout.compact, !duo, session.belowFold {
                    OverviewPart(order: 1, session: session) {
                        glance(content)
                            .padding(.top, stage.px(70))
                            .onGeometryChange(for: CGRect.self) { $0.frame(in: .named(OverviewRing.space)) } action: {
                                session.sectionFrames[OverviewContent.Section.glance.rawValue] = $0
                            }
                            .transition(.opacity.animation(Motion.fastOutSlowIn(Motion.fade)))
                            .modifier(PageLeave(shown: session.shown))
                    }
                }
                if let content, session.belowFold {
                    if duo, side?.facts == nil, !session.duoMemo.factsFirst { duoFacts(content) }
                    // A tablet shows About and the launch trailer in its band under the header (OverviewBand): the page lists every
                    // other section, Screenshots and videos included (owner, 2026-12-19)
                    let sections = duo ? duoSections(content, side: side) : OverviewContent.pageSections(content.sections, banded: layout.band != nil)
                    ForEach(Array(sections.enumerated()), id: \.element) { index, section in
                        OverviewPart(order: index + 2, session: session) {
                            sectionView(section, content: content)
                                .erased()
                                .padding(.top, stage.px(OverviewDuoSize.section(layout.duo)))
                                .onGeometryChange(for: CGRect.self) { $0.frame(in: .named(OverviewRing.space)) } action: {
                                    session.sectionFrames[section.rawValue] = $0
                                }
                                // On iPhone Duo's panel it is no part of the page: back from there it is where the page lays it out then
                                .onDisappear { if duo { session.sectionFrames[section.rawValue] = nil } }
                                // GameOverview.kt:326–333: sections fade only after the flight lands.
                                .transition(duo ? .duoEnters(Motion.fastOutSlowIn(Motion.fade)) : .opacity.animation(Motion.fastOutSlowIn(Motion.fade)))
                                .modifier(PageLeave(shown: session.shown))
                        }
                    }
                    OverviewPart(order: sections.count + 2, session: session) {
                        credit.duoTravel("credit").padding(.top, stage.px(80))
                            .transition(.opacity.animation(Motion.fastOutSlowIn(Motion.fade)))
                            .modifier(PageLeave(shown: session.shown))
                    }
                }
            }
            .erased()
            .padding(.leading, stage.px(start))
            .padding(.trailing, stage.px(layout.side + stage.safe.trailing))
            // The last line scrolls up into the content area, clear of the hint bar (80 px more than the area's
            // bottom; GameOverview.kt `END_ROOM`)
            .padding(.bottom, stage.px(stage.contentArea().bottom + 80))
            .frame(maxWidth: .infinity, alignment: .leading)
            // Touch shows its focus too: a first tap only focuses (focus-first), and the ring says so
            .overviewRingHost(session.ring, hidden: session.viewer != nil || !session.shown)
            .erased()
            // iPhone Duo: the page's rise and sink are its content's. The scroll view itself jumped the whole way in one frame as the page
            // closed (iOS 27.2, 40 frames a second of a recording)
            .animation(travelling ? nil : session.shown ? OverviewMotion.settle : .timingCurve(0.65, 0, 0.35, 1, duration: OverviewMotion.pageSink / 1000)) {
                $0.offset(y: session.shown || reduced || self.duo == nil ? 0 : stage.px(OverviewMotion.pageRise))
            }
            .duoRoom(Self.room, cut, window: self.duo?.column.origin)
        }
        // The page's mask alone cuts it: on the way to another layout of iPhone Duo its parts may be outside the page (``DuoRoomEdge``)
        .scrollClipDisabled(duo)
        .scrollPosition(Binding(get: { session.position }, set: { session.position = $0 }))
        .erased()
        .onGeometryChange(for: Double.self) { $0.frame(in: .global).minY } action: { globalTop = $0 }
        .onScrollGeometryChange(for: Double.self) { $0.contentOffset.y + $0.contentInsets.top } action: { _, now in
            session.scroll = now
            let left = now >= stage.px(OverviewMotion.cueLeaves)
            if left != session.left { session.left = left }
            art.overviewScroll = max(now, 0) / stage.scale
            let pull = max(-now, 0)
            if pull != session.pull { session.pull = pull }
            session.pullSpeed.add(y: pull, at: ProcessInfo.processInfo.systemUptime)
        }
        .onScrollPhaseChange { old, now, context in
            // Pulling the page down at its top closes the overview: the cover flies back from where the finger left it,
            // at its speed (the content offset's velocity is negative while the page moves down; the scroll view gives
            // none for a release past its top, so the pull's own last moves count too)
            if old == .interacting, now != .interacting, -session.scroll > stage.px(OverviewMotion.pullClose) {
                let tracked = session.pullSpeed.velocity(at: ProcessInfo.processInfo.systemUptime)
                session.release = (pull: session.pull, speed: max(-(context.velocity?.dy ?? 0), tracked, 0))
                onClose()
            }
        }
        // The page fades out under the status bar and at the bottom (`.a-view`'s mask): clear to the zoomed bar's lowest visible
        // pixel, solid from the content area's top, so scrolled content never shows behind the bar at any interface size
        // (GameOverview.kt `pageFade`)
        .mask(alignment: .topLeading) {
            if let duo = self.duo, let cut {
                DuoRoomEdge(name: Self.room, cut: cut, origin: duo.column.origin)
            } else {
                GeometryReader { proxy in
                    let h = max(proxy.size.height, 1)
                    let clearTop = ScreenInsets.headerContent(.statusBar, safeTop: stage.safe.top)
                    let solidTop = stage.contentArea(.statusBar, .hintBar).top
                    LinearGradient(stops: [
                        .init(color: .clear, location: 0), .init(color: .clear, location: stage.px(clearTop) / h),
                        .init(color: .black, location: stage.px(solidTop) / h), .init(color: .black, location: 1 - stage.px(fadeBottom.solid) / h),
                        .init(color: .clear, location: 1 - stage.px(fadeBottom.clear) / h),
                    ], startPoint: .top, endPoint: .bottom)
                }
            }
        }
        .erased()
        .onChange(of: session.focus.focused) { _, now in focused(now, content: content) }
        .environment(\.focusReveal, nil)
        .erased()
    }

    /// The page's elements as they travel on iPhone Duo, and where in the window they are seen: under the header, over the hints.
    private static let room = "page"
    private var cut: DuoCut? {
        duo.map { duo in
            let clear = ScreenInsets.headerContent(.statusBar, safeTop: stage.safe.top), top = stage.contentArea(.statusBar, .hintBar).top, fade = fadeBottom
            let area = duo.column
            return DuoCut(rect: CGRect(x: area.minX, y: area.minY + stage.px(clear), width: area.width, height: area.height - stage.px(clear + fade.clear)),
                          top: stage.px(top - clear), bottom: stage.px(fade.solid - fade.clear))
        }
    }

    /// The focus moved: scroll the focused section to its line and count the streaming numbers when their section appears.
    private func focused(_ id: AnyHashable?, content: OverviewContent?, animated: Bool = true) {
        // An item of iPhone Duo's panel: the page stays where it is
        guard let id = id as? String, content != nil, session.duoMemo.plan?.holds(id) != true else { return }
        let section = sectionOf(id)
        if section == .streaming, !session.streamingOn {
            Task { @MainActor in
                try? await Task.sleep(for: .milliseconds(200))
                session.streamingOn = true
            }
        }
        let k = max(stage.scale, 0.01)
        // An item that travels to its place on iPhone Duo counts where it comes to rest
        let frame = scene.rest(id) ?? session.focus.registeredFrames[AnyHashable(id)]
        if kind == .touch, layout.unfolded, let frame { return show(frame, animated: animated) }
        guard kind != .pointer, kind != .touch else { return }
        let target: Double
        if let section, inBand(section), let frame {
            // The part is in a tablet's band under the header: the page scrolls only as far as it must to show it, keeping the
            // header (GameOverview.kt · revealPart, banded)
            let top = (frame.minY - globalTop + session.scroll) / k
            target = max(OverviewNavigation.reveal(current: session.scroll / k, start: top, end: top + frame.height / k,
                                                   view: stage.height, margin: OverviewNavigation.elementMargin), 0)
        } else if let section, let sectionFrame = session.sectionFrames[section.rawValue] {
            // Stage pixels: the section's frame is in the page's own space, the item's is global (moved by the scroll)
            let itemTop = frame.map { ($0.minY - globalTop + session.scroll) / k } ?? sectionFrame.minY / k
            target = OverviewNavigation.scrollTarget(
                header: false, sectionTop: sectionFrame.minY / k, sectionHeight: sectionFrame.height / k,
                itemTop: itemTop, itemHeight: (frame?.height ?? 0) / k, viewport: stage.height, maximum: .infinity, current: session.scroll / k,
                anchor: OverviewNavigation.sectionAnchor(stage), room: stage.contentArea(.statusBar, .hintBar).height)
        } else {
            target = 0
        }
        let scroll = { session.position.scrollTo(y: stage.px(target)) }
        if reduced || !animated { scroll() } else { withAnimation(.timingCurve(0.16, 1, 0.3, 1, duration: 0.62)) { scroll() } }
    }

    /// A tap on iPhone Duo's unfolded page: what it touched and its ring come out of the page's fade, no further than that.
    private func show(_ frame: CGRect, animated: Bool) {
        let ring = stage.px(OverviewDuoSize.indent), area = stage.contentArea(.statusBar, .hintBar)
        let below = frame.maxY + ring - (globalTop + stage.px(stage.height - area.bottom))
        let above = frame.minY - ring - (globalTop + stage.px(area.top))
        guard below > 1, above > 0 else { return }
        let target = session.scroll + min(below, above)
        withAnimation(reduced || !animated ? nil : .timingCurve(0.16, 1, 0.3, 1, duration: 0.62)) { session.position.scrollTo(y: target) }
    }

    /// The page's viewport top in global points.
    @State private var globalTop = 0.0

    /// [section] stands in a tablet's band under the header (``OverviewBand``: About, with the launch trailer as one of its parts).
    private func inBand(_ section: OverviewContent.Section) -> Bool { (layout.band != nil || layout.duo != nil) && section == .about }

    private func sectionOf(_ id: String) -> OverviewContent.Section? {
        switch id {
        case OverviewNavigation.play, OverviewNavigation.settings: nil
        case OverviewNavigation.glance: .glance
        case OverviewNavigation.summary, OverviewNavigation.story, OverviewNavigation.facts, OverviewNavigation.bandTrailer: .about
        case OverviewNavigation.details: .details
        case OverviewNavigation.streaming: .streaming
        default:
            if id.hasPrefix("ov-media-") { .media } else if id.hasPrefix("ov-link-") { .links } else if id.hasPrefix("ov-similar-") { .similar } else { nil }
        }
    }

    // MARK: Header

    /// The theme's colors, in the light theme legible over the game background under the header (``Legibility/header(_:stage:opacity:hero:luma:)``).
    var headerColors: DelosColors {
        Legibility.header(colors, stage: stage, opacity: heroLook?.opacity, hero: art.hero != nil, luma: art.heroLuma)
    }

    private func header(_ content: OverviewContent?) -> some View {
        let fit = layout
        let data = metadata.data(for: session.app)
        let firstPage = stage.px(stage.height - OverviewSize.headerRoom)
        return ZStack(alignment: .bottom) {
          // The header starts at the content area's top, clear of the status bar by the rule's gap (L1); a tablet's band follows it,
          // the cue's room kept under it (GameOverview.kt · Header)
          VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .top, spacing: stage.px(fit.compact ? OverviewSize.compactCoverGap : OverviewSize.coverGap)) {
                OverviewCover(session: session)
                // A compact header (C, C2) keeps the eyebrow, the title, the tags (C), the ratings where they fit (C) and the buttons;
                // the rest opens the page as the glance strip (GameOverview.kt · Header, ``glance(_:)``)
                // A breathing column (GameOverview.kt · Header, Patterns): the gaps above and below Play and App settings open while
                // either has the focus, so the ratings, tags or title above and the stats below keep the focus air; its top stays
                FocusColumn(gap: OverviewSpacing.headerGap, alignment: .leading) {
                    if let eyebrow = content?.eyebrow {
                        Text(eyebrow.uppercased())
                            .font(DelosFonts.figtree(stage.tpx(15), .bold)).tracking(stage.tpx(15) * 0.16)
                            .foregroundStyle(headerColors.accentText.color)
                            .modifier(Rise(index: 0, delay: OverviewMotion.headerDelay, shown: session.shown))
                    }
                    OverviewTitle(session: session, logo: art.cachedLogo(hostID: session.hostID, app: session.app))
                    if fit.layout != .c2 {
                        tags(data, popping: true).modifier(Rise(index: 1, delay: OverviewMotion.headerDelay, shown: session.shown))
                    }
                    if fit.ratings {
                        ratings(content).modifier(Rise(index: 2, delay: OverviewMotion.headerDelay, shown: session.shown))
                    }
                    buttons(round: fit.roundSettings)
                    if !fit.compact {
                        stats(data)
                            .modifier(Rise(index: 4, delay: OverviewMotion.headerDelay, shown: session.shown))
                    }
                }
                .erased()
                .padding(.top, stage.px(4))
                .frame(width: fit.compact ? stage.px(fit.column) : nil, alignment: .leading)
                .frame(maxWidth: fit.compact ? nil : .infinity, alignment: .leading)
            }
            if let band = fit.band, let content, session.belowFold {
                OverviewPart(order: 1, session: session) {
                    // The band composes with the sections, once the opening has landed, and fades in with them
                    HStack(alignment: .top, spacing: stage.px(OverviewSize.bandColumnsGap)) {
                        Group {
                            if content.sections.contains(.about) { sectionFrame(.about) { sectionView(.about, content: content) } }
                        }
                        .frame(width: stage.px(band.about), alignment: .topLeading)
                        if let trailer = OverviewContent.launchTrailer(content.media) {
                            BandTrailer(session: session, media: content.media, index: trailer, band: band)
                        }
                    }
                    .erased()
                    .padding(.top, stage.px(OverviewSize.bandGap))
                    .transition(.opacity.animation(Motion.fastOutSlowIn(Motion.fade)))
                    // It stands on the first page: it fades out as the page sinks, never left whole until the overview goes
                    .modifier(PageLeave(shown: session.shown))
                }
            }
          }
          .erased()
          .padding(.top, stage.px(stage.contentArea().top))
          .padding(.bottom, stage.px(fit.band != nil ? OverviewSize.cueRoom : 0))
          .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            // The cue names the page's main sections: About · Media · Details · Similar games (none on the shortest stages, C2); a
            // tablet's, the ones below its band (GameOverview.kt `pageSections`)
            let cue = content.map { OverviewContent.pageSections($0.sections, banded: fit.band != nil) }?.compactMap { section -> String? in
                switch section {
                case .media: L("overview_cue_media")
                case .about, .details, .similar: sectionTitle(section)
                case .glance, .streaming, .links: nil
                }
            } ?? []
            if !cue.isEmpty && fit.layout != .c2 {
                // Game info's first-use hint lifts the cue's own row (not the padding under it) above its scrim (GameOverview.kt)
                HintLift(.gameInfo) {
                    HStack(spacing: stage.px(12)) {
                        SymbolView(symbol: Symbols.expandMore, size: 24, color: colors.accentText, filled: true)
                        Text(cue.joined(separator: " · "))
                            .font(DelosFonts.figtree(stage.tpx(20), .semibold)).tracking(stage.tpx(20) * 0.04)
                            .foregroundStyle(colors.text3.color)
                    }
                }
                .padding(.bottom, stage.px(18))
                .modifier(Rise(index: 5, delay: OverviewMotion.cueDelay, shown: session.shown))
                .onAppear { cueShown = true }
                .onDisappear { cueShown = false }
            } else if !cue.isEmpty {
                // The shortest stages (C2) draw no cue; Game info's first-use hint still shows: an empty lift (nothing in sight to point
                // at) puts it at the content area's bottom, pointing down, over the buttons (owner, 2026-12-20; GameOverview.kt)
                HintLift(.gameInfo) { Color.clear.frame(width: 0, height: 0) }
                    .onAppear { cueShown = true }
                    .onDisappear { cueShown = false }
            }
        }
        // A tablet's first page grows to hold its band
        .frame(minHeight: firstPage, maxHeight: fit.band != nil ? nil : firstPage)
        .erased()
    }

    /// Play and App settings: they breathe apart around the focused one (OverviewGaps.BUTTONS, resting at the focus air). [widths]: how wide
    /// each is, nil: as its label needs.
    func buttons(round: Bool, anchor: BreathAnchor = .start, widths: (play: Double, settings: Double)? = nil) -> some View {
        FocusRow(OverviewSpacing.buttonLook, gap: OverviewSpacing.buttonsGap, anchor: anchor) {
            OverviewButton(id: OverviewNavigation.play, focus: session.focus, icon: Symbols.playArrow, label: L("overview_play"), primary: true,
                           active: session.buttonsVisible && session.shown && session.viewer == nil, ringNamespace: buttonRing, width: widths?.play) {
                actions.activate(hostID: session.hostID, app: session.app, focus: libraryFocus)
            }
            .duoTravel(OverviewNavigation.play)
            OverviewButton(id: OverviewNavigation.settings, focus: session.focus, icon: Symbols.settings, label: L("home_menu_settings"), primary: false,
                           active: session.buttonsVisible && session.shown && session.viewer == nil, ringNamespace: buttonRing,
                           round: round, width: widths?.settings) {
                go { actions.navigator.push(.appSettings(hostID: session.hostID, appID: session.app.id), focus: GameSettingsScreen.firstFocus()) }
            }
            .duoTravel(OverviewNavigation.settings, look: round)
        }
        .modifier(Rise(index: 3, delay: OverviewMotion.headerDelay, shown: session.shown))
    }

    /// [content] registered as [section]'s frame on the page (the focus scrolls to it).
    func sectionFrame(_ section: OverviewContent.Section, @ViewBuilder _ content: () -> some View) -> some View {
        content().onGeometryChange(for: CGRect.self) { $0.frame(in: .named(OverviewRing.space)) } action: {
            session.sectionFrames[section.rawValue] = $0
        }
    }

    /// The header's tags: up to two genres and two themes (as on the dashboard), then HDR; [popping]: each chip pops in after the
    /// one before as its row rises (GameOverview.kt `HeaderTags`).
    /// [limit]: how many genres and themes there is room for.
    /// [completion]: HowLongToBeat's chip, where the stat row has no room for it.
    func tags(_ data: GameMetadata?, popping: Bool, limit: (genres: Int, themes: Int) = (2, 2), completion: CompletionLength? = nil) -> some View {
        let genres = GameTags.topGenres(data?.candidate?.genres.filter { !$0.name.isEmpty } ?? [], steamTags: data?.steamTags ?? [], limit: max(limit.genres, 2))
        let themes = GameTags.topThemes(data?.candidate?.themes.filter { !$0.name.isEmpty } ?? [], steamTags: data?.steamTags ?? [], limit: max(limit.themes, 2))
        let genreTags = Array(genres.prefix(limit.genres)), themeTags = Array(themes.prefix(limit.themes))
        let tagStart = OverviewMotion.headerDelay + OverviewMotion.headerStagger
        let active = popping ? session.shown : true
        return WrapLayout(spacing: stage.px(OverviewSpacing.tagGap)) {
            ForEach(Array(genreTags.enumerated()), id: \.element.id) { index, genre in
                OverviewTag(icon: TagLook.genreIcon(genre.id), label: TagLook.genreName(genre), genre: true)
                    .duoTravel("genre-\(genre.id)")
                    .modifier(ChipPop(active: active, delay: tagStart + Double(index) * OverviewMotion.headerStagger))
            }
            ForEach(Array(themeTags.enumerated()), id: \.element.id) { index, theme in
                OverviewTag(icon: TagLook.themeIcon(theme.id), label: TagLook.themeName(theme))
                    .duoTravel("theme-\(theme.id)")
                    .modifier(ChipPop(active: active, delay: tagStart + Double(genreTags.count + index) * OverviewMotion.headerStagger))
            }
            if let completion {
                InfoChip(icon: Symbols.completionTime, label: L("home_chip_hltb", TagLook.completionText(completion)))
                    .duoTravel("tag-length")
                    .modifier(ChipPop(active: active, delay: tagStart + Double(genreTags.count + themeTags.count) * OverviewMotion.headerStagger))
            }
            Group {
                switch data?.hdrBadge {
                case .hdr?: NativeHDRChip()
                case .sdr?: InfoChip(icon: Symbols.sdr, label: "SDR")
                case .unknown?: InfoChip(icon: Symbols.hdrUnknown, label: L("metadata_hdr_unverified"))
                case nil: EmptyView()
                }
            }
            .duoTravel("tag-hdr")
            .modifier(ChipPop(active: active, delay: tagStart + Double(genreTags.count + themeTags.count) * OverviewMotion.headerStagger))
        }
        .environment(\.tagGround, .overview)
    }

    /// The critics' and players' rings and the age rating, each at its own width: what does not fit beside the others goes on the
    /// next line (Android GameOverview.kt `HeaderRatings`, `RatingsFlow`); "loading" or "not available" until the details are there.
    @ViewBuilder func ratings(_ content: OverviewContent?) -> some View {
        if let content {
            Group {
                if layout.duo == .rail || layout.duo == .clamshell {
                    OverviewDuoRatings(content: content, active: session.ratingsOn)
                } else {
                    HeaderRatings(content: content, active: session.ratingsOn)
                }
            }
            .environment(\.delosColors, headerColors)
        } else {
            Text(session.detailsSettled ? L("overview_unavailable") : L("overview_loading"))
                .font(DelosFonts.figtree(stage.tpx(23))).foregroundStyle(headerColors.text3.color)
                .duoTravel("ratings-none")
        }
    }

    /// The streaming stats (as the home's info row) and HowLongToBeat (Android GameOverview.kt `HeaderStats`).
    private func stats(_ data: GameMetadata?) -> some View {
        let texts = PlaytimeTexts(actions.playtime(hostID: session.hostID, appID: session.app.id))
        let completion = data?.completionSeconds.map(CompletionLength.init(seconds:))
        return HStack(spacing: stage.px(36)) {
            statColumn(eyebrow: texts.eyebrowTime, accent: true) {
                HStack(alignment: .firstTextBaseline, spacing: stage.px(8)) {
                    Text(texts.full.number).font(DelosFonts.figtree(stage.tpx(31), .bold)).monospacedDigit().foregroundStyle(colors.text.color)
                    Text(texts.full.unit).font(DelosFonts.figtree(stage.tpx(21), .semibold)).foregroundStyle(headerColors.text2.color)
                }
            }
            Rectangle().fill(colors.accent.opacity(0.7).color).frame(width: stage.px(2), height: stage.px(38))
            statColumn(eyebrow: texts.eyebrowLast, accent: false) {
                Text(texts.last).font(DelosFonts.figtree(stage.tpx(24), .semibold)).foregroundStyle(headerColors.text2.color)
            }
            if let completion {
                Rectangle().fill(colors.text3.opacity(0.4).color).frame(width: stage.px(2), height: stage.px(38))
                statColumn(eyebrow: "HowLongToBeat".uppercased(), accent: false) {
                    Text(TagLook.completionText(completion)).font(DelosFonts.figtree(stage.tpx(24), .semibold)).foregroundStyle(headerColors.text2.color)
                }
            }
        }
        .textShadow(color: .black.opacity(0.6), radius: stage.px(4), y: stage.px(2), themed: true)
    }

    /// The glance strip under a compact header (C, C2; audit P1 #9, Android GameOverview.kt `GlanceSection`): the stat row, the
    /// ratings where the header has no room for them, the tags too on the shortest stages (C2). Its first row is its focus stop, so the D-pad passes through it on the way from Play
    /// to About.
    private func glance(_ content: OverviewContent?) -> some View {
        let data = metadata.data(for: session.app)
        return VStack(alignment: .leading, spacing: stage.px(24)) {
            if layout.layout == .c2 { tags(data, popping: false) }
            OverviewFocusable(id: OverviewNavigation.glance, focus: session.focus, corner: 18, pad: 14, scale: 1) {
                if layout.ratings { stats(data) } else { ratings(content) }
            } action: {}
            if !layout.ratings { stats(data) }
        }
    }


    private func statColumn<V: View>(eyebrow: String, accent: Bool, @ViewBuilder value: () -> V) -> some View {
        VStack(alignment: .leading, spacing: stage.px(2)) {
            Text(eyebrow).font(DelosFonts.figtree(stage.tpx(14), .bold)).tracking(stage.tpx(14) * 0.16)
                .foregroundStyle((accent ? headerColors.accentText : headerColors.text3).color)
                // Its line's height at its own size, so the stat row stays as high where the smallest text raises the capitals
                .frame(height: stage.px(14 * 1.2))
                .offset(y: stage.px((14 - stage.textStagePx(14)) * 0.35))
            value()
        }
    }

    // MARK: Sections

    private func sectionTitle(_ section: OverviewContent.Section) -> String {
        switch section {
        case .glance: ""
        case .about: L("overview_section_about")
        case .media: L("overview_section_media")
        case .details: L("overview_section_details")
        case .streaming: L("overview_section_streaming")
        case .links: L("overview_section_links")
        case .similar: L("overview_section_similar")
        }
    }

    private func sectionIcon(_ section: OverviewContent.Section) -> String {
        switch section {
        case .glance: ""
        case .about: Symbols.overviewAbout
        case .media: Symbols.overviewMedia
        case .details: Symbols.overviewDetails
        case .streaming: Symbols.overviewStreaming
        case .links: Symbols.overviewLinks
        case .similar: Symbols.overviewSimilar
        }
    }

    @ViewBuilder func sectionView(_ section: OverviewContent.Section, content: OverviewContent) -> some View {
        // Unfolded iPhone Duo's sections keep room for a focused one's ring (``OverviewDuoSize/indent``); the rows of pictures run to the edges
        let indent = stage.px(layout.indent)
        VStack(alignment: .leading, spacing: stage.px(layout.unfolded ? layout.indent + 24 : 28)) {
            // About's heading: Game info's hint's alternate anchor, lifted while the cue is below a tablet's screen; iPhone Duo's page has no
            // cue, the hint points at the heading
            HintLift(.gameInfo, alternate: layout.duo == nil, enabled: section == .about) {
            HStack(spacing: stage.px(14)) {
                SymbolView(symbol: sectionIcon(section), size: 32, color: colors.accent2Text)
                Text(sectionTitle(section)).font(DelosFonts.unbounded(stage.tpx(30), .semibold)).foregroundStyle(colors.text.color)
                if section == .media {
                    Text("\(content.media.count)").font(DelosFonts.figtree(stage.tpx(15), .bold)).foregroundStyle(colors.text3.color)
                        .padding(.leading, stage.px(6))
                }
            }
            }
            .duoTravel("head-\(section.rawValue)", size: 30)
            .padding(.leading, indent)
            switch section {
            case .glance: EmptyView()
            case .about: about(content).padding(.horizontal, indent)
            case .media: OverviewCarousel(session: session, media: content.media)
            case .details: detailsCard(content).padding(.horizontal, indent)
            case .streaming: streamingCard(content).padding(.horizontal, indent)
            case .links: links(content).padding(.horizontal, indent)
            case .similar: similar(content)
            }
        }
    }

    /// The page's content width (the stage less its sides: 150 px, 72 on a compact layout).
    var pageWidth: Double { stage.width - 2 * layout.side - stage.safe.leading - stage.safe.trailing }

    /// The width of a section's content.
    private var sectionWidth: Double { pageWidth - 2 * layout.indent }

    /// The header's layout (``OverviewHeaderFit``) as the body last measured it.
    var layout: OverviewHeaderFit { headerMemo.fit }

    private func about(_ content: OverviewContent) -> some View {
        // The facts card stacks under the summary where the summary would get less than 640 beside it (OverviewSize.aboutStacked);
        // in a tablet's band beside the gallery it always does (GameOverview.kt · AboutSection, inBand)
        // As wide as its longest label needs: a phone's smallest text is larger than the design's ("DEVELOPE-R", 2027-01-01)
        let factsWidth = max(OverviewSize.factsW, OverviewDuoMeasure.factsLeast(content.facts, stage: stage))
        let stacked = layout.band != nil || layout.compact && OverviewSize.aboutStacked(sectionWidth, facts: factsWidth)
        let layout = stacked ? AnyLayout(VStackLayout(alignment: .leading, spacing: stage.px(OverviewSize.aboutGap)))
            : AnyLayout(HStackLayout(alignment: .top, spacing: stage.px(OverviewSize.aboutGap)))
        let textSize = self.layout.duo == .rail ? OverviewDuoSize.summary : 28, lines = sectionWidth / textSize
        return layout {
            VStack(alignment: .leading, spacing: 0) {
                // The summary and the opened storyline are one text: the focus ring takes both in (owner, 2026-12-14: it framed
                // the summary alone; GameOverview.kt AboutSection)
                if content.details.summary != nil {
                    OverviewFocusable(id: OverviewNavigation.summary, focus: session.focus, corner: 18, pad: OverviewSpacing.summaryPad, scale: 1) {
                        aboutText(content)
                    } action: {}
                    .duoTravel(OverviewNavigation.summary, look: lines, size: textSize)
                } else {
                    aboutText(content).duoTravel(OverviewNavigation.summary, look: lines, size: textSize)
                }
                if content.details.storyline != nil {
                    OverviewFocusable(id: OverviewNavigation.story, focus: session.focus, corner: 26, pad: 0, scale: OverviewSpacing.storyScale) {
                        HStack(spacing: stage.px(10)) {
                            SymbolView(symbol: Symbols.expandMore, size: 24, color: colors.text)
                                .rotationEffect(.degrees(session.storyOpen ? 180 : 0))
                            Text(session.storyOpen ? L("overview_show_less") : L("overview_read_story"))
                                .font(DelosFonts.figtree(stage.tpx(21), .bold)).foregroundStyle(colors.text.color)
                        }
                        .padding(.horizontal, stage.px(22))
                        .frame(height: stage.px(52))
                        .background(GlassShape(Capsule(), tint: RGBA(red: 1, green: 1, blue: 1, alpha: 0.06), share: 1).overlay(Capsule().strokeBorder(colors.line.color, lineWidth: stage.px(1))))
                    } action: {
                        withAnimation(reduced ? .easeOut(duration: 0.28) : .timingCurve(0.16, 1, 0.3, 1, duration: 0.6)) { session.storyOpen.toggle() }
                    }
                    .duoTravel(OverviewNavigation.story)
                    .padding(.top, stage.px(OverviewSpacing.storyGap))
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            // iPhone Duo's facts have a place of their own (GameOverviewDuo.swift)
            if !content.facts.isEmpty, self.layout.duo == nil {
                OverviewFocusable(id: OverviewNavigation.facts, focus: session.focus, corner: 34, pad: 8, scale: 1) {
                    FactsCard(facts: content.facts)
                        .frame(width: stacked ? nil : stage.px(factsWidth), alignment: .leading)
                        .frame(maxWidth: stacked ? stage.px(OverviewSize.factsStackedMax) : nil, alignment: .leading)
                        .background(OverviewCard())
                } action: {}
            }
        }
    }

    /// The summary and, opened, the storyline under it.
    private func aboutText(_ content: OverviewContent) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            if let summary = content.details.summary {
                let size = layout.duo == .rail ? OverviewDuoSize.summary : 28
                Text(summary).font(DelosFonts.figtree(stage.tpx(size))).lineSpacing(stage.px(size * 0.5) - stage.px(6))
                    .foregroundStyle(colors.text.color)
                    .fixedSize(horizontal: false, vertical: true)
            }
            if let story = content.details.storyline {
                let size = layout.duo == .rail ? OverviewDuoSize.summary : 27
                Text(story).font(DelosFonts.figtree(stage.tpx(size))).lineSpacing(stage.px(size * 0.5) - stage.px(6))
                    .foregroundStyle(colors.text2.color)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.top, stage.px(22))
                    .modifier(StoryReveal(open: session.storyOpen ? 1 : 0, fade: stage.px(StoryReveal.fade)))
                    // The text fades in as it opens, and out faster as it closes (owner, 2026-12-14: the cut edge's fade alone
                    // ended in a jump to full opacity)
                    .animation(reduced ? .easeOut(duration: Motion.fade / 1000) : Motion.out(session.storyOpen ? 600 : 420)) {
                        $0.opacity(session.storyOpen ? 1 : 0)
                    }
            }
        }
    }

    private func detailsCard(_ content: OverviewContent) -> some View {
        // Two columns while each keeps 380 inside the card (OverviewSize.detailsColumns)
        OverviewDetails(session: session, groups: layout.duo == nil ? content.groups : duoGroups(content),
                        // Upright the header has the first
                        ageRatings: layout.duo == .tall ? Array(content.ageRatings.dropFirst()) : content.ageRatings,
                        columns: !layout.compact || OverviewSize.detailsColumns(sectionWidth) == 2 ? 2 : 1)
    }

    private func streamingCard(_ content: OverviewContent) -> some View {
        let playtime = actions.playtime(hostID: session.hostID, appID: session.app.id)
        let texts = PlaytimeTexts(playtime)
        let hours = Double(playtime.totalSeconds) / 3600
        let completion = metadata.data(for: session.app)?.completionSeconds
        let share = OverviewContent.completionShare(streamedSeconds: playtime.totalSeconds, completionSeconds: completion)
        let on = session.streamingOn
        // The three parts stack where one would get less than 420 (OverviewSize.streamingStacked)
        let layout = self.layout.compact && OverviewSize.streamingStacked(sectionWidth) ? AnyLayout(VStackLayout(alignment: .leading, spacing: stage.px(OverviewSize.streamingGap)))
            : AnyLayout(HStackLayout(alignment: .bottom, spacing: stage.px(OverviewSize.streamingGap)))
        return OverviewFocusable(id: OverviewNavigation.streaming, focus: session.focus, corner: 34, pad: 8, scale: 1) {
            layout {
                VStack(alignment: .leading, spacing: 0) {
                    eyebrow(texts.eyebrowTime, accent: true)
                    HStack(alignment: .firstTextBaseline, spacing: stage.px(10)) {
                        CountUpText(value: on ? hours : 0, decimals: hours < 10 ? 1 : 0, font: DelosFonts.unbounded(stage.tpx(54), .bold), color: colors.text.color)
                            .animation(reduced ? nil : .timingCurve(0.16, 1, 0.3, 1, duration: OverviewMotion.ratings / 1000), value: on)
                        Text(LPlural("playtime_unit_hours", max(Int(hours.rounded()), 2))).font(DelosFonts.figtree(stage.tpx(25), .semibold)).foregroundStyle(colors.text2.color)
                    }
                    note(L("overview_streaming_note"))
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                VStack(alignment: .leading, spacing: 0) {
                    eyebrow(texts.eyebrowLast, accent: false)
                    Text(texts.last).font(DelosFonts.unbounded(stage.tpx(40), .bold)).foregroundStyle(colors.text.color)
                        // One line, an ellipsis where a localized "3 weeks ago" is wider than a third of the card (never cut after a word)
                        .lineLimit(1).truncationMode(.tail)
                    note(runningOn.map { L("overview_running_on", $0) } ?? " ")
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                if let completion, let share {
                    VStack(alignment: .leading, spacing: 0) {
                        eyebrow(L("overview_hltb_all"), accent: false)
                        Text(TagLook.completionText(CompletionLength(seconds: completion))).font(DelosFonts.unbounded(stage.tpx(40), .bold)).foregroundStyle(colors.text.color)
                            .lineLimit(1).truncationMode(.tail)
                        FillBar(value: share, active: on).padding(.top, stage.px(18))
                        note(L("overview_hltb_share", "\(texts.full.number) \(texts.full.unit)", share))
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
            }
            .padding(.horizontal, stage.px(40))
            .padding(.vertical, stage.px(36))
            .duoInk()
            .background { DuoSurface { OverviewCard() } }
        } action: {}
        .duoTravel(OverviewNavigation.streaming, look: sectionWidth, surface: true)
    }

    private func eyebrow(_ text: String, accent: Bool) -> some View {
        Text(text.uppercased()).font(DelosFonts.figtree(stage.tpx(15), .bold)).tracking(stage.tpx(15) * 0.16)
            .foregroundStyle((accent ? colors.accentText : colors.text3).color)
            .padding(.bottom, stage.px(8))
    }

    private func note(_ text: String) -> some View {
        Text(text).font(DelosFonts.figtree(stage.tpx(21))).foregroundStyle(colors.text3.color).padding(.top, stage.px(14)).lineLimit(1)
    }

    private func links(_ content: OverviewContent) -> some View {
        WrapLayout(spacing: stage.px(OverviewSpacing.linkGap)) {
            ForEach(Array(content.links.enumerated()), id: \.element.id) { index, link in
                OverviewFocusable(id: OverviewNavigation.link(index), focus: session.focus, corner: 32, pad: 0, scale: OverviewSpacing.linkScale) {
                    HStack(spacing: stage.px(14)) {
                        SymbolView(symbol: linkIcon(link.kind), size: 28, color: colors.accent2Text)
                        Text(linkName(link)).font(DelosFonts.figtree(stage.tpx(23), .semibold)).foregroundStyle(colors.text.color)
                        SymbolView(symbol: Symbols.linkOpenExternal, size: 21, color: colors.text3)
                    }
                    .padding(.horizontal, stage.px(24))
                    .frame(height: stage.px(64))
                    .background(GlassShape(Capsule(), tint: RGBA(red: 1, green: 1, blue: 1, alpha: 0.06), share: 1).overlay(Capsule().strokeBorder(colors.line.color, lineWidth: stage.px(1))))
                } action: {
                    openURL(link.url)
                }
                .duoTravel(OverviewNavigation.link(index))
            }
        }
    }

    private func linkIcon(_ kind: OverviewContent.Link.Kind) -> String {
        switch kind {
        case .steam: Symbols.steam
        case .official: Symbols.websiteOfficial
        case .gog, .epic: Symbols.websiteStore
        case .wikipedia: Symbols.websiteWiki
        case .twitch, .youtube: Symbols.websiteVideo
        case .discord, .other: Symbols.overviewLinks
        }
    }

    private func linkName(_ link: OverviewContent.Link) -> String {
        switch link.kind {
        case .official: L("overview_official_site")
        case .steam: "Steam"
        case .gog: "GOG"
        case .epic: "Epic Games Store"
        case .wikipedia: "Wikipedia"
        case .twitch: "Twitch"
        case .youtube: "YouTube"
        case .discord: "Discord"
        case .other: link.typeName ?? link.url.host() ?? link.url.absoluteString
        }
    }

    private func similar(_ content: OverviewContent) -> some View {
        let side = layout.side + stage.safe.leading
        return ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: stage.px(OverviewSpacing.similarGap)) {
                ForEach(Array(content.similar.enumerated()), id: \.element.id) { index, game in
                    OverviewFocusable(id: OverviewNavigation.similar(index), focus: session.focus, corner: SimilarCover.corner, pad: 0, scale: OverviewSpacing.similarScale) {
                        SimilarCover(hostID: session.hostID, game: game)
                    } action: {
                        if let app = game.app { onJump(app) } else { actions.toasts.show(L("overview_not_in_library", game.name), icon: Symbols.info) }
                    }
                    .duoTravel(OverviewNavigation.similar(index), look: 0)
                    .id("ov-similar-\(index)")
                }
            }
            .padding(.horizontal, stage.px(side + layout.indent))
            .anchoredRowContent(similarRow)
        }
        .anchoredRow(similarRow, position: similarPosition)
        .scrollClipDisabled()
        .overviewAnchorRow()
        .padding(.horizontal, -stage.px(side))
        // The focus growth's and the ring's room lies outside the scroll view (its clip is off): the wheel scrolls the row only
        // over its covers, anywhere else the page
        .padding(.vertical, stage.px(24))
        .onChange(of: session.focus.focused) { _, now in
            guard kind != .pointer, kind != .touch, !session.focus.pointerMoved,
                  let id = now as? String, id.hasPrefix("ov-similar-"),
                  let index = Int(id.dropFirst("ov-similar-".count)) else { return }
            revealSimilar(index, animated: true)
        }
        .task {
            // Back on the page from iPhone Duo's panel with the focus on one of them
            guard duo != nil, kind != .touch, let index = content.similar.indices.first(where: { session.focus.focused == AnyHashable(OverviewNavigation.similar($0)) }) else { return }
            try? await Task.sleep(for: .milliseconds(32))
            revealSimilar(index, animated: false)
        }
    }

    private func revealSimilar(_ index: Int, animated: Bool) {
        similarRow.anchor(at: stage.px(Double(index) * (SimilarCover.width * layout.pictureScale(stage) + OverviewSpacing.similarGap)), unit: stage.scale,
                          reduced: reduced || !animated)
    }

    @State private var similarPosition = RowPosition(ScrollPosition(x: 0))
    @State private var similarRow = RowAnchor()

    private var credit: some View {
        HStack(spacing: stage.px(10)) {
            SymbolView(symbol: Symbols.info, size: 22, color: colors.text3)
            Text(L("overview_credit")).font(DelosFonts.figtree(stage.tpx(18))).foregroundStyle(colors.text3.color)
        }
    }

}

/// The details' card: the groups of tags in [columns] columns [gap] apart (stage px), one stop of the focus.
struct OverviewDetails: View {
    let session: OverviewSession
    let groups: [OverviewContent.DetailGroup]
    let ageRatings: [GameDetails.AgeRating]
    let columns: Int
    var gap = OverviewSize.detailsGap
    @Environment(GameMetadataModel.self) private var metadata
    @Environment(\.stage) private var stage
    @Environment(\.duo) private var duo
    @Environment(\.delosColors) private var colors

    var body: some View {
        let candidate = metadata.data(for: session.app)?.candidate
        OverviewFocusable(id: OverviewNavigation.details, focus: session.focus, corner: 34, pad: 8, scale: 1) {
            grid { group in
                    VStack(alignment: .leading, spacing: stage.px(12)) {
                        Text(OverviewContent.title(group.kind).uppercased()).font(DelosFonts.figtree(stage.tpx(15), .bold)).tracking(stage.tpx(15) * 0.16)
                            .foregroundStyle(colors.text3.color)
                        if group.kind == .ageRatings {
                            // On iPhone Duo never wider than the column: long descriptors ran out of the card
                            let lines = duo == nil ? AnyLayout(WrapLayout(spacing: stage.px(OverviewSpacing.badgeGap)))
                                : AnyLayout(RatingsFlow(gap: stage.px(OverviewSpacing.badgeGap), lineGap: stage.px(16)))
                            lines {
                                ForEach(ageRatings, id: \.organization) { AgeBadge(rating: $0) }
                            }
                        } else {
                            WrapLayout(spacing: stage.px(OverviewSpacing.tagGap)) {
                                ForEach(group.values, id: \.self) { value in
                                    OverviewTag(icon: icon(group.kind, value, candidate: candidate), label: value, genre: group.kind == .genres, onCard: true)
                                }
                            }
                        }
                    }
            }
            .padding(.horizontal, stage.px(OverviewSize.cardPad))
            .padding(.vertical, stage.px(36))
            .duoInk()
            .background { DuoSurface { OverviewCard() } }
        } action: {}
        .duoTravel(OverviewNavigation.details, look: [AnyHashable(stage.width), columns, gap, groups.map(\.kind)], surface: true)
    }

    /// The groups in their columns.
    @ViewBuilder private func grid(@ViewBuilder _ cell: @escaping (OverviewContent.DetailGroup) -> some View) -> some View {
        if duo == nil {
            LazyVGrid(columns: columns == 2
                        ? [GridItem(.flexible(), spacing: stage.px(gap), alignment: .topLeading), GridItem(.flexible(), alignment: .topLeading)]
                        : [GridItem(.flexible(), alignment: .topLeading)],
                      alignment: .leading, spacing: stage.px(30)) {
                ForEach(groups, id: \.kind, content: cell)
            }
        } else {
            // A lazy grid is empty while the card travels outside the page's new bounds
            VStack(alignment: .leading, spacing: stage.px(30)) {
                ForEach(Array(stride(from: 0, to: groups.count, by: columns)), id: \.self) { row in
                    HStack(alignment: .top, spacing: stage.px(gap)) {
                        ForEach(row..<row + columns, id: \.self) { at in
                            Group { if at < groups.count { cell(groups[at]) } else { Color.clear.frame(height: 0) } }.frame(maxWidth: .infinity, alignment: .topLeading)
                        }
                    }
                }
            }
        }
    }

    private func icon(_ kind: OverviewContent.DetailGroup.Kind, _ value: String, candidate: MetadataCandidate?) -> String? {
        switch kind {
        case .genres: candidate?.genres.first { OverviewContent.genreName($0.name) == value }.map { TagLook.genreIcon($0.id) } ?? Symbols.genreUnknown
        case .themes: candidate?.themes.first { $0.name == value }.map { TagLook.themeIcon($0.id) } ?? Symbols.genreUnknown
        case .modes: value.lowercased().hasPrefix("single") ? Symbols.modeSingle : Symbols.modeMulti
        case .perspectives: Symbols.perspective
        case .platforms: value == "PC" || value == "Linux" ? Symbols.desktopWindows : value == "Mac" ? Symbols.platformMac : Symbols.platformConsole
        case .multiplayer: Symbols.group
        case .languages: Symbols.language
        case .keywords, .ageRatings: nil
        }
    }
}

/// A card of the overview (`.a-card.glass`): on the page ([glassFlat]) its tint alone, the backdrop being blurred already;
/// elsewhere Liquid Glass (or a material before it).
struct OverviewCard: View {
    var corner = 34.0
    @Environment(\.delosColors) private var colors
    @Environment(\.stage) private var stage
    @Environment(\.glassFlat) private var flat

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: stage.px(corner), style: .continuous)
        let tint = Self.tint(colors)
        ZStack {
            if flat {
                shape.fill(tint.color)
            } else if LightLook.on {
                GlassShape(shape, tint: tint, role: .panel)
            } else if #available(iOS 26, tvOS 26, macOS 26, *) {
                GlassShape(shape, tint: tint, role: .panel)
            } else {
                shape.fill(.ultraThinMaterial)
                shape.fill(tint.color)
            }
            shape.strokeBorder(Color.white.opacity(0.1), lineWidth: stage.px(1))
        }
        // No drop shadow: the glass's edge and rim set it apart, as every large glass surface (G1)
    }

    /// The prototype's navy in the dark theme, the surface colour in the light one (OverviewParts.kt:349).
    static func tint(_ colors: DelosColors) -> RGBA {
        colors.dark ? colors.inPalette(RGBA(red: 22 / 255, green: 32 / 255, blue: 60 / 255, alpha: 0.46)) : colors.surface
    }
}

/// A focusable element of the overview: a ``FocusItem`` of the overview's focus model, with its focus scale and the ring.
/// Touch is focus-first: a tap on an element without the focus only focuses it.
struct OverviewFocusable<Content: View>: View {
    let id: String
    let focus: FocusModel
    let corner: Double
    let pad: Double
    let scale: Double
    @ViewBuilder let content: () -> Content
    let action: @MainActor () -> Void
    @Environment(\.duoLeaves) private var leaves

    var body: some View {
        if leaves == nil {
            FocusItem(id: id, model: focus, action: action, tap: { wasFocused in if wasFocused { action() } }) { focused in
                OverviewFocusLook(focused: focused, corner: corner, pad: pad, scale: scale, content: content)
            }
        } else {
            content()
        }
    }
}

private struct OverviewFocusLook<Content: View>: View {
    let focused: Bool
    let corner: Double
    let pad: Double
    let scale: Double
    let content: () -> Content
    @Environment(\.reducedMotion) private var reduced
    @Environment(\.pressed) private var pressed
    @State private var hovered = false

    var body: some View {
        content()
            .scaleEffect(focusScale(focused: focused && scale > 1, pressed: pressed, focus: scale))
            // Outside the scale: the ring reads the layout bounds and grows them itself
            .overviewRingTarget(focused: focused, corner: corner, pad: pad, scale: scale)
            .brightness(hovered && !focused ? 0.04 : 0)
            .animation(.focusScale(pressed: pressed, reduced: reduced), value: focused)
            .animation(.focusScale(pressed: pressed, reduced: reduced), value: pressed)
            .pointerHover { hovered = $0 }
    }
}

/// Play and App settings (`.btn`): 76 px pills, Play solid in the main color, App settings glass.
struct OverviewButton: View {
    let id: String
    let focus: FocusModel
    let icon: String
    let label: String
    let primary: Bool
    let active: Bool
    let ringNamespace: Namespace.ID
    /// The icon alone in an 86 px circle, its label read out (C2 where Play and App settings do not fit side by side).
    var round = false
    /// Its width, stage px; nil: its label's.
    var width: Double?
    let action: @MainActor () -> Void
    @Environment(\.delosColors) private var colors
    @Environment(\.stage) private var stage
    @Environment(\.reducedMotion) private var reduced
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.shellArtCover) private var artCover
    @Environment(\.covered) private var asleep

    var body: some View {
        FocusItem(id: id, model: focus, action: action, tap: { wasFocused in if wasFocused { action() } }) { focused in
            DuoSurface {
                HStack(spacing: stage.px(14)) {
                    SymbolView(symbol: icon, size: 32, color: primary ? colors.onFill : colors.text, filled: primary)
                    if !round {
                        Text(label).font(DelosFonts.figtree(stage.tpx(26), .bold)).foregroundStyle((primary ? colors.onFill : colors.text).color).lineLimit(1)
                    }
                }
                .padding(.horizontal, round || width != nil ? 0 : stage.px(54))
                .frame(maxWidth: round || width != nil ? .infinity : nil, minHeight: stage.px(OverviewSpacing.buttonHeight), maxHeight: stage.px(OverviewSpacing.buttonHeight))
                .modifier(RoundButtonLabel(round: round, label: label))
                .background {
                    if primary { Capsule().fill(colors.fill.color) }
                    else { GlassShape(Capsule(), tint: colors.surface).overlay(Capsule().strokeBorder(colors.line.color, lineWidth: stage.px(1))) }
                }
                .overlay {
                    // The ring only once the pill itself has risen in (``Rise`` index 3), never ahead of it
                    if focused && active {
                        // A 4 px band 3–7 px outside the pill, the pill's own capsule, the gap in the background's colour: Play is filled with
                        // the ring's own colour, and the two would melt together
                        ZStack {
                            Capsule().strokeBorder(colors.bg.color, lineWidth: stage.px(OverviewSpacing.buttonGap)).padding(stage.px(OverviewSpacing.ring))
                            GlowingBorder(band: OverviewSpacing.ring, glow: primary && reduced ? 22 : 15, scale: OverviewSpacing.buttonScale, rushes: true)
                        }
                        .padding(-stage.px(OverviewSpacing.buttonRingOut))
                            .matchedGeometryEffect(id: "overview-button-ring", in: ringNamespace)
                            .animation(.timingCurve(0.3, 1.22, 0.42, 1, duration: 0.56), value: focused)
                        if primary && scenePhase == .active && artCover?.covers != true && !asleep && !reduced && ControllerGlyphs.shared.kind != .touch { PlayPerimeterSweep() }
                    }
                }
                .animation(.easeOut(duration: 0.24), value: active)
            }
            .frame(width: round ? stage.px(OverviewSize.roundSettings) : width.map { stage.px($0) })
            .modifier(OverviewPillTransform(focused: focused))
            // Its growth and ring are drawn here, not by focusLook: the breathing row takes its look from here (GameOverview.kt)
            .breathingItem(OverviewSpacing.buttonLook, lit: focused)
        }
    }
}

/// A round button's label (a bare badge's), read out though it is not shown.
struct RoundButtonLabel: ViewModifier {
    let round: Bool
    let label: String

    func body(content: Content) -> some View {
        if round { content.accessibilityElement(children: .ignore).accessibilityLabel(label) } else { content }
    }
}

private struct OverviewPillTransform: ViewModifier {
    let focused: Bool
    @Environment(\.pressed) private var pressed
    @Environment(\.reducedMotion) private var reduced

    func body(content: Content) -> some View {
        content
            .scaleEffect(focusScale(focused: focused, pressed: pressed, focus: OverviewSpacing.buttonScale))
            .animation(.focusScale(pressed: pressed, reduced: reduced), value: focused)
            .animation(.focusScale(pressed: pressed, reduced: reduced), value: pressed)
    }
}

/// Play's signature focus (`b.html`, "living gold sweep"): a warm highlight runs around a band just outside the ring once
/// every 5.8 s. Only the gradient turns; the pill, its text and its ring stay put. Not drawn with reduced motion (the
/// ring's static glow stays).
private struct PlayPerimeterSweep: View {
    @Environment(\.delosColors) private var colors
    @Environment(\.stage) private var stage
    @State private var turned = false

    var body: some View {
        GeometryReader { proxy in
            let side = hypot(proxy.size.width, proxy.size.height)
            // `conic-gradient(from 0deg, transparent 120deg, accent 27 % 190deg, #ffe9b8 235deg, accent 67 % 257deg, transparent 290deg)`
            AngularGradient(stops: [
                .init(color: .clear, location: 0),
                .init(color: .clear, location: 120 / 360),
                .init(color: colors.accent.opacity(0.27).color, location: 190 / 360),
                .init(color: RGBA(red: colors.accent.red + (1 - colors.accent.red) * 0.65, green: colors.accent.green + (1 - colors.accent.green) * 0.65,
                                  blue: colors.accent.blue + (1 - colors.accent.blue) * 0.65).color, location: 235 / 360),
                .init(color: colors.accent.opacity(0.67).color, location: 257 / 360),
                .init(color: .clear, location: 290 / 360),
                .init(color: .clear, location: 1),
            ], center: .center, angle: .degrees(-90))
            .frame(width: side, height: side)
            .rotationEffect(.degrees(turned ? 360 : 0))
            .position(x: proxy.size.width / 2, y: proxy.size.height / 2)
        }
        // `.sweep-mask`: a 4 px band 11 px outside the pill
        .mask(Capsule().strokeBorder(lineWidth: stage.px(4)))
        .padding(-stage.px(OverviewSpacing.playReachOut))
        .allowsHitTesting(false)
        .onAppear { withAnimation(.linear(duration: 5.8).repeatForever(autoreverses: false).atEffectPace()) { turned = true } }
    }
}

/// A part of the page below its first screen, there from its turn on (``OverviewSession/parts``). Only this follows the turns, not the page.
struct OverviewPart<Content: View>: View {
    let order: Int
    let session: OverviewSession
    @ViewBuilder let content: () -> Content

    var body: some View { if order <= session.parts { content() } }
}

/// The staggered entrance (`.st`): 18 px up and in with the settle spring (``OverviewMotion/settle``),
/// ``OverviewMotion/headerStagger`` ms apart (at most 8 steps) after [delay]; leaving, it fades in 180 ms
/// (``OverviewMotion/leave``). Reduced motion fades it in over 280 ms from its stagger start.
struct Rise: ViewModifier {
    let index: Int
    let delay: Double
    let shown: Bool
    @Environment(\.reducedMotion) private var reduced
    @Environment(\.stage) private var stage
    @State private var hasEntered = false
    private var sessionExitOffset: Double { hasEntered ? Motion.rise * 0.6 : Motion.rise }

    func body(content: Content) -> some View {
        let wait = (delay + Double(min(index, Motion.staggerCap)) * OverviewMotion.headerStagger) / 1000
        content
            .opacity(shown ? 1 : 0)
            .offset(y: shown || reduced ? 0 : stage.px(sessionExitOffset))
            .animation(!shown ? OverviewMotion.leave : reduced ? OverviewMotion.reducedFade.delay(wait) : OverviewMotion.settle.delay(wait), value: shown)
            .onChange(of: shown) { _, now in if now { hasEntered = true } }
    }
}

/// What of the page does not rise with the header (the glance strip, the sections, the credit, a tablet's band) fades out as the
/// page sinks while the overview closes (GameOverview.kt `pageMotion`, the page's opacity, over ``OverviewMotion/pageFade(reduced:)``),
/// so the whole page has left before the overview goes and nothing of it pops away with it (M1). Opening, these parts fade in by
/// their own transition once the flight has landed.
struct PageLeave: ViewModifier {
    let shown: Bool
    @Environment(\.reducedMotion) private var reduced

    func body(content: Content) -> some View {
        content.animation(shown ? nil : .timingCurve(0.65, 0, 0.35, 1, duration: OverviewMotion.pageFade(reduced: reduced) / 1000)) {
            $0.opacity(shown ? 1 : 0)
        }
    }
}

/// The storyline opening and closing ("Read the story"): its height runs from 0 to the text's by [open], and while
/// text continues below the clipped edge the last [fade] points fade out (as the dashboard row's ends do); fully open,
/// nothing is masked.
struct StoryReveal: ViewModifier, Animatable {
    /// The fade's height, stage pixels.
    static let fade = 90.0
    var open: Double
    let fade: Double
    @State private var full = 0.0
    @Environment(\.edgeBlur) private var edgeBlur
    @Environment(\.stage) private var stage

    nonisolated var animatableData: Double {
        get { open }
        set { open = newValue }
    }

    func body(content: Content) -> some View {
        let shown = full * min(max(open, 0), 1)
        let edge = shown < full - 0.5 ? min(fade, shown) : 0
        content
            .onGeometryChange(for: Double.self) { $0.size.height } action: { full = $0 }
            .frame(height: shown, alignment: .top)
            .clipped()
            // The story box: the text going on below dissolves in the faded edge (``EdgeDissolve``; the storyline's `edgeFade`)
            .edgeDissolve(.fixed(.vertical, start: .none, end: FadeEdge(solid: edge), edgeBlur: edgeBlur, stage: stage))
            .mask(alignment: .top) {
                VStack(spacing: 0) {
                    Rectangle()
                    LinearGradient(colors: [.black, .clear], startPoint: .top, endPoint: .bottom).frame(height: edge)
                }
            }
    }
}

/// The header's cover: exactly the library card's image (the user's SteamGridDB choice, else the default card art, the
/// same decoded bitmap), shown once the flight has landed; it shrinks a little while the page is pulled down.
struct OverviewCover: View {
    let session: OverviewSession
    @Environment(\.stage) private var stage
    /// Its size: the header's fit (``OverviewHeaderFit``; 340 × 510, scaled on a compact layout).
    @Environment(\.overviewLayout) private var layout
    @Environment(\.duoTrip) private var trip

    var body: some View {
        let pull = session.pull / stage.scale
        let rest = CGSize(width: stage.px(layout.cover), height: stage.px(layout.coverHeight)), size = trip?.size(rest) ?? rest
        // The picture in memory at once; its animation plays once the flight has landed (nothing decodes during the motion)
        CardArt(hostID: session.hostID, app: session.app, still: session.coverStill, plays: session.landed)
            .id(GameArt.key(session.hostID, session.app.id))
            .frame(width: size.width, height: size.height)
            .clipShape(RoundedRectangle(cornerRadius: stage.px(30), style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: stage.px(30), style: .continuous).strokeBorder(Color.white.opacity(0.08), lineWidth: stage.px(1)))
            .softShadow(color: .black.opacity(0.7), radius: stage.px(60), y: stage.px(50))
            .scaleEffect(OverviewMotion.pullScale(pull))
            .frame(width: rest.width, height: rest.height, alignment: .topLeading)
            .opacity(session.landed ? 1 : 0)
            .accessibilityHidden(true)
    }
}

/// A game's card art, as its library cover shows it: the SteamGridDB cover (playing when animated, while [plays], the
/// screen's artwork may play and it is on screen), else the PC's box art, else the placeholder art with the title.
/// [still]: the picture already in memory, shown from the first frame.
struct CardArt: View {
    let hostID: String
    let app: HostApp
    let plays: Bool
    private let initialStill: CGImage?
    @Environment(HomeArt.self) private var art
    @Environment(HostStore.self) private var hosts
    @Environment(\.artMotion) private var artMotion
    @Environment(\.displayScale) private var displayScale
    @State private var image: CGImage?
    @State private var animation: AnimatedSource?
    @State private var animating = false
    /// Some of it is on screen (its scroll view's).
    @State private var visible = false
    /// It is large enough for a title (``CoverTitle/shown(_:)``); nil until it is laid out.
    @State private var titled: Bool?
    @Environment(\.duo) private var duo
    @Environment(\.stage) private var stage

    private struct LoadKey: Equatable {
        let art: String
        let titled: Bool?
    }

    /// [onScreen]: a card outside any scroll view (the tablet start card), which no scroll visibility reports, is on screen.
    init(hostID: String, app: HostApp, still: CGImage? = nil, plays: Bool = true, onScreen: Bool = false) {
        self.hostID = hostID
        self.app = app
        self.plays = plays
        initialStill = still
        _image = State(initialValue: still)
        _visible = State(initialValue: onScreen)
    }

    var body: some View {
        GeometryReader { proxy in
            ZStack {
                // Drawn anew on the way between iPhone Duo's layouts it has the picture in memory from the first frame
                if let image = image ?? (duo == nil ? nil : art.cachedCard(hostID: hostID, app: app, wide: false, titled: CoverTitle.shown(proxy.size.width / stage.scale))) {
                    SmallPicture(image, box: proxy.size).scaledToFill()
                        .opacity(animating ? 0 : 1)
                        .overlay {
                            AnimatedArtLayer(source: animation, playing: artMotion && plays && visible,
                                             width: Int(proxy.size.width * displayScale), height: Int(proxy.size.height * displayScale),
                                             covering: $animating)
                        }
                } else {
                    let placeholder = GameArt(hostID: hostID, app: app)
                    PlaceholderArt(hue: placeholder.hue, hue2: placeholder.hue2, icon: placeholder.icon, glyphSize: 320 * proxy.size.width / 300 / 1.13,
                                   glyphRight: -36, glyphTop: 0.24, title: app.title, titleSize: 34 * proxy.size.width / 300,
                                   titleInset: 26, titleBottom: 26, titleFit: true)
                }
            }
            .frame(width: proxy.size.width, height: proxy.size.height)
        }
        .onScrollVisibilityChange(threshold: 0.01) { visible = $0 }
        .onGeometryChange(for: Bool.self) { [scale = stage.scale] in CoverTitle.shown($0.size.width / scale) } action: { titled = $0 }
        .task(id: LoadKey(art: "\(hostID)#\(app.id)#\(art.artwork.revision(hostID: hostID, appID: app.id))#\(art.artwork.enabled)", titled: BundledArtwork.kind(app) == nil ? true : titled)) {
            // DELOS's own entries have their own cover, like in the library (``Cover``)
            if BundledArtwork.kind(app) != nil {
                guard let titled else { return }
                let own = await art.image(hostID: hostID, app: app, kind: .cover, titled: titled)
                if !Task.isCancelled { image = own }
                return
            }
            image = initialStill
            animation = nil
            animating = false
            let cover = art.artwork.enabled ? await art.image(hostID: hostID, appID: app.id, kind: .cover) : nil
            let loaded: CGImage?
            if let cover { loaded = cover }
            else { loaded = await art.boxArt(hostID: hostID, appID: app.id, hosts: hosts) }
            guard !Task.isCancelled else { return }
            image = loaded
            if cover != nil {
                let source = await art.animation(hostID: hostID, app: app, kind: .cover)
                guard !Task.isCancelled else { return }
                animation = source
            }
        }
    }
}

/// A similar game's cover (`.mini-cover`): the library's card art for a game the player owns, with "In library"; IGDB's
/// cover for one outside the library (the lead's decision), else its name on the placeholder art.
struct SimilarCover: View {
    let hostID: String
    let game: OverviewContent.Similar
    /// Its size, stage px; nil: the carousel's.
    var size: CGSize?
    var corner = SimilarCover.corner
    /// "In library" on the cover of a game the player owns.
    var label = true
    /// The badge's plate is dark in every theme.
    @Environment(\.delosOverVideoColors) private var overArt
    @Environment(\.stage) private var stage
    @Environment(\.displayScale) private var displayScale
    @Environment(\.overviewLayout) private var layout

    /// 1.3 times the prototype's 200 × 300 cover with its 20 px corners (owner's decision); scaled with the stage on a compact layout.
    static let width = 260.0, height = 390.0, corner = 26.0
    @Environment(\.duoTrip) private var trip

    var body: some View {
        let rest = CGSize(width: stage.px(size.map { Double($0.width) } ?? Self.width * layout.pictureScale(stage)),
                          height: stage.px(size.map { Double($0.height) } ?? Self.height * layout.pictureScale(stage)))
        // Beside a name it is a part of a card, which does not travel as a picture
        let now = label ? trip?.size(rest) ?? rest : rest
        ZStack(alignment: .topLeading) {
            if let app = game.app {
                CardArt(hostID: hostID, app: app)
            } else if let id = game.coverImageID {
                RemoteImage(url: IGDBImage.url(id, size: .coverBig, retina: displayScale > 1), maxPixels: 800)
            } else {
                let art = GameArt(hostID: hostID, app: HostApp(id: Int(game.id % 100_000), title: game.name))
                PlaceholderArt(hue: art.hue, hue2: art.hue2, icon: art.icon, glyphSize: 273, glyphRight: -31, glyphTop: 0.24,
                               title: game.name, titleSize: 29, titleInset: 21, titleBottom: 21, titleFit: true)
            }
            if game.app != nil, label {
                let text = L("overview_in_library")
                Group {
                    // A small cover has no room for the words: a tick says it (VoiceOver reads the cover's own label)
                    if let size, size.width < 54 + Double(DelosFonts.width(text, DelosFonts.figtreeFont(stage.tpx(17), weight: 700))) / stage.scale + 4 {
                        SymbolView(symbol: Symbols.check, size: 22, color: overArt.accentText)
                            .frame(width: stage.px(38), height: stage.px(38))
                    } else {
                        Text(text)
                            .font(DelosFonts.figtree(stage.tpx(17), .bold)).foregroundStyle(overArt.accentText.color)
                            .padding(.horizontal, stage.px(12)).padding(.vertical, stage.px(5))
                    }
                }
                .background(GlassShape(Capsule(), tint: .overArt(0.6), role: .badge, share: 1))
                .padding(stage.px(15))
            }
        }
        .frame(width: now.width, height: now.height)
        .clipShape(RoundedRectangle(cornerRadius: stage.px(corner), style: .continuous))
        .frame(width: rest.width, height: rest.height, alignment: .topLeading)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(size != nil && game.app != nil ? "\(game.name), \(L("overview_in_library"))" : game.name)
    }
}

/// The title beside the cover (`.a-title`): the game's logo as the dashboard's title box shows it (``HomeArt/logo(hostID:app:)``),
/// else its name in Unbounded 68 px in the gradient of the dashboard's title. It does not fly (owner's decision): the
/// dashboard's fades out where it is and this one fades in here, with the flight (``TitleCrossfade``).
struct OverviewTitle: View {
    let session: OverviewSession
    /// The logo's box and the name's size and width, stage px.
    let box: CGSize
    let size: Double
    let width: Double
    @Environment(HomeArt.self) private var art
    @Environment(\.stage) private var stage
    @Environment(\.delosColors) private var colors
    @Environment(\.artMotion) private var artMotion
    @State private var logo: CGImage?
    @State private var animation: AnimatedSource?
    @Environment(\.duo) private var duo

    init(session: OverviewSession, logo: CGImage?, box: CGSize = CGSize(width: OverviewMotion.logoWidth, height: OverviewMotion.logoHeight),
         size: Double = 68, width: Double = 1150) {
        self.session = session
        self.box = box
        self.size = size
        self.width = width
        _logo = State(initialValue: logo)
    }

    var body: some View {
        Group {
            if let logo {
                let box = CGSize(width: stage.px(box.width), height: stage.px(box.height))
                // The animated logo plays once the flight has landed
                LogoArt(logo: logo, animation: animation, box: box, playing: artMotion && session.landed)
                    .modifier(DuoLogo(logo: duo == nil ? nil : logo, box: box))
                    .frame(width: box.width, height: box.height, alignment: .leading)
                    .accessibilityElement()
                    .accessibilityLabel(session.app.title)
            } else {
                Text(session.app.title)
                    .font(DelosFonts.unbounded(stage.tpx(size), .bold))
                    .lineSpacing(0)
                    .foregroundStyle(LinearGradient(colors: [colors.text.color, colors.accent2.color], startPoint: UnitPoint(x: 0.5, y: 0.3), endPoint: .bottom))
                    .textShadow(color: .black.opacity(0.4), radius: stage.px(14), y: stage.px(6), themed: true)
                    .frame(maxWidth: stage.px(width), alignment: .leading)
                    .fixedSize(horizontal: false, vertical: true)
                    .duoTravel("title", look: duo == nil ? nil : DelosFonts.breaks(session.app.title, DelosFonts.unboundedFont(stage.tpx(size), weight: 700), width: stage.px(box.width)),
                               size: size)
            }
        }
        .modifier(TitleCrossfade(shown: session.shown, here: true))
        .task(id: "\(session.app.id)#\(art.artwork.enabled)") {
            if logo == nil || !art.artwork.enabled { logo = await art.logo(hostID: session.hostID, app: session.app) }
            if logo != nil { animation = await art.animation(hostID: session.hostID, app: session.app, kind: .logo) }
        }
    }
}

/// The logo travels between iPhone Duo's layouts as the picture it is, without the empty part of its box. Nil: no element.
private struct DuoLogo: ViewModifier {
    let logo: CGImage?
    let box: CGSize

    func body(content: Content) -> some View {
        let drawn = logo.map { logo in
            let fit = min(box.width / Double(logo.width), box.height / Double(logo.height))
            return CGSize(width: Double(logo.width) * fit, height: Double(logo.height) * fit)
        }
        content
            .frame(width: drawn?.width, height: drawn?.height)
            .duoTravel(logo == nil ? nil : "title", look: "logo", size: Double(drawn?.height ?? 1))
    }
}

/// The title's crossfade between the dashboard and the overview, by opacity only: the side being left fades out over
/// the first 40 % of the flight, the side arrived at fades in over its last 50 %. [here]: the overview's title (shown
/// while [shown]); else the dashboard's (shown while not).
struct TitleCrossfade: ViewModifier {
    let shown: Bool
    let here: Bool
    @Environment(\.reducedMotion) private var reduced

    func body(content: Content) -> some View {
        let visible = here == shown
        // Out over the first 40 % of the flight, in over its last 50 % (780 ms opening, 640 ms closing)
        let flight = (shown ? OverviewMotion.flight : OverviewMotion.flightBack) / 1000
        content
            .opacity(visible ? 1 : 0)
            .animation(reduced ? .easeOut(duration: 0.24)
                       : visible ? .easeOut(duration: flight * 0.5).delay(flight * 0.5) : .easeIn(duration: flight * 0.4), value: visible)
    }
}

/// The hero behind the overview, as in DELOS for Android (`OverviewBackdrop`): the dashboard's own background shows
/// through at its configured blur, keeps playing when animated, and zooms and drifts with the scroll
/// (``HomeArt/overviewScroll``). Scrolling fades in a deeper render of that same hero over it, more saturated and darker,
/// with the same zoom and drift; the shades under the text (the bottom one, and the left one below the top bar) deepen
/// with it and stay in place. Carousel focus never changes the image source.
struct OverviewBackdrop: View {
    let session: OverviewSession
    @Environment(HomeArt.self) private var art
    @Environment(\.stage) private var stage
    @Environment(\.delosColors) private var colors
    @Environment(\.reducedMotion) private var reduced
    @Environment(\.heroLook) private var look
    @Environment(\.duo) private var duo
    @State private var deepImage: CGImage?

    private struct DeepKey: Equatable {
        let hero: GameArt?
        let blur: Int?
        let area: HeroArea
    }

    /// How much of the theme color its shades lay over the point [x], [y] of the background (0 to 1) while the page is at its top; [height]: the
    /// background's, stage px.
    static func share(_ x: Double, _ y: Double, height: Double, duo: Duo?, dark: Bool) -> Double {
        let shade = OverviewMotion.shade * 0.7, bottom = shade * min(max((y - 0.42) / 0.58, 0), 1)
        let below = duo?.side != nil ? 1 : min(max((y * height - OverviewMotion.shadeTop) / (OverviewMotion.shadeSolid - OverviewMotion.shadeTop), 0), 1)
        let side = below * HeroFade.gradient(duo.map(OverviewDuoSize.shade) ?? [(0, 1), (0.38, 0)], x) * (duo != nil && !dark ? max(shade, OverviewDuoSize.lightShade) : shade)
        return 1 - (1 - bottom) * (1 - side)
    }

    var body: some View {
        let scroll = art.overviewScroll
        let deep = OverviewMotion.deep(scroll)
        let shade = (OverviewMotion.shade + deep * 0.25) * 0.7
        let area = HeroArea.of(stageWidth: stage.width, stageHeight: stage.height)
        // Sized by the screen, never by the pictures (filled pictures are larger than it)
        Color.clear.overlay {
            ZStack {
                if let deepImage, look != nil {
                    Image(decorative: deepImage, scale: 1).resizable().interpolation(.medium)
                        .frame(width: stage.px(area.width), height: stage.px(area.height))
                        .saturation(OverviewMotion.deepSaturation)
                        .colorMultiply(Color(white: OverviewMotion.deepBrightness))
                        .bakedInLightLook()
                        .opacity(deep)
                        .scaleEffect(reduced ? 1 : OverviewMotion.heroZoom(scroll))
                        .offset(y: reduced ? 0 : stage.px(OverviewMotion.heroDrift(scroll)))
                }
                LinearGradient(stops: [.init(color: .clear, location: 0), .init(color: .clear, location: 0.42), .init(color: colors.bg.color, location: 1)],
                               startPoint: .top, endPoint: .bottom)
                    .opacity(shade)
                // The left shade begins under the top bar: clear down to 140 px, whole from 260 px. iPhone Duo's texts reach across the display,
                // on the panel from its top (``OverviewDuoSize/shade(_:)``)
                LinearGradient(stops: duo.map { OverviewDuoSize.shade($0).map { .init(color: colors.bg.opacity($0.share).color, location: $0.at) } }
                                ?? [.init(color: colors.bg.color, location: 0), .init(color: .clear, location: 0.38)],
                               startPoint: .leading, endPoint: .trailing)
                    .mask {
                        LinearGradient(stops: [.init(color: duo?.side == nil ? .clear : .black, location: OverviewMotion.shadeTop / stage.height),
                                               .init(color: .black, location: OverviewMotion.shadeSolid / stage.height)],
                                       startPoint: .top, endPoint: .bottom)
                    }
                    .bakedInLightLook()
                    // The light theme's dark texts need more of it over a dark game background
                    .opacity(duo != nil && !colors.dark ? max(shade, OverviewDuoSize.lightShade) : shade)
            }
        }
        .opacity(session.shown ? 1 : 0)
        .animation(session.shown ? Motion.out(OverviewMotion.heroIn)
                   : .timingCurve(0.65, 0, 0.35, 1, duration: OverviewMotion.heroLeave(reduced: reduced) / 1000), value: session.shown)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .clipped()
        .allowsHitTesting(false)
        .ignoresSafeArea()
        // The backdrop stays on screen across navigation: leaving a scrolled overview (App settings, a stream) eases its zoom
        // and drift back instead of snapping in one frame
        .onDisappear { withAnimation(Motion.fastOutSlowIn(Motion.fade)) { art.overviewScroll = 0 } }
        .task(id: DeepKey(hero: art.hero, blur: look?.blur, area: area)) {
            guard let hero = art.hero, let look else {
                deepImage = nil
                return
            }
            let picture = await art.background(hero, blur: OverviewMotion.deepBlur(from: look.blur), area: area)
            if !Task.isCancelled { deepImage = picture }
        }
    }
}

/// Screenshots and videos (`.a-track`): a full-bleed carousel of 520 × 292 thumbnails that parallax inside their frames;
/// a focused one grows and the carousel brings it in with 150 px of margin. A opens the viewer.
struct OverviewCarousel: View {
    let session: OverviewSession
    let media: [OverviewContent.Media]
    @Environment(\.stage) private var stage
    @Environment(\.reducedMotion) private var reduced
    @Environment(\.delosColors) private var colors
    @Environment(\.overviewLayout) private var layout
    @Environment(\.duo) private var duo
    @State private var position = RowPosition(ScrollPosition(x: 0))
    @State private var row = RowAnchor()

    var body: some View {
        let side = layout.side + stage.safe.leading
        let tall = stage.height > 1200
        ScrollView(.horizontal, showsIndicators: false) {
            // Not lazy: every thumbnail is registered, so the arrows can walk to one past the edge and the row follows
            HStack(spacing: stage.px(OverviewSpacing.mediaGap)) {
                ForEach(Array(media.enumerated()), id: \.element.id) { index, item in
                    OverviewFocusable(id: OverviewNavigation.media(index), focus: session.focus, corner: 22, pad: 0, scale: OverviewSpacing.mediaScale) {
                        thumb(item, tall: tall)
                            .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { session.thumbFrames[item.id] = $0 }
                    } action: {
                        session.viewerMedia = media
                        session.viewerFromBand = false
                        session.viewer = index
                    }
                    .duoTravel(OverviewNavigation.media(index))
                    .id("ov-media-\(index)")
                }
            }
            .padding(.horizontal, stage.px(side + layout.indent))
            .anchoredRowContent(row)
        }
        .anchoredRow(row, position: position)
        .scrollClipDisabled()
        .overviewAnchorRow()
        .padding(.horizontal, -stage.px(side))
        // The focus growth's and the ring's room lies outside the scroll view (its clip is off): the wheel scrolls the row only
        // over its thumbnails, anywhere else the page
        .padding(.top, stage.px(24))
        .padding(.bottom, stage.px(30))
        .onChange(of: session.focus.focused) { _, now in
            guard ControllerGlyphs.shared.kind != .pointer, ControllerGlyphs.shared.kind != .touch, !session.focus.pointerMoved else { return }
            guard let id = now as? String, id.hasPrefix("ov-media-"), let index = Int(id.dropFirst("ov-media-".count)) else { return }
            reveal(index)
        }
        .onChange(of: session.viewer) { _, now in
            // The viewer's index is into its own list: the same item here can sit elsewhere once a video is left out. Opened from
            // a tablet's band, the carousel stays where it is
            guard let now, !session.viewerFromBand, session.viewerMedia.indices.contains(now),
                  let here = media.firstIndex(of: session.viewerMedia[now]) else { return }
            reveal(here, animated: false)
        }
        .task {
            // Back on the page from iPhone Duo's panel with the focus on one of them
            guard duo != nil, ControllerGlyphs.shared.kind != .touch,
                  let index = media.indices.first(where: { session.focus.focused == AnyHashable(OverviewNavigation.media($0)) }) else { return }
            try? await Task.sleep(for: .milliseconds(32))
            reveal(index, animated: false)
        }
        .onChange(of: media.map(\.id)) { _, ids in
            // A video left out: the viewer fades instead of zooming into a place where another thumbnail now is
            let kept = Set(ids)
            session.thumbFrames = session.thumbFrames.filter { kept.contains($0.key) }
        }
    }

    /// The focused thumbnail glides to the row's start (150 px in, the previous one peeking into the fade) as an anchored row
    /// (``RowAnchor``), as the dashboard's covers do; the row aims no further than its end.
    private func reveal(_ index: Int, animated: Bool = true) {
        row.anchor(at: stage.px(Double(index) * (OverviewSpacing.mediaWidth * layout.pictureScale(stage) + OverviewSpacing.mediaGap)), unit: stage.scale, reduced: reduced || !animated)
    }

    private func thumb(_ item: OverviewContent.Media, tall: Bool) -> some View {
        let focused = session.viewer == nil && session.focus.focused == AnyHashable(OverviewNavigation.media(media.firstIndex(of: item) ?? -1))
        return MediaThumb(item: item, tall: tall, focused: focused, reduced: reduced)
    }
}

/// The critics' and players' rings and the age rating, each at its own width: what does not fit beside the others goes on the next
/// line (Android GameOverview.kt `HeaderRatings`, `RatingsFlow`); the rings fill once [active]. Game info's header and a tablet
/// home's details column (``HomeTabletDetails``).
struct HeaderRatings: View {
    let content: OverviewContent
    let active: Bool
    @Environment(\.stage) private var stage
    @Environment(\.delosColors) private var colors

    var body: some View {
        RatingsFlow(gap: stage.px(OverviewRatingsFit.gap), lineGap: stage.px(OverviewRatingsFit.lineGap)) {
            rating(content.critics, label: L("overview_critics"), color: colors.accent, delay: 0, sub: OverviewHeaderMeasure.criticsSub(content))
            rating(content.players, label: L("overview_players"), color: colors.accent2, delay: OverviewMotion.ratingStagger,
                   sub: OverviewHeaderMeasure.playersSub(content))
            AgeBadge(rating: content.ageRatings.first, element: "age")
                .modifier(ChipPop(active: active, delay: OverviewMotion.ratingStagger * 2))
        }
    }

    private func rating(_ rating: OverviewContent.Rating, label: String, color: RGBA, delay: Double, sub: String) -> some View {
        HStack(spacing: stage.px(18)) {
            RatingRing(value: rating.value, size: 104, color: color, active: active, delay: delay).duoTravel("ring-\(label)", size: 104)
            VStack(alignment: .leading, spacing: stage.px(4)) {
                Text(label).font(DelosFonts.figtree(stage.tpx(24), .bold)).foregroundStyle(colors.text.color)
                    .lineLimit(1).truncationMode(.tail)
                Text(sub).font(DelosFonts.figtree(stage.tpx(20))).foregroundStyle(colors.text3.color)
                    .lineLimit(1).truncationMode(.tail)
            }
            .duoTravel("rating-\(label)", look: 1)
        }
        .fixedSize(horizontal: false, vertical: true)
    }
}

/// The facts card's measures, stage px (GameOverview.kt · FactTile).
enum FactTile {
    static let cardPad = 24.0
    static let gap = 14.0
    static let padV = 18.0
    static let padH = 20.0
    static let radius = 22.0
    static let disc = 48.0
    static let icon = 24.0
    static let iconGap = 16.0
    static let label = 14.0
    static let value = 21.0
    static let valueTop = 5.0
    /// Figtree's line, per pixel of its size, with its rounding to whole points.
    static let line = 1.25

    /// The rows of [count] facts, two to a row.
    static func rows(_ count: Int) -> Int { (count + 1) / 2 }
}

/// About's facts card (developer, publisher, released, ported, engine, series), its padding inside the card (GameOverview.kt
/// `FactsCard`): two columns of quiet tiles (white 4 %, hairline 6 %), each with its icon in a 48 px second-accent disc and the
/// label over the value; the tiles of a row share its height, an odd last tile takes the whole row, values wrap instead of being
/// cut. Game info's About and a tablet home's details column, whose height leaves room for only so many [rows] (nil: all).
struct FactsCard: View {
    let facts: [OverviewContent.Fact]
    var rows: Int?
    /// iPhone Duo's panel: how many tiles are in a row, and the room above and below their texts.
    var columns = 2
    var pad = FactTile.padV
    @Environment(\.stage) private var stage

    var body: some View {
        let rows = stride(from: 0, to: facts.count, by: columns).map { Array(facts[$0..<min($0 + columns, facts.count)]) }
        VStack(spacing: stage.px(FactTile.gap)) {
            ForEach(rows.prefix(self.rows ?? rows.count), id: \.first!.label) { pair in
                HStack(spacing: stage.px(FactTile.gap)) {
                    ForEach(pair, id: \.label) { FactTileView(fact: $0, pad: pad).frame(maxWidth: .infinity, maxHeight: .infinity) }
                }
                .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(stage.px(FactTile.cardPad))
    }
}

/// One fact's tile (GameOverview.kt · FactTileView).
struct FactTileView: View {
    let fact: OverviewContent.Fact
    var pad = FactTile.padV
    var side = FactTile.padH
    @Environment(\.stage) private var stage
    @Environment(\.delosColors) private var colors
    @Environment(\.duo) private var duo

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: stage.px(FactTile.radius), style: .continuous)
        let unfolded = duo?.unfolded == true
        // White on the light theme's white card would not show
        let ink = unfolded && !colors.dark ? colors.text.color : .white
        HStack(spacing: stage.px(FactTile.iconGap)) {
            SymbolView(symbol: fact.icon, size: FactTile.icon, color: colors.accent2Text.opacity(0.85))
                .frame(width: stage.px(FactTile.disc), height: stage.px(FactTile.disc))
                .background(Circle().fill(colors.accent2.opacity(0.12).color))
            VStack(alignment: .leading, spacing: stage.px(FactTile.valueTop)) {
                Text(fact.label.uppercased()).font(DelosFonts.figtree(stage.tpx(FactTile.label), .bold)).tracking(stage.tpx(FactTile.label) * 0.16)
                    .foregroundStyle(colors.text3.color)
                Group {
                    if unfolded, let note = fact.note {
                        // The note under the value instead of a line that begins with the dot
                        ViewThatFits(in: .horizontal) {
                            Text(fact.text).lineLimit(1)
                            VStack(alignment: .leading, spacing: 0) {
                                Text(fact.value)
                                Text(note)
                            }
                        }
                    } else {
                        Text(fact.text)
                    }
                }
                .font(DelosFonts.figtree(stage.tpx(FactTile.value), .medium))
                .foregroundStyle(colors.text.color)
            }
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(.horizontal, stage.px(side))
        .padding(.vertical, stage.px(pad))
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
        .background(shape.fill(ink.opacity(0.04)))
        .overlay(shape.strokeBorder(ink.opacity(0.06), lineWidth: stage.px(1)))
    }
}

/// A tablet's launch trailer beside About (``OverviewBand``, ``OverviewContent/launchTrailer(_:)``; GameOverview.kt · BandTrailer;
/// owner 2026-12-19): one 16:9 tile, no pictures under it, focusable as the carousel's tiles are and opening the viewer, which pages
/// through every picture and video. It is one of About's parts: the Screenshots and videos section on the page keeps every item.
private struct BandTrailer: View {
    let session: OverviewSession
    let media: [OverviewContent.Media]
    let index: Int
    let band: OverviewBand
    @Environment(\.stage) private var stage
    @Environment(\.reducedMotion) private var reduced

    var body: some View {
        let item = media[index]
        let focused = session.viewer == nil && session.focus.focused == AnyHashable(OverviewNavigation.bandTrailer)
        OverviewFocusable(id: OverviewNavigation.bandTrailer, focus: session.focus, corner: 22, pad: 0, scale: OverviewSpacing.mediaScale) {
            MediaThumb(item: item, tall: true, focused: focused, reduced: reduced, size: CGSize(width: band.still, height: band.stillHeight))
                .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: {
                    session.bandFrame = $0
                    session.bandItem = item.id
                }
        } action: {
            session.viewerMedia = media
            session.viewerFromBand = true
            session.viewer = index
        }
        .frame(width: stage.px(band.trailer), alignment: .trailing)
    }
}

/// A carousel tile: its picture keeps the tile's 16:9, enlarged evenly for its rim, and moves against the carousel within
/// it. A Steam trailer shows its own still (a frame a sixth of the way in, ``HLSStill``); while that is made the tile shows
/// a spinner and no picture, and only a still that cannot be made falls back to the shared poster. [size]: a tablet gallery's
/// tile (stage px), without the carousel's rim.
struct MediaThumb: View {
    let item: OverviewContent.Media
    let tall: Bool
    let focused: Bool
    let reduced: Bool
    var size: CGSize? = nil
    /// The picture alone: iPhone Duo's last tile says how many more there are.
    var bare = false
    @Environment(\.stage) private var stage
    @Environment(\.delosColors) private var colors
    /// The play mark's plate is dark in every theme.
    @Environment(\.delosOverVideoColors) private var overArt
    @Environment(GameMetadataModel.self) private var metadata
    @Environment(\.overviewLayout) private var layout
    @State private var still: CGImage?
    /// 520 × 292, scaled with the stage on a compact layout (L7); the gaps keep their size.
    private var rest: CGSize { size ?? CGSize(width: OverviewSpacing.mediaWidth * layout.pictureScale(stage), height: 292 * layout.pictureScale(stage)) }
    @Environment(\.duoTrip) private var trip
    /// The picture's rim for the carousel's parallax; a gallery's picture has none.
    private var overscan: Double { size == nil ? OverviewMotion.mediaOverscan : 1 }
    @State private var stillFailed = false

    private var making: Bool { item.steam?.still != nil && picture == nil && !stillFailed }
    /// The still; drawn anew on the way between iPhone Duo's layouts it is there from the first frame, from memory.
    private var picture: CGImage? { still ?? (duo == nil ? nil : item.steam?.still.flatMap { still in [tall, !tall].lazy.compactMap { OverviewImageMemory.image(Self.key(still, tall: $0)) }.first }) }
    @Environment(\.duo) private var duo
    private static func key(_ url: URL, tall: Bool) -> String { "\(url.absoluteString)#\(tall ? 900 : 600)" }

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: stage.px(22), style: .continuous)
        let rest = CGSize(width: stage.px(rest.width), height: stage.px(rest.height)), size = trip?.size(rest) ?? rest
        ZStack(alignment: .bottomLeading) {
            Group {
                if let picture {
                    ZStack {
                        Rectangle().fill(colors.surface2.color)
                        SmallPicture(picture).scaledToFill()
                    }
                    .transition(.opacity)
                } else if making {
                    Rectangle().fill(colors.surface2.color)
                } else {
                    RemoteImage(url: OverviewImageSizes.thumb(item, tall: tall), maxPixels: tall ? 900 : 600,
                                other: (OverviewImageSizes.thumb(item, tall: !tall), tall ? 600 : 900))
                }
            }
            .frame(width: size.width * overscan, height: size.height * overscan)
            .visualEffect { content, proxy in
                // The carousel's visible bounds in the picture's own coordinates (`bounds(of:)` is local, not the scroll
                // view's): the picture's centre minus theirs is its distance from the carousel's middle. Mixing it with the
                // frame in the scroll view's space put every tile left of the right edge at its rim, so only the right two
                // moved.
                guard !LightLook.on, let visible = proxy.bounds(of: .scrollView(axis: .horizontal)) else { return content.offset(x: 0) }
                return content.offset(x: OverviewMotion.parallaxShift(distance: proxy.size.width / 2 - visible.midX, width: proxy.size.width))
            }
            .frame(width: size.width, height: size.height)
            .clipped()
            .animation(.easeOut(duration: 0.3), value: picture.map(ObjectIdentifier.init))
            if item.kind == .video, !bare {
                Group {
                    if making {
                        RingSpinner(size: 48)
                    } else {
                        InkSymbol(symbol: Symbols.playerPlay, size: 32, color: overArt.accentText, filled: true, centroid: true)
                            .softShadow(color: colors.accent.color.opacity(focused ? 0.7 : 0.35), radius: stage.px(focused ? 16 : 10))
                            .frame(width: stage.px(72), height: stage.px(72))
                            .background {
                                GlassShape(Circle(), tint: .overArt(0.20), role: .badge, share: 1)
                                    .overlay(Circle().strokeBorder(Color.white.opacity(0.18), lineWidth: stage.px(1)))
                            }
                            .scaleEffect(focused && !reduced ? 1.08 : 1)
                            .animation(reduced ? nil : OverviewMotion.chipSpring, value: focused)
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                // A gallery's low tile has room for the play mark alone
                if let name = item.name, self.size == nil || self.rest.height >= 160 {
                    MarqueeLabel(text: name, active: focused, bounce: true)
                        .font(DelosFonts.figtree(stage.tpx(19), .bold)).foregroundStyle(.white)
                        .textShadow(color: .black.opacity(0.7), radius: stage.px(5)).padding(.horizontal, stage.px(16)).padding(.bottom, stage.px(14))
                }
            }
        }
        .frame(width: size.width, height: size.height)
        .clipShape(shape)
        .overlay(shape.strokeBorder(Color.white.opacity(0.1), lineWidth: stage.px(1)))
        .frame(width: rest.width, height: rest.height, alignment: .topLeading)
        .task(id: item.steam?.still) {
            still = nil
            stillFailed = false
            guard let url = item.steam?.still else { return }
            let pixels = tall ? 900 : 600
            let key = Self.key(url, tall: tall)
            if let cached = OverviewImageMemory.image(key) { still = cached; return }
            guard let data = await metadata.images.data(url), !Task.isCancelled else {
                if !Task.isCancelled { stillFailed = true }
                return
            }
            let decoded = await HomeArt.decode(data, maxPixels: pixels)
            guard !Task.isCancelled else { return }
            if let decoded { OverviewImageMemory.store(decoded, key); still = decoded } else { stillFailed = true }
        }
    }
}

/// The session's flying cover (``OverviewFlight``), hidden while the header's own cover shows (landed) and once the
/// flight back has handed the cover to the card.
private struct OverviewFlightLayer: View {
    let session: OverviewSession
    @Environment(\.stage) private var stage
    @Environment(\.duo) private var duo

    var body: some View {
        let covers = HomeMetrics(stage: stage, duo: duo).covers
        OverviewFlight(hostID: session.hostID, app: session.app, from: session.source,
                       to: session.flightSlot ?? session.headerSlot ?? OverviewMotion.headerSlot(stage, .today), back: session.back,
                       targets: session.targets, liveHeader: session.flightSlot == nil, closeStart: session.closeStart,
                       fromCorner: stage.px(covers.corner * CoverGeometry.focusScale), toCorner: stage.px(30),
                       fromArt: session.flightFrom, toArt: session.flightTo, wide: session.wide, coverScale: covers.scale,
                       fromOpacity: session.fromOpacity, probe: session.drawn, flying: !session.landed && !session.handedBack, progress: session.flight)
            // One layer: handed back, it fades out over the card as a whole (each part fading by itself let its black shadow fill
            // darken the card under it halfway through)
            .compositingGroup()
            .opacity(session.landed || session.handedBack ? 0 : 1)
    }
}

/// The cover flying between the dashboard and the header (`Flight.cover`): a frame running from the card's place and size
/// to the header slot's along a slight arc, its corners rounding from the card's to the slot's, and in it the pictures
/// filling it as the cover does (cropped, the same scale on both axes, never stretched): the card's own picture (the wide
/// art of the wide first cover) under the header's, which fades in over it when they differ. The pictures are the ones
/// in memory as it starts; during the motion only transforms, the clip's outline and the opacity change (the body is not
/// evaluated on each frame, nothing is laid out or decoded).
struct OverviewFlight: View {
    let hostID: String
    let app: HostApp
    let from: CGRect
    let to: CGRect
    /// The card at rest where a closing lands, and the progress the closing began at (``OverviewMotion/closingFrom``).
    var back: CGRect?
    /// The live header slot and card at rest, read in every frame the flight draws ([liveHeader]: the header slot is the landing,
    /// not a pulled cover's frame).
    var targets: FlightTargets?
    var liveHeader = false
    var closeStart = 1.0
    /// The card's corner radius as it shows (focused) and the slot's, points.
    let fromCorner: Double
    let toCorner: Double
    /// The pictures at the two ends (nil: the placeholder art the card or the header shows then); the card is the [wide]
    /// first cover at the covers' [coverScale].
    let fromArt: CGImage?
    let toArt: CGImage?
    let wide: Bool
    let coverScale: Double
    /// The swiped card's opacity where the opening starts (whole by 30 % of the flight).
    var fromOpacity = 1.0
    /// Notes the progress each drawn frame had.
    var probe: FlightProbe?
    /// It has not landed yet: at rest nothing draws its border.
    var flying = true
    let progress: Double
    @Environment(\.stage) private var stage
    @Environment(\.delosColors) private var colors
    @Environment(\.focusWaves) private var waves

    var body: some View {
        let path = FlightPath(from: from, to: to, back: back, targets: targets, liveHeader: liveHeader, closeStart: closeStart, lift: stage.px(OverviewMotion.arc),
                              cap: stage.px(OverviewMotion.overshootCap))
        let clip = FlightClip(path: path, fromCorner: fromCorner, toCorner: toCorner, probe: probe, progress: progress)
        let p = min(max(progress, 0), 1)
        ZStack(alignment: .topLeading) {
            // One shadow radius for the whole flight (an animated radius would re-blur it on every frame)
            clip.fill(Color.black)
                .softShadow(color: .black.opacity(Motion.lerp(0.5, 0.7, p)), radius: stage.px(50), y: stage.px(Motion.lerp(30, 50, p)))
            ZStack(alignment: .topLeading) {
                card(path)
                if fromArt == nil || toArt == nil || fromArt !== toArt {
                    header(path).modifier(FlightCrossfade(progress: progress))
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .clipShape(clip)
            // The card's own ring at its focus scale (``CoverGeometry/ring``): the background's gap, then the accent band outside it,
            // so at the card the ring stands where the card's does (flush on the frame, the two rings showed side by side in the hand back)
            let gap = stage.px(CoverGeometry.ringGap * CoverGeometry.focusScale), band = stage.px(CoverGeometry.ring * CoverGeometry.focusScale)
            ZStack {
                clip.outset(gap / 2).stroke(colors.bg.color, lineWidth: gap)
                // The card's drops fly along and are handed back where they are then; what casts the glow is as wide as their film
                let film = waves == nil ? band : band * (0.5 + Double(Mercury.film))
                clip.outset(gap + film / 2).stroke(colors.accent.color, lineWidth: film)
                    .softShadow(color: colors.glow.color.opacity(1 - p), radius: stage.px(30))
                if waves != nil, flying {
                    FlightBorder(path: path, fromCorner: fromCorner, toCorner: toCorner, outset: gap + band, progress: progress)
                }
            }
            .opacity(1 - p)
        }
        .modifier(FlightOpacity(from: fromOpacity, progress: progress))
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }

    /// The card's picture filling the flying frame, else the card's placeholder art laid out at the card's size.
    @ViewBuilder private func card(_ path: FlightPath) -> some View {
        if let fromArt {
            picture(fromArt, path: path)
        } else {
            let size = CGSize(width: from.width / CoverGeometry.focusScale, height: from.height / CoverGeometry.focusScale)
            PlaceholderArt(cover: app, hostID: hostID, wide: wide, scale: coverScale)
                .frame(width: size.width, height: size.height)
                .modifier(FlightFill(path: path, aspect: size.width / max(size.height, 1), base: size, progress: progress))
        }
    }

    /// The header's picture filling the flying frame, else its placeholder art (``CardArt``'s) laid out at the slot's size.
    @ViewBuilder private func header(_ path: FlightPath) -> some View {
        if let toArt {
            picture(toArt, path: path)
        } else {
            let placeholder = GameArt(hostID: hostID, app: app)
            PlaceholderArt(hue: placeholder.hue, hue2: placeholder.hue2, icon: placeholder.icon, glyphSize: 320 * to.width / 300 / 1.13,
                           glyphRight: -36, glyphTop: 0.24, title: app.title, titleSize: 34 * to.width / 300,
                           titleInset: 26, titleBottom: 26, titleFit: true)
                .frame(width: to.width, height: to.height)
                .modifier(FlightFill(path: path, aspect: to.width / max(to.height, 1), base: to.size, progress: progress))
        }
    }

    /// [image] filling the flying frame, drawn once at its size filling the slot.
    private func picture(_ image: CGImage, path: FlightPath) -> some View {
        let aspect = Double(image.width) / Double(max(image.height, 1))
        let base = OverviewMotion.fillSize(aspect: aspect, box: to.size)
        // Sharp at the larger end of its flight, the card or the slot
        return SmallPicture(image, box: CGSize(width: max(from.width, to.width), height: max(from.height, to.height)))
            .frame(width: base.width, height: base.height)
            .modifier(FlightFill(path: path, aspect: aspect, base: base, progress: progress))
    }
}

/// Where the flying cover is: ``OverviewMotion/flightFrame(from:to:progress:lift:cap:)`` between two frames; closing, from
/// a start that turns into the card at rest ([back]) on the way. Both ends are asked of [targets] in every frame: the card where its
/// row lays it now, the header slot as the page lays it out (Android a109add1f, `OverviewController.rest`).
private struct FlightPath {
    let from: CGRect
    let to: CGRect
    var back: CGRect?
    var targets: FlightTargets?
    var liveHeader = false
    var closeStart = 1.0
    let lift: Double
    let cap: Double

    func frame(_ progress: Double) -> CGRect {
        let rest = back.map { targets?.rest ?? $0 }
        let start = rest.map { OverviewMotion.closingFrom(progress: progress, start: closeStart, from: from, back: $0) } ?? from
        let to = liveHeader ? targets?.header ?? self.to : self.to
        return OverviewMotion.flightFrame(from: start, to: to, progress: progress, lift: lift, cap: cap)
    }
}

/// The flying cover's outline at the flight's progress: its frame with the corners between the card's and the slot's.
private struct FlightClip: Shape {
    let path: FlightPath
    let fromCorner: Double
    let toCorner: Double
    let probe: FlightProbe?
    var progress: Double
    /// How far outside the frame the outline runs (points; the ring's bands), its corner grown by as much.
    var outset = 0.0

    /// The same outline [points] outside the frame.
    func outset(_ points: Double) -> FlightClip {
        var clip = self
        clip.outset = points
        return clip
    }

    var animatableData: Double {
        get { progress }
        set { progress = newValue }
    }

    func path(in rect: CGRect) -> Path {
        probe?.value = progress
        #if DEBUG && canImport(UIKit)
        OverviewFrameLog.drew(progress)
        #endif
        // The spring may pass its end a little; the corners never do
        return RoundedRectangle(cornerRadius: Motion.lerp(fromCorner, toCorner, min(max(progress, 0), 1)) + outset, style: .continuous)
            .path(in: path.frame(progress).insetBy(dx: -outset, dy: -outset))
    }
}

/// The flying cover's liquid border (``FocusBorder``), its outer edge [outset] points outside the cover as ``FlightClip`` has it in this frame.
private struct FlightBorder: View, Animatable {
    let path: FlightPath
    let fromCorner: Double
    let toCorner: Double
    let outset: Double
    /// The border fades out with it; at the header there is none left to draw.
    var progress: Double

    nonisolated var animatableData: Double {
        get { progress }
        set { progress = newValue }
    }

    var body: some View {
        let frame = path.frame(progress).insetBy(dx: -outset, dy: -outset)
        FocusBorder(corner: Motion.lerp(fromCorner, toCorner, min(max(progress, 0), 1)) + outset, band: CoverGeometry.ring * CoverGeometry.focusScale,
                    drops: Mercury.fitting(CoverGeometry.ring), shown: progress < 0.98, flies: true)
            .frame(width: frame.width, height: frame.height)
            .position(x: frame.midX, y: frame.midY)
    }
}

/// The flying cover's opacity: a swiped card that left faded comes back to whole by 30 % of the flight
/// (``OverviewMotion/flightOpacity(progress:from:)``), following the flight's own progress frame by frame.
private struct FlightOpacity: ViewModifier, Animatable {
    let from: Double
    var progress: Double

    nonisolated var animatableData: Double {
        get { progress }
        set { progress = newValue }
    }

    func body(content: Content) -> some View {
        content.opacity(from < 1 ? OverviewMotion.flightOpacity(progress: progress, from: from) : 1)
    }
}

/// The header's picture over the card's in the flying frame: it crosses over linearly between 30 and 70 % of the flight,
/// following the flight's own progress frame by frame, so neither end shows the other picture.
private struct FlightCrossfade: ViewModifier, Animatable {
    var progress: Double

    nonisolated var animatableData: Double {
        get { progress }
        set { progress = newValue }
    }

    func body(content: Content) -> some View {
        content.opacity(min(max((progress - 0.3) / 0.4, 0), 1))
    }
}

/// A picture drawn at [base] (its size filling the slot) moved and scaled to fill the flying frame at the flight's
/// progress: one scale for both axes (``OverviewMotion/fill(aspect:base:frame:)``).
private struct FlightFill: GeometryEffect {
    let path: FlightPath
    let aspect: Double
    let base: CGSize
    var progress: Double

    var animatableData: Double {
        get { progress }
        set { progress = newValue }
    }

    func effectValue(size: CGSize) -> ProjectionTransform {
        let fill = OverviewMotion.fill(aspect: aspect, base: base, frame: path.frame(progress))
        return ProjectionTransform(CGAffineTransform(a: fill.scale, b: 0, c: 0, d: fill.scale, tx: fill.dx, ty: fill.dy))
    }
}

/// A cover of the dashboard's row while the overview opens or closes (`homeOut` of the prototype): the others lift away
/// one after another with the settle spring (``OverviewMotion/settle``; up by 160 px plus 30 per cover of distance, to
/// 92 %, 34 ms apart) and come back together with the closing flight's spring; the one in the overview hides while its
/// card flies and shows again at once when the flight lands; with reduced motion they only fade. The focused cover
/// follows a finger swiping it up. The flight leaves from and lands on the cover's frame at rest, its place in the row
/// (``FocusModel/frameNow(_:)``), never on a lifted frame.
struct CoverDescent: ViewModifier {
    let app: HostApp
    let index: Int
    let sight: HomeSight
    let spot: ScrollSpot
    @Environment(\.stage) private var stage
    @Environment(\.reducedMotion) private var reduced
    @Environment(\.overviewLauncher) private var launcher

    func body(content: Content) -> some View {
        // Only the covers in view follow it, as nobody sees the others leave
        let descent = spot.visible || spot.near ? sight.descent : OverviewDescent(), distance = abs(index - descent.place)
        let mine = descent.appID == app.id
        let lift = descent.active && !mine && !reduced
        let follow = launcher?.follow(app.id) ?? (offset: 0, share: 0, ready: 0)
        // Away with the settle spring, 45 ms apart; back all together with the closing flight's spring
        let motion = reduced ? OverviewMotion.reducedFade
            : descent.active ? OverviewMotion.settle.delay(Double(distance) * OverviewMotion.coverLiftStagger / 1000) : OverviewMotion.flightCloseSpring
        content
            .offset(y: lift ? stage.px(OverviewMotion.coverLift(distance: distance)) : 0)
            .scaleEffect(lift ? OverviewMotion.coverLiftScale : 1)
            .opacity(descent.active ? 0 : 1)
            .animation(motion, value: descent.active)
            .animation(nil) { $0.opacity(mine ? 0 : 1) }
            // A swiped cover rises on its rubber band, grows by up to 3 % and fades to 70 % near the top of it (never
            // clipped)
            .scaleEffect(1 + OverviewMotion.swipeGrow * follow.share)
            .offset(y: follow.offset)
            .opacity(OverviewMotion.swipeOpacity(follow.share))
            #if os(iOS)
            // Every cover has the recognizer; whether it swipes is asked when a finger starts (only the focused cover's)
            .gesture(CoverSwipeGesture(
                app: app, launcher: launcher, enabled: !descent.active,
                minimumDistance: OverviewMotion.swipeSlop, threshold: stage.px(OverviewMotion.swipeOpen), cap: stage.px(OverviewMotion.swipeCap)))
            #endif
    }
}

/// The art inside a cover a finger swipes up: it zooms in by up to 7 % and sinks up to 12 px against the drag with the
/// rubber band (``OverviewLauncher/follow(_:)``), inside the cover's clip.
struct CoverSwipeArt: ViewModifier {
    let appID: Int
    @Environment(\.overviewLauncher) private var launcher
    @Environment(\.stage) private var stage

    func body(content: Content) -> some View {
        let share = launcher?.follow(appID).share ?? 0
        content
            .scaleEffect(1 + 0.07 * share)
            .offset(y: stage.px(12 * share))
    }
}

extension OverviewMotion {
    /// The cover's flight is a spring (interruptible: Back mid-flight turns it around from where it is, at its speed):
    /// response 0.62 s, damping 0.74 out to the header (it overshoots by about 3.2 % and settles once); 0.55 s, 0.78
    /// back to the card (about 2 %). Past an end only the position overshoots, along the way it arrived
    /// (``flightFrame(from:to:progress:lift:cap:)``); the size, the corners and the crossfades stay clamped.
    static let flightOpen = Spring(response: 0.62, dampingRatio: 0.74)
    static let flightOpenSpring = Animation.spring(flightOpen)
    static let flightClose = Spring(response: 0.55, dampingRatio: 0.78)
    static let flightCloseSpring = Animation.spring(flightClose)
    /// The opening after a finger let go of a swiped cover: the same spring, starting at the finger's [velocity] (flights
    /// per second towards the slot, ``openVelocity(velocityY:from:to:lift:)``).
    static func swipeOpenSpring(velocity: Double) -> Animation { .interpolatingSpring(flightOpen, initialVelocity: velocity) }
    /// The closing flight after the page was pulled down: the same spring, starting at the finger's [velocity] (flights
    /// per second towards the card, ``pullHandoff(slot:pull:scale:speed:card:)``).
    static func pullCloseSpring(velocity: Double) -> Animation { .interpolatingSpring(flightClose, initialVelocity: velocity) }
    /// The page and its parts land with the same family: response 0.6 s, damping 0.8. An opacity it drives is
    /// clamped to 0…1 by the renderer, so it never overshoots.
    static let settle = Animation.spring(response: 0.6, dampingFraction: 0.8)
    /// The tags, badges and chips pop with response 0.5 s, damping 0.7.
    static let chipSpring = Animation.spring(response: 0.5, dampingFraction: 0.7)
    /// The flying cover fades out over the card in 120 ms once the flight back has landed.
    static let handBack = Animation.easeOut(duration: 0.12)
    /// The header's parts leave with an ease-in over 240 ms.
    static let leave = Animation.timingCurve(0.5, 0, 0.75, 0, duration: 0.24)
    /// Reduced motion: no springs, 280 ms fades.
    static let reducedFade = Animation.easeOut(duration: 0.28)

    /// The page's fade while it closes (``PageLeave``): with its sink; reduced motion, the exit fade (GameOverview.kt
    /// `OverviewMotion.page`: `Motion.EXIT`).
    static func pageFade(reduced: Bool) -> Double { reduced ? Motion.exit : pageSink }
    /// The hero's fade while the overview closes; reduced motion, one fade (GameOverview.kt `OverviewMotion.backdrop`).
    static func heroLeave(reduced: Bool) -> Double { reduced ? Motion.fade : heroOut }
    /// How long the closing runs until every part of the overview has left: the flight back, the page's sink and fade, the hero's
    /// fade (OverviewController.kt `closeTotal`). The overview is taken away only after it, so nothing of it pops away (M1).
    static func closeTotal(reduced: Bool) -> Double {
        reduced ? max(pageFade(reduced: true), heroLeave(reduced: true)) : max(flightBack, pageFade(reduced: false), heroLeave(reduced: false))
    }
    /// The flight back is within 0.2 % of the card this long after it began (OverviewNav.kt `CLOSE_SETTLE`): the card shows under it then.
    static let closeSettle = 700.0
    /// The flying cover's fade over the card once the flight back has landed (``handBack``) and the frame after it.
    static let handBackHold = 140.0
    /// How long the overview stays once its cover has handed back to the card, [elapsed] ms after the page began to leave: the hand
    /// back's fade, and whatever of ``closeTotal(reduced:)`` is still left (a spring that looks landed early must not cut the page's
    /// fade or the hero's short).
    static func removalWait(elapsed: Double, reduced: Bool) -> Double {
        max(reduced ? 0 : handBackHold, closeTotal(reduced: reduced) - elapsed)
    }
    /// The card's picture the flight starts from or lands on: its animation's current frame, else the picture its cover in the row shows
    /// (held by the cover itself), else the art's memory cache. Never the placeholder while the row shows a picture (HomeScreen.kt: the
    /// flight draws the card as the row drew it).
    static func cardPicture(frame: CGImage?, shown: CGImage?, cached: CGImage?) -> CGImage? { frame ?? shown ?? cached }
    /// The header cover's picture from its first frame: the cover in memory, else the row's picture when the card is that same cover
    /// (not the wide first card), so the header never starts on the placeholder and reloads after the flight.
    static func headerStill(cached: CGImage?, card: CGImage?, wide: Bool) -> CGImage? { cached ?? (wide ? nil : card) }

    /// The header cover's slot (where the flight lands) for the header's [fit] (``OverviewHeaderFit``), points: its side, the content
    /// area's top, the cover's size.
    static func headerSlot(_ stage: Stage, _ fit: OverviewHeaderFit) -> CGRect {
        CGRect(x: stage.px(fit.side + stage.safe.leading), y: stage.px(stage.contentArea().top), width: stage.px(fit.cover), height: stage.px(fit.coverHeight))
    }

    /// The swiped cover's opacity at [share] of its rubber band: whole up to half of it, then down to 70 % at its top.
    static func swipeOpacity(_ share: Double) -> Double {
        let u = min(max((share - 0.5) / 0.5, 0), 1)
        return 1 - 0.3 * u * u * (3 - 2 * u)
    }
}

extension View {
    /// The row is moved by the focus alone (a hardware keyboard's arrows would also scroll it by themselves), and its
    /// ends fade where items go on behind them (``RowFade``).
    func overviewAnchorRow() -> some View {
        focusable(false)
            .scrollEdgeFade(.horizontal, FadeEdges(start: FadeEdge(solid: RowFade.start), end: FadeEdge(solid: RowFade.endSolid, clear: RowFade.endClear)),
                            growth: .row, outset: 1000)
    }
}

/// The header's layout for a stage (``overviewHeaderFit``) from its rows as Core Text measures their texts (Android GameOverview.kt
/// `rememberOverviewHeaderFit`): the buttons (54 px padding, a 32 px icon, 14, the label), the rings' and the age rating's texts, the
/// title's longest word, the eyebrow, the title and the tags (40 px chips: 16 px padding, a 22 px icon, 8, the label) wrapped at a
/// column width. The library asks it as the card starts flying; the overview again as its details arrive.
@MainActor
enum OverviewHeaderMeasure {
    static func criticsSub(_ content: OverviewContent) -> String {
        content.critics.value == nil ? L("overview_no_critics") : LPlural("overview_reviews", content.critics.count, content.critics.count.formatted())
    }

    static func playersSub(_ content: OverviewContent) -> String {
        content.players.value == nil ? L("overview_not_rated_yet")
            : content.details.fewRatings ? LPlural("overview_ratings_few", content.players.count, content.players.count.formatted())
            : LPlural("overview_ratings", content.players.count, content.players.count.formatted())
    }

    /// [memo]: the last fit and what it was measured for; measured again only when that changed.
    static func fit(stage: Stage, app: HostApp, content: OverviewContent?, data: GameMetadata?, memo: OverviewHeaderMemo? = nil,
                    duo: OverviewDuoShape? = nil) -> OverviewHeaderFit {
        // Beside iPhone Duo's rail the stage alone says it (the library asks before the page is there, with the stage of the whole screen,
        // where the cover stands in the same place)
        if let shape = duo ?? (stage.duo == nil ? nil : .rail) {
            let fit = OverviewHeaderFit.duo(shape, stage: stage)
            memo?.key = []
            memo?.fit = fit
            return fit
        }
        let play = L("overview_play"), settings = L("home_menu_settings")
        let rings = content.map { [(L("overview_critics"), criticsSub($0)), (L("overview_players"), playersSub($0))] }
            ?? [(L("overview_critics"), L("overview_no_critics")), (L("overview_players"), L("overview_not_rated_yet"))]
        let age = content.map { content in
            content.ageRatings.first.map { ("\($0.organization) \($0.rating)", $0.descriptors.isEmpty ? L("overview_no_descriptors") : $0.descriptors.joined(separator: ", ")) }
                ?? (L("overview_not_rated"), L("overview_no_age_rating"))
        }
        let tags = GameTags.topGenres(data?.candidate?.genres.filter { !$0.name.isEmpty } ?? [], steamTags: data?.steamTags ?? []).prefix(2).map(TagLook.genreName)
            + GameTags.topThemes(data?.candidate?.themes.filter { !$0.name.isEmpty } ?? [], steamTags: data?.steamTags ?? []).prefix(2).map(TagLook.themeName)
        let hdr = data?.hdrBadge != nil
        let key: [AnyHashable] = [stage.width, stage.height, stage.scale, stage.safe.top, stage.safe.leading, stage.safe.bottom,
                                  stage.safe.trailing, app.title, play, settings, rings.map { "\($0.0)|\($0.1)" }, age.map { "\($0.0)|\($0.1)" }, tags, hdr]
        if let memo, memo.key == key { return memo.fit }
        let k = max(stage.scale, 0.0001)
        func width(_ text: String, _ font: CTFont) -> Double { Double(DelosFonts.width(text, font)) / k }
        func height(_ text: String, _ font: CTFont, _ w: Double) -> Double { Double(DelosFonts.height(text, font, width: CGFloat(max(w, 1) * k))) / k }
        let buttonFont = DelosFonts.figtreeFont(stage.tpx(26), weight: 700)
        let titleFont = DelosFonts.unboundedFont(stage.tpx(68), weight: 700)
        let label = DelosFonts.figtreeFont(stage.tpx(24), weight: 700)
        let ageLabel = DelosFonts.figtreeFont(stage.tpx(24))
        let sub = DelosFonts.figtreeFont(stage.tpx(20))
        let descriptors = DelosFonts.figtreeFont(stage.tpx(17))
        let tagFont = DelosFonts.figtreeFont(stage.tpx(20))
        func button(_ label: String) -> Double { 2 * 54 + 32 + 14 + width(label, buttonFont) }
        let playWidth = button(play), settingsWidth = button(settings)
        let ringsWidth = rings.reduce(0.0) { $0 + 104 + 18 + max(width($1.0, label), width($1.1, sub)) }
        let ageWidth = age.map { 54 + 12 + max(width($0.0, ageLabel), min(520, width($0.1, descriptors))) }
        let ratings = ringsWidth + OverviewRatingsFit.gap + (ageWidth.map { $0 + OverviewRatingsFit.gap } ?? 0)
        let eyebrow = 15 * 1.2
        let chips = tags.map { 2 * 16 + 23 + 8 + width($0, tagFont) } + (hdr ? [124.0] : [])
        func tagsHeight(_ column: Double) -> Double {
            guard !chips.isEmpty else { return 0 }
            var rows = 1.0, x = 0.0
            for w in chips {
                if x > 0 && x + OverviewSpacing.tagGap + w > column { rows += 1; x = w } else { x += (x > 0 ? OverviewSpacing.tagGap : 0) + w }
            }
            return rows * 40 + (rows - 1) * OverviewSpacing.tagGap + 24
        }
        func title(_ column: Double) -> Double { height(app.title, titleFont, column) }
        let fit = overviewHeaderFit(
            stageWidth: stage.width - stage.safe.leading - stage.safe.trailing, areaHeight: stage.contentArea(.statusBar, .hintBar).height,
            need: OverviewHeaderNeed(
                buttons: playWidth + Breathing.rest(OverviewSpacing.buttonsGap) + settingsWidth,
                ratings: ratings,
                titleWord: app.title.split(separator: " ").map { width(String($0), titleFont) }.max() ?? 0,
                header: { 4 + eyebrow + 24 + title($0) + tagsHeight($0) + 24 + 104 + 24 + 86 + 24 + HomeCompact.blockHeight },
                columnC: { 4 + eyebrow + 24 + title($0) + tagsHeight($0) + 24 + 86 },
                columnC2: { 4 + eyebrow + 24 + title($0) + 24 + 86 },
                buttonsRoundSettings: playWidth + Breathing.rest(OverviewSpacing.buttonsGap) + OverviewSize.roundSettings,
                cue: OverviewSize.cueRoom),
            compact: stage.compact)
        memo?.key = key
        memo?.fit = fit
        return fit
    }
}
