import DelosCore
import DelosInput
import SwiftUI

/// The numbers of the stream menu's dock (`StreamMenuLayout` and `StreamMenuMotion` of DELOS for Android) for [count]
/// tiles: stage pixels and milliseconds. The tiles and the labels take their progress from one clock (milliseconds since
/// the menu opened, and since it started to close), like the prototype's per-element animations with a delay.
enum StreamDockLayout {
    static let tile = 150.0
    static let tileRadius = 42.0
    /// The gap between two tiles (``FocusSpacing``): the focused tile's ring box (``ring``) reaches 18 px beyond the
    /// 150 px tile on each side, its 4 px line included, so two neighbours need 2 × 18 + 8 = 44.
    static let gap = 44.0
    static let icon = 64.0
    static let focusScale = 1.12
    static let iconFocusScale = 1.04
    /// The ring around the focused tile: 186 box (the tile at 1.12 is 168, plus 9 each side).
    static let ring = 186.0
    static let ringRadius = 56.0
    static let ringWidth = 4.0
    static let labelSize = 24.0
    static let labelGap = 24.0
    /// How far a focused tile's label slides down with its growth (the tile's focus timing, no overshoot): the ring, ``ring``
    /// around the ``tile``, keeps the focus air from it; 18 px (Android StreamMenuLayout.kt `labelFocusShift`).
    static func labelFocusShift(tile: Double, ring: Double) -> Double { Breathing.labelSlide(air: labelGap - (ring - tile) / 2) }
    static let labelFocusShift = labelFocusShift(tile: tile, ring: ring)
    /// The tiles' top lies this far above the stage's bottom edge (1080 − 628).
    static let topFromBottom = 452.0

    static let pillHeight = 34.0
    static let pillSize = 19.0
    static let pillPaddingX = 15.0
    static let pillRight = -12.0
    static let pillTop = -14.0

    // The entrance (delays from the moment the menu opens), milliseconds
    static let enter = 620.0
    static let tileDelay = 100.0
    static let staggerTile = 42.0
    static let labelExtraDelay = 140.0
    static let labelDuration = enter * 0.8
    static let exitStagger = 8.0
    /// The gradient behind the tiles (and the blur of the stream) arrives and leaves.
    static let gradientIn = 460.0
    static let gradientOut = leave + 80
    static let leave = Motion.exit
    static let ringGlide = 560.0
    static let breathe = 2600.0
    /// The stream behind the menu is blurred by this many stage pixels.
    static let videoBlur = 50.0

    static func rowWidth(count: Int) -> Double { Double(count) * tile + Double(max(count - 1, 0)) * gap }

    static func tileLeft(_ index: Int) -> Double { Double(index) * (tile + gap) }

    static func ringLeft(_ index: Int) -> Double { tileLeft(index) + tile / 2 - ring / 2 }

    static func tileDelay(_ index: Int) -> Double { tileDelay + Double(max(index, 0)) * staggerTile }

    static func labelDelay(_ index: Int) -> Double { tileDelay(index) + labelExtraDelay }


    /// The tile's exit starts later the further left it is: the last one leaves first.
    static func exitDelay(_ index: Int, count: Int) -> Double { Double(max(count - 1 - index, 0)) * exitStagger }

    /// The last tile and its label determine the entrance lifetime; its ring uses the tile's own clock.
    static func enterTotal(count: Int) -> Double {
        max(tileDelay(count - 1) + enter, labelDelay(count - 1) + labelDuration)
    }

    /// The time the whole exit needs: the first tile starts last.
    static func exitTotal(count: Int) -> Double { exitDelay(0, count: count) + leave }

    /// The dock stays mounted this long after the menu closed: the exit, then 80 ms.
    static func closeTotal(count: Int) -> Double { exitTotal(count: count) + 80 }
}

/// The focused tile and its externally drawn ring use this exact look, not independent entrance clocks.
struct DockTileEntrance: Equatable {
    let scale: Double
    let rise: Double
    let opacity: Double

    init(t: Double, exitT: Double, index: Int, count: Int, reduced: Bool) {
        let p = Motion.progress(t, delay: StreamDockLayout.tileDelay(index), duration: StreamDockLayout.enter, Motion.easeSpring)
        let q = Motion.progress(exitT, delay: StreamDockLayout.exitDelay(index, count: count), duration: StreamDockLayout.leave, Motion.easeIn)
        scale = reduced ? 1 : Motion.lerp(Motion.lerp(0.8, 1, p), 0.92, q)
        rise = reduced ? 0 : 90 * (1 - p) + 46 * q
        opacity = min(max(p, 0), 1) * (1 - q)
    }
}

/// The stream menu (`StreamMenuRoot` of DELOS for Android): the dock of glass tiles with the game's name and the button hints
/// above them and the help of the focused tile under them, one gold ring that glides between the tiles and breathes, on a
/// dark ramp over the blurred stream, and the popover with the pages of the tiles that have one. The tiles rise in one
/// after the other and leave the other way round. [open] false: the menu is leaving (the parent unmounts it once the exit
/// is over).
struct StreamMenu: View {
    let focus: FocusModel
    let controller: StreamController
    let open: Bool
    /// Where the statistics that stay over the open menu lie, stage pixels; nil while none do. The Screenshot button keeps
    /// clear of them (Android `StreamMenuHost.statsInMenu`).
    var statsBox: StageBox? = nil
    /// iPhone Duo's window, whose menu is a grid (``StreamMenuGrid``) in ``StreamDuo/bottom``; nil on every other device.
    var duo: StreamDuo? = nil
    /// The menu stands there while the game plays too (the clamshell without touch controls): it has the input only once it is opened.
    var stays = false
    /// The frame rate the PC sends, for the clamshell's readings.
    var sentFPS: Double = 0
    @Environment(\.delosColors) private var colors
    @Environment(\.stage) private var stage
    @Environment(\.reducedMotion) private var reducedMotion
    @Environment(Layers.self) private var layers: Layers?
    @State private var openedAt = Date()
    @State private var closedAt: Date?
    @State private var animating = true
    /// The horizontal center of each tile in the menu's space, stage pixels: the caret of the popover points at it.
    @State private var tileCenters: [BarItem: Double] = [:]
    @State private var cameraReturnID = Self.resumeID
    /// The width of the game's name and the hints, stage pixels (Android `onHeadWidth`).
    @State private var headWidth = 0.0
    @Environment(Toasts.self) private var toasts: Toasts?

    private typealias D = StreamDockLayout
    private typealias M = StreamMenuLayout

    static let resumeID = BarItem.resume.id
    private nonisolated static let space = "stream-menu"

    private var tiles: [BarItem] { controller.capabilities.tiles(for: controller.menuVariant) }
    private var popOpen: Bool { open && controller.menu.isOpen }
    /// The menu has the input and shows the focus.
    private var live: Bool { !stays || controller.menuOpen }
    @State private var openedByTile = false

    private var grid: StreamMenuGrid? {
        guard let duo, duo.duo.pose != .tent else { return nil }
        let pose = duo.duo.pose, count = tiles.count + 1
        let fold = duo.foldX.map { ($0.upperBound - $0.lowerBound) / stage.scale } ?? 0
        let columns = StreamMenuGrid.columns(pose, count: count)
        let pitch = D.tile + StreamMenuGrid.gap(pose, columns: columns, width: stage.width, fold: fold)
        let playStation = controller.menuVariant == .playStation
        let labels = [false, true].flatMap { supersampling in
            tiles.map { L(DockLabels.labelKey($0, playStation: playStation, supersampling: supersampling)) }
        } + Self.shotKeys.map { L($0) }
        let lines = DockLabels.lines(DockLabels.gridFits(labels, stage: stage, pitch: pitch))
        return StreamMenuGrid(duo, stage: stage, count: count, labelHeight: stage.textStagePx(D.labelSize) * M.labelLineHeight * Double(lines))
    }

    private static let shotKeys = ["stream_menu_screenshot", "stream_menu_screenshot_saved"]

    // MARK: Geometry

    /// How far the dock rises so that its caption stays clear of the safe area (the home indicator).
    /// [labelLines]: the lines the tiles' labels take (``DockLabels/lines(_:playStation:stage:)``).
    static func lift(_ stage: Stage, labelLines: Int = 1) -> Double {
        let labelHeight = stage.textStagePx(D.labelSize) * M.labelLineHeight * Double(labelLines)
        // The caption's top edge below the tiles' top edge (below the label's lines, its gap and 8)
        let captionTop = D.tile + D.labelGap + labelHeight + M.captionGap + 8
        let bottom = stage.height - D.topFromBottom + captionTop + M.captionHeight
        return max(0, bottom - (stage.height - stage.safe.bottom - 16))
    }

