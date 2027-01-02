import SwiftUI

/// Where the popover of a page sits, stage pixels: the card's left edge, its width, the caret's center from the left edge
/// and the card's height (the caret excluded).
struct PopoverPlacement: Equatable {
    var left: Double
    var width: Double
    var caretX: Double
    var height: Double

    /// The card of [page] with [content] above the tile at [anchorX], between the margins, as tall as its rows and help need
    /// up to [maxHeight] (the Screenshot button keeps clear of it too, ``screenshotButtonShows(_:others:)``).
    /// [centred]: it points at no tile and stands in the middle.
    static func of(page: MenuPage, content: StreamMenuContent, anchorX: Double, stage: Stage, maxHeight: Double, centred: Bool = false) -> PopoverPlacement {
        typealias M = StreamMenuLayout
        let margin = M.popoverMargin(stage) + max(stage.safe.leading, stage.safe.trailing)
        let width = M.popoverWidth(page, stageWidth: stage.width, margin: margin)
        let left = centred ? (stage.width - width) / 2 : M.popoverLeft(anchorX: anchorX, width: width, stageWidth: stage.width, margin: margin)
        let rows: Int, inset: Int
        switch content {
        case .rows(let list):
            inset = list.filter { MenuRowID.inInset($0.id) }.count
            rows = list.count - inset
        case .pills: rows = 1; inset = 0
        }
        let height = min(M.naturalHeight(rows: rows, insetRows: inset, helpSize: stage.textStagePx(M.helpSize)), maxHeight)
        return PopoverPlacement(left: left, width: width, caretX: M.caretCenter(anchorX: anchorX, left: left, width: width), height: height)
    }
}

/// The popover of the stream menu (`StreamMenuPopover` of DELOS for Android): a frosted card above the tile that opened it
/// with a caret pointing down at that tile. It grows from 0.86 around the caret's tip while its glass fades in, shrinks
/// back into it, and slides and resizes when another tile's page replaces the page shown.
struct StreamPopoverHost: View {
    let controller: StreamController
    /// The center of the tile that opened the page, stage pixels.
    let anchorX: Double
    /// The card's bottom edge (the caret excluded), stage pixels from the stage's top.
    let bottom: Double
    /// The tallest the card may be.
    let maxHeight: Double
    /// Where the card stands over the tiles instead of above its own (iPhone Duo's clamshell), stage pixels, and the middle of their row.
    var room: CGRect?
    var tileMiddle = 0.0
    @Environment(\.reducedMotion) private var reducedMotion
    /// The popover is mounted from its opening until it has animated out.
    @State private var present = false

