import DelosCore
import DelosData
import Foundation
import SwiftUI
import Testing
@testable import DelosMedia
@testable import DelosUI

/// The statistics overlay's slots and pages (Android `StatsMetricTest`, #162).
@Suite struct StatsMetricTests {
    @Test func pinsAndTheRowShowEveryReadingExactlyOnce() {
        let shown = StatsMetric.pins + statsRow { _ in true }.flatMap(\.metrics)
        #expect(shown.count == StatsMetric.allCases.count)
        #expect(Set(shown) == Set(StatsMetric.allCases))
    }

    @Test func readingsAStreamCannotHaveAreLeftOutAndTheirEmptyGroupWithThem() {
        // A PC stream without the upscaler, DELOS Tide or a host processing report
        let pc = StreamStatistics(width: 1920, height: 1080, codec: "AV1", hdr: false, incomingFPS: 60, bandwidthKiBPerSecond: 0,
                                  videoPackets: 0, fecPackets: 0)
        let hidden = Set(StatsMetric.allCases.filter { !statsApplicable($0, pc, encrypted: false) })
        #expect(hidden == [.host, .upscale, .generation, .pyrowave, .colour, .sharpen, .repairs, .keyframeWaits, .gameShown, .encryption,
                           .audio, .audioDelay])
        let row = statsRow { !hidden.contains($0) }
        #expect(row.flatMap(\.metrics) == StatsMetric.pages.flatMap { $0 }.filter { !hidden.contains($0) })
        // The three timing sections are one group under the first one's tag; the console's group has nothing left
        #expect(row.map(\.section) == [0, 1, 4, 6, 7])
        // A PlayStation stream with DELOS Tide brings the console's figures and Tide's readings back
        var ps = pc
        ps.hostAverageMilliseconds = 3
        ps.gameFPS = 60
        ps.renderingFPS = 120
        ps.console = ConsoleStatistics(targetKbps: 30_000, repairedFrames: 0, lostFrames: 0, keyframeWaits: 0)
        for metric in [StatsMetric.host, .generation, .gameShown, .repairs, .keyframeWaits] {
            #expect(statsApplicable(metric, ps, encrypted: true), "\(metric)")
        }
        // PyroWave's decoding shows in a PyroWave stream
        var pyro = pc
        pyro.codec = "PyroWave"
        #expect(statsApplicable(.pyrowave, pyro, encrypted: false))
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
        #expect(statsDecoderName("VideoToolbox + Metal") == "Apple")
        #expect(statsDecoderName("AVSampleBufferDisplayLayer") == "Apple")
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
        s.clientMilliseconds = 10.44
        var m = StreamMeasurements()
        m.decodedFPS = 120
        m.decodeMilliseconds = 1.414
        m.refreshHz = 120
        s.measurements = m
        let v = statsValues(s, active: "On", inactive: "Off", encryption: nil, locale: Locale(identifier: "en_US"))
        #expect(v.count == StatsMetric.allCases.count)
        #expect(v[StatsMetric.drawn.rawValue] == "120 fps")
        #expect(v[StatsMetric.low.rawValue] == "—")
        #expect(v[StatsMetric.jitter.rawValue] == "0.53 ms")
        #expect(v[StatsMetric.decode.rawValue] == "1.41 ms")
        // The client's 10.44 ms plus half the 3 ms round trip; the PC reports no processing time here
        #expect(v[StatsMetric.total.rawValue] == "11.9 ms")
        #expect(v[StatsMetric.host.rawValue] == "—")
        #expect(v[StatsMetric.loss.rawValue] == "—")
        #expect(v[StatsMetric.target.rawValue] == "200 Mb/s")
        #expect(v[StatsMetric.receiveRate.rawValue] == "148.2 Mb/s")
        #expect(v[StatsMetric.gameShown.rawValue] == "60 / 120 fps")
        #expect(v[StatsMetric.decoder.rawValue] == "Apple")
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

    /// The audio readings (Android `StatsMetric.AUDIO`): the layout, with the spatial word when the system spatializes it,
    /// and DELOS for Apple's delay ahead of the output.
    @Test func audioReadsItsLayoutSpatialStateAndDelay() {
        var s = StreamStatistics(width: 1920, height: 1080, codec: "HEVC", hdr: false, incomingFPS: 60, bandwidthKiBPerSecond: 0,
                                 videoPackets: 0, fecPackets: 0)
        let us = Locale(identifier: "en_US")
        func values(_ spatial: String = "spatial") -> [String] {
            statsValues(s, active: "On", inactive: "Off", encryption: nil, spatial: spatial, locale: us)
        }
        #expect(values()[StatsMetric.audio.rawValue] == "—")
        s.audio = AudioPlaybackState(channels: 8, path: .system, spatial: true, delayMilliseconds: 42.26)
        #expect(statsApplicable(.audio, s, encrypted: false) && statsApplicable(.audioDelay, s, encrypted: false))
        #expect(values()[StatsMetric.audio.rawValue] == "7.1 spatial")
        #expect(values()[StatsMetric.audioDelay.rawValue] == "42.3 ms")
        // The longest spatial word still fits the slot
        #expect(values("просторовий")[StatsMetric.audio.rawValue].count <= StatsMetric.audio.slots)
        s.audio = AudioPlaybackState(channels: 2, path: .engine, spatial: false, delayMilliseconds: nil)
        #expect(values()[StatsMetric.audio.rawValue] == "2.0")
        #expect(values()[StatsMetric.audioDelay.rawValue] == "—")
    }

    @Test func theEncryptionReadingCountsTheEncryptedStreams() {
        #expect(statsEncryptionText(StreamEncryption(video: true, audio: true, control: true)) == L("common_on"))
        #expect(statsEncryptionText(StreamEncryption(video: nil, audio: false, control: false)) == L("common_off"))
        #expect(statsEncryptionText(StreamEncryption(video: true, audio: false, control: true)) == "2/3 \(L("common_on"))")
    }

    @MainActor @Test func theRowRunsOnAfterASwipeHoldAndWrapsWithinOneCopy() {
        let ticker = StatsTicker()
        _ = ticker.advance(now: 0, speed: 50, length: 400)
        #expect(abs(ticker.advance(now: 1, speed: 50, length: 400) - 50) < 0.01)
        // A swipe right by 80 goes back past the start: the row wraps to the end of the copy
        ticker.drag(to: 80)
        #expect(abs(ticker.advance(now: 2, speed: 50, length: 400) - 370) < 0.01)
        // Lifted at 2 s: it waits five seconds, then runs on
        ticker.release(now: 2, hold: 5)
        #expect(abs(ticker.advance(now: 6, speed: 50, length: 400) - 370) < 0.01)
        #expect(abs(ticker.advance(now: 8, speed: 50, length: 400) - 20) < 0.01)
    }

    /// StatsMetricTest.readingsThatChangeLengthNeverMoveWhatIsInView of DELOS for Android, at 2 points a stage pixel.
    @MainActor @Test func readingsThatChangeLengthNeverMoveWhatIsInView() {
        let ticker = StatsTicker()
        let key = { (metric: StatsMetric) in metric.rawValue }
        // Before the row has run, a pinned reading growing ("—" becoming "60") does not start it part-way along
        #expect(ticker.slot(key: key(.drawn), width: 10, pinned: true, scale: 2) == 10)
        #expect(ticker.slot(key: key(.drawn), width: 16.5, pinned: true, scale: 2) == 16.5)
        #expect(ticker.slot(key: key(.target), width: 30, pinned: false, scale: 2) == 30)
        ticker.placed(key: key(.target), end: 100)
        #expect(ticker.slot(key: key(.decode), width: 20, pinned: false, scale: 2) == 20)
        ticker.placed(key: key(.decode), end: 300)
        _ = ticker.advance(now: 0, speed: 50, length: 1000)
        #expect(abs(ticker.advance(now: 4, speed: 50, length: 1000) - 200) < 0.01)
        // A value that gets shorter keeps its width, so nothing after it moves back
        #expect(ticker.slot(key: key(.target), width: 23.5, pinned: false, scale: 2) == 30)
        #expect(abs(ticker.advance(now: 4, speed: 50, length: 1000) - 200) < 0.01)
        // Growing wider before the left edge (it ends at 100, the row stands at 200), the row moves on with it
        #expect(ticker.slot(key: key(.target), width: 36.5, pinned: false, scale: 2) == 36.5)
        #expect(abs(ticker.advance(now: 4, speed: 50, length: 1013) - 213) < 0.01)
        // A reading in view that grows does not move the row
        #expect(ticker.slot(key: key(.decode), width: 26.5, pinned: false, scale: 2) == 26.5)
        #expect(abs(ticker.advance(now: 4, speed: 50, length: 1026) - 213) < 0.01)
        // A pinned reading that grows pushes the row's window right: the row moves on by as much
        #expect(ticker.slot(key: key(.drawn), width: 23, pinned: true, scale: 2) == 23)
        #expect(abs(ticker.advance(now: 4, speed: 50, length: 1026) - 226) < 0.01)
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
/// `ScreenshotButtonTest`, owner 2026-12-05), on the Apple devices' stages at every interface scale.
@Suite struct StatsMenuLayoutTests {
    private typealias M = StreamMenuLayout
    private let sizes = TestPanels.sizes
    /// The PlayStation dock without and with Brightness, and the PC's.
    private static let tileCounts = [7, 8, 9]

    /// 16:9, the 11" and 13" iPads, a MacBook window, the large and small iPhones in landscape (points), by the point rule at the
    /// interface size [size].
    private func stages(_ size: Double) -> [(String, Stage)] {
        [(1920, 1080), (1194, 834), (1366, 1024), (1512, 982), (932, 430), (852, 393)].map { w, h in
            ("\(w)×\(h)", Stage(size: CGSize(width: w, height: h), sizing: StageSizing(size: size)))
        }
    }

    @Test func theNotchStaysClearOfTheTallestCardAndTheHeadOnEveryStage() {
        #expect(M.compactStatsBottom(safeTop: 0, scale: 1) == M.statsCompactHeight)
        for size in sizes {
            for (name, stage) in stages(size) {
                let head = StreamMenu.headTop(stage)
                #expect(M.compactStatsBottom(safeTop: 0, scale: 1) < M.tallestCardTop(safeTop: 0), "\(name)")
                #expect(M.compactStatsBottom(safeTop: 0, scale: 1) < head, "\(name) at \(size)")
                #expect(M.compactStatsClearOfMenu(safeTop: 0, headTop: head, scale: 1), "\(name) at \(size)")
            }
        }
    }

    @Test func aDeepCutoutAtTheTopPushesThePillIntoTheCardSoItHides() {
        let head = StreamMenu.headTop(Stage(size: CGSize(width: 1920, height: 1080)))
        // The card's margin is 120 from the stage's top (Android CompactStatsMenuTest: 55 stays, 56 hides)
        #expect(M.compactStatsClearOfMenu(safeTop: 55, headTop: head, scale: 1))
        #expect(!M.compactStatsClearOfMenu(safeTop: 56, headTop: head, scale: 1))
        #expect(!M.compactStatsClearOfMenu(safeTop: 90, headTop: head, scale: 1))
    }

    /// Android CompactStatsMenuTest `aLargerNotchHidesUnderAShallowerCutoutASmallerOneUnderADeeperOne`.
    @Test func aLargerNotchHidesUnderAShallowerCutoutASmallerOneUnderADeeperOne() {
        let head = StreamMenu.headTop(Stage(size: CGSize(width: 1920, height: 1080)))
        // 120 %: the notch is 76.8 high, so it ends above the card's 120 margin only under a cutout up to 43 px. 80 %: 51.2 high,
        // under the half margin the card keeps below a deep cutout (``tallestCardTop``), so it stays even under 90 px, where 100 % hides
        #expect(M.compactStatsClearOfMenu(safeTop: 43, headTop: head, scale: StatsSize.scale(120)))
        #expect(!M.compactStatsClearOfMenu(safeTop: 44, headTop: head, scale: StatsSize.scale(120)))
        #expect(M.compactStatsClearOfMenu(safeTop: 90, headTop: head, scale: StatsSize.scale(80)))
        #expect(!M.compactStatsClearOfMenu(safeTop: 90, headTop: head, scale: 1))
    }

    /// Android CompactStatsMenuTest `theMenuBoxesGrowWithTheOverlayWhileTheWindowsInsetsStay`.
    @Test func theMenuBoxesGrowWithTheOverlayWhileTheWindowsInsetsStay() {
        let safe = EdgeInsets(top: 10, leading: 30, bottom: 0, trailing: 20)
        let full = M.statsMenuBox(compact: false, safe: safe, stageWidth: 1920, scale: 1.2)
        #expect(abs(full.left - (M.statsEdgeInset * 1.2 + 30)) < 0.01)
        #expect(abs(full.top - (M.statsEdgeInset * 1.2 + 10)) < 0.01)
        #expect(abs(full.right - full.left - M.statsFullWidth * 1.2) < 0.01)
        #expect(abs(full.bottom - full.top - M.statsFullHeaderHeight * 1.2) < 0.01)
        let compact = M.statsMenuBox(compact: true, safe: safe, stageWidth: 1920, scale: 0.8)
        #expect(abs(compact.left - (M.statsEdgeInset * 0.8 + 30)) < 0.01)
        #expect(abs(compact.right - (1920 - M.statsEdgeInset * 0.8 - 20)) < 0.01)
        #expect(compact.top == 10)
        #expect(abs(compact.bottom - (10 + M.statsCompactHeight * 0.8)) < 0.01)
        // At 120 % Full's header (46 + 56 grown to 122.4) reaches the 16:9 card's 120 margin, so it hides; 115 % still stays
        let head = StreamMenu.headTop(Stage(size: CGSize(width: 1920, height: 1080)))
        #expect(!M.fullStatsClearOfMenu(safe: EdgeInsets(), stageWidth: 1920, headTop: head, scale: StatsSize.scale(120)))
        #expect(M.fullStatsClearOfMenu(safe: EdgeInsets(), stageWidth: 1920, headTop: head, scale: StatsSize.scale(115)))
    }

    /// Android StatsOverlayPageTest `aStoredSizeIsKeptInsideTheSlidersRangeOnItsSteps`.
    @Test func aStoredSizeIsKeptInsideTheSlidersRangeOnItsSteps() {
        #expect(StatsSize.clamp(StatsSize.defaultPercent) == 100)
        #expect(StatsSize.clamp(0) == 80 && StatsSize.clamp(500) == 120)
        #expect(StatsSize.clamp(82) == 80 && StatsSize.clamp(83) == 85 && StatsSize.clamp(117) == 115 && StatsSize.clamp(118) == 120)
        for percent in stride(from: StatsSize.min, through: StatsSize.max, by: StatsSize.step) { #expect(StatsSize.clamp(percent) == percent) }
        #expect(StatsSize.scale(120) == 1.2 && StatsSize.scale(60) == 0.8)
    }

    /// Android CompactStatsMenuTest `fullStatsStayOverTheMenuOnlyWhereTheirHeaderEndsAboveTheTallestCard`. The popover keeps its
    /// 120 margin on every Apple stage that keeps the prototype's dock, so the header (46 + 56) ends above the card on all.
    @Test func fullStatsStayOverTheMenuOnlyWhereTheirHeaderEndsAboveTheTallestCard() {
        for size in sizes {
            for (name, stage) in stages(size) where !stage.compact {
                #expect(M.fullStatsClearOfMenu(safe: EdgeInsets(), stageWidth: stage.width, headTop: StreamMenu.headTop(stage), scale: 1), "\(name) at \(size)")
            }
        }
        // A compact stage's card reaches 48 px from the top (Android): Full would lie over its back button and title, so it hides
        let k = Stage.minPointsPerPixel
        for (w, h) in [(1098.6, 956.8), (1082.5, 721.6)] {
            let compact = Stage(size: CGSize(width: w * k, height: h * k))
            #expect(!M.fullStatsClearOfMenu(safe: EdgeInsets(), stageWidth: compact.width, headTop: StreamMenu.headTop(compact),
                                             scale: 1, margin: M.popoverMargin(compact)))
        }
        // A cutout at the top moves the header down with it: on the 16:9 dock the header (46 + 56) keeps 18 px under the card's margin
        let head = StreamMenu.headTop(Stage(size: CGSize(width: 1920, height: 1080)))
        #expect(M.fullStatsClearOfMenu(safe: EdgeInsets(top: 17, leading: 0, bottom: 0, trailing: 0), stageWidth: 1920, headTop: head, scale: 1))
        #expect(!M.fullStatsClearOfMenu(safe: EdgeInsets(top: 18, leading: 0, bottom: 0, trailing: 0), stageWidth: 1920, headTop: head, scale: 1))
    }

    @Test func theHeadTopFollowsTheDock() {
        // 16:9: tiles at 628, the head's bottom 46 above them, a one-line name (41.4), the gap and the two stacked hints
        #expect(abs(M.dockHeadTop(tilesTop: 628, hintsInRow: false) - (628 - 46 - 163.4)) < 0.01)
        #expect(abs(StreamMenu.tilesTop(Stage(size: CGSize(width: 1920, height: 1080))) - 628) < 0.01)
    }

    @Test func theButtonSitsJustAboveTheTileRowWithItsRightEdgeOnTheLastTiles() {
        for size in sizes {
            for (name, stage) in stages(size) {
                for count in Self.tileCounts {
                    let g = DockGeometry(count: count, width: stage.width)
                    let top = StreamMenu.tilesTop(stage)
                    let width = M.cameraWidth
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
        for size in sizes {
            for (name, stage) in stages(size) where !stage.compact {
                for count in Self.tileCounts {
                    let g = DockGeometry(count: count, width: stage.width)
                    let top = StreamMenu.tilesTop(stage)
                    let b = M.screenshotButtonBox(g, tilesTop: top, width: M.cameraWidth)
                    // The longest name (900 px) with its hints, every focused tile's ring, Full or Compact over the menu
                    let head = M.dockHeadBox(g, tilesTop: top, headTop: StreamMenu.headTop(stage), headWidth: M.titleMaxWidth)
                    let stats = [true, false].map {
                        M.statsMenuBox(compact: $0, safe: EdgeInsets(), stageWidth: stage.width, scale: 1)
                    }
                    for index in 0..<(g.scrolls ? 0 : count) {
                        let ring = M.tileRingBox(tileCenter: g.tileCenter(index), tilesTop: top, shift: 0)
                        #expect(M.screenshotButtonShows(b, others: [head, ring] + stats), "\(name) at \(size), \(count) tiles, tile \(index)")
                    }
                }
            }
        }
    }

    @Test func anOpenCardHidesItWhereItWouldTouchIt() {
        let stage = Stage(size: CGSize(width: 1920, height: 1080))
        let g = DockGeometry(count: 9, width: stage.width)
        let top = StreamMenu.tilesTop(stage)
        let b = M.screenshotButtonBox(g, tilesTop: top, width: M.cameraWidth, shift: M.dockShift)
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
