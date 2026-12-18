import CoreGraphics
import SwiftUI
import Testing
@testable import DelosUI

/// The start screen's L10 chain (Android StartFitTest; owner, 2026-12-15, prototype `build/audit-protos/start`, variant B): today's
/// column where it fits, else the labels beside 176 px circles, then 144 px ones with floor gaps, then the notice beside the pill, and
/// a scrolling column only as the last resort. Both sides' parts are combined, so one layout serves the PC and the PlayStation side
/// (#179). The parts are modelled from the bundled Figtree's advance widths (fontTools, em per word; a space is .247 em, SemiBold
/// .242) and the line heights the screen draws with: Figtree 1.2 em, the notice and the note 1.4 em, Unbounded 1.24 em. Besides
/// Android's shapes, every iPhone in landscape and Apple TV (Fable's audit: the start screen overflowed there).
@Suite struct StartFitTests {
    /// Every text of both sides per language: words in em, one array per paragraph.
    private let words: [String: [String: [[Double]]]] = [
    "en": [
            "pcSub": [[3.451, 1.482, 1.3, 0.958, 1.847, 1.346]],
            "psSub": [[3.451, 1.482, 5.085, 0.958, 1.847, 1.346]],
            "online": [[2.89, 0.254, 3.269]],
            "asleep": [[3.046, 0.254, 2.791, 1.149]],
            "pairNew": [[1.731, 0.524, 1.93, 1.317]],
            "pairMeta": [[4.474, 2.868, 0.918, 4.09]],
            "pcPill": [[1.317, 3.678]],
            "pcNotice": [[3.19, 0.698, 0.51, 2.025, 5.721, 1.692, 1.287, 4.466, 2.96, 2.138, 2.002, 1.526, 1.974, 1.138, 4.747], [2.663, 1.664, 1.287, 3.224, 1.952, 3.488]],
            "psPair": [[1.884, 3.523]],
            "psPairMeta": [[1.768, 0.254, 3.527, 1.835]],
            "psMeta": [[2.791, 0.254, 1.768]],
            "psPill": [[5.224, 3.678]],
            "psNotice": [[4.318, 5.075, 1.9, 1.732, 3.952, 1.952, 0.918, 4.206, 1.112, 2.278, 4.818, 6.631, 5.745, 0.698, 0.51, 4.563, 4.542, 0.918, 4.542, 0.949, 2.278, 4.818, 6.423, 1.578]],
            "status": [[3.573, 1.847, 1.318, 0.254, 4.071, 1.832, 0.61, 1.138, 0.79, 5.085, 3.611]]],
        "cs": [
            "pcSub": [[2.689, 1.526, 1.068, 3.145, 2.656, 1.991]],
            "psSub": [[2.689, 5.311, 1.068, 3.145, 2.656, 1.991]],
            "online": [[2.89, 0.254, 3.621]],
            "asleep": [[1.437, 0.254, 3.471, 1.012]],
            "pairNew": [[4.13, 2.24, 1.317]],
            "pairMeta": [[4.474, 2.868, 2.27, 4.09]],
            "pcPill": [[4.588, 1.317]],
            "pcNotice": [[3.19, 0.815, 4.385, 0.51, 3.975, 3.635, 1.509, 5.488, 1.442, 0.491, 2.583, 1.526, 4.658, 1.068, 5.305], [2.157, 1.037, 2.691, 0.466, 3.321, 3.488]],
            "psPair": [[2.716, 3.211]],
            "psPairMeta": [[1.768, 0.254, 3.527, 1.835]],
            "psMeta": [[4.799, 0.254, 1.768]],
            "psPill": [[4.588, 5.224]],
            "psNotice": [[4.793, 4.432, 3.843, 2.11, 3.52, 1.012, 5.158, 2.278, 4.818, 6.423, 1.3, 0.501, 1.894, 4.636, 5.728, 0.815, 5.562, 4.152, 3.404, 2.27, 4.152, 3.404, 5.158, 2.278, 4.818, 6.423, 1.578]],
            "status": [[1.599, 1.941, 3.534, 3.64, 0.254, 4.2, 3.62, 0.501, 0.52, 4.494, 5.085]]],
        "de": [
            "pcSub": [[2.793, 1.69, 1.526, 1.437, 1.983, 1.144, 3.159, 2.508]],
            "psSub": [[2.793, 1.364, 5.311, 1.437, 1.47, 1.144, 3.159, 2.508]],
            "online": [[2.89, 0.254, 4.08]],
            "asleep": [[1.122, 5.835, 0.254, 1.94, 3.867]],
            "pairNew": [[3.004, 1.317, 3.643]],
            "pairMeta": [[4.474, 2.868, 2.05, 4.09]],
            "pcPill": [[7.853]],
            "pcNotice": [[3.19, 1.076, 1.882, 2.031, 8.341, 1.9, 4.341, 1.658, 3.307, 1.658, 3.319, 1.526, 4.602, 1.437, 4.747], [3.013, 2.028, 1.144, 1.461, 3.19, 3.197]],
            "psPair": [[3.623, 5.083]],
            "psPairMeta": [[1.768, 0.254, 3.527, 1.835]],
            "psMeta": [[4.697, 0.254, 1.768]],
            "psPill": [[11.76]],
            "psNotice": [[4.634, 7.739, 2.483, 1.461, 2.278, 4.818, 6.423, 4.796, 1.702, 2.267, 1.658, 2.278, 4.818, 6.423, 5.235, 5.728, 1.076, 1.882, 5.932, 2.725, 2.05, 2.725, 1.658, 2.278, 4.818, 6.423, 1.578]],
            "status": [[3.307, 2.028, 1.562, 3.573, 1.534, 0.254, 4.071, 5.113, 0.79, 1.69, 11.521]]],
        "fr": [
            "pcSub": [[3.255, 0.766, 1.3, 1.362, 2.668, 2.499]],
            "psSub": [[3.255, 0.73, 5.085, 1.362, 3.398, 2.499]],
            "online": [[1.15, 2.143, 0.254, 1.427, 2.948]],
            "asleep": [[1.15, 2.284, 0.254, 1.012, 3.169]],
            "pairNew": [[3.921, 1.128, 3.89, 1.317]],
            "pairMeta": [[4.474, 2.868, 1.138, 4.09]],
            "pcPill": [[4.158, 1.156, 1.317]],
            "pcNotice": [[3.19, 1.39, 1.662, 1.692, 1.922, 0.924, 2.275, 3.029, 2.067, 3.973, 1.598, 1.848, 2.979, 1.516, 1.526, 2.655, 1.362, 4.747], [2.503, 1.132, 2.291, 2.117, 3.19, 0.298]],
            "psPair": [[3.434, 1.679, 3.523]],
            "psPairMeta": [[1.768, 0.254, 3.527, 1.835]],
            "psMeta": [[4.055, 0.254, 1.768]],
            "psPill": [[5.194, 5.224]],
            "psNotice": [[5.11, 7.011, 1.696, 4.063, 1.578, 2.129, 0.79, 3.025, 0.509, 2.278, 4.818, 6.423, 0.79, 4.781, 1.439, 1.74, 0.551, 5.085, 0.551, 1.39, 1.662, 3.381, 3.863, 1.138, 1.662, 3.381, 5.756, 1.132, 2.278, 4.818, 6.423, 1.578]],
            "status": [[1.619, 1.439, 3.534, 4.327, 0.254, 4.465, 0.509, 3.065, 2.12, 5.063, 5.085]]]
    ]

