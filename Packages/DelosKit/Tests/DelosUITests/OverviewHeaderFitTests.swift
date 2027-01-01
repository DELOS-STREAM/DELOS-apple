import Foundation
import SwiftUI
import Testing
@testable import DelosUI

/// The game overview's header on compact stages (Android OverviewHeaderFitTest.kt; audit P1 #9, prototype `build/audit-protos/overview`
/// variant C with C2), for the prototype's fixture (Cyberpunk 2077): Play + App settings 566 px (cs 598, de 628), the ratings row 852,
/// "Cyberpunk" 466, the title on one line 725 px, the five tags 780 px, all in stage px; the title's lines are 68 × 1.06, the tags' rows
/// 40 px, 10 apart, 24 under them. The interface size changes the stage.
@Suite struct OverviewHeaderFitTests {
    private struct Shape { let name: String; let width: Double; let height: Double; var compact = false; var safeBottom = 0.0 }

    private static func shape(_ panel: TestPanel, _ size: Double = 1) -> Shape {
        let stage = panel.stage(size)
        return Shape(name: "\(panel) at \(size) (\(stage.width) × \(stage.height))", width: stage.width, height: stage.height, compact: stage.compact)
    }

    private let standardPanels = [TestPanels.odin, TestPanels.sixteenTen, TestPanels.twentyNine, TestPanel(name: "Retroid 5", widthPx: 1920, heightPx: 1080, dpi: 400)]
    private let compactPanels = TestPanels.small + [TestPanels.fourThree]

    private var fourThree: Shape { Self.shape(TestPanels.fourThree) }
    private var square: Shape { Self.shape(TestPanels.square) }
    private var thor: Shape { Self.shape(TestPanels.thor) }
    private var micro: Shape { Self.shape(TestPanels.micro) }
    private var retroid: Shape { Self.shape(TestPanels.retroidMini) }

    /// Every compact stage of the compact panels at every interface size.
    private var compactStages: [Shape] { compactPanels.flatMap { panel in TestPanels.sizes.map { Self.shape(panel, $0) } }.filter(\.compact) }

    private func buttons(_ lang: String = "en") -> Double {
        switch lang {
        case "cs": 717 / 1.2
        case "de": 754 / 1.2
        default: 566
        }
    }

    private func need(_ lang: String = "en") -> OverviewHeaderNeed {
        func title(_ column: Double) -> Double { ceil(725 / column) * 68 * 1.06 }
        func tags(_ column: Double) -> Double {
            let rows = ceil(780 / column)
            return rows * 40 + (rows - 1) * 10 + 24
        }
        let eyebrow = 15 * 1.2
        let play = 260.0
        return OverviewHeaderNeed(
            buttons: buttons(lang), ratings: 852, titleWord: 466,
            header: { 4 + eyebrow + 24 + title($0) + tags($0) + 24 + 104 + 24 + 86 + 24 + HomeCompact.blockHeight },
            columnC: { 4 + eyebrow + 24 + title($0) + tags($0) + 24 + 86 },
            columnC2: { 4 + eyebrow + 24 + title($0) + 24 + 86 },
            buttonsRoundSettings: play + 20 + OverviewSize.roundSettings,
            cue: OverviewSize.cueRoom)
    }

    private func area(_ shape: Shape) -> Double {
        ContentArea(stageHeight: shape.height, safeTop: 0, safeBottom: shape.safeBottom, header: .statusBar, footer: .hintBar).height
    }

    private func fit(_ shape: Shape, _ lang: String = "en") -> OverviewHeaderFit {
        overviewHeaderFit(stageWidth: shape.width, areaHeight: area(shape), need: need(lang), compact: shape.compact)
    }

    @Test func standardShapesKeepTodaysHeader() {
        for panel in standardPanels {
            for size in TestPanels.sizes {
                let shape = Self.shape(panel, size)
                // A tablet's room (the Odin at 80 %: 2400 × 1350) takes the tablet's header
                if shape.compact || RoomShare.tablet(compact: false, areaHeight: area(shape)) { continue }
                let f = fit(shape)
                #expect(f.layout == .today, "\(shape.name)")
                #expect(f.side == OverviewSize.side)
                #expect(f.cover == OverviewSize.coverW)
                #expect(!f.compact)
            }
        }
    }

