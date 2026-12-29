import CoreGraphics
import DelosCore
import DelosData
import DelosMedia
import SwiftUI
import Testing
@testable import DelosUI

/// The statistics beside DELOS Geranos (design system, L19; `StatsPlaceTest` of DELOS for Android): never over a control, on every ordinary
/// iPhone and iPad, with every layout and size of both.
@Suite struct StatsPlaceTests {
    /// A screen [width] x [height] points of [ppi] at [scale] pixels per point; an iPhone's landscape safe area [side] and [bottom], points,
    /// whose camera [island] is on the left or the right.
    private struct Screen {
        let name: String
        let width: Double, height: Double
        let mm: Double
        let side: Double
        let islandLeft: Bool
        let stage: Stage

        init(_ name: String, _ width: Double, _ height: Double, ppi: Double, scale: Double, side: Double = 0, bottom: Double = 0, islandLeft: Bool = true) {
            (self.name, self.width, self.height, self.side, self.islandLeft) = (name, width, height, side, islandLeft)
            mm = 25.4 * scale / ppi
            stage = Stage(size: CGSize(width: width, height: height), safeArea: EdgeInsets(top: 0, leading: side, bottom: bottom, trailing: side),
                          sizing: StageSizing(mmPerPoint: mm))
        }

        /// The controls that show, as ``GeranosControls/places`` tells them.
        func controls(_ settings: GeranosSettings, drawer: Bool) -> [StageBox] {
            let layout = GeranosLayout(width: Float((width - side) * mm), height: Float(height * mm), settings: settings), touch = GeranosTouch(layout)
            if drawer, let more = layout.controls.first(where: { $0.button == .more }) { touch.down(1, more.x, more.y, now: 0) }
            let unit = 1 / (mm * stage.scale), inset = islandLeft ? side / stage.scale : 0
            func box(_ x: Float, _ y: Float, _ r: Float) -> StageBox {
                StageBox(left: inset + Double(x - r) * unit, top: Double(y - r) * unit, right: inset + Double(x + r) * unit, bottom: Double(y + r) * unit)
            }
            let stick = GeranosLayout.stick * layout.scale
            return layout.controls.filter { touch.shown($0) }.map { box($0.x, $0.y, $0.radius) } + [box(layout.stickX, layout.stickY, stick)]
                + (layout.look ? [] : [box(layout.rightX, layout.rightY, stick)])
        }
    }

    private static let screens = [
        Screen("iPhone SE", 667, 375, ppi: 326, scale: 2), Screen("iPhone 13 mini", 812, 375, ppi: 476, scale: 3, side: 50, bottom: 21),
        Screen("iPhone 18 Pro", 874, 402, ppi: 460, scale: 3, side: 62, bottom: 21),
        Screen("iPhone 18 Pro, turned", 874, 402, ppi: 460, scale: 3, side: 62, bottom: 21, islandLeft: false),
        Screen("iPhone 18 Pro Max", 956, 440, ppi: 460, scale: 3, side: 62, bottom: 21),
        Screen("iPad mini", 1133, 744, ppi: 326, scale: 2, bottom: 20), Screen("iPad 11", 1210, 834, ppi: 264, scale: 2, bottom: 20),
        Screen("iPad 13", 1376, 1032, ppi: 264, scale: 2, bottom: 20),
    ]

    private static func words(_ language: String, tide: Bool = false) -> StatsPlace.Words {
        func text(_ key: String) -> String { DockLabelsTests.catalog[key]![language]! }
        return StatsPlace.Words(
            sign: text("stats_overlay_sign"), long: StatsMetric.pins.map { text(StreamStatsOverlay.labelKey($0)) },
            short: ["FPS"] + ["stats_overlay_rtt", "stats_overlay_total_short", "stats_overlay_loss_short"].map(text), tide: tide)
    }

    private static let fullHeight = StatsPlace.fullHeight(Set(StatsMetric.allCases))

    private static let layouts: [(settings: GeranosSettings, drawer: Bool)] = GeranosKind.allCases.flatMap { kind in
        [Float(0.8), 1, 1.3, 1.6, 1.9, 2.2].flatMap { size in
            [false, true].flatMap { touchpad -> [(settings: GeranosSettings, drawer: Bool)] in
                let settings = GeranosSettings(kind: kind, size: size, touchpad: touchpad)
                var pinned = settings
                pinned.pins = [.lb, .rb, .dpad]
                return [(settings, false)] + (kind == .clean ? [(settings, true), (pinned, false)] : [])
            }
        }
    }

