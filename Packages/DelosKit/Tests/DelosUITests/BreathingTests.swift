import CoreGraphics
#if os(macOS)
import SwiftUI
#endif
import Testing
@testable import DelosUI

/// Breathing rows (Android `BreathingTest`; docs/DESIGN_SYSTEM.md, "Breathing row"): the focus air holds in every frame. A model of
/// the app's own focus motion, millisecond by millisecond: the element's scale on ``Motion/easeSpring`` over ``Motion/focus``, its
/// ring fading on ``Motion/easeOut`` (``View/focusLook``: ``Motion/ringIn`` / ``Motion/ringOut``; Apple's text field draws its
/// ring through the same ``View/focusLook``), and the gap's opening on ease-out over ``Breathing/open`` and on ease-in-out over
/// ``Breathing/close`` to ``Breathing/target(_:size:rest:)``. Every look, size and resting gap the app uses, for a gained focus, a
/// focus handed over between two neighbours and a focus that comes back while the gap is still closing.
@Suite struct BreathingTests {
    /// A focus look and how its ring fades in ([ringIn]) and out ([ringOut]), with the sizes along the axis the app gives it.
    struct Case {
        let name: String
        let look: FocusLook
        var ringIn = Motion.ringIn
        var ringOut = Motion.ringOut
        let sizes: [Double]
    }

    static let step = 1.0, end = 900.0, epsilon = 1e-3
    static let rests = [24.0, 28, 30, 31, 32, 34, 36, 44]

    /// Every look in a breathing group, with its sizes along either axis.
    static let cases = [
        Case(name: "pill", look: FocusSpacing.pill, sizes: [64, 76, 120, 183, 300, 450, 610, 900]),
        Case(name: "text field", look: DialogLayout.fieldLook, sizes: [DialogLayout.fieldHeight, 560, 790]),
        Case(name: "tile", look: FocusSpacing.tile, sizes: [176, 300, 472]),
        Case(name: "details toggle", look: StreamResultLayout.detailsLook, sizes: [51, 154, 240]),
        Case(name: "chip", look: GlideLook.chip.focusLook, sizes: [44, 60, 200, 400]),
        Case(name: "overview button", look: OverviewSpacing.buttonLook, sizes: [86, 300, 600]),
        Case(name: "tv tab", look: TabFocus.look, sizes: [66, 120, 280]),
    ]

    private static func fraction(_ t: Double, _ ms: Double) -> Double { min(max(t / ms, 0), 1) }

    private static func ringOf(_ look: FocusLook) -> Double { look.band > 0 ? look.outset + look.band : 0 }

    /// The element's scale [t] ms after it gained ([gaining]) or lost the focus.
    private static func scale(_ look: FocusLook, _ t: Double, gaining: Bool) -> Double {
        let p = Motion.easeSpring(fraction(t, Motion.focus))
        return gaining ? 1 + (look.scale - 1) * p : look.scale - (look.scale - 1) * p
    }

    /// The ring's alpha [t] ms after the focus came or went.
    private static func ring(_ c: Case, _ t: Double, gaining: Bool) -> Double {
        gaining ? Motion.easeOut(fraction(t, c.ringIn)) : 1 - Motion.easeOut(fraction(t, c.ringOut))
    }

    /// How far the element's lit focus edge reaches past its edge at rest [t] ms after the focus came or went.
    static func lit(_ c: Case, _ size: Double, _ t: Double, gaining: Bool) -> Double {
        let s = scale(c.look, t, gaining: gaining)
        return (s - 1) * size / 2 + (c.look.ringScales ? s : 1) * ringOf(c.look) * ring(c, t, gaining: gaining)
    }

    /// What the element opens its gap by [t] ms after the focus came or went.
    static func push(_ target: Double, _ t: Double, gaining: Bool) -> Double {
        gaining ? target * Motion.easeOut(fraction(t, Breathing.open)) : target * (1 - Motion.easeInOut(fraction(t, Breathing.close)))
    }

