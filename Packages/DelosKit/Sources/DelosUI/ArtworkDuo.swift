import DelosData
import DelosHost
import DelosInput
import SwiftUI

/// The Artwork screen beside iPhone Duo's rail (docs/ARCHITECTURE.md, "iPhone Duo"), stage pixels: rows as wide as the column, large tiles
/// (two covers, one background in a row).
struct ArtworkDuoLayout: Equatable {
    static let gap = 20.0, stripHeight = 68.0
    /// Unfolded a focused tab's ring keeps 24 px to the game above it and the filters below.
    static let openGap = 24 + FocusSpacing.pillReach(ArtworkLayout.tabsHeight)
    let left = Duo.margin
    let width: Double
    /// The tops of the game's chip, the tabs, the filter strip, the grid and the strip about the focused image.
    let chip: Double, tabs: Double, strip: Double, grid: Double, info: Double
    let viewport: Double

    /// [info]: the strip about the focused image is there.
    init(stage: Stage, info showsInfo: Bool = true) {
        let area = stage.contentArea()
        width = stage.width - stage.safe.trailing - 2 * Duo.margin
        chip = area.top
        let gap = showsInfo ? Self.gap : Self.openGap
        tabs = chip + ArtworkLayout.toolbarHeight + gap
        // The strip's own row has room for a focused chip above and below its line
        strip = tabs + ArtworkLayout.tabsHeight + gap - 12
        grid = strip + Self.stripHeight - 12
        info = stage.height - area.bottom - ArtworkLayout.infoHeight
        viewport = (showsInfo ? info - ArtworkLayout.infoGap : stage.height - area.bottom) - grid
    }

    /// Two covers, wide covers or logos in a row, one background; smaller ones where [viewport] would cut a focused row.
    static func grid(_ tab: ArtworkTab, width: Double, viewport: Double) -> ArtworkGrid {
        func grid(_ most: Double) -> ArtworkGrid { ArtworkGrid.fitted(width: width, ratio: tab.ratio, columns: tab == .hero ? 1 : 2, maxTile: most) }
        var fit = grid(.greatestFiniteMagnitude)
        while fit.rowRoom > viewport, fit.tileWidth > ArtworkLayout.coverMin { fit = grid(fit.tileWidth - 1) }
        return fit
    }

    /// The unfolded device's [grid] of a width, [width] wide with the ring of a focused tile at either side: [inset] is the room for it.
    static func ringed(width: Double, _ grid: (Double) -> ArtworkGrid) -> (grid: ArtworkGrid, inset: Double) {
        let inset = grid(width).ringX.rounded(.up)
        return (grid(width - 2 * inset), inset)
    }

    /// Only the selected tab is named where the names of all have no room side by side.
    @MainActor func collapses(_ tabs: [TabSpec<ArtworkTab>], labelWidths: [ArtworkTab: Double], stage: Stage) -> Bool {
        let badges = 2 * 70.0
        return tabs.reduce(badges) { $0 + SettingsHeaderLayout.tabWidth(stage, labelWidth: labelWidths[$1.id] ?? 0, icon: true, badge: 0) } > width
    }

    /// The tabs in the middle of the column; a row wider than it scrolls in it.
    static func placeTabs(rowWidth: Double, left: Double, width: Double) -> TabRowLayout.Placement {
        let row = rowWidth - 2 * ShoulderLabel.outset
        if row > width { return TabRowLayout.Placement(x: left - ShoulderLabel.outset, width: width + 2 * ShoulderLabel.outset, scrolls: true) }
        return TabRowLayout.Placement(x: left - ShoulderLabel.outset + (width - row) / 2, width: rowWidth, scrolls: false)
    }
}

/// Search and Filter in iPhone Duo's rail, away while the filter sheet is open. A view of its own that reads ``ArtworkModel/sheetOpen``, so
/// opening the sheet does not draw the screen again.
struct ArtworkRailActions: View {
    let model: ArtworkModel
    let enabled: Bool
    let onSearch: @MainActor () -> Void
    let onFilter: @MainActor () -> Void

