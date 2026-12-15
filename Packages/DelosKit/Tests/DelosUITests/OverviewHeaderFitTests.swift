import Foundation
import SwiftUI
import Testing
@testable import DelosUI

/// The game overview's header on compact stages (Android OverviewHeaderFitTest.kt at f1b449c1d; audit P1 #9, prototype
/// `build/audit-protos/overview` variant C with C2), for the prototype's fixture (Cyberpunk 2077): Play + App settings 566 / 622 / 649 px
/// at 100 / 120 / 130 % (cs 717, de 754 at 120), the ratings row 852 / 942 / 989, "Cyberpunk" 466 / 560 / 606, the title on one line
/// 725 px at 100 %, the five tags 780 px. Lines grow with the interface size [s]; the title's lines are 68 × 1.06, the tags' rows 40 px,
/// 10 apart, 24 under them.
@Suite struct OverviewHeaderFitTests {
    private struct Shape { let width: Double; let height: Double; var safeBottom = 0.0 }

    private let fourThree = Shape(width: 1452, height: 1089)
    private let square = Shape(width: 1050.7, height: 1050.7)
    private let thor = Shape(width: 1098.6, height: 956.8)
    private let micro = Shape(width: 1082.4, height: 721.6)
    private let retroid = Shape(width: 1107.6, height: 830.7)
    private let standard = [Shape(width: 1920, height: 1080), Shape(width: 1920, height: 1200), Shape(width: 2400, height: 1080), Shape(width: 1786, height: 1005)]
    private let scales = [1.0, 1.2, 1.3]

    private func buttons(_ s: Double, _ lang: String = "en") -> Double {
        switch lang {
        case "cs": 717 / 1.2 * s
        case "de": 754 / 1.2 * s
        default: s == 1 ? 566 : s == 1.2 ? 622 : 649
        }
    }

    private func need(_ s: Double, _ lang: String = "en") -> OverviewHeaderNeed {
        let ratings = s == 1 ? 852.0 : s == 1.2 ? 942 : 989
        let word = s == 1 ? 466.0 : s == 1.2 ? 560 : 606
        func title(_ column: Double) -> Double { ceil(725 * s / column) * 68 * 1.06 * s }
        func tags(_ column: Double) -> Double {
            let rows = ceil(780 * s / column)
            return rows * 40 + (rows - 1) * 10 + 24
        }
        let eyebrow = 15 * 1.2 * s
        let play = 260 * s
        return OverviewHeaderNeed(
            buttons: buttons(s, lang), ratings: ratings, titleWord: word,
            headerToday: 4 + eyebrow + 24 + title(1208) + tags(1208) + 24 + 104 + 24 + 86 + 24 + 44 * s,
            columnC: { 4 + eyebrow + 24 + title($0) + tags($0) + 24 + 86 },
            columnC2: { 4 + eyebrow + 24 + title($0) + 24 + 86 },
            buttonsRoundSettings: play + 20 + OverviewSize.roundSettings,
            cue: 24 + 19 * 1.2 * s + 18 + 24)
    }

    private func area(_ shape: Shape, _ s: Double) -> Double {
        ContentArea(stageHeight: shape.height, textScale: s, safeTop: 0, safeBottom: shape.safeBottom, header: .statusBar, footer: .hintBar).height
    }

    private func fit(_ shape: Shape, _ s: Double, _ lang: String = "en") -> OverviewHeaderFit {
        overviewHeaderFit(stageWidth: shape.width, areaHeight: area(shape, s), need: need(s, lang))
    }

    @Test func standardShapesKeepTodaysHeader() {
        for shape in standard {
            for s in scales {
                let f = fit(shape, s)
                #expect(f.layout == .today, "\(shape.width) × \(shape.height) \(s)")
                #expect(f.side == OverviewSize.side)
                #expect(f.cover == OverviewSize.coverW)
                #expect(!f.compact)
            }
        }
    }