    var body: some View {
        let menu = controller.menu
        ZStack(alignment: .topLeading) {
            if present {
                StreamPopover(controller: controller, anchorX: anchorX, bottom: bottom, maxHeight: maxHeight, room: room, tileMiddle: tileMiddle, leaving: !menu.isOpen)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .task(id: menu.isOpen) {
            if menu.isOpen {
                present = true
            } else if present {
                do {
                    try await Task.sleep(for: .milliseconds(Int(Motion.exit) + 30))
                } catch { return }
                guard !Task.isCancelled, !menu.isOpen else { return }
                present = false
            }
        }
    }
}

/// A page's card and rows while nobody sees them (``StreamMenuKeeper``).
struct PopoverAhead: View {
    let parts: StreamMenuParts
    let controller: StreamController
    @Environment(\.stage) private var stage

    var body: some View {
        if parts.page {
            let content = controller.menuContent(.overlay)
            let place = PopoverPlacement.of(page: .overlay, content: content, anchorX: stage.width / 2, stage: stage, maxHeight: stage.height)
            ZStack(alignment: .topLeading) {
                PopoverGlass(shape: StreamCardShape(caretX: stage.px(place.caretX), unit: stage.px(1)))
                PopoverContent(controller: controller, page: .overlay, content: content, height: place.height)
            }
            .frame(width: stage.px(place.width), height: stage.px(place.height + StreamMenuLayout.caretHeight), alignment: .topLeading)
        }
    }
}

private struct StreamPopover: View {
    let controller: StreamController
    let anchorX: Double
    let bottom: Double
    let maxHeight: Double
    let room: CGRect?
    let tileMiddle: Double
    let leaving: Bool
    @Environment(\.delosColors) private var colors
    @Environment(\.stage) private var stage
    @Environment(\.reducedMotion) private var reducedMotion
    @Environment(\.streamDuo) private var duo
    @State private var appeared = false
    /// The inset group's rows the card last had (``insetRows``), to tell the render where they change.
    @State private var lastInsetRows: Int?

    private typealias M = StreamMenuLayout

    /// x, width, caret and height follow their targets with a slightly under-damped spring (the prototype's `stepGeo`).
    private static let follow = Animation.spring(Spring(mass: 1, stiffness: 190, damping: 2 * 0.8 * (190.0).squareRoot()))

    var body: some View {
        let menu = controller.menu
        let page = menu.shownPage
        let content = controller.menuContent(page)
        // DELOS Pearl's rows that animate out stay drawn, outside the focus's reach (``StreamMenuContent/leftBehind``)
        let _ = menu.focus.setUnreachable(content.leftBehind)
        let place = PopoverPlacement.of(page: page, content: content, anchorX: anchorX, stage: stage, maxHeight: room.map { Double($0.height) } ?? maxHeight,
                                        centred: room != nil)
        let bottom = room.map { Double($0.maxY) } ?? bottom
        // Over its tile the card has no caret: it grows out of it
        let shape = StreamCardShape(caretX: stage.px(place.caretX), unit: stage.px(1), caret: room == nil)
        let below = room == nil ? M.caretHeight / 2 : tileMiddle - bottom
        let tip = UnitPoint(x: place.caretX / place.width, y: (place.height + below) / (place.height + M.caretHeight))
        let visible = appeared && !leaving
        // While the inset group opens or closes (DELOS Pearl's rows with Mode) the card's height follows it on the geometry spring,
        // closing as late as the group, so its top edge carries the header and the rows above as one block and the help stays put
        // (StreamMenuRoot.kt:348-361 `upscalerCardHeight`)
        let insetRows = Self.insetRows(content)
        let insetMoves = lastInsetRows != nil && lastInsetRows != insetRows && !reducedMotion
        // With iPhone Duo's pose the card goes along with its tile
        let turns = DuoMotion.rebuilds
        let follow: Animation? = (menu.morph || turns) && !reducedMotion ? Self.follow
            : insetMoves ? Self.follow.delay(insetRows == 0 ? Motion.insetCloseDelay / 1000 : 0) : nil
        ZStack(alignment: .topLeading) {
            glass(shape)
            PopoverContent(controller: controller, page: page, content: content, height: place.height)
                .id(menu.session)
                .transition(.asymmetric(
                    insertion: .opacity.animation(.easeOut(duration: 0.4).delay(0.15)),
                    removal: .opacity.combined(with: .offset(y: reducedMotion ? 0 : -stage.px(10))).animation(.easeIn(duration: 0.14))))
        }
        .frame(width: stage.px(place.width), height: stage.px(place.height + M.caretHeight), alignment: .topLeading)
        .environment(\.narrowPopover, duo != nil && place.width < 800)
        .contentShape(shape)
        // A tap on the card (between the rows) stays on it; a tap beside it reaches the backdrop and closes the popover
        .onTapGesture {}
        .animation(follow, value: place)
        .scaleEffect(visible || reducedMotion ? 1 : M.hiddenScale, anchor: tip)
        .animation(visible ? Motion.spring(Motion.popIn) : Motion.out(Motion.exit), value: visible)
        .opacity(visible ? 1 : 0)
        .animation(.timingCurve(0.25, 0.1, 0.25, 1, duration: (visible ? Motion.cardFadeIn : Motion.exit) / 1000), value: visible)
        .offset(x: stage.px(place.left), y: stage.px(bottom - place.height))
        .animation(follow, value: place)
        .onAppear { appeared = true; lastInsetRows = insetRows }
        .onChange(of: insetRows) { _, rows in lastInsetRows = rows }
    }

    private static func insetRows(_ content: StreamMenuContent) -> Int {
        guard case .rows(let rows) = content else { return 0 }
        return rows.filter { MenuRowID.inInset($0.id) }.count
    }

    private func glass(_ shape: StreamCardShape) -> some View {
        PopoverGlass(shape: shape)
    }
}

private extension EnvironmentValues {
    /// The card stands on a narrow part of iPhone Duo's window: its sliders are shorter, so the labels keep their room.
    @Entry var narrowPopover = false
}

/// The card and its caret as ONE outline (the prototype's `cardPath`, `caretCardPath` of DELOS for Android): a rounded
/// rectangle with the shared ``CardCaret`` on its bottom edge, centered at [caretX] (``CaretCardGlass`` cuts its glass to it). The
/// rect holds the caret in its last ``CardCaret/depth`` stage pixels.
struct StreamCardShape: CaretCard {
    var caretX: CGFloat
    /// Points per stage pixel.
    let unit: CGFloat
    /// Without it the card is a plain rounded rectangle.
    var caret = true

    var animatableData: CGFloat {
        get { caretX }
        set { caretX = newValue }
    }

    func path(in rect: CGRect) -> Path {
        let card = CGRect(x: 0, y: 0, width: rect.width, height: max(rect.height - CardCaret.depth * unit, 0))
        return CardCaret.outline(card: card, radius: StreamMenuLayout.popoverRadius * unit, side: caret ? .bottom : .none, center: caretX, unit: unit)
    }
}

/// The page inside the card: the header (the back circle and the title), the rows in a scroller that fades at its edges when
/// it scrolls, and under them the help of the focused row in a box of two lines (three from scale 1.15).
private struct PopoverContent: View {
    let controller: StreamController
    let page: MenuPage
    let content: StreamMenuContent
    /// The card's height, caret excluded.
    let height: Double
    @Environment(\.delosColors) private var colors
    @Environment(\.stage) private var stage
    @Environment(\.reducedMotion) private var reducedMotion
    @Environment(\.streamDuo) private var duo
    @Namespace private var plate
    @Environment(Layers.self) private var layers: Layers?
    /// The inset group's rows while it closes: drawn until it has closed, outside the focus's reach (``StreamMenuContent/leftBehind``).
    @State private var closingInset: [StreamMenuRow] = []
    /// The inset group is open; it follows its rows one render later, so rows that arrive start hidden and rise in.
    @State private var insetOpen: Bool?
    /// The rows after the first come one in a frame, behind the page's fade.
    @State private var pace = PopoverPace()

    private typealias M = StreamMenuLayout

    var body: some View {
        let menu = controller.menu
        let helpHeight = M.helpHeight(stage.textStagePx(M.helpSize))
        // The rows' area: what is left of the card between the header and the help
        let chrome = M.popoverPaddingY + M.popoverHead + M.popoverGapAfterHead + M.popoverHelpGap + helpHeight + M.popoverPaddingBottom
        let rowsArea = max(height - chrome, 0)
        VStack(alignment: .leading, spacing: 0) {
            // The card first, what is on it from the next frame on: it fades in later
            if pace.begun || makesWhole {
                header(title: title)
                Spacer().frame(height: stage.px(M.popoverGapAfterHead))
                rowsView(menu: menu, area: rowsArea)
                    .frame(height: stage.px(rowsArea), alignment: .top)
                Spacer().frame(height: stage.px(M.popoverHelpGap))
                PageHelp(text: help(menu: menu))
                    .frame(height: stage.px(helpHeight), alignment: .topLeading)
            }
        }
        .padding(.horizontal, stage.px(M.popoverPaddingX))
        .padding(.top, stage.px(M.popoverPaddingY))
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .task { await pace.run() }
    }

    /// At once: a Mac is fast enough, iPhone Duo's page is laid out anew with the pose, and Apple TV's focus needs the row it goes to.
    private var makesWhole: Bool {
        #if os(iOS)
        duo != nil
        #else
        true
        #endif
    }

    private var title: String {
        switch page {
        case .more: L("stream_menu_title_more")
        case .category(let category): category.label
        case .keys: L("stream_menu_title_keys")
        case .commands: L("stream_menu_title_commands")
        case .overlay: L("stream_menu_title_overlay")
        case .brightness: L("stream_menu_title_brightness")
        case .bitrate: L("stream_menu_title_bitrate")
        // DELOS Pearl in both cases; the subtitle says whether it upscales or supersamples (StreamMenuLayout.kt:816-817)
        case .upscaler: L("stream_menu_title_upscaler")
        case .frameGeneration: L("title_frame_generation")
        case .touch: L("title_checkbox_geranos")
        case .mouse: L("stream_menu_title_mouse")
        case .rumble, .touchRumble: L("stream_menu_title_rumble")
        case .main: ""
        }
    }

    /// The product's icon before the title: DELOS Tide's, DELOS Pearl's and DELOS Geranos' pages (StreamMenuRoot.kt:717).
    private var titleIcon: String? {
        switch page {
        case .frameGeneration: Symbols.delosTide
        case .upscaler: Symbols.delosPearl
        case .touch: Symbols.delosGeranos
        default: nil
        }
    }

    /// The second line under a product's name, with its beta badge: "Frame Generation", and the upscaler's "Upscaler" or
    /// "Supersampling" (StreamMenuRoot.kt:542-547).
    private var subtitle: String? {
        switch page {
        case .frameGeneration: L("subtitle_frame_generation")
        case .touch: L("subtitle_geranos")
        case .upscaler: L(controller.upscaler.supersamplingMode ? "stream_menu_tile_supersampling" : "subtitle_sgsr")
        default: nil
        }
    }

    /// The help of the focused row (the page's first row before anything is focused).
    private func help(menu: StreamMenuState) -> String {
        let focused = menu.focus.focused?.base as? String
        switch content {
        case .rows(let rows):
            return (rows.first { StreamMenuState.rowID($0.id) == focused } ?? rows.first)?.help ?? ""
        case .pills(let pills, _):
            return (pills.first { StreamMenuState.pillID($0.id) == focused } ?? pills.first)?.help ?? ""
        }
    }

    // MARK: Header

    private func header(title: String) -> some View {
        HStack(spacing: stage.px(20)) {
            FocusItem(id: StreamMenuState.backID, model: controller.menu.focus, clickCue: .back, action: { controller.menuBack() }) { focused in
                BackCircle(focused: focused)
            }
            // Scrolls whenever it does not fit (StreamMenuPopover.kt:337-345)
            VStack(alignment: .leading, spacing: stage.px(4)) {
                HStack(spacing: stage.px(14)) {
                    // The product's icon before its name (StreamMenuPopover.kt:324)
                    if let icon = titleIcon { SymbolView(symbol: icon, size: M.popoverTitle * 1.15, color: colors.accentText) }
                    MarqueeLabel(text: title, active: true)
                        .font(DelosFonts.unbounded(stage.tpx(M.popoverTitle)))
                        .foregroundStyle(colors.text.color)
                }
                if let subtitle {
                    HStack(spacing: stage.px(12)) {
                        Text(subtitle)
                            .font(DelosFonts.figtree(stage.tpx(19)))
                            .foregroundStyle(colors.text3.color)
                        BetaBadge()
                    }
                }
            }
        }
        .frame(height: stage.px(M.popoverHead))
    }

    // MARK: Rows

    @ViewBuilder private func rowsView(menu: StreamMenuState, area: Double) -> some View {
        switch content {
        case .rows(let rows):
            // DELOS Pearl's own rows stand in one inset group under Mode, opening and closing with it (owner's variant D,
            // 2026-12-14; StreamMenuRoot.kt:963-990); a closing group keeps the rows it had until it has closed
            let inset = rows.filter { MenuRowID.inInset($0.id) }
            let listed = rows.filter { !MenuRowID.inInset($0.id) }
            let open = insetOpen ?? !inset.isEmpty
            let groupRows = inset.isEmpty ? closingInset : inset
            let overflows = M.naturalHeight(rows: listed.count, insetRows: inset.count) - M.naturalHeight(rows: 0) > area
            FocusScroll(axis: .vertical, fades: FadeEdges(start: FadeEdge(solid: 26), end: FadeEdge(solid: 64))) {
                VStack(spacing: stage.px(M.rowGap)) {
                    ForEach(listed, id: \.id) { row in
                        let index = rows.firstIndex { $0.id == row.id } ?? 0
                        VStack(spacing: 0) {
                            paced(row, rows) { rowItem(row, index: index, late: $0, menu: menu) }
                            if row.id == MenuRowID.insetAfter.rawValue, !groupRows.isEmpty {
                                InsetGroup(open: open, gapBefore: M.rowGap) {
                                    ForEach(Array(groupRows.enumerated()), id: \.element.id) { i, member in
                                        paced(member, rows) { rowItem(member, index: index + 1 + i, late: $0, menu: menu) }.insetRow(open: open, index: i)
                                    }
                                }
                            }
                        }
                    }
                }
                .padding(.vertical, stage.px(2))
            }
            .scrollDisabled(!overflows)
            .onChange(of: inset.map(\.id)) { _, ids in
                if ids.isEmpty { insetOpen = false } else { closingInset = inset; insetOpen = true }
            }
            // What the rows show now, so a group that closes keeps their last values
            .onChange(of: inset.map { "\($0.id) \($0.label) \(String(describing: $0.value)) \($0.enabled)" }) { _, _ in
                if !inset.isEmpty { closingInset = inset }
            }
            .onAppear { closingInset = inset; insetOpen = !inset.isEmpty }
        case .pills(let pills, let empty):
            if pills.isEmpty {
                Text(empty ?? "")
                    .font(DelosFonts.figtree(stage.tpx(M.helpSize), .regular))
                    .foregroundStyle(colors.text2.color)
                    .multilineTextAlignment(.center)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, stage.px(16))
            } else {
                FocusScroll(axis: .horizontal) {
                    HStack(spacing: stage.px(M.pillGap)) {
                        ForEach(Array(pills.enumerated()), id: \.element.id) { index, pill in
                            FocusItem(
                                id: StreamMenuState.pillID(pill.id), model: menu.focus,
                                action: { if !menu.swallowsAccept() { pill.run() } }
                            ) { focused in
                                PopoverPill(label: pill.label, focused: focused, index: index, plate: plate)
                            }
                        }
                    }
                    .padding(.horizontal, stage.px(4))
                    .padding(.vertical, stage.px(4))
                }
            }
        }
    }

    private func paced(_ row: StreamMenuRow, _ rows: [StreamMenuRow], @ViewBuilder content: @escaping (_ late: Double) -> some View) -> some View {
        let focused = controller.menu.focus.focused == AnyHashable(StreamMenuState.rowID(row.id))
        return PacedPopoverRow(spot: pace.spot(row.id, now: makesWhole || focused || row.id == rows.first?.id), content: content)
    }

    private func rowItem(_ row: StreamMenuRow, index: Int, late: Double, menu: StreamMenuState) -> some View {
        FocusItem(
            id: StreamMenuState.rowID(row.id), model: menu.focus, clickCue: row.enabled ? cue(row) : .error,
            action: { if !menu.swallowsAccept(), row.enabled { row.activate() } },
            tap: { wasFocused in tapped(row, wasFocused: wasFocused) }
        ) { focused in
            PopoverRow(row: row, focused: focused, index: index, late: late, plate: plate)
        }
        .accessibilityStepper(row.adjustable) { direction in row.adjust(direction) }
        .onGeometryChange(for: CGRect.self) { $0.frame(in: .named("stream-menu")) } action: { frame in
            let origin = duo?.menu.origin ?? .zero
            DuoMotion.glide { menu.rowFrames[row.id] = frame.offsetBy(dx: origin.x, dy: origin.y) }
        }
    }

    private func cue(_ row: StreamMenuRow) -> Cue {
        if case .toggle = row.value { .toggle } else if case .action = row.value { .open } else if case .text = row.value { .open } else { .step }
    }

    /// A tap on a row (StreamMenuPopover.kt:474-482): a choice or slider row's first tap focuses it, the next opens its popup;
    /// a disabled row refuses with the error cue; the others act.
    private func tapped(_ row: StreamMenuRow, wasFocused: Bool) {
        let menu = controller.menu
        switch row.tap(wasFocused: wasFocused) {
        case .refuse:
            layers?.feedback?.play(.error)
        case .focus:
            menu.focus.focus(StreamMenuState.rowID(row.id))
            layers?.feedback?.play(.move)
        case .popup:
            layers?.feedback?.play(.menuOpen)
            controller.openPicker(row.id)
        case .activate:
            menu.focus.focus(StreamMenuState.rowID(row.id))
            layers?.feedback?.play(cue(row))
            row.activate()
        }
    }
}

/// Which rows of a page are made: the first and the focused one with the page, the others one in each frame the display shows, while the page has not
/// faded in yet. A page made whole in the frame it opens in held the stream's screen.
@MainActor @Observable private final class PopoverPace {
    @Observable final class Spot {
        fileprivate(set) var built: Bool
        fileprivate(set) var late = 0.0
        init(built: Bool) { self.built = built }
    }