    var body: some View {
        Color.clear.frame(width: 0, height: 0).duoRailActions(!enabled || model.sheetOpen ? [] : [
            DuoRailAction(id: "artwork-search", icon: Symbols.searchName, label: L("artwork_search_other"), run: onSearch),
        ] + (model.match == nil ? [] : [DuoRailAction(id: "artwork-filter", icon: Symbols.filter, label: L("artwork_filter"), run: onFilter)]))
    }
}

/// Notes the tile the focus rests on (``ArtworkModel/restingTile``). A view of its own: it reads the focus, which the screen's body must not.
struct ArtworkRestingTile: View {
    let model: ArtworkModel
    let focus: FocusModel

    var body: some View {
        Color.clear.frame(width: 0, height: 0).onChange(of: focus.focused, initial: true) { _, now in
            if ArtworkScreen.isTile(now) { model.restingTile = now }
        }
    }
}

/// Where the panel's parts stand, stage pixels: a board of the game's four pictures and under it, in the clamshell beside it, the card about
/// the focused one.
struct ArtworkDuoBoard: Equatable {
    /// A focused picture's ring keeps 24 px to its neighbours.
    static let gap = 36.0, top = OverviewDuoSize.sideTop
    let hero: CGRect, cover: CGRect, wide: CGRect, logo: CGRect, card: CGRect

    /// The card's width in the clamshell, one tile wide.
    static let cardWide = 424.0

    /// [size]: the panel's; [side], [bottom]: what stays free at its sides and its end, a focused picture's ring included; [card]: the card's
    /// least height; [wide]: under the clamshell's fold.
    init(size: CGSize, side: Double, bottom: Double, card cardHeight: Double, wide low: Bool = false) {
        typealias S = OverviewDuoSize
        let x = side + S.sideIndent, width = size.width - 2 * x
        guard !low else {
            // The board as beside the page, and the card beside it as high as the board
            let y = S.lowerTop, height = size.height - bottom - S.sideReach - y
            card = CGRect(x: x + width - Self.cardWide, y: y, width: Self.cardWide, height: height)
            let room = width - Self.cardWide - Self.gap
            hero = CGRect(x: x, y: y, width: room, height: (room / ArtworkTab.hero.ratio).rounded())
            let top = hero.maxY + Self.gap, high = y + height - top
            cover = CGRect(x: x, y: top, width: high * ArtworkTab.cover.ratio, height: high)
            let left = cover.maxX + Self.gap, wideWidth = x + room - left
            wide = CGRect(x: left, y: top, width: wideWidth, height: wideWidth / ArtworkTab.wide.ratio)
            logo = CGRect(x: left, y: wide.maxY + Self.gap, width: wideWidth, height: cover.maxY - wide.maxY - Self.gap)
            return
        }
        let end = size.height - bottom
        hero = CGRect(x: x, y: Self.top, width: width, height: (width / ArtworkTab.hero.ratio).rounded())
        let y = hero.maxY + Self.gap, height = end - cardHeight - Self.gap - y
        // The cover as high as the room, but never so wide that the wide cover beside it gets lost
        let coverHeight = min(height, width * 0.55 / ArtworkTab.cover.ratio)
        cover = CGRect(x: x, y: y, width: coverHeight * ArtworkTab.cover.ratio, height: coverHeight)
        // What the pictures leave is the card's
        card = CGRect(x: x, y: cover.maxY + Self.gap, width: width, height: end - cover.maxY - Self.gap)
        let right = cover.maxX + Self.gap
        wide = CGRect(x: right, y: y, width: x + width - right, height: (x + width - right) / ArtworkTab.wide.ratio)
        logo = CGRect(x: right, y: wide.maxY + Self.gap, width: wide.width, height: cover.maxY - wide.maxY - Self.gap)
    }

    func frame(_ tab: ArtworkTab) -> CGRect {
        switch tab {
        case .cover: cover
        case .wide: wide
        case .hero: hero
        case .logo: logo
        }
    }
}

/// The Artwork screen's panel on the unfolded device: how the game looks with the focused image. All four of its pictures are there,
/// the one of the shown tab being the focused choice, and what is known about that choice. A picture's tap (or A) goes to its tab.
struct ArtworkDuoSide: View {
    let model: ArtworkModel
    let hostID: String
    let app: HostApp
    let focus: FocusModel
    let onSelect: (ArtworkTab) -> Void
    @Environment(\.stage) private var stage
    @Environment(\.delosColors) private var colors
    @Environment(\.duo) private var duo

