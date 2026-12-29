import DelosData
import SwiftUI
import Testing
@testable import DelosUI

/// The 16:9 home (`HomeStandardInfoTest` of DELOS for Android): the logo is centred between the status bar and the info row, and
/// the row keeps its distance from the focused cover's ring; where that box is lower than the title, the gap under the title gives
/// way (U2), then the title and the info row share one band (B+).
@Suite struct HomeStandardInfoTests {
    private typealias H = HomeLayout

    private func close(_ a: Double, _ b: Double, _ tolerance: Double = 0.01) -> Bool { abs(a - b) <= tolerance }

    /// Stage heights of the shapes the home runs on at full size, at every interface size (the width does not change the home's heights).
    private var heights: [Double] {
        let panels = TestPanels.standard + [TestPanel(name: "20:9 low", widthPx: 2400, heightPx: 1080, dpi: 400),
                                            TestPanel(name: "2608 x 1200 phone", widthPx: 2608, heightPx: 1200, dpi: 440)]
        var seen: [Double] = []
        // Without a tablet's room (the Odin at 80 % is 2400 × 1350: aTabletGrowsTheRowAndFillsTheBandAboveIt)
        for stage in panels.flatMap({ panel in TestPanels.sizes.map { panel.stage($0) } })
            where !stage.compact && !seen.contains(stage.height) && H.tablet(stageWidth: Stage.designWidth, stageHeight: stage.height) == nil {
            seen.append(stage.height)
        }
        return seen
    }

