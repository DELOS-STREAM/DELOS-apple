import DelosData
import DelosHost
import DelosInput
import SwiftUI

/// What the library of a PC shows (`Library` of DELOS for Android, for one PC).
enum HomeContent: Equatable {
    /// The PC is not (or no longer) paired: there is no library to show (`Library.NoPc`).
    case noPC
    /// The apps are being asked for the first time.
    case loading
    case offline
    case empty
    case apps([HostApp])

    /// [paired]: the PC is a paired PC DELOS knows; [apps]: the list as last loaded (nil: never); [loadFailed]: the last
    /// attempt to load it failed.
    init(paired: Bool = true, apps: [HostApp]?, loadFailed: Bool) {
        if !paired {
            self = .noPC
        } else if let apps, !loadFailed {
            self = apps.isEmpty ? .empty : .apps(apps)
        } else if loadFailed {
            self = .offline
        } else {
            self = .loading
        }
    }
}

/// Where the 16:9 home's title box, info row and covers stand, stage pixels (`HomeStandardInfo.kt · HomeStandard` of DELOS for
/// Android; the wide and tall stages share its numbers): the covers' row at the bottom of the content area (its focused ring ``ScreenInsets/gapBottom`` above the hint glyphs, docs/DESIGN_SYSTEM.md L1), the
/// info row ``infoRingGap`` above the focused cover's ring, and the title box of up to ``titleBoxMax`` (a 180 px logo with 10 px of
/// air) centred in the room between the status bar's visible content and the row, at least ``ScreenInsets/gapTop`` from both.
///
/// Where that box is lower than the title needs (``titleNeed``: a low wide stage), the gap under the title
/// gives way first (U2, owner 2026-12-15; prototype `build/home-info-proto`; ``inkCentred``): the box grows to what the title needs at its
/// full size, stays ``ScreenInsets/gapTop`` under the bar, and the gap to the info row shrinks down to ``HomeCompact/gapTitle``; the info
/// row and the covers stay where they are (20:9). Only where even that floor leaves too little room the title and the info row share
/// one band (B+; ``beside``): the title left, the info row in its two-line form (the
/// streaming time over the badges) beside it, centred on each other, their block starting at ``titleTop``. The title never shrinks.
struct HomeLayout: Equatable {
    let titleTop: Double
    let titleBox: Double
    let titleGap: Double
    let infoHeight: Double
    let coverTop: Double
    let beside: Bool
    /// U2 and B+: the box is exactly as tall as the title needs, so the text title's ink, not its taller line, is centred on it.
    let inkCentred: Bool
    /// The tablet's grown row and info band (``tablet(stageWidth:stageHeight:safeTop:safeBottom:)``); nil elsewhere.
    let tablet: HomeTablet?

    static let designHeight = 1080.0
    /// Where the title and the info row start, and how far the title and the badges stay from the right edge: a title over the info
    /// row has the stage's width less both (1620 on 16:9), so a long name stays whole (`HomeStandard.SIDE`).
    static let side = 150.0
    /// The widest a logo gets, and a text title beside the info row (B+; `TITLE_MAX_BESIDE`).
    static let titleMaxBeside = 900.0

    /// The text title's size: a name over 13 letters is smaller, over 22 smaller still (a compact stage's set is
    /// smaller; `HomeStandard.titleSize`).
    static func titleSize(_ name: String, compact: Bool) -> Double {
        switch name.count {
        case 23...: compact ? 44 : 56
        case 14...: compact ? 50 : 68
        default: compact ? 60 : titleSize
        }
    }
    /// The row's padding above the covers (room for the focused cover's growth, ring and glow).
    static let rowPad = 90.0
    static let titleBoxMax = 200.0
    static let logoPad = 10.0

    /// The ink of the title font (Unbounded Bold, the tallest letter's top to the deepest descender of "Hlg") per pixel of its size,
    /// from the bundled font: H 0.750, l 0.770 over the baseline, g 0.181 under it. The breakpoint uses the font, never the game's
    /// name, so the layout does not jump while browsing (`TITLE_INK`).
    static let titleInk = 0.951
    /// The full-size title's size (a name over 13 letters is smaller, still within this).
    static let titleSize = 84.0
    /// How far a title line centred on its box sits lower than its ink centred there, per pixel of its size: the line's middle
    /// (ascent 0.995, descent 0.245) is 0.0805 under the ink's (0.770 / 0.181). U2 and B+ lift the line by it (`TITLE_INK_SHIFT`).
    static let titleInkShift = 0.0805
    /// B+: between the title and the info row beside it.
    static let besideGap = 48.0

    /// What a title box must hold: the title font's ink and a logo's ``logoPad`` above and below it (`TITLE_NEED`).
    static let titleNeed = titleInk * titleSize + 2 * logoPad
    /// The air between the info row and the focused cover's ring (never under ``HomeCompact/gapChips``).
    static let infoRingGap = 44.0
    static let coverHeight = HomeCompact.coverHeight

    /// Tablet (A): between the title box, the info row and the description (`HomeStandard.TABLET_GAP`).
    static let tabletGap = 28.0
    /// Tablet (A): the description's text size, its line (1.5) and its most lines.
    static let aboutSize = 26.0
    static let aboutLine = aboutSize * 1.5
    static let aboutLines = 3
    /// Tablet (A): the right column's width comes from this share of the room between the sides (at most ``columnMax``); the left
    /// column then takes all the room beside it, ``columnsGap`` from it, so on a wider stage the info row's badges and the
    /// description get the room instead of an empty gap (owner, 2026-12-21; HomeStandardInfo.kt `tablet`).
    static let columnShare = 0.58
    static let columnMax = 1240.0
    static let columnsGap = 96.0
    /// Tablet (A): between the ratings and the facts in the right column.
    static let detailsGap = 40.0
    /// Tablet (A): the right column's width (the ratings and the facts card, which fills it whatever its text): the prototype's on the
    /// iPad Pro stage it was drawn for (2405 wide: the room beside the left column), less only where the room beside the left column
    /// is less (`HomeStandard.DETAILS_WIDTH`).
    static let detailsWidth = 788.0
    /// Tablet (A): the height of the whole right column: the rings, ``detailsGap`` and the facts card with its three rows, one of them with
    /// a value in two lines (`HomeStandard.DETAILS_NEED`).
    static let detailsNeed = 494.0

    /// ``detailsNeed`` with no text under [textFloor] stage pixels (Apple TV, ``Stage/minimumText``): what the tiles' lines grow by.
    static func detailsNeed(textFloor: Double) -> Double {
        func rows(_ floor: Double) -> Double {
            let label = max(FactTile.label, floor) * FactTile.line + FactTile.valueTop, value = max(FactTile.value, floor) * FactTile.line
            return 2 * max(FactTile.disc, label + value) + max(FactTile.disc, label + 2 * value)
        }
        return detailsNeed + rows(textFloor) - rows(0)
    }

    static func ringReach(_ height: Double) -> Double { HomeCompact.ringReach(height) }

    /// The row keeps its distance from the bottom of the stage on every stage height (owner's rule, 2026-11-16: the row is always
    /// at the bottom with the same margin): the focused cover's ring ends at the content area's bottom, which the hint bar and the
    /// cutout ([safeBottom]) move. On a taller stage (a 4:3 tablet is 1920 × 1440) the room above it grows
    /// and the title is centred in it. Covers [scale] times the prototype's (a tablet's, ``HomeTablet/coverScale``).
    static func rowTop(stageHeight: Double = designHeight, safeBottom: Double = 0, scale: Double = 1) -> Double {
        let cover = coverHeight * scale
        return stageHeight - ScreenInsets.footerContent(.hintBar, safeBottom: safeBottom) - ScreenInsets.gapBottom
            - ringReach(cover) - cover - rowPad
    }

    /// Where the focused cover's ring begins (its growth and the 10 px ring included), covers [scale] times the prototype's.
    static func ringTop(stageHeight: Double = designHeight, safeBottom: Double = 0, scale: Double = 1) -> Double {
        rowTop(stageHeight: stageHeight, safeBottom: safeBottom, scale: scale) + rowPad - ringReach(coverHeight * scale)
    }

    /// Where the info row begins.
    static func infoTop(stageHeight: Double = designHeight, safeBottom: Double = 0) -> Double {
        ringTop(stageHeight: stageHeight, safeBottom: safeBottom) - infoRingGap - HomeCompact.blockHeight
    }

    /// The band of variant B: from the content area's top (``ScreenInsets/gapTop`` under the status bar) to ``infoRingGap`` above the
    /// focused cover's ring.
    static func band(safeTop: Double = 0, stageHeight: Double = designHeight, safeBottom: Double = 0) -> Double {
        ringTop(stageHeight: stageHeight, safeBottom: safeBottom) - infoRingGap
            - ScreenInsets.headerContent(.statusBar, safeTop: safeTop) - ScreenInsets.gapTop
    }

    /// The tablet variant A (``HomeTablet``) on a stage [stageHeight] high and [stageWidth] wide between its safe area's sides, whose
    /// content area is clearly taller than the Odin's (``RoomShare/tablet(compact:areaHeight:)``); nil elsewhere or where the band does not hold its left column: the title
    /// box gives way first, down to what the title needs (``titleNeed``), then the description's lines, down to one (L12;
    /// `HomeStandardInfo.kt · HomeStandard.tablet`). [textFloor]: the stage's smallest text (``Stage/textStagePx(_:)`` of 0).
    static func tablet(stageWidth: Double, stageHeight: Double, safeTop: Double = 0, safeBottom: Double = 0, textFloor: Double = 0) -> HomeTablet? {
        let area = ContentArea(stageHeight: stageHeight, safeTop: safeTop, safeBottom: safeBottom, header: .statusBar, footer: .hintBar)
        guard RoomShare.tablet(compact: false, areaHeight: area.height) else { return nil }
        let grown = RoomShare.of(stageWidth: stageWidth, areaHeight: area.height, cap: RoomShare.coverCap)
        func band(at scale: Double) -> Double { ringTop(stageHeight: stageHeight, safeBottom: safeBottom, scale: scale) - infoRingGap - area.top }
        // The covers give up some of their growth where that lets the whole right column in (L12; owner, 2026-12-24: a 16:9 TV)
        let need = detailsNeed(textFloor: textFloor)
        var scale = grown
        while scale > 1, band(at: scale) < need { scale = max(1, scale - 0.01) }
        if band(at: scale) < need { scale = grown }
        let band = band(at: scale)
        let room = stageWidth - 2 * side
        let details = min(detailsWidth, room - min(columnMax, room * columnShare) - columnsGap)
        let column = room - columnsGap - details
        for lines in stride(from: aboutLines, through: 1, by: -1) {
            let box = min(titleBoxMax, band - 2 * tabletGap - HomeCompact.blockHeight - Double(lines) * aboutLine)
            if box >= titleNeed - 0.01 {
                return HomeTablet(coverScale: scale, bandTop: area.top, band: band, titleBox: box, lines: lines, column: column, details: details)
            }
        }
        return nil
    }

    /// The layout; [safeTop] and [safeBottom] are the display cutout. A tablet's (``tablet(stageWidth:stageHeight:safeTop:safeBottom:)``,
    /// first in the chain) where it applies, else the standard one on a stage [stageHeight] high.
    init(safeTop: Double = 0, stageHeight: Double = HomeLayout.designHeight, safeBottom: Double = 0, stageWidth: Double = Stage.designWidth,
         textFloor: Double = 0) {
        if let tablet = Self.tablet(stageWidth: stageWidth, stageHeight: stageHeight, safeTop: safeTop, safeBottom: safeBottom, textFloor: textFloor) {
            titleTop = tablet.bandTop
            titleBox = tablet.titleBox
            titleGap = Self.tabletGap
            infoHeight = HomeCompact.blockHeight
            coverTop = Self.rowTop(stageHeight: stageHeight, safeBottom: safeBottom, scale: tablet.coverScale) + Self.rowPad
            beside = false
            inkCentred = false
            self.tablet = tablet
            return
        }
        tablet = nil
        let statusBottom = ScreenInsets.headerContent(.statusBar, safeTop: safeTop)
        let room = Self.infoTop(stageHeight: stageHeight, safeBottom: safeBottom) - statusBottom
        coverTop = Self.rowTop(stageHeight: stageHeight, safeBottom: safeBottom) + Self.rowPad
        // The box keeps its size unless the room is smaller than it and the content area's gap on both sides (L1); a smaller box
        // shrinks the logo (L7). Today's layout stays wherever its box holds the title (L6)
        let box = max(min(Self.titleBoxMax, room - 2 * ScreenInsets.gapTop), 0)
        let need = Self.titleNeed
        if box >= need - 0.01 {
            let gap = (room - box) / 2
            titleTop = statusBottom + gap
            titleBox = box
            titleGap = gap
            infoHeight = HomeCompact.blockHeight
            beside = false
            inkCentred = false
            return
        }
        // U2: the box as tall as the full-size title needs, the content area's gap above it; the gap under it gives way down to its floor
        let under = room - ScreenInsets.gapTop - need
        if under >= HomeCompact.gapTitle - 0.01 {
            titleTop = statusBottom + ScreenInsets.gapTop
            titleBox = need
            titleGap = under
            infoHeight = HomeCompact.blockHeight
            beside = false
            inkCentred = true
            return
        }
        // B+: the title box as tall as the band (up to titleBoxMax) and centred in it, the two-line info row centred on the box
        let band = Self.band(safeTop: safeTop, stageHeight: stageHeight, safeBottom: safeBottom)
        let besideBox = max(min(Self.titleBoxMax, band), 0)
        let info = HomeCompact.infoHeight(above: true)
        let boxTop = statusBottom + ScreenInsets.gapTop + (band - besideBox) / 2
        let top = boxTop - (max(besideBox, info) - besideBox) / 2
        titleTop = top
        titleBox = besideBox
        titleGap = top - statusBottom
        infoHeight = info
        beside = true
        inkCentred = true
    }
}

/// Home's tablet variant A, "Grown row" (owner, 2026-12-18, #306; prototype `build/tablet-proto/home.html`, A;
/// `HomeStandardInfo.kt · HomeTablet`): the covers grow by the room share (``coverScale``, ``RoomShare/coverCap``); in the band
/// above them (``bandTop``, ``band`` high: the content area's top to ``HomeLayout/infoRingGap`` above the focused cover's ring) a
/// ``column`` wide left column holds the title box (``titleBox``), the info row and ``lines`` lines of the game's description, and a
/// ``details`` wide right column (``HomeLayout/detailsWidth``, or the room beside the left column where that is less) the critics' and
/// players' rings, the age rating and the facts (where they fit the band), both centred on the band; the right column ends at the
/// content's end (``HomeLayout/side`` from the stage's edge). Stage pixels.
struct HomeTablet: Equatable, Sendable {
    let coverScale: Double, bandTop: Double, band: Double, titleBox: Double, lines: Int, column: Double, details: Double
}

/// The library of a paired PC (`HomeScreen` of DELOS for Android): the focused game's background behind everything
/// (drawn by the backdrop), its logo or title, the info row with its streaming time and the row of covers (SteamGridDB
/// covers, the PC's box art, or placeholder art; the first one three covers wide). A starts the app, its context menu
/// resumes, quits or starts it. The PC is asked again and its apps loaded when the screen shows; with SteamGridDB on,
/// the artwork of games never looked up is downloaded in the background.
///
/// Equatable, as ``GameLibrary``: made anew with new objects for its state, it would never be the same to SwiftUI, and every drawing of what
/// holds it drew the whole library again.
struct HomeScreen: View, Equatable {
    let hostID: String
    let focus: FocusModel
    let actions: ShellActions
    @Environment(HostStore.self) private var hosts
    @Environment(HomeArt.self) private var art
    @Environment(GameMetadataModel.self) private var metadata
    @Environment(Navigator.self) private var navigator
    @Environment(\.stage) private var stage
    @Environment(\.reducedMotion) private var reducedMotion
    @Environment(\.accessibilityReduceMotion) private var systemReduceMotion
    @Environment(\.shellArtCover) private var shellArtCover
    /// iPhone Duo's layout; nil on every other device.
    @Environment(\.duo) private var duo
    private let duoLink = HomeDuoLink.shared
    @State private var loadFailed = false
    /// The library filter's sheet (Y, or a tap on the hint bar's Filter): its focus is new each time it opens.
    @State private var sheetOpen = false
    @State private var sheetFocus = FocusModel()
    /// The sheet's choices while it is open: the library keeps the applied filter until they are confirmed.
    @State private var draft = LibraryFilterDraft()
    /// The item that had the focus before the sheet opened, to return to it.
    @State private var origin: AnyHashable?
    /// The library has games and information about them to filter by: Y and the button are there.
    @State private var offered = false
    /// The game overview below the dashboard (Down on a cover), nil while the dashboard shows.
    private var overview: OverviewSession? {
        get { sight.overview }
        nonmutating set { sight.overview = newValue }
    }
    @State private var launcher = OverviewLauncher()
    /// After an overview closed for a Similar game: the wait before that game's overview opens from its card.
    @State private var jumping: Task<Void, Never>?
    /// Where the screen stands in global points (the covers' frames are global).
    @State private var homeOrigin = CGPoint.zero
    @State private var sight = HomeSight()

    /// The focus the screen opens with: no item has it, so the covers, once loaded, give it to the first one.
    static let initialFocus = "first-app"

    nonisolated static func == (a: HomeScreen, b: HomeScreen) -> Bool { a.hostID == b.hostID && a.focus === b.focus && a.actions === b.actions }

    private var content: HomeContent {
        HomeContent(paired: hosts.host(hostID)?.pin != nil, apps: hosts.apps[hostID], loadFailed: loadFailed)
    }

    /// The games the library lists before the filter: the PC's, without the hidden ones, in the library's order.
    private var listed: [HostApp] {
        if case .apps(let apps) = content { actions.libraryOrder(hostID: hostID, apps: apps) } else { [] }
    }

    /// This PC's filter; without a metadata service there is nothing to filter by.
    private var filters: MetadataFilters {
        metadata.enabled ? actions.libraryFilters.filters(hostID: hostID) : MetadataFilters()
    }

