import CoreGraphics
@testable import DelosUI
import Testing

/// The compact Artwork grid and layout (Android `FamilyLayoutTest`, "The Artwork grid" and "The Artwork toolbar"), on the six compact
/// stages of tools/layout/shapes.txt at the 115 % interface size.
struct ArtworkCompactLayoutTests {
    private static func stage(_ width: Double, _ height: Double) -> Stage {
        Stage(size: CGSize(width: width * Stage.minPointsPerPixel, height: height * Stage.minPointsPerPixel), textScale: 1.15)
    }

    private let compact = [stage(1099, 957), stage(1488, 893), stage(1191, 893), stage(1108, 831), stage(1051, 1051), stage(1082, 722)]
    private var micro: Stage { compact[5] }

    private func name(_ stage: Stage) -> String { "\(Int(stage.width.rounded()))x\(Int(stage.height.rounded()))" }
    private func width(_ stage: Stage) -> Double { stage.width - 2 * SettingsLayout.margin(stage) }

    private func grid(_ stage: Stage, _ tab: ArtworkTab) -> ArtworkGrid {
        let viewport = ArtworkLayout.viewport(stage, info: ArtworkLayout.hasInfo(width: width(stage), stage))
        return ArtworkGrid.compact(width: width(stage), viewport: viewport, ratio: tab.ratio, minTile: tab.compactMin, maxTile: tab.compactMax)
    }

