import CoreGraphics
import DelosData
import DelosInput
import SwiftUI
import Testing
@testable import DelosUI

/// Game info, its viewer and the Artwork screen on iPhone Duo: where their parts stand in every pose, and where the focus and the scroll go.
@MainActor @Suite struct OverviewDuoTests {
    private static let duos = DuoTests.all.map { Duo($0) }
    private static var open: Duo { duos[1] }
    private static let side = CGSize(width: open.stage(in: open.side!).width, height: open.stage(in: open.side!).height)
    private static let bottom = open.stage(in: open.side!).contentArea().bottom
    private static let lower: (size: CGSize, side: Double, bottom: Double) = {
        let stage = duos[3].stage(in: duos[3].side!)
        return (CGSize(width: stage.width, height: stage.height), OverviewDuoSize.side(stage), stage.contentArea().bottom)
    }()

    /// The panel's room for what is focusable: inside the content's sides and its end by the ring's reach.
    private static func room(wide: Bool) -> CGRect {
        typealias S = OverviewDuoSize
        let size = wide ? lower.size : side, x = (wide ? lower.side : Duo.margin) + S.sideIndent, top = wide ? S.lowerTop : S.sideTop
        return CGRect(x: x, y: top, width: size.width - 2 * x, height: size.height - (wide ? lower.bottom : bottom) - S.sideReach - top)
    }

    private func plan(facts: Double? = 349, media: Int = 11, similar: Int = 4, details: Double? = 480, wide: Bool = false) -> OverviewDuoPlan {
        OverviewDuoPlan.of(size: wide ? Self.lower.size : Self.side, side: wide ? Self.lower.side : Duo.margin, bottom: wide ? Self.lower.bottom : Self.bottom, wide: wide, facts: { _, _ in facts },
                           media: media, similar: similar, details: { _ in details })
    }