    var body: some View {
        let _ = BodyCount.note("home", of: focus)
        let name = hosts.host(hostID)?.name ?? ""
        let listed = self.listed
        let filters = self.filters
        let visible = LibraryFilter.apply(filters, to: listed) { metadata.data(for: $0) }
        let offeredNow = metadata.enabled && !listed.isEmpty
        ZStack {
            Group {
                switch content {
                case .noPC: HomeMessage(icon: Symbols.devices, title: L("home_no_pc_title"), text: L("home_no_pc_devices_note"))
                case .loading: HomeMessage(icon: Symbols.loading, title: L("home_loading"), text: nil)
                case .offline: HomeMessage(icon: Symbols.wifiOff, title: L("home_offline_title", name), text: L("home_offline_devices_note"))
                case .empty: HomeMessage(icon: Symbols.sportsEsports, title: L("home_empty_title", name), text: L("home_empty_note"))
                case .apps:
                    // Every game hidden: the library has nothing to show until the side menu's switch is on
                    if listed.isEmpty {
                        HomeMessage(icon: Symbols.sportsEsports, title: L("home_empty_title", name), text: L("home_empty_note"))
                    } else if visible.isEmpty {
                        FilteredLibraryEmpty(focus: focus, onReset: resetFilters)
                    } else {
                        // Animated artwork (covers, the wide cover, the logo) plays only while nothing covers or stops it
                        // (`rememberArtworkMotion`, ``HomeSight/artMotion``); each cover adds whether it is on screen. The overview
                        // hides the library: its animations are released meanwhile
                        GameLibrary(hostID: hostID, apps: visible, focus: focus, actions: actions, sight: sight)
                            .steady()
                            .environment(\.overviewLauncher, launcher)
                    }
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            // Without a library the message stands on one half of a bent iPhone Duo
            .duoColumn(duo?.fold != nil && visible.isEmpty ? duo : nil, whole: false)
            // The screen under the sheet blurs like under every layer
            .modifier(LayerBackdropBlur(active: sheetOpen))
            if let duo, duo.fold != nil, let side = duo.side, visible.isEmpty {
                // and on the other the player's time and stream settings, without a paired PC how to pair one
                Group { if content == .noPC { PairDuoSide() } else { ProfileDuoSide(actions: actions) } }
                    .staggerEntrance(index: 1, base: Motion.menuDelay)
                    .environment(\.stage, duo.stage(in: side))
                    .duoPlaced(side, in: duo)
                    .modifier(LayerBackdropBlur(active: sheetOpen))
                    .transition(.asymmetric(insertion: .identity, removal: .opacity))
            }
            sheet(listed: listed)
                // On iPhone Duo like every dialog: it stays where the closed device has it, never in the fold
                .duoLayer()
            // Where the overview stands is what the covers' frames are measured against. It takes the screen's size whatever it holds: a
            // wider child made the whole screen wider and moved the flight beside its card (iPhone Duo)
            ZStack(alignment: .topLeading) {
                Color.clear.allowsHitTesting(false)
                // On its own: the flight's steps draw nothing of the screen
                OwnReads { overviewLayer(listed: listed) }
            }
            .frame(minWidth: 0, maxWidth: .infinity, minHeight: 0, maxHeight: .infinity, alignment: .topLeading)
            .onGeometryChange(for: CGPoint.self) { $0.frame(in: .global).origin } action: { homeOrigin = $0 }
            HomeSightObserver(sight: sight)
            HomeHintObserver(overview: overview, viewer: overview ?? duoLink.pictures, label: offeredNow ? LibraryFilter.hintLabel(filters) : nil,
                             sheetOpen: sheetOpen, navigator: navigator, focus: focus)
        }
        .erased()
        .background { OwnReads { Color.clear.onChange(of: artMotion(visible: !sheetOpen), initial: true) { _, now in sight.plays = now }.accessibilityHidden(true) } }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .wavesStill(under: sheetOpen)
        .screenModal(sheetOpen ? sheetFocus : overview?.focus ?? duoLink.pictures?.focus)
        // iPhone Duo: the library's filter is in the rail
        .duoRailActions(duo?.rail != nil && offeredNow && overview == nil
            ? [DuoRailAction(id: "filter", icon: Symbols.filter, label: LibraryFilter.hintLabel(filters)) { openSheet() }] : [])
        .onChange(of: duoLink.pictures?.viewer) { old, now in
            guard old != nil, now == nil, let session = duoLink.pictures else { return }
            duoLink.closed()
            // A tap took the focus from the cover: it comes back, so the next tap there starts the game
            if ControllerGlyphs.shared.kind == .touch { focus.focus(session.coverID) }
        }
        // Runs on every return to the library as well as for another PC: only another PC's game background is dropped, so coming
        // back from Settings does not fade the same background out and in again (Android clears it only without games, `HomeScreen.kt`)
        .screenTask(id: hostID) {
            if let hero = art.hero, !hero.id.hasPrefix("\(hostID)/") { art.hero = nil }
            await hosts.refresh(hostID)
            do {
                try await hosts.loadApps(hostID)
                loadFailed = false
            } catch {
                // A failed reload keeps the library that was loaded before; only a PC never loaded shows the offline message
                loadFailed = hosts.apps[hostID] == nil
                return
            }
            await actions.downloadArtwork(hostID: hostID, refresh: false, quiet: true)
        }
        // Back from a screen over the open overview that did not keep this one (a stream; ``KeptScreen``): the overview is there again,
        // landed, without the flight (Android `HomeScreen.kt`, "Back from the app settings"). It waits for the card's frame, which
        // the covers register once they are laid out.
        .task(id: "\(hostID)#\(listed.isEmpty)") {
            guard overview == nil, let open = actions.overviewGame, open.hostID == hostID, !listed.isEmpty else { return }
            guard let app = listed.first(where: { $0.id == open.appID }), metadata.hasOverview(app) else {
                actions.overviewGame = nil
                return
            }
            for _ in 0..<30 where cardFrame(app) == nil {
                try? await Task.sleep(for: .milliseconds(16))
                if Task.isCancelled { return }
            }
            openOverview(app, instant: true)
        }
        .erased()
        // The whole library's information, so the filter and its genre list are complete (the focused game is asked for by the row)
        .screenTask(id: "\(hostID)#\(metadata.enabled)#\(listed.map(\.id))") {
            guard metadata.enabled else { return }
            await metadata.ensureLibrary(listed)
        }
        .onChange(of: content) { _, now in
            // Without games there is no game background
            if case .apps = now {} else { art.hero = nil }
        }
        // Without covers (loading, offline, no games, all hidden) the first focus the screen was opened with is nothing: the
        // navigation has it until a cover appears and takes it
        .onChange(of: listed.isEmpty, initial: true) { _, none in
            if none { focus.focusFirstItem() }
        }
        .onChange(of: offeredNow, initial: true) { _, now in
            offered = now
            if !now, sheetOpen { closeSheet(silently: true) }
        }
        .onChange(of: draft.filters.active) { was, now in
            // Reset disables itself once nothing is chosen; if it had the focus, the focus goes to the pill that applies the choices
            if was, !now, sheetOpen, sheetFocus.focused == AnyHashable(LibraryFilterIDs.reset) {
                sheetFocus.focus(LibraryFilterIDs.show)
            }
        }
        // Made under a page that was opened in the same turn (the interface test) it appears after that page, in a graph of its own: the commands
        // are the page's
        .onAppear { if navigator.focus === focus { takeInput() } }
        // They measure with the stage of the moment they were made: iPhone Duo's comes after the first layout, and changes with the pose
        // Never from a screen opened meanwhile: a stream takes the whole window, which changes the stage under Home as it leaves
        .onChange(of: stage) { _, _ in if navigator.owns(focus) { takeInput() } }
        .onScreenCovered { $0 ? leave() : comeBack() }
        .onDisappear { leave() }
    }

    private func leave() {
        navigator.releaseInput(focus)
        HoldPace.shared.unfollow(sight)
        jumping?.cancel()
        jumping = nil
    }

    /// Back on the views that stayed under a page: what it does as it opens, and an overview whose game has gone meanwhile goes too.
    private func comeBack() {
        takeInput()
        if listed.isEmpty { focus.focusFirstItem() }
        guard let app = overview?.app else { return }
        if let open = actions.overviewGame, open.hostID == hostID, open.appID == app.id, listed.contains(where: { $0.id == app.id }), metadata.hasOverview(app) { return }
        actions.overviewGame = nil
        overview = nil
    }

    /// The commands and what the covers ask of the overview run against this drawing of the screen.
    private func takeInput() {
        launcher.canOpen = { [metadata] app in metadata.hasOverview(app) }
        launcher.isFocused = { [focus] app in focus.focused == AnyHashable(GameLibrary.id(app)) }
        launcher.open = { app, release in openOverview(app, release: release) }
        // The card at rest as its row lays it now: the flight back reads it in every frame (Android a109add1f)
        launcher.restMoved = {
            guard let session = overview, session.back != nil, let rest = cardFrame(session.app) else { return }
            session.targets.rest = rest
        }
        navigator.takeInput(focus) { command in capture(command) }
        HoldPace.shared.follow(sight) { [weak sight] now in
            if let sight, sight.holding != now { sight.holding = now }
        }
    }

    // MARK: Game overview

    @ViewBuilder private func overviewLayer(listed: [HostApp]) -> some View {
        if let session = overview {
            GameOverview(session: session, actions: actions, library: listed, onClose: closeOverview, onJump: jump, libraryFocus: focus)
                // Closing, it only shows: touches already reach the dashboard's row under it
                .allowsHitTesting(session.phase != .closing)
                // The overview's cover, logo and hero play by the library's rule, not under the full-screen viewer
                .environment(\.artMotion, artMotion(visible: session.viewer == nil))
                .onChange(of: session.viewer) { _, now in
                    if now == nil { session.viewerControlsVisible = true }
                }
            viewer(session)
        }
        // A picture opened beside the library (``HomeDuoLink/pictures``)
        if let pictures = duoLink.pictures { viewer(pictures) }
    }

    @ViewBuilder private func viewer(_ session: OverviewSession) -> some View {
        if let index = session.viewer, session.viewerMedia.indices.contains(index) {
            OverviewViewer(session: session, media: session.viewerMedia, index: index,
                           onControlsVisibilityChanged: { session.viewerControlsVisible = $0 })
                .modifier(DuoWholeWindow())
        }
    }

    /// Whether animated artwork may play on this screen (`rememberArtworkMotion`): the screen's part [visible] and nothing
    /// of the shell covering it or stopping it.
    private func artMotion(visible: Bool) -> Bool {
        AnimatedPlayback.shouldPlay(
            visible: visible && shellArtCover?.covers != true && !sight.layerStopsArt,
            foreground: true, streaming: false, reducedMotion: reducedMotion, systemReduceMotion: systemReduceMotion)
    }

    /// The card of [app] as it shows in the row (focused: grown about its middle; the wide first cover only to the left), in
    /// the screen's space: at rest, or lifted [lift] points and grown by [scale] about its middle as a finger left it.
    /// The frame is the row's layout of the cover (its place in the row, ``FocusModel/frameNow(_:)``), never one moved by a lift.
    private func cardFrame(_ app: HostApp, lift: Double = 0, scale: Double = 1) -> CGRect? {
        guard let frame = focus.frameNow(AnyHashable(GameLibrary.id(app))) else { return nil }
        return OverviewMotion.cardFrame(rest: frame, lift: lift, scale: scale).offsetBy(dx: -homeOrigin.x, dy: -homeOrigin.y)
    }

    /// The card's picture as the row shows it now, for the flight (``OverviewSession/flightFrom``): its animation's frame
    /// while it plays, else the still its cover holds (the memory cache may have let it go: the flight then flew the placeholder).
    private func cardPicture(_ app: HostApp, wide: Bool, playing: Bool = true) -> CGImage? {
        OverviewMotion.cardPicture(
            frame: playing ? AnimatedFrames.last(art.animationKey(hostID: hostID, appID: app.id, kind: wide ? .wide : .cover)) : nil,
            shown: launcher.pictures[app.id], cached: art.cachedCard(hostID: hostID, app: app, wide: wide))
    }

    /// The focused cover's game, when the focus is on one.
    private var focusedApp: HostApp? {
        guard let id = focus.focused as? String else { return nil }
        return listed.first { GameLibrary.id($0) == id }
    }

    /// Opens [app]'s overview: the card flies into the header (from where a finger let go of it when it swiped it up: its
    /// lift, growth, opacity and speed), the other covers lift away, the page rises; the focus is on Play at once.
    /// [instant]: already landed, without the flight and its sound (back from a screen pushed over the open overview).
    private func openOverview(_ app: HostApp, release: OverviewSwipeRelease? = nil, instant: Bool = false) {
        guard overview == nil, !sheetOpen, metadata.hasOverview(app),
              let source = cardFrame(app, lift: release?.offset ?? 0, scale: release?.scale ?? 1) else { return }
        let session = OverviewSession(hostID: hostID, app: app, coverID: AnyHashable(GameLibrary.id(app)), source: source,
                                      details: metadata.details(for: app))
        session.back = cardFrame(app)
        // Where the header's cover will be (its fit for this stage and game), so the flight heads there from its first frame
        session.headerSlot = OverviewMotion.headerSlot(stage, OverviewHeaderMeasure.fit(
            stage: stage, app: app, content: session.details.map { OverviewContent(details: $0, library: listed, region: Locale.current.region?.identifier) },
            data: metadata.data(for: app)))
        session.fromOpacity = reducedMotion ? 1 : release?.opacity ?? 1
        let velocity = release.map {
            OverviewMotion.openVelocity(velocityY: $0.velocityY, from: source, to: session.headerSlot ?? OverviewMotion.headerSlot(stage, .today), lift: stage.px(OverviewMotion.arc))
        } ?? 0
        let apps = LibraryFilter.apply(filters, to: listed) { metadata.data(for: $0) }
        session.place = apps.firstIndex { $0.id == app.id } ?? 0
        // The pictures come from memory: nothing loads or restarts while the card flies. A header cover that is not in
        // memory yet (the first opening of a game whose card is its wide art) flies as the card's own picture instead of
        // crossfading into the placeholder art, and loads meanwhile for the header it lands in
        session.wide = source.width > source.height
        session.flightFrom = cardPicture(app, wide: session.wide)
        session.coverStill = OverviewMotion.headerStill(cached: art.cachedCard(hostID: hostID, app: app, wide: false),
                                                        card: cardPicture(app, wide: false, playing: false), wide: session.wide)
        session.flightTo = session.coverStill ?? session.flightFrom
        if session.coverStill == nil {
            Task { @MainActor in
                let still = await art.image(hostID: hostID, app: app, kind: .cover)
                if session.coverStill == nil { session.coverStill = still }
            }
        }
        #if !os(macOS)
        // On iPhone Duo a part that is missing would be missing on its way to another pose too
        session.paced = !instant && duo == nil
        #endif
        overview = session
        actions.overviewGame = (hostID, app.id)
        if instant {
            var transaction = Transaction()
            transaction.disablesAnimations = true
            withTransaction(transaction) {
                session.flight = 1
                session.shown = true
                session.landed = true
                session.belowFold = true
                session.phase = .open
                session.ratingsOn = true
            }
            return
        }
        actions.layers.feedback?.play(.open)
        Task { @MainActor in
            // The flight starts on the next frame, from the card's place; a spring, so a Back mid-flight turns it around
            // from where it is, at its speed
            try? await Task.sleep(for: .milliseconds(16))
            guard !Task.isCancelled, overview === session, session.phase == .opening else { return }
            #if DEBUG && canImport(UIKit)
            OverviewFrameLog.shared.start("open")
            OverviewFrameLog.shared.mark(String(format: "v=%.2f alpha=%.2f", velocity, session.fromOpacity))
            #endif
            let spring: Animation = reducedMotion ? .easeOut(duration: 0.28)
                : velocity > 0 ? OverviewMotion.swipeOpenSpring(velocity: velocity) : OverviewMotion.flightOpenSpring
            // Landed only once the overshoot has settled (the header's cover takes the flying one's place exactly)
            withAnimation(spring, completionCriteria: .removed) {
                session.flight = 1
            } completion: {
                #if DEBUG && canImport(UIKit)
                OverviewFrameLog.shared.stop()
                #endif
                guard overview === session, session.phase == .opening else { return }
                session.landed = true
                session.belowFold = true
                session.phase = .open
                InterfaceTestSignals.note(.overviewOpened)
            }
            session.shown = true
            try? await Task.sleep(for: .milliseconds(Int(reducedMotion ? 0 : OverviewMotion.ratingsDelay)))
            if session.phase == .opening || session.phase == .open { session.ratingsOn = true }
        }
    }

    /// Back to the dashboard, the opening reversed: the page scrolls to its top, the cover flies back into its card, the
    /// other covers return. Back while still opening reverses the flight at once, from where the cover is. Pulled down
    /// by a finger, the cover flies back from where the finger left it, at its speed.
    ///
    /// The flying cover takes the header cover's place one frame before anything moves: that frame draws its pictures
    /// and shadow for the first time and takes the page's and the row's update, and both stalled the flight's first
    /// frames when they came with it (the cover stopped, then jumped). Landed, the card shows under the flying cover,
    /// which fades out over it before the overview goes (its removal, the close's heaviest frame, then lands on a still
    /// card instead of holding the flying one and popping the card's chip and badges in after it).
    private func closeOverview() {
        guard let session = overview, session.phase != .closing else { return }
        let wasOpen = session.phase == .open
        session.phase = .closing
        actions.overviewGame = nil
        let release = session.release
        session.release = nil
        #if DEBUG && canImport(UIKit)
        OverviewFrameLog.shared.start("close")
        #endif
        actions.layers.feedback?.play(.back)
        Task { @MainActor in
            if wasOpen, release == nil, session.scroll > 1 {
                withAnimation(reducedMotion ? nil : .timingCurve(0.65, 0, 0.35, 1, duration: 0.42)) { session.position.scrollTo(y: 0) }
                try? await Task.sleep(for: .milliseconds(reducedMotion ? 0 : 430))
            }
            session.ring.hide()
            var velocity = 0.0
            // The flight lands exactly on the card at rest (its row's layout, no lift left): from the open overview straight
            // there; turned around mid-opening, from where the flight left, turning into the card at rest on the way
            let back = cardFrame(session.app) ?? session.back ?? session.source
            session.back = back
            session.closeStart = wasOpen ? 1 : min(max(session.drawn.value, 0), 1)
            session.fromOpacity = 1
            if wasOpen {
                session.source = back
                // The header's picture as it shows now (its animation's frame) flies back into the card's still (the
                // library's animations were released while the overview was open)
                session.wide = session.source.width > session.source.height
                session.flightTo = AnimatedFrames.last(art.animationKey(hostID: hostID, appID: session.app.id, kind: .cover)) ?? session.coverStill
                session.flightFrom = cardPicture(session.app, wide: session.wide, playing: false)
                if let release, !reducedMotion {
                    let handoff = OverviewMotion.pullHandoff(
                        slot: session.headerSlot ?? OverviewMotion.headerSlot(stage, .today), pull: release.pull, scale: OverviewMotion.pullScale(release.pull / stage.scale),
                        speed: release.speed, card: back)
                    session.flightSlot = handoff.frame
                    velocity = handoff.velocity
                }
                session.landed = false
                #if DEBUG && canImport(UIKit)
                OverviewFrameLog.shared.mark("swap")
                #endif
                try? await Task.sleep(for: .milliseconds(16))
            }
            #if DEBUG && canImport(UIKit)
            OverviewFrameLog.shared.mark(String(format: "flight(v=%.2f)", velocity))
            #endif
            let spring: Animation = reducedMotion ? .easeIn(duration: 0.24)
                : release != nil && wasOpen ? OverviewMotion.pullCloseSpring(velocity: velocity) : OverviewMotion.flightCloseSpring
            let leaving = ContinuousClock.now
            withAnimation(spring) { session.flight = 0 }
            session.shown = false
            // The card shows under the flying cover only once the flight has settled on it (``OverviewMotion/closeSettle``): the
            // cover's place swings past the card by 2.5 times the spring's overshoot, still about 20 points when the spring looked
            // landed, and the card shown under it there doubled it (Android `OverviewMotion.HAND_BACK_START`)
            try? await Task.sleep(for: .milliseconds(Int(reducedMotion ? 240 : OverviewMotion.closeSettle)))
            handBack(session, leaving: leaving)
        }
    }

    /// The flight back has landed: the card shows again under the flying cover, which fades out over it; then, once every
    /// part of the page that began [leaving] has left too (``OverviewMotion/removalWait(elapsed:reduced:)``), the overview goes.
    private func handBack(_ session: OverviewSession, leaving: ContinuousClock.Instant) {
        guard overview === session else { return }
        #if DEBUG && canImport(UIKit)
        OverviewFrameLog.shared.mark("handBack")
        #endif
        withAnimation(reducedMotion ? nil : OverviewMotion.handBack) { session.handedBack = true }
        Task { @MainActor in
            let elapsed = leaving.duration(to: .now)
            let millis = Double(elapsed.components.seconds) * 1000 + Double(elapsed.components.attoseconds) / 1e15
            try? await Task.sleep(for: .milliseconds(Int(OverviewMotion.removalWait(elapsed: millis, reduced: reducedMotion).rounded(.up))))
            #if DEBUG && canImport(UIKit)
            OverviewFrameLog.shared.mark("removed")
            #endif
            finishClose(session)
            #if DEBUG && canImport(UIKit)
            try? await Task.sleep(for: .milliseconds(250))
            OverviewFrameLog.shared.stop()
            #endif
        }
    }

    /// The overview has gone: the focus stays on the card, or an owned similar game's card takes it (the row brings it
    /// in) and its own overview opens from there.
    private func finishClose(_ session: OverviewSession) {
        guard overview === session else { return }
        overview = nil
        InterfaceTestSignals.note(.overviewClosed)
        // A swipe that opened it may have left its drag state behind (its end never came): the row's own drags are free
        launcher.reset()
        guard let target = session.jumpTarget else {
            // A game that left the library meanwhile has no cover: the one in its place has the focus already (``GameLibrary``)
            if focus.frameNow(session.coverID) != nil { focus.focus(session.coverID) }
            return
        }
        let targetID = AnyHashable(GameLibrary.id(target))
        focus.focus(targetID)
        jumping?.cancel()
        jumping = Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(reducedMotion ? 60 : 460))
            guard !Task.isCancelled, overview == nil, focus.focused == targetID else { return }
            openOverview(target)
        }
    }

