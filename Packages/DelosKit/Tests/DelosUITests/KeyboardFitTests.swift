import CoreGraphics
import Testing
@testable import DelosUI

/// Which arrangement the Full keyboard takes on each stage shape (`KeyboardFitTest` of DELOS for Android; layout prototype
/// `layout-protos2/b/p4-keyboard.html`, variant C). The shell's stage of the Thor's lower screen is 1099 × 957 and of the 1:1 handheld
/// 1116 × 1116. Legends are measured as Figtree SemiBold is wide on average (0.6 em, the Hide label 0.75 em), [scale] times as wide.
/// Apple lays the keyboard out on the shell's stage on every shape (Android: its own unfloored stage off the compact shapes), so the
/// standard shapes compare with ``KeyboardMetrics/metrics(screenWidth:prefs:dpPerPx:)`` on that stage.
@Suite struct KeyboardFitTests {
    private func measure(_ scale: Double = 1) -> (String, Double, Bool) -> Double {
        { text, size, hide in Double(text.count) * size * (hide ? 0.75 : 0.6) * scale }
    }

    private func stage(_ w: Double, _ h: Double) -> Stage { Stage(size: CGSize(width: w, height: h)) }

    private func fit(_ s: Stage, prefs: KeyboardPrefs = KeyboardPrefs(), scale: Double = 1) -> KeyboardMetrics {
        KeyboardFit.metrics(stage: s, screenWidth: s.width, prefs: prefs, measure: measure(scale))
    }

    private func today(_ s: Stage, prefs: KeyboardPrefs = KeyboardPrefs()) -> KeyboardMetrics {
        KeyboardMetrics.metrics(screenWidth: s.width, prefs: prefs, dpPerPx: s.scale)
    }

    private var thor: Stage { stage(1099 * Stage.minPointsPerPixel, 957 * Stage.minPointsPerPixel) }
    private var square: Stage { stage(1116 * Stage.minPointsPerPixel, 1116 * Stage.minPointsPerPixel) }

    @Test func standardTallAndWideStagesKeepTheKeyboardExactlyAsItWas() {
        // The Odin 2 Portal (16:9), a 16:10 tablet, a 4:3 handheld and a 21:9 grip; a 20:9 phone at 914 × 411 is compact (lower than 960)
        for (w, h) in [(832.5, 468.3), (1280.0, 800.0), (1024.0, 768.0), (1100.0, 470.0)] {
            let s = stage(w, h)
            let metrics = fit(s)
            #expect(metrics == today(s))
            #expect(metrics.arrangement == .sixRows && metrics.tracks == nil)
        }
        // Legends do not matter there: however wide, 16:9 stays as it was
        #expect(fit(stage(832.5, 468.3), scale: 3) == today(stage(832.5, 468.3)))
    }

    @Test func theThorsLowerScreenAndTheSquareHandheldTakeSevenRowsOfSixteenByNineKeys() {
        for s in [thor, square] {
            let metrics = fit(s)
            #expect(s.compact)
            #expect(metrics.arrangement == .sevenRows)
            #expect(metrics.keyHeight == KeyboardFit.key)
            #expect(abs(metrics.fontSize - 25.5) < 0.1)
        }
        // The bar of seven rows: Android's 606 of the Thor's 957 with its own paddings; Apple's bar keeps its hint strip under the rows
        // (KeyboardMetrics.bottomPad 78), so it is 12 px taller, 618
        let rows = 7 * KeyboardFit.key + 6 * KeyboardMetrics.gap
        #expect(abs(fit(thor).barHeight - (KeyboardMetrics.topPad + rows + KeyboardMetrics.bottomPad)) < 0.01)
        #expect(fit(thor).barHeight < 957 * 0.7)
    }

