import Testing
@testable import DelosUI

/// "Who's playing?" on the stage shapes and interface sizes the app runs at, in English, Czech and German (`CreateProfileFitTest` of
/// DELOS for Android). The parts are modelled as they lay out: texts grow with the interface size [s] (the title's line 1.24 × 64, a
/// compact stage's 48; the note's 1.4 × 26 and 14 / 10 px under the title; an avatar's name 1.2 × 26), the circles (144, a compact
/// stage's × its compactScale) with their label the circle's reach and 16 px under them, the 84 px name pill and the 76 px buttons stay
/// in stage px; a pill is 94 + (32 + its label at 26 px) × s across, the labels' widths measured in Chromium with the app's Figtree
/// (prototype `build/focus-air-protos/profile`).
@Suite struct CreateProfileFitTests {
    private typealias F = CreateProfileFit
    private let reach = FocusSpacing.pillReach()

    private struct Shape {
        let name: String, width: Double, height: Double
        var compact = false
        /// StagePlanner's compactScale: the height against 1080, between .62 and 1.
        var compactScale: Double { compact ? min(max(height / 1080, 0.62), 1) : 1 }
    }

    private let wide = Shape(name: "16:9", width: 1920, height: 1080)
    private let low = Shape(name: "20:9", width: 2233, height: 1005)
    private let square = Shape(name: "1:1", width: 1050.7, height: 1050.7, compact: true)
    private let thor = Shape(name: "Thor", width: 1098.6, height: 956.8, compact: true) // the AYN Thor's lower screen
    private let tablet = Shape(name: "4:3", width: 1452, height: 1089, compact: true) // 4:3 at 369 dpi
    private let tall = Shape(name: "16:10", width: 1920, height: 1200)
    private let big = Shape(name: "4:3 large", width: 1860, height: 1395)

    /// The labels at 26 px (Change name, Create profile) and the note on one line at 26 px.
    private struct Words { let change: Double, create: Double, note: Double }

    private let words: [String: Words] = [
        "en": Words(change: 162.9, create: 163.8, note: 483.9),
        "cs": Words(change: 165.0, create: 167.1, note: 442.9),
        "de": Words(change: 158.8, create: 170.3, note: 603.3),
    ]

    private func parts(_ shape: Shape, _ s: Double, _ lang: String = "en") -> F.Parts {
        let w = words[lang]!
        let cs = shape.compactScale
        let title = (shape.compact ? 48.0 : 64) * 1.24 * s
        let noteMax = shape.compact ? min(1000, shape.width - 144) : 1000
        let noteLines = (w.note * s / noteMax).rounded(.up)
        let heading = title + (shape.compact ? 10 : 14) + noteLines * 26 * 1.4 * s
        let side = 144 * cs
        let avatar = side + CircleRowLayout.labelGap(side) + 26 * 1.2 * s
        let buttonGap = shape.compact ? Compact.buttonGap : 24
        let change = 94 + (32 + w.change) * s
        let create = 94 + (32 + w.create) * s
        // The rows of pills breathe: at rest they stand their own gap (the focus air at least)
        let gap = Breathing.rest(buttonGap)
        return F.Parts(heading: heading, title: title, avatar: avatar, name: 84, nameWidth: F.namePill + gap + change, create: FocusSpacing.pillHeight,
                       actions: 84, actionsWidth: F.namePill + 2 * gap + change + create)
    }

    private func stage(_ shape: Shape, _ s: Double) -> F.Stage {
        F.Stage(
            compact: shape.compact, compactScale: shape.compactScale, compactRowGap: F.rowGap(144 * shape.compactScale),
            areaToday: ContentArea(stageHeight: shape.height, textScale: s, safeTop: 0, safeBottom: 0, header: .statusBar, footer: .hintBar).height,
            area: ContentArea(stageHeight: shape.height, textScale: s, safeTop: 0, safeBottom: 0, header: .statusBar, footer: .hintBar, reach: reach).height,
            width: shape.width - 2 * Compact.side - 2 * reach)
    }

    private func fit(_ shape: Shape, _ s: Double, _ lang: String = "en") -> F.Fit { F.choose(parts(shape, s, lang), stage(shape, s)) }