    /// The PC and console names the sides show (SemiBold em): GAMING-PC, STUDIO, PS5-842.
    private let names = [5.838, 3.646, 4.006]

    /// The lines [paragraphs] take at [size] px in [width] px, broken between words; a word wider than the line takes one of its own.
    private func lines(_ paragraphs: [[Double]], _ size: Double, _ width: Double, semi: Bool = false) -> Int {
        let space = semi ? 0.242 : 0.247
        var count = 0
        for words in paragraphs {
            count += 1
            var line = -1.0
            for word in words {
                let next = line < 0 ? word : line + space + word
                if line >= 0 && next * size > width { count += 1; line = word } else { line = next }
            }
        }
        return count
    }

    /// A stage [width] × [height] stage px at the legibility floor (Android's StagePlanner stages).
    private func stage(_ width: Double, _ height: Double, _ scale: Double) -> Stage {
        let k = Stage.minPointsPerPixel
        return Stage(size: CGSize(width: width * k, height: height * k), textScale: scale, minimumText: 0)
    }

    /// Android's shapes (StagePlanner): 16:9, 3:2, 16:10, 20:9, 4:3 at 369 dpi, 1:1 and Thor's lower screen (compact).
    private let android: [(String, Double, Double)] = [
        ("16:9", 1920, 1080), ("3:2", 1634, 1089), ("16:10", 1920, 1200), ("20:9", 2400, 1080), ("4:3", 1452, 1089),
        ("1:1", 1050.6, 1050.6), ("thor", 1098.6, 956.8),
    ]