    /// The card has shown a frame.
    private(set) var begun = false
    @ObservationIgnored private var spots: [String: Spot] = [:]
    @ObservationIgnored private var order: [Spot] = []
    @ObservationIgnored private var whole = false
    @ObservationIgnored private let opened = ContinuousClock.now
    @ObservationIgnored private let display = DisplayFrames()

    /// [now]: it cannot wait. A row that comes once the page is whole is there at once.
    func spot(_ id: String, now: Bool) -> Spot {
        if let spot = spots[id] { return spot }
        let spot = Spot(built: now || whole)
        spots[id] = spot
        order.append(spot)
        return spot
    }

    func run() async {
        if let frames = display.frames() {
            for await _ in frames {
                if !begun {
                    begun = true
                    continue
                }
                guard !Task.isCancelled, let next = order.first(where: { !$0.built }) else { break }
                build(next)
            }
            display.stop()
        }
        if !begun { begun = true }
        whole = true
        for spot in order where !spot.built { build(spot) }
    }

    private func build(_ spot: Spot) {
        spot.late = (ContinuousClock.now - opened) / .milliseconds(1)
        spot.built = true
    }
}

private struct PacedPopoverRow<Content: View>: View {
    let spot: PopoverPace.Spot
    @ViewBuilder let content: (_ late: Double) -> Content
    @Environment(\.stage) private var stage