    @Test func aTabletGrowsTheRowAndFillsTheBandAboveIt() {
        // The prototype's 11 in iPad Pro at 120 % and 145 % of the Odin's size (build/tablet-proto, Home A), and the 13 in and 11 in
        // iPads as they are, their status bar and home indicator included
        let stages = TestPanels.tablets.map { (name: "\($0.width) × \($0.height)", width: $0.width, height: $0.height, top: 0.0, bottom: 0.0) }
            + TestPanels.appleTablets.map { panel in
                let s = panel.stage()
                return (name: panel.name, width: s.width, height: s.height, top: s.safe.top, bottom: s.safe.bottom)
            }
        for s in stages {
            let t = H.tablet(stageWidth: s.width, stageHeight: s.height, safeTop: s.top, safeBottom: s.bottom)
            #expect(t != nil, "\(s.name)")
            guard let t else { continue }
            #expect(H(safeTop: s.top, stageHeight: s.height, safeBottom: s.bottom, stageWidth: s.width).tablet == t, "\(s.name)")
            // The covers × the room share, never over the cap (L7 / L15)
            let area = ContentArea(stageHeight: s.height, safeTop: s.top, safeBottom: s.bottom, header: .statusBar, footer: .hintBar)
            #expect(close(RoomShare.of(stageWidth: s.width, areaHeight: area.height, cap: RoomShare.coverCap), t.coverScale, 1e-9), "\(s.name)")
            #expect(t.coverScale > 1 && t.coverScale <= RoomShare.coverCap, "\(s.name)")
            // The band runs from the content area's top to the info row's gap above the grown cover's ring, and holds the left column
            #expect(close(area.top, t.bandTop), "\(s.name)")
            #expect(close(H.ringTop(stageHeight: s.height, safeBottom: s.bottom, scale: t.coverScale) - H.infoRingGap, t.bandTop + t.band), "\(s.name)")
            #expect(t.lines == H.aboutLines, "\(s.name)")
            #expect(t.titleBox >= H.titleNeed - 0.01 && t.titleBox <= H.titleBoxMax, "\(s.name)")
            #expect(t.titleBox + 2 * H.tabletGap + HomeCompact.blockHeight + Double(t.lines) * H.aboutLine <= t.band + 0.01, "\(s.name)")
            // The right column is DETAILS_WIDTH wide, less only where the room beside the left column is less (it ends at the content's
            // end; the gap between the columns grows where the stage is wider)
            let room = s.width - 2 * H.side - t.column - H.columnsGap
            #expect(close(min(H.detailsWidth, room), t.details), "\(s.name)")
            #expect(t.details > 0, "\(s.name)")
        }
        // The prototype's stages have the full title box
        for (width, height) in TestPanels.tablets { #expect(H.tablet(stageWidth: width, stageHeight: height)?.titleBox == H.titleBoxMax) }
        // Never on the Odin, a phone or Thor (TestPanels.notTablet; a compact stage has the compact home)
        for (panel, sizes) in TestPanels.notTablet {
            for size in sizes {
                let stage = panel.stage(size)
                if !stage.compact { #expect(H.tablet(stageWidth: stage.width, stageHeight: stage.height) == nil, "\(panel) at \(size)") }
            }
        }
        // Nor on the iPad mini or an iPhone (Automatic and larger)
        for panel in TestPanels.appleNotTablets {
            for size in [1.0, 1.2] {
                let s = panel.stage(size)
                #expect(s.compact || H.tablet(stageWidth: s.width, stageHeight: s.height, safeTop: s.safe.top, safeBottom: s.safe.bottom) == nil,
                        "\(panel) at \(size)")
            }
        }
    }

    @Test func theRightColumnKeepsItsWidthAndEndsAtTheContentEnd() {
        // The prototype's stages (build/tablet-proto, Home A): the column is the room beside the left one, 788 on the 2405 wide stage
        #expect(abs(H.tablet(stageWidth: 2405, stageHeight: 1680)!.details - H.detailsWidth) < 0.5)
        #expect(close(H.tablet(stageWidth: 1990, stageHeight: 1390)!.details, 1990 - 2 * H.side - min(H.columnMax, (1990 - 2 * H.side) * H.columnShare) - H.columnsGap))
        // The iPad Pro 13 and Air 11 at every interface size where they take variant A: the ratings and the facts card keep one column
        // width, never wider than the prototype's however wide the stage, and never closer than the columns' gap to the left column
        var capped = 0
        for panel in TestPanels.appleTablets {
            for size in TestPanels.sizes {
                let s = panel.stage(size)
                guard !s.compact, let t = H.tablet(stageWidth: s.width, stageHeight: s.height, safeTop: s.safe.top, safeBottom: s.safe.bottom)
                else { continue }
                let room = s.width - 2 * H.side - t.column - H.columnsGap
                #expect(close(min(H.detailsWidth, room), t.details), "\(panel) at \(size)")
                #expect(t.details > 0 && t.details <= H.detailsWidth, "\(panel) at \(size)")
                if t.details == H.detailsWidth { capped += 1 }
            }
        }
        // The iPad Pro 13 at a smaller interface size has more room than the column: its card keeps the prototype's width and the left
        // column takes the rest, columnsGap from it (owner, 2026-12-21)
        let pro = TestPanels.iPadPro13.stage(0.8)
        let wide = H.tablet(stageWidth: pro.width, stageHeight: pro.height, safeTop: pro.safe.top, safeBottom: pro.safe.bottom)
        #expect(wide?.details == H.detailsWidth)
        #expect(wide.map { close($0.column, pro.width - 2 * H.side - H.columnsGap - $0.details) } == true)
        #expect(capped >= 1)
    }

    @Test func aTVShowsTheWholeRightColumn() throws {
        // Android's TV (960 × 540 dp at .8): 2400 × 1350, where the covers give up some of their growth for the ratings and all of the facts
        let android = try #require(H.tablet(stageWidth: 2400, stageHeight: 1350))
        #expect(android.band >= H.detailsNeed && android.coverScale >= 1 && android.coverScale < RoomShare.coverCap)
        #expect(android.lines == H.aboutLines)
        // Apple TV: the same inside its title-safe area, with its smallest text
        let stage = TestPanels.appleTV()
        let tablet = try #require(HomeMetrics(stage: stage).tablet)
        #expect(close(stage.textStagePx(0), 24) && H.detailsNeed(textFloor: 24) > H.detailsNeed && close(H.detailsNeed(textFloor: 0), H.detailsNeed))
        #expect(tablet.band >= H.detailsNeed(textFloor: stage.textStagePx(0)), "band \(tablet.band)")
        #expect(tablet.coverScale >= 1 && tablet.lines == H.aboutLines && tablet.details == H.detailsWidth)
        // Both columns end inside the title-safe area
        #expect(close(tablet.column + H.columnsGap + tablet.details, stage.width - stage.safe.leading - stage.safe.trailing - 2 * H.side))
    }

    #if os(macOS)
    /// Laid out for real on Apple TV's stage: the ratings on one line, six facts and one of them on two lines fit the band whole; where
    /// the ratings take a second line two rows of facts still do.
    @MainActor @Test func theRightColumnFitsItsBandOnAppleTV() throws {
        _ = DelosFonts.register()
        let stage = TestPanels.appleTV(), tablet = try #require(HomeMetrics(stage: stage).tablet)
        func height(_ descriptors: [String], rows: Int) throws -> Double {
            let details = GameDetails(
                id: 1, name: "Hollow Meridian", firstReleaseDate: 1_758_153_600, rating: 82, ratingCount: 1284, criticRating: 86, criticRatingCount: 42,
                companies: [.init(name: "Driftlight Studios and Northvale Interactive", developer: true), .init(name: "Northvale", publisher: true),
                            .init(name: "Glasswork", porting: true)],
                ageRatings: [.init(organization: "PEGI", rating: "18", descriptors: descriptors)], franchises: ["Meridian"], engines: ["Unreal Engine 5"])
            let content = OverviewContent(details: details, library: [], region: "CZ")
            #expect(content.facts.count == 6)
            let column = VStack(alignment: .leading, spacing: stage.px(H.detailsGap)) {
                HeaderRatings(content: content, active: true)
                FactsCard(facts: content.facts, rows: rows).frame(maxWidth: .infinity, alignment: .leading)
            }
            let size = ImageRenderer(content: column.frame(width: stage.px(tablet.details)).environment(\.stage, stage)).nsImage?.size
            return Double(try #require(size).height) / stage.scale
        }
        let whole = try height(["Violence"], rows: 3)
        #expect(whole <= tablet.band, "\(whole) of \(tablet.band)")
        let long = ["Blood and Gore", "Intense Violence", "Strong Language"]
        let (all, two) = (try height(long, rows: 3), try height(long, rows: 2))
        #expect(all > tablet.band && two <= tablet.band, "\(all), \(two) of \(tablet.band)")
    }
    #endif

    @Test func aLowTabletBandGivesUpTheLogosRoomBeforeTheDescription() {
        // A 16:10 11 in tablet at 145 % (2052 × 1283): the title box gives way to what the title needs, the description keeps its lines
        let t = H.tablet(stageWidth: 2052, stageHeight: 1283)!
        #expect(t.titleBox < H.titleBoxMax && t.titleBox >= H.titleNeed - 0.01, "box \(t.titleBox)")
        #expect(t.lines == H.aboutLines)
        #expect(close(t.band, t.titleBox + 2 * H.tabletGap + HomeCompact.blockHeight + Double(t.lines) * H.aboutLine))
    }

    /// The status bar's visible content, zoomed by ``BarZoom``.
    private let statusBottom = (Compact.statusBar - ScreenInsets.statusBarInset) * BarZoom.defaultFactor

    @Test func theFocusedRingEndsAtTheContentAreasBottom() {
        // The covers (90 px under the row's top, 450 high) and their focused ring end 56 px above the hint glyphs (L1), which stands on
        // the cutout
        let ring = HomeCompact.ringReach(HomeCompact.coverHeight)
        #expect(close(1080 - (Compact.hintBar - ScreenInsets.hintBarInset) * BarZoom.defaultFactor - ScreenInsets.gapBottom,
                      H.rowTop() + H.rowPad + HomeCompact.coverHeight + ring, 0.001))
        #expect(close(H.rowTop() - 30, H.rowTop(safeBottom: 30), 0.001))
    }