    /// Every iPhone in landscape (points, with the sensor housing's side insets and the home indicator) and Apple TV (its
    /// title-safe area and 24 pt smallest text).
    private func apple(_ s: Double) -> [(String, Stage)] {
        let phones: [(String, Double, Double, Double, Double)] = [
            ("iPhone 16 Pro Max", 956, 440, 62, 21), ("iPhone 16 Pro", 874, 402, 62, 21), ("iPhone 16 Plus", 932, 430, 59, 21),
            ("iPhone 16", 852, 393, 59, 21), ("iPhone 13 mini", 812, 375, 50, 21), ("iPhone SE", 667, 375, 0, 0),
        ]
        return phones.map { name, w, h, side, bottom in
            (name, Stage(size: CGSize(width: w, height: h), safeArea: EdgeInsets(top: 0, leading: side, bottom: bottom, trailing: side),
                         textScale: s, minimumText: 0))
        } + [("Apple TV", Stage(size: CGSize(width: 1920, height: 1080), safeArea: Stage.tvTitleSafeArea, textScale: s,
                                minimumText: Stage.tvMinimumText))]
    }

    private let sizes = [1.0, 1.2, 1.3]

    private func shapes(_ s: Double) -> [(String, Stage)] { android.map { ($0.0, stage($0.1, $0.2, s)) } + apple(s) }

    private func shape(_ name: String, _ s: Double) -> Stage { shapes(s).first { $0.0 == name }!.1 }

    /// Both sides' parts on [stage] in [lang], as StartColumn measures them (the taller side's each).
    private func parts(_ lang: String, _ stage: Stage) -> (StartFit.Parts, StartFit.Stage) {
        let w = words[lang]!
        let t = { stage.textStagePx($0) }
        let compact = stage.compact
        let width = stage.width - 144 - stage.safe.leading - stage.safe.trailing - (compact ? 96 : 0)
        let subWidth = compact ? min(1000, stage.width - 144) : 1000
        let heading = t(compact ? 42 : 44) * 1.24 + (compact ? 10 : 14)
            + Double(max(lines(w["pcSub"]!, t(26), subWidth), lines(w["psSub"]!, t(26), subWidth))) * t(26) * 1.4
        let status = Double(lines(w["status"]!, t(20), stage.width - 144 - 26)) * t(20) * 1.4
        // label, meta, whether the meta has the online dot (12 px and 8 apart)
        let items: [([[Double]], [[Double]], Bool)] = [
            ([[names[0]]], w["online"]!, true), ([[names[1]]], w["asleep"]!, false), (w["pairNew"]!, w["pairMeta"]!, false),
            ([[names[2]]], w["psMeta"]!, false), (w["psPair"]!, w["psPairMeta"]!, false),
        ]
        let label = t(26) * 1.2
        let meta = t(20) * 1.2
        let below = items.map { l, _, _ in
            compact ? label + 8 + 2 * meta : Double(min(2, lines(l, t(26), 220, semi: true))) * label + 8 + 2 * meta
        }.max()!
        let beside = items.map { l, m, dot in
            Double(min(2, lines(l, t(26), 300, semi: true))) * label + 8 + Double(min(2, lines(m, t(20), 300 - (dot ? 20 : 0)))) * meta
        }.max()!
        let noticeLine = t(18) * 1.4
        let notice = Double(max(lines(w["pcNotice"]!, t(18), min(1200, width)), lines(w["psNotice"]!, t(18), min(1200, width)))) * noticeLine
        let pillWords = { (p: [Double]) in p.reduce(0, +) + 0.242 * Double(p.count - 1) }
        let pill = max(pillWords(w["pcPill"]![0]), pillWords(w["psPill"]![0]))
        let noticeWidth = StartFit.noticeWidth(width, pill: 80 + t(32) + 14 + pill * t(26))
        let noticeBeside = Double(max(lines(w["pcNotice"]!, t(18), noticeWidth), lines(w["psNotice"]!, t(18), noticeWidth))) * noticeLine
        let area = SettingsLayout.area(stage).height
        let inset = compact ? StartBlock.compactInset(stage) : 0
        return (StartFit.Parts(heading: heading, status: status, below: below, beside: beside, notice: notice, noticeBeside: noticeBeside),
                StartFit.Stage(compact: compact, compactScale: stage.compactScale, area: area, inset: inset))
    }

    private func choose(_ lang: String, _ stage: Stage) -> StartFit.Fit {
        let (p, st) = parts(lang, stage)
        return StartFit.choose(p, st)
    }