    var body: some View {
        if spot.built { content(spot.late) } else { Color.clear.frame(height: stage.px(StreamMenuLayout.rowHeight)) }
    }
}

/// The back circle of a popover (`.back`): 64 px, a pale fill, the chevron in the secondary accent; its focus is the gold ring.
private struct BackCircle: View {
    let focused: Bool
    @Environment(\.delosColors) private var colors
    @Environment(\.stage) private var stage
    @Environment(\.reducedMotion) private var reducedMotion

    var body: some View {
        SymbolView(symbol: Symbols.chevronLeft, size: 36, color: colors.accent2Text)
            .frame(width: stage.px(StreamMenuLayout.popoverHead), height: stage.px(StreamMenuLayout.popoverHead))
            .background(Circle().fill(.white.opacity(focused ? 0.20 : 0.10)))
            .overlay {
                Circle().strokeBorder(colors.accent.color, lineWidth: stage.px(StreamMenuLayout.rowRing)).opacity(focused ? 1 : 0)
            }
            .focusLift(focused, scale: reducedMotion ? 1 : 1.06)
            .animation(.easeOut(duration: Motion.fade / 1000), value: focused)
            .contentShape(Circle())
            .accessibilityElement()
            .accessibilityLabel(L("stream_menu_hint_back"))
            .accessibilityAddTraits(.isButton)
    }
}

/// The plate of the focused row: the accent at 17 %, a 3 px ring inside and a soft inner glow. One plate glides between the
/// rows of a page (520 ms).
private struct FocusPlate: View {
    let corner: Double?
    @Environment(\.delosColors) private var colors
    @Environment(\.stage) private var stage