    /// The tiles' top edge on the stage.
    static func tilesTop(_ stage: Stage, labelLines: Int = 1) -> Double { stage.height - D.topFromBottom - lift(stage, labelLines: labelLines) }

    /// A low compact stage has no room for the two hints one above the other: side by side there.
    static func hintsInRow(_ stage: Stage) -> Bool { stage.compact && stage.height < 800 }

    /// The top edge of the dock's head (the name over the hints) on [stage] (Android `dockHeadTop`).
    static func headTop(_ stage: Stage, labelLines: Int = 1) -> Double {
        M.dockHeadTop(tilesTop: tilesTop(stage, labelLines: labelLines), hintsInRow: hintsInRow(stage))
    }

    /// The lines the labels of this dock's tiles take, with either name of the DELOS Pearl tile (Android `rememberDockLabelLines`).
    private var labelLines: Int { DockLabels.lines(tiles, playStation: controller.menuVariant == .playStation, stage: stage) }
    private var labelHeight: Double { stage.textStagePx(D.labelSize) * M.labelLineHeight * Double(labelLines) }
    /// The caption's top edge below the tiles' top edge (below the label's lines, its gap and 8).
    private var captionTop: Double { D.tile + D.labelGap + labelHeight + M.captionGap + 8 }
    private var lift: Double { Self.lift(stage, labelLines: labelLines) }
    private var top: Double { Self.tilesTop(stage, labelLines: labelLines) }

    private var geometry: DockGeometry { DockGeometry(count: tiles.count, width: stage.width) }

    /// The Screenshot button at rest, above the last tile ([StreamMenuLayout.screenshotButtonBox]).
    private var cameraRest: StageBox {
        M.screenshotButtonBox(geometry, tilesTop: top, width: M.cameraWidth)
    }

    /// Whether the Screenshot button shows (Android `StreamMenuRoot`, owner 2026-12-05): it fades and shrinks away while it
    /// would touch the open card and its caret, the name and hints, the focused tile's ring or the statistics over the
    /// menu, and while the picker is up. iPhone, iPad and the Mac have the button; Apple TV cannot save a picture (no
    /// writable Photos library or Pictures folder), so it has none, as Android hides what a device cannot do.
    private var cameraShows: Bool {
        #if os(iOS) || os(macOS)
        guard duo == nil || duo?.duo.pose == .tent, controller.picker == nil, tourContent == nil else { return false }
        let shift = popOpen ? M.dockShift : 0
        var others: [StageBox] = []
        if !headHidden(geometry) {
            others.append(M.dockHeadBox(geometry, tilesTop: top, headTop: Self.headTop(stage, labelLines: labelLines), headWidth: headWidth, shift: shift))
        }
        if popOpen {
            let page = controller.menu.shownPage
            let place = PopoverPlacement.of(
                page: page, content: controller.menuContent(page), anchorX: anchorX, stage: stage,
                maxHeight: M.maxHeight(stageHeight: stage.height, lift: lift, top: stage.safe.top, margin: M.popoverMargin(stage)))
            others.append(M.popoverBox(place, cardBottom: stage.height - M.popoverBottom - M.caretHeight - lift))
        }
        if let item = BarItem(id: focus.focused) ?? controller.menu.page.barItem, let center = tileCenters[item] {
            others.append(M.tileRingBox(tileCenter: center, tilesTop: top, shift: shift))
        }
        if let statsBox { others.append(statsBox) }
        return M.screenshotButtonShows(cameraRest.shifted(dx: 0, dy: shift), others: others)
        #else
        false
        #endif
    }