    private static func place(_ stage: Stage, compact: Bool, _ position: StatsPosition, _ taken: [StageBox], scale: Double = 1,
                              words: StatsPlace.Words = words("en"), height: Double = fullHeight) -> StatsPlace? {
        StatsPlace.of(
            compact: compact, position: position, stage: stage.zoomed(by: scale), air: StatsPlace.air / scale,
            taken: taken.map { StageBox(left: $0.left / scale, top: $0.top / scale, right: $0.right / scale, bottom: $0.bottom / scale) },
            fullHeight: height, words: words)
    }

    /// Today's place, pixels of the overlay's stage.
    private static func home(_ stage: Stage, compact: Bool, _ position: StatsPosition, words: StatsPlace.Words) -> StageBox {
        let inset = StreamMenuLayout.statsEdgeInset, left = inset + stage.safe.leading, right = stage.width - inset - stage.safe.trailing
        if compact {
            let fit = CompactStatsFit.fit(notchWidth: right - left, sign: words.sign, labels: words.long, short: words.short)
            return StageBox(left: left, top: stage.safe.top, right: right, bottom: stage.safe.top + fit.height)
        }
        let x = position.leading ? left : right - StreamMenuLayout.statsFullWidth
        let y = position.top ? inset + stage.safe.top : stage.height - inset - stage.safe.bottom - fullHeight
        return StageBox(left: x, top: y, right: x + StreamMenuLayout.statsFullWidth, bottom: y + fullHeight)
    }

    /// What the pinned readings, their gaps and what stands beside them need.
    private static func readings(_ place: StatsPlace, _ words: StatsPlace.Words) -> Double {
        2 * place.padding + Double(place.pins - 1) * place.gap + (0..<place.pins).reduce(0) { $0 + StatsPlace.pinWidth($1, words, short: place.shortPins) }
            + (place.sign ? CompactStatsFit.signWidth(words.sign) + (place.twoLines ? 0 : CompactStatsFit.run) : 0)
    }

    @Test(arguments: screens.indices) func theStatisticsNeverComeNearAControl(_ index: Int) {
        let screen = Self.screens[index], stage = screen.stage
        let languages = [Self.words("en"), Self.words("en", tide: true), Self.words("de"), Self.words("uk"), Self.words("ja")]
        for (settings, drawer) in Self.layouts {
            let taken = screen.controls(settings, drawer: drawer)
            for compact in [true, false] {
                for scale in [0.8, 1, 1.2] {
                    for position in compact ? [StatsPosition.topLeft] : StatsPosition.allCases {
                        for words in languages {
                            let place = Self.place(stage, compact: compact, position, taken, scale: scale, words: words)
                            let own = place?.box ?? Self.home(stage.zoomed(by: scale), compact: compact, position, words: words)
                            let box = StageBox(left: own.left * scale, top: own.top * scale, right: own.right * scale, bottom: own.bottom * scale)
                            let ok = !taken.contains { box.near($0, air: StatsPlace.air - 0.05) }
                                && box.left >= stage.safe.leading && box.top >= stage.safe.top && box.right <= stage.width && box.bottom <= stage.height
                                && (place.map { place in
                                    (place.full || place.pins >= 1) && !(compact && (place.full || place.twoLines))
                                        && (place.full || Self.readings(place, words) <= place.box.right - place.box.left + 0.05)
                                } ?? true)
                            if !ok {
                                Issue.record("\(screen.name) \(settings.kind) \(settings.size) touchpad=\(settings.touchpad) drawer=\(drawer) compact=\(compact) \(scale) \(position) \(words.sign): \(box) \(String(describing: place))")
                            }
                        }
                    }
                }
            }
        }
    }

    /// At its usual size Compact keeps at least three readings beside every layout at rest, on every device.
    @Test func compactKeepsItsReadings() throws {
        for screen in Self.screens {
            for kind in GeranosKind.allCases {
                let place = try #require(Self.place(screen.stage, compact: true, .topLeft, screen.controls(GeranosSettings(kind: kind), drawer: false)), "\(screen.name) \(kind)")
                #expect(place.pins >= 3, "\(screen.name) \(kind): \(place)")
            }
        }
    }

    @Test func withoutControlsNothingMoves() {
        for screen in Self.screens {
            for position in StatsPosition.allCases {
                #expect(Self.place(screen.stage, compact: true, position, []) == nil && Self.place(screen.stage, compact: false, position, []) == nil)
            }
        }
    }

    private static let plain = Stage(size: CGSize(width: 1920, height: 1080))