    /// An owned Similar game: this overview closes with the reverse flight, then the chosen game's opens from its card. A
    /// game the library's filter hides has no card to land on: nothing happens (Android's `jumpTo` returns before closing).
    private func jump(_ app: HostApp) {
        guard let current = overview, current.phase != .closing, app.id != current.app.id else { return }
        let shown = LibraryFilter.apply(filters, to: listed) { metadata.data(for: $0) }
        guard shown.contains(where: { $0.id == app.id }) else { return }
        current.jumpTarget = app
        closeOverview()
    }

    /// Every command while the overview is open: the viewer's, then Back and Up from the header close it, the rest walks
    /// the page (``OverviewNavigation``).
    private func captureOverview(_ command: MenuCommand, _ session: OverviewSession) -> Bool {
        // Closing, it only shows: nothing starts a game, opens the viewer or scrolls against the motion (Android hands the
        // focus back to the card as the close begins)
        guard session.phase != .closing else { return true }
        let feedback = actions.layers.feedback
        if let index = session.viewer {
            OverviewViewer.handle(command, session: session, media: session.viewerMedia)
            if session.viewer != index { feedback?.play(.move) }
            return true
        }
        switch OverviewNavigation.outcome(command, focused: session.focus.focused) {
        case .close:
            closeOverview()
        case .focus where command == .accept:
            guard !navigator.swallowsAccept() else { break }
            if let feedback { feedback.activate(session.focus.acceptCue) { session.focus.handle(.accept) } } else { session.focus.handle(.accept) }
        case .focus:
            if session.focus.handle(command) { feedback?.play(.move) }
        case .ignore:
            break
        }
        return true
    }

    // MARK: Filter sheet

    @ViewBuilder private func sheet(listed: [HostApp]) -> some View {
        if sheetOpen {
            let games = listed.map { metadata.data(for: $0) }
            let choices = draft.filters
            // Counted at every toggle: the title and the pill show what the choices would leave
            let matching = games.indices.count { choices.matches(games[$0], builtIn: BundledArtwork.kind(listed[$0]) != nil) }
            LayerScrim(onTap: { closeSheet() })
            LibraryFilterSheet(
                state: LibraryFilterState(filters: choices, games: games, matching: matching), focus: sheetFocus,
                onEdit: { $0(&draft.filters) }, onReset: resetChoices, onConfirm: confirmSheet)
                .wavesOver()
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                // Centred in the content area, clear of the status bar and the hint bar (FilterModal.kt, L1–L2)
                .contentAreaPadding()
                .duoClearOfRail()
                .transition(popTransition)
        }
    }

    /// The sheet settles in from a slight scale and leaves the same way (`dialogEnter` / `dialogExit`).
    private var popTransition: AnyTransition {
        if reducedMotion {
            return .asymmetric(
                insertion: .opacity.animation(.timingCurve(0.25, 0.1, 0.25, 1, duration: Motion.fade / 1000)),
                removal: .opacity.animation(.timingCurve(0.25, 0.1, 0.25, 1, duration: Motion.exit / 1000)))
        }
        return .asymmetric(
            insertion: .opacity.animation(.timingCurve(0.25, 0.1, 0.25, 1, duration: Motion.fade / 1000))
                .combined(with: .scale(scale: Motion.dialogFromScale).animation(Motion.out(Motion.popIn)))
                .combined(with: SlideByHeight(fraction: 1 / 25).animation(Motion.out(Motion.popIn))),
            removal: .opacity.animation(.timingCurve(0.25, 0.1, 0.25, 1, duration: Motion.exit / 1000))
                .combined(with: .scale(scale: Motion.dialogFromScale).animation(LayerHost.easeIn(Motion.exit)))
                .combined(with: SlideByHeight(fraction: 1 / 25).animation(LayerHost.easeIn(Motion.exit))))
    }

    private func openSheet() {
        guard offered, !sheetOpen else { return }
        let games = listed.map { metadata.data(for: $0) }
        actions.layers.feedback?.play(.open)
        origin = focus.focused
        draft = LibraryFilterDraft(applied: filters)
        sheetFocus = FocusModel(initial: LibraryFilterIDs.start(filters, genres: LibraryFilter.genres(games)))
        navigator.armInputGate()
        withAnimation { sheetOpen = true }
    }

    /// Closes the sheet; choices that were not confirmed are dropped (the next opening starts from the applied filter).
    private func closeSheet(silently: Bool = false) {
        guard sheetOpen else { return }
        if !silently { actions.layers.feedback?.play(.back) }
        withAnimation { sheetOpen = false }
        // The focus goes back to where it was; a cover the filter removed leaves it on the game that took its place
        var stillThere = true
        if let id = origin as? String, id.hasPrefix("app-") {
            stillThere = LibraryFilter.apply(filters, to: listed) { metadata.data(for: $0) }.contains { GameLibrary.id($0) == id }
        }
        if stillThere, let origin { focus.focus(origin) }
    }

    /// Applies the sheet's choices to the library and closes it (the "Show N apps" pill, Y, Return on a chip).
    private func confirmSheet() {
        guard sheetOpen else { return }
        if let confirmed = draft.confirmed { actions.libraryFilters.set(confirmed, hostID: hostID) }
        closeSheet()
    }

    /// The filtered-empty library's reset: the applied filter goes at once.
    private func resetFilters() {
        guard filters.active else { return }
        actions.layers.feedback?.play(.select)
        actions.libraryFilters.set(MetadataFilters(), hostID: hostID)
    }

    /// The sheet's Reset (X): clears the choices, which apply on confirm.
    private func resetChoices() {
        guard draft.filters.active else { return }
        actions.layers.feedback?.play(.select)
        draft.reset()
    }

    /// Y opens the filter; with the sheet open it has every command: A (Space) toggles a chip, X resets the choices, Y and
    /// Return on a chip apply them, B drops them. A toast that has its own action keeps Y.
    /// Down on a game's cover opens its overview, which then has every command.
    private func capture(_ command: MenuCommand) -> Bool {
        if sheetOpen { return captureSheet(command) }
        if let overview { return captureOverview(command, overview) }
        if let pictures = duoLink.pictures, let index = pictures.viewer {
            OverviewViewer.handle(command, session: pictures, media: pictures.viewerMedia)
            if pictures.viewer != index { actions.layers.feedback?.play(.move) }
            return true
        }
        if command == .down, let app = focusedApp, metadata.hasOverview(app) {
            openOverview(app)
            return true
        }
        guard command == .toastAction, offered, actions.toasts.current?.action == nil else { return false }
        openSheet()
        return true
    }

    private func captureSheet(_ command: MenuCommand) -> Bool {
        let feedback = actions.layers.feedback
        switch command {
        case .back:
            closeSheet()
        case .toastAction:
            confirmSheet()
        case .options:
            resetChoices()
        case .accept:
            guard !navigator.swallowsAccept() else { break }
            // The keyboard's Return on a chip applies the choices; Space and A toggle the chip, Return on a pill presses it
            if navigator.commandFromReturn, LibraryFilterIDs.section(of: sheetFocus.focused) != nil { confirmSheet(); break }
            if let feedback { feedback.activate(sheetFocus.acceptCue) { sheetFocus.handle(.accept) } } else { sheetFocus.handle(.accept) }
        case .up, .down, .left, .right:
            if sheetFocus.handle(command) { feedback?.play(.move) }
        case .previousTab, .nextTab, .previousSubTab, .nextSubTab, .menu, .mute:
            break
        }
        return true
    }
}

/// Dock changes invalidate only the hint publisher, not the library's artwork and cover row.
private struct HomeHintObserver: View {
    let overview: OverviewSession?
    /// The session whose viewer may be open: the overview's, or a picture's of iPhone Duo's boxes.
    let viewer: OverviewSession?
    let label: String?
    let sheetOpen: Bool
    let navigator: Navigator
    let focus: FocusModel
    @Environment(\.screenCovered) private var covered

    var body: some View {
        Color.clear.frame(width: 0, height: 0)
            .allowsHitTesting(false)
            .accessibilityHidden(true)
            .onChange(of: ScreenFilter(label: label, open: sheetOpen, overview: overview != nil,
                                      viewer: viewerItem, viewerControlsVisible: viewer?.viewerControlsVisible ?? true, covered: covered),
                      initial: true) { _, now in
                guard !now.covered else { return }
                navigator.setHints(ScreenHints(sheetOpen: now.open, filterLabel: now.label, overview: now.overview,
                                               overviewViewer: now.viewer, overviewViewerControlsVisible: now.viewerControlsVisible),
                                   from: focus)
            }
    }

    private struct ScreenFilter: Equatable {
        let label: String?
        let open: Bool
        let overview: Bool
        let viewer: OverviewViewerItem?
        let viewerControlsVisible: Bool
        /// A page over the library says its own hints; on the return these are said again.
        let covered: Bool
    }

    private var viewerItem: OverviewViewerItem? {
        guard let session = viewer, let index = session.viewer, session.viewerMedia.indices.contains(index) else { return nil }
        guard session.viewerMedia[index].kind == .video else { return .screenshot }
        return session.video.error == nil ? .video(playing: session.video.playing, muted: session.video.muted, focus: session.video.controls.focus) : .unplayable
    }
}

/// What the library draws of the shell around it. It reads it from here, so what a page over it opens or the player takes in hand there
/// draws nothing of the library (``KeptScreen``).
@MainActor @Observable
final class HomeSight {
    fileprivate(set) var input = ControllerGlyphs.shared.kindNow
    /// A layer is open, a context menu of a game's.
    fileprivate(set) var layerOpen = false
    fileprivate(set) var menuOpen = false
    fileprivate(set) var layerStopsArt = false
    /// A direction is held (``HoldPace/holding``) while the library has the commands.
    fileprivate(set) var holding = false
    /// The game overview over the library. Kept here, for what of the library follows it (the covers in view, the info block) reads it by itself:
    /// passed down to them it drew every cover as the overview opened, landed and closed.
    fileprivate(set) var overview: OverviewSession?
    /// Animated artwork may play on the screen (`rememberArtworkMotion`).
    fileprivate(set) var plays = false
    /// And in the library: the overview hides it.
    var artMotion: Bool { plays && overview == nil }
    /// The card hides while it flies, and shows again under the flying cover once that has landed.
    var descent: OverviewDescent {
        guard let overview else { return OverviewDescent() }
        return OverviewDescent(active: overview.shown, appID: overview.handedBack ? nil : overview.app.id, place: overview.place)
    }
}

private struct HomeSightObserver: View {
    let sight: HomeSight
    @Environment(Layers.self) private var layers
    @Environment(\.screenCovered) private var covered

    private struct Seen: Equatable {
        let input: InputKind
        let layerOpen: Bool
        let menuOpen: Bool
        let layerStopsArt: Bool
    }

    /// Covered, it stays as it was without a layer: the menu that opened the page over it closed in the same turn.
    private var seen: Seen {
        guard !covered else { return Seen(input: sight.input, layerOpen: false, menuOpen: false, layerStopsArt: false) }
        let menu = if case .context = layers.layer { true } else { false }
        return Seen(input: ControllerGlyphs.shared.kind, layerOpen: layers.isOpen, menuOpen: menu,
                    layerStopsArt: AnimatedPlayback.layerStopsLibraryArt(layers.layer))
    }

    var body: some View {
        Color.clear.frame(width: 0, height: 0)
            .allowsHitTesting(false)
            .accessibilityHidden(true)
            .onChange(of: seen, initial: true) { _, now in
                if sight.input != now.input { sight.input = now.input }
                if sight.layerOpen != now.layerOpen { sight.layerOpen = now.layerOpen }
                if sight.menuOpen != now.menuOpen { sight.menuOpen = now.menuOpen }
                if sight.layerStopsArt != now.layerStopsArt { sight.layerStopsArt = now.layerStopsArt }
            }
    }
}

/// What A (or a tap) on a cover does (`GameTile`'s `activate`).
enum GameActivation: Equatable {
    /// Start or resume the game.
    case start
    /// Another game runs on the PC: open the game's menu (quit that one and start this one, or resume the running one)
    /// instead of quitting the running game by a stray press.
    case offerChoices

    /// [running]: the game running on the PC, when it is one of the library's.
    static func of(app: Int, running: Int?) -> GameActivation {
        guard let running, running != app else { return .start }
        return .offerChoices
    }
}

/// Which cover has the focus when the library opens, and where the focus goes when its game disappears.
enum LibraryFocus {
    /// The index of the cover that opens focused: the one the screen's focus still holds ([focused], an app id), else the
    /// one remembered from the last time this PC's library was shown, else the first (`HomeScreen`'s
    /// `focusedIndex`). [apps]: the library's app ids in order.
    static func initial(apps: [Int], focused: Int?, remembered: Int?) -> Int {
        if let focused, let index = apps.firstIndex(of: focused) { return index }
        if let remembered, let index = apps.firstIndex(of: remembered) { return index }
        return 0
    }

    /// The index that takes the focus when the focused game disappeared from a library of [count] games (hidden,
    /// removed): its neighbour, which now stands where it stood.
    static func afterRemoval(count: Int, lastIndex: Int) -> Int {
        max(min(lastIndex, count - 1), 0)
    }
}

/// The wrap of the row: left on the first cover goes round to the last one, right on the last one back to the first.
enum LibraryWrap {
    /// The row's opacity while it jumps to its other end. Not 0 on tvOS: the system focus leaves a view that is not visible, and it went
    /// to the top navigation (DELOS-apple#93).
    #if os(tvOS)
    static let hidden = 0.02
    #else
    static let hidden = 0.0
    #endif

    static func moves(index: Int, ids: [AnyHashable], up: AnyHashable? = nil) -> [FocusDirection: AnyHashable] {
        var moves: [FocusDirection: AnyHashable] = [:]
        if let up { moves[.up] = up }
        guard ids.count > 1 else { return moves }
        if index == 0 { moves[.left] = ids[ids.count - 1] }
        if index == ids.count - 1 { moves[.right] = ids[0] }
        return moves
    }

    /// What a Left (-1) or Right (1) does in the row (`RowWrap.kt:13 · RowWrap.Step`).
    enum Step {
        /// The row's own focus step.
        case pass
        /// Nothing moves: a trip round still runs.
        case stay
        /// Nothing moves: a held direction has come to the end of the row.
        case end
        /// Round to the other end.
        case round
    }

    /// Once per press: a trip round the row runs alone ([running]), a direction still held then runs on from the other end, and a run that
    /// reaches an end stops there, as going round takes a new press (owner, 2026-12-25; `RowWrap.kt:28 · onKey`). [repeats]: the direction
    /// is held and this is not its press; the focus is on cover [index] of a row that ends at [last].
    static func step(_ direction: Int, repeats: Bool, running: Bool, index: Int, last: Int) -> Step {
        if running { return .stay }
        guard last > 0, index == (direction < 0 ? 0 : last) else { return .pass }
        return repeats ? .end : .round
    }

    /// Whether the focus going from cover [from] to cover [to] is a wrap round the row.
    static func isWrap(from: Int?, to: Int, count: Int) -> Bool {
        guard let from, count > 2 else { return false }
        return (from == 0 && to == count - 1) || (from == count - 1 && to == 0)
    }

    /// A wrap over more than this many covers fades out, jumps this far short of the other end and fades in again, so the
    /// glide does not have to cross every cover.
    static let glideItems = 12

    /// The glide round the row: it does not slow down before the end (Android's `CubicBezierEasing(.45f, .05f, .8f, .65f)`).
    static let curve = UnitCurve.bezier(startControlPoint: UnitPoint(x: 0.45, y: 0.05), endControlPoint: UnitPoint(x: 0.8, y: 0.65))

    /// How far the row overshoots the end it arrives at before it settles back, stage pixels, for a glide of [distance]
    /// (`rowBounce` of `HomeScreen.kt`: a spring kicked with the glide's speed, at most 4200 px/s).
    static func bounce(distance: Double) -> Double {
        min(distance * 1.75 / 0.36, 4200) * 0.035
    }
}

/// What the row does when the focus goes from one cover to another: the one scroll target of that focus step, and the
/// motion of the row.
enum LibraryScroll {
    enum Step: Equatable {
        /// Round the row from the first cover to the last or back (``LibraryWrap``).
        case wrap
        /// The row brings cover [to] to its start.
        case follow(to: Int)
        /// The focus came into the row from outside it (the library shown again, the top navigation): the row stands at
        /// cover [to] at once, with no glide from wherever the new scroll view starts (Android scrolls to the item, then
        /// focuses it silently).
        case place(to: Int)
        /// The row stays: the pointer moved the focus to the cover under it (``FocusModel/pointerMoved``), and the
        /// trackpad's own scroll is the row's only other one.
        case stay
    }

    static func step(from old: Int?, to new: Int, count: Int, byPointer: Bool) -> Step {
        if byPointer { return .stay }
        guard let old else { return .place(to: new) }
        return LibraryWrap.isWrap(from: old, to: new, count: count) ? .wrap : .follow(to: new)
    }
}

/// The covers of a state of the context menu: the ones beside the focused cover idle slightly muted
/// (`saturate(.86) brightness(.92)`) and dim further while a context menu is open (`.6` and `.5`), so the cover the
/// menu belongs to stands out. The focused cover keeps its colors.
enum CoverTone {
    static func of(focused: Bool, menuOpen: Bool) -> (saturation: Double, brightness: Double) {
        if focused { return (1, 1) }
        return menuOpen ? (0.6, 0.5) : (0.86, 0.92)
    }

    /// The info block's opacity: it dims behind an open context menu.
    static func info(menuOpen: Bool) -> Double { menuOpen ? 0.4 : 1 }
}

/// The cover's picture in its tone (``CoverTone``). On its own, and only where the cover is seen: a menu that opens over a long library draws the
/// filters of the covers in view, not every cover.
private struct CoverDim: ViewModifier {
    let focused: Bool
    /// Nil: no menu dims it, as in the picture that stands for the cover once the menu has closed.
    let spot: ScrollSpot?

    func body(content: Content) -> some View {
        let dims = !focused && spot?.dimmed == true, tone = CoverTone.of(focused: focused, menuOpen: dims)
        content
            .saturation(tone.saturation)
            .colorMultiply(Color(white: tone.brightness))
            .animation(.timingCurve(0.25, 0.1, 0.25, 1, duration: Motion.fade / 1000), value: dims)
    }
}

/// The info block behind an open context menu (``CoverTone/info(menuOpen:)``).
private struct InfoDim: ViewModifier {
    let sight: HomeSight

    func body(content: Content) -> some View {
        content
            .opacity(CoverTone.info(menuOpen: sight.menuOpen))
            .animation(.timingCurve(0.25, 0.1, 0.25, 1, duration: Motion.fade / 1000), value: sight.menuOpen)
    }
}

/// The info block under the overview: the info row rises out with the settle spring and the title leaves at once (it flies into the header); it
/// comes back with the closing flight's spring. [rises]: not iPhone Duo's boxes, which only fade.
private struct InfoLift: ViewModifier {
    let sight: HomeSight
    var rises = true
    @Environment(\.stage) private var stage
    @Environment(\.reducedMotion) private var reduced