    @Test func sixRowsFailOnTheThorBecauseTheFunctionRowsKeysWouldBeUnderTheTarget() {
        let body = 1099 - 2 * KeyboardMetrics.side
        let legend = { (key: KeyDef) in KeyboardFit.legendWidth(key, fontSize: KeyboardFit.key * KeyboardMetrics.fontPerKey, measure: measure()) }
        #expect(KeyboardFit.tracks(FullKeyboardKeys.rows[0], width: body, legendWidth: legend) == nil)
        for row in FullKeyboardKeys.sevenRows { #expect(KeyboardFit.tracks(row, width: body, legendWidth: legend) != nil) }
    }

    @Test func inSevenRowsEveryKeyIsATargetAndEveryLegendClearsItsEdgesAtEveryLegendSize() {
        // Wider legends too (as at an interface size of 130 %): seven rows still hold them
        for scale in [1.0, 1.2, 1.3] { for s in [thor, square] {
            let metrics = fit(s, scale: scale)
            #expect(metrics.arrangement == .sevenRows)
            let tracks = metrics.tracks!
            for (r, row) in metrics.arrangement.rows.enumerated() {
                #expect(abs(metrics.bodyWidth - (tracks[r].reduce(0, +) + KeyboardMetrics.gap * Double(row.count - 1))) < 0.01)
                for (c, key) in row.enumerated() {
                    let visible = tracks[r][c] - (key.marginStart ? KeyboardMetrics.sep : 0) - (key.marginEnd ? KeyboardMetrics.sep : 0)
                    let legend = KeyboardFit.legendWidth(key, fontSize: metrics.fontSize, measure: measure(scale))
                    #expect(visible >= Compact.minTarget - 0.01)
                    #expect(visible - legend >= 2 * KeyboardFit.legendPad - 0.01)
                }
            }
        } }
    }

    @Test func aKeyWhoseWeightIsUnderTheTargetGetsTheTargetAndTheOthersShareTheRest() {
        let metrics = fit(thor)
        let number = metrics.arrangement.rows.firstIndex(of: FullKeyboardKeys.rows[1])!
        let tracks = metrics.tracks![number]
        // ~` weighs 90 of 1440: 60.8 px by weight alone, so it gets 64; the digits get the rest by weight
        #expect(abs(tracks[0] - Compact.minTarget) < 0.01)
        let rest = metrics.bodyWidth - KeyboardMetrics.gap * 13 - Compact.minTarget
        #expect(abs(tracks[1] - rest * 100 / 1350) < 0.01)
        #expect(abs(tracks.last! - rest * 150 / 1350) < 0.01)
    }

    @Test func aSmallSixteenByNineWindowKeepsSixRowsWhileTheyFitAndTakesSevenWhenItsLegendsDoNot() {
        // 600 × 337.5 points: the floor makes a 1395 × 785 compact stage, where the 16:9 key's six rows still fit
        let small = stage(600, 337.5)
        #expect(small.compact)
        let metrics = fit(small)
        #expect(metrics.arrangement == .sixRows && metrics.keyHeight == KeyboardFit.key && metrics.tracks != nil)
        // Legends twice as wide no longer fit the function row there
        #expect(fit(small, scale: 2).arrangement == .sevenRows)
    }

    @Test func theCustomSizeKeepsItsOwnRuleOnEveryStage() {
        let prefs = KeyboardPrefs(autoFitDisabled: true, heightDp: 200, widthDp: 400)
        for s in [thor, square, stage(832.5, 468.3)] {
            #expect(fit(s, prefs: prefs) == today(s, prefs: prefs))
            #expect(fit(s, prefs: prefs).arrangement == .sixRows)
        }
    }

    @Test func legendsAreAsWideAsTheWidestTheyShowWithOrWithoutShift() {
        let keys = FullKeyboardKeys.rows.flatMap { $0 }
        func key(_ legend: String) -> KeyDef { keys.first { $0.legend == legend }! }
        let width: (String, Double, Bool) -> Double = { text, size, hide in hide ? 1000 + Double(text.count) : Double(text.count) * size + (text == "%" ? 7 : 0) }
        // 5 shows % with Shift: the wider one counts
        #expect(KeyboardFit.legendWidth(key("5"), fontSize: 10, measure: width) == 17)
        // Home's legend is 0.8 of the size
        #expect(abs(KeyboardFit.legendWidth(key("Home"), fontSize: 10, measure: width) - 32) < 0.001)
        // A stacked key: its small character over the one it types
        #expect(KeyboardFit.legendWidth(key("_-"), fontSize: 10, measure: width) == 10)
        #expect(abs(KeyboardFit.legendWidth(key("\u{2191}"), fontSize: 10, measure: width) - 11) < 0.001)
        #expect(KeyboardFit.legendWidth(key("___"), fontSize: 10, measure: width) == 0)
        #expect(KeyboardFit.legendWidth(key("Hide"), fontSize: 10, measure: width) == 1004)
    }

    @Test func sevenRowsHaveTheSameKeysWithTheFunctionRowSplitAndTheNavigationKeysBesideF7ToF12() {
        let rows = FullKeyboardKeys.rows, seven = FullKeyboardKeys.sevenRows
        #expect(seven.map(\.count) == [9, 10, 14, 14, 13, 13, 7])
        #expect(Set(rows.flatMap { $0 }.map(\.code)) == Set(seven.flatMap { $0 }.map(\.code)))
        #expect(seven[0].map(\.legend) == ["ESC", "F1", "F2", "F3", "F4", "F5", "F6", "Ins", "Del"])
        #expect(seven[1].map(\.legend) == ["F7", "F8", "F9", "F10", "F11", "F12", "Home", "End", "PgUp", "PgDn"])
        #expect(Array(rows[1...4]) == Array(seven[2...5]))
        #expect(seven[6].map(\.legend) == ["Ctrl", "Win", "Alt", "___", "\u{2190}", "\u{2193}", "\u{2192}"])
        // Home takes the margin Ins has in its row; weights stay
        #expect(seven[1][6].marginStart && seven[1][6].small)
        #expect(Dictionary(uniqueKeysWithValues: rows.flatMap { $0 }.map { ($0.code, $0.weight) })
                == Dictionary(uniqueKeysWithValues: seven.flatMap { $0 }.map { ($0.code, $0.weight) }))
    }