    var body: some View {
        if let corner {
            plate(RoundedRectangle(cornerRadius: stage.px(corner), style: .continuous))
        } else {
            plate(Capsule())
        }
    }

    private func plate<S: InsettableShape>(_ shape: S) -> some View {
        shape.fill(colors.accent.opacity(0.17).color)
            .overlay { shape.strokeBorder(colors.accent.color, lineWidth: stage.px(StreamMenuLayout.rowRing)) }
            .overlay {
                if !LightLook.on {
                    shape.inset(by: stage.px(StreamMenuLayout.rowRing))
                        .stroke(colors.accent.opacity(0.22).color, lineWidth: stage.px(14))
                        .blur(radius: stage.px(12))
                        .clipShape(shape.inset(by: stage.px(StreamMenuLayout.rowRing)))
                }
            }
    }
}

/// A row of a popover page (`.row`): 72 px, the icon in a 56 px column, the label, and the value on the right. The page's
/// plate carries its pale gold fill and ring; the icon turns gold and filled. It rises in after the card opens, one after
/// the other, its plate with it (`staggerEntrance()` of the row, places from 0 and no cap, `EntranceStagger` of the page).
private struct PopoverRow: View {
    let row: StreamMenuRow
    let focused: Bool
    let index: Int
    /// How long after the page it was made, ms: it enters when it would have.
    let late: Double
    let plate: Namespace.ID
    @Environment(\.delosColors) private var colors
    @Environment(\.stage) private var stage
    @Environment(\.reducedMotion) private var reducedMotion