    func body(content: Content) -> some View {
        let away = sight.descent.active
        content
            .offset(y: away && rises && !reduced ? stage.px(OverviewMotion.infoLift) : 0)
            .opacity(away ? 0 : 1)
            .animation(reduced ? OverviewMotion.reducedFade : away ? OverviewMotion.settle : OverviewMotion.flightCloseSpring, value: away)
    }
}

/// The title under the overview: it fades out here as the overview's fades in (``TitleCrossfade``), and back.
struct TitleAway: ViewModifier {
    let sight: HomeSight

    func body(content: Content) -> some View { content.modifier(TitleCrossfade(shown: sight.descent.active, here: false)) }
}

/// Home's first-use hint, away under whatever opens over the library; [covered] runs as the overview or a game's menu does.
private struct LibraryCoveredHint: ViewModifier {
    let state: FirstUseHintState
    let actions: ShellActions
    let sight: HomeSight
    let ready: Bool
    let covered: () -> Void

    func body(content: Content) -> some View {
        let away = sight.descent.active
        content
            .firstUseHint(state, host: actions.hints, ready: ready, content: FirstUseHintTexts.home(),
                          place: away || sight.layerOpen || actions.connection.isActive ? nil : .aboveEnd)
            .onChange(of: away || sight.menuOpen) { _, now in if now { covered() } }
    }
}

/// The row's edge fades (`fadeMask` of DELOS for Android), stage pixels: the fade at the left edge, and at the right edge the
/// fade with the clear strip at its end, each thinning out with the scroll left to that end (``FadeGrowth/row``; Android
/// `anchorRowFade`: `edgeShows`).
enum RowFade {
    static let start = 120.0
    static let endSolid = 260.0, endClear = 20.0
}

/// The games: the focused one's title and info above the row of covers. The focused cover stays where the first one
/// starts (Android keeps it at the left edge too). The focused game is remembered, so the way back from Settings,
/// Profile, Devices or a stream returns to it with the row scrolled to it; the row wraps at its ends and fades where
/// more covers continue; the covers of the first screenful enter one after the other.
struct GameLibrary: View, Equatable {
    let hostID: String
    let apps: [HostApp]
    let focus: FocusModel
    let actions: ShellActions
    let sight: HomeSight
    @Environment(HostStore.self) private var hosts
    @Environment(HomeArt.self) private var art
    @Environment(GameMetadataModel.self) private var metadata
    @Environment(\.stage) private var stage
    @Environment(\.reducedMotion) private var reduceMotion
    @Environment(\.overviewLauncher) private var launcher
    /// iPhone Duo's layout; nil on every other device.
    @Environment(\.duo) private var duo
    /// The row's scroll position, read only by the row's own host (``RowPosition``).
    @State private var position = RowPosition(ScrollPosition(edge: .leading))
    /// The glide of the focus steps and of the wrap.
    @State private var follow = RowAnchor()
    /// Where the focused game stood, for the one that takes its place when it disappears.
    @State private var lastIndex = 0
    /// The games the info block and the game background follow the focus to, through a held direction and quick presses.
    @State private var follower = HomeFollow()
    /// Quick presses paused: the body asks ``follower`` again.
    @State private var settled = 0
    @State private var infoRelease: Task<Void, Never>?
    /// Where the row shows its content, for each cover near an edge (``RowSpots``).
    @State private var spots = RowSpots()
    /// The row faded out for a moment while a long wrap jumps close to the other end.
    @State private var rowAlpha = 1.0
    /// The overshoot at the end of a wrap, stage pixels.
    @State private var rowBounce = 0.0
    /// How far the row still is from its size and place in iPhone Duo's new pose.
    @State private var rowGlide = DuoRowShift.rest
    @State private var wrap: Task<Void, Never>?
    /// The cover the row goes round to; the focus follows once the row is there.
    @State private var wrapTarget: Int?
    /// Home's first-use hint (owner, 2026-12-16; HomeScreen.kt:537): beside the focused cover, which is lifted above its scrim (``Cover``'s
    /// ``HintLift``); Game info or the game's options end it.
    @State private var firstUse = FirstUseHintState(.home)

    static let focusScale = CoverGeometry.focusScale

    nonisolated static func == (a: GameLibrary, b: GameLibrary) -> Bool {
        a.hostID == b.hostID && a.apps == b.apps && a.focus === b.focus && a.actions === b.actions && a.sight === b.sight
    }

    private var metrics: HomeMetrics {
        HomeMetrics(stage: stage, duo: duo, rich: duo == nil || apps.contains { HomeDuoParts.of($0, metadata).ratings })
    }

    var body: some View {
        let _ = BodyCount.note("library", of: focus)
        let ids = apps.map(\.id)
        let focusedIndex = apps.firstIndex { focus.focused == AnyHashable(Self.id($0)) }
        // Before the library takes the focus, the game it will take it with is the one shown
        let current = focusedIndex ?? LibraryFocus.initial(apps: ids, focused: nil, remembered: actions.homeGame(hostID: hostID))
        let focused = apps[current]
        let _ = settled
        let _ = follower.update(focused: focused.id, index: current, ids: ids, holding: sight.holding, slides: !reduceMotion)
        // The game the info block shows, and the one the focus rests on (HomeScreen.kt:285 `rested`)
        let shown = apps.first { $0.id == follower.shown } ?? focused
        let rested = apps.first { $0.id == follower.rested } ?? focused
        let metrics = metrics
        let covers = metrics.covers, row = row(metrics)
        let host = hosts.host(hostID)
        let running = host.flatMap { $0.runningAppID == 0 ? nil : $0.runningAppID }
        let last = actions.lastPlayed(hostID: hostID)
        let start = metrics.rowStart(safeLeading: stage.safe.leading)
        let end = duo == nil ? metrics.rowEnd : row.trailing
        #if os(macOS)
        // A Mac makes what it opens at once (``PacedRows``)
        let entering = false
        #else
        let entering = duo == nil
        #endif
        let _ = spots.list(ids, around: current, entering: entering, of: focus)
        let _ = focus.carry = { carry($0, $1) }
        let _ = focus.nextRow = { [weak focus, apps] item, direction in
            CoverBuild.next(from: item, direction, in: apps.map { AnyHashable(Self.id($0)) }) { focus?.registeredFrames[$0] != nil }
        }
        ZStack(alignment: .topLeading) {
            GameInfo(hostID: hostID, app: shown, pcName: host?.name ?? "", running: running == shown.id,
                     virtualDisplay: VirtualDisplayChip.shows(app: shown, support: host?.virtualDisplay),
                     playtime: actions.playtime(hostID: hostID, appID: shown.id), metrics: metrics, focus: focus,
                     sight: sight, travel: follower.travel, passing: follower.passing)
                // The info block's own entrance window, in step with the covers' (HomeScreen.kt `infoIntro`)
                .entranceScope()
                .padding(.leading, stage.px(metrics.infoStart))
                .padding(.top, stage.px(metrics.titleTop))
                // Behind an open context menu the info block dims to 40 %
                .modifier(InfoDim(sight: sight))
                .modifier(InfoLift(sight: sight))
            if let boxes = metrics.duo?.boxes, let duo = metrics.duo {
                // From the trailing edge, which stays: the boxes do not ride in with the words
                HomeDuoBoxes(hostID: hostID, app: shown, playtime: actions.playtime(hostID: hostID, appID: shown.id), width: boxes.width,
                             height: duo.bottom - duo.top, travel: follower.travel, passing: follower.passing, focus: focus)
                    .padding(.top, stage.px(duo.top))
                    .padding(.trailing, stage.px(stage.width - boxes.x - boxes.width))
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topTrailing)
                    .modifier(InfoLift(sight: sight, rises: false))
                    .modifier(InfoDim(sight: sight))
                    .transition(.duoFade(in: DuoMotion.side, out: .easeOut(duration: Motion.exit / 1000)))
            }
            ScrollView(.horizontal, showsIndicators: false) {
                LibraryCovers(
                    hostID: hostID, apps: apps, focus: focus, actions: actions, sight: sight, running: running, last: last,
                    row: row, start: stage.px(start), end: stage.px(end), pad: stage.px(metrics.rowPad),
                    focusedIndex: current, spots: spots, picture: metrics.duo?.boxes != nil && metadata.details(for: shown).map { !OverviewContent.media($0).isEmpty } ?? false)
                    .steady()
                    // The covers have the row's fade from their spots
                    .environment(\.scrollDissolve, nil)
                    // Another pose of iPhone Duo: the covers have their new places at once, and the row as a whole glides there from its old size
                    .transaction(value: covers) { if duo != nil { $0.animation = nil } }
                    .modifier(DuoRowGlide(shift: rowGlide, anchor: CGPoint(x: stage.px(start + covers.itemStart(current) + row.shift(current, at: row.restPlace(current))), y: stage.px(metrics.rowPad))))
                    .anchoredRowContent(follow)
                    .focusDrivenScroll()
            }
            // In another pose the row's content has its new length at once: with one on its way the last covers could not rest at the new end.
            // The row then has its new height on the stage at once too, which its glide makes up for
            .transaction(value: covers) { if duo != nil { $0.animation = nil } }
            .environment(\.focusRun, follower.running)
            // At their places' times, whichever frame each is built in (``RowSpots/enter()``)
            .entranceScope(anchored: true)
            .scrollClipDisabled()
            // The row is moved by the focus alone: without this a hardware keyboard's arrow keys also scroll the
            // scroll view by themselves, on top of the focus (owner's iPad with a Magic Keyboard: a crawl, then the
            // focus ran off the screen); the content switches the scroll view's own keyboard scrolling off
            .leavesFocusToItems()
            // tvOS: the row spans the stage as one focus section, so Down reaches it from every button of the top navigation, also
            // when a few games end left of the button
            .tvFocusSection()
            // The anchored row (AnchorRow.swift, Android RowAnchor): the focus steps glide on the library filter's spring and a
            // long-pressed cover opens its menu where it will rest
            .anchoredRow(follow, position: position)
            .modifier(DuoRowRest(row: row, spots: spots))
            // The covers in view hear of a menu and of the overview from their spots
            .background {
                OwnReads {
                    Color.clear
                        .onChange(of: sight.menuOpen, initial: true) { _, now in spots.tell(dims: now, descent: sight.descent) }
                        .onChange(of: sight.descent) { _, now in spots.tell(dims: sight.menuOpen, descent: now) }
                        .accessibilityHidden(true)
                }
            }
            // An open overview's flight back lands where its cover is now (``OverviewLauncher/restMoved``)
            .onAppear {
                let launcher = launcher
                follow.moved = { [weak launcher] in launcher?.restMoved() }
                // The focus steps move the row's layer alone; the covers near the edges follow it from their spots, the edge fade
                // from the glide's shift (``ScrollGlide/layered``)
                follow.glide.layered = true
                follow.glide.onFrame = { [spots] offset in spots.show(offset: offset) }
            }
            // The row's places and the reach of its edges for the spots, and where it shows its content when SwiftUI scrolls it
            .onChange(of: RowSpots.Layout(
                places: CoverPlaces(start: stage.px(start), pad: stage.px(metrics.rowPad), covers: covers, scale: stage.scale),
                row: row, start: stage.px(metrics.fadeStart), end: stage.px(metrics.fadeSolid), room: stage.px(EdgeDissolve.focusRoom)), initial: true) { _, now in
                spots.configure(now)
            }
            // iPhone Duo turned or half folded has covers of another size or gap: the focused one stays where the row holds it
            .onChange(of: DuoCovers(row: row, duo: duo, top: metrics.coverTop)) { old, now in
                guard duo != nil, old.covers != now.covers else { return }
                spots.head(for: place(current))
                // With a new pose the row scrolls once its new end is known, below
                if !DuoDevice.shared.settling { scroll(to: current) }
                guard let motion = now.motion(from: old) else { return rowGlide = .rest }
                let shown = { (covers: DuoCovers) in covers.row.shown(current, focused: current) }
                rowGlide = DuoRowShift(scale: old.covers.height / now.covers.height, x: stage.px(shown(old) - shown(now)), y: stage.px(old.top - now.top))
                let turn = spots.rest()
                withAnimation(motion) { rowGlide = .rest } completion: { spots.wake(turn) }
            }
            .onScrollGeometryChange(for: RowSpots.Geometry.self) { geometry in
                RowSpots.Geometry(offset: geometry.contentOffset.x, viewport: geometry.containerSize.width,
                                  content: geometry.contentSize.width, end: GlideGeometry(geometry, axis: .horizontal).maxOffset)
            } action: { old, now in
                spots.show(offset: now.offset, viewport: now.viewport)
                // Another pose, or the display's inset came or went, which moves the row by itself
                guard duo != nil, old.end != now.end else { return }
                guard DuoDevice.shared.settling || old.content == now.content else {
                    // A changed library leaves it where it is, but not short of the focused cover, which the old end did not let it reach, and never
                    // with a cover on the active fold
                    let rest = stage.px(row.settled(min(spots.heading ?? now.offset, stage.px(row.end)) / stage.scale))
                    guard !follow.glide.isGliding, abs(rest - now.offset) > 0.5 else { return }
                    spots.head(for: rest)
                    // Once the glide knows the new end too
                    Task { follow.glide.glide(to: rest, unit: stage.scale) }
                    return
                }
                scroll(to: current)
                // The same place as before is no scroll for SwiftUI, also where another end has moved the row from it
                Task { follow.glide.reach(place(current)) }
            }
            // The ends fade where covers go on behind them, so the first and the last cover's ring and glow stay whole; the
            // mask reaches far above and below the row for the focused cover's glow and ring
            .scrollEdgeFade(.horizontal, FadeEdges(
                start: FadeEdge(solid: metrics.fadeStart, clear: metrics.fadeStartClear), end: FadeEdge(solid: metrics.fadeSolid, clear: metrics.fadeClear)),
                growth: .row, outset: 1000, dissolve: true, shift: follow.glide.shift, items: spots.fade)
            .padding(.trailing, stage.px(metrics.rowInset))
            .padding(.top, stage.px(metrics.coverTop - metrics.rowPad))
            .opacity(rowAlpha)
            .offset(x: stage.px(rowBounce))
            #if os(tvOS)
            // The system focus engine has nowhere to go past the ends: the wrap is made here
            .onMoveCommand { direction in
                guard let focusedIndex else { return }
                for (move, target) in LibraryWrap.moves(index: focusedIndex, ids: apps.map { AnyHashable(Self.id($0)) })
                    where move.matches(direction) && carry(AnyHashable(Self.id(apps[focusedIndex])), move) == nil {
                    focus.focus(target)
                }
            }
            #endif
            .onChange(of: focusedIndex) { old, now in
                guard let now else {
                    // The focus left the row on its way round: back to where it was
                    if wrapTarget != nil { endWrap(at: lastIndex) }
                    return
                }
                let arrived = wrapTarget == now
                settleInfo()
                lastIndex = now
                actions.rememberHomeGame(hostID: hostID, appID: apps[now].id)
                // One focus step, one scroll target: this is the only thing that scrolls the row besides the player's own
                // scroll (a finger, the trackpad, a wheel)
                switch LibraryScroll.step(from: old, to: now, count: apps.count, byPointer: focus.pointerMoved) {
                case .stay:
                    break
                case .place(let index):
                    cancelWrap()
                    scroll(to: index)
                case .wrap where arrived:
                    // The row is there already
                    wrapTarget = nil
                case .wrap:
                    endWrap(at: now)
                case .follow(let index):
                    endWrap(at: index)
                }
            }
            // The focused game disappeared (hidden, removed): its neighbour takes the focus. Only a game's focus: with the focus
            // on the top navigation, a change of the list (the running game sorted first, artwork arriving) must not pull it
            // back to a cover (a press of A then started the game instead of opening Settings)
            .onChange(of: ids) { _, now in
                spots.listed()
                guard focusedIndex == nil, !apps.isEmpty, let gone = focus.focused as? String, gone.hasPrefix("app-") else { return }
                focus.focus(Self.id(apps[LibraryFocus.afterRemoval(count: now.count, lastIndex: lastIndex)]))
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .modifier(LibraryCoveredHint(state: firstUse, actions: actions, sight: sight, ready: !apps.isEmpty) {
            firstUse.finish()
            if wrapTarget != nil { endWrap(at: lastIndex) }
        })
        .onAppear { takeFocus() }
        .onScreenCovered { covered in
            guard covered else {
                takeFocus()
                #if os(tvOS)
                keepPlace(of: lastIndex)
                #endif
                return
            }
            cancelWrap()
            infoRelease?.cancel()
            // The block shows the focused game, not what a run of steps left it at
            guard follower.settling else { return }
            follower.settle()
            settled += 1
        }
        .onDisappear {
            focus.carry = nil
            focus.nextRow = nil
            cancelWrap()
            infoRelease?.cancel()
        }
        .screenTask(id: ids) {
            await spots.enter()
            await spots.buildTheRest(actions.navigator.playerRest)
        }
        // The information of the game the focus rests on is looked up (the store decides from its cache whether it is due), not that of
        // the games a held direction passes (#102)
        .screenTask(id: rested.id) {
            // Nor for every game quick presses pass
            try? await Task.sleep(for: .milliseconds(Motion.infoHoldStep))
            guard !Task.isCancelled else { return }
            metadata.ensure(rested)
            // Focused about a second: its overview's details are fetched ahead
            try? await Task.sleep(for: .seconds(1))
            guard !Task.isCancelled, metadata.hasOverview(rested) else { return }
            await metadata.loadDetails(rested)
        }
        // The game background follows the focus with a short delay, so it does not flicker while scrolling fast; it is loaded
        // again only when this game's own artwork changes, not at another game's download
        .screenTask(id: "\(GameArt.key(hostID, rested.id))#\(art.artwork.revision(hostID: hostID, appID: rested.id))") {
            // The delay comes first: quick presses pass several games, and each one's hero was read, decoded and stored before the
            // delay cancelled it (#102)
            try? await Task.sleep(for: .milliseconds(140))
            guard !Task.isCancelled else { return }
            let (image, animation) = await heroImage(rested)
            guard !Task.isCancelled else { return }
            let hero = GameArt(hostID: hostID, app: rested, image: image, animation: animation)
            // The same picture again (the library shown anew, the same revision) leaves the backdrop alone
            if art.hero != hero { art.hero = hero }
        }
    }

    /// The library opens or comes back. The covers register after the screen shows, and the model would take whichever comes first: the
    /// game that had the focus when the library was left (or was remembered from the last time), else the first one, takes it, and the
    /// row stands scrolled to it.
    private func takeFocus() {
        let focusedID = apps.first { focus.focused == AnyHashable(Self.id($0)) }?.id
        let index = LibraryFocus.initial(apps: apps.map(\.id), focused: focusedID, remembered: actions.homeGame(hostID: hostID))
        lastIndex = index
        actions.rememberHomeGame(hostID: hostID, appID: apps[index].id)
        focus.focus(Self.id(apps[index]))
        if !spots.shows(from: place(index)) { scroll(to: index) }
    }

    /// After a run of quick presses the info block takes the focused game once no step came for ``Motion/infoHoldSettle`` ms.
    private func settleInfo() {
        infoRelease?.cancel()
        guard follower.settling else { return }
        infoRelease = Task {
            try? await Task.sleep(for: .milliseconds(Motion.infoHoldSettle))
            guard !Task.isCancelled else { return }
            follower.settle()
            settled += 1
        }
    }

    /// How far the row is scrolled when cover [index] rests. On iPhone Duo never past the row's end: closed, the scroll view counts the display's
    /// inset under the rail to its content and would go further.
    private func place(_ index: Int) -> Double {
        let metrics = metrics
        return stage.px(duo == nil ? metrics.covers.restPlace(index) : row(metrics).restPlace(index))
    }

    private func row(_ metrics: HomeMetrics) -> CoverRow { CoverRow(covers: metrics.covers, count: apps.count, room: stage.width - metrics.rowInset) }

    #if os(tvOS)
    /// On its way back to the game the system's focus passes a neighbour, and its engine scrolls the row there: the row keeps cover [index] at
    /// its start until the focus has arrived, or the player moves it.
    private func keepPlace(of index: Int) {
        Task {
            let end = ContinuousClock.now + FocusModel.arrival
            while ContinuousClock.now < end, lastIndex == index, apps.indices.contains(index), focus.focused == AnyHashable(Self.id(apps[index])) {
                if !spots.shows(from: place(index)) { scroll(to: index) }
                try? await Task.sleep(for: .milliseconds(16))
            }
        }
    }
    #endif

    /// Puts cover [index] at the row's start at once; a glide stops.
    private func scroll(to index: Int) {
        follow.glide.stop()
        var transaction = Transaction()
        transaction.disablesAnimations = true
        spots.head(for: place(index))
        withTransaction(transaction) { position.scrollTo(x: place(index)) }
    }

    private func cancelWrap() {
        wrap?.cancel()
        wrapTarget = nil
        rowAlpha = 1
        rowBounce = 0
    }

    /// The row follows a focus step to cover [index], from wherever a trip round it has come to. Once the trip has arrived the overshoot
    /// settles by itself while the row goes on, as on Android: a held direction takes its next step in the middle of it.
    private func endWrap(at index: Int) {
        if wrapTarget != nil { cancelWrap() }
        spots.head(for: place(index))
        if reduceMotion { scroll(to: index) } else { follow.anchor(at: place(index), unit: stage.scale, reduced: false) }
    }

    /// Left or Right on the cover [item] (`GameLibrary`'s key handler of Android, ``FocusModel/carry``). Past an end of the row the row
    /// glides round first and the focus moves when it is there, so quick presses never leave the focus on a cover off the screen (#97);
    /// nothing else moves it meanwhile (``LibraryWrap/step(_:repeats:running:index:last:)``). Nil: the focus moves at once, by the row's own
    /// step, or round it with reduced motion or two games.
    private func carry(_ item: AnyHashable, _ direction: FocusDirection) -> Bool? {
        guard direction == .left || direction == .right, let index = apps.firstIndex(where: { AnyHashable(Self.id($0)) == item }) else { return nil }
        let last = apps.count - 1, target = direction == .left ? last : 0
        switch LibraryWrap.step(direction == .left ? -1 : 1, repeats: HoldPace.shared.repeats, running: wrapTarget != nil, index: index, last: last) {
        case .pass: return nil
        case .stay: return false
        case .end:
            HoldPace.shared.end()
            return false
        case .round:
            guard !reduceMotion, LibraryWrap.isWrap(from: index, to: target, count: apps.count) else { return nil }
            glide(to: target, from: index)
            return true
        }
    }

    /// Far away the row fades out, jumps near the other end and fades in; then it glides there without slowing down, the focus moves to
    /// cover [target] and the row overshoots the end a little and settles back.
    private func glide(to target: Int, from source: Int) {
        cancelWrap()
        wrapTarget = target
        let from = AnyHashable(Self.id(apps[source])), to = AnyHashable(Self.id(apps[target]))
        wrap = Task { @MainActor in
            if abs(target - source) > LibraryWrap.glideItems {
                withAnimation(.easeOut(duration: 0.11)) { rowAlpha = LibraryWrap.hidden }
                try? await Task.sleep(for: .milliseconds(110))
                guard !Task.isCancelled else { return }
                scroll(to: target == 0 ? LibraryWrap.glideItems : max(target - LibraryWrap.glideItems, 0))
                try? await Task.sleep(for: .milliseconds(40))
                guard !Task.isCancelled else { return }
                withAnimation(.easeOut(duration: 0.26)) { rowAlpha = 1 }
            }
            let covers = metrics.covers
            let distance = abs(covers.itemStart(target) - covers.itemStart(source))
            spots.head(for: place(target))
            follow.glide.run(to: place(target), duration: 0.36, curve: LibraryWrap.curve)
            while follow.glide.isGliding {
                try? await Task.sleep(for: .milliseconds(8))
                guard !Task.isCancelled else { return }
            }
            // Something else took the focus or a game starts: the row goes back to the cover it left
            guard focus.focused == from, !actions.connection.isActive else { return endWrap(at: lastIndex) }
            focus.focus(to)
            // Arriving at the last cover the content moves left, at the first one right
            let overshoot = LibraryWrap.bounce(distance: distance) * (target == 0 ? 1 : -1)
            withAnimation(.easeOut(duration: 0.09)) { rowBounce = overshoot }
            try? await Task.sleep(for: .milliseconds(90))
            guard !Task.isCancelled else { return }
            // The trip is over also when the library was sorted anew meanwhile and the focus kept its place in it
            wrapTarget = nil
            withAnimation(.spring(response: 0.34, dampingFraction: 0.36)) { rowBounce = 0 }
        }
    }

    /// The game background's image: the SteamGridDB hero, else the cover, else the PC's box art; and the hero's animation
    /// when it is one (it plays as the game background, the image being its first frame).
    private func heroImage(_ app: HostApp) async -> (CGImage?, AnimatedSource?) {
        // DELOS's own entries have bundled artwork; a game has SteamGridDB's, else the PC's box art
        if BundledArtwork.kind(app) != nil { return (await art.image(hostID: hostID, app: app, kind: .hero), nil) }
        if art.artwork.enabled {
            if let hero = await art.image(hostID: hostID, appID: app.id, kind: .hero) {
                return (hero, await art.animation(hostID: hostID, app: app, kind: .hero))
            }
            if let cover = await art.image(hostID: hostID, appID: app.id, kind: .cover) { return (cover, nil) }
        }
        return (await art.boxArt(hostID: hostID, appID: app.id, hosts: hosts), nil)
    }

    static func id(_ app: HostApp) -> String { "app-\(app.id)" }
}

/// The covers of the row. Equatable: the library around them is redrawn at every step of the focus and while its scroll
/// position moves, the covers only when what they show changes; each cover's focus look follows its own item's focus
/// (``FocusModel/isFocused(_:)``), so a step redraws the cover that loses the focus and the one that gains it.
private struct LibraryCovers: View, Equatable {
    let hostID: String
    let apps: [HostApp]
    let focus: FocusModel
    let actions: ShellActions
    let sight: HomeSight
    /// The running game and the last one played.
    let running: Int?
    let last: Int?
    let row: CoverRow
    private var covers: CoverGeometry { row.covers }
    /// The room before the first cover, after the last one and above and below them, points.
    let start: CGFloat
    let end: CGFloat
    let pad: CGFloat
    let focusedIndex: Int
    /// Where the row shows its content, per cover, and which are built (``RowSpots``).
    let spots: RowSpots
    /// The focused game has a picture in iPhone Duo's boxes over the row.
    let picture: Bool
    @Environment(HostStore.self) private var hosts
    @Environment(\.duo) private var duo
    @Environment(\.stage) private var stage