    var body: some View {
        let count = tiles.count
        let cameraShows = cameraShows
        let grid = grid
        ZStack(alignment: .topLeading) {
            TimelineView(.animation(paused: !animating)) { timeline in
                let now = timeline.date
                let t = now.timeIntervalSince(openedAt) * 1000
                let exitT = closedAt.map { now.timeIntervalSince($0) * 1000 } ?? 0
                ZStack(alignment: .topLeading) {
                    // Over a picture that stays sharp (the clamshell) only the flash is needed
                    if duo?.clamshell != true { ScreenshotEffect(controller: controller).modifier(StreamShotPlace(duo: duo)) }
                    backdrop(t: t, exitT: exitT, grid: grid)
                    if let grid {
                        gridDock(grid, t: t, exitT: exitT)
                    } else {
                        dock(t: t, exitT: exitT, cameraShows: cameraShows)
                        #if os(iOS) || os(macOS)
                        camera(t: t, exitT: exitT, shows: cameraShows)
                        #endif
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            }
            .disabled(!open)
            StreamPopoverHost(
                controller: controller, anchorX: anchorX, bottom: stage.height - M.popoverBottom - M.caretHeight - lift,
                maxHeight: M.maxHeight(stageHeight: stage.height, lift: lift, top: stage.safe.top, margin: M.popoverMargin(stage)),
                grid: grid, opener: opener)
                .disabled(!open)
            // The popup of a choice or slider row (touch, issue #92), over the dock and the card
            if open, let picker = controller.picker, let row = pickerRow(picker.id) {
                let side = side(of: opener, grid)
                RowPopover(
                    row: row, kind: picker.kind, focus: picker.focus,
                    anchor: (controller.menu.rowFrames[picker.id] ?? .zero).offsetBy(dx: -(side?.minX ?? 0), dy: 0),
                    slider: picker.slider,
                    onPick: { index in
                        controller.setRow(picker.id, index)
                        controller.closePicker()
                    },
                    onClose: { controller.closePicker() })
                    .streamPart(side, of: duo)
            }
            ScreenshotEffect(controller: controller, burst: true).modifier(StreamShotPlace(duo: duo))
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .overlayPreferenceValue(HintLiftKey.self) { lifts in
            // Beside the fold the hint stands whole in the half of its tile, over a dim of the whole window; where it has no room on its
            // tile, in one clear of the tiles
            let index = controller.firstUse.tourStep.flatMap { step in tiles.firstIndex(of: step.item) }
            let side = index.flatMap { hintSide(of: $0, grid) }, room = index.flatMap { hintRoom(of: $0, grid) }
            ZStack {
                if side != nil || room != nil, tourContent != nil {
                    HintLiftLayer(dim: HintSize.dim, lift: room == nil ? nil : lifts[HintLiftSlot(.streamMenu)])
                        .transition(.opacity.animation(Motion.out(Motion.fade)))
                }
                FirstUseHintLayer(kind: .streamMenu, content: tourContent, place: room == nil ? .above : .center(), lifts: room == nil ? lifts : [:],
                                  header: .edge, footer: .edge, dim: side == nil && room == nil ? HintSize.dim : 0,
                                  onChip: tourChip) { controller.firstUse.tourMove(.end, focus: focus) }
                    .streamPart(room ?? side, of: duo)
            }
        }
        .coordinateSpace(name: Self.space)
        .environment(\.modalFocus, controller.picker?.focus ?? (popOpen ? controller.menu.focus : nil))
        .onAppear { focus.focus(Self.resumeID) }
        .task(id: open && live) {
            guard open, live, controller.menu.page == .main else { return }
            controller.firstUse.beginTour(tiles: tiles, focus: focus)
        }
        // The menu that stays gets the input: the focus starts at Resume, or where the finger that opened it was
        .onChange(of: controller.menuOpen) { _, now in
            if stays, now, !openedByTile { focus.focus(Self.resumeID) }
            if !now { openedByTile = false }
        }
        .onDisappear { controller.firstUse.menuClosed() }
        // The renderer's upscaler status and supersampling, read again every 250 ms while the menu is up (StreamMenuRoot.kt:286-296)
        .task(id: open) {
            guard open, let upscaler = controller.upscaler as? RendererUpscaler else { return }
            while !Task.isCancelled {
                upscaler.refresh()
                try? await Task.sleep(for: .milliseconds(250))
            }
        }
        .task(id: open) {
            guard open else { return }
            try? await Task.sleep(for: .milliseconds(Int(D.enterTotal(count: count)) + 50))
            guard !Task.isCancelled else { return }
            animating = false
        }
        .onChange(of: open) { _, now in
            if now {
                closedAt = nil
                openedAt = Date()
                animating = true
                focus.focus(Self.resumeID)
            } else {
                closedAt = Date()
                animating = true
            }
        }
        // A dimmed tile that opens no page takes no focus while a popover is open: the ring stays on the tile that opened it
        .onChange(of: focus.focused) { _, now in
            if let step = controller.firstUse.tourStep, tourContent != nil, now != AnyHashable(step.item.id) {
                focus.focus(step.item.id)
                return
            }
            if let item = BarItem(id: now) { cameraReturnID = item.id }
            guard controller.menu.isOpen, let item = BarItem(id: now), item.page == nil, let opener = controller.menu.page.barItem else { return }
            focus.focus(opener.id)
        }
        // The tile that opened a page wears the focus while the page is open (another tile's page moves it there)
        .onChange(of: controller.menu.page) { _, page in
            if page == .main, open { controller.firstUse.tourPageClosed(focus: focus) }
            // A page a finger opened in the menu that stays is all it wanted: the game has the input again, also when the page
            // turned the touch controls on and the menu does not stay any more
            if page == .main, openedByTile { controller.closeMenu() }
            guard let opener = page.barItem, focus.focused != AnyHashable(opener.id) else { return }
            focus.focus(opener.id)
        }
        // The button hiding under the focus gives it back to the tile it came from
        .onChange(of: cameraShows) { _, shows in
            guard !shows, focus.focused == AnyHashable(StreamScreenshot.focusID) else { return }
            focus.focus(cameraReturnID)
        }
    }

    #if os(iOS) || os(macOS)
    /// The Screenshot button (Android `StreamCamera`, owner 2026-12-05): just above the tile row, its right edge on the last
    /// tile's, sinking with the dock; it pops in and out on the popover's spring around its bottom-right corner as it shows
    /// and hides ([shows]), and enters and leaves with the dock's head.
    private func camera(t: Double, exitT: Double, shows: Bool) -> some View {
        let p = min(1, max(0, Motion.progress(t, delay: 60, duration: D.enter, Motion.easeOut)))
        let leaving = Motion.progress(exitT, delay: 0, duration: D.leave, Motion.ease)
        let rest = cameraRest
        let sink = popOpen ? M.dockShift : 0
        return StreamCamera(focus: focus, screenshot: controller.screenshot, returnID: cameraReturnID) { shoot() }
        .fixedSize()
        .scaleEffect(shows || reducedMotion ? 1 : M.hiddenScale, anchor: .bottomTrailing)
        .opacity(shows ? 1 : 0)
        .animation(reducedMotion ? nil : shows ? Motion.spring(Motion.popIn) : Motion.out(Motion.exit), value: shows)
        .frame(width: stage.px(rest.right), alignment: .trailing)
        .offset(y: stage.px(rest.top + sink + (reducedMotion ? 0 : 24 * (1 - p))))
        .animation(reducedMotion ? nil : Motion.out(M.dockSink), value: popOpen)
        .opacity(p * (1 - leaving))
        .allowsHitTesting(open && shows)
        .accessibilityHidden(!shows)
    }
    #endif

    /// The center of the tile that opened the open page: its caret's point.
    private var anchorX: Double {
        guard let item = controller.menu.shownPage.barItem else { return stage.width / 2 }
        return tileCenters[item] ?? stage.width / 2
    }

    /// The row [id] of the open page as a settings row, for its popup.
    private func pickerRow(_ id: String) -> SettingRow? {
        guard case let .rows(rows) = controller.menuContent(controller.menu.page) else { return nil }
        return rows.first { $0.id == id }?.settingRow
    }

    // MARK: Backdrop

    /// `#grad`: the soft ramp under the dock, and the extra scrim while a popover is open (`#scrim`). Nothing else dims the
    /// stream; a tap beside the tiles closes the popover and never resumes.
    private func backdrop(t: Double, exitT: Double, grid: StreamMenuGrid?) -> some View {
        let alpha = open || closedAt == nil
            ? Motion.progress(t, delay: 0, duration: D.gradientIn, Motion.ease)
            : 1 - Motion.progress(exitT, delay: 0, duration: D.gradientOut, Motion.ease)
        let ink = RGBA(red: 4 / 255, green: 6 / 255, blue: 14 / 255)
        let rise = M.gradientRise(stageHeight: stage.height, tilesTop: grid.map { Double($0.tiles[0].y) } ?? top)
        // Upright the tiles fill the window: an even shade under all of them. The clamshell's half has its own dark ground
        let even = duo?.duo.pose == .closed || duo?.duo.pose == .tall
        return ZStack {
            if duo?.clamshell == true {
                Color.clear
            } else {
                LinearGradient(stops: even ? [
                    .init(color: ink.opacity(0.45).color, location: 0), .init(color: ink.opacity(0.72).color, location: 0.4),
                    .init(color: ink.opacity(0.85).color, location: 1),
                ] : [
                    .init(color: ink.opacity(0).color, location: 0),
                    .init(color: ink.opacity(0).color, location: 0.34 - rise),
                    .init(color: ink.opacity(0.22).color, location: 0.48 - rise),
                    .init(color: ink.opacity(0.55).color, location: 0.66 - rise),
                    .init(color: ink.opacity(0.80).color, location: 0.84 - rise),
                    .init(color: ink.opacity(0.90).color, location: 1),
                ], startPoint: .top, endPoint: .bottom)
            }
            ink.opacity(M.scrimPopover).color
                .opacity(popOpen ? 1 : 0)
                .animation(.timingCurve(0.25, 0.1, 0.25, 1, duration: Motion.fade / 1000), value: popOpen)
        }
        .opacity(alpha)
        .ignoresSafeArea()
        .contentShape(Rectangle())
        .onTapGesture {
            guard controller.menuOpen else { return }
            controller.tapOutside()
        }
    }

    // MARK: iPhone Duo

    /// The tile that opened the open page.
    private var opener: Int { controller.menu.shownPage.barItem.flatMap { tiles.firstIndex(of: $0) } ?? 0 }

    /// The half of the window with the open page of tile [index], points; nil without a fold.
    private func side(of index: Int, _ grid: StreamMenuGrid?) -> CGRect? {
        guard let duo, let grid, grid.pages.count > 1 else { return nil }
        return duo.half(left: grid.pageSide(of: index) == 0)
    }

    private func hintSide(of index: Int, _ grid: StreamMenuGrid?) -> CGRect? {
        guard let duo, let grid, grid.pages.count > 1 else { return nil }
        return duo.half(left: grid.pageSide(of: index) == 1)
    }

    /// Where the tour's hint of tile [index] stands clear of the tiles, points of the menu's area: on the clamshell's picture, else in the
    /// grid's own room on the tile's side of the fold (``StreamMenuGrid/hintRoom(for:)``); nil where it stands on its tile.
    private func hintRoom(of index: Int, _ grid: StreamMenuGrid?) -> CGRect? {
        guard let duo, let grid else { return nil }
        if duo.clamshell { return duo.duo.column.offsetBy(dx: 0, dy: -duo.bottom.minY) }
        guard let room = grid.hintRoom(for: index) else { return nil }
        let side = hintSide(of: index, grid) ?? CGRect(x: 0, y: 0, width: stage.px(stage.width), height: 0)
        return CGRect(x: side.minX, y: stage.px(room.minY), width: side.width, height: stage.px(room.height))
    }

    /// The tiles under the tour's hint: they make way for it.
    private func hintCovers(_ grid: StreamMenuGrid) -> Set<Int> {
        guard duo?.clamshell == false, tourContent != nil, let step = controller.firstUse.tourStep, let index = tiles.firstIndex(of: step.item),
              let room = grid.hintRoom(for: index) else { return [] }
        return Set(grid.tiles.indices.filter { grid.covered($0, under: room) })
    }

    /// The dock in rows: the name with the help over the tiles, the Screenshot button as their last one. An open page stands beside its tile, on the
    /// other side of the fold, or over the tiles, which make way for it.
    private func gridDock(_ grid: StreamMenuGrid, t: Double, exitT: Double) -> some View {
        let count = grid.tiles.count, shot = tiles.count
        let focused = focus.focused == AnyHashable(StreamScreenshot.focusID) ? shot : tiles.firstIndex { focus.focused == AnyHashable($0.id) } ?? 0
        let covered = popOpen ? Set((0..<count).filter { grid.covered($0, by: opener) }) : hintCovers(grid)
        // The tour's hint says more than the head and stands over it, except on the clamshell's picture
        let headHidden = popOpen || (tourContent != nil && duo?.clamshell == false)
        let saved = controller.screenshot.saved
        let shotSpec = DockTile.Spec(icon: saved ? Symbols.check : Symbols.streamScreenshot, label: L(Self.shotKeys[saved ? 1 : 0]))
        let fits = DockLabels.gridFits(tiles.map { spec($0).label } + [shotSpec.label], stage: stage, pitch: grid.pitch)
        return ZStack(alignment: .topLeading) {
            if stays {
                StreamDuoReadings(statistics: controller.statistics, sentFPS: sentFPS)
                    .frame(width: stage.px(grid.head.width), height: stage.px(grid.head.height))
                    .offset(x: stage.px(grid.head.minX), y: stage.px(grid.head.minY))
                    .opacity(popOpen ? 0 : 1)
                    .animation(.timingCurve(0.25, 0.1, 0.25, 1, duration: Motion.fade / 1000), value: popOpen)
            } else {
                GridHead(title: controller.appName, help: caption, t: t, exitT: exitT, hidden: headHidden, top: duo?.clamshell == true)
                    .frame(width: stage.px(grid.head.width), height: stage.px(grid.head.height))
                    .offset(x: stage.px(grid.head.minX), y: stage.px(grid.head.minY))
            }
            DockRing(index: focused, spot: grid.tiles[focused], t: t, exitT: exitT, count: count)
                .opacity(live && !covered.contains(focused) ? 1 : 0)
                .animation(.easeOut(duration: Motion.fade / 1000), value: live)
            ZStack(alignment: .topLeading) {
                ForEach(0..<count, id: \.self) { index in
                    let moves = grid.moves(from: index).mapValues { AnyHashable($0 == shot ? StreamScreenshot.focusID : tiles[$0].id) }
                    Group {
                        if index == shot {
                            FocusItem(id: StreamScreenshot.focusID, model: focus, moves: moves, clickCue: nil, action: shoot) { focused in
                                gridTile(shotSpec, fits[index], focused: focused, index: index, count: count, t: t, exitT: exitT)
                            }
                            .onGeometryChange(for: CGRect.self) { $0.frame(in: .named(Self.space)) } action: { frame in
                                let place = StreamShotPlace.frame(duo) ?? .zero, area = duo?.bottom ?? .zero
                                controller.screenshot.origin = CGPoint(x: frame.midX + area.minX - place.minX, y: frame.midY + area.minY - place.minY)
                            }
                        } else {
                            let item = tiles[index]
                            FocusItem(id: item.id, model: focus, moves: moves,
                                      clickCue: StreamMenuNavigation.tileWorks(opensPage: item.page != nil, popoverOpen: popOpen) ? cue(item) : nil,
                                      action: { activate(item) }) { focused in
                                HintLift(.streamMenu, enabled: open && controller.firstUse.tourStep?.item == item, id: item.id) {
                                    gridTile(spec(item), fits[index], focused: focused, index: index, count: count, t: t, exitT: exitT)
                                }
                            }
                            // The menu that stays has nothing to resume while the game plays
                            .opacity(live || item != .resume ? 1 : M.tileDimmed)
                            .animation(.easeOut(duration: Motion.fade / 1000), value: live)
                        }
                    }
                    .opacity(covered.contains(index) ? 0 : 1)
                    .animation(.timingCurve(0.25, 0.1, 0.25, 1, duration: Motion.fade / 1000), value: covered)
                    .allowsHitTesting(!covered.contains(index))
                    .offset(x: stage.px(grid.tiles[index].x), y: stage.px(grid.tiles[index].y))
                }
            }
            .backgroundPreferenceValue(DockTileStates.self, alignment: .topLeading) { states in
                if GlassDetail.grouped { DockPlates(states: states, spots: grid.tiles, size: grid.size, reach: 60, t: t, exitT: exitT, dims: popOpen, covered: covered) }
            }
        }
        .frame(width: stage.px(stage.width), height: stage.px(stage.height), alignment: .topLeading)
    }

    private func gridTile(_ spec: DockTile.Spec, _ fit: DockLabelFit, focused: Bool, index: Int, count: Int, t: Double, exitT: Double) -> some View {
        DockTile(spec: spec, labelFit: fit, focused: focused && live, index: index, count: count, t: t, exitT: exitT, dimmed: popOpen && !focused,
                 labelsHidden: false, platesBehind: GlassDetail.grouped)
    }

    private func shoot() {
        controller.screenshot.capture(feedback: layers?.feedback) {
            toasts?.show(L("stream_screenshot_failed"), icon: Symbols.error, kind: .error)
        }
    }

    // MARK: Dock

    private func dock(t: Double, exitT: Double, cameraShows: Bool) -> some View {
        let geometry = geometry
        let sink = popOpen ? M.dockShift : 0
        return ZStack(alignment: .topLeading) {
            tilesRow(t: t, exitT: exitT, geometry: geometry, cameraShows: cameraShows)
            DockHead(title: controller.appName, t: t, exitT: exitT, hidden: headHidden(geometry), onWidth: { headWidth = $0 })
                .offset(x: stage.px(geometry.tilesLeft))
            DockCaption(text: caption, popOpen: popOpen || focus.focused == AnyHashable(StreamScreenshot.focusID), t: t, exitT: exitT)
                .frame(width: stage.px(M.captionWidth), height: stage.px(M.captionHeight), alignment: .top)
                .offset(x: stage.px((stage.width - M.captionWidth) / 2), y: stage.px(captionTop))
        }
        .frame(width: stage.px(stage.width), alignment: .topLeading)
        .offset(y: stage.px(top + sink))
        .animation(reducedMotion ? nil : Motion.out(M.dockSink), value: popOpen)
    }

    /// A compact stage's open card lies over the game's name and the hints: they fade out while it does (StreamMenuRoot.kt:344-345).
    private func headHidden(_ geometry: DockGeometry) -> Bool {
        guard stage.compact, popOpen else { return false }
        let margin = M.popoverMargin(stage) + max(stage.safe.leading, stage.safe.trailing)
        let width = M.popoverWidth(controller.menu.shownPage, stageWidth: stage.width, margin: margin)
        let left = M.popoverLeft(anchorX: anchorX, width: width, stageWidth: stage.width, margin: margin)
        // The head is at most the title's width (the hints are narrower)
        let headRight = geometry.tilesLeft + min(M.titleMaxWidth, stage.width - 2 * DockGeometry.scrollSide)
        return StreamMenuLayout.headCovered(cardLeft: left, cardRight: left + width, headLeft: geometry.tilesLeft, headRight: headRight)
    }

    /// The help of the tile that has the focus (the one that opened the page while the popover is open).
    private var caption: String {
        if controller.menuVariant == .playStation {
            if BarItem(id: focus.focused) == .quit { return L("ps_menu_help_rest") }
            if BarItem(id: focus.focused) == .disconnect { return L("ps_menu_help_disconnect") }
        }
        return StreamMenuText.caption(BarItem(id: focus.focused) ?? tiles.first ?? .resume, upscaler: controller.upscaler, capabilities: controller.capabilities)
    }

    private func tilesRow(t: Double, exitT: Double, geometry: DockGeometry, cameraShows: Bool) -> some View {
        let focusedIndex = tiles.firstIndex { focus.focused == AnyHashable($0.id) }
        let row = ZStack(alignment: .topLeading) {
            DockRing(index: focusedIndex ?? 0, spot: CGPoint(x: D.tileLeft(focusedIndex ?? 0), y: 0), t: t, exitT: exitT, count: tiles.count)
                .opacity(focus.focused == AnyHashable(StreamScreenshot.focusID) ? 0 : 1)
            // One line where the neighbours' labels leave room; else two, at the width the row's fit gave it (DockLabels)
            let fits = DockLabels.fits(tiles.map { spec($0).label }, stage: stage)
            ZStack(alignment: .topLeading) {
                ForEach(Array(tiles.enumerated()), id: \.element) { index, item in
                    tile(item, index: index, t: t, exitT: exitT, cameraShows: cameraShows, labelFit: fits[index])
                        .offset(x: stage.px(D.tileLeft(index)))
                }
            }
            .backgroundPreferenceValue(DockTileStates.self, alignment: .topLeading) { states in
                if GlassDetail.grouped {
                    DockPlates(states: states, spots: tiles.indices.map { CGPoint(x: D.tileLeft($0), y: 0) },
                               size: CGSize(width: D.rowWidth(count: tiles.count), height: D.tile), t: t, exitT: exitT, dims: popOpen)
                }
            }
        }
        .frame(width: stage.px(D.rowWidth(count: tiles.count)), height: stage.px(D.tile), alignment: .topLeading)
        if geometry.scrolls {
            // The tiles keep their size and the row scrolls sideways under the focus; the ring, glow, pills and labels have room,
            // and an edge fades where tiles go on behind it
            let room = 110.0
            return AnyView(
                FocusScroll(axis: .horizontal, fades: FadeEdges(DockGeometry.fade)) {
                    row
                        .padding(.leading, stage.px(DockGeometry.scrollSide))
                        .padding(.trailing, stage.px(DockGeometry.scrollSide))
                        .padding(.top, stage.px(room))
                        .padding(.bottom, stage.px(130))
                }
                .frame(width: stage.px(stage.width), height: stage.px(room + D.tile + 130))
                .offset(y: -stage.px(room)))
        }
        return AnyView(row.offset(x: stage.px(geometry.tilesLeft)))
    }

    private func tile(_ item: BarItem, index: Int, t: Double, exitT: Double, cameraShows: Bool, labelFit: DockLabelFit) -> some View {
        let last = tiles.count - 1
        var moves: [FocusDirection: AnyHashable] = [:]
        // The dock wraps: Right on the last tile goes to the first, Left on the first to the last
        if tiles.count > 1 {
            if index == 0 { moves[.left] = AnyHashable(tiles[last].id) }
            if index == last { moves[.right] = AnyHashable(tiles[0].id) }
        }
        #if os(iOS) || os(macOS)
        // Up goes to the Screenshot button while it shows
        if cameraShows { moves[.up] = AnyHashable(StreamScreenshot.focusID) }
        #endif
        let works = StreamMenuNavigation.tileWorks(opensPage: item.page != nil, popoverOpen: popOpen)
        return FocusItem(
            id: item.id, model: focus, moves: moves, clickCue: works ? cue(item) : nil, action: { activate(item) }
        ) { focused in
            // The tour lifts the tile it explains (Android StreamMenuBar.kt · TileCell).
            HintLift(.streamMenu, enabled: open && controller.firstUse.tourStep?.item == item, id: item.id) {
                DockTile(
                    spec: spec(item), labelFit: labelFit, focused: focused, index: index, count: tiles.count, t: t, exitT: exitT,
                    dimmed: popOpen && !focused, labelsHidden: popOpen && stage.compact && stage.height < 800, platesBehind: GlassDetail.grouped)
            }
        }
        .onGeometryChange(for: Double.self) { $0.frame(in: .named(Self.space)).midX } action: { x in
            tileCenters[item] = x / stage.scale
        }
    }

    private func cue(_ item: BarItem) -> Cue {
        switch item {
        case .resume: .back
        case .overlay, .brightness, .bitrate, .upscaler, .frameGeneration, .touch, .more: controller.menu.page == item.page ? .menuClose : .menuOpen
        default: .select
        }
    }

    private var tourContent: HintContent? {
        guard open, !popOpen, controller.picker == nil,
              let run = controller.firstUse.tour, let step = controller.firstUse.tourStep else { return nil }
        return FirstUseHintTexts.tourHint(step, index: run.index, count: run.steps.count, label: spec(step.item).label,
                                        ps: controller.menuVariant == .playStation, verdict: controller.gpuVerdict)
    }

    private func tourChip(_ id: String) {
        let key: TourKey = switch id {
        case StreamMenuTour.chipNext: .next
        case StreamMenuTour.chipBack: .back
        default: .end
        }
        controller.firstUse.tourMove(key, focus: focus)
    }

    private func activate(_ item: BarItem) {
        guard StreamMenuNavigation.tileWorks(opensPage: item.page != nil, popoverOpen: popOpen),
              controller.firstUse.tourActivate(item, focus: focus) else { return }
        // The menu that stays: a tile a finger touches takes the input for what it does
        if stays, !controller.menuOpen {
            guard item != .resume else { return }
            if item != .keyboard {
                openedByTile = true
                controller.openMenu()
            }
        }
        switch item {
        case .resume: controller.closeMenu()
        case .keyboard: controller.toggleFullKeyboard()
        // The Statistics page: on or off, Full or Compact, and their size (owner, 2026-12-19; StreamMenuRoot.kt:399-402)
        case .overlay, .brightness, .bitrate, .upscaler, .frameGeneration, .touch, .more:
            if let page = item.page { controller.openMenuPage(page) }
        case .disconnect: Task { await controller.leaveFromMenu(quit: false) }
        case .quit:
            Task { await controller.leaveFromMenu(quit: true) }
        }
    }

    private func spec(_ item: BarItem) -> DockTile.Spec {
        switch item {
        case .resume: DockTile.Spec(icon: Symbols.resume, label: L("stream_menu_tile_resume"))
        // The Delos keyboard turns accent while it is up and has no On / Off pill
        case .keyboard: DockTile.Spec(icon: Symbols.keyboard, label: L("stream_menu_tile_keyboard"), on: controller.fullKeyboard.open, showState: false)
        // The pill says which overlay is up: Off, On (the full panel) or Compact
        case .overlay:
            DockTile.Spec(
                icon: Symbols.overlay, label: L("stream_menu_tile_overlay"), on: controller.statisticsOverlay.isShown,
                state: StreamMenuText.overlayState(controller.statisticsOverlay))
        case .brightness: DockTile.Spec(icon: Symbols.brightnessMedium, label: L("stream_menu_tile_brightness"))
        case .bitrate: DockTile.Spec(icon: Symbols.networkCheck, label: L("stream_menu_tile_bitrate"))
        // Supersampling while the stream already matches the display; the pill is the upscaler's status in one word
        case .upscaler:
            DockTile.Spec(
                icon: Symbols.delosPearl, label: L(controller.upscaler.supersamplingMode ? "stream_menu_tile_supersampling" : "stream_menu_tile_upscaler"),
                on: controller.upscaler.requested, state: controller.upscaler.status.pill)
        case .frameGeneration:
            DockTile.Spec(
                icon: Symbols.delosTide, label: L("stream_menu_tile_frame_gen"),
                on: controller.frameGeneration.settings.enabled,
                state: controller.frameGeneration.pill)
        case .touch:
            DockTile.Spec(
                icon: Symbols.delosGeranos, label: L("stream_menu_tile_touch"), on: controller.touchControlsOn,
                state: L(controller.touchControlsOn ? "common_on" : "common_off"))
        case .more: DockTile.Spec(icon: Symbols.moreHoriz, label: L("stream_menu_tile_more"))
        case .disconnect: DockTile.Spec(icon: Symbols.logout, label: L("stream_menu_tile_disconnect"))
        case .quit: DockTile.Spec(icon: controller.menuVariant == .playStation ? Symbols.darkMode : Symbols.powerSettingsNew, label: L(controller.menuVariant == .playStation ? "ps_menu_rest" : "stream_menu_tile_quit"))
        }
    }
}

/// An A or B button's glyph (`GlyphButton` of DELOS for Android): the letter in the background color on a disc in the text
/// color.
struct ButtonGlyph: View {
    let letter: String
    let size: Double
    @Environment(\.delosColors) private var colors
    @Environment(\.stage) private var stage

    var body: some View {
        Text(letter)
            .font(DelosFonts.figtree(stage.tpx(21 * size / 38), .heavy))
            .foregroundStyle(colors.bg.color)
            .frame(width: stage.px(size), height: stage.px(size))
            .background(Circle().fill(colors.text.color))
            .accessibilityHidden(true)
    }
}

/// The game's name (Unbounded 36) and the A / B hints, their bottom edge 46 above the tiles at the row's left edge. They rise
/// 24 px from 60 ms and fade out with the exit.
private struct DockHead: View {
    let title: String
    let t: Double
    let exitT: Double
    /// The popover lies over it (a compact stage): it fades out.
    var hidden = false
    /// Reports the width of the name and the hints, stage pixels (Android `onWidth`).
    var onWidth: (Double) -> Void = { _ in }
    @Environment(\.delosColors) private var colors
    @Environment(\.stage) private var stage
    @Environment(\.reducedMotion) private var reducedMotion

    private typealias D = StreamDockLayout
    private typealias M = StreamMenuLayout

    var body: some View {
        let p = Motion.progress(t, delay: 60, duration: D.enter, Motion.easeOut)
        let leaving = Motion.progress(exitT, delay: 0, duration: D.leave, Motion.ease)
        // A low compact stage has no room for the two hints one above the other: side by side there
        let inRow = stage.compact && stage.height < 800
        let hints = Group {
            DockHint(letter: "A", label: L("stream_menu_hint_select"))
            DockHint(letter: "B", label: L("stream_menu_hint_back"))
        }
        let block = VStack(alignment: .leading, spacing: stage.px(M.headGap)) {
            // Scrolls whenever it is wider than its room (StreamMenuBar.kt:271-278)
            MarqueeLabel(text: title, active: true)
                .font(DelosFonts.unbounded(stage.px(M.titleSize)))
                .foregroundStyle(colors.text.color)
                .textShadow(color: .black.opacity(0.55), radius: stage.px(8), y: stage.px(2))
            if inRow {
                HStack(spacing: stage.px(32)) { hints }
            } else {
                VStack(alignment: .leading, spacing: stage.px(M.hintsGap)) { hints }
            }
        }
        // The block is as wide as the title's room, which it is given whole: a title wider than that scrolls in it
        let room = stage.px(min(M.titleMaxWidth, stage.width - 2 * DockGeometry.scrollSide))
        // The block's bottom edge lies 46 above the tiles: it hangs from a point on that edge
        Color.clear
            .frame(width: 0, height: 0)
            .overlay(alignment: .bottomLeading) {
                block
                    .onGeometryChange(for: Double.self) { $0.size.width } action: { onWidth($0 / stage.scale) }
                    .background { HeadShade() }
                    .frame(width: room, alignment: .leading).fixedSize().offset(y: -stage.px(M.headBottom))
            }
            .opacity(min(max(p, 0), 1) * (1 - leaving) * (hidden ? 0 : 1))
            .animation(.timingCurve(0.25, 0.1, 0.25, 1, duration: Motion.fade / 1000), value: hidden)
            .offset(y: reducedMotion ? 0 : stage.px(24 * (1 - p)))
    }
}

/// What a button does, over the dock.
private struct DockHint: View {
    let letter: String
    let label: String
    @Environment(\.delosColors) private var colors
    @Environment(\.stage) private var stage

    private typealias M = StreamMenuLayout

    var body: some View {
        HStack(spacing: stage.px(14)) {
            ButtonGlyph(letter: letter, size: M.hintGlyph)
            Text(label)
                .font(DelosFonts.figtree(stage.tpx(M.hintSize), .medium))
                .foregroundStyle(colors.text2.color)
                .lineLimit(1)
                .stillShadow(color: .black.opacity(0.55), radius: stage.px(8), y: stage.px(2))
        }
    }
}

/// The head of iPhone Duo's grid: the game's name and, where there is room for two lines, the help of the focused tile under it.
private struct GridHead: View {
    let title: String
    let help: String
    let t: Double
    let exitT: Double
    /// A page is open: its own title and help take over.
    let hidden: Bool
    /// At the top of its room (the clamshell), else on the tiles.
    let top: Bool
    @Environment(\.delosColors) private var colors
    @Environment(\.stage) private var stage
    @Environment(\.reducedMotion) private var reducedMotion

    private typealias D = StreamDockLayout
    private typealias M = StreamMenuLayout

    var body: some View {
        let p = Motion.progress(t, delay: 60, duration: D.enter, Motion.easeOut)
        let leaving = Motion.progress(exitT, delay: 0, duration: D.leave, Motion.ease)
        GeometryReader { proxy in
            let line = stage.textStagePx(M.captionSize) * M.captionLineHeight, gap = 12.0
            let lines = Int((Double(proxy.size.height) / stage.scale - StreamMenuGrid.titleHeight - gap) / line)
            VStack(alignment: .leading, spacing: stage.px(gap)) {
                HStack(spacing: stage.px(32)) {
                    MarqueeLabel(text: title, active: true)
                        .font(DelosFonts.unbounded(stage.px(M.titleSize)))
                        .foregroundStyle(colors.text.color)
                        .textShadow(color: .black.opacity(0.55), radius: stage.px(8), y: stage.px(2))
                        .frame(maxWidth: .infinity, alignment: .leading)
                    // A finger needs no buttons explained
                    if ControllerGlyphs.shared.kind != .touch {
                        DockHint(letter: "A", label: L("stream_menu_hint_select")).fixedSize()
                        DockHint(letter: "B", label: L("stream_menu_hint_back")).fixedSize()
                    }
                }
                .frame(height: stage.px(StreamMenuGrid.titleHeight))
                if lines >= 2 {
                    AutoScrollingHelp(identity: help, inset: 0, edgeFade: 12) {
                        Text(DockCaption.unitsKept(help))
                            .font(DelosFonts.figtree(stage.tpx(M.captionSize), .medium))
                            .lineSpacing(stage.tpx(M.captionSize) * (M.captionLineHeight - 1.2))
                            .foregroundStyle(colors.text.color)
                            .textShadow(color: .black.opacity(0.65), radius: stage.px(7), y: stage.px(2))
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    .frame(height: stage.px(Double(min(lines, 4)) * line), alignment: .top)
                }
            }
            .frame(width: proxy.size.width, height: proxy.size.height, alignment: top ? .topLeading : .bottomLeading)
        }
        .opacity(min(max(p, 0), 1) * (1 - leaving) * (hidden ? 0 : 1))
        .animation(.timingCurve(0.25, 0.1, 0.25, 1, duration: Motion.fade / 1000), value: hidden)
        .offset(y: reducedMotion ? 0 : stage.px(24 * (1 - p)))
        .allowsHitTesting(false)
    }
}

/// The Screenshot's flash lies over the whole picture, also where the menu has only a part of iPhone Duo's window.
private struct StreamShotPlace: ViewModifier {
    let duo: StreamDuo?

    /// Points of the window: the video view, whose middle the picture is; in the clamshell the window.
    static func frame(_ duo: StreamDuo?) -> CGRect? { duo.map { $0.clamshell ? $0.duo.window : $0.surface } }

    func body(content: Content) -> some View {
        if let duo, let place = Self.frame(duo) {
            content.frame(width: place.width, height: place.height)
                .offset(x: place.minX - duo.bottom.minX, y: place.minY - duo.bottom.minY)
                .frame(minWidth: 0, maxWidth: .infinity, minHeight: 0, maxHeight: .infinity, alignment: .topLeading)
        } else {
            content
        }
    }
}

/// The soft shade under the dock's head: the gradient under the menu has only begun where the name and the hints stand, so over a
/// bright picture they had nothing dark behind them. An oval in the gradient's colour, even under the text and gone well outside it;
/// over a dark picture it is not seen. A plain gradient, no blur (`StreamMenuBar.kt · drawHeadShade`).
private struct HeadShade: View {
    @Environment(\.stage) private var stage

    private typealias M = StreamMenuLayout

    /// A bell curve, so the shade has no edge to see.
    private static let stops: [Gradient.Stop] = (0...12).map { i in
        let at = Double(i) / 12
        let end = exp(-1 / (2 * 0.42 * 0.42))
        let share = (exp(-at * at / (2 * 0.42 * 0.42)) - end) / (1 - end)
        return .init(color: RGBA(red: 4 / 255, green: 6 / 255, blue: 14 / 255, alpha: M.headShadeAlpha * share).color, location: at)
    }

    var body: some View {
        EllipticalGradient(stops: Self.stops, center: .center, startRadiusFraction: 0, endRadiusFraction: 0.5)
            .padding(.horizontal, -stage.px(M.headShadeX))
            .padding(.vertical, -stage.px(M.headShadeY))
            .allowsHitTesting(false)
            .accessibilityHidden(true)
    }
}

/// The caption under the tiles: the complete help of the focused tile, centered, in a box as tall as three lines. A new text
/// slides up 18 px out of a 6 px blur; it rises 20 px from 520 ms; while a popover is open it is gone.
struct DockCaption: View {
    /// [text] with a number and the word after it joined by a no-break space ("60 fps", "4.85 ms", "30 %"), so a line never
    /// ends on a number with its unit on the next line (owner, 2026-12-19).
    static func unitsKept(_ text: String) -> String {
        text.replacing(/(\d) (?=[\p{L}%])/) { "\($0.output.1)\u{00A0}" }
    }

    let text: String
    let popOpen: Bool
    let t: Double
    let exitT: Double
    @Environment(\.delosColors) private var colors
    @Environment(\.stage) private var stage
    @Environment(\.reducedMotion) private var reducedMotion

    private typealias D = StreamDockLayout
    private typealias M = StreamMenuLayout

    var body: some View {
        let p = Motion.progress(t, delay: 520, duration: D.enter, Motion.easeOut)
        let leaving = Motion.progress(exitT, delay: 0, duration: D.leave, Motion.ease)
        ZStack {
            Text(Self.unitsKept(text))
                .font(DelosFonts.figtree(stage.tpx(M.captionSize), .medium))
                .lineSpacing(stage.tpx(M.captionSize) * (M.captionLineHeight - 1.2))
                .multilineTextAlignment(.center)
                .foregroundStyle(colors.text.color)
                // A new text at every step of the focus: no still texture
                .textShadow(color: .black.opacity(0.65), radius: stage.px(7), y: stage.px(2))
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
                .id(text)
                .transition(.asymmetric(
                    insertion: reducedMotion ? .opacity : .modifier(active: CaptionShift(settled: 0), identity: CaptionShift(settled: 1)),
                    removal: .identity))
        }
        .animation(.timingCurve(0.16, 1, 0.3, 1, duration: 0.42), value: text)
        .opacity(min(max(p, 0), 1) * (1 - leaving) * (popOpen ? 0 : 1))
        .animation(.timingCurve(0.25, 0.1, 0.25, 1, duration: Motion.fade / 1000), value: popOpen)
        .offset(y: reducedMotion ? 0 : stage.px(20 * (1 - p)))
    }
}

/// A new caption slides up 18 px out of a 6 px blur.
private struct CaptionShift: ViewModifier {
    let settled: Double
    @Environment(\.stage) private var stage

    func body(content: Content) -> some View {
        content
            .opacity(settled)
            .offset(y: stage.px(18 * (1 - settled)))
            .softBlur(radius: stage.px(6 * (1 - settled)))
    }
}

/// One tile with its label: 150 px of glass, the icon, and for a toggle the On / Off pill. The focus lifts it to 1.12 with
/// the spring, lights its glass, fills its icon and turns the label gold and 8 px lower; a toggle that is on has accent
/// glass and an accent icon. While a popover is open the tiles but the one that opened it dim.
struct DockTile: View {
    struct Spec {
        let icon: String
        let label: String
        /// A toggle's state; nil: not a toggle.
        var on: Bool?
        /// Whether a toggle shows its On / Off pill (the keyboard only turns accent).
        var showState = true
        /// The pill's word where it is not On or Off (the Overlay's Compact).
        var state: String?
    }

    let spec: Spec
    /// How the label is set under the tile (``DockLabels``); one line by default.
    var labelFit = DockLabelFit(width: 0, lines: 1)

    /// The label's two lines when it is ``DockLabelFit/broken``, hyphenated in the app's language.
    private var brokenLabel: String {
        let font = DelosFonts.figtreeFont(stage.tpx(D.labelSize), weight: 600)
        return DockLabels.hyphenated(spec.label, width: labelFit.width, locale: Locale(identifier: Bundle.module.preferredLocalizations.first ?? "en")) {
            Double(DelosFonts.width($0, font)) / stage.scale
        }.joined(separator: "\n")
    }
    let focused: Bool
    let index: Int
    let count: Int
    let t: Double
    let exitT: Double
    /// A popover is open and this is not its tile.
    let dimmed: Bool
    /// A low compact stage's sunk dock has no room for the labels: they fade out while a popover is open.
    let labelsHidden: Bool
    /// The dock draws this tile's glass with the others' (``DockPlates``); else, and in the hint's lifted copy, the tile has its own.
    var platesBehind = false
    @Environment(\.hintLiftCopy) private var liftCopy
    @Environment(\.delosColors) private var colors
    @Environment(\.stage) private var stage
    @Environment(\.reducedMotion) private var reducedMotion
    @Environment(\.pressed) private var pressed

    private typealias D = StreamDockLayout
    private typealias M = StreamMenuLayout

    var body: some View {
        let on = spec.on == true
        let entrance = DockTileEntrance(t: t, exitT: exitT, index: index, count: count, reduced: reducedMotion)
        let label = Motion.progress(t, delay: D.labelDelay(index), duration: D.labelDuration, Motion.ease)
        let shape = RoundedRectangle(cornerRadius: stage.px(D.tileRadius), style: .continuous)
        ZStack {
            lights(shape: shape, on: on)
                .frame(width: stage.px(D.tile), height: stage.px(D.tile))
                .background {
                    if !platesBehind || liftCopy {
                        DockPlateBase(focused: focused)
                        GlassShape(shape, tint: colors.surface2)
                    }
                }
                .overlay {
                    ZStack(alignment: .topTrailing) {
                        SymbolView(symbol: spec.icon, size: D.icon, color: on ? colors.accentText : colors.text, filled: focused)
                            .scaleEffect(focused ? D.iconFocusScale : 1)
                            .frame(maxWidth: .infinity, maxHeight: .infinity)
                        if let on = spec.on, spec.showState {
                            pill(on: on, text: spec.state)
                                .offset(x: -stage.px(D.pillRight), y: stage.px(D.pillTop))
                                .fixedSize()
                        }
                    }
                }
                .modifier(DockTileMotion(state: DockTileState(focused: focused, pressed: pressed), entrance: entrance))
                .modifier(DockTileFade(opacity: entrance.opacity, dimmed: dimmed))
                .preference(key: DockTileStates.self, value: [index: DockTileState(focused: focused, pressed: pressed)])
            // A label narrower than its longest word is laid out with a hyphen at a hyphenation point (DockLabels.hyphenated)
            let words = labelFit.broken ? brokenLabel : spec.label
            Text(words)
                .font(DelosFonts.figtree(stage.tpx(D.labelSize), .semibold))
                .foregroundStyle((focused ? colors.accentText : colors.text2).color)
                .multilineTextAlignment(.center)
                .lineLimit(labelFit.lines)
                .truncationMode(.tail)
                // A wrapped label's box: its fitted width and a pixel for rounding
                .frame(width: labelFit.lines == 1 ? nil : stage.px(labelFit.width + 1))
                .fixedSize(horizontal: labelFit.lines == 1, vertical: true)
                // The label fades to gold and back; its shadow stays the same
                .stillShadow(key: LabelKey(text: words, size: stage.tpx(D.labelSize), fit: labelFit), color: .black.opacity(0.6),
                             radius: stage.px(6), y: stage.px(2))
                // Centred on its lines' middle, the first line where a one-line label stands
                .offset(y: stage.px(D.tile / 2 + D.labelGap + 18
                    + (stage.textStagePx(D.labelSize) * Double(labelFit.lines) - D.labelSize) * M.labelLineHeight / 2))
                // Slides clear of the focused tile's ring on its growth's timing, ease-out (Android StreamMenuBar.kt `TileCell`)
                .labelSlide(focused, distance: D.labelFocusShift)
                .animation(.easeOut(duration: Motion.fade / 1000), value: focused)
                .opacity(label * (1 - Motion.progress(exitT, delay: 0, duration: D.leave, Motion.ease)) * (labelsHidden ? 0 : dimmed ? M.labelDimmed : 1))
                .animation(.timingCurve(0.25, 0.1, 0.25, 1, duration: Motion.fade / 1000), value: dimmed)
        }
        .frame(width: stage.px(D.tile), height: stage.px(D.tile))
        // The label also when a low stage fades it out; a toggle's state as its value
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(spec.label)
        .accessibilityValue(spec.on.map { spec.state ?? L($0 ? "common_on" : "common_off") } ?? "")
        .accessibilityAddTraits(spec.on == nil ? [] : .isToggle)
    }

    /// The light over the glass: `--tile-fill-focus`, and the accent glass of a tile that is on.
    private func lights(shape: RoundedRectangle, on: Bool) -> some View {
        ZStack {
            shape.fill(LinearGradient(
                stops: [.init(color: .white.opacity(0.40), location: 0), .init(color: .white.opacity(0.16), location: 0.6),
                        .init(color: .white.opacity(0.22), location: 1)],
                startPoint: UnitPoint(x: 0.2, y: 0), endPoint: UnitPoint(x: 0.8, y: 1)))
                .opacity(focused ? 1 : 0)
            shape.fill(LinearGradient(
                stops: [.init(color: colors.accent.opacity(0.30).color, location: 0), .init(color: colors.accent.opacity(0.10).color, location: 0.6),
                        .init(color: .white.opacity(0.12), location: 1)],
                startPoint: UnitPoint(x: 0.2, y: 0), endPoint: UnitPoint(x: 0.8, y: 1)))
                .opacity(on ? 1 : 0)
        }
        .animation(.easeOut(duration: Motion.fade / 1000), value: focused)
        .animation(.easeOut(duration: Motion.fade / 1000), value: on)
    }

    /// What the shape of a label comes from.
    private struct LabelKey: Equatable {
        let text: String
        let size: Double
        let fit: DockLabelFit
    }

    private func pill(on: Bool, text: String?) -> some View {
        let word = text ?? (on ? L("common_on") : L("common_off"))
        let height = max(D.pillHeight, stage.textStagePx(D.pillSize) + 10)
        return Text(word)
            .font(DelosFonts.figtree(stage.tpx(D.pillSize), .bold))
            .tracking(stage.tpx(D.pillSize) * 0.02)
            .foregroundStyle((on ? colors.onAccent : colors.text2).color)
            .lineLimit(1)
            .padding(.horizontal, stage.px(D.pillPaddingX))
            .frame(height: stage.px(height))
            .background {
                // Off, the shadow is as faint as its translucent pill makes it
                StillShadow(corner: stage.px(height / 2), color: on ? colors.glow : RGBA(red: 0, green: 0, blue: 0, alpha: 0.55 * 0.78),
                            radius: stage.px(10), y: stage.px(8), under: 1)
                Capsule()
                    .fill((on ? colors.accent : colors.inPalette(RGBA(red: 22 / 255, green: 28 / 255, blue: 48 / 255, alpha: 0.78))).color)
            }
            // A new text pops in from 0.6
            .id(word)
            .transition(reducedMotion ? .identity : .scale(scale: Motion.popFromPill))
            .animation(reducedMotion ? nil : Motion.spring(Motion.pillPop), value: word)
    }
}

/// A tile's focus and press, which its plate under it follows in the same update (``DockTileStates``).
struct DockTileState: Equatable {
    var focused = false
    var pressed = false
}

private struct DockTileStates: PreferenceKey {
    static var defaultValue: [Int: DockTileState] { [:] }
    static func reduce(value: inout [Int: DockTileState], nextValue: () -> [Int: DockTileState]) {
        value.merge(nextValue(), uniquingKeysWith: { _, new in new })
    }
}

/// Where a tile stands: its focus, its press and the dock's entrance and exit. The tile and its plate (``DockPlates``) take the same.
private struct DockTileMotion: ViewModifier {
    let state: DockTileState
    let entrance: DockTileEntrance
    @Environment(\.stage) private var stage
    @Environment(\.reducedMotion) private var reducedMotion

    func body(content: Content) -> some View {
        content
            .scaleEffect(focusScale(focused: state.focused, pressed: state.pressed, focus: StreamDockLayout.focusScale))
            .animation(.focusScale(pressed: state.pressed, reduced: reducedMotion), value: state)
            .animation(Motion.spring(Motion.focus), value: state.focused)
            .scaleEffect(entrance.scale)
            .offset(y: stage.px(entrance.rise))
    }
}

/// How much of a tile shows: the entrance and exit, and less of it while another tile's page is open.
private struct DockTileFade: ViewModifier {
    let opacity: Double
    let dimmed: Bool
    /// The page lies over it.
    var covered = false

    func body(content: Content) -> some View {
        content
            .opacity(opacity * (covered ? 0 : dimmed ? StreamMenuLayout.tileDimmed : 1))
            .animation(.timingCurve(0.25, 0.1, 0.25, 1, duration: Motion.fade / 1000), value: dimmed)
            .animation(.timingCurve(0.25, 0.1, 0.25, 1, duration: Motion.fade / 1000), value: covered)
    }
}

/// Under a tile's glass: a dark fill and the tile's shadow, at rest and in the focus.
private struct DockPlateBase: View {
    let focused: Bool
    @Environment(\.delosColors) private var colors
    @Environment(\.stage) private var stage

    private static let black = RGBA(red: 0, green: 0, blue: 0)

    var body: some View {
        let corner = stage.px(StreamDockLayout.tileRadius)
        let shape = RoundedRectangle(cornerRadius: corner, style: .continuous)
        // 0 18 40 −14 black at rest; focused 0 26 56 −14 and the accent glow; half the prototype's opacity (owner, 2026-12-19:
        // the full shadow was far too heavy under glass, G1)
        ZStack {
            StillShadow(corner: corner, color: Self.black.opacity(0.34), radius: stage.px(20), y: stage.px(18), under: 0.24)
                .opacity(focused ? 0 : 1)
            ZStack {
                StillShadow(corner: corner, color: colors.accent.opacity(0.22), radius: stage.px(30), y: 0)
                StillShadow(corner: corner, color: Self.black.opacity(0.36), radius: stage.px(28), y: stage.px(26), under: 0.4)
            }
            .opacity(focused ? 1 : 0)
            shape.fill(RGBA(red: 5 / 255, green: 7 / 255, blue: 15 / 255).opacity(0.28).color)
        }
        .animation(Motion.out(Motion.focus), value: focused)
    }
}

/// The plates of the dock's tiles, under all of them: the glass of the whole row is one ``GlassGroup``, so the moving picture behind it
/// is sampled once a frame, not once a tile. The group leaves out an opacity inside it, so the tiles fade by the mask's columns.
private struct DockPlates: View {
    let states: [Int: DockTileState]
    /// Each tile's top left corner, and the size of the whole dock, stage pixels.
    let spots: [CGPoint]
    let size: CGSize
    /// How far above and below its place a tile comes from.
    var reach = 110.0
    let t: Double
    let exitT: Double
    /// A page is open: every tile but the focused one is dimmed.
    let dims: Bool
    /// The tiles under the open page.
    var covered: Set<Int> = []
    @Environment(\.delosColors) private var colors
    @Environment(\.stage) private var stage
    @Environment(\.reducedMotion) private var reducedMotion

    private typealias D = StreamDockLayout

    var body: some View {
        ZStack(alignment: .topLeading) {
            plates { index, state in DockPlateBase(focused: state.focused).modifier(fade(index, state)) }
            glass
        }
        .frame(width: stage.px(size.width), height: stage.px(size.height), alignment: .topLeading)
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }

    private var count: Int { spots.count }

    private var glass: some View {
        let shape = RoundedRectangle(cornerRadius: stage.px(D.tileRadius), style: .continuous)
        return GlassGroup { plates { _, _ in GlassShape(shape, tint: colors.surface2) } }
            .mask(alignment: .topLeading) {
                // A column for each tile, wide enough for its lift and tall enough for its way in and out
                ZStack(alignment: .topLeading) {
                    ForEach(0..<count, id: \.self) { index in
                        Rectangle()
                            .frame(width: stage.px(D.tile + D.gap), height: stage.px(D.tile + 2 * reach))
                            .modifier(fade(index, states[index] ?? DockTileState()))
                            .offset(x: stage.px(spots[index].x - D.gap / 2), y: stage.px(spots[index].y - reach))
                    }
                }
            }
    }

    private func entrance(_ index: Int) -> DockTileEntrance {
        DockTileEntrance(t: t, exitT: exitT, index: index, count: count, reduced: reducedMotion)
    }

    private func fade(_ index: Int, _ state: DockTileState) -> DockTileFade {
        DockTileFade(opacity: entrance(index).opacity, dimmed: dims && !state.focused, covered: covered.contains(index))
    }

    private func plates<Plate: View>(@ViewBuilder _ plate: @escaping (Int, DockTileState) -> Plate) -> some View {
        ZStack(alignment: .topLeading) {
            ForEach(0..<count, id: \.self) { index in
                let state = states[index] ?? DockTileState()
                plate(index, state)
                    .frame(width: stage.px(D.tile), height: stage.px(D.tile))
                    .modifier(DockTileMotion(state: state, entrance: entrance(index)))
                    .pressLook(state.pressed)
                    .offset(x: stage.px(spots[index].x), y: stage.px(spots[index].y))
            }
        }
    }
}

/// The dock's one ring: a gold 186 box that glides to the focused tile (560 ms, overshooting) and breathes (2.6 s),
/// behind the tiles; in the light look the ring alone, still (its glows would be blurred again at every frame over the video).
/// It shares the focused tile's entrance, including its delay, opacity, scale and rise.
private struct DockRing: View {
    let index: Int
    /// The focused tile's top left corner, stage pixels.
    let spot: CGPoint
    let t: Double
    let exitT: Double
    let count: Int
    @Environment(\.delosColors) private var colors
    @Environment(\.stage) private var stage
    @Environment(\.reducedMotion) private var reducedMotion

    private typealias D = StreamDockLayout
    private static let breathing = CubicBezier(0.42, 0, 0.58, 1)

    var body: some View {
        let entrance = DockTileEntrance(t: t, exitT: exitT, index: index, count: count, reduced: reducedMotion)
        let breathes = LightLook.loops(reduced: reducedMotion)
        TimelineView(.ambient(paused: !breathes)) { timeline in
            let phase = (timeline.date.timeIntervalSinceReferenceDate * 1000).truncatingRemainder(dividingBy: D.breathe) / D.breathe
            let b = breathes ? Self.breathing(phase < 0.5 ? phase * 2 : 2 - phase * 2) : 0
            ring(breath: b)
        }
        .scaleEffect(entrance.scale)
        .opacity(entrance.opacity)
        .frame(width: stage.px(D.ring), height: stage.px(D.ring))
        .animation(reducedMotion ? nil : .timingCurve(0.3, 1.22, 0.42, 1, duration: D.ringGlide / 1000)) { content in
            content.offset(x: stage.px(spot.x + (D.tile - D.ring) / 2), y: stage.px(spot.y + (D.tile - D.ring) / 2))
        }
        .offset(y: stage.px(entrance.rise))
        .allowsHitTesting(false)
    }

    private func ring(breath b: Double) -> some View {
        let shape = RoundedRectangle(cornerRadius: stage.px(D.ringRadius), style: .continuous)
        return shape.strokeBorder(colors.accent.color, lineWidth: stage.px(D.ringWidth))
            .overlay {
                // inset 0 0 30px −4px, breathing to 36px −2px
                if !LightLook.on {
                    shape.inset(by: stage.px(D.ringWidth)).stroke(colors.accent.opacity(0.22).color, lineWidth: stage.px(Motion.lerp(14, 18, b)))
                        .blur(radius: stage.px(Motion.lerp(12, 15, b)))
                        .clipShape(shape.inset(by: stage.px(D.ringWidth)))
                }
            }
            // 0 0 44px 4px glow, breathing to 62px 8px
            .background {
                if !LightLook.on {
                    shape.fill(colors.glow.opacity(Motion.lerp(1.0, 1.0, b)).color)
                        .blur(radius: stage.px(Motion.lerp(22, 31, b)))
                        .opacity(Motion.lerp(0.55, 0.7, b))
                }
            }
    }
}
