import CoreGraphics
import SwiftUI
import Testing
@testable import DelosUI

/// The start screen's L10 chain (Android StartFitTest; owner, 2026-12-15, prototype `build/audit-protos/start`, variant B): today's
/// column where it fits, else the labels beside 176 px circles, then 144 px ones with floor gaps, then the notice beside the pill, and
/// a scrolling column only as the last resort. Both sides' parts are combined, so one layout serves the PC and the PlayStation side
/// (#179). The parts are modelled from the bundled Figtree's advance widths (fontTools, em per word; a space is .247 em, SemiBold
/// .242) and the line heights the screen draws with: Figtree 1.2 em, the notice and the note 1.4 em, Unbounded 1.24 em, in stage px; the
/// interface size changes the stage. Besides Android's shapes, every iPhone in landscape (with its physical size) and Apple TV (Fable's
/// audit: the start screen overflowed there).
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

    /// The audit's shapes (Android's StagePlanner): 16:9, 3:2 (1634 × 1089), 16:10, 20:9, 4:3 at 369 dpi, 1:1 and Thor's lower screen
    /// (compact).
    private let android: [(String, TestPanel)] = [
        ("16:9", TestPanel(name: "16:9", widthPx: 1920, heightPx: 1080, dpi: 320)), ("3:2", TestPanel(name: "3:2", widthPx: 2160, heightPx: 1440, dpi: 492)),
        ("16:10", TestPanel(name: "16:10", widthPx: 1920, heightPx: 1200, dpi: 320)), ("20:9", TestPanel(name: "20:9", widthPx: 2400, heightPx: 1080, dpi: 360)),
        ("4:3", TestPanels.fourThree), ("1:1", TestPanels.square), ("thor", TestPanels.thor),
    ]

    /// Every iPhone in landscape (points, with the sensor housing's side insets and the home indicator) and Apple TV (its
    /// title-safe area and 24 pt smallest text).
    private func apple(_ s: Double) -> [(String, Stage)] {
        // Their model identifiers give the panel's ppi (PanelSize)
        let models = ["iPhone 16 Pro Max": "iPhone17,2", "iPhone 16 Pro": "iPhone17,1", "iPhone 16 Plus": "iPhone17,4", "iPhone 16": "iPhone17,3",
                      "iPhone 13 mini": "iPhone14,4", "iPhone SE": "iPhone14,6"]
        let mm = { (name: String) in PanelSize.mmPerPoint(.phone, model: models[name]!, pixelsPerPoint: name == "iPhone SE" ? 2 : 3) }
        let phones: [(String, Double, Double, Double, Double)] = [
            ("iPhone 16 Pro Max", 956, 440, 62, 21), ("iPhone 16 Pro", 874, 402, 62, 21), ("iPhone 16 Plus", 932, 430, 59, 21),
            ("iPhone 16", 852, 393, 59, 21), ("iPhone 13 mini", 812, 375, 50, 21), ("iPhone SE", 667, 375, 0, 0),
        ]
        return phones.map { name, w, h, side, bottom in
            (name, Stage(size: CGSize(width: w, height: h), safeArea: EdgeInsets(top: 0, leading: side, bottom: bottom, trailing: side),
                         sizing: StageSizing(mmPerPoint: mm(name), size: s), minimumText: 0))
        } + [("Apple TV", Stage(size: CGSize(width: 1920, height: 1080), safeArea: Stage.tvTitleSafeArea, sizing: StageSizing(size: s),
                                minimumText: Stage.tvMinimumText))]
    }

    private let sizes = TestPanels.sizes

    private func shapes(_ s: Double) -> [(String, Stage)] { android.map { ($0.0, $0.1.stage(s)) } + apple(s) }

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
        // Beside its circle a label is 28 px and its status 22 (CircleItemText)
        let beside = items.map { l, m, dot in
            Double(min(2, lines(l, t(28), 300, semi: true))) * t(28) * 1.2 + 8 + Double(min(2, lines(m, t(22), 300 - (dot ? 20 : 0)))) * t(22) * 1.2
        }.max()!
        // The notice is 20 px (StartNotice)
        let noticeLine = t(20) * 1.4
        let notice = Double(max(lines(w["pcNotice"]!, t(20), min(1200, width)), lines(w["psNotice"]!, t(20), min(1200, width)))) * noticeLine
        let pillWords = { (p: [Double]) in p.reduce(0, +) + 0.242 * Double(p.count - 1) }
        let pill = max(pillWords(w["pcPill"]![0]), pillWords(w["psPill"]![0]))
        let noticeWidth = StartFit.noticeWidth(width, pill: 80 + t(32) + 14 + pill * t(26))
        let noticeBeside = Double(max(lines(w["pcNotice"]!, t(20), noticeWidth), lines(w["psNotice"]!, t(20), noticeWidth))) * noticeLine
        let area = SettingsLayout.area(stage).height
        return (StartFit.Parts(heading: heading, status: status, below: below, beside: beside, notice: notice, noticeBeside: noticeBeside),
                StartFit.Stage(compact: compact, compactScale: stage.compactScale, area: area, width: stage.width))
    }

    @Test func aTabletGrowsTheCirclesAndHoldsTheCardOfTheFocusedPc() {
        // The prototype's 11 in iPad Pro at 120 % and at 145 % of the Odin's size (build/tablet-proto, Start B) and the 13 in and
        // 11 in iPads as they are, in every language
        let stages = TestPanels.tablets.map { ("\($0.width) × \($0.height)", TestPanels.tabletStage($0.width, $0.height)) }
            + TestPanels.appleTablets.map { ($0.name, $0.stage()) }
        for (name, stage) in stages {
            for lang in words.keys {
                let (p, st) = parts(lang, stage)
                let fit = StartFit.choose(p, st)
                let id = "\(lang) \(name)"
                #expect(fit.layout == .tablet, "\(id)")
                #expect(!fit.beside, "\(id)")
                #expect(abs(CircleRowLayout.bigCircle * RoomShare.of(stageWidth: st.width, areaHeight: st.area, cap: RoomShare.coverCap) - fit.side) < 0.01)
                #expect(fit.side > CircleRowLayout.bigCircle, "\(id)")
                // The whole column (the card and the notice included) stands in the content area, its gaps never under their floor
                #expect(fit.height <= StartFit.region(st) + 0.5, "\(id): \(fit.height) of \(st.area)")
                #expect(fit.noticeGap >= StartFit.floor && fit.cardCover >= StartFit.cardCoverLeast, "\(id)")
            }
        }
        // The roomier stage keeps the full gaps and covers, the notice under the pill
        let (p, st) = parts("en", TestPanels.tabletStage(2405, 1680))
        let roomy = StartFit.choose(p, st)
        #expect(roomy.noticeGap == StartFit.tabletGap && roomy.cardCover == StartFit.cardCoverHeight && !roomy.noticeBeside)
        // A 16:10 11 in tablet at 145 % (2052 × 1283): the gaps and covers at their floor and the notice beside the pill
        let (lowParts, low) = parts("en", TestPanels.tabletStage(2052, 1283))
        let lowFit = StartFit.choose(lowParts, low)
        #expect(lowFit.layout == .tablet && lowFit.noticeBeside && !lowFit.beside)
        #expect(lowFit.cardCover == StartFit.cardCoverLeast)
        #expect(lowFit.height <= StartFit.region(low) + 0.5, "\(lowFit.height) of \(low.area)")
        // Never on the Odin, a phone or Thor (TestPanels.notTablet), the iPad mini or an iPhone
        for (panel, sizes) in TestPanels.notTablet {
            for size in sizes {
                for lang in words.keys {
                    let (pp, s) = parts(lang, panel.stage(size))
                    #expect(StartFit.choose(pp, s).layout != .tablet, "\(lang) \(panel) \(size)")
                }
            }
        }
        for panel in TestPanels.appleNotTablets {
            for size in [1.0, 1.2] {
                let (pp, s) = parts("en", panel.stage(size))
                #expect(StartFit.choose(pp, s).layout != .tablet, "\(panel) \(size)")
            }
        }
    }

    private func choose(_ lang: String, _ stage: Stage) -> StartFit.Fit {
        let (p, st) = parts(lang, stage)
        return StartFit.choose(p, st)
    }

    @Test func englishAndCzechSixteenByNineAtFullSizeKeepTodaysColumn() {
        // 16:9 at 100 % stays the screen it is (the user's rule 7); with the zoomed bars its gaps give way toward the floor
        for lang in ["en", "cs"] { #expect(choose(lang, shape("16:9", 1)).layout == .today, "\(lang)") }
    }

    @Test func theLargestSizeOnFullSizeStagesPutsTheLabelsBesideTheCircles() {
        // Fable's audit P1 #1: 16:9 and 3:2 with larger text overflowed by 56–99 px; the labels beside the circles fit them in every
        // language (with the zoomed bars and the larger texts a later beside step on 16:9)
        for name in ["16:9", "3:2", "20:9"] {
            for lang in words.keys {
                let fit = choose(lang, shape(name, 1.2))
                #expect(fit.beside && fit.layout != .scroll, "\(lang) \(name) \(fit.layout)")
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
                    // Today's column with its gaps as tightened by the chain (StartFit.todayGap)
                    case .today: #expect(StartFit.todayFits(p, st, base: fit.todayGap), "\(lang) \(name) \(s)")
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
            for (name, stage) in android.map({ ($0.0, $0.1.stage(s)) }) {
                for lang in words.keys where choose(lang, stage).layout == .scroll {
                    #expect(["thor", "1:1"].contains(name) && s >= 1.2, "\(lang) \(name) \(s)")
                }
            }
        }
        for lang in words.keys {
            for name in ["4:3", "1:1", "thor"] { #expect(choose(lang, shape(name, 1)).layout != .scroll, "\(lang) \(name)") }
        }
    }

    /// Fable's audit: today's column overflowed on every iPhone in landscape and on Apple TV. Every size there takes a layout that
    /// stands inside its content area, or Android's last resort (StartFit.kt, L12): the column scrolls only where even
    /// ``StartFit/Layout/besideNotice`` with its circles at ``StartFit/minCircle`` is taller than the region. With the physical stage
    /// an iPhone in landscape is a compact stage of about 1320–2010 × 740–925 px that keeps 300–450 px for the column (the sensor
    /// housing, the home indicator, the zoomed bars and the PC | PlayStation switch take the rest), lower than any of Android's
    /// shapes: the same chain scrolls there at every size, as it would on an Android phone of that stage. Apple TV is a standard
    /// stage up to 100 %; at 120 % it is the Odin's compact 1600 × 900 (Android: a larger interface makes the Odin's stage compact).
    @Test func everyIPhoneInLandscapeAndAppleTVFitTheirArea() {
        for s in sizes {
            for (name, stage) in apple(s) {
                // An iPhone in landscape is lower than 960 stage px from the Automatic size up and so compact (owner, 2026-12-18)
                if name.hasPrefix("iPhone") { if s >= 1 { #expect(stage.compact, "\(name)") } } else { #expect(stage.compact == (s > 1), "\(name) \(s)") }
                for lang in words.keys {
                    let (p, st) = parts(lang, stage)
                    let fit = StartFit.choose(p, st)
                    switch fit.layout {
                    case .today: #expect(StartFit.todayFits(p, st, base: fit.todayGap), "\(lang) \(name) \(s)")
                    case .scroll:
                        // Smaller circles before scrolling (L12), and only on a compact stage
                        #expect(st.compact, "\(lang) \(name) \(s)")
                        #expect(StartFit.fit(.besideNotice, p, st, side: StartFit.minCircle).height > StartFit.region(st), "\(lang) \(name) \(s)")
                    default: #expect(fit.height <= StartFit.region(st) + 0.5, "\(lang) \(name) \(s): \(fit.height) of \(st.area)")
                    }
                }
            }
        }
        // Apple TV at 100 % keeps a layout without scrolling
        let tv = apple(1).first { $0.0 == "Apple TV" }!.1
        for lang in words.keys {
            let (p, st) = parts(lang, tv)
            #expect(StartFit.choose(p, st).layout != .scroll, "\(lang)")
        }
    }

    /// The width of a label (28 px) and its status line (22) beside their circle (one line each, the column at most
    /// ``CircleRowLayout/besideText``).
    private func besideText(_ label: [[Double]], _ meta: [[Double]], _ dot: Bool) -> Double {
        func width(_ words: [Double], _ size: Double, _ space: Double) -> Double { (words.reduce(0, +) + space * Double(words.count - 1)) * size }
        let l = label.map { width($0, 28, 0.242) }.max()!
        let m = meta.map { width($0, 22, 0.247) }.max()! + (dot ? 20 : 0)
        return min(CircleRowLayout.besideText, max(l, m))
    }

    @Test func theLogoRowLinesUpWithTheStatusBar() {
        // Odin, 2026-12-15: the row lines up with the DELOS logo, above all while focused; the focused circle's ring reaches out to the
        // logo's left edge and, at the end, the last item's label ends at the clock's right edge
        let pcs: [(Double, String)] = [(names[0], "online"), (names[1], "asleep"), (3.773, "online"), (6.798, "asleep")]
        var checked = 0
        for name in ["16:9", "3:2", "20:9", "thor", "1:1"] {
            for s in sizes {
                for count in [2, 4] {
                    for lang in words.keys {
                        let id = "\(lang) \(name) \(s) \(count) PCs"
                        let st = shape(name, s)
                        let fit = choose(lang, st)
                        if !fit.beside { continue }
                        checked += 1
                        let w = words[lang]!
                        let texts = pcs.prefix(count).map { besideText([[$0.0]], w[$0.1]!, $0.1 == "online") }
                            + [besideText(w["pairNew"]!, w["pairMeta"]!, false)]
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
                        // The status bar: its content 72 px from the edges, zoomed by BarZoom
                        let logo = 72 * BarZoom.defaultFactor + st.safe.leading
                        let clock = width - 72 * BarZoom.defaultFactor - st.safe.trailing
                        let start = CircleRowLayout.logoStart(safeLeft: st.safe.leading, side: fit.side)
                        let end = CircleRowLayout.clockEnd(safeRight: st.safe.trailing, overhang: CircleRowLayout.labelSlide)
                        let content = itemSizes.reduce(0, +) + gap * Double(itemSizes.count - 1)
                        // LogoRow: centred while it fits with the start's room at both ends
                        if content + 2 * start <= width {
                            let left = (width - content) / 2
                            #expect(left - reach >= logo - 0.5, "\(id): ring at \(left - reach)")
                            #expect(left + content + slide <= clock + 0.5, "\(id): the last label, focused")
                            continue
                        }
                        // Scrolling: each step glides the focused circle to the anchor, as far as the row's ends allow
                        let maxScroll = max(0, start + content + end - width)
                        let fade = CircleRowLayout.logoStartFade(safeLeft: st.safe.leading)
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
        #expect(checked > 0, "beside rows checked: \(checked)")
    }

    /// Owner, 2026-12-18: the Odin keeps its labels under the circles with the larger bars; today's column tightens its gaps toward
    /// the 32 px floor before a variant (Android StartFit.todayGap), its notice's room following the gap.
    @Test func todaysColumnTightensItsGapsBeforeAVariant() {
        for lang in ["en", "cs"] {
            let (p, st) = parts(lang, shape("16:9", 1))
            let fit = StartFit.choose(p, st)
            #expect(fit.layout == .today, "\(lang)")
            #expect(fit.todayGap >= StartFit.floor && fit.todayGap <= StartFit.gap, "\(lang) gap \(fit.todayGap)")
            #expect(StartFit.todayFits(p, st, base: fit.todayGap), "\(lang)")
            if fit.todayGap < StartFit.gap {
                #expect(!StartFit.todayFits(p, st, base: fit.todayGap + 1), "\(lang): the largest whole gap that fits")
                #expect(fit.noticeGap == fit.todayGap && fit.noticeRoom == fit.todayGap + p.notice, "\(lang)")
            }
        }
    }

    /// L12: before the column scrolls, besideNotice's circles get smaller, down to ``StartFit/minCircle`` (96 px).
    @Test func theCirclesGetSmallerBeforeTheColumnScrolls() {
        #expect(abs(StartFit.minCircle - 96) < 0.001)
        // A label column lower than the circle: a smaller circle makes the block lower
        let p = StartFit.Parts(heading: 120, status: 0, below: 90, beside: 60, notice: 56, noticeBeside: 56)
        let st = StartFit.Stage(compact: true, compactScale: 0.9, area: 2000)
        var low = st
        let full = StartFit.fit(.besideNotice, p, st).height
        let least = StartFit.fit(.besideNotice, p, st, side: StartFit.minCircle).height
        #expect(least < full)
        low.area = (full + least) / 2
        let fit = StartFit.choose(p, low)
        #expect(fit.layout == .besideNotice)
        #expect(fit.side < StartFit.side(.besideNotice, low) && fit.side >= StartFit.minCircle, "side \(fit.side)")
        #expect(fit.height <= StartFit.region(low) + 0.5)
        low.area = 100
        #expect(StartFit.choose(p, low).layout == .scroll)
    }

    @Test func theStepsShrinkTheCircleAndTheGapsInOrder() {
        // Each step is lower than the one before, so the chain only moves on when it must
        let (p, st) = parts("cs", shape("thor", 1.2))
        let heights = [StartFit.Layout.beside, .besideSmall].map { StartFit.fit($0, p, st).height }
        #expect(heights[1] < heights[0])
        #expect(abs(StartFit.fit(.besideNotice, p, st).side - StartFit.smallCircle * st.compactScale) < 0.001)
    }
}

