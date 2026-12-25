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
    private static let bottom = open.stage(in: open.side!).safe.bottom

    private func plan(facts: Double? = 349, media: Int = 11, similar: Int = 4, details: Double? = 480) -> OverviewDuoPlan {
        OverviewDuoPlan.of(size: Self.side, bottom: Self.bottom, facts: facts, media: media, similar: similar, details: details)
    }

    /// Every mix of long and short facts, few and many pictures and games: all of it on the half, nothing over anything else.
    @Test func theLeftHalfsPartsNeverLeaveItAndNeverOverlap() {
        let room = CGRect(x: Duo.margin, y: OverviewDuoSize.sideTop, width: Self.side.width - 2 * Duo.margin,
                          height: Self.side.height - Self.bottom - OverviewDuoSize.sideTop).insetBy(dx: -0.01, dy: -0.01)
        for facts in [nil, 139, 244, 349, 470, 700, 1200] as [Double?] {
            for media in [0, 1, 2, 3, 4, 5, 6, 11, 40] {
                for similar in [0, 1, 2, 3, 4, 5, 10] {
                    for details in [nil, 300, 900] as [Double?] {
                        let plan = plan(facts: facts, media: media, similar: similar, details: details), frames = plan.frames
                        let what = "facts \(facts ?? 0), \(media) pictures, \(similar) games, details \(details ?? 0)"
                        #expect(frames.allSatisfy { room.contains($0) }, "\(what)")
                        #expect(plan.media.count <= media && plan.similar.count <= similar, "\(what)")
                        for (i, a) in frames.enumerated() {
                            #expect(frames[(i + 1)...].allSatisfy { !$0.insetBy(dx: -OverviewDuoSize.tileGap / 2 + 0.01, dy: -OverviewDuoSize.tileGap / 2 + 0.01)
                                .intersects(a.insetBy(dx: -OverviewDuoSize.tileGap / 2 + 0.01, dy: -OverviewDuoSize.tileGap / 2 + 0.01)) }, "\(what)")
                        }
                        // The headings have their room under what is above them
                        for tiles in [plan.media, plan.similar] {
                            guard let heading = OverviewDuoPlan.heading(over: tiles, width: 1) else { continue }
                            let above = frames.filter { $0.maxY <= heading.maxY }.map { Double($0.maxY) }.max() ?? OverviewDuoSize.sideTop
                            #expect(heading.minY >= above + (above == OverviewDuoSize.sideTop ? 0 : OverviewDuoSize.blockGap) - 0.01, "\(what)")
                        }
                    }
                }
            }
        }
    }

    @Test func anOrdinaryGameFillsTheHalfWithFactsPicturesAndGames() {
        let plan = plan()
        #expect(plan.sections == [.media, .similar] && plan.facts != nil)
        #expect(plan.media.count >= 3 && plan.similar.count >= 3)
        #expect((plan.similar.map(\.maxY).max() ?? 0) > Self.side.height - Self.bottom - 60, "no empty band at the end")
        // Pictures nearly keep their shape, covers theirs
        #expect(plan.media.allSatisfy { (1.3...2.1).contains($0.width / $0.height) })
        #expect(plan.similar.allSatisfy { abs($0.width / $0.height - 2.0 / 3) < 0.01 })
    }

    /// Whatever a game lacks, the rest fills the half: more covers without pictures, more pictures without similar games, then the details.
    @Test func whatAGameLacksIsFilledByTheRest() {
        let end = Self.side.height - Self.bottom
        func reach(_ plan: OverviewDuoPlan) -> Double { Double(plan.frames.map(\.maxY).max() ?? 0) }
        let bare = plan(media: 0, similar: 10), alone = plan(similar: 0)
        #expect(bare.similar.count >= 6 && reach(bare) > end - 100)
        #expect(alone.media.count >= 3 && reach(alone) > end - 100)
        #expect(plan(media: 0, similar: 0).sections == [.details])
        #expect(plan().details == nil, "they stay on the page")
        #expect(plan(similar: 2).cards && plan(similar: 2).similar.count == 2)
    }

    /// What leaves the page for the left half leaves the text that is read where it was, and closing brings it back there.
    @Test func openingAndClosingAScrolledPageKeepsWhatIsRead() {
        let media = CGRect(x: 0, y: 1130, width: 600, height: 470), similar = CGRect(x: 0, y: 2330, width: 600, height: 530)
        for scroll in [0.0, 500, 1700, 3000] {
            let opened = OverviewDuoPlan.scroll(scroll, leaving: [media, similar], line: 150)
            #expect(opened == (scroll < 900 ? scroll : scroll < 2000 ? scroll - 470 : scroll - 1000))
            #expect(OverviewDuoPlan.scroll(opened, returning: [similar, media], line: 150) == scroll)
        }
    }

    @Test func theFirstPageIsTheSameClosedAndOpen() {
        let fits = Self.duos.prefix(3).map { OverviewHeaderFit.duo(.rail, stage: $0.stage(in: $0.main)) }
        #expect(Set(fits.map(\.column)).count == 1 && fits.allSatisfy { $0 == fits[0] })
        // Clear of the rail
        #expect(fits[0].side + fits[0].cover + OverviewDuoSize.coverGap + fits[0].column == 815.5 - 147 - Duo.margin)
        let slots = Self.duos.prefix(3).map { OverviewMotion.headerSlot($0.stage(in: $0.main), fits[0]) }
        #expect(Set(slots.map(\.minX)).count == 1 && Set(slots.map(\.minY)).count == 1)
        #expect(Self.duos.map { OverviewDuoShape($0) } == [.rail, .rail, .rail, .clamshell, .tall])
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

    @Test func upAndDownStayInTheHalfTheFocusIsIn() {
        let focus = FocusModel(initial: "page-1")
        focus.register("page-1", frame: CGRect(x: 520, y: 300, width: 160, height: 50)) {}
        focus.register("page-2", frame: CGRect(x: 520, y: 900, width: 340, height: 120)) {}
        focus.register("left-1", frame: CGRect(x: 20, y: 300, width: 270, height: 150)) {}
        focus.register("left-2", frame: CGRect(x: 20, y: 480, width: 90, height: 135)) {}
        focus.register("left-3", frame: CGRect(x: 130, y: 480, width: 90, height: 135)) {}
        let left: Set<AnyHashable> = ["left-1", "left-2", "left-3"]
        func next(_ id: String, _ direction: FocusDirection) -> String? { OverviewDuoOpening.next(id, direction, focus: focus, left: left) as? String }
        #expect(next("page-1", .down) == "page-2")
        #expect(next("page-2", .down) == "page-2", "nowhere, not into the left half")
        #expect(next("left-3", .up) == "left-1" && next("left-3", .down) == "left-3")
        #expect(next("page-1", .left) == nil, "crossing is the geometry's")
        focus.nextRow = { id, direction in OverviewDuoOpening.next(id, direction, focus: focus, left: left) }
        #expect(focus.handle(.left) && focus.focused == AnyHashable("left-1"))
    }

    /// The clamshell's first page ends with the whole ratings row, above the page's fade.
    @Test func theClamshellShowsTheRatings() {
        typealias S = OverviewDuoSize
        let duo = Self.duos[3], stage = duo.stage(in: duo.main), fit = OverviewHeaderFit.duo(.clamshell, stage: stage)
        let line = { (font: Double) in Double(DelosFonts.height("M", DelosFonts.figtreeFont(stage.tpx(font), weight: 700), width: 1000)) / stage.scale }
        for name in ["Hades", "The Witcher 3: Wild Hunt – Complete Edition", "Warhammer 40,000: Inquisitor – Martyr Ultimate Edition"] {
            let size = OverviewDuoMeasure.title(name, width: fit.column, shape: .clamshell, stage: stage)
            let title = Double(DelosFonts.height(name, DelosFonts.unboundedFont(stage.tpx(size), weight: 700), width: stage.px(fit.column))) / stage.scale
            #expect(title <= S.titleLimit(.clamshell).height, "\(name)")
        }
        let buttons = OverviewSpacing.buttonHeight + S.row - 8, column = line(17) + 12 + S.titleLimit(.clamshell).height + 16 + 40 + buttons
        let area = stage.contentArea(), ratings = 84.0, stats = 65.0
        let end = area.top + max(fit.coverHeight, column) + S.statRow(.clamshell) + stats + S.statRow(.clamshell) + ratings
        #expect(end <= stage.height - area.bottom, "\(end) of \(stage.height - area.bottom)")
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
            let stage = duo.stage(in: duo.main), layout = ArtworkDuoLayout(stage: stage)
            #expect(layout.left + layout.width == stage.width - stage.safe.trailing - Duo.margin)
            #expect(layout.chip < layout.tabs && layout.tabs < layout.strip && layout.strip < layout.grid && layout.grid < layout.info)
            #expect(layout.info + ArtworkLayout.infoHeight <= stage.height - stage.safe.bottom)
            for (tab, columns) in [(ArtworkTab.cover, 2), (.wide, 2), (.hero, 1), (.logo, 2)] {
                let grid = ArtworkDuoLayout.grid(tab, width: layout.width)
                #expect(grid.columns == columns)
                #expect(Double(columns) * grid.tileWidth + Double(columns - 1) * grid.gapX <= layout.width + 0.01)
                #expect(grid.rowRoom <= layout.viewport, "a focused row shows whole: \(tab)")
            }
        }
    }

    @Test func theArtworkBoardShowsAllFourPicturesAndTheCard() {
        let board = ArtworkDuoBoard(size: Self.side, bottom: Self.bottom, card: 304)
        let parts = [board.hero, board.cover, board.wide, board.logo, board.card]
        let room = CGRect(x: Duo.margin, y: 0, width: Self.side.width - 2 * Duo.margin, height: Self.side.height - Self.bottom).insetBy(dx: -0.01, dy: -0.01)
        for (i, part) in parts.enumerated() {
            #expect(room.contains(part) && part.height > 100)
            #expect(parts[(i + 1)...].allSatisfy { !$0.insetBy(dx: -11.9, dy: -11.9).intersects(part.insetBy(dx: -11.9, dy: -11.9)) })
        }
        #expect(abs(board.cover.width / board.cover.height - ArtworkTab.cover.ratio) < 0.001 && board.logo.maxY == board.cover.maxY)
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