    @Test func theMatrix() {
        for shape in [fourThree, square, thor] {
            for s in scales { #expect(fit(shape, s).layout == .c, "\(shape.width) \(s)") }
        }
        for s in scales { #expect(fit(micro, s).layout == .c2, "Micro \(s)") }
        #expect(fit(retroid, 1).layout == .c)
        #expect(fit(retroid, 1.2).layout == .c2)
        #expect(fit(retroid, 1.3).layout == .c2)
    }

    @Test func coversAndColumnsMatchThePrototype() {
        let thor120 = fit(thor, 1.2)
        #expect(abs(thor120.cover - 293) <= 1)
        #expect(abs(thor120.coverHeight - 440) <= 1.5)
        #expect(abs(thor120.column - 622) <= 1)
        let fourThree120 = fit(fourThree, 1.2)
        #expect(abs(fourThree120.cover - 240) <= 1)
        #expect(abs(fourThree120.coverHeight - 360) <= 1)
        #expect(abs(fourThree120.column - 928) <= 1)
        for shape in [fourThree, square, thor, micro, retroid] {
            for s in scales {
                let f = fit(shape, s)
                #expect(f.side == OverviewSize.compactSide)
                #expect(f.cover >= OverviewSize.coverW * OverviewSize.coverMin - 0.01)
                #expect(f.column >= OverviewSize.columnMin)
            }
        }
    }

    @Test func appSettingsTurnsRoundOnlyWhereTheButtonsDoNotFit() {
        for shape in [thor, square, micro] {
            for lang in ["en", "cs", "de"] {
                let f = fit(shape, 1.2, lang)
                #expect(f.roundSettings == (f.column < buttons(1.2, lang)), "\(shape.width) \(lang)")
                #expect(f.layout != .today)
                if f.roundSettings { #expect(f.layout == .c2) }
            }
        }
        // The prototype's case: German at 120 % on the Pocket Micro; English never needs it
        #expect(fit(micro, 1.2, "de").roundSettings)
        for shape in [thor, square, micro, retroid] {
            for s in scales { #expect(!fit(shape, s).roundSettings) }
        }
    }

    /// Apple's own stages: the iPhones in landscape (their stage less the sensor housing's insets, the home indicator under the
    /// hint bar), the iPads and Apple TV (title-safe insets): every layout keeps the header (and the cue but in C2) in the first screen.
    @Test func applesStages() {
        let stages: [(String, Stage, OverviewHeaderLayout?)] = [
            ("iPhone 16 Pro Max", Stage(size: CGSize(width: 956, height: 440), safeArea: EdgeInsets(top: 0, leading: 62, bottom: 21, trailing: 62), minimumText: 0), nil),
            ("iPhone 16", Stage(size: CGSize(width: 852, height: 393), safeArea: EdgeInsets(top: 0, leading: 59, bottom: 21, trailing: 59), minimumText: 0), nil),
            ("iPhone SE", Stage(size: CGSize(width: 667, height: 375), minimumText: 0), nil),
            ("iPad 11", Stage(size: CGSize(width: 1194, height: 834), safeArea: EdgeInsets(top: 24, leading: 0, bottom: 20, trailing: 0), minimumText: 0), .today),
            ("iPad 13", Stage(size: CGSize(width: 1376, height: 1032), safeArea: EdgeInsets(top: 24, leading: 0, bottom: 20, trailing: 0), minimumText: 0), .today),
            ("Apple TV", Stage(size: CGSize(width: 1920, height: 1080), safeArea: Stage.tvTitleSafeArea, minimumText: 0), nil),
        ]
        for s in scales {
            for (name, base, expected) in stages {
                let stage = Stage(size: CGSize(width: base.width * base.scale, height: base.height * base.scale),
                                  safeArea: EdgeInsets(top: base.safe.top * base.scale, leading: base.safe.leading * base.scale,
                                                       bottom: base.safe.bottom * base.scale, trailing: base.safe.trailing * base.scale),
                                  textScale: s, minimumText: 0)
                let area = stage.contentArea(.statusBar, .hintBar).height
                let n = need(s)
                let f = overviewHeaderFit(stageWidth: stage.width - stage.safe.leading - stage.safe.trailing, areaHeight: area, need: n)
                if let expected { #expect(f.layout == expected, "\(name) \(s)") }
                // Apple TV keeps today's header up to 120 %; at 130 % its title-safe content area is too short for it (C)
                if name == "Apple TV" { #expect(f.layout == (s < 1.3 ? .today : .c), "\(name) \(s)") }
                // The iPhone 16 Pro Max keeps today's up to 120 %; at 130 % the room for the buttons' breath (Android
                // OverviewHeaderFit.kt, `HEADER_BREATH` above and below them) takes it to C; the narrower iPhones take C
                if name == "iPhone 16 Pro Max" { #expect(f.layout == (s < 1.3 ? .today : .c), "\(name) \(s)") }
                if name == "iPhone 16" || name == "iPhone SE" { #expect(f.layout == .c, "\(name) \(s)") }
                switch f.layout {
                case .today: #expect(max(OverviewSize.coverH, n.headerToday) + n.cue <= area, "\(name) \(s)")
                case .c:
                    #expect(max(f.coverHeight, n.columnC(f.column)) + n.cue <= area + 0.5, "\(name) \(s)")
                    #expect(f.column >= max(n.buttons, OverviewSize.columnMin))
                case .c2: #expect(f.column >= OverviewSize.columnMin, "\(name) \(s)")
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
        // 16:9, Thor and 1:1 at 100 / 120 / 130 %: the open column (today both gaps, C and C2 the one above the buttons) stays above the cue
        let breath = OverviewSpacing.headerBreath
        for shape in [standard[0], thor, square] { for s in scales {
            let f = fit(shape, s)
            let n = need(s)
            let a = area(shape, s)
            let id = "\(shape.width) × \(shape.height) \(s) \(f.layout)"
            switch f.layout {
            case .today: #expect(max(OverviewSize.coverH, n.headerToday + 2 * breath) + n.cue <= a, "\(id)")
            case .c: #expect(max(f.coverHeight, n.columnC(f.column) + breath) + n.cue <= a + 0.5, "\(id)")
            case .c2: #expect(max(f.coverHeight, n.columnC2(f.column) + breath) <= a + 0.5, "\(id)")
            }
        } }
    }
}