    @Test func aTabletGrowsTheHeaderAndBringsAboutAndTheTrailerOntoTheFirstPage() {
        // The prototype's 11 in iPad Pro at 120 % and at 145 % of the Odin's size (build/tablet-proto, Game info B), and the 13 in and
        // 11 in iPads as they are
        let n = need()
        let breath = OverviewSpacing.headerBreath
        let shapes = TestPanels.tablets.map { Shape(name: "\($0.width) × \($0.height)", width: $0.width, height: $0.height) }
            + TestPanels.appleTablets.map { panel in
                let s = panel.stage()
                return Shape(name: panel.name, width: s.width, height: s.height, compact: s.compact, safeBottom: s.safe.bottom)
            }
        for shape in shapes {
            let area = area(shape)
            let f = fit(shape)
            #expect(f.layout == .tablet, "\(shape.name)")
            #expect(!f.compact)
            #expect(f.side == OverviewSize.side)
            // The cover × the room share (L15), at most the cap; the column holds the buttons, the ratings and the title's word
            let share = RoomShare.of(stageWidth: shape.width, areaHeight: area, cap: RoomShare.coverCap)
            #expect(share > 1, "\(shape.name)")
            #expect(abs(OverviewSize.coverW * share - f.cover) < 0.01 && abs(OverviewSize.coverH * share - f.coverHeight) < 0.01)
            #expect(f.column >= max(n.buttons, n.ratings, n.titleWord), "\(shape.name)")
            // The band under the header fits the first page above the cue: the launch trailer's 16:9 still alone, at most its column's
            // width, smaller where the first page is short (L12)
            guard let band = f.band else { Issue.record("\(shape.name): no band"); continue }
            let header = max(f.coverHeight, n.header(f.column) + 2 * breath)
            #expect(header + OverviewSize.bandGap + band.stillHeight + n.cue <= area + 0.5, "\(shape.name) still \(band.stillHeight)")
            #expect(abs(shape.width - 2 * OverviewSize.side - (band.about + OverviewSize.bandColumnsGap + band.trailer)) < 0.01)
            #expect(band.still <= band.trailer + 0.01 && band.stillHeight >= OverviewSize.stillMin, "\(shape.name)")
            #expect(abs(band.still - band.stillHeight * 16 / 9) < 0.01, "\(shape.name)")
        }
        // Never on the Odin (Automatic and larger), a phone, Thor or 16:10 at 1920 × 1200, compact stages included
        for (panel, sizes) in TestPanels.notTablet {
            for size in sizes {
                let f = fit(Self.shape(panel, size))
                #expect(f.layout != .tablet && f.band == nil, "\(panel) at \(size)")
            }
        }
        // Nor on the iPad mini or an iPhone (Automatic and larger)
        for panel in TestPanels.appleNotTablets {
            for size in [1.0, 1.2] {
                let s = panel.stage(size)
                let f = fit(Shape(name: panel.name, width: s.width, height: s.height, compact: s.compact, safeBottom: s.safe.bottom))
                #expect(f.layout != .tablet && f.band == nil, "\(panel) at \(size)")
            }
        }
        // A tall compact stage (1:1) never takes it
        #expect(overviewHeaderFit(stageWidth: 1920, areaHeight: area(Shape(name: "1:1", width: 1920, height: 1920, compact: true)), need: n,
                                  compact: true).layout != .tablet)
    }

    @Test func aShortBandShrinksTheTrailerOrFallsBackToToday() {
        let wide = 2052.0
        // Room for the full still: its column's width; less: smaller, down to its least height; less still: no band
        let full = overviewBand(stageWidth: wide, room: 600)!
        #expect(abs(full.still - full.trailer) < 0.01)
        let still = overviewBand(stageWidth: wide, room: 300)!
        #expect(abs(still.stillHeight - 300) < 0.01 && abs(still.still - 300 * 16 / 9) < 0.01)
        #expect(overviewBand(stageWidth: wide, room: OverviewSize.stillMin - 1) == nil)
    }

    @Test func theMatrix() {
        for shape in [fourThree, square, thor, retroid] { #expect(fit(shape).layout == .c, "\(shape.name)") }
        #expect(fit(micro).layout == .c2, "\(micro.name)")
    }

    @Test func coversAndColumnsKeepTheirLeast() {
        for shape in compactStages {
            let f = fit(shape)
            #expect(f.side == OverviewSize.compactSide, "\(shape.name)")
            #expect(f.cover >= OverviewSize.coverW * OverviewSize.coverMin - 0.01, "\(shape.name)")
            #expect(f.column >= OverviewSize.columnMin, "\(shape.name)")
        }
    }

    @Test func appSettingsTurnsRoundOnlyWhereTheButtonsDoNotFit() {
        for shape in compactStages {
            for lang in ["en", "cs", "de"] {
                let f = fit(shape, lang)
                #expect(f.roundSettings == (f.column < buttons(lang)), "\(shape.name) \(lang)")
                #expect(f.layout != .today)
                if f.roundSettings { #expect(f.layout == .c2) }
            }
        }
        // English never needs it
        for shape in compactStages { #expect(!fit(shape).roundSettings, "\(shape.name)") }
    }

    /// Apple's own stages: the iPhones in landscape (their stage less the sensor housing's insets, the home indicator under the
    /// hint bar), the iPads and Apple TV (title-safe insets): every layout keeps the header (and the cue but in C2) in the first screen.
    @Test func applesStages() {
        let stages: [(String, Stage, OverviewHeaderLayout?)] = [
            ("iPhone 16 Pro Max", Stage(size: CGSize(width: 956, height: 440), safeArea: EdgeInsets(top: 0, leading: 62, bottom: 21, trailing: 62), minimumText: nil), nil),
            ("iPhone 16", Stage(size: CGSize(width: 852, height: 393), safeArea: EdgeInsets(top: 0, leading: 59, bottom: 21, trailing: 59), minimumText: nil), nil),
            ("iPhone SE", Stage(size: CGSize(width: 667, height: 375), minimumText: nil), nil),
            ("iPad 11", Stage(size: CGSize(width: 1194, height: 834), safeArea: EdgeInsets(top: 24, leading: 0, bottom: 20, trailing: 0), minimumText: nil), .tablet),
            ("iPad 13", Stage(size: CGSize(width: 1376, height: 1032), safeArea: EdgeInsets(top: 24, leading: 0, bottom: 20, trailing: 0), minimumText: nil), .tablet),
            ("Apple TV", TestPanels.appleTV(), .tablet),
        ]
        for s in TestPanels.sizes {
            for (name, base, expected) in stages {
                // With the panel's physical size (an iPhone @3x, @2x for the SE; the iPads), Apple TV by the point rule
                let mm: Double? = name.hasPrefix("iPhone") ? PanelSize.mmPerPoint(.phone, model: "", pixelsPerPoint: name == "iPhone SE" ? 2 : 3)
                    : name.hasPrefix("iPad") ? PanelSize.mmPerPoint(.pad, model: "", pixelsPerPoint: 2) : nil
                let stage = Stage(size: CGSize(width: base.width * base.scale, height: base.height * base.scale),
                                  safeArea: EdgeInsets(top: base.safe.top * base.scale, leading: base.safe.leading * base.scale,
                                                       bottom: base.safe.bottom * base.scale, trailing: base.safe.trailing * base.scale),
                                  sizing: StageSizing(mmPerPoint: mm, size: s, fitShare: name == "Apple TV" ? StageSizing.tvFitShare : 1), minimumText: nil)
                let area = stage.contentArea(.statusBar, .hintBar).height
                let n = need()
                let f = overviewHeaderFit(stageWidth: stage.width - stage.safe.leading - stage.safe.trailing, areaHeight: area, need: n,
                                          compact: stage.compact)
                if let expected, s <= 1 { #expect(f.layout == expected, "\(name) \(s)") }
                // The iPhones at the Odin's physical size and larger: C (the SE's short stage C2); at 80 % their larger stage can keep
                // today's header
                if name.hasPrefix("iPhone"), s >= 1 { #expect(f.layout != .today, "\(name) \(s)") }
                switch f.layout {
                case .tablet: #expect(max(f.coverHeight, n.header(f.column)) + n.cue <= area, "\(name) \(s)")
                case .today: #expect(max(OverviewSize.coverH, n.header(f.column)) + n.cue <= area, "\(name) \(s)")
                case .c:
                    let rated = f.ratings ? OverviewSize.ratingsRow + OverviewSpacing.headerBreath : 0
                    #expect(max(f.coverHeight, n.columnC(f.column) + rated) + n.cue <= area + 0.5, "\(name) \(s)")
                    if f.ratings { #expect(f.column >= n.ratings, "\(name) \(s)") }
                    // The large iPhone has the ratings beside its cover (owner, 2027-01-01)
                    if name == "iPhone 16 Pro Max", s == 1 { #expect(f.ratings) }
                    #expect(max(f.coverHeight, n.columnC(f.column)) + n.cue <= area + 0.5, "\(name) \(s)")
                    #expect(f.column >= max(n.buttons, OverviewSize.columnMin))
                case .c2: #expect(f.column >= OverviewSize.columnMin, "\(name) \(s)")
                case .duo: Issue.record("iPhone Duo's alone: \(name) \(s)")
                }
            }
        }
    }

    @Test func theButtonsBreatheWithTheFocusAirInEveryFrameAndTheHeaderHasRoomForIt() {
        // Android OverviewHeaderFitTest: Play or App settings focused (86 px high, the overview button's look) opens the 24 px gaps above
        // and below them; their lit edge keeps the focus air from the ratings, tags or title above and the stats below in every frame
        let button = BreathingTests.Case(name: "overview button", look: OverviewSpacing.buttonLook, sizes: [OverviewSpacing.buttonHeight])
        let above = BreathingPair(before: nil, beforeSize: 0, after: OverviewSpacing.buttonLook, afterSize: OverviewSpacing.buttonHeight, gap: OverviewSpacing.headerGap)
        let below = BreathingPair(before: OverviewSpacing.buttonLook, beforeSize: OverviewSpacing.buttonHeight, after: nil, afterSize: 0, gap: OverviewSpacing.headerGap)
        #expect(above.rest == 24)
        #expect(OverviewSpacing.headerBreath > 0)
        #expect(BreathingTests.leastAir(above, nil, button) >= FocusSpacing.air - 1e-3)
        #expect(BreathingTests.leastAir(below, button, nil) >= FocusSpacing.air - 1e-3)
        // 16:9, Thor and 1:1 at every interface size: the open column (today both gaps, C and C2 the one above the buttons) stays above
        // the cue
        let breath = OverviewSpacing.headerBreath
        let n = need()
        for panel in [TestPanels.odin, TestPanels.thor, TestPanels.square] { for size in TestPanels.sizes {
            let shape = Self.shape(panel, size)
            let f = fit(shape)
            let a = area(shape)
            let id = "\(shape.name) \(f.layout)"
            switch f.layout {
            case .tablet: #expect(size < 1 && max(f.coverHeight, n.header(f.column) + 2 * breath) + n.cue <= a, "\(id)")
            case .today: #expect(max(OverviewSize.coverH, n.header(f.column) + 2 * breath) + n.cue <= a, "\(id)")
            case .c: #expect(max(f.coverHeight, n.columnC(f.column) + breath) + n.cue <= a + 0.5, "\(id)")
            case .c2: #expect(max(f.coverHeight, n.columnC2(f.column) + breath) <= a + 0.5, "\(id)")
            case .duo: Issue.record("iPhone Duo's alone: \(id)")
            }
        } }
    }
}
