import Testing
@testable import DelosUI

/// "Who's playing?" on the stage shapes and interface sizes the app runs at, in English, Czech and German (`CreateProfileFitTest` of
/// DELOS for Android). The parts are modelled as they lay out in stage px (the title's line 1.24 × 64, a compact stage's 48; the note's
/// 1.4 × 26 and 14 / 10 px under the title; an avatar's name 1.2 × 26), the circles (144, a compact stage's × its compactScale) with
/// their label the circle's reach and 16 px under them, the 84 px name pill and the 76 px buttons; a pill is 94 + 32 + its label at
/// 26 px across, the labels' widths measured in Chromium with the app's Figtree (prototype `build/focus-air-protos/profile`). The
/// interface size changes the stage.
@Suite struct CreateProfileFitTests {
    private typealias F = CreateProfileFit
    private let reach = FocusSpacing.pillReach()

    private struct Shape {
        let name: String, width: Double, height: Double
        var compact = false
        /// The stage's compactScale: the height against 1080, between .62 and 1.
        var compactScale: Double { compact ? min(max(height / 1080, 0.62), 1) : 1 }
    }

    private static func shape(_ panel: TestPanel, _ size: Double = 1) -> Shape {
        let stage = panel.stage(size)
        return Shape(name: "\(panel)", width: stage.width, height: stage.height, compact: stage.compact)
    }

    private var wide: Shape { Self.shape(TestPanels.odin) }
    private var low: Shape { Self.shape(TestPanel(name: "20:9 low", widthPx: 2400, heightPx: 1080, dpi: 400)) } // 2233 x 1005
    private var thor: Shape { Self.shape(TestPanels.thor) } // the AYN Thor's lower screen
    private var tall: Shape { Self.shape(TestPanels.sixteenTen) }
    private var big: Shape { Self.shape(TestPanel(name: "4:3 large", widthPx: 1600, heightPx: 1200, dpi: 320)) } // 1860 x 1395

    /// The labels at 26 px (Change name, Create profile) and the note on one line at 26 px.
    private struct Words { let change: Double, create: Double, note: Double }

    private let words: [String: Words] = [
        "en": Words(change: 162.9, create: 163.8, note: 483.9),
        "cs": Words(change: 165.0, create: 167.1, note: 442.9),
        "de": Words(change: 158.8, create: 170.3, note: 603.3),
    ]

    private func parts(_ shape: Shape, _ lang: String = "en") -> F.Parts {
        let w = words[lang]!
        let cs = shape.compactScale
        let title = (shape.compact ? 48.0 : 64) * 1.24
        let noteMax = shape.compact ? min(1000, shape.width - 144) : 1000
        let noteLines = (w.note / noteMax).rounded(.up)
        let heading = title + (shape.compact ? 10 : 14) + noteLines * 26 * 1.4
        let side = 144 * cs
        let avatar = side + CircleRowLayout.labelGap(side) + 26 * 1.2
        let buttonGap = shape.compact ? Compact.buttonGap : 24
        let change = 94 + 32 + w.change
        let create = 94 + 32 + w.create
        // The rows of pills breathe: at rest they stand their own gap (the focus air at least)
        let gap = Breathing.rest(buttonGap)
        return F.Parts(heading: heading, title: title, avatar: avatar, name: 84, nameWidth: F.namePill + gap + change, create: FocusSpacing.pillHeight,
                       actions: 84, actionsWidth: F.namePill + 2 * gap + change + create)
    }

    private func stage(_ shape: Shape) -> F.Stage {
        F.Stage(
            compact: shape.compact, compactScale: shape.compactScale, compactRowGap: F.rowGap(144 * shape.compactScale),
            areaToday: ContentArea(stageHeight: shape.height, safeTop: 0, safeBottom: 0, header: .statusBar, footer: .hintBar).height,
            area: ContentArea(stageHeight: shape.height, safeTop: 0, safeBottom: 0, header: .statusBar, footer: .hintBar, reach: reach).height,
            width: shape.width - 2 * Compact.side - 2 * reach)
    }

    private func fit(_ shape: Shape, _ lang: String = "en") -> F.Fit { F.choose(parts(shape, lang), stage(shape)) }