    static func slotID(_ tab: ArtworkTab) -> String { "art-tab-slot-\(tab)" }
    static let cardPad = 24.0, titleRow = 44.0, tile = 92.0

    var body: some View {
        let described = model.described(focus.focused), facts = facts(described), low = duo?.lower != nil
        let rows = described == .firstChoice || low ? facts.count : (facts.count + 1) / 2
        let board = ArtworkDuoBoard(size: CGSize(width: stage.width, height: stage.height), side: OverviewDuoSize.side(stage), bottom: stage.contentArea().bottom,
                                    card: 2 * Self.cardPad + Self.titleRow + 2 * (Self.tile + FactTile.gap), wide: low)
        ZStack(alignment: .topLeading) {
            ForEach(ArtworkTab.allCases, id: \.self) { tab in
                let frame = board.frame(tab), on = tab == model.tab
                FocusItem(id: Self.slotID(tab), model: focus, action: { onSelect(tab) }) { focused in
                    ArtworkSlot(tab: tab, choice: on ? described : nil, size: frame.size, on: on, focused: focused, hostID: hostID, app: app)
                }
                .duoTravel(Self.slotID(tab))
                .offset(x: stage.px(frame.minX), y: stage.px(frame.minY))
            }
            // The tiles share the height
            card(described, facts, rows: rows, width: board.card.width,
                 tile: min((board.card.height - 2 * Self.cardPad - Self.titleRow) / Double(max(low ? rows : 2, 1)) - FactTile.gap, Self.tile * 2.5))
                .frame(width: stage.px(board.card.width), height: stage.px(board.card.height), alignment: .topLeading)
                .duoInk()
                .background { DuoSurface { OverviewCard() } }
                .duoTravel("info", look: [board.card.width, stage.width], surface: true, yields: true)
                .offset(x: stage.px(board.card.minX), y: stage.px(board.card.minY))
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .onDisappear {
            // The device closes while a picture of the board has the focus: the described choice gets it back
            guard ArtworkTab.allCases.contains(where: { focus.focused == AnyHashable(Self.slotID($0)) }) else { return }
            focus.focus(model.describedTile)
        }
    }

    private func facts(_ described: ArtworkDescribed) -> [OverviewContent.Fact] {
        switch described {
        case .firstChoice:
            let logo = model.tab == .logo
            return [OverviewContent.Fact(icon: Symbols.sportsEsports, label: L("artwork_fact_source"), value: L(logo ? "artwork_fact_name_source" : "artwork_fact_pc_source")),
                    OverviewContent.Fact(icon: model.tab.icon, label: L("artwork_fact_shows"), value: L(logo ? "artwork_fact_name_shows" : "artwork_fact_pc_shows"))]
        case .image(let image):
            return ArtworkFact.of(image).map { fact in
                let icon = switch fact {
                case .size: Symbols.aspectRatio
                case .file: Symbols.image
                case .score: Symbols.star
                case .added: Symbols.factReleased
                }
                return OverviewContent.Fact(icon: icon, label: fact.text.label, value: fact.text.value)
            }
        }
    }

    /// The tab, and whether the image moves.
    private func note(_ described: ArtworkDescribed) -> String {
        guard case .image(let image) = described else { return model.tab.label }
        let moves = L(image.animated ? "artwork_animated" : "artwork_static")
        // The narrow card under the fold has room for one word beside the title
        return duo?.lower == nil ? L("home_meta_join", model.tab.label, moves) : moves
    }

    private func card(_ described: ArtworkDescribed, _ facts: [OverviewContent.Fact], rows: Int, width: Double, tile: Double) -> some View {
        let columns = rows == facts.count ? 1 : 2
        // A long label (German) stays whole in a tile with less room at its sides
        let side = columns == 1 || OverviewDuoMeasure.factsLeast(facts, stage: stage) <= width ? FactTile.padH : FactTile.padH - 8
        let title = switch described {
        case .firstChoice: L(model.tab == .logo ? "artwork_first_name_only" : "artwork_first_from_pc")
        case .image(let image): ArtworkFact.title(image, fallback: model.tab.label)
        }
        return VStack(alignment: .leading, spacing: stage.px(FactTile.gap)) {
            HStack(spacing: stage.px(14)) {
                SymbolView(symbol: model.tab.icon, size: 30, color: colors.accent2Text)
                Text(title).font(DelosFonts.unbounded(stage.tpx(28), .semibold)).foregroundStyle(colors.text.color).lineLimit(1).minimumScaleFactor(0.75)
                Spacer(minLength: 0)
                Text(note(described)).font(DelosFonts.figtree(stage.tpx(22), .semibold)).foregroundStyle(colors.text3.color).lineLimit(1)
            }
            .frame(height: stage.px(Self.titleRow))
            ForEach(Array(stride(from: 0, to: facts.count, by: columns)), id: \.self) { start in
                HStack(spacing: stage.px(FactTile.gap)) {
                    ForEach(facts[start..<min(start + columns, facts.count)], id: \.label) { FactTileView(fact: $0, side: side) }
                }
                .frame(height: stage.px(tile))
            }
        }
        .padding(stage.px(Self.cardPad))
    }
}

/// One picture of the board: the game's own of [tab], or the [choice] the focus is on. [on]: the shown tab's.
private struct ArtworkSlot: View {
    let tab: ArtworkTab
    let choice: ArtworkDescribed?
    let size: CGSize
    let on: Bool
    let focused: Bool
    let hostID: String
    let app: HostApp
    @Environment(\.stage) private var stage
    @Environment(\.delosColors) private var colors
    @Environment(HomeArt.self) private var art
    @Environment(HostStore.self) private var hosts
    /// The picture and what it is of: the one before stays until the next is there, then they cross-fade.
    @State private var shown: (key: String, image: CGImage?)?

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: stage.px(24), style: .continuous)
        ZStack {
            shape.fill(colors.surface2.opacity(tab == .logo ? 0.45 : 1).color)
            if let shown {
                picture(shown.image).id(shown.key).transition(.opacity)
            }
        }
        .frame(width: stage.px(size.width), height: stage.px(size.height))
        .clipShape(shape)
        .overlay(shape.strokeBorder(on ? colors.accent.color : Color.white.opacity(0.1), lineWidth: stage.px(on ? 3 : 1)))
        .focusLook(focused, scale: 1.03, ring: 4, glowBlur: 50, glowY: 18, corner: 24)
        .task(id: key) {
            let image = await load()
            guard !Task.isCancelled else { return }
            withAnimation(shown == nil ? nil : .easeOut(duration: Motion.fade / 1000)) { shown = (key, image) }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(tab.label)
        .accessibilityAddTraits(on ? .isSelected : [])
    }

