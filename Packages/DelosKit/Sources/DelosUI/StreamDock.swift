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

/// How long the dock has been coming in and leaving, ms. Only the small modifiers that move and fade its parts read it: with the time passed down,
/// every tile was drawn again at every frame of both.
@MainActor @Observable
final class DockClock {
    private(set) var t: Double
    private(set) var exitT = 0.0
    private(set) var leaves = false
    @ObservationIgnored private var openedAt = Date()
    @ObservationIgnored private var closedAt: Date?

    /// A dock that stands.
    static let still = DockClock(t: 10_000)

    init(t: Double = 0) { self.t = t }

    func open() { (openedAt, closedAt, t, exitT, leaves) = (Date(), nil, 0, 0, false) }
    func close() { (closedAt, exitT, leaves) = (Date(), 0, true) }

    func show(_ now: Date) {
        t = now.timeIntervalSince(openedAt) * 1000
        if let closedAt { exitT = now.timeIntervalSince(closedAt) * 1000 }
    }

    func entrance(_ index: Int, of count: Int, reduced: Bool) -> DockTileEntrance {
        DockTileEntrance(t: t, exitT: exitT, index: index, count: count, reduced: reduced)
    }

    /// How much of a part that comes in [delay] ms after the menu is there, and how far it has come.
    func part(delay: Double) -> (share: Double, came: Double) {
        let p = Motion.progress(t, delay: delay, duration: StreamDockLayout.enter, Motion.easeOut)
        return (min(max(p, 0), 1) * staying, p)
    }

    /// 1 until the menu leaves.
    var staying: Double { 1 - Motion.progress(exitT, delay: 0, duration: StreamDockLayout.leave, Motion.ease) }

    var backdrop: Double {
        leaves ? 1 - Motion.progress(exitT, delay: 0, duration: StreamDockLayout.gradientOut, Motion.ease)
            : Motion.progress(t, delay: 0, duration: StreamDockLayout.gradientIn, Motion.ease)
    }
}

/// A page is open: the tiles beside its own dim, and a low stage's labels go. Read by what fades them, so no tile is drawn for it.
@MainActor @Observable
final class DockDims {
    var on = false
    var labels = false
    /// Nothing dims.
    static let none = DockDims()

    func take(on: Bool, labels: Bool) {
        if self.on != on { self.on = on }
        if self.labels != labels { self.labels = labels }
    }
}

/// The dock's shades come and go with it.
private struct DockBackdropFade: ViewModifier {
    let clock: DockClock
    func body(content: Content) -> some View { content.opacity(clock.backdrop) }
}

/// A part of the dock beside its tiles rises [rise] stage pixels from [delay] ms on and fades out with the exit; [hidden]: something lies over it.
private struct DockPartMotion: ViewModifier {
    let clock: DockClock
    let delay: Double
    let rise: Double
    var hidden = false
    var fade: Animation?
    @Environment(\.stage) private var stage
    @Environment(\.reducedMotion) private var reducedMotion