    private func height(_ shape: Shape, _ fit: F.Fit, _ lang: String = "en") -> Double {
        fit.layout == .today ? F.todayHeight(parts(shape, lang), stage(shape))
            : F.height(fit.layout, parts(shape, lang), gap: fit.gap, headGap: fit.headGap, note: fit.note)
    }

    @Test func everyShapeAndSizeFitsWithTheFocusAir() {
        // Owner, 2026-12-15 (prototype `build/focus-air-protos/profile`, C): the air everywhere. Lead's call 2026-12-18 (L12): where no
        // layout fits (the Retroid Mini and the Pocket Micro at 100 / 120 %), the last one scrolls; only then
        for lang in words.keys.sorted() { for panel in TestPanels.all + [TestPanels.threeTwo] { for size in TestPanels.sizes {
            let shape = Self.shape(panel, size)
            let id = "\(lang) \(shape.name) at \(size) (\(shape.width) x \(shape.height))"
            let f = fit(shape, lang)
            let st = stage(shape)
            let p = parts(shape, lang)
            let fits = height(shape, f, lang) <= st.area + 0.01
            #expect(fits != f.scrolls, "\(id) fits or scrolls (\(f.layout), note \(f.note)): \(height(shape, f, lang)) in \(st.area)")
            if f.scrolls {
                let any = [F.Layout.row, .rowLine].filter { F.fitsAcross($0, p, st) }
                    .contains { l in [true, false].contains { F.height(l, p, gap: f.gap, headGap: f.headGap, note: $0) <= st.area + 0.01 } }
                #expect(!any && F.todayHeight(p, st) > st.areaToday, "\(id) scrolls although a layout fits")
            }
            #expect(F.fitsAcross(f.layout, p, st), "\(id) across (\(f.layout))")
            if f.layout == .today { continue }
            // The pills' gaps keep the focus air, and above the avatars a focused avatar's reach and the air from the note
            #expect(FocusSpacing.pill.air(FocusSpacing.pillHeight, gap: f.gap) >= FocusSpacing.air - 0.001, "\(id) gap \(f.gap)")
            let side = 144 * shape.compactScale
            #expect(f.headGap - CircleRowLayout.reach(side) >= FocusSpacing.air - 0.001, "\(id) head \(f.headGap)")
            #expect((F.namePillMin...F.namePill).contains(f.pill), "\(id) pill \(f.pill)")
        } } }
        for lang in words.keys.sorted() { for panel in TestPanels.neverScroll { #expect(!fit(Self.shape(panel), lang).scrolls, "\(lang) \(panel) never scrolls") } }
        #expect(fit(Self.shape(TestPanels.micro)).scrolls)
        // At the Automatic size the one row with its note and the full name pill
        for lang in words.keys.sorted() { for panel in [TestPanels.thor, TestPanels.square, TestPanels.odin, TestPanels.fourThree] {
            let f = fit(Self.shape(panel), lang)
            #expect(f.layout == .row, "\(lang) \(panel)")
            #expect(f.note, "\(lang) \(panel) note")
            #expect(f.pill == F.namePill, "\(lang) \(panel) pill")
        } }
    }

    @Test func todaysTwoRowsStayWhereTheyFit() {
        #expect(fit(big).layout == .today, "4:3 large")
        // 16:10 lost the room for them to the zoomed bars: the one row
        #expect(fit(tall).layout == .row, "16:10")
        // 16:9 never: its two rows need more than the area
        #expect(F.todayHeight(parts(wide), stage(wide)) > stage(wide).areaToday)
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
        let p = parts(thor)
        var s = stage(thor)
        s.area = 400
        #expect(!F.fitsAcross(.rowLine, p, s))
        let f = F.choose(p, s)
        #expect(f.layout == .row)
        #expect(!f.note)
    }

    @Test func aWideStageTooLowForTheRowPutsThePillsOnOneLineBeforeDroppingTheNote() {
        let p = parts(low)
        var tight = stage(low)
        tight.area = F.height(.row, p, gap: F.gap(tight), headGap: F.headGap(tight)) - 1
        let f = F.choose(p, tight)
        #expect(f.layout == .rowLine)
        #expect(f.note)
    }
}
