import DelosCore
import Foundation
import SwiftUI
import Testing
@testable import DelosMedia
@testable import DelosUI

/// The statistics overlay's slots and pages (Android `StatsMetricTest`, #162).
@Suite struct StatsMetricTests {
    @Test func eightSectionsAndPinsExposeEveryReadingExactlyOnce() {
        let pages = statsPages(width: 1000, gap: 12) { Double($0.slots * 10) }
        #expect(pages.count == 8)
        let visible = StatsMetric.pins + pages.flatMap(\.metrics)
        #expect(visible.count == 33)
        #expect(Set(visible) == Set(StatsMetric.allCases))
    }

    @Test func aNarrowerViewportSplitsPagesWithoutReorderingOrLosingReadings() {
        let pages = statsPages(width: 148, gap: 8) { Double($0.slots * 10) }
        #expect(pages.first?.metrics == [.received, .decoded])
        #expect(pages.flatMap(\.metrics) == StatsMetric.pages.flatMap { $0 })
        for (section, metrics) in pages {
            #expect(Set(metrics).isSubset(of: Set(StatsMetric.pages[section])))
            #expect(metrics.reduce(0) { $0 + $1.slots * 10 } + (metrics.count - 1) * 8 <= 148)
        }
    }

    @Test func aPageHoldsAtMostTheAllowedNumberOfReadingsAndLosesNone() {
        let pages = statsPages(width: 10_000, gap: 12, maxPerPage: 4) { Double($0.slots * 10) }
        #expect(pages.allSatisfy { $0.metrics.count <= 4 })
        #expect(pages.flatMap(\.metrics) == StatsMetric.pages.flatMap { $0 })
        #expect(pages.first?.metrics == [.received, .decoded, .low, .jitter])
    }

    @Test func nilAndInvalidValuesAreNotAMeasuredZero() {
        let us = Locale(identifier: "en_US")
        #expect(statsNumber(nil, decimals: 1, limit: 999, unit: " ms", locale: us) == "—")
        #expect(statsNumber(.nan, decimals: 1, limit: 999, unit: " ms", locale: us) == "—")
        #expect(statsNumber(-1, decimals: 1, limit: 999, unit: " ms", locale: us) == "—")
        #expect(statsNumber(0, decimals: 1, limit: 999, unit: " ms", locale: us) == "0.0 ms")
    }

    @Test func decimalsUseTheLocaleAndOverflowStaysWithinTheRoundTripSlot() {
        #expect(statsNumber(10.2, decimals: 1, limit: 999, unit: " ms", locale: Locale(identifier: "de_DE")) == "10,2 ms")
        let capped = statsNumber(1200, decimals: 1, limit: 999, unit: " ms", locale: Locale(identifier: "en_US"))
        #expect(capped == "≥999 ms")
        #expect(capped.count <= StatsMetric.rtt.slots)
    }

    @Test func theRenderersHaveShortDecoderNames() {
        #expect(statsDecoderName("VideoToolbox + Metal") == "VideoToolbox")
        #expect(statsDecoderName("AVSampleBufferDisplayLayer") == "AVSampleBuffer")
        #expect(statsDecoderName("AVSampleBufferDisplayLayer").count <= StatsMetric.decoder.slots)
    }