    nonisolated static func == (a: LibraryCovers, b: LibraryCovers) -> Bool {
        a.hostID == b.hostID && a.apps == b.apps && a.focus === b.focus && a.actions === b.actions && a.sight === b.sight && a.running == b.running
            && a.last == b.last && a.row == b.row && a.start == b.start && a.end == b.end
            // Nor the focused index: each cover's focus follows its own item, and the focused cover is drawn by its own focus
            // (``slot``), so a focus step does not run this body
            && a.pad == b.pad
            && a.spots === b.spots && a.picture == b.picture
    }

    /// A or a tap on [app] opens its menu (another game runs on the PC) instead of starting it.
    private func offersChoices(_ app: HostApp) -> Bool {
        let running = hosts.host(hostID).flatMap { $0.runningAppID == 0 ? nil : $0.runningAppID }
        let known = running.flatMap { id in apps.first { $0.id == id }?.id }
        return GameActivation.of(app: app.id, running: known) == .offerChoices
    }

    var body: some View {
        let _ = BodyCount.note("covers", of: focus)
        let keys = apps.map { AnyHashable(GameLibrary.id($0)) }
        // iPhone Duo unfolded: over the row is the game's picture (``HomeDuoBoxes``), and beside that the rail
        let up = duo?.rail == nil || duo?.unfolded == false ? nil : AnyHashable(picture ? HomeDuoPicture.id(0) : "nav-devices")
        HStack(spacing: stage.px(covers.gap)) {
            ForEach(Array(apps.enumerated()), id: \.element.id) { index, app in
                CoverSlot(size: place(index).size, item: AnyHashable(GameLibrary.id(app)), focus: focus, spot: spots.spot(index)) {
                    let badge = coverBadge(app, index: index)
                    FocusItem(
                        id: GameLibrary.id(app), model: focus, moves: LibraryWrap.moves(index: index, ids: keys, up: up),
                        menu: { actions.gameMenu(hostID: hostID, app: app) },
                        // The offer menu plays its own OPEN cue, not SELECT
                        clickCue: offersChoices(app) ? nil : .select,
                        action: { actions.activate(hostID: hostID, app: app, focus: focus) }
                    ) { isFocused in
                        slot(app, index: index, badge: badge, focused: isFocused)
                    }
                    // Touch: a first tap only focuses the cover (its hero, info and chips follow), a tap on the focused one starts
                    // or resumes it, as a settings row's; a tap meant to look at a game never launches it
                    .focusingOnFirstTap()
                    // Its place in the row's content, from the row's own layout: no geometry reader per cover (``focusPlace``), and
                    // where the row shows it (``ScrollSpot``), from which it dissolves at the edges and knows whether it is in view
                    .environment(\.focusPlace, place(index))
                    .environment(\.scrollSpot, spots.spot(index))
                    // The cover dissolves in the row's faded edges through a mirror of its own (``Cover``), so its focus look never
                    // sits in an effect layer
                    .environment(\.dissolveMirrored, true)
                    // Left to right, as Android's lazy row composes them
                    .staggerEntrance(index: min(index, Motion.staggerCap))
                    .modifier(DuoGapGlide(index: index, focused: focusedIndex, row: row, spot: spots.spot(index)))
                    .modifier(CoverDescent(app: app, index: index, spot: spots.spot(index)))
                }
            }
        }
        .padding(.leading, start)
        .padding(.trailing, end)
        .padding(.vertical, pad)
        // The row gives the focus back to the cover it had last when the focus comes from outside (Down from the top
        // navigation), as a focus group of Android's lazy row does
        .onChange(of: keys, initial: true) { _, now in focus.restoreFocus(in: Self.group, items: now) }
    }

    /// The restoring focus group of the covers (``FocusModel/restoreFocus(in:items:)``).
    static let group = "library-covers"

    /// Cover [index] ([app]). Equatable: a run of the row's body redraws only the covers whose values changed (#102).
    private func slot(_ app: HostApp, index: Int, badge: CoverBadge?, focused: Bool) -> some View {
        CoverInRun(cover: Cover(hostID: hostID, app: app, wide: index == 0, focused: focused, badge: badge,
                                marks: actions.marks(hostID: hostID, appID: app.id), geometry: covers, sight: sight))
            .onAppear { BodyCount.note("cover-made", of: focus) }
    }

    /// The badge on [app], the cover at [index]: running, or the last played on the first cover.
    private func coverBadge(_ app: HostApp, index: Int) -> CoverBadge? {
        if app.id == running { return .running }
        return index == 0 && app.id == last ? .lastPlayed : nil
    }

    /// Cover [index]'s frame in the row's content (points) (``CoverPlaces``).
    private func place(_ index: Int) -> CGRect {
        CoverPlaces(start: start, pad: pad, covers: covers, scale: stage.scale).place(index)
    }
}

/// When a cover of Home's row is built. All the covers of a library that is made in one turn of the main thread
/// held the screen for 300 to 400 ms on an iPhone 14 Pro Max with 64 games (DELOS-apple#88).
enum CoverBuild {
    /// Covers on each side of the focused one that are there from the first frame: more than any stage shows.
    static let near = 8
    /// The others wait for the screen's transition and the covers' entrance to end, ms.
    static let settle = 1000
    /// Then one after another, the nearest to those in view first, ms apart.
    static let step = 24
    /// While the row and the player's hands have been still for this long.
    static let rest = Duration.milliseconds(300)

    /// When a library of [count] games has all its covers, if nobody disturbs it, ms after it is shown.
    static func complete(count: Int) -> Int { settle + max(count - near - 1, 0) * step }

    /// What is built in a frame of a scroll towards [direction] (1: to the later covers, -1: to the earlier, 0: none) that shows the covers
    /// [shown] of [count]: those in view, and the next one ahead, as far ahead as there are covers in view. One in a frame: a fling finds them made,
    /// and no frame makes two.
    static func wanted(shown: Range<Int>, direction: Int, count: Int, built: (Int) -> Bool) -> [Int] {
        var wanted = shown.filter { !built($0) }
        guard wanted.isEmpty, direction != 0, !shown.isEmpty else { return wanted }
        let ahead = (1...shown.count).lazy.map { direction > 0 ? shown.upperBound - 1 + $0 : shown.lowerBound - $0 }
        if let next = ahead.first(where: { (0..<count).contains($0) && !built($0) }) { wanted.append(next) }
        return wanted
    }

    /// The cover that is built next at rest: the one nearest to those in view; nil: all are there.
    static func nearest(to shown: Range<Int>, count: Int, built: (Int) -> Bool) -> Int? {
        (0..<count).filter { !built($0) }.min { distance($0, shown) < distance($1, shown) }
    }

    private static func distance(_ index: Int, _ shown: Range<Int>) -> Int { max(shown.lowerBound - index, index - shown.upperBound + 1, 0) }

    /// The cover beside [item] among [items] when it is not there yet ([built]), for the step to it; nil: the step finds its own way.
    static func next(from item: AnyHashable, _ direction: FocusDirection, in items: [AnyHashable], built: (AnyHashable) -> Bool) -> AnyHashable? {
        guard direction == .left || direction == .right, let index = items.firstIndex(of: item) else { return nil }
        let next = index + (direction == .left ? -1 : 1)
        return items.indices.contains(next) && !built(items[next]) ? items[next] : nil
    }
}

/// The place of a cover in Home's row, with the cover and its focus item in it once the row has built it (``RowSpots``), or as soon as it has the
/// focus. Its size never changes, so the row's layout is whole from the start; a step to a cover that is not there yet finds it
/// (``GameLibrary``'s ``FocusModel/nextRow``).
private struct CoverSlot<Content: View>: View {
    let size: CGSize
    let item: AnyHashable
    let focus: FocusModel
    let spot: ScrollSpot
    @ViewBuilder let content: () -> Content

    var body: some View {
        // The focus is read only until then
        let now = spot.built || focus.isFocused(item)
        ZStack { if now { content() } }
            .frame(width: size.width, height: size.height)
            .onChange(of: now, initial: true) { _, now in if now { spot.build() } }
    }
}

/// A row of covers on its way to another pose of iPhone Duo: its size against the new one, and how far its start is from the new one (points).
private struct DuoRowShift: Equatable {
    var scale: Double
    var x: Double
    var y: Double
    static let rest = DuoRowShift(scale: 1, x: 0, y: 0)
}

/// What keeps its own size in a cover of the scaled row (``DuoRowGlide``), against the row's scale: from [from] back to 1 with each turn of the pose.
/// The turns are counted, for a scale that is 1 before and after would not animate at all.
struct CoverTurn: Equatable, Animatable {
    private var from = 1.0
    private var turns = 0.0
    /// The turns as shown: the only part that animates.
    private var shown = 0.0

    /// The row has its new size and is drawn at the old one: a change of its own, before the animated ``settle()``, for the one that brings the new
    /// covers has no animation (``LibraryCovers``).
    mutating func start(from: Double) {
        self.from = from
        shown = turns
        turns += 1
    }

    mutating func settle() { shown = turns }

    nonisolated var animatableData: Double {
        get { shown }
        set { shown = newValue }
    }

    var scale: Double { 1 + (from - 1) * min(max(turns - shown, 0), 1) }
}

/// Draws at the scale of [turn] (``CoverTurn``): a badge or a hint of a cover at its own size in the scaled row, a name on its way to its new size.
struct ChipSize: ViewModifier, Animatable {
    var turn: CoverTurn
    let anchor: UnitPoint
    @Environment(\.duo) private var duo

    nonisolated var animatableData: Double {
        get { turn.animatableData }
        set { turn.animatableData = newValue }
    }

    @ViewBuilder func body(content: Content) -> some View {
        // Elsewhere no effect at all: also one of 1 puts the text on other pixels
        if duo == nil { content } else { content.scaleEffect(turn.scale, anchor: anchor) }
    }
}

/// The focus look of a cover of the row, whose ring keeps its width in the scaled row (``CoverTurn``).
private struct CoverLook: ViewModifier, Animatable {
    let focused: Bool
    let corner: Double
    /// The wide first cover grows to the left only.
    let wide: Bool
    var turn: CoverTurn

    nonisolated var animatableData: Double {
        get { turn.animatableData }
        set { turn.animatableData = newValue }
    }

    func body(content: Content) -> some View {
        content.focusLook(focused, scale: CoverGeometry.focusScale, ring: CoverGeometry.ring * turn.scale, glowBlur: 80, glowY: 30, corner: corner,
                          anchor: wide ? .trailing : .center, sweep: true, glowSpread: -18, gap: CoverGeometry.ringGap * turn.scale)
    }
}

/// A chip in a cover of iPhone Duo's row, with its [words] or as the icon alone (``HomeDuoChips``): in another pose the one fades into the other,
/// with the pose's own animation. Its place is the cover's at once, as everything else in the row (``DuoRowGlide``).
private struct DuoChipFade<Chip: View>: View {
    let words: Bool
    let alignment: Alignment
    @ViewBuilder let chip: (Bool) -> Chip
    @Environment(\.duo) private var duo

    var body: some View {
        if duo == nil { chip(words) } else {
            ZStack(alignment: alignment) {
                if words { chip(true).fixedSize().transition(.opacity) } else { chip(false).transition(.opacity) }
            }
            .animation(DuoMotion.current, value: words)
            .geometryGroup()
        }
    }
}

/// Draws the row's content by [shift] about [anchor], the focused cover's top leading corner in it.
private struct DuoRowGlide: ViewModifier {
    let shift: DuoRowShift
    let anchor: CGPoint
    @Environment(\.duo) private var duo

    @ViewBuilder func body(content: Content) -> some View {
        if duo == nil { content } else {
            // From the content's corner, not by a share of its size: in the first frame that is still the old one's
            content.scaleEffect(shift.scale, anchor: .topLeading)
                .offset(x: shift.x + anchor.x * (1 - shift.scale), y: shift.y + anchor.y * (1 - shift.scale))
        }
    }
}

/// The covers' geometry with iPhone Duo's pose: it glides with a change of the pose, by the same animation as everything else, and changes at once when
/// the library changed (its games, a filter).
private struct DuoCovers: Equatable {
    let row: CoverRow
    var covers: CoverGeometry { row.covers }
    let pose: DuoPose?
    let unfolded: Bool
    /// Where the covers' top is, stage pixels; asked by the row alone.
    let top: Double

    init(row: CoverRow, duo: Duo?, top: Double = 0) {
        self.row = row
        self.top = top
        pose = duo?.pose
        unfolded = duo?.unfolded ?? false
    }

    /// For one cover, which has no row.
    init(covers: CoverGeometry, duo: Duo?) { self.init(row: CoverRow(covers: covers, count: 1, room: 0), duo: duo) }

    @MainActor func motion(from old: DuoCovers) -> Animation? { pose == old.pose && unfolded == old.unfolded ? nil : DuoMotion.current }
}

/// Where iPhone Duo's row shows cover [index]: partly open, past the fold (``CoverRow``). Between two poses the row is scaled as a whole
/// (``DuoRowGlide``), but its gaps are not in the covers' ratio, and partly open one reaches over the fold: the cover starts as far from cover
/// [focused], which the row holds, as it stood and glides to its place.
private struct DuoGapGlide: ViewModifier {
    let index: Int
    let focused: Int
    let row: CoverRow
    let spot: ScrollSpot
    @Environment(\.duo) private var duo
    @Environment(\.stage) private var stage
    /// Stage pixels still to go.
    @State private var left = 0.0