    private var key: String {
        switch choice {
        case .image(let image): "image-\(image.id)"
        case .firstChoice: "first"
        case nil: "own-\(art.artwork.revision(hostID: hostID, appID: app.id))"
        }
    }

    private func load() async -> CGImage? {
        switch choice {
        case .image(let image): await art.thumbnail(image)
        case .firstChoice: tab == .logo ? nil : await art.boxArt(hostID: hostID, appID: app.id, hosts: hosts)
        case nil:
            if let own = await art.image(hostID: hostID, app: app, kind: tab.kind) { own }
            else { tab == .logo ? nil : await art.boxArt(hostID: hostID, appID: app.id, hosts: hosts) }
        }
    }

    @ViewBuilder private func picture(_ image: CGImage?) -> some View {
        if let image {
            if tab == .logo {
                Image(decorative: image, scale: 1).resizable().scaledToFit().padding(stage.px(28))
            } else {
                Image(decorative: image, scale: 1).resizable().scaledToFill()
                    .frame(width: stage.px(size.width), height: stage.px(size.height)).clipped()
            }
        } else if tab == .logo {
            Text(app.title).font(DelosFonts.unbounded(stage.tpx(30), .bold)).foregroundStyle(colors.text.color)
                .multilineTextAlignment(.center).minimumScaleFactor(0.7).padding(stage.px(24))
        } else {
            let placeholder = GameArt(hostID: hostID, app: app)
            PlaceholderArt(hue: placeholder.hue, hue2: placeholder.hue2, icon: placeholder.icon, glyphSize: size.height * 0.45)
        }
    }
}
