import CoreGraphics
#if os(macOS)
import SwiftUI
#endif
import DelosMercury
import Testing
@testable import DelosUI

/// The focus spacing rule (docs/ENGINEERING_RULES.md, "Focus never touches the neighbour"): every gap between focusable
/// siblings is at least twice a focused one's reach and the clear space, with the ring geometry each group really draws.
@Suite struct FocusSpacingTests {
    /// The least gap by the rule, less a hair of floating-point noise (a gap may equal it exactly).
    private func gap(_ size: Double, scale: Double, outset: Double, ring: Double, scales: Bool, oneSided: Bool = false) -> Double {
        FocusSpacing.gap(reach: FocusSpacing.reach(size: size, scale: scale, outset: outset, ring: ring, ringScales: scales, oneSided: oneSided)) - 1e-9
    }

    private func least(_ reach: Double) -> Double { FocusSpacing.gap(reach: reach) - 1e-9 }

    @Test func theReachCountsTheGrowthTheBandAndTheRing() {
        // 520 px at 1.06 with a 4 px ring around the grown frame: 15.6 + 4
        #expect(abs(FocusSpacing.reach(size: 520, scale: 1.06, outset: 0, ring: 4, ringScales: false) - 19.6) < 1e-9)
        // A ring inside the scale grows with the element: (4 + 4) × 1.08
        #expect(abs(FocusSpacing.reach(size: 400, scale: 1.08, outset: 4, ring: 4, ringScales: true) - (16 + 8.64)) < 1e-9)
        // Growing from the far edge puts all the growth on one side
        #expect(abs(FocusSpacing.reach(size: 100, scale: 1.1, outset: 0, ring: 0, ringScales: false, oneSided: true) - 10) < 1e-9)
        // The least gap keeps the focus air from a neighbour at rest; a dense group only the clear space
        #expect(FocusSpacing.gap(reach: 0) == FocusSpacing.air)
        #expect(FocusSpacing.clearGap(reach: 0) == FocusSpacing.clearance)
        #expect(abs(FocusSpacing.gap(reach: 19.6) - 47.2) < 1e-9)
        // Android FocusSpacingTest: a 300 px cover at 1.055 with its 5 px band 5 px out, both inside the scaled layer: 8.25 + 10.55
        #expect(abs(FocusSpacing.tile.reach(300) - 18.8) < 0.01)
        #expect(abs(FocusSpacing.tile.minGap(300) - 45.6) < 0.01)
        // No ring: only the growth; a ring inside the element reaches inward
        #expect(abs(FocusLook(scale: 1.12).reach(56) - 3.36) < 0.01)
        #expect(abs(FocusLook(scale: 1, outset: -5, band: 4).reach(60) + 1) < 0.01)
    }

    @Test func theOverviewsRowsKeepTheirNeighboursClear() {
        let O = OverviewSpacing.self
        #expect(O.mediaGap >= gap(O.mediaWidth, scale: O.mediaScale, outset: 0, ring: O.ring, scales: false))
        // Similar games' covers are 260 px wide (`SimilarCover.width`)
        #expect(O.similarGap >= gap(260, scale: O.similarScale, outset: 0, ring: O.ring, scales: false))
        #expect(O.linkGap >= gap(O.linkMaxWidth, scale: O.linkScale, outset: 0, ring: O.ring, scales: false))
        // Play and App settings breathe apart, resting at the focus air (BreathingTests checks every frame)
        #expect(Breathing.rest(O.buttonsGap) == FocusSpacing.air && O.headerBreath > 0)
        // The summary's ring stands out the most above Read the story
        #expect(O.storyGap >= FocusSpacing.gap(reach: O.summaryPad + O.ring))
        #expect(O.storyGap >= gap(O.storyHeight, scale: O.storyScale, outset: 0, ring: O.ring, scales: false))
        // The carousel's step is one thumbnail and one gap; Similar games' 36 keeps the focus air
        #expect(O.mediaGap == 48 && O.similarGap == 36)
    }