    func body(content: Content) -> some View {
        let (share, came) = clock.part(delay: delay)
        content
            .opacity(share * (hidden ? 0 : 1))
            .animation(fade, value: hidden)
            .offset(y: reducedMotion ? 0 : stage.px(rise * (1 - came)))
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
    /// iPhone Duo's window, which has the menu in one part of it (``StreamDuo/menu``); nil on every other device.
    var duo: StreamDuo? = nil
    /// The clamshell's statistics: a page opens under their strip, and the game's name makes way for the readings under it.
    var strip: StreamDuoStrip? = nil
    /// The menu stands there while the game plays too (the clamshell without touch controls): it has the input only once it is opened.
    var stays = false
    /// What of it is there while it waits unseen (``StreamMenuKeeper``); nil: all.
    var parts: StreamMenuParts? = nil
    @Environment(\.delosColors) private var colors
    @Environment(\.stage) private var stage
    @Environment(\.reducedMotion) private var reducedMotion
    @Environment(Layers.self) private var layers: Layers?
    @State private var clock = DockClock()
    @State private var animating = true
    /// The horizontal center of each tile in the menu's space, stage pixels: the caret of the popover points at it.
    @State private var tileCenters: [BarItem: Double] = [:]
    @State private var cameraReturnID = Self.resumeID
    @State private var actions = DockActions()
    @State private var dims = DockDims()
    private var labelsHidden: Bool { popOpen && stage.compact && stage.height < 800 }
    /// The width of the game's name and the hints, stage pixels (Android `onHeadWidth`), and of the hints alone.
    @State private var headWidth = 0.0
    @State private var hintsWidth = 0.0
    @Environment(Toasts.self) private var toasts: Toasts?

    private typealias D = StreamDockLayout
    private typealias M = StreamMenuLayout

    static let resumeID = BarItem.resume.id
    private nonisolated static let space = "stream-menu"

    private var tiles: [BarItem] { controller.tiles }
    private var popOpen: Bool { open && controller.menu.isOpen }
    /// The menu has the input and shows the focus; the one that stood there while the game played leaves without it.
    private var live: Bool { controller.menuOpen || !(stays || stood) }
    @State private var stood = false
    @State private var openedByTile = false

    private func built(_ part: Int) -> Bool { open || part < parts?.count ?? .max }

    // MARK: Geometry

    /// How far the dock rises so that its caption stays clear of the safe area (the home indicator).
    /// [labelLines]: the lines the tiles' labels take (``DockLabels/lines(_:variant:leavingQuits:stage:)``).
    /// [captionLines]: what the caption takes (``StreamDuo/captionReserve(_:)``). [settles]: a low stage's dock also comes down to where the
    /// caption ends, close to the safe area (iPhone Duo's clamshell).
    static func lift(_ stage: Stage, labelLines: Int = 1, captionLines: Int = M.captionLines, settles: Bool = false) -> Double {
        let labelHeight = stage.textStagePx(D.labelSize) * M.labelLineHeight * Double(labelLines)
        // The caption's top edge below the tiles' top edge (below the label's lines, its gap and 8)
        let captionTop = D.tile + D.labelGap + labelHeight + M.captionGap + 8
        let bottom = stage.height - D.topFromBottom + captionTop + M.captionHeight(captionLines)
        return max(settles ? -.infinity : 0, bottom - (stage.height - stage.safe.bottom - (settles ? 6 : 16)))
    }

    /// The tiles' top edge on the stage.
    static func tilesTop(_ stage: Stage, labelLines: Int = 1, captionLines: Int = M.captionLines, settles: Bool = false) -> Double {
        stage.height - D.topFromBottom - lift(stage, labelLines: labelLines, captionLines: captionLines, settles: settles)
    }

    /// A low compact stage has no room for the two hints one above the other: side by side there.
    static func hintsInRow(_ stage: Stage) -> Bool { stage.compact && stage.height < 800 }

    /// The top edge of the dock's head (the name over the hints) on [stage] (Android `dockHeadTop`).
    static func headTop(_ stage: Stage, labelLines: Int = 1) -> Double {
        M.dockHeadTop(tilesTop: tilesTop(stage, labelLines: labelLines), hintsInRow: hintsInRow(stage))
    }

    /// The lines the labels of this dock's tiles take, with either name of the DELOS Pearl tile (Android `rememberDockLabelLines`).
    private var labelLines: Int { DockLabels.lines(tiles, variant: controller.menuVariant, leavingQuits: controller.leavingQuits, stage: stage) }
    private var labelHeight: Double { stage.textStagePx(D.labelSize) * M.labelLineHeight * Double(labelLines) }
    /// The caption's top edge below the tiles' top edge (below the label's lines, its gap and 8).
    private var captionTop: Double { D.tile + D.labelGap + labelHeight + M.captionGap + 8 }
    private var captionLines: Int { duo?.captionLines(stage) ?? M.captionLines }
    private var lift: Double { Self.lift(stage, labelLines: labelLines, captionLines: duo?.captionReserve(stage) ?? M.captionLines, settles: clamshell) }
    private var top: Double { stage.height - D.topFromBottom - lift }
    private var clamshell: Bool { duo?.clamshell == true }

    private var geometry: DockGeometry { DockGeometry(count: tiles.count, width: stage.width) }

    /// The Screenshot button at rest, above the last tile ([StreamMenuLayout.screenshotButtonBox]).
    private var cameraRest: StageBox {
        clamshell ? StreamDuoStrip.camera(stage) : M.screenshotButtonBox(geometry, tilesTop: top, width: M.cameraWidth)
    }

    /// Whether the Screenshot button shows (Android `StreamMenuRoot`, owner 2026-12-05): it fades and shrinks away while it
    /// would touch the open card and its caret, the name and hints, the focused tile's ring or the statistics over the
    /// menu, and while the picker is up. iPhone, iPad and the Mac have the button; Apple TV cannot save a picture (no
    /// writable Photos library or Pictures folder), so it has none, as Android hides what a device cannot do.
    private var cameraShows: Bool {
        #if os(iOS) || os(macOS)
        guard !controller.inputOnly, controller.picker == nil, tourContent == nil else { return false }
        // Beside the clamshell's statistics nothing of the menu comes near it
        if clamshell { return true }
        let shift = popOpen ? M.dockShift : 0
        var others: [StageBox] = []
        if !headHidden(geometry) {
            let head = M.dockHeadTop(tilesTop: top, hintsInRow: Self.hintsInRow(stage)) - hoursHeight
            let box = M.dockHeadBox(geometry, tilesTop: top, headTop: head, headWidth: headWidth, shift: shift)
            if duo == nil {
                others.append(box)
            } else {
                // A narrow part of iPhone Duo's window: the button stands under the name, beside the hints
                let nameEnd = box.top + hoursHeight + M.titleSize * M.titleLineHeight
                others.append(StageBox(left: box.left, top: box.top, right: box.right, bottom: nameEnd))
                others.append(StageBox(left: box.left, top: nameEnd, right: box.left + hintsWidth, bottom: box.bottom))
            }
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
        ZStack(alignment: .topLeading) {
            // The time alone follows the display's frames; what moves reads it (``DockClock``)
            TimelineView(.animation(paused: !animating || !open && !clock.leaves)) { timeline in
                Color.clear.onChange(of: timeline.date, initial: true) { _, now in if animating { clock.show(now) } }
            }
            .frame(width: 0, height: 0)
            .allowsHitTesting(false)
            .accessibilityHidden(true)
            ZStack(alignment: .topLeading) {
                // Over a picture that stays sharp (the clamshell) only the flash is needed
                if !clamshell, !controller.screenshot.overStream { ScreenshotEffect(controller: controller).streamWindow(duo?.shot, of: duo) }
                backdrop.streamWindow(duo?.dims, of: duo)
                // Of the whole window in every pose, so a change of the pose shows no edge of it
                scrim.streamWindow(duo?.duo.window, of: duo)
                // The clamshell's page stands over the tiles, which make way for it
                dock(cameraShows: cameraShows)
                    .opacity(clamshell && popOpen ? 0 : 1)
                    .animation(.timingCurve(0.25, 0.1, 0.25, 1, duration: Motion.fade / 1000), value: popOpen)
                    .allowsHitTesting(!(clamshell && popOpen))
                #if os(iOS) || os(macOS)
                if built(StreamMenuParts.caption(tiles: count)) { camera(shows: cameraShows) }
                #endif
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .disabled(!open)
            StreamPopoverHost(
                controller: controller, anchorX: anchorX, bottom: stage.height - M.popoverBottom - M.caretHeight - lift,
                maxHeight: M.maxHeight(stageHeight: stage.height, lift: lift, top: stage.safe.top, margin: M.popoverMargin(stage)),
                room: pageRoom, tileMiddle: top + D.tile / 2)
                .disabled(!open)
            if let parts, !open { PopoverAhead(parts: parts, controller: controller) }
            // The popup of a choice or slider row (touch, issue #92), over the dock and the card
            if open, let picker = controller.picker, let row = pickerRow(picker.id) {
                RowPopover(
                    row: row, kind: picker.kind, focus: picker.focus,
                    anchor: (controller.menu.rowFrames[picker.id] ?? .zero).offsetBy(dx: -(duo?.menu.minX ?? 0), dy: -(duo?.menu.minY ?? 0)),
                    slider: picker.slider,
                    onPick: { index in
                        controller.setRow(picker.id, index)
                        controller.closePicker()
                    },
                    onClose: { controller.closePicker() })
            }
            if !controller.screenshot.overStream { ScreenshotEffect(controller: controller, burst: true).streamWindow(duo?.shot, of: duo) }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .overlayPreferenceValue(HintLiftKey.self) { lifts in
            // In the clamshell the hint has the statistics' place, over the tiles and between the round buttons. On iPhone Duo the menu has a part
            // of the window and the dim all of it, which stays while the hint goes to another place
            ZStack {
                if duo != nil, tourContent != nil {
                    HintLiftLayer(dim: HintSize.dim, lift: clamshell ? lifts[HintLiftSlot(.streamMenu)] : nil)
                        .streamWindow(duo?.dims, of: duo)
                        .transition(.opacity.animation(Motion.out(Motion.fade)))
                }
                FirstUseHintLayer(kind: .streamMenu, content: tourContent, place: clamshell ? .center() : .above, lifts: clamshell ? [:] : lifts,
                                  header: .edge, footer: .edge, dim: duo == nil ? HintSize.dim : 0,
                                  onChip: tourChip) { controller.firstUse.tourMove(.end, focus: focus) }
                    .streamPart(clamshell ? tourRoom : nil, of: duo)
                    .modifier(DuoReturns(to: clamshell))
            }
        }
        .coordinateSpace(name: Self.space)
        .environment(\.modalFocus, controller.picker?.focus ?? (popOpen ? controller.menu.focus : nil))
        .onAppear { if open { enter() } }
        .onChange(of: [popOpen, labelsHidden], initial: true) { dims.take(on: popOpen, labels: labelsHidden) }
        .task(id: open && live) {
            guard open, live, controller.menu.page == .main else { return }
            controller.firstUse.beginTour(tiles: tiles, focus: focus)
        }
        .onChange(of: stays && !controller.menuOpen, initial: true) { _, now in
            if now || controller.menuOpen { stood = now }
        }
        // The menu that stays gets the input: the focus starts at Resume, or where the finger that opened it was
        .onChange(of: controller.menuOpen) { _, now in
            if stays, now, !openedByTile { enter() }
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
            guard open else {
                // Gone; one that stays there unseen stands still
                guard clock.leaves, (try? await Task.sleep(for: .milliseconds(D.closeTotal(count: count)))) != nil else { return }
                animating = false
                return
            }
            try? await Task.sleep(for: .milliseconds(Int(D.enterTotal(count: count)) + 50))
            guard !Task.isCancelled else { return }
            // Whole, also when the last frame came early
            clock.show(.now)
            animating = false
        }
        .onChange(of: open) { _, now in
            if now {
                clock.open()
                animating = true
                enter()
            } else {
                clock.close()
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

    /// The menu's first focus: the tour may have begun already, then its tile keeps it.
    private func enter() { focus.focus(controller.firstUse.entry(Self.resumeID)) }

    #if os(iOS) || os(macOS)
    /// The Screenshot button (Android `StreamCamera`, owner 2026-12-05): just above the tile row, its right edge on the last
    /// tile's, sinking with the dock; it pops in and out on the popover's spring around its bottom-right corner as it shows
    /// and hides ([shows]), and enters and leaves with the dock's head.
    private func camera(shows: Bool) -> some View {
        let rest = cameraRest
        let sink = popOpen && !clamshell ? M.dockShift : 0
        return StreamCamera(focus: focus, screenshot: controller.screenshot, returnID: cameraReturnID, live: live, round: clamshell,
                            origin: duo.map { CGPoint(x: $0.menu.minX - $0.shot.minX, y: $0.menu.minY - $0.shot.minY) } ?? .zero) { shoot() }
        .fixedSize()
        .scaleEffect(shows || reducedMotion ? 1 : M.hiddenScale, anchor: .bottomTrailing)
        .opacity(shows ? 1 : 0)
        .animation(reducedMotion ? nil : shows ? Motion.spring(Motion.popIn) : Motion.out(Motion.exit), value: shows)
        .frame(width: stage.px(rest.right), alignment: .trailing)
        .offset(y: stage.px(rest.top + sink))
        .animation(reducedMotion ? nil : Motion.out(M.dockSink), value: popOpen)
        .modifier(DockPartMotion(clock: clock, delay: 60, rise: 24))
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

    /// `#grad`: the soft ramp under the dock; with the extra scrim while a popover is open (`#scrim`, ``scrim``) nothing else dims the
    /// stream; a tap beside the tiles closes the popover and never resumes.
    private var backdrop: some View {
        let rise = M.gradientRise(stageHeight: stage.height, tilesTop: top)
        return ZStack {
            Color.clear
            // The clamshell's half has its own dark ground
            if !clamshell {
                shade([(0, 0), (0.34 - rise, 0), (0.48 - rise, 0.22), (0.66 - rise, 0.55), (0.84 - rise, 0.80), (1, 0.90)])
                    .opacity(bright ? 0 : 1)
                // On a page that changes the picture itself only the ground of the tiles and their labels keeps a shade
                shade([(0, 0), (0.70 - rise, 0), (0.84 - rise, 0.50), (1, 0.85)])
                    .opacity(bright ? 1 : 0)
            }
        }
        .animation(.timingCurve(0.25, 0.1, 0.25, 1, duration: D.gradientIn / 1000), value: bright)
        .modifier(DockBackdropFade(clock: clock))
        .ignoresSafeArea()
        .contentShape(Rectangle())
        .onTapGesture {
            guard controller.menuOpen else { return }
            controller.tapOutside()
        }
    }

    /// The open page changes the picture itself (``MenuPage/showsVideoSharp``): it shows in its own brightness (owner, 2027-01-01).
    private var bright: Bool { popOpen && controller.menu.page.showsVideoSharp }

    private func shade(_ stops: [(Double, Double)]) -> some View {
        LinearGradient(stops: stops.map { .init(color: Self.ink.opacity($0.1).color, location: $0.0) }, startPoint: .top, endPoint: .bottom)
            .padding(.horizontal, -turnReach)
            .overlay(alignment: .bottom) {
                Self.ink.opacity(stops.last?.1 ?? 0).color.padding(.horizontal, -turnReach).frame(height: turnReach).offset(y: turnReach)
            }
    }

    /// How far the shades go on past iPhone Duo's window: while the outer display turns, the system shows what lies beside it.
    private var turnReach: CGFloat { duo.map { max($0.duo.window.width, $0.duo.window.height) } ?? 0 }

    private static let ink = RGBA(red: 4 / 255, green: 6 / 255, blue: 14 / 255)

    /// The extra scrim under an open page; none in the clamshell, whose page has a dark ground of its own, nor on a page that changes the picture.
    private var scrim: some View {
        let shows = popOpen && !clamshell && !bright
        return Self.ink.opacity(M.scrimPopover).color
            .padding(-turnReach)
            .opacity(shows ? 1 : 0)
            .animation(.timingCurve(0.25, 0.1, 0.25, 1, duration: Motion.fade / 1000), value: shows)
            .modifier(DockBackdropFade(clock: clock))
            .ignoresSafeArea()
            .allowsHitTesting(false)
    }

    /// Where a page stands in the clamshell, stage pixels: under the strip with the statistics and the round buttons, over the tiles; nil in
    /// every other pose, where it stands over its tile as on other devices.
    private var pageRoom: CGRect? {
        guard clamshell else { return nil }
        let top = max(strip?.rect.maxY ?? 0, cameraRest.bottom) + FocusSpacing.air
        return CGRect(x: Duo.margin, y: top, width: stage.width - 2 * Duo.margin, height: stage.height - stage.safe.bottom - FocusSpacing.air - top)
    }

    /// The part of the clamshell's half a hint of the menu's tour has, points: its card keeps 24 stage px from the round buttons, the fold's side
    /// and the lifted tile's ring, where a hint over a whole screen keeps larger distances.
    private var tourRoom: CGRect {
        let air = FocusSpacing.air
        let x = Duo.margin + StreamMenuButton.size + air - HintSize.side, y = StreamMenuButton.top - ScreenInsets.gapTop
        let bottom = top - (D.ring - D.tile) / 2 - air + ScreenInsets.gapBottom
        return CGRect(x: stage.px(x), y: stage.px(y), width: stage.px(stage.width - 2 * x), height: stage.px(bottom - y))
    }

    private func shoot() {
        controller.screenshot.capture(feedback: layers?.feedback) {
            toasts?.show(L("stream_screenshot_failed"), icon: Symbols.error, kind: .error)
        }
    }

    // MARK: Dock

    /// The hours of a cloud game's plan, over its name.
    @ViewBuilder private var hours: some View {
        #if DELOS_XBOX_CLOUD
        if let hours = controller.cloudHours { StreamHours(hours: hours).id(ObjectIdentifier(hours)) }
        #endif
    }

    /// What they take of the head.
    private var hoursHeight: Double {
        #if DELOS_XBOX_CLOUD
        controller.cloudHours?.time == nil ? 0 : StreamHoursLayout.ring + StreamHoursLayout.overName
        #else
        0
        #endif
    }

    private func dock(cameraShows: Bool) -> some View {
        let geometry = geometry
        let sink = popOpen && !clamshell ? M.dockShift : 0
        let captionWidth = duo == nil ? M.captionWidth : min(M.captionWidth, stage.width - 2 * Compact.margin)
        let tiles = tiles.count
        return ZStack(alignment: .topLeading) {
            tilesRow(geometry: geometry, cameraShows: cameraShows)
            if built(StreamMenuParts.head(tiles: tiles)) { DockHead(title: controller.appName, hours: hours, clock: clock, hidden: headHidden(geometry) || strip?.grid != nil, hintsHidden: !live,
                     onWidth: { headWidth = $0 }, onHintsWidth: { hintsWidth = $0 })
                .modifier(DuoReturns(to: clamshell))
                .offset(x: stage.px(geometry.tilesLeft)) }
            if built(StreamMenuParts.caption(tiles: tiles)) { DockCaption(text: caption, popOpen: popOpen || !live || focus.focused == AnyHashable(StreamScreenshot.focusID), clock: clock)
                .frame(width: stage.px(captionWidth), height: stage.px(M.captionHeight(captionLines)), alignment: .top)
                // With another width its lines break anew
                // The clamshell's rises closer to the tiles: on the way it would cross their names
                .modifier(DuoReturns(to: [captionWidth, clamshell ? 1 : 0]))
                .offset(x: stage.px((stage.width - captionWidth) / 2), y: stage.px(captionTop)) }
        }
        .frame(width: stage.px(stage.width), alignment: .topLeading)
        .offset(y: stage.px(top + sink))
        .animation(reducedMotion ? nil : Motion.out(M.dockSink), value: popOpen)
    }

    /// A compact stage's open card, and any over an input-only stream's short row, lies over the game's name and the hints: they fade out
    /// while it does (StreamMenuRoot.kt `headHidden`).
    private func headHidden(_ geometry: DockGeometry) -> Bool {
        guard stage.compact || controller.inputOnly, popOpen else { return false }
        let margin = M.popoverMargin(stage) + max(stage.safe.leading, stage.safe.trailing)
        let width = M.popoverWidth(controller.menu.shownPage, stageWidth: stage.width, margin: margin)
        let left = M.popoverLeft(anchorX: anchorX, width: width, stageWidth: stage.width, margin: margin)
        // The head is at most the title's width (the hints are narrower); over a short row it is known how wide it is
        let headRight = geometry.tilesLeft + (stage.compact ? min(M.titleMaxWidth, stage.width - 2 * DockGeometry.scrollSide) : headWidth)
        return StreamMenuLayout.headCovered(cardLeft: left, cardRight: left + width, headLeft: geometry.tilesLeft, headRight: headRight)
    }

    /// The help of the tile that has the focus (the one that opened the page while the popover is open).
    private var caption: String {
        if let help = controller.menuVariant.help(BarItem(id: focus.focused), leavingQuits: controller.leavingQuits) { return help }
        return StreamMenuText.caption(BarItem(id: focus.focused) ?? tiles.first ?? .resume, upscaler: controller.upscaler, capabilities: controller.capabilities)
    }

    private func tilesRow(geometry: DockGeometry, cameraShows: Bool) -> some View {
        let focusedIndex = tiles.firstIndex { focus.focused == AnyHashable($0.id) }
        let row = ZStack(alignment: .topLeading) {
            DockRing(index: focusedIndex ?? 0, clock: clock, count: tiles.count)
                .opacity(focus.focused == AnyHashable(StreamScreenshot.focusID) || !live ? 0 : 1)
                .animation(.easeOut(duration: Motion.fade / 1000), value: live)
            // One line where the neighbours' labels leave room; else two, at the width the row's fit gave it (DockLabels)
            let fits = DockLabels.fits(tiles.map { spec($0).label }, stage: stage)
            ZStack(alignment: .topLeading) {
                ForEach(Array(tiles.enumerated()), id: \.element) { index, item in
                    if built(index) {
                        tile(item, index: index, cameraShows: cameraShows, labelFit: fits[index])
                            .offset(x: stage.px(D.tileLeft(index)))
                    }
                }
            }
            .backgroundPreferenceValue(DockTileStates.self, alignment: .topLeading) { states in
                if GlassDetail.grouped, built(StreamMenuParts.plates(tiles: tiles.count)) {
                    DockPlates(states: states, count: tiles.count, clock: clock, dims: dims)
                }
            }
        }
        .frame(width: stage.px(D.rowWidth(count: tiles.count)), height: stage.px(D.tile), alignment: .topLeading)
        if geometry.scrolls {
            // The tiles keep their size and the row scrolls sideways under the focus; the ring, glow, pills and labels have room,
            // and an edge fades where tiles go on behind it
            let room = 110.0
            return AnyView(
                FocusScroll(axis: .horizontal, fades: FadeEdges(DockGeometry.fade), dissolves: .parts) {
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

    /// Drawn again only when it changes: a step of the focus draws the tile it leaves and the one it comes to, not the row.
    private func tile(_ item: BarItem, index: Int, cameraShows: Bool, labelFit: DockLabelFit) -> some View {
        actions.activate = { activate($0) }
        actions.stands = { item, x in tileCenters[item] = x / stage.scale }
        let works = StreamMenuNavigation.tileWorks(opensPage: item.page != nil, popoverOpen: popOpen)
        return DockCell(item: item, index: index, tiles: tiles, spec: spec(item), labelFit: labelFit, dims: dims, live: live,
                        lifted: open && controller.firstUse.tourStep?.item == item, cameraShows: cameraShows, cue: works ? cue(item) : nil,
                        space: Self.space, focus: focus, clock: clock, actions: actions)
            .steady()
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
                                        variant: controller.menuVariant, leavingQuits: controller.leavingQuits, verdict: controller.gpuVerdict)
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
        case .quit: DockTile.Spec(icon: controller.menuVariant.isConsole && !controller.leavingQuits ? Symbols.darkMode : Symbols.powerSettingsNew,
                                         label: L(controller.menuVariant.quitKey(leavingQuits: controller.leavingQuits)))
        }
    }
}

/// What the dock's tiles do: the menu's own handlers of its latest drawing behind one reference, so a tile is drawn again only when it changes.
@MainActor private final class DockActions {
    var activate: (BarItem) -> Void = { _ in }
    var stands: (BarItem, Double) -> Void = { _, _ in }
}

/// A tile with its place in the dock's focus.
private struct DockCell: View, Equatable {
    let item: BarItem
    let index: Int
    let tiles: [BarItem]
    let spec: DockTile.Spec
    let labelFit: DockLabelFit
    let dims: DockDims
    let live: Bool
    let lifted: Bool
    let cameraShows: Bool
    let cue: Cue?
    let space: String
    let focus: FocusModel
    let clock: DockClock
    let actions: DockActions

    nonisolated static func == (a: Self, b: Self) -> Bool {
        a.item == b.item && a.index == b.index && a.tiles == b.tiles && a.spec == b.spec && a.labelFit == b.labelFit && a.dims === b.dims
            && a.live == b.live && a.lifted == b.lifted && a.cameraShows == b.cameraShows && a.cue == b.cue
            && a.focus === b.focus && a.clock === b.clock && a.actions === b.actions
    }

    private var moves: [FocusDirection: AnyHashable] {
        var moves: [FocusDirection: AnyHashable] = [:]
        // The dock wraps: Right on the last tile goes to the first, Left on the first to the last
        if tiles.count > 1 {
            if index == 0 { moves[.left] = AnyHashable(tiles[tiles.count - 1].id) }
            if index == tiles.count - 1 { moves[.right] = AnyHashable(tiles[0].id) }
        }
        #if os(iOS) || os(macOS)
        // Up goes to the Screenshot button while it shows
        if cameraShows { moves[.up] = AnyHashable(StreamScreenshot.focusID) }
        #endif
        return moves
    }

    var body: some View {
        let _ = BodyCount.note("dock-tile", of: focus)
        FocusItem(id: item.id, model: focus, moves: moves, clickCue: cue, action: { [actions, item] in actions.activate(item) }) { focused in
            // The tour lifts the tile it explains (Android StreamMenuBar.kt · TileCell).
            HintLift(.streamMenu, enabled: lifted, id: item.id) {
                DockTile(
                    spec: spec, labelFit: labelFit, focused: focused && live, index: index, count: tiles.count, clock: clock,
                    dims: dims, platesBehind: GlassDetail.grouped)
            }
        }
        .onGeometryChange(for: Double.self) { [space] in $0.frame(in: .named(space)).midX } action: { [actions, item] in actions.stands(item, $0) }
        // The menu that stays has nothing to resume while the game plays
        .opacity(live || item != .resume ? 1 : StreamMenuLayout.tileDimmed)
        .animation(.easeOut(duration: Motion.fade / 1000), value: live)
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
private struct DockHead<Hours: View>: View {
    let title: String
    let hours: Hours
    let clock: DockClock
    /// The popover lies over it (a compact stage): it fades out.
    var hidden = false
    /// The buttons are the game's (iPhone Duo's menu that stays): the name stands alone.
    var hintsHidden = false
    /// Reports the width of the name and the hints, stage pixels (Android `onWidth`).
    var onWidth: (Double) -> Void = { _ in }
    var onHintsWidth: (Double) -> Void = { _ in }
    @Environment(\.delosColors) private var colors
    @Environment(\.stage) private var stage
    @Environment(\.reducedMotion) private var reducedMotion

    private typealias D = StreamDockLayout
    private typealias M = StreamMenuLayout

    var body: some View {
        // A low compact stage has no room for the two hints one above the other: side by side there
        let inRow = stage.compact && stage.height < 800
        let hints = Group {
            DockHint(letter: "A", label: L("stream_menu_hint_select"))
            DockHint(letter: "B", label: L("stream_menu_hint_back"))
        }
        let block = VStack(alignment: .leading, spacing: stage.px(M.headGap)) {
            VStack(alignment: .leading, spacing: 0) {
                hours
                // Scrolls whenever it is wider than its room (StreamMenuBar.kt:271-278)
                MarqueeLabel(text: title, active: true)
                    .font(DelosFonts.unbounded(stage.px(M.titleSize)))
                    .foregroundStyle(colors.text.color)
                    .textShadow(color: .black.opacity(0.55), radius: stage.px(8), y: stage.px(2))
            }
            Group {
                if inRow {
                    HStack(spacing: stage.px(32)) { hints }
                } else {
                    VStack(alignment: .leading, spacing: stage.px(M.hintsGap)) { hints }
                }
            }
            .onGeometryChange(for: Double.self) { $0.size.width } action: { onHintsWidth($0 / stage.scale) }
            .opacity(hintsHidden ? 0 : 1)
            .animation(.easeOut(duration: Motion.fade / 1000), value: hintsHidden)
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
            .modifier(DockPartMotion(clock: clock, delay: 60, rise: 24, hidden: hidden,
                                     fade: DuoMotion.cuts ? nil : .timingCurve(0.25, 0.1, 0.25, 1, duration: Motion.fade / 1000)))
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

/// The soft shade under the dock's head: the gradient under the menu has only begun where the name and the hints stand, so over a
/// bright picture they had nothing dark behind them. An oval in the gradient's colour, even under the text and gone well outside it;
/// over a dark picture it is not seen. A plain gradient, no blur (`StreamMenuBar.kt · drawHeadShade`).
struct HeadShade: View {
    /// How far past what it lies under.
    var beside = StreamMenuLayout.headShadeX
    var above = StreamMenuLayout.headShadeY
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
            .padding(.horizontal, -stage.px(beside))
            .padding(.vertical, -stage.px(above))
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
    let clock: DockClock
    @Environment(\.delosColors) private var colors
    @Environment(\.stage) private var stage
    @Environment(\.reducedMotion) private var reducedMotion

    private typealias D = StreamDockLayout
    private typealias M = StreamMenuLayout

    var body: some View {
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
        .modifier(DockPartMotion(clock: clock, delay: 520, rise: 20, hidden: popOpen, fade: .timingCurve(0.25, 0.1, 0.25, 1, duration: Motion.fade / 1000)))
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
    struct Spec: Equatable {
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
    let clock: DockClock
    /// A popover is open: a tile without the focus dims, and a low compact stage's sunk dock has no room for the labels, which fade out.
    var dims = DockDims.none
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
        let shape = RoundedRectangle(cornerRadius: stage.px(D.tileRadius), style: .continuous)
        ZStack {
            lights(shape: shape, on: on)
                .frame(width: stage.px(D.tile), height: stage.px(D.tile))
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
                .edgeDissolvePart()
                .background {
                    if !platesBehind || liftCopy {
                        DockPlateBase(focused: focused)
                        GlassShape(shape, tint: colors.surface2)
                    }
                }
                .modifier(DockTileMotion(state: DockTileState(focused: focused, pressed: pressed), clock: clock, index: index, count: count))
                .modifier(DockTileFade(clock: clock, index: index, count: count, dims: dims, focused: focused))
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
                .edgeDissolvePart()
                // Centred on its lines' middle, the first line where a one-line label stands
                .offset(y: stage.px(D.tile / 2 + D.labelGap + 18
                    + (stage.textStagePx(D.labelSize) * Double(labelFit.lines) - D.labelSize) * M.labelLineHeight / 2))
                // Slides clear of the focused tile's ring on its growth's timing, ease-out (Android StreamMenuBar.kt `TileCell`)
                .labelSlide(focused, distance: D.labelFocusShift)
                .animation(.easeOut(duration: Motion.fade / 1000), value: focused)
                .modifier(DockLabelFade(clock: clock, index: index, dims: dims, focused: focused))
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
    let clock: DockClock
    let index: Int
    let count: Int
    @Environment(\.stage) private var stage
    @Environment(\.reducedMotion) private var reducedMotion

    func body(content: Content) -> some View {
        let entrance = clock.entrance(index, of: count, reduced: reducedMotion)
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
    let clock: DockClock
    let index: Int
    let count: Int
    let dims: DockDims
    let focused: Bool

    func body(content: Content) -> some View {
        let dimmed = dims.on && !focused
        content
            .opacity(clock.entrance(index, of: count, reduced: false).opacity * (dimmed ? StreamMenuLayout.tileDimmed : 1))
            .animation(.timingCurve(0.25, 0.1, 0.25, 1, duration: Motion.fade / 1000), value: dimmed)
    }
}

/// A tile's label comes after it and leaves with the dock.
private struct DockLabelFade: ViewModifier {
    let clock: DockClock
    let index: Int
    let dims: DockDims
    let focused: Bool

    func body(content: Content) -> some View {
        let hidden = dims.labels, dimmed = dims.on && !focused
        let came = Motion.progress(clock.t, delay: StreamDockLayout.labelDelay(index), duration: StreamDockLayout.labelDuration, Motion.ease)
        content
            .opacity(came * clock.staying * (hidden ? 0 : dimmed ? StreamMenuLayout.labelDimmed : 1))
            .animation(.timingCurve(0.25, 0.1, 0.25, 1, duration: Motion.fade / 1000), value: dimmed)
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
    let count: Int
    let clock: DockClock
    /// A page is open: every tile but the focused one is dimmed.
    let dims: DockDims
    @Environment(\.delosColors) private var colors
    @Environment(\.stage) private var stage
    @Environment(\.reducedMotion) private var reducedMotion

    private typealias D = StreamDockLayout
    /// How far above and below the row a tile comes from.
    private static let reach = 110.0

    var body: some View {
        ZStack(alignment: .topLeading) {
            plates { index, state in DockPlateBase(focused: state.focused).modifier(fade(index, state)) }
            glass
        }
        .frame(width: stage.px(D.rowWidth(count: count)), height: stage.px(D.tile), alignment: .topLeading)
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }

    private var glass: some View {
        let shape = RoundedRectangle(cornerRadius: stage.px(D.tileRadius), style: .continuous)
        return GlassGroup { plates { _, _ in GlassShape(shape, tint: colors.surface2) } }
            .mask(alignment: .topLeading) {
                // A column for each tile, wide enough for its lift and tall enough for its way in and out
                ZStack(alignment: .topLeading) {
                    ForEach(0..<count, id: \.self) { index in
                        Rectangle()
                            .frame(width: stage.px(D.tile + D.gap), height: stage.px(D.tile + 2 * Self.reach))
                            .modifier(fade(index, states[index] ?? DockTileState()))
                            .offset(x: stage.px(D.tileLeft(index) - D.gap / 2), y: -stage.px(Self.reach))
                    }
                }
            }
    }

    private func fade(_ index: Int, _ state: DockTileState) -> DockTileFade {
        DockTileFade(clock: clock, index: index, count: count, dims: dims, focused: state.focused)
    }

    private func plates<Plate: View>(@ViewBuilder _ plate: @escaping (Int, DockTileState) -> Plate) -> some View {
        ZStack(alignment: .topLeading) {
            ForEach(0..<count, id: \.self) { index in
                let state = states[index] ?? DockTileState()
                plate(index, state)
                    .frame(width: stage.px(D.tile), height: stage.px(D.tile))
                    .modifier(DockTileMotion(state: state, clock: clock, index: index, count: count))
                    .pressLook(state.pressed)
                    .offset(x: stage.px(D.tileLeft(index)))
            }
        }
    }
}

/// A glow of the dock's ring as one still picture: inside it along its edge, [line] wide, or (nil) around it. Lengths in stage pixels. A picture and
/// not a `drawingGroup`, which is drawn anew with each step of its opacity.
private struct DockRingGlow: View, Equatable {
    struct Look: Hashable {
        let line: Double?
        let blur: Double
        let color: RGBA
        let unit: CGFloat
        /// How far the picture goes beyond the ring.
        var room: CGFloat { line == nil ? 3 * blur * unit : 0 }
    }

    let look: Look
    @Environment(\.displayScale) private var scale
    private static var pictures: [Look: CGImage] = [:]

    init(line: Double?, blur: Double, color: RGBA, unit: CGFloat) { look = Look(line: line, blur: blur, color: color, unit: unit) }

    nonisolated static func == (a: Self, b: Self) -> Bool { a.look == b.look }

    var body: some View {
        if let picture = picture {
            Image(decorative: picture, scale: 1).resizable()
                .padding(-look.room)
                .allowsHitTesting(false)
        }
    }

    private var picture: CGImage? {
        if let known = Self.pictures[look] { return known }
        let renderer = ImageRenderer(content: drawing.frame(width: StreamDockLayout.ring * look.unit, height: StreamDockLayout.ring * look.unit).padding(look.room))
        // Nothing of it is sharp but the inner glow's edge, which lies on the ring
        renderer.scale = look.line == nil ? 1 : scale
        guard let picture = renderer.cgImage else { return nil }
        // The looks of one menu; another theme or size begins anew
        if Self.pictures.count >= 8 { Self.pictures = [:] }
        Self.pictures[look] = picture
        return picture
    }

    @ViewBuilder private var drawing: some View {
        let shape = RoundedRectangle(cornerRadius: StreamDockLayout.ringRadius * look.unit, style: .continuous)
        if let line = look.line {
            let edge = shape.inset(by: StreamDockLayout.ringWidth * look.unit)
            edge.stroke(look.color.color, lineWidth: line * look.unit).blur(radius: look.blur * look.unit).clipShape(edge)
        } else {
            shape.fill(look.color.color).blur(radius: look.blur * look.unit)
        }
    }
}

/// The ring shares its tile's entrance: its scale and fade about itself, or, once it is in its place, its rise.
private struct DockRingEntrance: ViewModifier {
    let clock: DockClock
    let index: Int
    let count: Int
    var rises = false
    @Environment(\.stage) private var stage
    @Environment(\.reducedMotion) private var reducedMotion

    func body(content: Content) -> some View {
        let entrance = clock.entrance(index, of: count, reduced: reducedMotion)
        content
            .scaleEffect(rises ? 1 : entrance.scale)
            .opacity(rises ? 1 : entrance.opacity)
            .offset(y: rises ? stage.px(entrance.rise) : 0)
    }
}

/// The dock's one ring: a gold 186 box that glides to the focused tile (560 ms, overshooting) and breathes (2.6 s),
/// behind the tiles; in the light look the ring alone, still (its glows would be blurred again at every frame over the video).
/// It shares the focused tile's entrance, including its delay, opacity, scale and rise.
private struct DockRing: View {
    let index: Int
    let clock: DockClock
    let count: Int
    @Environment(\.delosColors) private var colors
    @Environment(\.stage) private var stage
    @Environment(\.reducedMotion) private var reducedMotion
    @Unseen private var unseen

    private typealias D = StreamDockLayout
    private static let breathing = CubicBezier(0.42, 0, 0.58, 1)

    var body: some View {
        let breathes = LightLook.loops(reduced: reducedMotion)
        TimelineView(.ambient(paused: !breathes || unseen)) { timeline in
            let phase = (timeline.date.timeIntervalSinceReferenceDate * 1000).truncatingRemainder(dividingBy: D.breathe) / D.breathe
            let b = breathes ? Self.breathing(phase < 0.5 ? phase * 2 : 2 - phase * 2) : 0
            ring(breath: b)
        }
        .modifier(DockRingEntrance(clock: clock, index: index, count: count))
        .frame(width: stage.px(D.ring), height: stage.px(D.ring))
        .animation(reducedMotion ? nil : .timingCurve(0.3, 1.22, 0.42, 1, duration: D.ringGlide / 1000)) { content in
            content.offset(x: stage.px(D.ringLeft(index)), y: stage.px((D.tile - D.ring) / 2))
        }
        .modifier(DockRingEntrance(clock: clock, index: index, count: count, rises: true))
        .allowsHitTesting(false)
    }

    /// Its glows breathe between two still pictures of each, drawn once (``DockRingGlow``): a blur of another radius at every step was drawn anew all
    /// the time the menu was open.
    private func ring(breath b: Double) -> some View {
        let shape = RoundedRectangle(cornerRadius: stage.px(D.ringRadius), style: .continuous)
        return shape.strokeBorder(colors.accent.color, lineWidth: stage.px(D.ringWidth))
            .overlay {
                // inset 0 0 30px −4px, breathing to 36px −2px
                if !LightLook.on {
                    DockRingGlow(line: 14, blur: 12, color: colors.accent.opacity(0.22), unit: stage.px(1)).steady().opacity(1 - b)
                    DockRingGlow(line: 18, blur: 15, color: colors.accent.opacity(0.22), unit: stage.px(1)).steady().opacity(b)
                }
            }
            // 0 0 44px 4px glow, breathing to 62px 8px
            .background {
                if !LightLook.on {
                    DockRingGlow(line: nil, blur: 22, color: colors.glow, unit: stage.px(1)).steady().opacity(0.55 * (1 - b))
                    DockRingGlow(line: nil, blur: 31, color: colors.glow, unit: stage.px(1)).steady().opacity(0.7 * b)
                }
            }
    }
}