    private typealias M = StreamMenuLayout

    var body: some View {
        HStack(spacing: 0) {
            SymbolView(symbol: row.icon, size: M.rowIcon, color: focused ? colors.accent2Text : colors.accent2Text.opacity(0.62), filled: focused)
                .frame(width: stage.px(M.rowIconColumn))
            Spacer().frame(width: stage.px(M.rowColumnGap))
            // Scrolls while focused when it does not fit (StreamMenuPopover.kt:549-553)
            MarqueeLabel(text: row.label, active: focused)
                .font(DelosFonts.figtree(stage.tpx(M.rowSize), .semibold))
                .foregroundStyle(colors.text.color)
                .frame(maxWidth: .infinity, alignment: .leading)
            Spacer().frame(width: stage.px(M.rowColumnGap))
            value
        }
        .padding(.leading, stage.px(M.rowPaddingStart))
        .padding(.trailing, stage.px(M.rowPaddingEnd))
        .frame(height: stage.px(M.rowHeight))
        .background {
            if focused {
                FocusPlate(corner: M.rowRadius)
                    .matchedGeometryEffect(id: "plate", in: plate)
            }
        }
        .animation(reducedMotion ? .easeOut(duration: 0.18) : .timingCurve(0.3, 1.22, 0.42, 1, duration: Motion.rowFocus / 1000), value: focused)
        .opacity(row.enabled ? 1 : 0.45)
        .staggerEntrance(index: index, base: Motion.rowDelay - late)
        .contentShape(Rectangle())
        // The name and the value (a switch reads On or Off); the focus item makes it a button
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(row.label)
        .accessibilityValue(row.accessibilityValue)
        .accessibilityHint(row.enabled ? "" : L("settings_screen_unavailable"))
        .accessibilityAddTraits(isToggle ? .isToggle : [])
        .sliderHold(focused && row.enabled && isSlider)
    }

    private var isSlider: Bool {
        if case .slider = row.value { true } else { false }
    }

    private var isToggle: Bool {
        if case .toggle = row.value { true } else { false }
    }