    @ViewBuilder func body(content: Content) -> some View {
        if duo == nil { content } else {
            content.offset(x: spot.shift).offset(x: stage.px(left))
                .onChange(of: DuoCovers(row: row, duo: duo)) { old, now in
                    guard let motion = now.motion(from: old) else { return left = 0 }
                    let away = { (row: CoverRow) in row.shown(index, focused: focused) - row.shown(focused, focused: focused) }
                    left = away(old.row) * now.covers.height / old.covers.height - away(now.row)
                    withAnimation(motion) { left = 0 }
                }
        }
    }
}

/// iPhone Duo's row comes to rest clear of an active fold (``CoverRowRest``), and a player's scroll takes it from the cover it was on its way to.
private struct DuoRowRest: ViewModifier {
    let row: CoverRow
    let spots: RowSpots
    @Environment(\.duo) private var duo
    @Environment(\.stage) private var stage

    @ViewBuilder func body(content: Content) -> some View {
        if duo == nil { content } else {
            content.scrollTargetBehavior(CoverRowRest(row: row, unit: stage.scale))
                .onScrollPhaseChange { _, phase in if ScrollGlide.isPlayers(phase) { spots.head(for: nil) } }
        }
    }
}

/// Where the covers of Home's row lie in its content (points): after the leading room [start], at each one's start in the row,
/// below the vertical room [pad]; the first cover is the wide one.
struct CoverPlaces: Equatable {
    let start: CGFloat
    let pad: CGFloat
    let covers: CoverGeometry
    /// Points per stage pixel.
    let scale: Double

    func place(_ index: Int) -> CGRect {
        CGRect(x: start + CGFloat(covers.itemStart(index) * scale), y: pad,
               width: CGFloat((index == 0 ? covers.wide : covers.tile) * scale), height: CGFloat(covers.height * scale))
    }
}

/// The ``ScrollSpot`` of each cover of Home's row. On every frame the row moves (SwiftUI's own scroll, or a layered glide of the
/// focus steps that SwiftUI does not see: ``ScrollGlide/layered``) it tells each cover near an edge where it is, and the one
/// frame after it leaves that strip; the others hear only that they come into view or leave it. SwiftUI hears of it once the row rests, so a frame
/// of a scroll, the player's finger's too, draws nothing (#102, #88). It also says which covers are built (``CoverBuild``).
@MainActor
final class RowSpots {
    /// The row's places, the row, how long the faded strips at its edges are and how far a cover's focus look reaches beyond it (points).
    struct Layout: Equatable {
        let places: CoverPlaces
        let row: CoverRow
        let start: Double
        let end: Double
        let room: Double
        var count: Int { row.count }
        var reach: Double { max(start, end) + room }

        /// Whether a cover from [from] to [to] in the viewport lies in a strip, its focus look counted.
        func inStrip(from: Double, to: Double, viewport: Double) -> Bool {
            to + room > 0 && from - room < start || to + room > viewport - end && from - room < viewport
        }
    }

    struct Geometry: Equatable {
        let offset: Double
        let viewport: Double
        let content: Double
        /// How far the row scrolls.
        let end: Double
    }

    /// What the row's edges dissolve by.
    let fade = SpotFade()
    private var spots: [ScrollSpot] = []
    /// The games the spots are of.
    private var ids: [Int] = []
    /// The covers in view, and when the row last moved.
    private var shown = 0..<0
    private var moved = ContinuousClock.now
    private var layout: Layout?
    /// Where the covers lie in the content.
    private var places: [CGRect] = []
    private var offset = 0.0
    private var viewport = 0.0
    /// The row moves, until it has stood for ``stand``.
    private(set) var moving = false
    private var standing: Task<Void, Never>?
    static let stand = Duration.milliseconds(200)
    /// Faster than this, in viewports a second, no cover has its blurs made on the way: nobody sees them, and the scroll needs the time.
    static let fast = 1.0
    /// The covers told that they are near an end (``ScrollSpot/nears``).
    private var told: Set<Int> = []
    /// The row glides to another of iPhone Duo's poses (``DuoRowGlide``), where no cover is where its place and the offset say: only the row's own
    /// fade shows at its edges.
    private var resting = false
    /// The covers are told of a fold.
    private var shifted = false
    private var turns = 0
    /// Where the row is on its way to rest (points); nil while the player scrolls it.
    private(set) var heading: Double?

    /// The row goes to [place] (points), or is the player's.
    func head(for place: Double?) {
        heading = place
        showAll()
    }

    /// No cover dissolves until ``wake(_:)`` gets the number this returns.
    func rest() -> Int {
        turns += 1
        resting = true
        showAll()
        return turns
    }

    /// The glide [turn] has ended; an earlier one than the last changes nothing.
    func wake(_ turn: Int) {
        guard turn == turns else { return }
        resting = false
        showAll()
    }

    /// Whether the row shows its content from [place] now.
    func shows(from place: Double) -> Bool { viewport > 0 && abs(offset - place) < 0.5 }

    /// The row is of the games [ids] now: each keeps its spot, a new one is built with this drawing if it is within ``CoverBuild/near`` places of
    /// cover [focused].
    /// [entering]: the first row it is given comes in with its screen, and is built by ``enter()``.
    func list(_ ids: [Int], around focused: Int, entering: Bool = false, of focus: FocusModel? = nil) {
        fade.focus = focus
        guard ids != self.ids else { return }
        if self.ids.isEmpty, entering { self.entering = focused }
        let near = self.entering == nil ? CoverBuild.near : 0
        let known = Dictionary(zip(self.ids, spots)) { first, _ in first }
        spots = ids.enumerated().map { known[$1] ?? ScrollSpot(fade: fade, built: abs($0 - focused) <= near) }
        self.ids = ids
    }

    /// The cover the row comes in around; nil once the covers beside it are there.
    private var entering: Int?
    private let display = DisplayFrames()

    /// Builds the covers of a row that comes in, the nearest first, one in each frame the display shows. The first enters 120 ms after its screen
    /// and each next one 46 ms later (``Motion/staggerDelay(_:base:step:)``), so each is there before its turn. All in the frame the library opens in
    /// held an iPhone 14 Pro Max for 100 ms.
    func enter() async {
        guard let focused = entering else { return }
        func next() -> ScrollSpot? {
            CoverBuild.nearest(to: focused..<(focused + 1), count: spots.count, built: { spots[$0].built })
                .flatMap { abs($0 - focused) <= CoverBuild.near ? spots[$0] : nil }
        }
        if let frames = display.frames() {
            for await _ in frames {
                guard !Task.isCancelled, entering != nil, let next = next() else { break }
                next.build()
            }
            display.stop()
        }
        guard !Task.isCancelled else { return }
        // No display tells its frames
        while let next = next() { next.build() }
        entering = nil
        showAll()
    }

    /// The covers of ``list(_:around:)`` are laid out: each learns where it is now.
    func listed() { showAll() }

    /// Builds the covers nobody has scrolled to, one by one, while the library and [player] rest.
    func buildTheRest(_ player: PlayerRest) async {
        try? await Task.sleep(for: .milliseconds(CoverBuild.settle))
        while let next = CoverBuild.nearest(to: shown, count: spots.count, built: { spots[$0].built }) {
            while player.left(of: CoverBuild.rest) != nil || ContinuousClock.now - moved < CoverBuild.rest, !Task.isCancelled {
                try? await Task.sleep(for: PlayerRest.step)
            }
            guard !Task.isCancelled else { return }
            if spots.indices.contains(next) { spots[next].build() }
            try? await Task.sleep(for: .milliseconds(CoverBuild.step))
        }
    }

    /// Cover [index]'s spot.
    func spot(_ index: Int) -> ScrollSpot {
        while spots.count <= index { spots.append(ScrollSpot(fade: fade)) }
        return spots[index]
    }

    init() { fade.changed = { [weak self] in self?.follow() } }

    func configure(_ layout: Layout) {
        self.layout = layout
        places = (0..<layout.count).map(layout.places.place)
        _ = spot(max(layout.count - 1, 0))
        showAll()
    }

    /// The row shows its content from [offset] in a viewport [viewport] long (points); nil keeps the viewport.
    func show(offset: Double, viewport: Double? = nil) {
        let resized = viewport.map { $0 != self.viewport } ?? false, way = offset - self.offset
        self.offset = offset
        if let viewport { self.viewport = viewport }
        var speed = 0.0
        if way != 0 {
            let now = ContinuousClock.now
            speed = abs(way) / max((now - moved) / .seconds(1), 0.001)
            moved = now
            move()
        }
        show(all: resized, direction: way > 0 ? 1 : way < 0 ? -1 : 0, slow: speed < Self.fast * self.viewport)
    }

    private func showAll() { show(all: true, direction: 0) }

    /// The row moves: what moves by itself in the covers stops, until it has stood for a moment.
    private func move() {
        if !moving {
            moving = true
            for spot in spots { spot.stir() }
        }
        guard standing == nil else { return }
        standing = Task { [weak self] in
            while let left = self.map({ Self.stand - (.now - $0.moved) }), left > .zero { try? await Task.sleep(for: left) }
            guard let self else { return }
            (standing, moving) = (nil, false)
            settle()
        }
    }

    /// The row rests here.
    private func settle() {
        guard let layout else { return }
        for index in 0..<min(places.count, spots.count) {
            let spot = spots[index], place = shown(index)
            let from = Double(place.minX) - offset - layout.room, to = Double(place.maxX) - offset + layout.room
            spot.settle(strip: spot.near && fade.dissolve?.dissolves(length: viewport, from: from, to: to) == true, dims: dims, descent: descent)
        }
        nears()
    }

    /// A menu is open over the library, and the overview its covers leave for.
    private var dims = false
    private var descent = OverviewDescent()

    /// Tells the covers in view of an open menu and of the overview.
    func tell(dims: Bool, descent: OverviewDescent) {
        (self.dims, self.descent) = (dims, descent)
        for spot in spots { spot.tell(dims: dims, descent: descent) }
    }

    /// The row's fade changed.
    private func follow() {
        for spot in spots where spot.near { spot.move?() }
        if !moving { settle() }
    }

    /// Tells the covers that came near an end of the row, or left it.
    private func nears() {
        let now = Set(spots.indices.filter { spots[$0].isAhead })
        for index in told.subtracting(now) where spots.indices.contains(index) { spots[index].nears?(false) }
        for index in moving ? now.subtracting(told) : now { spots[index].nears?(true) }
        told = now
    }

    /// Tells the covers where they are: those in a strip, or that were in one, and those that came into view or left it; or [all].
    private func show(all: Bool, direction: Int, slow: Bool = true) {
        guard let layout else { return }
        shift(layout)
        var first: Int?, last = 0
        for index in 0..<min(places.count, spots.count) {
            let spot = spots[index], place = shown(index)
            let from = Double(place.minX) - offset, to = Double(place.maxX) - offset
            // In view: 1 % of it, `onScrollVisibilityChange`'s threshold
            let visible = viewport > 0 && min(to, viewport) - max(from, 0) >= 0.01 * Double(place.width)
            let near = !resting && layout.inStrip(from: from, to: to, viewport: viewport)
            if visible { (first, last) = (first ?? index, index) }
            if all || near || spot.near || spot.visible != visible { spot.show(offset: offset, viewport: viewport, near: near, visible: visible) }
        }
        let shown = first.map { $0..<(last + 1) } ?? 0..<0
        if shown != self.shown {
            self.shown = shown
            for index in spots.indices { spots[index].away = shown.isEmpty ? .max : min(abs(index - shown.lowerBound), abs(index - shown.upperBound + 1)) }
            if slow, moving { nears() }
        }
        if !moving { settle() }
        // The player scrolls it already
        if direction != 0 { entering = nil }
        guard entering == nil else { return }
        for index in CoverBuild.wanted(shown: shown, direction: direction, count: spots.count, built: { spots[$0].built }) { spots[index].build() }
    }

    /// Tells every cover how far the fold moves it on. One out of view has its place at the next rest at once, so only those in view follow the row
    /// frame by frame. While the row glides to another pose it is where it will rest, for its offset is still the old one's.
    private func shift(_ layout: Layout) {
        guard layout.places.covers.fold != nil || shifted else { return }
        shifted = layout.places.covers.fold != nil
        let scale = layout.places.scale, rest = heading ?? layout.row.settled(offset / scale) * scale
        let now = layout.row.shifts(at: (resting ? rest : offset) / scale), then = layout.row.shifts(at: rest / scale)
        for index in 0..<min(places.count, spots.count) {
            let place = places[index], shift = now(index) * scale, last = then(index) * scale
            let from = Double(place.minX) - offset, to = Double(place.maxX) - offset
            let away = !resting && (to + max(shift, last) < -layout.reach || from + min(shift, last) > viewport + layout.reach)
            spots[index].show(shift: away ? last : shift, restShift: last)
        }
    }

    /// Cover [index] in the content as the row shows it.
    private func shown(_ index: Int) -> CGRect { places[index].offsetBy(dx: spots[index].shift, dy: 0) }
}

/// The focused game's logo or title and the info row under it (`GameInfo` of DELOS for Android).
private struct GameInfo: View {
    let hostID: String
    let app: HostApp
    let pcName: String
    let running: Bool
    /// The Virtual display chip (``VirtualDisplayChip``).
    let virtualDisplay: Bool
    let playtime: Playtime
    let metrics: HomeMetrics
    let focus: FocusModel
    let sight: HomeSight
    /// Which way the title and the info row slide as the game changes (``Motion/infoTravel(from:to:slides:)``).
    var travel = 0
    /// The focus runs past the games: quiet bars stand in place of the block's content (``HeldInfo``).
    var passing = false
    @Environment(GameMetadataModel.self) private var metadata
    @Environment(HomeArt.self) private var art
    @Environment(\.matchGameColors) private var matchGameColors
    @Environment(\.stage) private var stage
    @Environment(\.reducedMotion) private var reduceMotion
    @Environment(\.delosColors) private var colors
    @Environment(\.heroLook) private var heroLook
    @State private var settled = SettledDetails()

    var body: some View {
        // Up to two genres and two themes: Steam's user tags when the game has them, else IGDB's lists; the facts first
        let data = metadata.data(for: app)
        let badges = GameBadges(
            running: running ? pcName : nil, hdr: data?.hdrBadge, completion: data?.completionSeconds.map(CompletionLength.init(seconds:)),
            virtualDisplay: virtualDisplay,
            genres: GameTags.topGenres(data?.candidate?.genres.filter { !$0.name.isEmpty } ?? [], steamTags: data?.steamTags ?? []),
            themes: GameTags.topThemes(data?.candidate?.themes.filter { !$0.name.isEmpty } ?? [], steamTags: data?.steamTags ?? []),
            // The colors of the animated background: the cover's, the game background's while those are unknown
            gameColors: matchGameColors ? art.gameColors(GameArt.key(hostID, app.id)) : nil)
        if let duo = metrics.duo {
            HomeDuoInfo(hostID: hostID, app: app, playtime: playtime, badges: badges, metrics: metrics, layout: duo, focus: focus,
                        sight: sight, travel: travel, passing: passing)
                .environment(\.delosColors, duoColors)
        } else {
            standard(badges, known: data != nil)
        }
    }

    /// iPhone Duo's words stand on the bare game background, so their small labels are as strong as the notes.
    private var duoColors: DelosColors {
        var colors = Legibility.header(colors, stage: stage, opacity: heroLook?.opacity, hero: art.hero != nil, luma: art.heroLuma)
        colors.text3 = colors.text2
        return colors
    }

    @ViewBuilder private func standard(_ badges: GameBadges, known: Bool) -> some View {
        // Another game (M1; HomeScreen.kt `title`): the old title leaves like the info row's old content, over the new one's place and
        // taking no room (``AnyTransition/titleLeave(travel:distance:)``); the new one enters by itself
        let title = ZStack(alignment: .leading) {
            GameTitle(hostID: hostID, app: app, metrics: metrics, sight: sight, width: metrics.infoWidth, travel: travel)
                .opacity(passing ? 0 : 1)
                .id(GameArt.key(hostID, app.id))
                .transition(.titleLeave(travel: travel, distance: stage.px(Motion.infoSlide)))
        }
        .animation(InfoFade.animation, value: GameArt.key(hostID, app.id))
        .modifier(TitleAway(sight: sight))
        // The name's or logo's own width does not cut the bar (HomeScreen.kt:1153)
        .frame(minWidth: stage.px(min(HeldInfo.titleWidth, metrics.logoWidth(stageWidth: stage.width))), alignment: .leading)
        .heldBlocks(passing, HeldInfo.title)
        let info = InfoRow(playtime: playtime, height: metrics.infoHeight,
                    hasFacts: badges.hasFacts, hasTags: badges.hasTags, above: metrics.blockAbove || metrics.beside,
                    identity: GameArt.key(hostID, app.id), travel: travel, revision: known, away: passing) { badges.facts } tags: { badges.tags }
            .frame(maxWidth: .infinity, alignment: .leading)
            .environment(\.delosColors, Legibility.header(colors, stage: stage, opacity: heroLook?.opacity, hero: art.hero != nil, luma: art.heroLuma))
            .heldBlocks(passing, HeldInfo.info)
            // Home's entrance (M1; HomeScreen.kt `infoIntro`): the info row rises in with the first covers
            .staggerEntrance(index: 0)
        if let tablet = metrics.tablet {
            // A tablet (variant A, HomeLayout.tablet; HomeScreen.kt · GameInfo): the title, the info row and the description in the
            // left column, the ratings and the facts in the right one, both centred on the band above the grown covers. Both enter with
            // Home (M1) and fade through with the game along the move; details that arrive while the game is shown fade in (the fade
            // alone), as does a box a game has and the last did not (HomeScreen.kt `TabletDetails`)
            let key = GameArt.key(hostID, app.id)
            let now = SettledDetails.Shown(game: key, details: metadata.details(for: app))
            let details = now.details
            HStack(alignment: .center, spacing: 0) {
                VStack(alignment: .leading, spacing: 0) {
                    title
                    Spacer().frame(height: stage.px(metrics.titleGap))
                    info.frame(maxWidth: .infinity, alignment: .leading)
                    Group {
                        if LightLook.on {
                            // The description's place is always as high as its lines, so the title and the info row stand still
                            about(settled.about ?? now, lines: tablet.lines)
                                .opacity(passing ? 0 : settled.opacity(now))
                                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                                .frame(height: stage.px(HomeLayout.tabletGap + Double(tablet.lines) * HomeLayout.aboutLine))
                        } else {
                            FadeThrough(identity: key, revision: details != nil, travel: travel, away: passing) { about(now, lines: tablet.lines) }
                                .frame(maxWidth: .infinity, alignment: .leading)
                        }
                    }
                    .heldBlocks(passing, HeldInfo.about, anchor: .top)
                    .staggerEntrance(index: 1)
                }
                // Each column centred on the band by itself: content that is leaving or arriving moves neither the other column nor
                // the band (HomeScreen.kt: both centred on the band)
                .frame(width: stage.px(tablet.column), height: stage.px(tablet.band), alignment: .leading)
                Spacer(minLength: 0)
                Group {
                    if LightLook.on {
                        right(settled.right ?? now, tablet: tablet).opacity(passing ? 0 : settled.opacity(now))
                    } else {
                        FadeThrough(identity: key, revision: details != nil, travel: travel, away: passing) { right(now, tablet: tablet) }
                    }
                }
                .frame(width: stage.px(tablet.details), height: stage.px(tablet.band), alignment: .leading)
                .heldBlocks(passing, HeldInfo.details)
                .staggerEntrance(index: 2)
            }
            .task(id: now) { if LightLook.on { await settled.take(now) } }
            // A column whose height changes with the game or with details that arrived glides to its new place on the geometry spring, so
            // the band's centring never jumps (HomeScreen.kt `detailsSize`); the fades carry their own timing
            .animation(reduceMotion ? nil : geometrySpring, value: key)
            .animation(reduceMotion ? nil : geometrySpring, value: details != nil)
            .frame(width: stage.px(max(stage.width - metrics.infoStart - HomeLayout.side - stage.safe.trailing, 0)),
                   height: stage.px(tablet.band), alignment: .leading)
        } else if metrics.beside {
            // Variant B (owner, 2026-12-15; HomeStandardInfo.kt · HomeStandard, HomeScreen.kt · GameInfo): the title and, beside it, the
            // info row's two-line form; the badges take the room up to the covers' end margin (they scroll where they do not fit)
            // The title box's width glides with the game on the geometry spring, carrying the info row beside it (not with reduced motion)
            HStack(alignment: .center, spacing: stage.px(HomeLayout.besideGap)) {
                title.fixedSize(horizontal: true, vertical: false)
                info.frame(maxWidth: .infinity, alignment: .leading)
            }
            .animation(reduceMotion ? nil : geometrySpring, value: GameArt.key(hostID, app.id))
            .frame(width: stage.px(max(stage.width - metrics.infoStart - HomeLayout.side - stage.safe.trailing, 0)), alignment: .leading)
        } else {
            VStack(alignment: .leading, spacing: 0) {
                title
                Spacer().frame(height: stage.px(metrics.titleGap))
                info.frame(maxWidth: stage.px(metrics.infoWidth), alignment: .leading)
            }
        }
    }
}

extension GameInfo {
    /// A tablet home's description of a game, nothing while its details are not known.
    @ViewBuilder private func about(_ shown: SettledDetails.Shown, lines: Int) -> some View {
        if let summary = shown.details?.summary {
            Text(summary)
                .font(DelosFonts.figtree(stage.tpx(HomeLayout.aboutSize)))
                .lineSpacing(stage.tpx(HomeLayout.aboutSize) * 0.5 - stage.px(6))
                .lineLimit(lines)
                // At its lines' own height: on Apple TV's stage it was otherwise cut to one line in a place high enough for two
                .fixedSize(horizontal: false, vertical: true)
                .foregroundStyle(colors.text.color)
                .textShadow(color: .black.opacity(0.55), radius: stage.px(4), y: stage.px(2), themed: true)
                .padding(.top, stage.px(HomeLayout.tabletGap))
        }
    }