    @Test func theRowKeepsItsDistanceFromTheBottomOnATallerStage() {
        // A 4:3 stage is 1920 × 1440: the row moves down by the extra 360 px, so the covers end as far above the bottom as at 1080
        #expect(close(H.rowTop() + 360, H.rowTop(stageHeight: 1440), 0.001))
        #expect(close(1440 - H.rowTop(stageHeight: 1440), 1080 - H.rowTop(), 0.001))
        // The title box keeps its size and the info row stays the same distance above the covers
        let tall = H(stageHeight: 1440), wide = H()
        #expect(tall.titleBox == 200)
        #expect(close(H.infoTop() + 360, H.infoTop(stageHeight: 1440), 0.001))
        #expect(wide.infoHeight == tall.infoHeight)
    }

    @Test func aLowerWideStageMovesTheRowUpAndKeepsTheTitleClearOfTheBar() {
        // A 2608 × 1200 phone is a 2205 × 1015 stage: the full-size covers end as far above the bottom as at 1080, and the title box
        // shrinks before it would touch the status bar or the row; so on every standard stage at every interface size
        for height in heights {
            #expect(close(height - H.rowTop(stageHeight: height), 1080 - H.rowTop(), 0.001), "\(height)")
            let l = H(stageHeight: height)
            #expect(l.titleTop - statusBottom >= ScreenInsets.gapTop - 0.01, "\(height)")
            #expect(l.titleGap >= HomeCompact.gapTitle - 0.01, "\(height)")
            #expect(l.titleBox > 0, "\(height)")
        }
    }