    /// The least focus air a [pair] keeps through a gained focus of either element and a handover between them.
    static func leastAir(_ pair: BreathingPair, _ before: Case?, _ after: Case?) -> Double {
        var least = Double.greatestFiniteMagnitude
        let rest = pair.rest
        let tb = pair.before.map { Breathing.target($0, size: pair.beforeSize, rest: rest) } ?? 0
        let ta = pair.after.map { Breathing.target($0, size: pair.afterSize, rest: rest) } ?? 0
        var t = 0.0
        while t <= end {
            if let before { least = min(least, rest + max(push(tb, t, gaining: true), push(ta, t, gaining: false)) - lit(before, pair.beforeSize, t, gaining: true)) }
            if let after { least = min(least, rest + max(push(ta, t, gaining: true), push(tb, t, gaining: false)) - lit(after, pair.afterSize, t, gaining: true)) }
            t += step
        }
        return least
    }

    @Test func aGainedFocusKeepsTheFocusAirInEveryFrame() {
        for c in Self.cases { for size in c.sizes { for rest in Self.rests {
            let target = Breathing.target(c.look, size: size, rest: rest)
            var t = 0.0
            while t <= Self.end {
                let air = rest + Self.push(target, t, gaining: true) - Self.lit(c, size, t, gaining: true)
                #expect(air >= FocusSpacing.air - Self.epsilon, "\(c.name) \(size) at \(rest), \(t) ms: air \(air)")
                t += Self.step
            }
        } } }
    }

    @Test func aFocusHandedToTheNeighbourKeepsTheAirAndTheClearSpaceInEveryFrame() {
        // The old element loses the focus as the new one gains it: the gap between them opens by the larger of their two openings
        for c in Self.cases { for old in c.sizes { for new in c.sizes { for rest in Self.rests {
            let oldTarget = Breathing.target(c.look, size: old, rest: rest)
            let newTarget = Breathing.target(c.look, size: new, rest: rest)
            var t = 0.0
            while t <= Self.end {
                let gap = rest + max(Self.push(oldTarget, t, gaining: false), Self.push(newTarget, t, gaining: true))
                let rNew = Self.lit(c, new, t, gaining: true)
                let rOld = Self.lit(c, old, t, gaining: false)
                #expect(gap - rNew >= FocusSpacing.air - Self.epsilon, "\(c.name) \(old) → \(new) at \(rest), \(t) ms: air")
                #expect(gap - rNew - rOld >= FocusSpacing.clearance - Self.epsilon, "\(c.name) \(old) → \(new) at \(rest), \(t) ms: clear")
                t += Self.step
            }
        } } } }
    }

    @Test func aFocusThatComesBackWhileTheGapClosesKeepsTheAir() {
        // Lost at 0, back at [back]: the scale, the ring and the opening each restart from where they are towards focused
        for c in Self.cases { for size in c.sizes { for rest in Self.rests { for back in [10.0, 40, 80, 150, 250, 400] {
            let target = Breathing.target(c.look, size: size, rest: rest)
            let scaleThen = Self.scale(c.look, back, gaining: false)
            let ringThen = Self.ring(c, back, gaining: false)
            let pushThen = Self.push(target, back, gaining: false)
            var t = back
            while t <= back + Self.end {
                let dt = t - back
                let s = scaleThen + (c.look.scale - scaleThen) * Motion.easeSpring(Self.fraction(dt, Motion.focus))
                let a = ringThen + (1 - ringThen) * Motion.easeOut(Self.fraction(dt, c.ringIn))
                let lit = (s - 1) * size / 2 + (c.look.ringScales ? s : 1) * Self.ringOf(c.look) * a
                let gap = rest + pushThen + (target - pushThen) * Motion.easeOut(Self.fraction(dt, Breathing.open))
                #expect(gap - lit >= FocusSpacing.air - Self.epsilon, "\(c.name) \(size) at \(rest) back at \(back), \(t) ms")
                t += Self.step
            }
        } } } }
    }