    private func height(_ shape: Shape, _ s: Double, _ fit: F.Fit, _ lang: String = "en") -> Double {
        fit.layout == .today ? F.todayHeight(parts(shape, s, lang), stage(shape, s))
            : F.height(fit.layout, parts(shape, s, lang), gap: fit.gap, headGap: fit.headGap, note: fit.note)
    }

    @Test func everyShapeAndSizeFitsWithTheFocusAir() {
        // Owner, 2026-12-15 (prototype `build/focus-air-protos/profile`, C): the air everywhere; only Thor's lower screen at 130 % has
        // to give up the heading's note; 1:1 at 120 / 130 % narrows the name pill to keep its row inside the area
        for lang in words.keys.sorted() { for shape in [thor, square, wide, tablet] { for s in [1.0, 1.2, 1.3] {
            let id = "\(lang) \(shape.name) at \(s)"
            let f = fit(shape, s, lang)
            #expect(f.layout == .row, "\(id)")
            #expect(f.note == !(shape.name == thor.name && s == 1.3), "\(id)")
            #expect(height(shape, s, f, lang) <= stage(shape, s).area + 0.01, "\(id) fits")
            #expect(F.fitsAcross(f.layout, parts(shape, s, lang), stage(shape, s)), "\(id) across")
            // The pills' gaps keep the focus air, and above the avatars a focused avatar's reach and the air from the note
            #expect(FocusSpacing.pill.air(FocusSpacing.pillHeight, gap: f.gap) >= FocusSpacing.air - 0.001, "\(id) gap \(f.gap)")
            let side = 144 * shape.compactScale
            #expect(f.headGap - CircleRowLayout.reach(side) >= FocusSpacing.air - 0.001, "\(id) head \(f.headGap)")
            #expect((F.namePillMin...F.namePill).contains(f.pill), "\(id) pill \(f.pill)")
            #expect((f.pill < F.namePill) == (shape.name == square.name && s > 1), "\(id) pill \(f.pill)")
        } } }
    }

    @Test func thorAt130NeedsMoreThanTheAirLeavesWithTheNote() {
        // With the note the one row is taller than the area (the prototype: 613.5 of 595.2 px); without it, it fits
        let p = parts(thor, 1.3)
        let st = stage(thor, 1.3)
        let gap = F.gap(st), head = F.headGap(st)
        #expect(F.height(.row, p, gap: gap, headGap: head, note: true) > st.area)
        #expect(F.height(.row, p, gap: gap, headGap: head, note: false) <= st.area)
        #expect(!F.fitsAcross(.rowLine, p, st))
    }

    @Test func todaysTwoRowsStayWhereTheyFit() {
        for s in [1.0, 1.2, 1.3] { #expect(fit(big, s).layout == .today, "4:3 large at \(s)") }
        #expect(fit(tall, 1).layout == .today)
        // 16:9 never: its two rows need more than the area at every size
        for s in [1.0, 1.2, 1.3] { #expect(F.todayHeight(parts(wide, s), stage(wide, s)) > stage(wide, s).areaToday) }
    }

    @Test func aFocusedAvatarKeepsTheFocusAirFromTheNamesAboveIt() {
        // Android FocusSpacingTest: from half the size up, and the standard stage's rows
        for side in stride(from: F.avatar * 0.5, through: F.avatar, by: 4) {
            #expect(F.rowGap(side) - CircleRowLayout.reach(side) >= FocusSpacing.air - 0.001, "avatar \(side)")
        }
        #expect(F.rowGap == 46)
    }

    @Test func aCompactStageNeverPutsAllPillsOnOneLine() {
        // Name, Change name and Create profile are wider than a compact stage: where nothing fits, it runs past the area with its pills
        // stacked and without the note rather than past the sides
        let p = parts(thor, 1.3)
        var s = stage(thor, 1.3)
        s.area = 400
        #expect(!F.fitsAcross(.rowLine, p, s))
        let f = F.choose(p, s)
        #expect(f.layout == .row)
        #expect(!f.note)
    }

    @Test func aWideStageTooLowForTheRowPutsThePillsOnOneLineBeforeDroppingTheNote() {
        let p = parts(low, 1.3)
        var tight = stage(low, 1.3)
        tight.area = F.height(.row, p, gap: F.gap(tight), headGap: F.headGap(tight)) - 1
        let f = F.choose(p, tight)
        #expect(f.layout == .rowLine)
        #expect(f.note)
    }
}