    /// Every mix of long and short facts, few and many pictures and games, beside the page and under the fold: all of it on the panel, nothing
    /// over anything else.
    @Test(arguments: [false, true]) func thePanelsPartsNeverLeaveItAndNeverOverlap(wide: Bool) {
        let room = Self.room(wide: wide).insetBy(dx: -0.01, dy: -0.01)
        for facts in [nil, 139, 244, 349, 470, 700, 1200] as [Double?] {
            for media in [0, 1, 2, 3, 4, 5, 6, 11, 40] {
                for similar in [0, 1, 2, 3, 4, 5, 10] {
                    for details in [nil, 300, 900] as [Double?] {
                        let plan = plan(facts: facts, media: media, similar: similar, details: details, wide: wide), frames = plan.frames
                        let what = "facts \(facts ?? 0), \(media) pictures, \(similar) games, details \(details ?? 0)"
                        #expect(frames.allSatisfy { room.contains($0) }, "\(what)")
                        #expect(plan.media.count <= media && plan.similar.count <= similar, "\(what)")
                        if wide, media > 0 { #expect(!plan.media.isEmpty, "\(what)") }
                        // The facts, the details, and the pictures and the games each with their heading: a block's gap between any two
                        let blocks = [plan.facts, plan.details].compactMap { $0 } + [plan.media, plan.similar].compactMap { tiles in
                            OverviewDuoPlan.heading(over: tiles).map { tiles.reduce($0) { $0.union($1) } }
                        }
                        #expect(Self.apart(blocks, by: OverviewDuoSize.blockGap), "\(what)")
                        #expect(Self.apart(frames, by: OverviewDuoSize.similarGap), "\(what)")
                        #expect(blocks.allSatisfy { room.contains($0) }, "\(what)")
                        #expect(plan.media.allSatisfy { $0.height >= OverviewDuoSize.tileMin }, "\(what)")
                    }
                }
            }
        }
    }

    /// Between any two of [boxes] there are at least [gap] stage pixels across or down.
    private static func apart(_ boxes: [CGRect], by gap: Double) -> Bool {
        let grown = boxes.map { $0.insetBy(dx: 0.01 - gap / 2, dy: 0.01 - gap / 2) }
        return grown.indices.allSatisfy { i in grown[(i + 1)...].allSatisfy { !$0.intersects(grown[i]) } }
    }

    @Test func anOrdinaryGameFillsThePanelWithFactsPicturesAndGames() {
        let plan = plan()
        #expect(plan.sections == [.media, .similar] && plan.facts != nil)
        #expect(plan.media.count >= 2 && plan.similar.count >= 3)
        #expect((plan.similar.map(\.maxY).max() ?? 0) > Self.room(wide: false).maxY - 60, "no empty band at the end")
        // Pictures nearly keep their shape, covers theirs
        #expect(plan.media.allSatisfy { (1.3...2.2).contains($0.width / $0.height) })
        #expect(plan.similar.allSatisfy { abs($0.width / $0.height - 2.0 / 3) < 0.01 })
    }

    /// Whatever a game lacks, the rest fills the panel: more covers without pictures, more pictures without similar games, then the details.
    @Test func whatAGameLacksIsFilledByTheRest() {
        let end = Self.room(wide: false).maxY
        func reach(_ plan: OverviewDuoPlan) -> Double { Double(plan.frames.map(\.maxY).max() ?? 0) }
        let bare = plan(media: 0, similar: 10), alone = plan(similar: 0)
        #expect(bare.similar.count >= 6 && reach(bare) > end - 100)
        #expect(alone.media.count >= 3 && reach(alone) > end - 100)
        #expect(plan(media: 0, similar: 0).sections == [.details])
        #expect(plan().details == nil, "they stay on the page")
        #expect(plan(similar: 2).cards && plan(similar: 2).similar.count == 2)
    }

    /// What is read stays at its place under the page's top while the sections change their sizes or leave for the panel.
    @Test func unfoldingAndClosingAScrolledPageKeepsWhatIsRead() {
        let closed = ["about": CGRect(x: 0, y: 900, width: 596, height: 400), "media": CGRect(x: 0, y: 1300, width: 596, height: 470),
                      "details": CGRect(x: 0, y: 1770, width: 596, height: 600), "links": CGRect(x: 0, y: 2370, width: 596, height: 200)]
        let unfolded = ["about": CGRect(x: 0, y: 960, width: 725, height: 300), "details": CGRect(x: 0, y: 1260, width: 725, height: 500),
                        "links": CGRect(x: 0, y: 1760, width: 725, height: 200)]
        func place(_ scroll: Double, _ old: [String: CGRect], _ new: [String: CGRect]) -> Double? { OverviewDuoPlan.scroll(scroll, line: 150, old: old, new: new) }
        #expect(place(300, closed, unfolded) == 300, "the header")
        #expect(place(950, closed, unfolded) == 960, "the middle of About")
        #expect(place(1400, closed, unfolded) == 1110, "the pictures left: what is under them comes up")
        #expect(place(1770, closed, unfolded).map { abs($0 - (1260 + 125 - 150)) < 0.01 } == true, "a quarter into the details")
        #expect(place(1110, unfolded, closed) == 1620)
        #expect(place(2300, closed, ["about": unfolded["about"]!]) == 1110, "all under it left")
        #expect(place(1050, closed, [:]) == nil, "not laid out yet")
        // The pictures' frame of the closed page is still known while they are on the panel: unfolded it lies over the details
        let stale = unfolded.merging(["media": closed["media"]!]) { now, _ in now }, away: Set = ["media"]
        #expect(OverviewDuoPlan.scroll(1185, line: 150, old: stale, new: closed, away: (away, [])) == 1710, "closing: the details, not the pictures")
        #expect(OverviewDuoPlan.scroll(1400, line: 150, old: closed, new: stale, away: ([], away)) == 1110, "unfolding: they are not there")
    }

    @Test func thePageStandsInItsColumnClearOfTheRailAndTheFold() {
        for duo in Self.duos {
            let stage = duo.stage(in: duo.column), fit = OverviewHeaderFit.duo(OverviewDuoShape(duo)!, stage: stage)
            let end = fit.side + fit.cover + OverviewDuoSize.coverGap(fit.duo) + fit.column
            #expect(abs(end - (stage.width - stage.safe.trailing - fit.side)) < 0.01)
            if let rail = duo.rail { #expect(duo.column.minX + stage.px(end) <= rail.minX) }
            if let fold = duo.fold { #expect(!duo.column.intersects(fold.insetBy(dx: 0.5, dy: 0.5))) }
            // The library sends the cover there before the page is there: it knows the whole screen's stage alone
            if duo.rail != nil {
                let whole = duo.stage(in: duo.main)
                #expect(OverviewMotion.headerSlot(whole, .duo(.rail, stage: whole)) == OverviewMotion.headerSlot(stage, fit))
            }
        }
        let widths = Self.duos.map { OverviewHeaderFit.duo(OverviewDuoShape($0)!, stage: $0.stage(in: $0.column)).cover }
        #expect(widths == [220, 220, 220, 236, 340])
        #expect(Self.duos.map { OverviewDuoShape($0) } == [.rail, .rail, .rail, .clamshell, .tall])
    }

    /// Until the device is open the picture is the closed one.
    @Test func whileTheDeviceOpensThePageIsTheClosedOne() {
        var window = DuoTests.all[1]
        window.unfolded = false
        let held = Duo(window), closed = Self.duos[0]
        #expect(OverviewHeaderFit.duo(.rail, stage: held.stage(in: held.column)) == .duo(.rail, stage: closed.stage(in: closed.column)))
        #expect(held.side == nil)
    }

    /// Only a page nothing of which can glide leaves as a picture: a scrolled one that unfolds, and the upright one that bends. Never where the pose
    /// comes at once.
    @Test func aPageThatCannotGlideIsSwapped() {
        let motion = DuoMotion.current
        defer { DuoMotion.current = motion }
        var window = DuoTests.all[1]
        window.unfolded = false
        let held = Duo(window), open = Self.duos[1], clamshell = Self.duos[3], tall = Self.duos[4], veil = OverviewDuoVeilState()
        func swaps(_ old: Duo, _ now: Duo, scroll: Double = 0) -> Bool {
            veil.shown = old
            return veil.swaps(to: now, scroll: scroll)
        }
        DuoMotion.current = DuoMotion.unfold
        #expect(swaps(held, open, scroll: 300) && !swaps(held, open) && !swaps(open, held, scroll: 300))
        #expect(!swaps(Self.duos[0], open, scroll: 300), "another display: the system's own picture")
        #expect(swaps(tall, clamshell) == (tall.window == clamshell.window))
        DuoMotion.current = nil
        #expect(!swaps(held, open, scroll: 300))
    }

    /// The long notes of a game with few ratings stand in another row once the page is wide; the short ones stay and glide.
    @Test func theRatingsRowIsTheSameInBothPosesWhereItFits() {
        let closed = Self.duos[0].stage(in: Self.duos[0].column), open = Self.open.stage(in: Self.open.column)
        func rows(_ details: GameDetails) -> [Int] {
            let content = OverviewContent(details: details, library: [], region: nil)
            return [(closed, closed.width - closed.safe.trailing), (open, open.width)].map {
                OverviewDuoMeasure.ratingRow(content, width: $0.1 - 2 * Duo.margin, stage: $0.0)
            }
        }
        let sparse = rows(DemoOverview.sparse(3))
        #expect(sparse[0] != sparse[1])
        for row in rows(DemoOverview.complete(1)) + sparse { #expect((0...3).contains(row)) }
    }

    @Test func anItemThePanelHasNoRoomForGivesTheFocusToTheLastOne() {
        let ids = ["ov-facts", "ov-media-0", "ov-media-1", "ov-similar-0"]
        #expect(OverviewDuoOpening.heir(of: "ov-media-7", on: ids) == "ov-media-1" && OverviewDuoOpening.heir(of: "ov-similar-3", on: ids) == "ov-similar-0")
        #expect(OverviewDuoOpening.heir(of: "ov-media-1", on: ids) == nil && OverviewDuoOpening.heir(of: "ov-play", on: ids) == nil)
        #expect(OverviewDuoOpening.heir(of: "ov-similar-3", on: ["ov-facts"]) == nil, "it is on the page")
    }

    /// The tags give way in the order of what they say: the themes first, the first genre and the chips last.
    @Test func tagsLeaveWhenTheColumnHasNoRoom() {
        func fit(_ rows: Int) -> [Int] {
            let left = OverviewDuoMeasure.tags(genres: [140, 170], themes: [150, 190], chips: [150, 124], column: 344, rows: rows)
            return [left.genres, left.themes]
        }
        #expect(fit(4) == [2, 2])
        #expect(fit(3) == [2, 1] || fit(3) == [2, 0])
        #expect(fit(1) == [1, 0])
    }

    @Test func upAndDownStayInThePartTheFocusIsIn() {
        let focus = FocusModel(initial: "page-1")
        focus.register("page-1", frame: CGRect(x: 20, y: 300, width: 160, height: 50)) {}
        focus.register("page-2", frame: CGRect(x: 20, y: 900, width: 340, height: 120)) {}
        focus.register("side-1", frame: CGRect(x: 520, y: 300, width: 270, height: 150)) {}
        focus.register("side-2", frame: CGRect(x: 520, y: 480, width: 90, height: 135)) {}
        focus.register("side-3", frame: CGRect(x: 630, y: 480, width: 90, height: 135)) {}
        let panel: Set<AnyHashable> = ["side-1", "side-2", "side-3"]
        func next(_ id: String, _ direction: FocusDirection) -> String? {
            OverviewDuoOpening.next(id, direction, focus: focus, panel: panel, below: false) as? String
        }
        #expect(next("page-1", .down) == "page-2")
        #expect(next("page-2", .down) == "page-2", "nowhere, not into the panel")
        #expect(next("side-3", .up) == "side-1" && next("side-3", .down) == "side-3")
        #expect(next("page-1", .right) == nil, "crossing is the geometry's")
        focus.nextRow = { id, direction in OverviewDuoOpening.next(id, direction, focus: focus, panel: panel, below: false) }
        #expect(focus.handle(.right) && focus.focused == AnyHashable("side-1"))
    }

    /// Over the clamshell's fold: the page to its end, then the panel, and back to the item the focus left from. What of the page is scrolled
    /// under the panel is never beside it.
    @Test func downFromThePagesEndGoesUnderTheFoldAndUpComesBack() {
        let focus = FocusModel(initial: "page-2")
        focus.register("page-1", frame: CGRect(x: 40, y: 200, width: 160, height: 50)) {}
        focus.register("page-2", frame: CGRect(x: 40, y: 700, width: 200, height: 120)) {}
        focus.register("side-1", frame: CGRect(x: 40, y: 520, width: 280, height: 150)) {}
        focus.register("side-2", frame: CGRect(x: 340, y: 520, width: 280, height: 150)) {}
        focus.restoreFocus(in: "page", items: ["page-1", "page-2"])
        focus.nextRow = { id, direction in OverviewDuoOpening.next(id, direction, focus: focus, panel: ["side-1", "side-2"], below: true) }
        func press(_ command: MenuCommand) -> String? { focus.handle(command); return focus.focused as? String }
        #expect(press(.down) == "side-1")
        #expect(press(.right) == "side-2" && press(.right) == "side-2" && press(.down) == "side-2")
        #expect(press(.up) == "page-2" && press(.right) == "page-2" && press(.up) == "page-1")
    }

    /// The clamshell's first page ends with the whole ratings row, above the page's fade.
    @Test func theClamshellShowsTheRatings() {
        typealias S = OverviewDuoSize
        let duo = Self.duos[3], stage = duo.stage(in: duo.column), fit = OverviewHeaderFit.duo(.clamshell, stage: stage)
        for name in ["Hades", "The Witcher 3: Wild Hunt – Complete Edition", "Warhammer 40,000: Inquisitor – Martyr Ultimate Edition"] {
            let size = OverviewDuoMeasure.title(name, width: fit.column, shape: .clamshell, stage: stage)
            let title = Double(DelosFonts.height(name, DelosFonts.unboundedFont(stage.tpx(size), weight: 700), width: stage.px(fit.column))) / stage.scale
            #expect(title <= S.titleLimit(.clamshell).height, "\(name)")
        }
        let buttons = OverviewSpacing.buttonHeight + S.row(fit), column = S.titleLimit(.clamshell).height + 16 + 40 + buttons
        let area = stage.contentArea(), ratings = 84.0, stats = 65.0
        let end = area.top + max(fit.coverHeight, column) + S.statRow(fit) + stats + S.ratingRow(fit) + ratings
        #expect(end <= stage.height - area.bottom, "\(end) of \(stage.height - area.bottom)")
    }

    /// A box as large as [rect] drawn focused, its ring's band included.
    private static func focused(_ rect: CGRect, ring: Double, scale: Double) -> CGRect {
        let grow = { (size: Double) in size * (scale - 1) / 2 + ring }
        return rect.insetBy(dx: -grow(rect.width), dy: -grow(rect.height))
    }

    /// Unfolded a focused element ends at the content's sides, its ring included, and keeps 24 px to its neighbours: on the page as on the panel.
    @Test func everyRingEndsAtTheContentsSideAndKeepsItsDistance() {
        typealias S = OverviewDuoSize
        for duo in Self.duos.dropFirst() {
            let stage = duo.stage(in: duo.column), fit = OverviewHeaderFit.duo(OverviewDuoShape(duo)!, stage: stage), look = OverviewSpacing.buttonLook
            #expect(fit.side == (duo.rail == nil ? Compact.side * BarZoom.factor : Duo.margin) && fit.unfolded)
            #expect(S.row(fit) - look.reach(OverviewSpacing.buttonHeight) >= 24 && S.statRow(fit) >= S.row(fit))
            #expect(fit.indent >= OverviewSpacing.summaryPad + OverviewSpacing.ring)
            for (width, beside) in [(stage.width - stage.safe.trailing - 2 * fit.side, false), (fit.column, true)] where !beside || duo.rail == nil {
                guard let row = OverviewDuoMeasure.buttons(width: width, rings: true, beside: beside, stage: stage) else { continue }
                let gap = Breathing.rest(OverviewSpacing.buttonsGap), open = Breathing.target(look, size: row.play, rest: gap)
                #expect(row.start + row.play + gap + open + row.settings <= width + 0.01)
                #expect(row.start + row.play + gap + Breathing.target(look, size: row.settings, rest: gap) + row.settings + look.reach(row.settings) <= width + 1, "\(duo.pose)")
                #expect(row.start + (beside ? S.coverGap(fit.duo) - 24 : 0) >= look.reach(row.play) - 1, "\(duo.pose)")
            }
        }
        for wide in [false, true] {
            let size = wide ? Self.lower.size : Self.side, side = wide ? Self.lower.side : Duo.margin
            let room = CGRect(x: side, y: 0, width: size.width - 2 * side, height: size.height - (wide ? Self.lower.bottom : Self.bottom)).insetBy(dx: -0.01, dy: -0.01)
            for media in [1, 2, 3, 4, 6, 11] {
                for similar in [0, 1, 2, 4] {
                    let plan = plan(media: media, similar: similar, wide: wide), what = "\(media) pictures, \(similar) games, wide \(wide)"
                    let rings = plan.media.map { Self.focused($0, ring: 4, scale: OverviewSpacing.mediaScale) }
                        + plan.similar.map { Self.focused($0, ring: 4, scale: OverviewSpacing.similarScale) } + [plan.facts, plan.details].compactMap { $0?.insetBy(dx: -12, dy: -12) }
                    #expect(rings.allSatisfy { room.contains($0) }, "\(what)")
                    let rest = plan.media + plan.similar + [plan.facts, plan.details].compactMap { $0 }
                    for (i, ring) in rings.enumerated() {
                        #expect(rest.indices.allSatisfy { $0 == i || !rest[$0].insetBy(dx: -23.9, dy: -23.9).intersects(ring) }, "\(what)")
                    }
                }
            }
        }
    }

    // MARK: The viewer

    @Test func theViewersControlsKeepOutOfTheFoldAndUnderTheCamera() {
        for duo in Self.duos {
            let area = OverviewViewerDuo.controls(duo), stage = duo.stage(in: area)
            #expect(duo.window.contains(area))
            if let fold = duo.fold { #expect(!area.intersects(fold)) }
            // Mute stands beside the transport inside the dock
            let group = 564.0 + 26 + 72, inside = stage.width - 2 * Duo.margin
            if OverviewViewerDuo.tight(stage.width) { #expect(inside >= group + 2 * 24) }
            let top = OverviewViewerDuo.closeTop(duo, stage: stage), dock = OverviewViewerDuo.dockBottom(duo, stage: stage, hints: true)
            let dockTop = stage.height - dock - OverviewViewerDuo.dock
            #expect(top + 100 <= dockTop, "\(duo.pose)")
            #expect(OverviewViewerDuo.dockBottom(duo, stage: stage, hints: false) <= dock)
        }
        let closed = Self.duos[0], close = OverviewViewerDuo.closeTop(closed, stage: closed.stage(in: closed.window))
        #expect(close * closed.unit >= DuoTests.closed.cameraBottom)
    }

    // MARK: Artwork

    @Test func theArtworkGridHasTwoCoversOrOneBackgroundBesideTheRail() {
        for duo in Self.duos.prefix(3) {
            let stage = duo.stage(in: duo.column), layout = ArtworkDuoLayout(stage: stage, info: duo.side == nil)
            #expect(layout.left + layout.width == stage.width - stage.safe.trailing - Duo.margin)
            #expect(layout.chip < layout.tabs && layout.tabs < layout.strip && layout.strip < layout.grid && layout.grid < layout.info)
            #expect(layout.info + ArtworkLayout.infoHeight <= stage.height - stage.safe.bottom)
            for (tab, columns) in [(ArtworkTab.cover, 2), (.wide, 2), (.hero, 1), (.logo, 2)] {
                let grid = ArtworkDuoLayout.grid(tab, width: layout.width, viewport: layout.viewport)
                #expect(grid.columns == columns)
                #expect(Double(columns) * grid.tileWidth + Double(columns - 1) * grid.gapX <= layout.width + 0.01)
                #expect(grid.rowRoom <= layout.viewport, "a focused row shows whole: \(tab)")
            }
        }
    }

    @Test(arguments: [false, true]) func theArtworkBoardShowsAllFourPicturesAndTheCard(wide low: Bool) {
        let size = low ? Self.lower.size : Self.side, bottom = low ? Self.lower.bottom : Self.bottom, margin = low ? Self.lower.side : Duo.margin
        let board = ArtworkDuoBoard(size: size, side: margin, bottom: bottom, card: 304, wide: low)
        let parts = [board.hero, board.cover, board.wide, board.logo, board.card]
        let room = CGRect(x: margin, y: 0, width: size.width - 2 * margin, height: size.height - bottom).insetBy(dx: -0.01, dy: -0.01)
        for (i, part) in parts.enumerated() {
            #expect(room.contains(part) && part.height > 100)
            #expect(Self.apart(parts, by: ArtworkDuoBoard.gap))
            if part != board.card { #expect(room.contains(Self.focused(part, ring: 4, scale: 1.03)), "\(i)") }
        }
        #expect(abs(board.card.maxY - (size.height - bottom)) <= (low ? OverviewDuoSize.sideReach : 0) + 0.01, "it ends where the screen beside it does")
        #expect(abs(board.cover.width / board.cover.height - ArtworkTab.cover.ratio) < 0.001 && abs(board.logo.maxY - board.cover.maxY) < 0.01)
        #expect(abs(board.wide.width / board.wide.height - ArtworkTab.wide.ratio) < 0.001 && abs(board.hero.width / board.hero.height - ArtworkTab.hero.ratio) < 0.02)
    }

    /// The grid's resting line moves with the pose: a row brought into view again after it goes to the new one, not to the first pose's.
    @Test func theGridRevealsAtThePosesOwnLine() {
        let reveal = FocusReveal()
        var asked: [Double?] = []
        reveal.anchor = 37.5
        reveal.attach { _, _, anchor, _ in asked.append(anchor) }
        reveal.reveal("art-1", frame: .zero, animated: true, current: { .zero })
        reveal.anchor = 46
        reveal.viewportResized()
        #expect(asked == [37.5, 46])
    }

    /// The focus on the board (or a tab) leaves the picture it shows alone; other devices describe the first choice then, as before.
    @Test func theBoardKeepsTheLastTile() {
        #expect(ArtworkScreen.isTile("art-12") && ArtworkScreen.isTile(ArtworkScreen.noneID))
        #expect(!ArtworkScreen.isTile(AnyHashable(ArtworkDuoSide.slotID(.cover))) && !ArtworkScreen.isTile(AnyHashable(ArtworkScreen.tabID(.cover))))
        #expect(!ArtworkScreen.isTile(AnyHashable(ArtworkScreen.searchID)) && !ArtworkScreen.isTile(nil))
    }

    @Test func theArtworkTabsStandInTheMiddleOrScroll() {
        let fits = ArtworkDuoLayout.placeTabs(rowWidth: 400, left: 36, width: 596), wide = ArtworkDuoLayout.placeTabs(rowWidth: 900, left: 36, width: 596)
        #expect(!fits.scrolls && fits.x + 200 == 36 + 298)
        #expect(wide.scrolls && wide.width == 596 + 2 * ShoulderLabel.outset)
    }

    /// The count of the pictures reads on its plate in every palette and theme.
    @Test func theArtworksCountReads() {
        for palette in Palette.allCases {
            for dark in [true, false] {
                let colors = DelosColors(palette: palette, dark: dark)
                for tint in [colors.accent, colors.accent2] {
                    let count = ArtworkFilterStrip.count(colors, tint: tint)
                    let ratio = Legibility.contrast(Legibility.luminance(count.text), Legibility.luminance(count.plate))
                    #expect(ratio >= Legibility.minContrast - 0.001, "\(palette) dark=\(dark): \(ratio)")
                }
            }
        }
    }
}
