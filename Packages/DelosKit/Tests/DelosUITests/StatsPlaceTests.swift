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

        func layout(_ settings: GeranosSettings, _ room: GeranosRoom = .none) -> GeranosLayout {
            GeranosLayout(width: Float((width - side) * mm), height: Float(height * mm), settings: settings, room: room)
        }

        /// What the compact statistics at [scale] ask for, as the stream's screen does.
        func room(_ scale: Double, _ words: StatsPlace.Words) -> GeranosRoom {
            let own = stage.zoomed(by: scale), room = StatsPlace.compactRoom(stage: own, scale: scale, words: words)
            return GeranosRoom(want: Float(own.px(room.want) * mm), least: Float(own.px(room.least) * mm))
        }

        /// The controls that show, as ``GeranosControls/places`` tells them.
        func controls(_ settings: GeranosSettings, drawer: Bool, room: GeranosRoom = .none) -> [StageBox] {
            let layout = layout(settings, room), touch = GeranosTouch(layout)
            if drawer, let more = layout.controls.first(where: { $0.button == .more }) { touch.down(1, more.x, more.y, now: 0); touch.up(1, now: 50) }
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

    private static func place(_ stage: Stage, _ position: StatsPosition, _ taken: [StageBox], scale: Double = 1,
                              words: StatsPlace.Words = words("en"), height: Double = fullHeight) -> StatsPlace? {
        StatsPlace.of(
            position: position, stage: stage.zoomed(by: scale), air: StatsPlace.air / scale,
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

    @Test(arguments: screens.indices) func theFullStatisticsNeverComeNearAControl(_ index: Int) {
        let screen = Self.screens[index], stage = screen.stage
        let languages = [Self.words("en"), Self.words("en", tide: true), Self.words("de"), Self.words("uk"), Self.words("ja")]
        for (settings, drawer) in Self.layouts {
            let taken = screen.controls(settings, drawer: drawer)
            do {
                for scale in [0.8, 1, 1.2] {
                    for position in StatsPosition.allCases {
                        for words in languages {
                            let place = Self.place(stage, position, taken, scale: scale, words: words)
                            let own = place?.box ?? Self.home(stage.zoomed(by: scale), compact: false, position, words: words)
                            let box = StageBox(left: own.left * scale, top: own.top * scale, right: own.right * scale, bottom: own.bottom * scale)
                            let ok = !taken.contains { box.near($0, air: StatsPlace.air - 0.05) }
                                && box.left >= stage.safe.leading && box.top >= stage.safe.top && box.right <= stage.width && box.bottom <= stage.height
                                && (place.map { place in
                                    (place.full || place.pins >= 1)
                                        && (place.full || Self.readings(place, words) <= place.box.right - place.box.left + 0.05)
                                } ?? true)
                            if !ok {
                                Issue.record("\(screen.name) \(settings.kind) \(settings.size) touchpad=\(settings.touchpad) drawer=\(drawer) \(scale) \(position) \(words.sign): \(box) \(String(describing: place))")
                            }
                        }
                    }
                }
            }
        }
    }

    private static let upper: Set<GeranosButton> = [.back, .guide, .start, .touchpad, .more, .l3, .r3], corners: Set<GeranosButton> = [.lt, .lb, .rt, .rb]

    /// The controls and the sticks at rest.
    private static func discs(_ layout: GeranosLayout) -> [GeranosSpot] {
        let stick = GeranosLayout.stick * layout.scale
        return layout.controls.map { GeranosSpot(x: $0.x, y: $0.y, radius: $0.radius) } + [GeranosSpot(x: layout.stickX, y: layout.stickY, radius: stick)]
            + (layout.look ? [] : [GeranosSpot(x: layout.rightX, y: layout.rightY, radius: stick)])
    }

    private static func closest(_ layout: GeranosLayout) -> Float {
        let all = discs(layout)
        return all.indices.flatMap { i in all[..<i].map { hypot(all[i].x - $0.x, all[i].y - $0.y) - all[i].radius - $0.radius } }.min()!
    }

    @Test(arguments: screens.indices) func theCompactStatisticsStandAsWithoutTouchControlsEverywhere(_ index: Int) {
        let screen = Self.screens[index], stage = screen.stage
        for (settings, drawer) in Self.layouts {
            let before = screen.layout(settings)
            for scale in [0.8, 1, 1.2] {
                for words in [Self.words("en"), Self.words("de"), Self.words("uk"), Self.words("ja")] {
                    let name: Comment = "\(screen.name) \(settings.kind) \(settings.size) touchpad=\(settings.touchpad) drawer=\(drawer) \(scale) \(words.sign)"
                    let room = screen.room(scale, words), after = screen.layout(settings, room)
                    // The place without touch controls, and at least the least air below it
                    let box = Self.home(stage.zoomed(by: scale), compact: true, .topLeft, words: words)
                    #expect(screen.controls(settings, drawer: drawer, room: room).allSatisfy { $0.top >= box.bottom * scale + StatsPlace.leastAir - 0.1 }, name)
                    // Nothing gets too close to anything, and nothing leaves the screen
                    #expect(Self.closest(after) >= min(GeranosLayout.closest, Self.closest(before) * after.scale / before.scale) - 0.01, name)
                    #expect(Self.discs(after).allSatisfy { $0.x - $0.radius >= 0 && $0.x + $0.radius <= after.width && $0.y + $0.radius <= after.height }, name)
                    guard after.scale == before.scale else {
                        #expect(after.scale < before.scale, name)
                        continue
                    }
                    // In the same size only what stood in the way goes, straight down
                    #expect(zip(before.controls, after.controls).allSatisfy { a, b in
                        let may = a.y < before.height / 2 && (Self.upper.contains(a.button) || settings.kind == .gamepad && Self.corners.contains(a.button))
                        return a.button == b.button && a.x == b.x && a.radius == b.radius && (may ? b.y >= a.y : b.y == a.y)
                    }, name)
                    #expect(before.stickX == after.stickX && before.stickY == after.stickY && before.rightX == after.rightX && before.rightY == after.rightY, name)
                }
            }
        }
    }

    /// At the usual sizes of both the controls keep their size on nearly every device.
    @Test func theLayoutGetsSmallerOnlyWhereNothingElseHelps() {
        var smaller: [String: Int] = [:]
        for screen in Self.screens {
            for kind in GeranosKind.allCases {
                let settings = GeranosSettings(kind: kind), before = screen.layout(settings).scale, after = screen.layout(settings, screen.room(1, Self.words("en"))).scale
                if after < before { smaller["\(screen.name) \(kind)"] = Int(((1 - after / before) * 1000).rounded()) }
            }
        }
        // Only on the smallest iPhones, by a fortieth at most
        #expect(smaller.allSatisfy { ($0.key.hasPrefix("iPhone SE") || $0.key.hasPrefix("iPhone 13 mini")) && $0.value < 25 }, "\(smaller)")
    }

    /// Like a gamepad on a 20:9 phone: a higher one takes an earlier step.
    @Test func theStepsForTheStatisticsFollowEachOther() {
        func y(_ layout: GeranosLayout, _ button: GeranosButton) -> GeranosControl { layout.controls.first { $0.button == button }! }
        func gap(_ a: GeranosControl, _ b: GeranosControl) -> Float { hypot(a.x - b.x, a.y - b.y) - a.radius - b.radius }
        var steps: [Int] = []
        for mm in stride(from: Float(55), through: 75, by: 0.05) {
            let settings = GeranosSettings(kind: .gamepad), room = GeranosRoom(want: 88 * mm / 1080, least: 76 * mm / 1080)
            let layout = GeranosLayout(width: mm * 20 / 9, height: mm, settings: settings, room: room)
            let rt = y(layout, .rt), rb = y(layout, .rb)
            if layout.scale < GeranosLayout(width: layout.width, height: mm, settings: settings).scale {
                steps.append(4)
            } else if rt.y - rt.radius < room.want - 0.01 {
                steps.append(3)
            } else if rb.y - rt.y < 12 * layout.scale - 0.01 {
                steps.append(2)
                #expect(abs(gap(rb, rt) - gap(rb, y(layout, .y))) < 0.01 && gap(rb, rt) >= 1.29, "\(mm)")
            } else {
                steps.append(1)
            }
        }
        #expect(Set(steps) == [1, 2, 3, 4] && steps == steps.sorted(by: >), "each only where the one before does not do")
    }

    @Test func withoutControlsNothingMoves() {
        for screen in Self.screens {
            for position in StatsPosition.allCases {
                #expect(Self.place(screen.stage, position, []) == nil)
            }
        }
    }

    private static let plain = Stage(size: CGSize(width: 1920, height: 1080))

    @Test func aFreePlaceIsKeptAndTheSmallestMoveIsMadeInTheChosenHalf() throws {
        let far = StageBox(left: 900, top: 1000, right: 1000, bottom: 1070)
        #expect(Self.place(Self.plain, .topLeft, [far], height: 700) == nil)
        let corner = StageBox(left: 0, top: 0, right: 120, bottom: 100)
        let moved = try #require(Self.place(Self.plain, .topLeft, [corner], height: 500))
        #expect(moved.full && moved.box == StageBox(left: 46, top: 124, right: 706, bottom: 624))
        let corners = [(0.0, 0.0), (1860, 0), (0, 1020), (1860, 1020)].map { StageBox(left: $0.0, top: $0.1, right: $0.0 + 60, bottom: $0.1 + 60) }
        for position in StatsPosition.allCases {
            let box = try #require(Self.place(Self.plain, position, corners, height: 500)).box
            #expect(position.leading ? box.right <= 960 : box.left >= 960, "\(position) \(box)")
        }
    }

    @Test func fullGivesWayToTwoLinesOnItsSide() throws {
        // The middle of the height is taken on both sides: no room for a panel, a free band above it
        let taken = [StageBox(left: 0, top: 300, right: 1920, bottom: 800), StageBox(left: 930, top: 0, right: 990, bottom: 60)]
        for position in StatsPosition.allCases {
            let place = try #require(Self.place(Self.plain, position, taken, height: 500))
            #expect(place.twoLines && !place.full && place.pins == 4, "\(position)")
            #expect(position.leading ? place.box.left == 46 : place.box.right == 1874, "\(position) \(place.box)")
        }
    }

    @Test func gapsShrinkBeforeReadingsLeave() throws {
        /// The top edge is free for [width] beside the left margin, and nothing else is.
        func beside(_ width: Double) throws -> StatsPlace {
            try #require(Self.place(Self.plain, .topLeft, [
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