    @Test func aFreePlaceIsKeptAndTheSmallestMoveIsMadeInTheChosenHalf() throws {
        let far = StageBox(left: 900, top: 1000, right: 1000, bottom: 1070)
        #expect(Self.place(Self.plain, compact: false, .topLeft, [far], height: 700) == nil)
        #expect(Self.place(Self.plain, compact: true, .topLeft, [far]) == nil)
        let corner = StageBox(left: 0, top: 0, right: 120, bottom: 100)
        let moved = try #require(Self.place(Self.plain, compact: false, .topLeft, [corner], height: 500))
        #expect(moved.full && moved.box == StageBox(left: 46, top: 124, right: 706, bottom: 624))
        let corners = [(0.0, 0.0), (1860, 0), (0, 1020), (1860, 1020)].map { StageBox(left: $0.0, top: $0.1, right: $0.0 + 60, bottom: $0.1 + 60) }
        for position in StatsPosition.allCases {
            let box = try #require(Self.place(Self.plain, compact: false, position, corners, height: 500)).box
            #expect(position.leading ? box.right <= 960 : box.left >= 960, "\(position) \(box)")
        }
    }

    @Test func fullGivesWayToTwoLinesOnItsSide() throws {
        // The middle of the height is taken on both sides: no room for a panel, a free band above it
        let taken = [StageBox(left: 0, top: 300, right: 1920, bottom: 800), StageBox(left: 930, top: 0, right: 990, bottom: 60)]
        for position in StatsPosition.allCases {
            let place = try #require(Self.place(Self.plain, compact: false, position, taken, height: 500))
            #expect(place.twoLines && !place.full && place.pins == 4, "\(position)")
            #expect(position.leading ? place.box.left == 46 : place.box.right == 1874, "\(position) \(place.box)")
        }
    }

    @Test func gapsShrinkBeforeReadingsLeave() throws {
        /// The top edge is free for [width] beside the left margin, and nothing else is.
        func beside(_ width: Double) throws -> StatsPlace {
            try #require(Self.place(Self.plain, compact: true, .topLeft, [
                StageBox(left: 46 + width + 24, top: 0, right: 1920, bottom: 1080), StageBox(left: 0, top: 88, right: 1920, bottom: 1080),
            ]))
        }
        let places = try stride(from: 1500.0, through: 170, by: -10).map(beside)
        #expect(places.first?.sign == true && places.first?.pins == 4 && places.first?.hangs == true)
        var counts: [Int] = []
        for place in places where counts.last != place.pins { counts.append(place.pins) }
        #expect(counts == [4, 3, 2, 1], "one leaves after the other")
        #expect(abs(places.last { $0.pins == 4 }!.gap - StatsPlace.tight.gap) < 1.5, "the gaps first")
        #expect(abs(places.first { !$0.sign }!.gap - StatsPlace.loose.gap) < 1.5)
        #expect(try beside(60).none, "no room, no statistics")
    }

    #if os(macOS)
    /// How many rows of [image] have anything drawn, from the first to the last one.
    private static func rows(_ image: CGImage) -> Double {
        var alpha = [UInt8](repeating: 0, count: image.width * image.height)
        alpha.withUnsafeMutableBytes { bytes in
            let context = CGContext(data: bytes.baseAddress, width: image.width, height: image.height, bitsPerComponent: 8, bytesPerRow: image.width,
                                    space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.alphaOnly.rawValue)
            context?.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
        }
        let drawn = (0..<image.height).filter { row in alpha[(row * image.width)..<((row + 1) * image.width)].contains { $0 > 8 } }
        return drawn.isEmpty ? 0 : Double(drawn.last! - drawn.first! + 1)
    }

    /// Full is never higher than the room it is given, with every reading and with few.
    @MainActor @Test func fullIsNoHigherThanItsRoom() {
        var few = StreamStatistics.healthPreview
        few.audio = nil
        few.encryption = nil
        var many = few
        many.hostAverageMilliseconds = 5
        many.gameFPS = 60
        many.codec = "PyroWave"
        many.audio = AudioPlaybackState(channels: 6, path: .engine, spatial: true, delayMilliseconds: 31)
        many.encryption = StreamEncryption(video: true, audio: true, control: true)
        for statistics in [few, many] {
            let shown = Set(StatsMetric.allCases.filter { statsApplicable($0, statistics, encrypted: statistics.encryption != nil) })
            let room = StatsPlace.fullHeight(shown)
            let overlay = StreamStatsOverlay(statistics: statistics, compact: false, motion: StatsMotion(shown: true))
                .environment(\.stage, Self.plain).frame(width: 1920, height: 1080)
            guard let image = ImageRenderer(content: overlay).cgImage else {
                Issue.record("the overlay draws")
                continue
            }
            let drawn = Self.rows(image)
            #expect(drawn > 300 && drawn <= room && room - drawn < 40, "\(shown.count) readings: \(drawn) in \(room)")
        }
    }
    #endif
}