    /// L11: the drops of the liquid ring run into the focus air, but at least ``Mercury/air`` of it stays to a neighbour at rest, a label or a clip; in
    /// a dense group they stay clear of the neighbour.
    @Test func theDropsLeaveTwelvePixelsToTheNeighbourAndTouchNothingInADenseGroup() {
        let open = [FocusSpacing.tile, FocusSpacing.pill, LetterPicker.fieldLook, StreamResultLayout.detailsLook, GlideLook.chip.focusLook, GlideLook.pill.focusLook,
                    OverviewSpacing.buttonLook, OverviewSpacing.mediaLook]
        for look in open { #expect(look.tip(100) - look.reach(100) <= FocusSpacing.air - Mercury.air + 1e-6) }
        // Rows and keys whose ring lies inside their edge
        let menu = FocusLook(scale: 1, outset: -ContextMenuLayout.rowRing, band: ContextMenuLayout.rowRing, ringScales: false, drops: Mercury.menuRow)
        #expect(ContextMenuLayout.rowGap - menu.tip(ContextMenuLayout.rowHeight) >= 2)
        let option = FocusLook(scale: 1, outset: -3, band: 3, drops: Mercury.option)
        #expect(RowPopoverLayout.optionGap - option.tip(RowPopoverLayout.option) >= 2 && option.tip(RowPopoverLayout.option) <= RowPopoverLayout.listRoom)
        for ring in [LetterPicker.ring, LetterPicker.compactRing] {
            #expect(LetterPicker.gap - FocusLook(scale: 1, outset: -ring, band: ring, drops: Mercury.letter).tip(LetterPicker.key) >= 2)
        }
        #expect(KeyboardMetrics.gap - FocusLook(scale: 1, outset: -KeyRing.width, band: KeyRing.width, drops: Mercury.key).tip(60) >= 2)
        // The plate of a list's row, its 3 px ring inside its edge, and the row's growth
        let row = FocusLook(scale: 1.02, outset: -3, band: 3, ringScales: false, drops: Mercury.row)
        #expect(row.tip(SettingsLayout.rowMaxHeight) - row.reach(SettingsLayout.rowMaxHeight) <= SettingsRowsRoom.top)
        // The segmented switch grows nothing and its ring stands between two segments
        #expect(Mercury.past(band: 4, drops: Mercury.segment) < 0.1)
    }

    @Test func theDashboardsCoversKeepTheirNeighboursClear() {
        for s in stride(from: 0.3, through: 1.0, by: 0.05) {
            let reach = FocusSpacing.reach(size: HomeCompact.tile * s, scale: HomeCompact.focusScale, outset: HomeCompact.ring / 2,
                                           ring: HomeCompact.ring / 2, ringScales: true)
            #expect(HomeCompact.coverGap(s) >= FocusSpacing.gap(reach: reach) - 1e-9, "scale \(s)")
            #expect(CoverGeometry(scale: s, start: 0).gap == HomeCompact.coverGap(s))
        }
        #expect(abs(CoverGeometry.standard.gap - 45.6) < 0.001)
    }

    @Test func theArtworkGridKeepsItsNeighboursClearBothWays() {
        for tab in ArtworkTab.allCases {
            for width in [900.0, 1300.0, 1620.0] {
                let grid = ArtworkGrid(width: width, ratio: tab.ratio, columns: tab.columns)
                guard grid.columns > 1 else { continue }
                #expect(grid.gapX >= gap(grid.tileWidth, scale: ArtworkGrid.focusScale, outset: 4, ring: 4, scales: true) - 1e-6)
                #expect(grid.gapY >= gap(grid.tileHeight, scale: ArtworkGrid.focusScale, outset: 4, ring: 4, scales: true) - 1e-6)
            }
        }
    }

    @Test func pillsAndChipsKeepTheirNeighboursClear() {
        let F = FocusSpacing.self
        #expect(F.pillLineGap >= F.focusLookGap(size: F.pillHeight, scale: F.pillScale, ring: F.pillRing) - 1e-9)
        #expect(GlideLook.chipGap >= least(GlideLook.chip.reach(width: GlideLook.chipMaxWidth)))
        #expect(LibraryFilterLayout.chipGap >= least(GlideLook.chip.reach(width: LibraryFilterLayout.chipMaxWidth)))
    }

    @Test func dialogsAndCardsKeepTheirNeighboursClear() {
        let F = FocusSpacing.self
        let pill = F.focusLookGap(size: F.pillHeight, scale: F.pillScale, ring: F.pillRing)
        // Dialogs, the stream result and the problem card breathe (BreathingTests checks them in every frame); a CenterColumn's
        // floor keeps the pill's least gap with the focus air
        #expect(CenterColumnLayout.gap(40, min: F.pillLineGap, Stage(size: CGSize(width: 430, height: 172))) >= pill)
    }

    @Test func menusRowsAndBarsKeepTheirNeighboursClear() {
        // Lists whose rows share one gliding plate keep the clear space, not the focus air (exempt, owner 2026-12-15; Android
        // FocusSpacingTest `dense`): plates whose ring is inside the row reach nowhere
        #expect(ContextMenuLayout.rowGap >= FocusSpacing.clearGap(reach: 0))
        #expect(RowPopoverLayout.optionGap >= FocusSpacing.clearGap(reach: 0))
        #expect(StreamMenuLayout.rowGap >= FocusSpacing.clearGap(reach: 0))
        #expect(StreamMenuLayout.pillGap >= FocusSpacing.clearGap(reach: 0))
        #expect(StreamMenuLayout.popoverGapAfterHead >= FocusSpacing.clearGap(reach: FocusSpacing.reach(size: StreamMenuLayout.popoverHead, scale: 1.06, outset: 0, ring: 0, ringScales: false)))
        // The settings rows lift by 2 % at the tallest
        #expect(SettingsLayout.rowGap >= FocusSpacing.clearGap(reach: FocusSpacing.reach(size: SettingsLayout.rowMaxHeight, scale: 1.02, outset: 0, ring: 0, ringScales: false)))
        // tvOS tabs rest at the focus air and breathe; a focused tab at the spring's top keeps it
        for width in [66.0, 160, 280, 420] {
            #expect(TabFocus.tvRest + Breathing.target(TabFocus.look, size: width, rest: TabFocus.tvRest) - TabFocus.look.peakReach(width) >= FocusSpacing.air - 1e-3)
        }
        // The top navigation's buttons stay 24 apart and never breathe: an approved exception to the focus air (owner, 2026-12-16)
        #expect(StatusBarLayout.navGap == 24)
        // The dock's ring box stands 18 px around a tile
        #expect(StreamDockLayout.gap >= least((StreamDockLayout.ring - StreamDockLayout.tile) / 2))
        // The PC circles' gliding ring is around the grown circle
        #expect(CircleRowLayout.gap >= gap(220, scale: CircleRowLayout.focusScale, outset: CircleRowLayout.ringGap, ring: CircleRowLayout.ring, scales: false))
    }

    @Test func wrappedRowsKeepTheirRingsClearVertically() {
        let O = OverviewSpacing.self
        #expect(O.linkGap >= gap(O.linkHeight, scale: O.linkScale, outset: 0, ring: O.ring, scales: false))
        // Compact toolbar pills are 52 px high; filter chips are 44 px, or 56 px with library counts.
        #expect(GlideLook.chipGap >= least(GlideLook.chip.reach(width: 44)))
        #expect(LibraryFilterLayout.chipGap >= least(GlideLook.chip.reach(width: 56)))
        for size in [CGSize(width: 1920, height: 1080), CGSize(width: 1080, height: 1920), CGSize(width: 430, height: 172)] {
            let L = LibraryFilterLayout.self
            let scale = Stage(size: size).compactScale
            let clearance = (L.sectionGap + L.headingHeight + L.headingGap) * scale + 2 * L.chipPadding
            #expect(clearance >= L.chipGap)
            #expect(clearance >= least(GlideLook.chip.reach(width: 56)))
        }
        // Tags and age badges are labels inside a focusable group, not independently growing controls.
        #expect(O.tagGap >= FocusSpacing.clearance)
        #expect(O.badgeGap >= FocusSpacing.clearance)
    }

    #if os(macOS)
    @MainActor @Test func wrappedLinkRowsKeepTheFullGroupGap() async throws {
        let focus = FocusModel()
        let host = ScreenHost(size: CGSize(width: 600, height: 500)) {
            WrapLayout(spacing: OverviewSpacing.linkGap) {
                ForEach(0..<2) { index in
                    FocusItem(id: index, model: focus, action: {}) { _ in
                        Color.clear.frame(width: 400, height: OverviewSpacing.linkHeight)
                    }
                }
            }
            .frame(width: 500, alignment: .leading)
        }
        let frames = await host.settle(focus, atLeast: 2)
        let first = try #require(frames[0])
        let second = try #require(frames[1])
        let clearance = second.minY - first.maxY
        #expect(abs(clearance - OverviewSpacing.linkGap) < 0.5)
        #expect(clearance >= gap(OverviewSpacing.linkHeight, scale: OverviewSpacing.linkScale, outset: 0, ring: OverviewSpacing.ring, scales: false))
    }
    #endif

    @Test func denseKeyGridsKeepTheClearSpace() {
        // No lift, the ring inside the key: grids of keys keep the clear space, not the focus air (exempt, owner 2026-12-15)
        #expect(KeyboardMetrics.gap >= FocusSpacing.clearGap(reach: 0))
        #expect(LetterPicker.gap >= FocusSpacing.clearGap(reach: 0))
        #expect(LetterPicker.compactGap >= FocusSpacing.clearGap(reach: 0))
    }
}
