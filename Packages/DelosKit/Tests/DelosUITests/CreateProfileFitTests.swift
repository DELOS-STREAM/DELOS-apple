import Testing
@testable import DelosUI

/// "Who's playing?" on the stage shapes and interface sizes the app runs at (`CreateProfileFitTest` of DELOS for Android, English). The
/// parts are modelled as they lay out: texts grow with the interface size [s] (the title's line 1.24 × 64, a compact stage's 48; the
/// note's 1.4 × 26 and 14 / 10 px under the title; an avatar's name 1.2 × 26), the circles (144, a compact stage's × its compactScale)
/// and the 84 px name pill and 76 px buttons stay in stage px; Change name is 120 + 165 × s across, Create profile 120 + 175 × s
/// (prototype `build/layout-protos2/a/p3-profile.html`: today needs 816 / 851 / 866 px on 16:9). Android's avatar label gap and row gap
/// (`CircleRowLayout.labelGap` / `rowGap`) are its own: reach + 16 and reach + its air.
@Suite struct CreateProfileFitTests {
    private typealias F = CreateProfileFit
    private let reach = FocusSpacing.pillReach()

    private struct Shape {
        let width: Double, height: Double
        var compact = false
        /// StagePlanner's compactScale: the height against 1080, between .62 and 1.
        var compactScale: Double { compact ? min(max(height / 1080, 0.62), 1) : 1 }
    }

    private let wide = Shape(width: 1920, height: 1080)
    private let low = Shape(width: 2233, height: 1005) // 20:9
    private let square = Shape(width: 1116, height: 1116, compact: true) // 1:1
    private let thor = Shape(width: 1099, height: 957, compact: true) // the AYN Thor's lower screen
    private let tall = Shape(width: 1920, height: 1200) // 16:10
    private let tablet = Shape(width: 1860, height: 1395) // 4:3

    /// Android's `CircleRowLayout.LOOK.reach(side)`: a 1.16 growth and a 5 + 5 px ring around the grown circle.
    private func circleReach(_ side: Double) -> Double { side * 0.16 / 2 + 10 }

    private func parts(_ shape: Shape, _ s: Double) -> F.Parts {
        let cs = shape.compactScale
        let heading = shape.compact ? 48 * 1.24 * s + 10 + 26 * 1.4 * s : 64 * 1.24 * s + 14 + 26 * 1.4 * s
        let side = 144 * cs
        let labelGap = shape.compact ? circleReach(side) + 16 : 14
        let avatar = side + labelGap + 26 * 1.2 * s
        let buttonGap = shape.compact ? 44.0 : 24
        let change = 120 + 165 * s
        let create = 120 + 175 * s
        return F.Parts(heading: heading, avatar: avatar, name: 84, nameWidth: 520 + buttonGap + change, create: FocusSpacing.pillHeight,
                       actions: 84, actionsWidth: 520 + 2 * max(buttonGap, F.floor) + change + create)
    }

    private func stage(_ shape: Shape, _ s: Double) -> F.Stage {
        F.Stage(
            compact: shape.compact, compactScale: shape.compactScale,
            compactRowGap: max(F.rowGap * shape.compactScale, circleReach(144 * shape.compactScale) + 12),
            areaToday: ContentArea(stageHeight: shape.height, textScale: s, safeTop: 0, safeBottom: 0, header: .statusBar, footer: .hintBar).height,
            area: ContentArea(stageHeight: shape.height, textScale: s, safeTop: 0, safeBottom: 0, header: .statusBar, footer: .hintBar, reach: reach).height,
            width: shape.width - 2 * Compact.side - 2 * reach)
    }

    private func fit(_ shape: Shape, _ s: Double) -> F.Fit { F.choose(parts(shape, s), stage(shape, s)) }

    private func height(_ shape: Shape, _ s: Double, _ fit: F.Fit) -> Double {
        fit.layout == .today ? F.todayHeight(parts(shape, s), stage(shape, s)) : F.height(fit.layout, parts(shape, s), gap: fit.gap)
    }

    @Test func todaysTwoRowsStayWhereTheyFit() {
        for s in [1.0, 1.2] {
            #expect(fit(tall, s).layout == .today)
            #expect(fit(tablet, s).layout == .today)
        }
        #expect(fit(tablet, 1.3).layout == .today)
        // Today's model matches the prototype's measured column on 16:9 (816 / 851 / 866)
        #expect(abs(F.todayHeight(parts(wide, 1), stage(wide, 1)) - 816) <= 3)
        #expect(abs(F.todayHeight(parts(wide, 1.2), stage(wide, 1.2)) - 851) <= 3)
    }

    @Test func oneRowWithTheDesignGapWhereTodayRunsIntoTheHintBar() {
        // 16:9 at every size (today's Create profile stood in the hint bar's band), 20:9 at 100 / 120 %, 1:1 at every size (its column
        // scrolled) and Thor at 100 / 120 %
        for (shape, s) in [(wide, 1.0), (wide, 1.2), (wide, 1.3), (low, 1.0), (low, 1.2), (square, 1.0), (square, 1.2), (square, 1.3),
                           (thor, 1.0), (thor, 1.2)] {
            let f = fit(shape, s)
            #expect(f.layout == .row)
            #expect(abs(f.gap - F.gap(stage(shape, s))) < 0.001)
        }
    }

    @Test func theTightestStagesStillFitWithoutSqueezing() {
        // 20:9 and Thor at 130 % have a few px: the gap gives way to its floor or the pills share one line, nothing shrinks
        for (shape, s) in [(low, 1.3), (thor, 1.3)] {
            let f = fit(shape, s)
            #expect(f.layout != .today)
            #expect(f.gap >= F.floor - 0.001)
            #expect(height(shape, s, f) <= stage(shape, s).area + 0.01)
            #expect(F.fitsAcross(f.layout, parts(shape, s), stage(shape, s)))
        }
    }

    @Test func aCompactStageNeverPutsAllPillsOnOneLine() {
        // Name, Change name and Create profile are wider than a compact stage: when even the floor gap does not hold the one row, it
        // runs past the area with its pills stacked rather than past the sides
        let p = parts(thor, 1.3)
        var s = stage(thor, 1.3)
        s.area = 400
        #expect(!F.fitsAcross(.rowLine, p, s))
        #expect(F.choose(p, s) == F.Fit(layout: .row, gap: F.floor))
    }

    @Test func aWideStageTooLowForTheRowPutsThePillsOnOneLine() {
        let p = parts(low, 1.3)
        var tight = stage(low, 1.3)
        tight.area = F.height(.row, p, gap: F.floor) - 1
        #expect(F.choose(p, tight).layout == .rowLine)
    }
}