    @Test func readingsUseThePrototypeFormatsAndDashesForWhatWasNotMeasured() {
        var s = StreamStatistics(
            width: 1920, height: 1080, codec: "HEVC", hdr: true, incomingFPS: 120, renderingFPS: 119.6, bandwidthKiBPerSecond: 0,
            lostFramesPercent: nil, networkMilliseconds: 3, networkVarianceMilliseconds: 1, hostMinimumMilliseconds: nil,
            hostMaximumMilliseconds: nil, hostAverageMilliseconds: nil, presentationDelayMilliseconds: nil, videoPackets: 0,
            fecPackets: 0, renderer: "VideoToolbox + Metal")
        s.gameFPS = 60
        s.receiveMbps = 148.2
        s.jitterMilliseconds = 0.53
        s.targetKbps = 200_000
        var m = StreamMeasurements()
        m.decodedFPS = 120
        m.decodeMilliseconds = 1.414
        m.completeToPresentMilliseconds = 10.44
        m.refreshHz = 120
        s.measurements = m
        let v = statsValues(s, active: "On", inactive: "Off", encryption: nil, locale: Locale(identifier: "en_US"))
        #expect(v.count == StatsMetric.allCases.count)
        #expect(v[StatsMetric.drawn.rawValue] == "120 fps")
        #expect(v[StatsMetric.low.rawValue] == "—")
        #expect(v[StatsMetric.jitter.rawValue] == "0.53 ms")
        #expect(v[StatsMetric.decode.rawValue] == "1.41 ms")
        #expect(v[StatsMetric.complete.rawValue] == "10.4 ms")
        #expect(v[StatsMetric.host.rawValue] == "—")
        #expect(v[StatsMetric.loss.rawValue] == "—")
        #expect(v[StatsMetric.target.rawValue] == "200 Mb/s")
        #expect(v[StatsMetric.receiveRate.rawValue] == "148.2 Mb/s")
        #expect(v[StatsMetric.gameShown.rawValue] == "60 / 120 fps")
        #expect(v[StatsMetric.decoder.rawValue] == "VideoToolbox")
        #expect(v[StatsMetric.range.rawValue] == "HDR")
        #expect(v[StatsMetric.display.rawValue] == "120 Hz")
        #expect(v[StatsMetric.encryption.rawValue] == "—")
        for metric in StatsMetric.allCases {
            #expect(v[metric.rawValue].count <= metric.slots, "\(metric)")
        }
        // A console's own target bitrate wins over the one asked for (Android `statsValues`)
        s.console = ConsoleStatistics(targetKbps: 48_543, repairedFrames: 3, lostFrames: 0, keyframeWaits: 2)
        let console = statsValues(s, active: "On", inactive: "Off", encryption: nil, locale: Locale(identifier: "en_US"))
        #expect(console[StatsMetric.target.rawValue] == "49 Mb/s")
        #expect(console[StatsMetric.keyframeWaits.rawValue] == "2")
    }

    @Test func theEncryptionReadingCountsTheEncryptedStreams() {
        #expect(statsEncryptionText(StreamEncryption(video: true, audio: true, control: true)) == L("common_on"))
        #expect(statsEncryptionText(StreamEncryption(video: nil, audio: false, control: false)) == L("common_off"))
        #expect(statsEncryptionText(StreamEncryption(video: true, audio: false, control: true)) == "2/3 \(L("common_on"))")
    }

    @Test func everyCompactViewShowsThePageOfOneClock() {
        let epoch = Date(timeIntervalSinceReferenceDate: 0)
        #expect(StreamStatsOverlay.page(at: epoch, epoch: epoch, count: 9) == 0)
        #expect(StreamStatsOverlay.page(at: epoch.addingTimeInterval(4.99), epoch: epoch, count: 9) == 0)
        #expect(StreamStatsOverlay.page(at: epoch.addingTimeInterval(5), epoch: epoch, count: 9) == 1)
        #expect(StreamStatsOverlay.page(at: epoch.addingTimeInterval(45), epoch: epoch, count: 9) == 0)
    }
}

/// The Full roll-up and the overlay's entrance (Android `StatsRoll` and `StatsPresence`).
@MainActor @Suite struct StatsMotionTests {
    @Test func openingTheMenuSinksTheReadingsBeforeTheBoxRollsUp() {
        let motion = StatsMotion(shown: true)
        motion.roll(false, reduced: false, now: 0)
        // The bottom band starts at once, the box only after the roll step
        #expect(motion.bands[StatsMotion.bands - 1].value(at: 100) < 1)
        #expect(motion.box.value(at: Motion.rollStep) == 1)
        #expect(motion.running)
        let end = Motion.rollStep + Motion.popIn
        #expect(motion.box.value(at: end) == 0)
        #expect(motion.bands.allSatisfy { $0.value(at: end) == 0 })
        #expect(!motion.bodyDrawn(at: end))
        // Closing, the box springs down first, then the readings rise from the top band
        motion.roll(true, reduced: false, now: end)
        #expect(motion.box.value(at: end + 100) > 0)
        #expect(motion.bands[0].value(at: end + Motion.rollStep) == 0)
        #expect(motion.bands[0].value(at: end + Motion.rollStep + Motion.rowIn) == 1)
    }