    @Test func theLogoIsCentredWithTheLeastAirAboveAndUnder() {
        for height in heights {
            let l = H(stageHeight: height)
            if l.inkCentred || l.beside { continue }
            // Centred: the same gap from the status bar to the box and from the box to the row
            #expect(close(l.titleTop - statusBottom, l.titleGap), "\(height)")
            #expect(close(H.infoTop(stageHeight: height), l.titleTop + l.titleBox + l.titleGap), "\(height)")
            // The logo's box keeps the content area's gap from the bar (L1) and, centred, from the row
            #expect(l.titleGap >= ScreenInsets.gapTop - 0.01, "\(height)")
            #expect(l.titleGap >= HomeCompact.gapTitle - 0.01, "\(height)")
        }
    }

    /// The logo's box gives up what the content area's gaps take: at 1080 it is 117 with the zoomed bars (a layout variant is needed
    /// below, L6); the 4:3 stage keeps the full 200.
    @Test func theLogoKeepsItsFullSizeWhereTheRoomHoldsItAndTheGaps() {
        #expect(close(H.infoTop() - statusBottom - 2 * ScreenInsets.gapTop, H().titleBox))
        #expect(close(H().titleBox, 116.95))
        for height in heights {
            let l = H(stageHeight: height)
            if !l.inkCentred && !l.beside {
                #expect(close(min(200, H.infoTop(stageHeight: height) - statusBottom - 2 * ScreenInsets.gapTop), l.titleBox), "\(height)")
            }
        }
        #expect(H(stageHeight: 1440).titleBox == 200)
        #expect(H.titleBoxMax - 2 * H.logoPad == 180)
    }

    @Test func theInfoRowClearsTheFocusedRing() {
        for height in heights {
            let l = H(stageHeight: height)
            if l.beside { continue }
            let clearance = H.ringTop(stageHeight: height) - (H.infoTop(stageHeight: height) + l.infoHeight)
            #expect(clearance >= HomeCompact.gapChips, "\(height)")
            #expect(close(l.infoHeight, HomeCompact.blockHeight), "\(height)")
        }
    }

    @Test func aCutoutShrinksTheBoxOnlyWhenTheRoomIsUsedUp() {
        let l = H(safeTop: 10)
        #expect(l.titleBox < 200 && l.titleBox > 0)
        #expect(close(l.titleGap, ScreenInsets.gapTop))
    }

    /// Stages 1030 and 1040 high: U2.
    private let u2 = [1030.0, 1040.0]

    /// The lowest standard stages (960 is where a stage stops being compact): B+, with the zoomed bars also 20:9 at 2233 × 1005, 16:10
    /// at the largest interface size (1600 × 1000) and a 2608 × 1200 phone (2205 × 1015).
    private var band: [Double] {
        [960, 975, 1005, TestPanels.sixteenTen.stage(1.2).height, TestPanel(name: "2608 x 1200 phone", widthPx: 2608, heightPx: 1200, dpi: 440).stage().height]
    }