    @Test func aGapRestsAtItsDesignValueButNeverUnderTheFocusAir() {
        #expect(Breathing.rest(36) == 36)
        #expect(Breathing.rest(16) == FocusSpacing.air)
        // A 183 px pill (Save) opens a 24 px gap by its whole reach at the spring's top, a whole pixel
        #expect(Breathing.target(FocusSpacing.pill, size: 183, rest: 24) == 17)
        // A gap wide enough already opens nothing
        #expect(Breathing.target(FocusSpacing.pill, size: 183, rest: 48) == 0)
        // A look whose ring lies inside its edge (a key) never opens a gap
        #expect(Breathing.target(FocusLook(scale: 1, outset: -4, band: 4), size: 74, rest: 24) == 0)
    }

    @Test func theGroupSplitsAtTheOpenedGapsAndKeepsItsAnchor() {
        let openings = [10.0, 4]
        #expect(Breathing.shifts(openings, anchor: .start) == [0, 10, 14])
        #expect(Breathing.shifts(openings, anchor: .center) == [-7, 3, 7])
        #expect(Breathing.shifts(openings, anchor: .end) == [-14, -4, 0])
        // The middle one of three focused: both gaps open by its target, the row stays centred around it
        let target = [17.0, 17, 17]
        let open = Breathing.openings([0, 1, 0], before: target, after: target)
        #expect(open == [17, 17])
        #expect(Breathing.shifts(open, anchor: .center) == [-17, 0, 17])
        // At rest nothing moves
        #expect(Breathing.shifts(Breathing.openings([0, 0, 0], before: target, after: target), anchor: .center) == [0, 0, 0])
    }

    @Test func aPairOpensByTheLargerOfItsTwoElements() {
        let pair = BreathingPair(before: FocusSpacing.pill, beforeSize: 76, after: nil, afterSize: 0, gap: 32)
        // A 76 px pill at the spring's top reaches 12.04 across its height: 12.04 + 24 - 32 → 5
        #expect(pair.opening(1, 1) == 5)
        #expect(abs(pair.opening(0.5, 0) - 2.5) < 1e-9)
        #expect(pair.opening(0, 1) == 0)
    }

    @Test func aGroupRestsItsGapsAndShiftsTheFocusedOnesNeighbours() {
        // Two 300 px pills 18 apart (the PlayStation paired row): at rest the focus air, the second focused pushes the first left
        // by its whole target (centre anchor: half each way)
        let pill = BreathItem(look: FocusSpacing.pill, progress: 0)
        let rest = BreathingPlan(along: [300, 300], items: [pill, pill], gapsBefore: [nil, nil], gap: 18, anchor: .center)
        #expect(rest.rests == [FocusSpacing.air])
        #expect(rest.shifts == [0, 0])
        let focused = BreathingPlan(along: [300, 300], items: [pill, BreathItem(look: FocusSpacing.pill, progress: 1)], gapsBefore: [nil, nil],
                                    gap: 18, anchor: .center)
        let t = Breathing.target(FocusSpacing.pill, size: 300, rest: FocusSpacing.air)
        #expect(focused.shifts == [-t / 2, t / 2])
        // A title over its note (no focus look) keeps its own gap under the air; a child's own gap overrides the group's
        let plain = BreathingPlan(along: [40, 20, 76], items: [nil, nil, pill], gapsBefore: [nil, nil, 32], gap: 12, anchor: .start)
        #expect(plain.rests == [12, 32])
    }