    @Test func reducedMotionRollsAndShowsAtOnce() {
        let motion = StatsMotion(shown: false)
        motion.roll(false, reduced: true, now: 0)
        #expect(motion.box.value(at: Motion.rollStep) == 0)
        motion.present(true, reduced: true, now: 0)
        #expect(motion.pill.value(at: 0) == 1 && motion.readings.value(at: Motion.rollStep) == 1)
    }

    @Test func thePanelGrowsBeforeItsReadingsAndStaysVisibleWhileItGoes() {
        let motion = StatsMotion(shown: false)
        #expect(!motion.visible(at: 0))
        motion.present(true, reduced: false, now: 0)
        #expect(motion.pill.value(at: 100) > 0)
        #expect(motion.readings.value(at: 100) == 0)
        let shown = Motion.rollStep + Motion.popIn
        #expect(motion.pill.value(at: shown) == 1 && motion.readings.value(at: shown) == 1)
        motion.present(false, reduced: false, now: shown)
        // Going, the readings first, the pill a roll step later; until then it is still on screen
        #expect(motion.visible(at: shown + 100))
        #expect(!motion.visible(at: shown + Motion.rollStep + Motion.popIn))
    }
}

/// The Compact pill over the open stream menu and the Screenshot button (Android `CompactStatsMenuTest` and
/// `ScreenshotButtonTest`, owner 2026-12-05), on the Apple devices' stages and every interface scale.
@Suite struct StatsMenuLayoutTests {
    private typealias M = StreamMenuLayout
    private let scales = [1.0, 1.15, 1.3]
    /// The PlayStation dock without and with Brightness, and the PC's.
    private static let tileCounts = [7, 8, 9]

    /// 16:9, the 11" and 13" iPads, a MacBook window, the large and small iPhones in landscape (points).
    private func stages(_ textScale: Double) -> [(String, Stage)] {
        [(1920, 1080), (1194, 834), (1366, 1024), (1512, 982), (932, 430), (852, 393)].map { w, h in
            ("\(w)×\(h)", Stage(size: CGSize(width: w, height: h), textScale: textScale))
        }
    }

    @Test func atTheTopThePillStaysClearOfTheTallestCardAndTheHeadOnEveryStage() {
        #expect(M.compactStatsBottom(safeTop: 0) == 110)
        for textScale in scales {
            for (name, stage) in stages(textScale) {
                let head = StreamMenu.headTop(stage)
                #expect(M.compactStatsBottom(safeTop: 0) < M.tallestCardTop(safeTop: 0), "\(name)")
                #expect(M.compactStatsBottom(safeTop: 0) < head, "\(name) at \(textScale)")
                #expect(M.compactStatsClearOfMenu(top: true, safeTop: 0, headTop: head), "\(name) at \(textScale)")
                // At the bottom edge it would lie on the dock
                #expect(!M.compactStatsClearOfMenu(top: false, safeTop: 0, headTop: head), "\(name) at \(textScale)")
            }
        }
    }

    @Test func aDeepCutoutAtTheTopPushesThePillIntoTheCardSoItHides() {
        let head = StreamMenu.headTop(Stage(size: CGSize(width: 1920, height: 1080)))
        #expect(M.compactStatsClearOfMenu(top: true, safeTop: 9, headTop: head))
        #expect(!M.compactStatsClearOfMenu(top: true, safeTop: 10, headTop: head))
        #expect(!M.compactStatsClearOfMenu(top: true, safeTop: 40, headTop: head))
    }

    @Test func theHeadTopFollowsTheDock() {
        // 16:9: tiles at 628, the head's bottom 46 above them, a one-line name (41.4), the gap and the two stacked hints
        #expect(abs(M.dockHeadTop(tilesTop: 628, hintsInRow: false) - (628 - 46 - 163.4)) < 0.01)
        #expect(abs(StreamMenu.tilesTop(Stage(size: CGSize(width: 1920, height: 1080))) - 628) < 0.01)
    }