    @ViewBuilder private var value: some View {
        let text = DelosFonts.figtree(stage.tpx(M.rowSize), .medium)
        let chevron = focused ? colors.accentText : colors.text3.opacity(0.5)
        if let confirmation = row.confirmation {
            // A check and a word instead of the chevron (StreamMenuPopover.kt:577-580)
            HStack(spacing: stage.px(8)) {
                SymbolView(symbol: Symbols.check, size: 28, color: colors.accentText)
                Text(confirmation).font(DelosFonts.figtree(stage.tpx(M.rowSize), .semibold)).foregroundStyle(colors.accentText.color).lineLimit(1)
            }
        } else {
            switch row.value {
            case .action:
                SymbolView(symbol: Symbols.chevronRight, size: 28, color: chevron)
            case let .slider(number, range, step, _, _, _):
                HStack(spacing: stage.px(14)) {
                    PopoverSlider(value: number, range: range, focused: focused, step: row.set == nil ? 1 : step, onChange: { row.set?($0) })
                    // As wide as the longest value the slider has ("1000 Mbps", "0 % (off)"): its unit is never cut, and the track
                    // stands still while the number changes (StreamMenuPopover.kt `RowValueView`)
                    ZStack(alignment: .trailing) {
                        ForEach([range.lowerBound, range.upperBound], id: \.self) { end in
                            Text(row.sliderSpec?.label(end) ?? "").hidden()
                        }
                        Text(row.sliderSpec?.label(number) ?? "\(number)")
                    }
                    .font(text)
                    .monospacedDigit()
                    .foregroundStyle(colors.text.color)
                    .lineLimit(1)
                    .frame(minWidth: stage.px(M.numberMinWidth), alignment: .trailing)
                    // Outside the frame: offered less than the text needs, a frame with only a minimum takes the offer and the text runs out of it
                    .fixedSize()
                }
            case .toggle(let on):
                PopoverSwitch(on: on)
            case .choice(let label, _, _):
                // ◀ value ▶; a touch on an arrow steps at once (StreamMenuPopover.kt:582-594)
                HStack(spacing: stage.px(14)) {
                    SymbolView(symbol: Symbols.chevronLeft, size: 28, color: chevron)
                        .contentShape(Rectangle())
                        .pressTap { if row.enabled { row.step?(-1) } }
                    // A box of its own width, the value centred in it and scrolling while focused when it does not fit
                    // (StreamMenuPopover.kt:572-581)
                    MarqueeLabel(text: label, active: focused).font(text).foregroundStyle(colors.text2.color)
                        .frame(maxWidth: stage.px(520))
                        .frame(width: stage.px(M.choiceValueMinWidth))
                    SymbolView(symbol: Symbols.chevronRight, size: 28, color: chevron)
                        .contentShape(Rectangle())
                        .pressTap { if row.enabled { row.step?(1) } }
                }
            case .text(let value):
                HStack(spacing: stage.px(14)) {
                    MarqueeLabel(text: value.isEmpty ? L("stream_menu_not_set") : value, active: focused).font(text).foregroundStyle(colors.text2.color)
                        .frame(maxWidth: stage.px(420), alignment: .trailing)
                    SymbolView(symbol: Symbols.chevronRight, size: 28, color: chevron)
                }
            }
        }
    }
}

/// The on/off switch of a row (`MotionSwitch(on, SWITCH_WIDTH, SWITCH_HEIGHT, white 18 %)` of DELOS for Android's stream menu):
/// 78 × 44, a light veil when off, the main colour into the secondary when on, the knob springing across while the track and
/// the knob's colour fade.
private struct PopoverSwitch: View {
    let on: Bool
    @Environment(\.delosColors) private var colors
    @Environment(\.stage) private var stage
    @Environment(\.reducedMotion) private var reducedMotion

    var body: some View {
        let width = 78.0, height = 44.0, knob = height - 12
        let fade = Animation.timingCurve(0.25, 0.1, 0.25, 1, duration: Motion.fade / 1000)
        ZStack(alignment: .leading) {
            Capsule().fill(.white.opacity(0.18)).opacity(on ? 0 : 1).animation(fade, value: on)
            Capsule().fill(LinearGradient(colors: [colors.fill.color, colors.gradientEnd.color], startPoint: .leading, endPoint: .trailing))
                .opacity(on ? 1 : 0)
                .animation(fade, value: on)
            Circle()
                .fill((on ? colors.onAccent2 : colors.text2).color)
                .animation(fade, value: on)
                .frame(width: stage.px(knob), height: stage.px(knob))
                .offset(x: stage.px(6 + (on ? width - height : 0)))
                .animation(reducedMotion ? nil : Motion.spring(Motion.focus), value: on)
        }
        .frame(width: stage.px(width), height: stage.px(height))
    }
}

/// The slider of a row (`.sl`): a 240 x 12 track with the accent filling it up to the 32 px knob; the focused row's knob
/// grows to 1.18 inside a soft halo. A touch or a drag sets the value on the slider's grid.
private struct PopoverSlider: View {
    let value: Int
    let range: ClosedRange<Int>
    let focused: Bool
    let step: Int
    let onChange: (Int) -> Void
    @Environment(\.delosColors) private var colors
    @Environment(\.stage) private var stage
    @Environment(\.reducedMotion) private var reducedMotion
    @Environment(\.narrowPopover) private var narrow
    @State private var dragging: Int?

    private typealias M = StreamMenuLayout