    /// Its right column.
    @ViewBuilder private func right(_ shown: SettledDetails.Shown, tablet: HomeTablet) -> some View {
        if let details = shown.details {
            HomeTabletDetails(content: OverviewContent(details: details, library: [], region: Locale.current.region?.identifier), band: tablet.band)
                // The ratings' and the facts' grey labels stay legible over the game background under them (Legibility)
                .environment(\.delosColors, Legibility.overHero(colors, stage: stage, tablet: tablet, opacity: heroLook?.opacity,
                                                                luma: art.heroLuma))
        }
    }
}

/// The light look's description and right column (`HomeScreen.kt · rememberSettledDetails`): they wait until the row has glided to the
/// game (``wait``), then take it one after the other, a frame each, in the same views, and fade in. Laid out while the row moves, beside
/// the old game's on their way out, they made every tenth frame of an Android TV late.
@MainActor
@Observable
final class SettledDetails {
    struct Shown: Equatable {
        let game: String
        let details: GameDetails?

        /// Whether [other] shows the same: the same game, its details there or not in both.
        func same(_ other: Shown?) -> Bool { game == other?.game && (details == nil) == (other?.details == nil) }
    }

    /// From the focus step to the first of them, ms (`TV_DETAILS_MS`).
    static let wait = 260

    /// What each shows; nil: nothing was taken yet, the first game is there at once.
    private(set) var about: Shown?
    private(set) var right: Shown?
    private var fade = 1.0

    /// Nothing while they still hold another game than the one [now] shown.
    func opacity(_ now: Shown) -> Double {
        guard let about, let right else { return 1 }
        return now.same(about) && now.same(right) ? fade : 0
    }

    func take(_ now: Shown) async {
        if let about, let right, !now.same(about) || !now.same(right) {
            fade = 0
            try? await Task.sleep(for: .milliseconds(Self.wait))
            guard !Task.isCancelled else { return }
        }
        about = now
        try? await Task.sleep(for: Self.frame)
        guard !Task.isCancelled else { return }
        right = now
        guard fade < 1 else { return }
        try? await Task.sleep(for: Self.frame)
        guard !Task.isCancelled else { return }
        withAnimation(Motion.fastOutSlowIn(Motion.fade)) { fade = 1 }
    }

    private static let frame = Duration.milliseconds(17)
}

extension Legibility {
    /// [colors] with the dim text (``DelosColors/text3``) as legible as ``Legibility`` asks over the game background where a tablet
    /// home's right column lies ([luma] of the shown background, at [opacity] over the theme color); [colors] itself before the
    /// background is measured or without one (HomeScreen.kt `legibleOverHero`).
    static func overHero(_ colors: DelosColors, stage: Stage, tablet: HomeTablet, opacity: Double?, luma: HeroLuma?) -> DelosColors {
        let right = stage.width - HomeLayout.side - stage.safe.trailing
        guard let background = heroLuminance(colors, stage: stage, opacity: opacity, luma: luma, left: right - tablet.details, top: tablet.bandTop,
                                             right: right, bottom: tablet.bandTop + tablet.band) else { return colors }
        var legible = colors
        legible.text3 = toward(colors.text3, colors.text, background: background)
        return legible
    }

    /// [colors] for the light theme's small texts over the game background at the left of a screen's upper half (Home's info row, Game
    /// info's header): the greys and the accent text move towards the text color as far as the background there needs. The dark theme
    /// keeps its colors: its texts have a dark shadow there, which would only smudge dark text. [hero]: a game background is shown
    /// (HomeScreen.kt `legibleHeader`).
    static func header(_ colors: DelosColors, stage: Stage, opacity: Double?, hero: Bool, luma: HeroLuma?) -> DelosColors {
        guard !colors.dark, hero, let opacity, opacity > 0 else { return colors }
        let background = heroLuminance(colors, stage: stage, opacity: opacity, luma: luma, left: 0, top: stage.height * 0.1,
                                       right: stage.width * 0.6, bottom: stage.height * 0.55)
            ?? opacity * unmeasuredHero + (1 - opacity) * luminance(colors.bg)
        return colors.mappingText { toward($0, colors.text, background: background) }
    }

    /// The luminance taken for a game background that is not measured (yet): the colored placeholder of an app without artwork, a mid tone.
    private static let unmeasuredHero = 0.2

    /// How bright the game background is in a rectangle of the stage, stage pixels ([luma] of the shown one, at [opacity] over the theme
    /// color); nil before it is measured or without one.
    private static func heroLuminance(_ colors: DelosColors, stage: Stage, opacity: Double?, luma: HeroLuma?, left: Double, top: Double,
                                      right: Double, bottom: Double) -> Double? {
        guard let luma, let opacity, opacity > 0 else { return nil }
        let at = HeroArea.fractions(of: CGRect(x: left, y: top, width: right - left, height: bottom - top), stage: stage)
        return luma.over(left: at.minX, top: at.minY, right: at.maxX, bottom: at.maxY, under: luminance(colors.bg), opacity: opacity)
    }
}

/// A tablet home's right column (variant A, ``HomeTablet``; HomeScreen.kt · HomeTabletDetails): the critics' and players' rings and
/// the age rating as Game info's header shows them, their rings filling as the game comes in, and under them About's facts card
/// with the rows that fit the [band] whole (stage px; `GameOverview.kt · WholeRows`). The card fills the column whatever its text
/// (HomeScreen.kt measures it at the column's width); long values wrap inside it.
struct HomeTabletDetails: View {
    let content: OverviewContent
    let band: Double
    @Environment(\.stage) private var stage
    @State private var active = false

    var body: some View {
        // In the light look the rings are there at once: they take the next game in place (HomeScreen.kt: `reducedMotion || tv`)
        let filled = active || LightLook.on
        // The facts card under the ratings with as many whole rows as fit the band, else the ratings alone
        ViewThatFits(in: .vertical) {
            ForEach(Array(stride(from: FactTile.rows(content.facts.count), through: 1, by: -1)), id: \.self) { rows in
                VStack(alignment: .leading, spacing: stage.px(HomeLayout.detailsGap)) {
                    HeaderRatings(content: content, active: filled)
                    FactsCard(facts: content.facts, rows: rows).frame(maxWidth: .infinity, alignment: .leading).background(OverviewCard())
                }
            }
            HeaderRatings(content: content, active: filled)
        }
        .frame(maxHeight: stage.px(band))
        .onAppear { active = true }
    }
}

/// The Virtual display chip of the info row (`virtualDisplay` in `GameInfo` of DELOS for Android): on Desktop, when the PC
/// can stream to a virtual display of its own.
enum VirtualDisplayChip {
    static func shows(app: HostApp, support: VirtualDisplaySupport?) -> Bool {
        BundledArtwork.kind(app) == .desktop && support?.capable == true
    }
}

/// What Home's title box shows for one game: its logo, its name, or nothing while the logo is looked for. A change of face for the
/// same game crossfades (``GameTitle``); a new revision of the same logo keeps the face and swaps the picture in place.
enum TitleFace: Equatable {
    case logo, name, pending

    init(logo: Bool, resolved: Bool) {
        self = logo ? .logo : resolved ? .name : .pending
    }
}

/// The SteamGridDB logo in the title box (fitted, at the start), else the name in a gradient from the text color into
/// the game background's main color; the space is kept while the logo is being looked for. Both enter by sliding in
/// from 32 px to the left over 800 ms. DELOS's own entries have no logo: they show their name.
struct GameTitle: View {
    let hostID: String
    let app: HostApp
    let metrics: HomeMetrics
    let sight: HomeSight
    let width: Double
    /// The title box's height on iPhone Duo, which fits the name to it (``HomeDuoTitle``); nil elsewhere.
    var box: Double?
    /// The side it enters from (``Motion/infoTravel(from:to:slides:)``; 0: from the right, as always).
    var travel = 0
    @Environment(HomeArt.self) private var art
    @Environment(\.delosColors) private var colors
    @Environment(\.stage) private var stage
    @Environment(\.reducedMotion) private var reduceMotion
    @State private var logo: CGImage?
    @State private var resolved = false
    /// The logo's animation when it is one.
    @State private var animation: AnimatedSource?
    /// The game [logo] belongs to: a new revision of the same game's artwork keeps it on screen until its replacement is
    /// decoded, instead of removing it and sliding the title in again.
    @State private var loadedKey: String?

    /// A face that goes for another of the same game fades out over ``Motion/fade``; the new one enters by itself (``TitleEntrance``).
    private static var faceChange: AnyTransition { .asymmetric(insertion: .identity, removal: .opacity.animation(InfoFade.animation)) }

    var body: some View {
        let key = GameArt.key(hostID, app.id)
        ZStack(alignment: .leading) {
            if let logo {
                let box = CGSize(width: stage.px(min(metrics.logoWidth(stageWidth: stage.width), width)),
                                 height: stage.px(self.box ?? metrics.titleBox - 2 * metrics.logoPad))
                // The chosen animated logo plays while anything may play: the focused game's logo is always on screen
                let fitted = self.box == nil ? box : HomeDuoTitle.fit(logo, box: box)
                LogoArt(logo: logo, animation: animation, box: fitted, playing: animation != nil && sight.artMotion)
                    .modifier(HomeDuoNameGlide(size: self.box == nil ? nil : Double(fitted.height)))
                    .accessibilityElement()
                    .accessibilityLabel(app.title)
                    .modifier(TitleEntrance(key: key + "/logo", reduced: reduceMotion, travel: travel))
                    .transition(Self.faceChange)
            } else if resolved {
                let fit = box.map { HomeDuoTitle.fit(app.title, width: width, box: $0) }
                let size = fit?.size ?? HomeLayout.titleSize(app.title, compact: metrics.compact)
                let placeholder = GameArt(hostID: hostID, app: app)
                let name = VStack(alignment: .leading, spacing: stage.tpx(size) * (HomeDuoTitle.line - 1.24)) {
                    ForEach(Array((fit?.lines ?? [app.title]).enumerated()), id: \.offset) { _, line in
                        Text(line)
                            .font(DelosFonts.unbounded(stage.tpx(size), .bold))
                            .tracking(-0.01 * stage.tpx(size))
                            .lineLimit(1)
                    }
                }
                .accessibilityElement(children: .combine)
                .foregroundStyle(LinearGradient(
                    stops: [.init(color: colors.text.color, location: 0.25),
                            .init(color: hsl(art.heroHue(key) ?? placeholder.hue2, 70, 58).color, location: 1)],
                    startPoint: .top, endPoint: .bottom))
                .modifier(HomeDuoNameGlide(size: fit == nil ? nil : size))
                ZStack(alignment: .leading) {
                    // In other lines on iPhone Duo the two cross-fade: two branches, so the leaving one keeps its own
                    if fit?.lines.count ?? 1 == 1 { name.transition(HomeDuoNameGlide.lines) } else { name.transition(HomeDuoNameGlide.lines) }
                }
                    // Beside the info row (B+) and in a box only as tall as the title needs (U2) the title's ink is centred on the box;
                    // beside, the title is at most a logo's width
                    .padding(.trailing, metrics.beside || fit != nil ? 0 : stage.px(metrics.compact ? HomeCompact.side : HomeLayout.side))
                    .frame(maxWidth: stage.px(metrics.beside ? metrics.logoWidth(stageWidth: stage.width) : width), alignment: .leading)
                    .offset(y: metrics.beside || metrics.inkCentred ? -HomeLayout.titleInkShift * stage.tpx(size) : 0)
                    .modifier(TitleEntrance(key: key, reduced: reduceMotion, travel: travel))
                    .transition(Self.faceChange)
            }
        }
        // The same game's logo replacing its name, or its name coming back while new artwork downloads (M1): the old face fades out
        // while the new one makes its entrance, a crossfade
        .animation(InfoFade.animation, value: TitleFace(logo: logo != nil, resolved: resolved))
        .frame(height: stage.px(box ?? metrics.titleBox), alignment: .leading)
        .task(id: "\(key)#\(art.artwork.revision(hostID: hostID, appID: app.id))#\(art.artwork.enabled)") {
            // DELOS's own entries keep their name as the logo; without SteamGridDB the name shows at once
            let lookup = BundledArtwork.kind(app) == nil && art.artwork.enabled
            let cached = art.cachedLogo(hostID: hostID, app: app)
            let sameGame = loadedKey == key
            loadedKey = key
            if !sameGame || cached != nil || !lookup {
                animation = nil
                logo = cached
                resolved = logo != nil || !lookup
            }
            guard lookup else { return }
            if cached == nil {
                let fetched = await art.logo(hostID: hostID, app: app)
                guard !Task.isCancelled else { return }
                logo = fetched
                animation = nil
                resolved = true
            }
            if logo != nil { animation = await art.animation(hostID: hostID, app: app, kind: .logo) }
        }
    }
}

/// A game's logo fitted into [box] at its start (the title box's look), its animation playing over the still first frame
/// (fitted and start-aligned the same) while [playing].
struct LogoArt: View {
    let logo: CGImage
    let animation: AnimatedSource?
    let box: CGSize
    let playing: Bool
    @Environment(\.displayScale) private var displayScale
    /// The animation has faded in over the logo: the still under it is hidden.
    @State private var animating = false

    var body: some View {
        SmallPicture(logo)
            .scaledToFit()
            .opacity(animating ? 0 : 1)
            .frame(maxWidth: box.width, maxHeight: box.height, alignment: .leading)
            .overlay {
                AnimatedArtLayer(source: animation, playing: playing, width: Int(box.width * displayScale),
                                 height: Int(box.height * displayScale), fit: true, alignment: .leading, covering: $animating)
            }
    }
}

/// The selection entrance of a game's title (`gameTitleEntrance`): it appears before the movement ends, so its slow
/// settling stays visible.
private struct TitleEntrance: ViewModifier {
    let key: String
    let reduced: Bool
    /// From the side the focus moved to, like the info row; from the right when it is not known (the first title).
    var travel = 0
    @State private var progress = 0.0
    @Environment(\.stage) private var stage

    func body(content: Content) -> some View {
        content
            .modifier(TitleEntranceEffect(progress: progress, distance: stage.px(Motion.infoSlide) * Double(travel == 0 ? 1 : travel)))
            .onAppear(perform: run)
            .onChange(of: key) { _, _ in run() }
    }

    private func run() {
        guard !reduced else {
            progress = 1
            return
        }
        progress = 0
        withAnimation(.timingCurve(0.3, 0, 0.2, 1, duration: Motion.titleIn / 1000)) { progress = 1 }
    }
}

private struct TitleEntranceEffect: ViewModifier, Animatable {
    var progress: Double
    let distance: CGFloat

    nonisolated var animatableData: Double {
        get { progress }
        set { progress = newValue }
    }

    func body(content: Content) -> some View {
        content
            .opacity(min(max(progress * 1.5, 0), 1))
            .offset(x: (1 - progress) * distance)
    }
}

/// The badge on a cover's top-left corner (`TileBadge`).
enum CoverBadge {
    case running, lastPlayed

    var icon: String { self == .running ? Symbols.running : Symbols.history }
    var label: String { self == .running ? L("home_badge_running") : L("home_badge_last_played") }
}

extension PlaceholderArt {
    /// The placeholder art of a library cover ([wide]: the first, three covers wide) at the covers' [scale]: a compact
    /// stage's small covers set the title smaller (the wide one at most 40 %, the others at most 20 %, then fitted to
    /// their longest word), with the cover's own inset.
    init(cover app: HostApp, hostID: String, wide: Bool, scale s: Double, chip: CoverChip? = nil) {
        let art = GameArt(hostID: hostID, app: app)
        let title = CoverTitle.of(s, wide: wide)
        self.init(
            whole: CoverTitle.whole(s, wide: wide),
            hue: art.hue, hue2: art.hue2, icon: art.icon,
            glyphSize: (wide ? 420 : 320) * s, glyphRight: (wide ? 40 : -36) * s, glyphTop: wide ? 0.04 : 0.24,
            title: app.title, titleSize: title.size, titleInset: title.inset, titleBottom: title.bottom, titleFit: title.fit, chip: chip)
    }
}

/// A cover of the row, told of a run of fast focus steps (``HomeFollow``) only while it has the focus: read by every cover, the start and the end
/// of each run drew all of them again.
private struct CoverInRun: View {
    let cover: Cover
    @Environment(\.focusRun) private var focusRun