    @Test func theButtonSitsJustAboveTheTileRowWithItsRightEdgeOnTheLastTiles() {
        for textScale in scales {
            for (name, stage) in stages(textScale) {
                for count in Self.tileCounts {
                    let g = DockGeometry(count: count, width: stage.width)
                    let top = StreamMenu.tilesTop(stage)
                    let width = M.cameraWidth(textScale: textScale)
                    let b = M.screenshotButtonBox(g, tilesTop: top, width: width)
                    // A scrolling row is at its end when its last tile is in view; the round end reaches 6 px past the tile
                    let lastRight = g.scrolls ? stage.width - DockGeometry.scrollSide : g.tilesLeft + g.rowWidth
                    #expect(abs(b.right - (lastRight + 6)) < 0.01, "\(name) \(count)")
                    #expect(abs(b.bottom - (top - 52)) < 0.01, "\(name) \(count)")
                    #expect(b.bottom - b.top == M.cameraHeight)
                    #expect(b.left >= 0 && b.top >= 0 && b.right <= stage.width, "\(name) \(count)")
                    // It sinks with the dock
                    #expect(M.screenshotButtonBox(g, tilesTop: top, width: width, shift: M.dockShift).top == b.top + M.dockShift)
                }
            }
        }
    }

    @Test func onTheDockItTouchesNothingOnTheLargeStages() {
        for textScale in scales {
            for (name, stage) in stages(textScale) where !stage.compact {
                for count in Self.tileCounts {
                    let g = DockGeometry(count: count, width: stage.width)
                    let top = StreamMenu.tilesTop(stage)
                    let b = M.screenshotButtonBox(g, tilesTop: top, width: M.cameraWidth(textScale: textScale))
                    // The longest name (900 px) with its hints, every focused tile's ring, Full or Compact over the menu
                    let head = M.dockHeadBox(g, tilesTop: top, headTop: StreamMenu.headTop(stage), headWidth: M.titleMaxWidth)
                    let stats = [true, false].map {
                        M.statsMenuBox(compact: $0, safe: EdgeInsets(), stageWidth: stage.width, textScale: textScale)
                    }
                    for index in 0..<(g.scrolls ? 0 : count) {
                        let ring = M.tileRingBox(tileCenter: g.tileCenter(index), tilesTop: top, shift: 0)
                        #expect(M.screenshotButtonShows(b, others: [head, ring] + stats), "\(name) at \(textScale), \(count) tiles, tile \(index)")
                    }
                }
            }
        }
    }

    @Test func anOpenCardHidesItWhereItWouldTouchIt() {
        let stage = Stage(size: CGSize(width: 1920, height: 1080))
        let g = DockGeometry(count: 9, width: stage.width)
        let top = StreamMenu.tilesTop(stage)
        let b = M.screenshotButtonBox(g, tilesTop: top, width: M.cameraWidth(textScale: 1), shift: M.dockShift)
        let cardBottom = stage.height - M.popoverBottom - M.caretHeight
        let tallest = M.maxHeight(stageHeight: stage.height)
        func card(_ page: MenuPage, tile: Int) -> StageBox {
            let anchor = g.tileCenter(tile)
            let width = M.popoverWidth(page, stageWidth: stage.width)
            let left = M.popoverLeft(anchorX: anchor, width: width, stageWidth: stage.width)
            return M.popoverBox(PopoverPlacement(left: left, width: width, caretX: 0, height: tallest), cardBottom: cardBottom)
        }
        // More, on the right of the PC's nine tiles, covers it; Bitrate, left of the middle, does not
        #expect(!M.screenshotButtonShows(b, others: [card(.more, tile: 6)]))
        #expect(M.screenshotButtonShows(b, others: [card(.bitrate, tile: 3)]))
    }

    @Test func theStatisticsOverTheMenuHideItWhereTheyReachIt() {
        let stage = Stage(size: CGSize(width: 1920, height: 1080))
        let b = M.screenshotButtonBox(DockGeometry(count: 9, width: stage.width), tilesTop: StreamMenu.tilesTop(stage), width: 300)
        // A box reaching the button's place hides it; one 10 px away does too (its ring), one 11 px away does not
        #expect(!M.screenshotButtonShows(b, others: [StageBox(left: b.left, top: b.top - 10, right: b.right, bottom: b.top - 5)]))
        #expect(!M.screenshotButtonShows(b, others: [StageBox(left: b.left, top: b.top - 20, right: b.right, bottom: b.top - 10 + 0.01)]))
        #expect(M.screenshotButtonShows(b, others: [StageBox(left: b.left, top: b.top - 20, right: b.right, bottom: b.top - 11)]))
    }
}
