import Testing
@testable import DelosUI

/// Home on a compact stage (`HomeCompactLayoutTest` of DELOS for Android): the gaps hold on every compact stage, the
/// covers keep their ratio and a second game shows.
@Suite struct HomeCompactLayoutTests {
    private typealias C = HomeCompact
    /// The compact stages of the handhelds at the Automatic size: Thor bottom, RG DDS top and bottom, Retroid Pocket Mini, a 1:1 panel,
    /// Pocket Micro.
    private let handhelds: [(Double, Double)] = [(1099, 957), (1488, 893), (1191, 893), (1108, 831), (1051, 1051), (1082, 722)]

    /// Every compact stage of the handhelds and the standard panels at every interface size (a larger interface makes the Odin's stage
    /// compact).
    private var stages: [(Double, Double)] {
        (TestPanels.all + [TestPanel(name: "RG DDS top", widthPx: 1200, heightPx: 720, dpi: 300), TestPanel(name: "RG DDS bottom", widthPx: 960, heightPx: 720, dpi: 300)])
            .flatMap { panel in TestPanels.sizes.map { panel.stage($0) } }.filter(\.compact).map { ($0.width, $0.height) }
    }

    private func close(_ a: Double, _ b: Double, _ tolerance: Double = 0.01) -> Bool { abs(a - b) <= tolerance }

    @Test func theBlocksFollowEachOtherFromTheStatusBarToTheHintBar() {
        for stage in stages { do {
            let l = C.layout(stageWidth: stage.0, stageHeight: stage.1)
            // The bars' visible content, zoomed by BarZoom
            #expect(close(l.statusBottom, (Compact.statusBar - ScreenInsets.statusBarInset) * BarZoom.defaultFactor))
            #expect(close(l.hintTop, stage.1 - (Compact.hintBar - ScreenInsets.hintBarInset) * BarZoom.defaultFactor))
            #expect(l.statusBottom <= l.titleTop && l.titleBottom <= l.infoTop && l.infoBottom <= l.coverTop && l.coverBottom <= l.hintTop)
            let used = l.statusGap + l.titleBox + l.titleGap + l.infoHeight + l.chipsGap + 2 * l.ringReach + l.coverHeight + l.hintGap
            #expect(close(l.hintTop - l.statusBottom, used, 0.05))
        } }
    }

    @Test func theGapsTheUserAskedFor() {
        for stage in stages { do {
            let l = C.layout(stageWidth: stage.0, stageHeight: stage.1)
            // The content area's gap to both bars (docs/DESIGN_SYSTEM.md L1), at least 16 from the title to the info row
            #expect(l.statusGap >= C.gapStatus - 0.05)
            #expect(l.titleGap >= C.gapTitle - 0.05)
            // The left-over room grows the gap above the title and the one under it by the same
            #expect(close(l.statusGap - C.gapStatus, l.titleGap - C.gapTitle))
            #expect(l.chipsGap >= 24 - 0.05)
            #expect(l.hintGap >= C.gapHint - 0.05)
            // The left-over room is not piled above the title
            #expect(l.chipsGap - 24 >= (l.statusGap - C.gapStatus) * 4 - 0.05)
            #expect(l.hintGap - C.gapHint >= (l.statusGap - C.gapStatus) * 4 - 0.05)
            #expect(l.titleBox >= 64 - 0.01 && l.titleBox <= 160.01)
        } }
    }

    @Test func theInfoRowIsAsTallAsTheBlockBesideTheBadgesOnEveryHandheldStage() {
        for stage in stages { do {
            let l = C.layout(stageWidth: stage.0, stageHeight: stage.1)
            // The block (StatLines.row high) sits beside the badges: no row of its own is reserved
            #expect(!l.blockAbove)
            #expect(close(l.infoHeight, C.blockHeight))
        } }
    }

    @Test func onAVeryNarrowStageTheBlockStandsAboveTheBadgesAndStillFits() {
        #expect(close(C.besideWidth, 460 + 30 + 160))
        #expect(C.blockAbove(areaWidth: C.besideWidth - 1))
        #expect(!C.blockAbove(areaWidth: C.besideWidth))
        let narrow = C.layout(stageWidth: 2 * C.side + C.besideWidth - 1, stageHeight: 1080)
        let wide = C.layout(stageWidth: 2 * C.side + C.besideWidth, stageHeight: 1080)
        #expect(narrow.blockAbove && !wide.blockAbove)
        #expect(close(narrow.infoHeight, C.infoHeight(above: true)))
        #expect(close(narrow.infoHeight, C.blockHeight + C.blockAboveGap + C.chipRow))
        #expect(narrow.statusGap >= C.gapStatus - 0.05 && narrow.chipsGap >= 24 - 0.05 && narrow.hintGap >= C.gapHint - 0.05)
    }

