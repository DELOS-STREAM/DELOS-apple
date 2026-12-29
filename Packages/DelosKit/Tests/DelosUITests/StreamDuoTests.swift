import CoreGraphics
import CoreText
import DelosCore
import DelosData
import DelosInput
import DelosMedia
import Foundation
import SwiftUI
import Testing
@testable import DelosUI

/// A stream in iPhone Duo's poses: where the picture, the controls, the menu and the keyboard stand, and whose finger is whose.
@MainActor @Suite struct StreamDuoTests {
    private static let duos = (DuoTests.all + [DuoWindow(size: CGSize(width: 678, height: 466), safe: EdgeInsets(top: 0, leading: 0, bottom: 20, trailing: 84))]).map { Duo($0) }
    private static let aspects = [16.0 / 9, 951.0 / 669, 4.0 / 3, 21.0 / 9, 9.0 / 16]

    private static func duo(_ pose: DuoPose, aspect: Double = 16.0 / 9, touch: Bool = true, topAligned: Bool = false, beside: Bool = false) -> StreamDuo {
        StreamDuo(duos.first { $0.pose == pose }!, aspect: aspect, touch: touch, topAligned: topAligned, beside: beside, camera: pose == .closed ? 82 : 0)
    }

    // MARK: The window

    /// The renderer fits the picture into the middle of the video view: that is where the layout says it is.
    @Test func theRendererPutsThePictureWhereTheLayoutSays() throws {
        for pose in [DuoPose.closed, .tall, .clamshell] {
            for aspect in Self.aspects {
                for touch in [true, false] {
                    let duo = Self.duo(pose, aspect: aspect, touch: touch), picture = try #require(duo.picture), view = duo.surface
                    let width = min(view.width, view.height * aspect), height = width / aspect
                    let drawn = CGRect(x: view.midX - width / 2, y: view.midY - height / 2, width: width, height: height)
                    #expect(abs(drawn.minX - picture.minX) < 0.01 && abs(drawn.minY - picture.minY) < 0.01 && abs(drawn.height - picture.height) < 0.01,
                            "\(pose) \(aspect) \(touch)")
                    #expect(duo.duo.window.insetBy(dx: -0.01, dy: -0.01).contains(picture))
                }
            }
        }
    }

    @Test func theControlsAreNeverOverThePictureNorInTheFold() throws {
        for pose in [DuoPose.closed, .tall, .clamshell] {
            for aspect in Self.aspects {
                let duo = Self.duo(pose, aspect: aspect), controls = try #require(duo.controls), touches = try #require(duo.touches)
                let picture = try #require(duo.picture)
                #expect(!controls.intersects(picture) && !touches.intersects(picture))
                #expect(controls.height >= StreamDuo.leastControls - 0.01 && controls.maxY == duo.duo.window.maxY - 34 && touches.maxY == duo.duo.window.maxY)
                if let fold = duo.duo.fold { #expect(!touches.intersects(fold)) }
            }
        }
        // Closed the picture has the whole width, under the camera
        let closed = Self.duo(.closed)
        #expect(closed.picture?.width == 466 && closed.picture!.minY >= 82 && closed.picture!.minY < 90)
        // Over the picture where every device has them
        #expect(Self.duo(.open).controls == nil && Self.duo(.open).surface == Self.duo(.open).duo.window && Self.duo(.book).picture == nil)
        #expect(Self.duo(.closed, touch: false).controls == nil)
    }

    /// The player's own "picture at the top" keeps the picture where it is; without it the bars around it are filled.
    @Test func thePictureAtTheTopOfItsView() throws {
        // Without touch controls too, where it would stand in the middle
        #expect(Self.duo(.closed, touch: false, topAligned: true).picture == Self.duo(.closed).picture)
        #expect(Self.duo(.tall, touch: false, topAligned: true).picture?.minY == Self.duo(.tall).picture?.minY)
        let duo = Self.duo(.closed, topAligned: true)
        #expect(duo.surface.minY == duo.picture?.minY && duo.surface.maxY == duo.duo.window.maxY)
        let filled = Self.duo(.closed)
        #expect(filled.surface.minY <= 0 && filled.surface.maxY >= filled.duo.window.maxY - 0.01)
    }

    /// DELOS Geranos has its full physical size on the clamshell's lower half.
    @Test func geranosIsLifeSizeInTheClamshell() throws {
        let controls = try #require(Self.duo(.clamshell).controls), mm = 25.4 * 3 / 460
        for kind in [GeranosKind.clean, .action] {
            let layout = GeranosLayout(width: Float(controls.width * mm), height: Float(controls.height * mm), settings: GeranosSettings(kind: kind))
            #expect(layout.scale == 1)
        }
    }

    /// Every control of every layout stands in the clamshell as on any other screen of that size, and the menu's button gives way: in the corner or right
    /// of what has it, on the middle of the controls' top row and clear of all of them (design system, L19).
    @Test func theMenusButtonIsClearOfGeranos() throws {
        let duo = Self.duo(.clamshell), controls = try #require(duo.controls), mm = 25.4 * 3 / 460, unit = mm * duo.duo.unit
        for kind in GeranosKind.allCases {
            for (touchpad, size) in [(false, Float(0.8)), (false, 1), (true, 1), (true, 1.3)] {
                let layout = GeranosLayout(width: Float(controls.width * mm), height: Float(controls.height * mm),
                                           settings: GeranosSettings(kind: kind, size: size, touchpad: touchpad))
                let boxes = layout.controls.map {
                    CGRect(x: Double($0.x - $0.radius) / unit, y: Double($0.y - $0.radius) / unit, width: Double($0.radius) * 2 / unit, height: Double($0.radius) * 2 / unit)
                }
                let button = StreamDuoStrip.button(beside: boxes, row: Double(layout.top) / unit)
                let middle = CGPoint(x: button.midX * unit, y: button.midY * unit)
                #expect((button.minX == Duo.margin) == (kind != .gamepad) && button.minY > 0 && button.maxX < duo.stage(in: duo.bottom).width / 3, "\(kind) \(size) \(button)")
                if kind == .gamepad, let lt = layout.controls.first(where: { $0.button == .lt }) {
                    #expect(lt.x == 12 * layout.scale && lt.y == 8 * layout.scale)
                }
                // One centre line with the rarely used buttons of the row
                #expect(layout.controls.first { $0.button == .guide }.map { abs(Double($0.y) - middle.y) < 0.01 } == true)
                for control in layout.controls {
                    #expect(control.x - control.radius > 0 && control.x + control.radius < layout.width && control.y - control.radius > 0, "\(kind) \(size) \(control.button)")
                    let distance = hypot(Double(control.x) - middle.x, Double(control.y) - middle.y)
                    #expect(distance > Double(control.radius) + (StreamMenuButton.size / 2 + StreamDuoStrip.air) * unit - 0.01, "\(kind) \(control.button)")
                }
                for (i, a) in layout.controls.enumerated() {
                    for b in layout.controls[(i + 1)...] { #expect(hypot(a.x - b.x, a.y - b.y) > a.radius + b.radius, "\(kind) \(a.button) \(b.button)") }
                }
            }
        }
    }

    /// The compact statistics have the row of the menu's button under the fold, and every control stands under it in its own size.
    @Test func geranosMakesRoomForTheCompactStripInTheClamshell() throws {
        let duo = Self.duo(.clamshell), controls = try #require(duo.controls), mm = 25.4 * 3 / 460, unit = mm * duo.duo.unit
        let bottom = StreamDuoStrip.button.midY + StreamDuoStrip.height(lines: 1, scale: StreamDuo.statisticsZoom) / 2
        for kind in GeranosKind.allCases {
            let settings = GeranosSettings(kind: kind)
            func layout(_ room: GeranosRoom) -> GeranosLayout { GeranosLayout(width: Float(controls.width * mm), height: Float(controls.height * mm), settings: settings, room: room) }
            let made = layout(GeranosRoom(want: Float((bottom + StatsPlace.air) * unit), least: Float((bottom + StatsPlace.leastAir) * unit)))
            #expect(made.scale == layout(.none).scale, "\(kind)")
            #expect(made.controls.allSatisfy { Double($0.y - $0.radius) / unit >= bottom + StatsPlace.leastAir - 0.1 })
        }
    }

    // MARK: The menu

    /// The menu is whole on one side of an active fold, and its row scrolls there as on every other device.
    @Test func theMenuIsClearOfTheActiveFold() {
        for duo in Self.duos.map({ StreamDuo($0, aspect: 16.0 / 9, touch: false) }) {
            #expect(duo.duo.window.contains(duo.menu))
            if let fold = duo.duo.fold { #expect(!duo.menu.intersects(fold), "\(duo.duo.pose)") }
            #expect(DockGeometry(count: 11, width: duo.stage(in: duo.menu).width).scrolls)
        }
        #expect(Self.duo(.open).menu == Self.duo(.open).duo.window && Self.duo(.clamshell).menu == Self.duo(.clamshell).duo.lower)
    }

    // MARK: The clamshell's statistics

    private static func pins(_ language: String = "cs", tide: Bool = false) -> (Double) -> [Double] {
        let labels = ["FPS"] + ["stats_overlay_rtt", "stats_overlay_total_short", "stats_overlay_loss_short"].map { DockLabelsTests.catalog[$0]![language]! }
        return { CompactStatsFit.pinWidths(labels, size: max(16, 11 * Duo.pixelsPerPoint / $0), tide: tide) }
    }

    /// The lower half's stage and what stands on it: the menu's button with the controls of [settings], else with the Screenshot button.
    private static func strip(full: Bool, size: Double = 1, _ settings: GeranosSettings? = nil, extras: Bool = false, below: Bool = true,
                              pins: (Double) -> [Double] = pins(), language: String = "cs")
        -> (StreamDuoStrip?, Stage, [CGRect]) {
        let duo = duo(.clamshell), stage = duo.stage(in: duo.bottom), mm = 25.4 * 3 / 460 * duo.duo.unit
        var taken: [CGRect], button = StreamDuoStrip.button
        if let settings, let controls = duo.controls {
            let layout = GeranosLayout(width: Float(controls.width / duo.duo.unit * mm), height: Float(controls.height / duo.duo.unit * mm), settings: settings)
            let every = layout.controls.filter { extras || !$0.extra }.map {
                CGRect(x: Double($0.x - $0.radius) / mm, y: Double($0.y - $0.radius) / mm, width: Double($0.radius) * 2 / mm, height: Double($0.radius) * 2 / mm)
            }
            button = StreamDuoStrip.button(beside: every, row: Double(layout.top) / mm)
            taken = every + [button]
        } else {
            taken = [StreamDuoStrip.button, StreamDuoStrip.cameraTaken(stage)]
        }
        let tiles = StreamMenu.tilesTop(stage, labelLines: 2, captionLines: 2, settles: true)
        return (StreamDuoStrip(full: full, size: size, stage: stage, taken: taken, button: button, pinWidths: pins,
                               below: settings == nil && below ? (end: tiles - 42, metrics: { StreamDuoStrip.gridMetrics(pins: $0, trimmed: $1, Self.readings) }) : nil,
                               name: { name($0, language) }), stage, taken)
    }

    /// The readings of an ordinary stream.
    private static let readings: StreamStatistics = {
        var s = StreamStatistics.healthPreview
        s.hostAverageMilliseconds = 5
        s.encryption = StreamEncryption(video: true, audio: true, control: true)
        s.audio = AudioPlaybackState(channels: 6, path: .engine, spatial: true, delayMilliseconds: 31)
        return s
    }()

    private static func name(_ metric: StatsMetric, _ language: String) -> String {
        DockLabelsTests.catalog[StreamStatsOverlay.labelKey(metric)]![language]! + (metric == .jitter ? " σ" : "")
    }

    /// A larger size grows the text of Full's columns only as far as their names have room, in every language.
    @Test func theColumnsHaveTheirNamesWhole() throws {
        for language in DockLabelsTests.languages {
            var texts: [Double] = []
            for size in [1.0, 1.2] {
                let (strip, stage, _) = Self.strip(full: true, size: size, pins: Self.pins(language), language: language)
                let place = try #require(strip), grid = try #require(place.grid, "\(language) \(size)")
                let metrics = StreamDuoStrip.gridMetrics(pins: place.pins, trimmed: grid.trimmed, Self.readings)
                let width = StreamDuoStrip.width(metrics, text: stage.textStagePx(grid.text)) { Self.name($0, language) }
                // The smallest text stands however long the names are: with the longest values of all, Ukrainian's have no room
                #expect(width <= grid.rect.width + 0.01 || grid.text < 16 * (StreamDuo.statisticsZoom + 0.06), "\(language) \(size): \(width)")
                #expect(!grid.trimmed)
                texts.append(grid.text)
            }
            #expect(texts[1] >= texts[0] - 0.01, "\(language)")
        }
    }

    /// Full has every reading over the tiles, Compact the pinned ones in one line between the two buttons.
    @Test func theOverlaySwitchDecidesTheStrip() throws {
        let compact = try #require(Self.strip(full: false).0), full = try #require(Self.strip(full: true).0), page = try #require(Self.strip(full: true, below: false).0)
        #expect(compact.lines == 1 && compact.pins == 4 && compact.grid == nil && !compact.displaced)
        // The first line stays where it is
        #expect(full.rect == compact.rect && full.lines == 1 && full.pins == 4)
        let grid = try #require(full.grid)
        #expect(!grid.trimmed && grid.rect.minY > full.rect.maxY && grid.rect.minY >= StreamDuoStrip.cameraTaken(Self.strip(full: true).1).maxY + StreamDuoStrip.air && grid.line * 8 <= grid.rect.height + 0.01 && grid.text >= 16 * StreamDuo.statisticsZoom)
        #expect(page.lines == 2 && page.grid == nil && page.rect.minY == full.rect.minY)
    }

    /// A larger size shows, beside the buttons, and Full keeps every reading.
    @Test func thePlayersSizeCounts() throws {
        for settings in [nil, GeranosSettings()] {
            let normal = try #require(Self.strip(full: false, settings).0), large = try #require(Self.strip(full: false, size: 1.2, settings).0)
            #expect(large.scale > normal.scale * 1.15 && !large.displaced && large.pins == 3 && normal.pins == 4)
            let full = try #require(Self.strip(full: true, size: 1.2, settings).0)
            #expect(full.scale > normal.scale && !full.displaced && full.grid?.trimmed != true && (full.grid != nil) == (settings == nil))
            // Under 100 % the text would be smaller than 11 points
            #expect(Self.strip(full: false, size: 0.8, settings).0 == normal)
        }
    }

    /// At the size of 100 % Compact has its four readings in every language, with DELOS Tide's two frame rates and beside DELOS Geranos too.
    @Test func compactKeepsItsReadingsInEveryLanguage() throws {
        for language in DockLabelsTests.languages {
            for tide in [false, true] {
                for settings in [nil, GeranosSettings(), GeranosSettings(size: 1.3)] {
                    let strip = try #require(Self.strip(full: false, settings, pins: Self.pins(language, tide: tide)).0)
                    #expect(strip.pins == 4 && strip.lines == 1 && !strip.displaced, "\(language) \(tide) \(strip)")
                    #expect(strip.padding >= StreamDuoStrip.tight.padding && strip.padding <= StreamDuoStrip.loose.padding)
                }
            }
        }
    }

    /// The help under the tiles is whole in every language: the longest one fits the lines it has in every part of the window.
    @Test func theHelpUnderTheTilesIsWhole() throws {
        let catalog = DockLabelsTests.catalog
        let keys = ["resume", "delos_keyboard_system", "delos_keyboard", "overlay", "brightness", "bitrate", "frame_generation", "touch_controls", "more",
                    "disconnect", "quit_game"].map { "stream_help_" + $0 } + ["ps_menu_help_rest", "ps_menu_help_disconnect"]
        let statuses = ["common_off", "stream_menu_upscaler_starting", "stream_menu_upscaler_stopping", "stream_menu_upscaler_on_mode",
                        "stream_menu_upscaler_unavailable_status"]
        for language in DockLabelsTests.languages {
            func text(_ key: String) throws -> String {
                try #require(catalog[key]?[language], "\(key) \(language)").replacing(/%\d\$@/, with: "Nacre 1.2").replacing("%%", with: "%")
            }
            let upscaler = try statuses.flatMap { status in
                try ["stream_help_supersampling", "stream_help_delos_pearl"].map { StreamMenuText.helpLine(try text(status) + "\n\n" + (try text($0))) }
            }
            for help in try keys.map(text) + upscaler {
                for pose in [DuoPose.closed, .open, .book, .clamshell, .tall, .tent] {
                    let duo = Self.duo(pose), stage = duo.stage(in: duo.menu), size = StreamMenuLayout.captionSize
                    let font = DelosFonts.figtreeFont(size, weight: 500), width = min(StreamMenuLayout.captionWidth, stage.width - 2 * Compact.margin)
                    let setter = CTFramesetterCreateWithAttributedString(NSAttributedString(string: DockCaption.unitsKept(help), attributes: [.font: font]))
                    let frame = CTFramesetterCreateFrame(setter, CFRange(), CGPath(rect: CGRect(x: 0, y: 0, width: width, height: 2000), transform: nil), nil)
                    let lines = (CTFrameGetLines(frame) as NSArray).count
                    #expect(lines <= duo.captionLines(stage), "\(language) \(pose) \(lines): \(help)")
                }
            }
        }
    }

    /// Never on the picture, 24 from every control, for every layout and size of the player's.
    @Test func theStripIsClearOfEveryControl() throws {
        for kind in GeranosKind.allCases {
            for size in [Float(0.8), 1, 1.3] {
                for extras in [false, true] {
                    for full in [false, true] {
                        for zoom in [0.8, 1, 1.2] {
                            let (strip, stage, taken) = Self.strip(full: full, size: zoom, GeranosSettings(kind: kind, size: size), extras: extras)
                            let place = try #require(strip, "\(kind) \(size)")
                            #expect(place.rect.minY >= 0 && place.rect.maxY < stage.height && place.grid == nil)
                            #expect(place.rect.minX >= Duo.margin - 0.01 && place.rect.maxX <= stage.width - Duo.margin + 0.01)
                            let near = place.rect.insetBy(dx: 0.01 - StreamDuoStrip.air, dy: 0.01 - StreamDuoStrip.air)
                            #expect(!taken.contains { $0.intersects(near) }, "\(kind) \(size) \(place)")
                        }
                    }
                }
            }
        }
        // Between the menu's button and the drawer's: Full in two lines, Compact in one
        let settings = GeranosSettings(), full = try #require(Self.strip(full: true, settings).0), compact = try #require(Self.strip(full: false, settings).0)
        #expect(full.lines == 2 && !full.displaced && compact.lines == 1 && compact.pins == 4 && !compact.displaced)
    }

    /// On the open display and in the book DELOS Geranos keeps the layout of its research, and the full statistics stand between its controls and beside an
    /// active fold (design system, L19).
    @Test func theStatisticsStandBetweenGeranosControls() throws {
        for pose in [DuoPose.open, .book] {
            let duo = Self.duo(pose), window = duo.duo.window, mm = 25.4 * 3 / 460
            let stage = duo.stage(in: window)
            #expect(duo.controlsOnPicture)
            for kind in GeranosKind.allCases {
                for (touchpad, size) in [(false, Float(1)), (true, 1), (true, 1.3)] {
                    let layout = GeranosLayout(width: Float(window.width * mm), height: Float(window.height * mm),
                                               settings: GeranosSettings(kind: kind, size: size, touchpad: touchpad),
                                               fold: duo.foldX.map { Float($0.lowerBound * mm)...Float($0.upperBound * mm) })
                    let places = layout.controls.map {
                        CGRect(x: Double($0.x - $0.radius) / mm, y: Double($0.y - $0.radius) / mm, width: Double($0.radius) * 2 / mm, height: Double($0.radius) * 2 / mm)
                    }
                    let taken = duo.taken(places, stage: stage)
                    do {
                        let strip = try #require(StreamDuoStrip(full: true, size: 1, stage: stage, taken: taken, centred: true, pinWidths: Self.pins()), "\(pose) \(kind) \(size)")
                        #expect(strip.pins >= 3 && strip.grid == nil, "\(pose) \(kind) \(size): \(strip.pins)")
                        for box in taken {
                            #expect(!strip.rect.insetBy(dx: -StreamDuoStrip.air + 0.01, dy: -StreamDuoStrip.air + 8).intersects(box), "\(pose) \(kind) \(size)")
                        }
                    }
                }
            }
        }
        #expect(!Self.duo(.closed).controlsOnPicture && !Self.duo(.clamshell).controlsOnPicture)
    }

    /// Full gives way to Compact, Compact to fewer readings, and without room for one there is nothing.
    @Test func theStripGivesWay() {
        let duo = Self.duo(.clamshell), stage = duo.stage(in: duo.bottom)
        func strip(width: Double, height: Double) -> StreamDuoStrip? {
            let top = StreamMenuButton.top, right = Duo.margin + width + StreamDuoStrip.air
            return StreamDuoStrip(full: true, size: 1, stage: stage, taken: [
                CGRect(x: right, y: 0, width: stage.width, height: stage.height), CGRect(x: 0, y: top + height + StreamDuoStrip.air, width: stage.width, height: stage.height),
            ], pinWidths: Self.pins())
        }
        #expect(strip(width: 900, height: 140)?.lines == 2)
        #expect(strip(width: 900, height: 90).map { [$0.lines, $0.pins] } == [1, 4])
        #expect(strip(width: 700, height: 90).map { [$0.lines, $0.pins] } == [1, 3])
        #expect(strip(width: 250, height: 90).map { [$0.lines, $0.pins] } == [1, 1])
        #expect(strip(width: 100, height: 90) == nil && strip(width: 900, height: 60) == nil)
    }

    /// The menu opens on the tile its tour goes on with, else on Resume.
    @Test func theMenuOpensOnTheToursTile() {
        guard !FirstUseHintStore.done(.streamMenu) else { return }
        let step = FirstUseHintStore.step(.streamMenu)
        defer { FirstUseHintStore.pause(.streamMenu, step) }
        FirstUseHintStore.pause(.streamMenu, 2)
        let hints = StreamFirstUseHints(), tiles: [BarItem] = [.resume, .keyboard, .overlay, .more]
        #expect(hints.entry("resume") == "resume")
        hints.beginTour(tiles: tiles, focus: FocusModel())
        #expect(hints.entry("resume") == BarItem.overlay.id)
        hints.menuClosed()
        #expect(hints.entry("resume") == "resume")
    }

    /// The tip of how the menu opens is away while the menu's tiles stay, and comes back unread with the next pose.
    @Test func theSwipeTipWaitsWhileTheMenuStays() {
        guard !FirstUseHintStore.done(.stream) else { return }
        let count = UserDefaults.standard.integer(forKey: "hint_shown_" + HintKind.stream.key)
        defer { UserDefaults.standard.set(count, forKey: "hint_shown_" + HintKind.stream.key) }
        UserDefaults.standard.set(0, forKey: "hint_shown_" + HintKind.stream.key)
        let hints = StreamFirstUseHints()
        hints.streamStarted(input: .touch, device: TutorialDevice(), side: .pc)
        #expect(hints.shown.map(\.kind) == [.stream])
        hints.menuStands(true)
        // A tile that is tapped there opens the menu: that is not the lesson
        hints.menuOpened()
        #expect(hints.shown.isEmpty && !FirstUseHintStore.done(.stream))
        hints.menuStands(false)
        #expect(hints.shown.map(\.kind) == [.stream] && FirstUseHintStore.shows(.stream))
        hints.menuStands(false)
        #expect(hints.shown.count == 1)
    }

    /// Full never reaches past the picture; what it can spare leaves in its order.
    @Test func fullStatisticsFitThePicture() throws {
        for pose in [DuoPose.closed, .tall] {
            for aspect in [16.0 / 9, 4.0 / 3] {
                let duo = Self.duo(pose, aspect: aspect), room = duo.statistics(compact: false, position: .topLeft), stage = duo.stage(in: room)
                let zoomed = stage.zoomed(by: duo.statisticsScale(1, compact: false, width: stage.width)), line = zoomed.textStagePx(16) * 1.32 + 2
                func height(_ rows: Int) -> Double { 80 + 2 * duo.statisticsEdge + Double(rows) * line }
                let parts = duo.fullParts(height: zoomed.height, line: line, cadence: 6, link: 5, timing: 6, format: 6)
                #expect(zoomed.height >= height(parts.all ? 13 : 9), "\(pose) \(aspect)")
                #expect((!parts.trace || parts.format) && (!parts.format || parts.all))
                // The panel has the width of its part, and its readings 11 points
                #expect((StreamMenuLayout.statsFullWidth + 2 * duo.statisticsEdge) * zoomed.scale <= room.width + 0.01 && zoomed.tpx(12) >= 11)
            }
        }
        #expect(Self.duo(.closed).statisticsScale(0.8, compact: true, width: 2000) == StreamDuo.statisticsZoom)
    }

    /// Beside the camera the tent's picture and the controls over it keep out of the band; elsewhere nothing changes.
    @Test func theTentsPictureBesideTheCamera() {
        let duo = Self.duo(.tent, beside: true), safe = duo.duo.safe
        #expect(safe.leading + safe.trailing > 0)
        #expect(duo.surface.minX == safe.leading && duo.surface.maxX == duo.duo.window.width - safe.trailing && duo.canvas == duo.surface)
        #expect(Self.duo(.tent).canvas == nil && Self.duo(.tent).surface == duo.duo.window && Self.duo(.open, beside: true).surface == Self.duo(.open).surface)
    }

    /// No touch control stands in the fold or on another, for every kind and size.
    @Test func noControlStandsInTheFold() throws {
        let duo = Self.duo(.open), window = duo.duo.window.size, fold = try #require(duo.foldX), mm = 25.4 * 3 / 460
        let across = Float(fold.lowerBound * mm)...Float(fold.upperBound * mm)
        for kind in GeranosKind.allCases {
            for size in [Float(0.8), 1, 1.2, 1.3] {
                for touchpad in [false, true] {
                    var settings = GeranosSettings()
                    settings.kind = kind
                    settings.size = size
                    settings.touchpad = touchpad
                    let layout = GeranosLayout(width: Float(window.width * mm), height: Float(window.height * mm), settings: settings, fold: across)
                    for (i, a) in layout.controls.enumerated() {
                        #expect(a.x + a.radius < across.lowerBound || a.x - a.radius > across.upperBound, "\(kind) \(size) \(a.button)")
                        #expect(a.x - a.radius > 0 && a.x + a.radius < layout.width)
                        for b in layout.controls[(i + 1)...] { #expect(hypot(a.x - b.x, a.y - b.y) > a.radius + b.radius, "\(kind) \(size) \(a.button) \(b.button)") }
                    }
                }
            }
        }
        let bar = Int(fold.lowerBound * 3)...Int((fold.upperBound * 3).rounded(.up))
        let panel = OscPanel(width: Int(window.width * 3), height: Int(window.height * 3), fold: bar)
        for (id, slot) in OscDefaultLayout.compute(panel, onlyL3R3: false, showGuide: true) {
            #expect(slot.right <= bar.lowerBound || slot.left >= bar.upperBound, "\(id)")
            #expect(OscDefaultLayout.isDefault(id, slot, on: panel))
        }
    }

    // MARK: The keyboard

    @Test func theKeyboardPartsAtTheFold() throws {
        let duo = Self.duo(.book), stage = duo.stage(in: duo.duo.window), fold = try #require(duo.duo.fold)
        let metrics = KeyboardFit.metrics(stage: stage, screenWidth: stage.width, prefs: KeyboardPrefs(StreamSettings()), measure: { text, size, _ in Double(text.count) * size * 0.6 })
        let across = (fold.minX / stage.scale)...(fold.maxX / stage.scale)
        let layout = KeyLayout(metrics: metrics, split: KeyLayout.split(fold: across, metrics: metrics, room: stage.width, leading: 0, align: .center))
        let body = (stage.width - metrics.bodyWidth) / 2
        for row in layout.spans {
            #expect(row.first?.start == 0 && abs(row.last!.end - metrics.bodyWidth) < 0.01)
            for (i, key) in row.enumerated() {
                #expect(body + key.end < across.lowerBound || body + key.start > across.upperBound)
                #expect(key.end - key.start >= Compact.minTarget * 0.9)
                if i > 0 { #expect(key.start - row[i - 1].end >= KeyboardMetrics.gap - 0.01) }
            }
        }
    }

    // MARK: Fingers

    private struct Playing {
        let controller: StreamController
        let geranos: GeranosControls
        let sink: DuoSink
        let states: States
    }

    private final class States { var sent: [ControllerState] = [] }

    /// A running stream with DELOS Geranos ([on]) or the free layout, divided as in [pose].
    private static func playing(_ pose: DuoPose, geranos on: Bool = true) async -> Playing {
        var values = StreamSettings()
        values.set(.geranos, .bool(on))
        let geranos = GeranosControls(values: values), states = States(), steps = DuoSteps()
        let free = OnScreenControls(options: OscOptions(), enabled: !on, followsGamepad: true)
        let controller = StreamController(onScreenControls: free, geranos: geranos) { steps }
        let send = geranos.output.send
        geranos.output.send = { states.sent.append($0); send($0) }
        controller.touchPicture = TouchPicture(width: 1920, height: 1080, fit: .fill)
        controller.start(display: DisplayInfo(pixelWidth: 2034, pixelHeight: 1398, maxFramesPerSecond: 60))
        for _ in 0..<500 where controller.phase != .streaming { try? await Task.sleep(for: .milliseconds(2)) }
        controller.loaderEnded()
        divide(controller, geranos, free, pose)
        return Playing(controller: controller, geranos: geranos, sink: steps.sink, states: states)
    }

    private static func divide(_ controller: StreamController, _ geranos: GeranosControls, _ free: OnScreenControls?, _ pose: DuoPose) {
        let duo = duo(pose)
        controller.geranosStandsIn(pose == .clamshell && free?.visible == true)
        controller.divide(duo)
        geranos.layOut(size: (duo.controls ?? duo.duo.window).size, insets: EdgeInsets(), mmPerPoint: 25.4 * 3 / 460)
        controller.surfaceLaidOut(area(duo))
    }

    private static func area(_ duo: StreamDuo) -> StreamController.TouchArea {
        StreamController.TouchArea(width: duo.surface.width * 3, height: duo.surface.height * 3, scale: 3)
    }

    /// The middle of [button] in the controls' own points.
    private static func place(_ button: GeranosButton, _ geranos: GeranosControls) throws -> CGPoint {
        let control = try #require(geranos.touch?.layout.controls.first { $0.button == button })
        return CGPoint(x: CGFloat(control.x) * geranos.pointsPerMm, y: CGFloat(control.y) * geranos.pointsPerMm)
    }

    @Test func aFingerOnThePictureIsTheGamesAndOneBelowIsNever() async throws {
        for pose in [DuoPose.closed, .tall, .clamshell] {
            let play = await Self.playing(pose), duo = Self.duo(pose), area = Self.area(duo)
            let picture = try #require(duo.picture)
            // Everywhere on the picture, also where a control stands on the other part
            for (i, x) in [0.1, 0.5, 0.95].enumerated() {
                let at = CGPoint(x: (picture.minX - duo.surface.minX + picture.width * x) * 3, y: (picture.midY - duo.surface.minY) * 3)
                play.controller.touch(i, .began, at: at, area: area, time: Double(i))
                play.controller.touch(i, .ended, at: at, area: area, time: Double(i) + 0.05)
            }
            #expect(play.sink.touches == 6 && play.states.sent.isEmpty, "\(pose)")
            // Below: the control under the finger, and free space
            let button = try Self.place(.x, play.geranos), height = try #require(duo.touches).height
            play.controller.controlTouch(9, .began, at: button, height: height, scale: 3, time: 10)
            _ = play.geranos.step(at: 10.2)
            #expect(play.geranos.state.buttons == .x, "\(pose)")
            play.controller.controlTouch(9, .ended, at: button, height: height, scale: 3, time: 10.3)
            play.controller.controlTouch(10, .began, at: CGPoint(x: 200, y: 60), height: height, scale: 3, time: 11)
            play.controller.controlTouch(10, .ended, at: CGPoint(x: 200, y: 60), height: height, scale: 3, time: 11.1)
            #expect(play.sink.touches == 6, "\(pose)")
        }
    }

    /// Over the picture (open) nothing changed: the controls have every finger.
    @Test func openTheControlsAreOverThePicture() async throws {
        let play = await Self.playing(.open), button = try Self.place(.x, play.geranos)
        play.controller.touch(1, .began, at: CGPoint(x: button.x * 3, y: button.y * 3), area: Self.area(Self.duo(.open)), time: 1)
        _ = play.geranos.step(at: 1.2)
        #expect(play.geranos.state.buttons == .x && play.sink.touches == 0)
    }

    /// The swipe starts at the window's bottom edge: in the clamshell that is the controls' half, never the picture's edge at the fold.
    @Test func theMenusSwipeStartsAtTheWindowsEdge() async throws {
        let play = await Self.playing(.clamshell), duo = Self.duo(.clamshell), area = Self.area(duo), height = try #require(duo.touches).height
        play.controller.touch(1, .began, at: CGPoint(x: 900, y: area.height - 4), area: area, time: 1)
        play.controller.touch(1, .moved, at: CGPoint(x: 900, y: area.height * 0.4), area: area, time: 1.1)
        play.controller.touch(1, .ended, at: CGPoint(x: 900, y: area.height * 0.4), area: area, time: 1.2)
        #expect(!play.controller.menuOpen)
        play.controller.controlTouch(2, .began, at: CGPoint(x: 320, y: height - 2), height: height, scale: 3, time: 2)
        play.controller.controlTouch(2, .moved, at: CGPoint(x: 320, y: height * 0.7), height: height, scale: 3, time: 2.1)
        #expect(play.controller.menuOpen && play.geranos.state == ControllerState())
    }

    /// The free layout gives its place to DELOS Geranos in the clamshell, and has it back after.
    @Test func geranosStandsInForTheFreeLayout() async throws {
        let play = await Self.playing(.closed, geranos: false)
        #expect(!play.geranos.visible)
        Self.divide(play.controller, play.geranos, play.controller.onScreen, .clamshell)
        #expect(play.geranos.visible && play.geranos.active && play.controller.touchControlsOn)
        let button = try Self.place(.a, play.geranos)
        play.controller.controlTouch(1, .began, at: button, height: 455, scale: 3, time: 1)
        _ = play.geranos.step(at: 1.2)
        #expect(play.geranos.state.buttons == .a)
        // A controller takes its place too
        play.geranos.setGamepadInUse(true)
        #expect(!play.geranos.visible && play.geranos.state == ControllerState())
        play.geranos.setGamepadInUse(false)
        Self.divide(play.controller, play.geranos, play.controller.onScreen, .tall)
        #expect(!play.geranos.visible && !play.geranos.active && play.controller.onScreen?.visible == true)
    }

    /// A fold lets every held control go once; the finger that is still down does nothing after it, and the stream goes on.
    @Test func aFoldReleasesWhatIsHeldOnce() async throws {
        let play = await Self.playing(.closed), duo = Self.duo(.closed), button = try Self.place(.x, play.geranos)
        let picture = try #require(duo.picture), at = CGPoint(x: 600, y: (picture.midY - duo.surface.minY) * 3)
        play.controller.touch(1, .began, at: at, area: Self.area(duo), time: 1)
        play.controller.controlTouch(2, .began, at: button, height: 400, scale: 3, time: 1)
        _ = play.geranos.step(at: 1.2)
        #expect(play.geranos.state.buttons == .x && play.sink.touches == 1)
        // The packets of the press are sent again three times
        try await Task.sleep(for: .milliseconds(150))
        play.states.sent.removeAll()
        play.controller.releaseTouches()
        Self.divide(play.controller, play.geranos, nil, .open)
        #expect(play.states.sent == [ControllerState()] && play.sink.touches == 2)
        play.controller.controlTouch(2, .moved, at: button, height: 400, scale: 3, time: 1.4)
        play.controller.touch(1, .moved, at: at, area: Self.area(Self.duo(.open)), time: 1.4)
        play.controller.touch(1, .ended, at: at, area: Self.area(Self.duo(.open)), time: 1.5)
        #expect(play.geranos.state == ControllerState() && play.sink.touches == 2 && play.controller.phase == .streaming)
    }

    /// The scale mode of the player is for a picture over the whole window; elsewhere it is whole, and comes back with it.
    @Test func thePictureIsWholeWhereItHasAPart() async {
        let play = await Self.playing(.closed)
        var modes: [VideoScaleMode] = []
        play.controller.scaleModeApplied = { modes.append($0) }
        play.controller.videoScaleMode = .fill
        play.controller.divide(Self.duo(.open))
        play.controller.divide(Self.duo(.clamshell))
        play.controller.divide(Self.duo(.tall))
        #expect(modes == [.fill, .fit])
        #expect(play.controller.touchPicture?.fit == .fit)
    }
}

/// Counts the touches the PC gets.
private final class DuoSink: StreamInputSink, @unchecked Sendable {
    private let lock = NSLock()
    private var count = 0
    var touches: Int { lock.withLock { count } }

    func sendControllerArrival(number: UInt8, activeGamepadMask: UInt16, type: ControllerType, supportedButtons: ControllerButtons,
                               capabilities: ControllerCapabilities) throws(InputError) {}
    func sendController(number: UInt8, activeGamepadMask: UInt16, state: ControllerState) throws(InputError) {}
    func sendControllerMotion(number: UInt8, sensor: MotionSensor, x: Float, y: Float, z: Float) throws(InputError) {}
    func sendControllerBattery(number: UInt8, state: BatteryState, percentage: UInt8) throws(InputError) {}
    func sendControllerTouch(number: UInt8, _ type: TouchEventType, pointerID: UInt32, x: Float, y: Float, pressure: Float) throws(InputError) {}
    func sendMouseMove(deltaX: Int16, deltaY: Int16) throws(InputError) {}
    func sendMouseButton(_ button: MouseButton, pressed: Bool) throws(InputError) {}
    func sendKey(code: Int16, pressed: Bool, modifiers: KeyModifiers, nonNormalized: Bool) throws(InputError) {}
    func sendText(_ text: String) throws(InputError) {}
    func sendServerCommand(_ id: UInt8) throws(InputError) {}
    func sendScroll(clicks: Int8) throws(InputError) {}
    func sendHorizontalScroll(clicks: Int8) throws(InputError) {}
    func sendHighResolutionScroll(amount: Int16) throws(InputError) {}
    func sendHighResolutionHorizontalScroll(amount: Int16) throws(InputError) {}
    func sendMousePosition(x: Int16, y: Int16, referenceWidth: Int16, referenceHeight: Int16) throws(InputError) {}
    func sendMouseMoveAsMousePosition(deltaX: Int16, deltaY: Int16, referenceWidth: Int16, referenceHeight: Int16) throws(InputError) {}
    func sendTouch(_ type: TouchEventType, pointerID: UInt32, x: Float, y: Float, pressureOrDistance: Float, contactAreaMajor: Float,
                   contactAreaMinor: Float, rotation: UInt16?) throws(InputError) { lock.withLock { count += 1 } }
    func sendPen(_ type: TouchEventType, tool: PenTool, buttons: PenButtons, x: Float, y: Float, pressureOrDistance: Float, contactAreaMajor: Float,
                 contactAreaMinor: Float, rotation: UInt16?, tilt: UInt8?) throws(InputError) {}
}

@MainActor private final class DuoSteps: StreamSteps {
    let pcName = "Gaming-PC", appName = "Desktop"
    let events: AsyncStream<StreamEvent>
    private let continuation: AsyncStream<StreamEvent>.Continuation
    let sink = DuoSink()
    var input: (any StreamInputSink)? { sink }

    init() { (events, continuation) = AsyncStream.makeStream(of: StreamEvent.self) }

    func launch(display: DisplayInfo) async throws(LaunchFailure) {}
    func connect() async throws(StreamError) { continuation.yield(.connectionStarted) }
    func stop() async { continuation.finish() }
    func quitApp() async -> Bool { true }
}