    var body: some View {
        let shown = dragging ?? value
        let fraction = spec.fraction(shown)
        let width = stage.px(narrow ? 170 : M.sliderWidth)
        let knob = stage.px(M.knob) * (focused ? 1.18 : 1)
        ZStack(alignment: .leading) {
            Capsule().fill(.white.opacity(0.18)).frame(height: stage.px(M.sliderHeight))
            Capsule()
                .fill(LinearGradient(colors: [colors.accent.color, colors.gradientEnd.color], startPoint: .leading, endPoint: .trailing))
                .frame(width: width * fraction, height: stage.px(M.sliderHeight))
            ZStack {
                if focused { Circle().fill(colors.accent3.opacity(0.40).color).frame(width: knob + stage.px(14) * 1.18) }
                Circle().fill(colors.text.color).frame(width: knob)
                    .shadow(color: .black.opacity(0.45), radius: stage.px(6), y: stage.px(4))
            }
            .frame(width: knob)
            .offset(x: width * fraction - knob / 2)
        }
        .frame(width: width, height: stage.px(M.knob + 12))
        .contentShape(Rectangle())
        .animation(dragging == nil && !reducedMotion ? .timingCurve(0.16, 1, 0.3, 1, duration: 0.28) : nil, value: shown)
        .animation(reducedMotion ? nil : Motion.spring(Motion.focus), value: focused)
        #if !os(tvOS)
        .sureDrag(minimumDistance: 0, onChanged: { drag in dragging = snapped(at: drag.location.x, width: width) }, onEnded: { drag in
            onChange(snapped(at: drag.location.x, width: width))
            dragging = nil
        }, onCancelled: { _ in dragging = nil })
        #endif
    }

    /// The track's scale: linear, or logarithmic for a wide range such as the bitrate (``SliderSpec/fraction(_:)``).
    private var spec: SliderSpec { SliderSpec(value: value, min: range.lowerBound, max: range.upperBound, step: step, unit: "") }

    /// The value under the finger, on the slider's grid.
    private func snapped(at x: CGFloat, width: CGFloat) -> Int { spec.value(at: Double(x / width)) }
}

/// One choice of the Send keys or Commands page: text on a pale capsule; the focused one wears the gliding plate. The
/// choices rise in one after the other from the left (`staggerEntrance()` of the label in `PopoverPills`, places from 0
/// and no cap), the focused one's plate with it.
private struct PopoverPill: View {
    let label: String
    let focused: Bool
    let index: Int
    let plate: Namespace.ID
    @Environment(\.delosColors) private var colors
    @Environment(\.stage) private var stage
    @Environment(\.reducedMotion) private var reducedMotion

    var body: some View {
        Text(label)
            .font(DelosFonts.figtree(stage.tpx(StreamMenuLayout.rowSize), .semibold))
            .foregroundStyle(colors.text.color)
            .lineLimit(1)
            .padding(.horizontal, stage.px(26))
            .padding(.vertical, stage.px(14))
            .background(Capsule().fill(.white.opacity(0.10)))
            .background {
                if focused {
                    FocusPlate(corner: nil)
                        .matchedGeometryEffect(id: "plate", in: plate)
                }
            }
            // The plate shows together with its pill, as a row's does (the owner's choice; Android's stays put from the first frame)
            .staggerEntrance(index: index)
            .animation(reducedMotion ? .easeOut(duration: 0.18) : .timingCurve(0.3, 1.22, 0.42, 1, duration: Motion.rowFocus / 1000), value: focused)
            .contentShape(Capsule())
            .accessibilityAddTraits(.isButton)
    }
}

/// The help of the focused row (`.phelp`): it rises 8 px out of nothing when it changes (300 ms); the first one of a page
/// waits 260 ms and takes 400, so it arrives after the rows.
private struct PageHelp: View {
    let text: String
    @Environment(\.delosColors) private var colors
    @Environment(\.stage) private var stage
    @Environment(\.reducedMotion) private var reducedMotion
    @State private var shown = false

    var body: some View {
        AutoScrollingHelp(identity: text, inset: 0, edgeFade: 12) {
            Text(text)
                .font(DelosFonts.figtree(stage.tpx(StreamMenuLayout.helpSize), .medium))
                .lineSpacing(stage.tpx(StreamMenuLayout.helpSize) * (StreamMenuLayout.helpLineHeight - 1.2))
                .foregroundStyle(colors.text2.color)
                .frame(maxWidth: .infinity, alignment: .topLeading)
        }
            .id(text)
            .transition(reducedMotion ? .opacity : .opacity.combined(with: .offset(y: stage.px(8))))
            .animation(.timingCurve(0.16, 1, 0.3, 1, duration: 0.3), value: text)
            .opacity(shown ? 1 : 0)
            .onAppear {
                withAnimation(.timingCurve(0.16, 1, 0.3, 1, duration: 0.4).delay(0.26)) { shown = true }
            }
    }
}