    @Test func theRingIsTheFocusedCoversGrowthAndItsRing() {
        #expect(close(C.ringReach(450), 12.375 + 10.55, 0.001))
        for stage in stages {
            let l = C.layout(stageWidth: stage.0, stageHeight: stage.1)
            #expect(close(l.ringReach, C.ringReach(l.coverHeight), 0.001))
        }
    }

    @Test func theCoverIsNeverNeedlesslyHugeAndNeverUnderTheFloor() {
        for stage in stages { do {
            let l = C.layout(stageWidth: stage.0, stageHeight: stage.1)
            #expect(close(450 * l.coverScale, l.coverHeight))
            #expect(l.coverHeight <= stage.1 * 0.40 + 0.01)
            #expect(l.coverScale <= 1)
            let gapsFit = l.statusGap >= C.gapStatus - 0.05 && l.hintGap >= C.gapHint - 0.05 && l.chipsGap >= 24 - 0.05
            #expect(l.coverScale >= C.floorScale - 0.0002 || (gapsFit && l.coverScale >= C.hardFloor))
        } }
    }

    @Test func aSecondGameIsAlwaysClearlyThere() {
        for stage in stages { do {
            let s = C.layout(stageWidth: stage.0, stageHeight: stage.1).coverScale
            let tile = C.tile * s
            let shown = stage.0 - C.peekEdge - (C.side + C.wide * C.focusScale * s + C.coverGap(s) + tile + C.coverGap(s))
            #expect(shown >= tile / 3 - 0.5)
            #expect(C.rowStart(s) - C.wide * s * (C.focusScale - 1) - C.ring * C.focusScale >= 48)
        } }
    }

    @Test func aFocusedCoverKeepsItsRingOffItsNeighbour() {
        for s in [0.45, 0.5, 0.6, 0.7, 0.8, 1.0] {
            let reach = C.tile * s * (C.focusScale - 1) / 2 + C.ring * C.focusScale
            #expect(C.coverGap(s) >= 2 * reach + 8 - 0.001)
            #expect(C.coverGap(s) >= 44 * s)
            // The focused cover's edge keeps the focus air from its neighbour at rest (L11)
            #expect(C.coverGap(s) - reach >= FocusSpacing.air - 0.001)
        }
        // The rule's floor is the larger at every scale: 45.6 at 1; at 0.5 the ring, which does not shrink with the cover, and the
        // focus air set it (37.35 before the air: 14.675 reach and 24)
        #expect(close(C.coverGap(1), 45.6, 0.01))
        #expect(close(C.coverGap(0.5), 38.675, 0.01))
    }

    @Test func theNumbersOfTheSixStages() {
        // The width-bound stages (1099, 1051 wide) give the covers' gaps the focus spacing rule's room; the lower ones take the
        // comfortable gaps with the content area's 64 / 56 px to both bars' visible content (HomeCompactLayoutTest)
        // (with the zoomed bars the 893 and 831 px stages give up some of their covers: .6991 and .5685 before)
        let expected = [0.6404, 0.6460, 0.6460, 0.5154, 0.6073, 0.45]
        for (stage, scale) in zip(handhelds, expected) {
            #expect(close(C.layout(stageWidth: stage.0, stageHeight: stage.1).coverScale, scale, 0.0005), "\(stage)")
        }
        let low = C.layout(stageWidth: 1082, stageHeight: 722)
        #expect(low.titleBox >= 64 - 0.1 && low.statusGap >= C.gapStatus - 0.1 && low.chipsGap >= 24 - 0.1 && low.hintGap >= C.gapHint - 0.1)
        // The others give the logo's box its 160 px (a logo up to 140 high)
        for stage in handhelds where stage.1 > 800 { #expect(close(C.layout(stageWidth: stage.0, stageHeight: stage.1).titleBox, 160), "\(stage)") }
    }

    @Test func theCutoutMovesTheBars() {
        let l = C.layout(stageWidth: 1099, stageHeight: 957, safeTop: 30, safeBottom: 20)
        #expect(close(l.statusBottom, 30 + (Compact.statusBar - ScreenInsets.statusBarInset) * BarZoom.defaultFactor, 0.001))
        #expect(close(l.hintTop, 957 - 20 - (Compact.hintBar - ScreenInsets.hintBarInset) * BarZoom.defaultFactor, 0.001))
        #expect(l.statusGap >= C.gapStatus && l.hintGap >= C.gapHint)
    }
}