    @Test func theStagesAreCompact() {
        for stage in compact { #expect(stage.compact, "\(name(stage))") }
    }

    @Test func theRoomBetweenTilesIsTheFocusSpacingRulesOnBothAxes() {
        for stage in compact {
            for tab in ArtworkTab.allCases {
                let grid = grid(stage, tab)
                #expect(grid.gapX >= ArtworkGrid.look.minGap(grid.tileWidth) - 0.01, "\(name(stage)) \(tab)")
                #expect(grid.gapY >= ArtworkGrid.look.minGap(grid.tileHeight) - 0.01, "\(name(stage)) \(tab)")
                #expect(grid.gapX >= ArtworkGrid.minGap - 0.01 && grid.gapY >= ArtworkGrid.minGap - 0.01)
                #expect(2 * grid.ringX + FocusSpacing.clearance <= grid.gapX + 0.01)
                #expect(2 * grid.ringY + FocusSpacing.clearance <= grid.gapY + 0.01)
            }
        }
    }

    @Test func theTilesAndTheirGapsFillTheContentWidth() {
        for stage in compact {
            for tab in ArtworkTab.allCases {
                let grid = grid(stage, tab)
                #expect(abs(Double(grid.columns) * grid.tileWidth + Double(grid.columns - 1) * grid.gapX - width(stage)) < 0.01, "\(name(stage)) \(tab)")
                #expect(abs(grid.overhang) < 0.01)
                #expect(abs(grid.tileWidth / grid.tileHeight - tab.ratio) < 0.0001)
            }
        }
    }

    @Test func theFirstRowKeepsItsFocusSpacingUnderTheToolbar() {
        for stage in compact {
            for tab in ArtworkTab.allCases {
                let grid = grid(stage, tab)
                #expect(grid.padTop - grid.ringY >= ArtworkGrid.blockGap - 0.001, "\(name(stage)) \(tab)")
                #expect(grid.padTop >= ArtworkGrid.look.minGap(grid.tileHeight) - 0.001)
                #expect(grid.padTop >= FocusSpacing.pill.minGap(ArtworkLayout.toolbarHeight) - 0.001)
            }
        }
    }

    @Test func theFocusedTilesGlowEndsInsideTheGridsViewport() {
        for stage in compact {
            for tab in ArtworkTab.allCases {
                let grid = grid(stage, tab)
                #expect(grid.glowSide <= SettingsLayout.margin(stage) - grid.overhang + 8, "\(name(stage)) \(tab)")
                #expect(grid.glowBottom <= grid.padBottom)
                #expect(grid.glowTop <= grid.padTop - ArtworkLayout.gridInset)
            }
        }
    }

    @Test func theCompactCoversStayBetweenTheFloorAndTheCap() {
        for stage in compact {
            for tab in ArtworkTab.allCases {
                #expect(grid(stage, tab).tileWidth >= tab.compactMin * ArtworkGrid.shortShare - 0.01, "\(name(stage)) \(tab)")
            }
            #expect(grid(stage, .cover).tileWidth <= ArtworkLayout.coverMax + 0.01)
        }
    }

    /// The rule's gaps never make a compact tile smaller: a column fewer instead (Android 1191 x 893).
    @Test func theCompactGridTakesAColumnFewerRatherThanSmallerTiles() {
        let width = 1191 - 2 * Compact.margin
        let expected: [(Int, Double)] = [(4, 210), (3, 335), (2, 519.4), (4, 244)]
        for (tab, want) in zip(ArtworkTab.allCases, expected) {
            let grid = ArtworkGrid.compact(width: width, viewport: 1000, ratio: tab.ratio, minTile: tab.compactMin, maxTile: tab.compactMax)
            #expect(grid.columns == want.0, "\(tab)")
            #expect(abs(grid.tileWidth - want.1) < 0.1, "\(tab) \(grid.tileWidth)")
        }
    }

    @Test func aFocusedRowShowsWholeWithAPeekOfTheNext() {
        for stage in compact {
            let viewport = ArtworkLayout.viewport(stage, info: ArtworkLayout.hasInfo(width: width(stage), stage))
            for tab in ArtworkTab.allCases {
                let grid = grid(stage, tab)
                if stage != micro || tab != .cover {
                    #expect(grid.padTop + grid.tileHeight + grid.ringY <= viewport, "\(name(stage)) \(tab) ring")
                }
                #expect(grid.rowRoom >= grid.padTop + grid.tileHeight + grid.gapY + ArtworkGrid.peek - 0.01)
            }
        }
    }

    @Test func aViewportTooShortForARowTakesSmallerTilesDownToTheFloor() {
        let normal = ArtworkGrid.compact(width: 986, viewport: 400, ratio: 2.0 / 3, minTile: ArtworkLayout.coverMin, maxTile: ArtworkLayout.coverMax)
        let short = ArtworkGrid.compact(width: 986, viewport: 330, ratio: 2.0 / 3, minTile: ArtworkLayout.coverMin, maxTile: ArtworkLayout.coverMax)
        #expect(normal.tileWidth <= ArtworkLayout.coverMax + 0.01)
        #expect(short.columns > normal.columns)
        #expect(short.padTop + short.tileHeight + short.ringY <= 330)
        let shortest = ArtworkGrid.compact(width: 986, viewport: 100, ratio: 2.0 / 3, minTile: ArtworkLayout.coverMin, maxTile: ArtworkLayout.coverMax)
        #expect(shortest.tileWidth >= ArtworkLayout.coverMin * ArtworkGrid.shortShare - 0.01)
    }

    /// The info strip only where a focused row of covers still fits above it.
    @Test func theInfoStripStaysOnlyWhereARowOfCoversFitsAboveIt() {
        for stage in compact {
            let viewport = ArtworkLayout.viewport(stage, info: true)
            let covers = ArtworkGrid.compact(width: width(stage), viewport: viewport, ratio: ArtworkLayout.coverRatio,
                                             minTile: ArtworkLayout.coverMin, maxTile: ArtworkLayout.coverMax)
            #expect(ArtworkLayout.hasInfo(width: width(stage), stage) == (covers.rowRoom <= viewport), "\(name(stage))")
        }
        // An iPhone SE in landscape (1334 x 750 pixels at 2x): no room for it
        let se = Stage(size: CGSize(width: 667, height: 375))
        #expect(se.compact)
        #expect(!ArtworkLayout.hasInfo(width: width(se), se))
    }

    @Test func theCompactGridsEdgesKeepTheFocusedRowClearOfTheFades() {
        for stage in compact {
            let viewport = ArtworkLayout.viewport(stage, info: ArtworkLayout.hasInfo(width: width(stage), stage))
            for tab in ArtworkTab.allCases {
                let grid = grid(stage, tab)
                let edges = ArtworkCompactGrid(grid: grid, viewport: viewport).edges
                #expect(edges.fadeTop <= ArtworkLayout.fadeTop && edges.fadeTop >= 0)
                #expect(edges.before >= edges.fadeTop + grid.ringY + 2 - 0.001)
                #expect(edges.before >= edges.padTop)
            }
        }
    }

    // The Artwork toolbar

    @Test func theChipDropsItsCountBeforeTheNameIsCut() {
        #expect(ArtToolbarLayout.showsCount(inner: 400, nameWidth: 120, countWidth: 130, gap: 16))
        #expect(ArtToolbarLayout.showsCount(inner: 266, nameWidth: 120, countWidth: 130, gap: 16))
        #expect(!ArtToolbarLayout.showsCount(inner: 265, nameWidth: 120, countWidth: 130, gap: 16))
    }

    @Test func theSearchPillTakesTheLongestLabelThatFits() {
        let labels = [300.0, 150, 85]
        #expect(ArtToolbarLayout.label(available: 1000, fixed: 700, labels: labels) == 0)
        #expect(ArtToolbarLayout.label(available: 1000, fixed: 701, labels: labels) == 1)
        #expect(ArtToolbarLayout.label(available: 1000, fixed: 851, labels: labels) == 2)
        #expect(ArtToolbarLayout.label(available: 1000, fixed: 5000, labels: labels) == 2)
    }
}
