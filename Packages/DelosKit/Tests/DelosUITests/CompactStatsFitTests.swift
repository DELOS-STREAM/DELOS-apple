import Testing
@testable import DelosUI

/// The Compact notch's two-line layout on narrow stages (Android CompactStatsFitTest; audit P1 #24, prototype variant B): today's
/// strip wherever its running row keeps 200 px, two lines on narrow stages, the short pin labels only where the long ones do not fit
/// their line. The notch is at fixed stage px, so the interface size never changes the result.
@Suite struct CompactStatsFitTests {
    private struct Lang { let sign: String; let labels: [String]; let short: [String] }

    private let en = Lang(sign: "Stats", labels: ["Drawn", "Ping", "Total latency", "Frame loss"], short: ["FPS", "Ping", "Latency", "Loss"])
    private let cs = Lang(sign: "Statistiky", labels: ["Vykreslené", "Ping", "Celková latence", "Ztráta snímků"], short: ["FPS", "Ping", "Latence", "Ztráty"])
    private let de = Lang(sign: "Statistik", labels: ["Gerendert", "Ping", "Gesamtlatenz", "Bildverlust"], short: ["FPS", "Ping", "Latenz", "Verlust"])

    /// Stage widths: Android's shapes, and Apple's (the iPads, every iPhone in landscape at the legibility floor, Apple TV).
    private let wide: [String: Double] = ["16:9": 1920, "16:10": 1920, "20:9": 2400, "4:3": 1452, "iPad 11": 1920, "iPhone 16": 1981]
    private let narrow: [String: Double] = ["1:1": 1051, "thor": 1099, "micro": 1082, "retroid mini": 1108]

    private func fit(_ stage: Double, _ lang: Lang, safe: Double = 0) -> CompactStatsFit {
        CompactStatsFit.fit(notchWidth: stage - 2 * StreamMenuLayout.statsEdgeInset - safe, sign: lang.sign, labels: lang.labels, short: lang.short)
    }

    @Test func wideStagesKeepTodaysStripInEveryLanguage() {
        for (name, w) in wide {
            for lang in [en, cs, de] {
                let f = fit(w, lang)
                #expect(f == .strip, "\(name) \(lang.sign)")
                #expect(f.height == StreamMenuLayout.statsCompactHeight)
            }
        }
    }

    @Test func narrowHandheldsGetTwoLines() {
        for (name, w) in narrow {
            for lang in [en, cs, de] {
                let f = fit(w, lang)
                #expect(f.twoLines, "\(name) \(lang.sign)")
                #expect(f.height == StreamMenuLayout.statsCompactTwoLineHeight)
                #expect(f.radius == StreamMenuLayout.statsCompactTwoLineRadius)
            }
        }
    }

    @Test func czechAndGermanPinsTakeShortLabelsOnEveryNarrowHandheld() {
        for (name, w) in narrow { for lang in [cs, de] { #expect(fit(w, lang).shortPins, "\(name) \(lang.sign)") } }
    }

    @Test func englishKeepsItsLongLabelsWhereTheyFit() {
        #expect(!fit(1099, en).shortPins)
        #expect(!fit(1082, en).shortPins)
        #expect(!fit(1108, en).shortPins)
        #expect(fit(1051, en).shortPins, "1:1 is 10 px short")
    }

    @Test func aSideCutoutNarrowsTheNotch() {
        #expect(!fit(1452, cs).twoLines)
        #expect(fit(1452, cs, safe: 80).twoLines)
    }
}