    var body: some View {
        var cover = cover
        cover.running = cover.focused && focusRun
        return cover.steady()
    }
}

/// A cover: the SteamGridDB cover (the wide cover for the first one), else, while a SteamGridDB lookup is still
/// expected, the placeholder art (so the PC's box art is not shown only to be replaced), else the PC's box art, else
/// the placeholder art with the title (`GameTile`, `tileArtSource`).

/// What of a cover is drawn: its badge and corner marks are glass over its art.
private enum CoverPart { case whole, art, signs }

/// Whether a cover's animation covers its still. An object, for only the still reads it: the cover is not drawn as art stops and plays.
@MainActor @Observable private final class CoverPlayed {
    var covers = false
}

private struct Cover: View, Equatable {
    let hostID: String
    let app: HostApp
    let wide: Bool
    let focused: Bool
    let badge: CoverBadge?
    /// The icon-only pills of the top-right corner (hidden, custom settings).
    var marks: [CoverMark] = []
    /// The covers' size: the prototype's, or a compact stage's.
    var geometry = CoverGeometry.standard
    let sight: HomeSight
    @Environment(HostStore.self) private var hosts
    @Environment(HomeArt.self) private var art
    @Environment(GameMetadataModel.self) private var metadata
    @Environment(\.overviewLauncher) private var launcher
    @Environment(\.delosColors) private var colors
    @Environment(\.stage) private var stage
    @Environment(\.displayScale) private var displayScale
    /// The focus is on it in a run of fast steps: the Game info hint waits for the cover the focus stops on (``CoverInRun``).
    var running = false
    @Environment(\.scrollSpot) private var spot
    @State private var shown: CGImage?
    /// No picture came, and how often it was asked for again since.
    @State private var missing = false
    @State private var tries = 0
    /// The animation of the SteamGridDB cover shown, when it is one.
    @State private var animation: AnimatedSource?
    /// The animation has faded in over the cover: the still under it is hidden.
    @State private var played = CoverPlayed()
    @AppStorage("overview.touchLiftShown") private var touchLiftShown = false
    @Environment(\.reducedMotion) private var reduced
    @Environment(\.scenePhase) private var scenePhase
    @State private var cueLift = 0.0
    /// The focused cover's Game info chip as laid out (points), which its placeholder title clears (``CoverChipClear``).
    @State private var chipSize = CGSize.zero
    /// The row is scaled as a whole while iPhone Duo unfolds (``DuoRowGlide``); the badges, the hint and the ring keep their own size in it.
    @State private var turn = CoverTurn()
    @Environment(\.duo) private var duo

    /// What the row gives the cover; its art, state and environment redraw it by themselves.
    nonisolated static func == (a: Cover, b: Cover) -> Bool {
        a.hostID == b.hostID && a.app == b.app && a.wide == b.wide && a.focused == b.focused
            && a.badge == b.badge && a.marks == b.marks && a.geometry == b.geometry && a.sight === b.sight && a.running == b.running
    }

    private var touchCueActive: Bool {
        focused && spot?.seen == true && sight.input == .touch && scenePhase == .active && metadata.hasOverview(app) && sight.artMotion
    }

    /// A lookup that never finishes (offline, failed) stops being waited for after this long.
    static let lookupGiveUp = Duration.seconds(20)
    /// The Game info chip's distance from the cover's lower edge (stage px; HomeScreen.kt `GAME_INFO_CHIP_BOTTOM`).
    static let chipBottom = 22.0

    /// The Game info hint inside the focused cover, at its bottom (not on a compact stage, whose covers are small).
    private var hint: Bool { focused && !running && (!stage.compact || geometry.roomy || sight.input == .touch) && metadata.hasOverview(app) }

    var body: some View {
        // Home's first-use hint lifts the focused cover above its scrim (HomeScreen.kt `hintLift`): the copy is made from this cover's
        // own values (its decoded art, its animation's state), so it shows the same picture in its first frame
        HintLift(.home, enabled: focused, id: app.id, aim: { HomeHintAim.aim($0, wide: wide) }) {
            face(focused: focused, copy: false)
        } copy: {
            HintLiftFocus { face(focused: $0, copy: true) }
        }
        // In the row's faded edges a mirror made from this cover's own values dissolves in its place (``View/edgeDissolveMirrored(room:mirror:)``):
        // the live cover, whose focus look animates, is never drawn inside the dissolve's effect layer
        .edgeDissolveMirrored(room: EdgeDissolve.focusRoom, look: look) { face(focused: focused, copy: true) }
        .onChange(of: DuoCovers(covers: geometry, duo: duo)) { old, now in
            guard let motion = now.motion(from: old) else { return }
            turn.start(from: now.covers.height / old.covers.height)
            withAnimation(motion) { turn.settle() }
        }
        .background {
            // The PC did not answer: asked again as the library comes back (``KeptScreen``)
            if missing { Color.clear.onScreenCovered { if !$0 { tries += 1 } } }
        }
        .task(id: "\(app.id)#\(art.artwork.revision(hostID: hostID, appID: app.id))#\(art.artwork.enabled)#\(tries)") { await load() }
        // The overview's flight starts from the picture this cover shows and lands on it (``OverviewLauncher/pictures``)
        .onChange(of: shown.map(ObjectIdentifier.init), initial: true) { _, _ in launcher?.pictures[app.id] = shown }
        .onDisappear { launcher?.pictures[app.id] = nil }
        .task(id: touchCueActive) {
            guard touchCueActive, !touchLiftShown else { return }
            touchLiftShown = true
            guard !reduced else { return }
            withAnimation(Motion.out(420)) { cueLift = -24 }
            do { try await Task.sleep(for: .milliseconds(500)) }
            catch { cueLift = 0; return }
            withAnimation(Motion.out(620)) { cueLift = 0 }
        }
        // The picture says nothing to VoiceOver: the cover reads as the game's name, its badge and its corner marks
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(([app.title, badge?.label].compactMap { $0 } + marks.map(\.label)).joined(separator: ", "))
        .accessibilityActions { if hint { Button(L("overview_game_info"), action: openInfo) } }
    }

    /// The size of the focused cover, the largest it gets.
    private var largest: CGSize {
        CGSize(width: stage.px(wide ? geometry.wide : geometry.tile) * CoverGeometry.focusScale, height: stage.px(geometry.height) * CoverGeometry.focusScale)
    }

    /// The cover without the focus, whose picture stands for it in the row (``DissolveLook``).
    private var look: DissolveLook<some View> {
        let busy = art.artwork.isBusy(hostID: hostID, appID: app.id), tone = CoverTone.of(focused: false, menuOpen: false)
        let key = Look(title: app.title, wide: wide, picture: shown.map(ObjectIdentifier.init), badge: badge, marks: marks, scale: geometry.scale,
                       stage: stage.scale, plate: colors.surface2, plays: animation != nil)
        return DissolveLook(key: busy ? nil : key, plain: !focused && !busy && spot?.dimmed != true,
                            art: animation.map { _ in ArtTone(saturation: tone.saturation, brightness: tone.brightness, plate: colors.surface2) },
                            signs: badge != nil || !marks.isEmpty ? { face(focused: false, copy: true, part: .signs) } : nil) {
            face(focused: false, copy: true, part: .art)
        } ready: { [shown, largest, displayScale] in
            if let shown { await SmallPicture.prepare(shown, box: largest, displayScale: displayScale) }
        }
    }

    private struct Look: Hashable {
        let title: String
        let wide: Bool
        let picture: ObjectIdentifier?
        let badge: CoverBadge?
        let marks: [CoverMark]
        let scale: Double
        let stage: Double
        let plate: RGBA
        let plays: Bool
    }

    /// The cover as drawn, its focus look included; [copy]: the lifted copy over the hint's scrim, which shows the still under its own
    /// player of the animation and writes nothing back.
    private func face(focused: Bool, copy: Bool, part: CoverPart = .whole) -> some View {
        let _ = BodyCount.note(copy ? "cover-copy" : "cover", of: spot?.fade.focus)
        let width = wide ? geometry.wide : geometry.tile
        let size = CGSize(width: stage.px(width), height: stage.px(geometry.height)), largest = largest
        let shape = RoundedRectangle(cornerRadius: stage.px(geometry.corner))
        let hint = focused && !running && (!stage.compact || geometry.roomy || sight.input == .touch) && metadata.hasOverview(app)
        return ZStack(alignment: .topLeading) {
            shape.fill(colors.surface2.color).opacity(part == .signs ? 0 : 1)
            ZStack {
                if part == .signs {
                    Color.clear
                } else if let shown {
                    // For its focused size, the largest it gets
                    OwnReads {
                        SmallPicture(shown, box: largest).scaledToFill()
                            .opacity(!copy && played.covers ? 0 : 1)
                    }
                        .frame(width: size.width, height: size.height)
                        // The chosen animated cover plays over its still first frame, cropped and muted exactly like it, only while
                        // the cover is on screen; decoded no bigger than the cover (its focused size) needs
                        .overlay {
                            let pixels = displayScale * CoverGeometry.focusScale
                            // The live cover's by a layer of its own; a copy lies inside a layer effect, which cannot draw one
                            // On its own: the cover is not drawn again as the artwork stops and plays
                            OwnReads {
                                AnimatedArtLayer(source: animation, playing: animation != nil && spot?.seen == true && sight.artMotion,
                                                 width: Int((stage.px(width) * pixels).rounded()), height: Int((stage.px(geometry.height) * pixels).rounded()),
                                                 layered: !copy, covering: copy ? .constant(false) : Binding { played.covers } set: { played.covers = $0 })
                            }
                        }
                        // The idle and menu filters (`IdleCoverFilter`, `menuDimCoverFilter`); the placeholder art has none
                        .modifier(CoverDim(focused: focused, spot: part == .art ? nil : spot))
                        .transition(.opacity)
                } else {
                    PlaceholderArt(cover: app, hostID: hostID, wide: wide, scale: geometry.scale,
                                   chip: CoverChip(size: chipSize, bottom: Self.chipBottom, shown: hint, turn: turn))
                }
            }
            .animation(Motion.fastOutSlowIn(400), value: shown.map(ObjectIdentifier.init))
            .modifier(CoverSwipeArt(appID: app.id))
            .erased()
            if part == .art {
                EmptyView()
            } else if art.artwork.isBusy(hostID: hostID, appID: app.id) {
                RingSpinner(size: 32, layered: !copy)
                    .frame(width: stage.px(56), height: stage.px(56))
                    .background(GlassShape(Circle(), tint: .overArt(0.55), role: .badge, share: 1))
                    .padding(stage.px(16))
                    .frame(maxWidth: .infinity, alignment: .trailing)
            } else if !marks.isEmpty {
                // Android's CornerPill: an icon-only dark glass pill; the busy spinner takes this corner while it shows
                HStack(spacing: stage.px(8)) {
                    ForEach(marks, id: \.self) { mark in
                        SymbolView(symbol: mark.icon, size: 22, color: RGBA(red: 1, green: 1, blue: 1, alpha: mark.opacity), filled: true)
                            .padding(.horizontal, stage.px(14))
                            .padding(.vertical, stage.px(6))
                            .background(GlassShape(Capsule(), tint: .overArt(0.55), role: .badge, share: 1))
                            .accessibilityElement()
                            .accessibilityLabel(mark.label)
                    }
                }
                .modifier(ChipSize(turn: turn, anchor: .topTrailing))
                .padding(stage.px(18))
                .frame(maxWidth: .infinity, alignment: .trailing)
            }
            if let badge, part != .art {
                DuoChipFade(words: !geometry.roomy || HomeDuoChips.fits(badge: badge.label, width: width, stage: stage), alignment: .topLeading) { words in
                    HStack(spacing: stage.px(8)) {
                        SymbolView(symbol: badge.icon, size: 22, color: RGBA(red: 1, green: 1, blue: 1), filled: true)
                        if words {
                            Text(badge.label)
                                .font(DelosFonts.figtree(stage.tpx(18), .semibold))
                                .foregroundStyle(.white)
                        }
                    }
                    .padding(.horizontal, stage.px(14))
                    .padding(.vertical, stage.px(6))
                    .background(GlassShape(Capsule(), tint: .overArt(0.55), role: .badge, share: 1))
                }
                .modifier(ChipSize(turn: turn, anchor: .topLeading))
                .padding(stage.px(18))
            }
            ZStack(alignment: .bottom) {
                if hint {
                    // A soft scrim keeps the chip readable over any art
                    LinearGradient(colors: [.clear, Color(.sRGB, red: 5 / 255, green: 10 / 255, blue: 20 / 255, opacity: 0.6)],
                                   startPoint: .top, endPoint: .bottom)
                        .frame(height: stage.px(geometry.height * 0.36))
                        .allowsHitTesting(false)
                        .transition(.opacity)
                    let chip = geometry.roomy ? HomeDuoChips.hint(sight.input, width: width, stage: stage) : (kind: sight.input, words: true)
                    DuoChipFade(words: chip.words, alignment: .bottom) { words in
                        OwnReads { GameInfoHint(kind: chip.kind, onOpen: openInfo, active: spot?.seen == true && sight.artMotion, layered: !copy, appID: app.id, words: words) }
                            .onGeometryChange(for: CGSize.self) { $0.size } action: { chipSize = $0 }
                    }
                    .modifier(ChipSize(turn: turn, anchor: .bottom))
                    .padding(.bottom, stage.px(Self.chipBottom))
                    .transition(.opacity.combined(with: .offset(y: stage.px(8))))
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottom)
            .animation(.timingCurve(0.16, 1, 0.3, 1, duration: 0.5), value: hint)
        }
        .erased()
        .frame(width: size.width, height: size.height)
        .clipShape(shape)
        // Android's TILE_FOCUS_SCALE; the wide first cover grows only to the left, so it never covers its neighbour. The
        // ring is `FocusRing(5, 5)` with the gap in the background color, the glow `FocusGlow(30, 80, -18)`
        .modifier(CoverLook(focused: focused, corner: geometry.corner, wide: wide, turn: turn))
        .offset(y: stage.px(cueLift))
        .erased()
    }

    /// Opens the game's overview (the Game info chip).
    private func openInfo() {
        if let launcher, launcher.canOpen(app) { launcher.open(app, nil) }
    }

    private func load() async {
        let key = GameArt.key(hostID, app.id)
        let artwork = art.artwork
        // DELOS's own entries have bundled artwork and nothing to look up: the placeholder stays while it decodes
        if BundledArtwork.kind(app) != nil {
            animation = nil
            let cover = await art.image(hostID: hostID, app: app, kind: .cover)
            guard let tile = wide ? await art.image(hostID: hostID, app: app, kind: .wide) : cover else { return }
            shown = tile
            art.analyzeCover(key, cover ?? tile)
            return
        }
        var cover: CGImage?
        if artwork.enabled {
            cover = await art.image(hostID: hostID, appID: app.id, kind: .cover)
            let tile = wide ? await art.image(hostID: hostID, appID: app.id, kind: .wide) : cover
            guard !Task.isCancelled else { return }
            if let tile {
                shown = tile
                missing = false
                // The game's colors come from its cover, worked out as soon as it is decoded
                art.analyzeCover(key, cover ?? tile)
                animation = await art.animation(hostID: hostID, app: app, kind: wide ? .wide : .cover)
                return
            }
            if artwork.lookupExpected, !(await artwork.lookupSettled(hostID: hostID, appID: app.id)) {
                // The cover is on its way (the version changes when it is stored); the box art if it never comes
                try? await Task.sleep(for: Self.lookupGiveUp)
                guard !Task.isCancelled else { return }
            }
        }
        let box = await art.boxArt(hostID: hostID, appID: app.id, hosts: hosts)
        guard !Task.isCancelled else { return }
        // Without SteamGridDB its cover goes, also where the PC has none
        if box != nil || !artwork.enabled {
            animation = nil
            shown = box
        }
        missing = shown == nil
        guard let box else { return }
        art.analyzeCover(key, cover ?? box)
    }
}

/// Where Home's first-use hint aims (`HomeScreen.kt · homeHintAim`): the focused cover laid out at [laid] (its bounds as ``HintLift``
/// reports them, outside its focus look) grown by the focus scale once, from its middle, the wide first cover from its trailing edge.
/// Never a frame that already holds the scale: grown twice, the light lay left of the cover (82 px on the iPad Pro 13, 2026-12-18).
enum HomeHintAim {
    static func aim(_ laid: CGRect, wide: Bool) -> CGRect {
        let s = CoverGeometry.focusScale
        let w = laid.width * s, h = laid.height * s
        return CGRect(x: wide ? laid.maxX - w : laid.midX - w / 2, y: laid.midY - h / 2, width: w, height: h)
    }
}

/// An info pill (icon and label) in the glass style (`Chip` of DELOS for Android).
struct InfoChip: View {
    let icon: String
    let label: String
    @Environment(\.delosColors) private var colors
    @Environment(\.stage) private var stage

    var body: some View {
        TagInk(words: colors.text2, rim: colors.line, glass: colors.surface) { ink, rim in
            HStack(spacing: stage.px(8)) {
                SymbolView(symbol: icon, size: 22, color: ink)
                Text(label)
                    .font(DelosFonts.figtree(stage.tpx(19)))
                    .foregroundStyle(ink.color)
                    .lineLimit(1)
            }
            .padding(.horizontal, stage.px(16))
            .padding(.vertical, stage.px(6))
            .background {
                GlassShape(Capsule(), tint: colors.surface, role: .badge)
                    .overlay(Capsule().strokeBorder(rim.color, lineWidth: stage.px(1)))
            }
        }
    }
}

/// A centered message for the loading, offline and empty states.
private struct HomeMessage: View {
    let icon: String
    let title: String
    let text: String?
    @Environment(\.delosColors) private var colors
    @Environment(\.stage) private var stage

    var body: some View {
        // A compact stage keeps the message off the edges and sets its icon and headline smaller
        VStack(spacing: stage.px(22)) {
            SymbolView(symbol: icon, size: stage.compact ? 84 : 110, color: colors.accentText, filled: true)
            Text(title)
                .font(DelosFonts.unbounded(stage.tpx(stage.compact ? 42 : 52)))
                .foregroundStyle(colors.text.color)
            if let text {
                Text(text)
                    .font(DelosFonts.figtree(stage.tpx(26)))
                    .lineSpacing(stage.tpx(26) * 0.45)
                    .foregroundStyle(colors.text2.color)
            }
        }
        .multilineTextAlignment(.center)
        .padding(.horizontal, stage.compact ? stage.px(48) : 0)
        .staggerEntrance(index: 0, base: Motion.menuDelay)
        // Centred in the content area, clear of the status bar and the hint bar (HomeScreen.kt `HomeMessage`, L1–L2)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .contentAreaPadding()
        .duoClearOfRail()
    }
}

/// The library when the filter lets no game through (`FilteredLibraryEmpty` of DELOS for Android): what happened, how to
/// change the filter, and a button that resets it. It has the focus; the game background is gone.
private struct FilteredLibraryEmpty: View {
    let focus: FocusModel
    let onReset: @MainActor () -> Void
    @Environment(HomeArt.self) private var art
    @Environment(\.delosColors) private var colors
    @Environment(\.stage) private var stage

    var body: some View {
        VStack(spacing: stage.px(22)) {
            Text(L("metadata_filtered_title"))
                .font(DelosFonts.figtree(stage.tpx(38)))
                .foregroundStyle(colors.text.color)
            Text(L("metadata_filtered_note", "Y"))
                .font(DelosFonts.figtree(stage.tpx(24)))
                .foregroundStyle(colors.text2.color)
            FocusItem(id: LibraryFilterIDs.emptyReset, model: focus, action: onReset) { focused in
                PillButton(label: L("metadata_filtered_reset"), icon: Symbols.reset, focused: focused)
            }
            .padding(.top, stage.px(8))
        }
        .multilineTextAlignment(.center)
        .frame(maxWidth: stage.px(900))
        .padding(.horizontal, stage.compact ? stage.px(48) : 0)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        // Centred in the content area (MetadataUi.kt `FilteredLibraryEmpty`, L1–L2)
        .contentAreaPadding()
        .duoClearOfRail()
        .onAppear { takeFocus() }
        .onScreenCovered { if !$0 { takeFocus() } }
    }

    private func takeFocus() {
        art.hero = nil
        focus.focus(LibraryFilterIDs.emptyReset)
    }
}

#if os(tvOS)
extension FocusDirection {
    /// Whether this is the direction of the remote's move command.
    func matches(_ command: MoveCommandDirection) -> Bool {
        switch (self, command) {
        case (.left, .left), (.right, .right), (.up, .up), (.down, .down): true
        default: false
        }
    }
}
#endif


extension EnvironmentValues {
    /// Home's focus is in a run of steps (a held D-pad, quick presses): what follows the focused game with an animation of its own (the info
    /// block, the cover's Game info hint) waits for the game the run stops on (``HomeFollow``; DELOS-apple#102).
    @Entry var focusRun = false
}