    @Test func englishAndCzechSixteenByNineAtFullSizeKeepTodaysColumn() {
        // 16:9 at 100 % stays the screen it is (the user's rule 7)
        for lang in ["en", "cs"] { #expect(choose(lang, shape("16:9", 1)).layout == .today, "\(lang)") }
    }

    @Test func theOwnersSizesOnFullSizeStagesPutTheLabelsBesideTheCircles() {
        // Fable's audit P1 #1: 16:9 and 3:2 at 120 / 130 % overflowed by 56–99 px; one step (B1) fits them in every language
        for name in ["16:9", "3:2", "20:9"] {
            for s in [1.2, 1.3] {
                for lang in words.keys {
                    let fit = choose(lang, shape(name, s))
                    #expect(fit.layout == .beside, "\(lang) \(name) \(s)")
                    #expect(abs(fit.side - StartFit.midCircle) < 0.001, "\(lang) \(name) \(s)")
                }
            }
        }
    }

    @Test func aChosenLayoutFitsItsRegion() {
        // Every layout but the last resort stands inside the content area (compact: under the switch), so nothing reaches the bars
        for s in sizes {
            for (name, stage) in shapes(s) {
                for lang in words.keys {
                    let (p, st) = parts(lang, stage)
                    let fit = StartFit.choose(p, st)
                    switch fit.layout {
                    case .today: #expect(StartFit.todayFits(p, st), "\(lang) \(name) \(s)")
                    case .scroll: break
                    default: #expect(fit.height <= StartFit.region(st) + 0.5, "\(lang) \(name) \(s): \(fit.height) of \(StartFit.region(st))")
                    }
                }
            }
        }
    }

    @Test func onlyACompactStageAtALargerSizeScrolls() {
        // The owner accepted the scroll as the last resort on Thor's lower screen at 120–130 % and on 1:1 at 130 %
        for s in sizes {
            for (name, stage) in android.map({ ($0.0, self.stage($0.1, $0.2, s)) }) {
                for lang in words.keys where choose(lang, stage).layout == .scroll {
                    #expect(["thor", "1:1"].contains(name) && s >= 1.2, "\(lang) \(name) \(s)")
                }
            }
        }
        for lang in words.keys {
            for name in ["4:3", "1:1", "thor"] { #expect(choose(lang, shape(name, 1)).layout != .scroll, "\(lang) \(name)") }
        }
    }

    /// Fable's audit: today's column overflowed on every iPhone in landscape and on Apple TV. Every size there now takes a layout
    /// that stands inside its content area. The rule (owner, 2026-12-16): a non-compact iPhone where no layout fits at a larger
    /// interface size (today the 13 mini from 120 %, the iPhone 16 and SE at 130 %: an area of 485 to 534 px) may take the
    /// scrolling last resort, as Android's Thor and 1:1 do: nothing is cut, the column scrolls. At 100 %, on an iPad and on Apple TV
    /// none scrolls.
    @Test func everyIPhoneInLandscapeAndAppleTVFitTheirArea() {
        func scrollAllowed(_ name: String, _ s: Double) -> Bool { name.hasPrefix("iPhone") && s > 1 }
        for s in sizes {
            for (name, stage) in apple(s) {
                // An iPhone in landscape is lower than 960 stage px and so compact (owner, 2026-12-18); an iPad and Apple TV are not
                if !name.hasPrefix("iPhone") { #expect(!stage.compact, "\(name)") }
                for lang in words.keys {
                    let (p, st) = parts(lang, stage)
                    let fit = StartFit.choose(p, st)
                    switch fit.layout {
                    case .today: #expect(StartFit.todayFits(p, st), "\(lang) \(name) \(s)")
                    case .scroll: #expect(scrollAllowed(name, s), "\(lang) \(name) \(s): \(fit.height) of \(st.area)")
                    default: #expect(fit.height <= st.area + 0.5, "\(lang) \(name) \(s): \(fit.height) of \(st.area)")
                    }
                }
            }
        }
        // Today's column no longer fits on any iPhone in landscape: the chain takes over, and at 100 % it never scrolls
        for (name, stage) in apple(1) where name != "Apple TV" {
            for lang in words.keys {
                let (p, st) = parts(lang, stage)
                #expect(!StartFit.todayFits(p, st), "\(lang) \(name)")
                #expect(StartFit.choose(p, st).layout != .scroll, "\(lang) \(name)")
            }
        }
    }

    /// The width of a label and its status line beside their circle (one line each, the column at most ``CircleRowLayout/besideText``).
    private func besideText(_ label: [[Double]], _ meta: [[Double]], _ dot: Bool, _ s: Double) -> Double {
        func width(_ words: [Double], _ size: Double, _ space: Double) -> Double { (words.reduce(0, +) + space * Double(words.count - 1)) * size }
        let l = label.map { width($0, 26 * s, 0.242) }.max()!
        let m = meta.map { width($0, 20 * s, 0.247) }.max()! + (dot ? 20 : 0)
        return min(CircleRowLayout.besideText, max(l, m))
    }

    @Test func theBesideRowLinesUpWithTheStatusBar() {
        // Odin, 2026-12-15: the row lines up with the DELOS logo, above all while focused; the focused circle's ring reaches out to the
        // logo's left edge and, at the end, the last item's label ends at the clock's right edge
        let pcs: [(Double, String)] = [(names[0], "online"), (names[1], "asleep"), (3.773, "online"), (6.798, "asleep")]
        for name in ["16:9", "3:2", "20:9"] {
            for s in [1.2, 1.3] {
                for count in [2, 4] {
                    for lang in words.keys {
                        let id = "\(lang) \(name) \(s) \(count) PCs"
                        let st = shape(name, s)
                        let fit = choose(lang, st)
                        #expect(fit.beside, "\(id)")
                        let w = words[lang]!
                        let texts = pcs.prefix(count).map { besideText([[$0.0]], w[$0.1]!, $0.1 == "online", s) }
                            + [besideText(w["pairNew"]!, w["pairMeta"]!, false, s)]
                        let reach = CircleRowLayout.reach(fit.side)
                        // The focused ring's outer edge: the circle grown to 1.16 and the 5 px band 5 px outside it
                        let ringOuter = (1.16 - 1) * fit.side / 2 + 10
                        #expect(abs(ringOuter - reach) < 0.01, "\(id)")
                        let labelGap = CircleRowLayout.labelGap(fit.side)
                        #expect(abs(ringOuter + 16 - labelGap) < 0.01, "\(id)")
                        // Focused, the label alone slides until it has the focus air from the ring: 24 stage px at every size (L11)
                        let slide = CircleRowLayout.labelSlide
                        #expect(abs(labelGap + slide - ringOuter - 24) < 0.01, "\(id): focused ring to label")
                        let gap = CircleRowLayout.gap
                        #expect(slide + reach + 8 <= gap + 0.01, "\(id): the slid label reaches the next circle's ring")
                        let itemSizes = texts.map { fit.side + labelGap + $0 }
                        let width = st.width
                        let logo = 72 * s + st.safe.leading
                        let clock = width - 72 * s - st.safe.trailing
                        let start = CircleRowLayout.besideStart(s, safeLeft: st.safe.leading, side: fit.side)
                        let end = CircleRowLayout.besideEnd(s, safeRight: st.safe.trailing)
                        let content = itemSizes.reduce(0, +) + gap * Double(itemSizes.count - 1)
                        // BesideRow: centred while it fits with the start's room at both ends
                        if content + 2 * start <= width {
                            let left = (width - content) / 2
                            #expect(left - reach >= logo - 0.5, "\(id): ring at \(left - reach)")
                            #expect(left + content + slide <= clock + 0.5, "\(id): the last label, focused")
                            continue
                        }
                        // Scrolling: each step glides the focused circle to the anchor, as far as the row's ends allow
                        let maxScroll = max(0, start + content + end - width)
                        let fade = CircleRowLayout.besideStartFade(s, safeLeft: st.safe.leading)
                        var x = start
                        for (i, size) in itemSizes.enumerated() {
                            let scroll = min(max(x - start, 0), maxScroll)
                            let ring = x - scroll - reach
                            let label = x - scroll + size + slide
                            if scroll < maxScroll {
                                #expect(abs(logo - ring) < 0.5, "\(id) item \(i): the focused ring at the logo")
                                #expect(label <= width - RowFade.endSolid + 0.5, "\(id) item \(i): label end in the end fade")
                            }
                            #expect(ring >= logo - 0.5, "\(id) item \(i): ring left of the logo")
                            #expect(scroll == 0 || ring >= fade - 0.5, "\(id) item \(i): ring in the start fade")
                            #expect(label <= clock + 0.5, "\(id) item \(i): label end past the clock")
                            x += size + gap
                        }
                        if maxScroll > 0 { #expect(abs(clock - (x - gap - maxScroll + slide)) < 0.5, "\(id)") }
                    }
                }
            }
        }
    }

    @Test func theStepsShrinkTheCircleAndTheGapsInOrder() {
        // Each step is lower than the one before, so the chain only moves on when it must
        let (p, st) = parts("cs", shape("thor", 1.2))
        let heights = [StartFit.Layout.beside, .besideSmall].map { StartFit.fit($0, p, st).height }
        #expect(heights[1] < heights[0])
        #expect(abs(StartFit.fit(.besideNotice, p, st).side - StartFit.smallCircle * st.compactScale) < 0.001)
    }
}