    @Test func inSevenRowsTheDpadReachesEveryKeyFromTheFirstFocus() {
        let grid = KeyGrid.sevenRows
        var seen: [KeyPos] = []
        var queue = [grid.land(grid.find(KeyGrid.firstKey)!)]
        var visited = Set<String>()
        while let at = queue.popLast() {
            let id = "\(at.pos.row),\(at.pos.col),\(at.anchorX)"
            guard visited.insert(id).inserted, visited.count < 5000 else { continue }
            if !seen.contains(at.pos) { seen.append(at.pos) }
            for direction in [KeyDirection.up, .down, .left, .right] {
                if let next = grid.move(at.pos, anchorX: at.anchorX, direction) { queue.append(next) }
            }
        }
        #expect(seen.count == 80)
    }

    @Test func inSevenRowsUpAndDownCrossBothFunctionRowsAlongTheColumn() {
        let grid = KeyGrid.sevenRows
        func at(_ legend: String) -> KeyPos {
            for (r, row) in grid.rows.enumerated() { if let c = row.firstIndex(where: { $0.legend == legend }) { return KeyPos(row: r, col: c) } }
            fatalError(legend)
        }
        func go(_ from: String, _ directions: KeyDirection...) -> String {
            var move = grid.land(at(from))
            for direction in directions { move = grid.move(move.pos, anchorX: move.anchorX, direction)! }
            return grid.key(move.pos).legend
        }
        #expect(go("~`", .up) == "F7")
        #expect(go("~`", .up, .up) == "ESC")
        #expect(go("Del", .down) == "PgDn")
        #expect(go("Del", .down, .down) == "Back")
        #expect(go("Shift", .down) == "Ctrl")
        #expect(grid.move(at("F3"), anchorX: grid.span(at("F3")).center, .up) == nil)
        #expect(grid.move(at("\u{2192}"), anchorX: grid.span(at("\u{2192}")).center, .down) == nil)
    }
}