    @Test func todaysLayoutStaysWhereItsBoxHoldsTheTitle() {
        // 16:9 (box 117, the title needs 100) is today's home, unchanged; so is every taller stage
        #expect(!H().beside)
        #expect(!H().inkCentred)
        for height in heights.filter({ $0 >= 1080 }) + [1440] {
            let l = H(stageHeight: height)
            #expect(!(l.beside || l.inkCentred), "\(height)")
            #expect(l.titleBox >= H.titleNeed, "\(height) box \(l.titleBox)")
        }
    }

    @Test func eachShapeHasItsLayout() {
        // Under about 1063 U2, the title at its full size; under about 1015 even the floor of the gap under the title is not enough, B+
        #expect(min(200, H.infoTop() - statusBottom - 2 * ScreenInsets.gapTop) >= H.titleNeed)
        for height in u2 {
            let l = H(stageHeight: height)
            #expect(!l.beside && l.inkCentred, "\(height)")
            #expect(close(l.titleBox, H.titleNeed), "\(height)")
        }
        for height in band { #expect(H(stageHeight: height).beside, "\(height)") }
    }

    @Test func u2GivesWayOnlyTheGapUnderTheTitle() {
        // The content area's gap above the box stays, the gap under it keeps its floor, and the info row stands where today's would
        for height in u2 {
            let l = H(stageHeight: height)
            #expect(close(l.titleTop - statusBottom, ScreenInsets.gapTop), "\(height)")
            #expect(l.titleGap >= HomeCompact.gapTitle - 0.01 && l.titleGap < ScreenInsets.gapTop, "\(height)")
            #expect(close(H.infoTop(stageHeight: height), l.titleTop + l.titleBox + l.titleGap), "\(height)")
            #expect(close(l.infoHeight, HomeCompact.blockHeight, 0.001), "\(height)")
        }
        // Where B+ takes over, U2's gap would be under its floor
        for height in band {
            let room = H.infoTop(stageHeight: height) - statusBottom
            #expect(room - ScreenInsets.gapTop - H.titleNeed < HomeCompact.gapTitle, "\(height)")
        }
    }

    /// Long names in em at their home size: the advances of unbounded.ttf at weight 700 and the title's -0.01 em letter spacing
    /// (fontTools, no kerning).
    private let longTitles: [String: Double] = [
        "Star Wars Jedi: Fallen Order": 17.424, "The Witcher 3: Wild Hunt": 15.287, "Red Dead Redemption 2": 14.765, "Cyberpunk 2077": 10.31,
    ]

    @Test func aLongTitleIsNotCutUnderTheTitle() {
        // U2 gives the title the stage's width less the 150 px sides: every long name fits whole wherever U2 is used; beside the info row
        // (B+) it would have only 900 and be shortened
        for (width, height) in [(2205.0, 1030.0), (1920, 1040)] {
            #expect(!H(stageHeight: height).beside)
            let room = width - 2 * H.side
            for (name, em) in longTitles { #expect(em * H.titleSize(name, compact: false) <= room, "\(name) on \(width) x \(height)") }
        }
        #expect(17.424 * H.titleSize("Star Wars Jedi: Fallen Order", compact: false) > H.titleMaxBeside)
    }

    @Test func besideTheTitleAndTheInfoRowFitTheBand() {
        // The band runs from the content area's top to the info gap above the focused ring; the box (≤ 200) holds the title's ink and
        // a logo's air, the two-line info row is centred on it, and neither leaves the band
        for height in band {
            let l = H(stageHeight: height)
            let top = statusBottom + ScreenInsets.gapTop
            let bottom = H.ringTop(stageHeight: height) - H.infoRingGap
            let block = max(l.titleBox, l.infoHeight)
            #expect(l.titleBox >= H.titleNeed && l.titleBox <= H.titleBoxMax, "\(height)")
            #expect(close(l.infoHeight, HomeCompact.infoHeight(above: true), 0.001), "\(height)")
            #expect(l.titleTop >= top - 0.01, "\(height)")
            #expect(l.titleTop + block <= bottom + 0.01, "\(height)")
            // The title box is centred in the band (the two-line info row, where taller, centred on the box)
            let boxTop = l.titleTop + (block - l.titleBox) / 2
            #expect(close(boxTop - top, bottom - (boxTop + l.titleBox)), "\(height)")
        }
    }
}