    @Test func everyBreathingPairRestsAtTheFocusAirAndKeepsItInEveryFrame() {
        func c(_ look: FocusLook?, _ size: Double) -> Case? { look.map { Case(name: "\($0)", look: $0, sizes: [size]) } }
        let pairs: [(String, BreathingPair)] = [
            ("dialog fields", DialogLayout.fields), ("dialog buttons", DialogLayout.buttons), ("dialog alternative", DialogLayout.alternative),
            ("stream result details", StreamResultLayout.details), ("problem card rows", ProblemOfferLayout.rows),
            ("search field to keys", LetterPicker.fieldToKeys), ("search field to keys, compact", LetterPicker.compactFieldToKeys),
            ("keys to pills", LetterPicker.keysToPills), ("search circles, compact", LetterPicker.compactCircles),
            ("artwork sheet header", ArtworkLayout.sheetHeader), ("settings header and tabs", SettingsLayout.headerTabs),
            ("overview buttons over the stats", BreathingPair(before: OverviewSpacing.buttonLook, beforeSize: OverviewSpacing.buttonHeight,
                                                              after: nil, afterSize: 0, gap: OverviewSpacing.headerGap)),
            ("tags or ratings over the overview buttons", BreathingPair(before: nil, beforeSize: 0, after: OverviewSpacing.buttonLook,
                                                                        afterSize: OverviewSpacing.buttonHeight, gap: OverviewSpacing.headerGap)),
            ("compact search circle beside the tabs", SettingsLayout.circleGive(64, gap: SettingsLayout.searchGap)),
        ]
        for (name, pair) in pairs {
            #expect(pair.rest >= FocusSpacing.air, "\(name) rests \(pair.rest)")
            let least = Self.leastAir(pair, c(pair.before, pair.beforeSize), c(pair.after, pair.afterSize))
            #expect(least >= FocusSpacing.air - Self.epsilon, "\(name): least air \(least)")
        }
    }

    #if os(macOS)
    /// The breathing row as SwiftUI lays it out: two 300 px pills (``View/focusLook``) 18 apart rest the focus air apart; the lit one
    /// opens the gap beside it by its target and the row keeps its centre (reduced motion: the breath jumps to its end).
    @MainActor @Test func aFocusedPillOpensTheGapBesideItInTheRealLayout() async throws {
        let state = LitPill()
        var frames: [Int: CGRect] = [:]
        let host = ScreenHost(size: CGSize(width: 1920, height: 1080)) {
            LitRow(state: state) { index, rect in frames[index] = rect }
                .environment(\.reducedMotion, true)
        }
        func gap() -> Double? { frames[0].flatMap { a in frames[1].map { $0.minX - a.maxX } } }
        func centre() -> Double? { frames[0].flatMap { a in frames[1].map { (a.minX + $0.maxX) / 2 } } }
        // At rest: the focus air, not the design's 18
        #expect(await host.until { gap().map { abs($0 - FocusSpacing.air) < 0.5 } ?? false }, "rest \(String(describing: gap()))")
        let middle = try #require(centre())
        // The second lit: the gap opens by its target, both halves move apart by half of it
        state.lit = 1
        let target = Breathing.target(FocusSpacing.pill, size: 300, rest: FocusSpacing.air)
        #expect(await host.until { gap().map { abs($0 - FocusSpacing.air - target) < 1 } ?? false }, "open \(String(describing: gap()))")
        #expect(abs((centre() ?? 0) - middle) < 1)
        // Back at rest
        state.lit = nil
        #expect(await host.until { gap().map { abs($0 - FocusSpacing.air) < 0.5 } ?? false })
    }
    #endif
}

#if os(macOS)
@MainActor @Observable private final class LitPill { var lit: Int? }

private struct LitRow: View {
    let state: LitPill
    let report: (Int, CGRect) -> Void

    var body: some View {
        FocusRow(gap: 18) {
            ForEach(0..<2) { index in
                Color.clear.frame(width: 300, height: 76)
                    .focusLook(state.lit == index, scale: FocusSpacing.pillScale, ring: FocusSpacing.pillRing, glowBlur: 0, glowY: 0)
                    .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { report(index, $0) }
            }
        }
    }
}
#endif
