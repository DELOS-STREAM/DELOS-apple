import Testing
@testable import DelosUI

/// How a hint bar degrades (`HintFitTest` of DELOS for Android: `fitHints`, `fitHintBar`): widths are abstract pixels, a button is
/// 40, a label is 10 per character plus a 12 gap.
@Suite struct HintFitTests {
    private let gap = 28.0
    private typealias D = HintDetail

    private func item(_ button: HintButton, _ label: String, _ short: String? = nil) -> HintFitItem {
        HintFitItem(rank: HintFit.rank(button), bare: 40, short: short.map { 52 + Double($0.count) * 10 },
                    full: 52 + Double(label.count) * 10, group: HintFit.group(button))
    }

    // Artwork, as the shell lays it out: L1, R1, A, X, Y, B
    private var artwork: [HintFitItem] {
        [item(.pad(.leftShoulder), "Previous tab"), item(.pad(.rightShoulder), "Next tab"), item(.pad(.south), "Use image", "Choose"),
         item(.pad(.west), "Search name", "Search"), item(.pad(.north), "Filter"), item(.pad(.east), "Back")]
    }
    private func sum(_ items: [HintFitItem], _ key: KeyPath<HintFitItem, Double>) -> Double { items.reduce(0) { $0 + $1[keyPath: key] } }
    private func fit(_ items: [HintFitItem], _ available: Double) -> [D] { HintFit.fitHints(items, gap: gap, available: available) }
    private func width(_ items: [HintFitItem], _ details: [D]) -> Double {
        zip(items, details).reduce(0) { $0 + $1.0.width($1.1) } + gap * Double(items.count - 1)
    }

    @Test func rankFollowsTheButtons() {
        let buttons: [HintButton] = [.pad(.south), .pad(.east), .pad(.west), .pad(.north), .adjust, .pad(.leftShoulder), .pad(.rightShoulder),
                                     .pad(.menuLeft), .pad(.menuRight)]
        #expect(buttons.map(HintFit.rank) == [0, 1, 2, 2, 2, 3, 3, 4, 4])
    }

    @Test func everythingKeepsItsLabelWhenItFits() {
        let full = sum(artwork, \.full) + gap * 5
        #expect(fit(artwork, full) == Array(repeating: .full, count: 6))
        #expect(fit(artwork, full + 500) == Array(repeating: .full, count: 6))
    }

    @Test func theLeastImportantLabelsGoFirstTheTopOnesStay() {
        let full = sum(artwork, \.full) + gap * 5
        // One pixel short: the tab hints (rank 3) lose their text, together
        #expect(fit(artwork, full - 1) == [.bare, .bare, .full, .full, .full, .full])
        // Without the room of the tab hints' words the next to go are the screen's own actions, Y before X (the later one first)
        let tabs = artwork[0].full - 40 + artwork[1].full - 40
        #expect(fit(artwork, full - tabs) == [.bare, .bare, .full, .full, .full, .full])
        #expect(fit(artwork, full - tabs - 1) == [.bare, .bare, .full, .full, .bare, .full])
        #expect(fit(artwork, full - tabs - (artwork[4].full - 40)) == [.bare, .bare, .full, .full, .bare, .full])
        // X would lose its words next, but its short word ("Search") still fits
        #expect(fit(artwork, full - tabs - (artwork[4].full - 40) - 1) == [.bare, .bare, .full, .short, .bare, .full])
    }

    @Test func theTabHintsAreWordedTogetherOrNotAtAll() {
        let bare = sum(artwork, \.bare) + gap * 5
        let full = sum(artwork, \.full) + gap * 5
        for room in Int(bare)...Int(full) {
            let details = fit(artwork, Double(room))
            #expect(details[0] == details[1])
        }
    }

    @Test func aShorterLabelSavesItsHintWhenTheFullOneDoesNotFit() {
        let items = [item(.pad(.south), "Use image", "Choose"), item(.pad(.east), "Back")]
        let bare = sum(items, \.bare) + gap
        // A's full text needs 102 more than its button, its short one 72; B's word 52. 101 is enough for the short word only
        #expect(fit(items, bare + 101) == [.short, .bare])
        #expect(fit(items, bare + 102) == [.full, .bare])
        #expect(fit(items, bare + 102 + 52) == [.full, .full])
    }

    @Test func aLessImportantLabelIsDroppedBeforeAMoreImportantOneIsShortened() {
        let full = sum(artwork, \.full) + gap * 5
        // "Search name" -> "Search" would save 50, but the tab hints' words (172 and 92) go first, X keeps its full text
        #expect(fit(artwork, full - 50) == [.bare, .bare, .full, .full, .full, .full])
    }

    @Test func theTopRankedHintsKeepTheirLabelsLongest() {
        let bare = sum(artwork, \.bare) + gap * 5
        // Room for the words of A ("Use image") and B ("Back") only
        let room = bare + (artwork[2].full - 40) + (artwork[5].full - 40)
        let details = fit(artwork, room)
        #expect(details == [.bare, .bare, .full, .bare, .bare, .full])
        #expect(width(artwork, details) == room)
    }

    @Test func aHintWithoutRoomForAnyWordIsOnlyItsButton() {
        #expect(fit(artwork, sum(artwork, \.bare) + gap * 5) == Array(repeating: .bare, count: 6))
        // Not even the buttons fit: still buttons, the bar never promises more than it can draw
        #expect(fit(artwork, 10) == Array(repeating: .bare, count: 6))
    }

    @Test func theFullTextOfAnImportantHintBeatsTwoShortOnes() {
        let items = [item(.pad(.south), "Reset to profile value", "Reset"), item(.pad(.west), "Change", "Set"), item(.pad(.east), "Back")]
        let bare = sum(items, \.bare) + gap * 2
        // A's full text costs 232 more than a button; the leftover goes to B (rank 1) before X (rank 2)
        #expect(fit(items, bare + 232 + 52) == [.full, .bare, .full])
        // Short of B's word by one pixel, the rest goes to X, whose short word fits (B stays a button: its word is wider)
        #expect(fit(items, bare + 232 + 51) == [.full, .short, .bare])
    }

    @Test func aShortLabelIsIgnoredWhenItIsNotNarrower() {
        let items = [HintFitItem(rank: 0, bare: 40, short: nil, full: 100)]
        #expect(fit(items, 100) == [.full])
        #expect(fit(items, 99) == [.bare])
    }

    @Test func noHints() {
        #expect(fit([], 0) == [])
    }

    private var home: [HintFitItem] {
        [item(.pad(.south), "Start"), item(.pad(.north), "All games"), item(.pad(.menuLeft), "Menu"), item(.pad(.menuRight), "Options")]
    }
    private var homeFull: Double { sum(home, \.full) + gap * 3 }

    @Test func theNoteStaysWhileEveryHintKeepsALabel() {
        let first = HintFit.fitBar(noteWidths: [300, 200], noteGap: 34, items: home, hintGap: gap, available: homeFull + 300 + 34)
        #expect(first.note == 0)
        #expect(first.details == Array(repeating: .full, count: 4))
        // Too narrow for the long note with the labels, the short one fits
        let second = HintFit.fitBar(noteWidths: [300, 200], noteGap: 34, items: home, hintGap: gap, available: homeFull + 200 + 34)
        #expect(second.note == 1)
        #expect(second.details == Array(repeating: .full, count: 4))
    }

    @Test func theNoteGoesBeforeAHintLosesItsLabel() {
        let fit = HintFit.fitBar(noteWidths: [300, 200], noteGap: 34, items: home, hintGap: gap, available: homeFull + 100)
        #expect(fit.note == nil)
        #expect(fit.details == Array(repeating: .full, count: 4))
    }

    @Test func withoutANoteTheHintsDegradeOnTheirOwn() {
        let fit = HintFit.fitBar(noteWidths: [], noteGap: 34, items: home, hintGap: gap, available: homeFull - 1)
        #expect(fit.note == nil)
        #expect(fit.details == [.full, .full, .full, .bare])
    }

    @Test func aNoteWiderThanTheBarIsNeverKept() {
        #expect(HintFit.fitBar(noteWidths: [300], noteGap: 34, items: [], hintGap: gap, available: 200).note == nil)
    }

    // The benchmark's result slide on a full-size bar: Frame rate, Your device, SDR / HDR, Scroll, a plain Select under the focused
    // button, Skip
    private func keep(_ button: HintButton, _ label: String, _ keep: HintKeep? = nil) -> HintFitItem {
        var it = item(button, label)
        it.keep = keep ?? HintFit.keep(Hint(button: button, label: label))
        return it
    }
    private var bench: [HintFitItem] {
        [keep(.pad(.leftTrigger), "Frame rate"), keep(.pad(.rightShoulder), "Your device"), keep(.pad(.west), "SDR / HDR"),
         keep(.pad(.dpad), "Scroll"), keep(.pad(.south), "Select", .redundant), keep(.pad(.east), "Skip")]
    }
    private var benchFull: Double { sum(bench, \.full) + gap * 5 }
    private func benchFit(_ available: Double) -> HintBarFit {
        HintFit.fitBar(noteWidths: [400], noteGap: 34, items: bench, hintGap: gap, available: available, shortenLabels: false)
    }

    /// The drawn note and hints, in pixels, never wider than the bar.
    private func drawn(_ items: [HintFitItem], _ noteWidths: [Double], _ fit: HintBarFit) -> Double {
        let shown = items.indices.filter { fit.details[$0] != nil }
        let hints = shown.reduce(0) { $0 + items[$1].width(fit.details[$1]!) } + gap * Double(max(shown.count - 1, 0))
        return hints + (fit.note.map { noteWidths[$0] + (shown.isEmpty ? 0 : 34) } ?? 0)
    }

    @Test func theDefaultPriorityFollowsTheButtons() {
        #expect(HintFit.keep(Hint(button: .pad(.south), label: "Start")) == .essential)
        #expect(HintFit.keep(Hint(button: .key(.escape), label: "Back")) == .essential)
        #expect(HintFit.keep(Hint(button: .pad(.dpad), label: "Scroll")) == .scroll)
        #expect(HintFit.keep(Hint(button: .key(.arrows), label: "Scroll")) == .scroll)
        #expect(HintFit.keep(Hint(button: .pad(.north), label: "Filter")) == .secondary)
        #expect(HintFit.keep(Hint(button: .pad(.south), label: "Select", keep: .redundant)) == .redundant)
    }

    @Test func aFullSizeBarThatFitsIsUnchanged() {
        let fit = benchFit(benchFull + 34 + 400)
        #expect(fit.note == 0)
        #expect(fit.details == Array(repeating: .full, count: 6))
    }

    @Test func theNoteGoesBeforeAnyHint() {
        let fit = benchFit(benchFull + 34 + 399)
        #expect(fit.note == nil)
        #expect(fit.details == Array(repeating: .full, count: 6))
        #expect(benchFit(benchFull).details == Array(repeating: .full, count: 6))
    }

    @Test func theHintsAreLeftOutLowestPriorityFirst() {
        // One pixel short: the plain Select goes, then Scroll, then the secondary hints, the least important (R1) first
        #expect(benchFit(benchFull - 1).details == [.full, .full, .full, .full, nil, .full])
        let select = bench[4].full + gap
        #expect(benchFit(benchFull - select).details == [.full, .full, .full, .full, nil, .full])
        #expect(benchFit(benchFull - select - 1).details == [.full, .full, .full, nil, nil, .full])
        let scroll = bench[3].full + gap
        #expect(benchFit(benchFull - select - scroll - 1).details == [.full, nil, .full, nil, nil, .full])
        // Skip (B) is never left out while a secondary hint is left
        #expect(benchFit(bench[5].full).details == [nil, nil, nil, nil, nil, .full])
    }

    @Test func aCompactBarLeavesOutTheRedundantHintBeforeALabelGoes() {
        let fit = HintFit.fitBar(noteWidths: [], noteGap: 34, items: bench, hintGap: gap, available: benchFull - 1)
        #expect(fit.details == [.full, .full, .full, .full, nil, .full])
        // Without Select and Scroll too narrow for every label: the labels go before a secondary hint
        let labels = HintFit.fitBar(noteWidths: [], noteGap: 34, items: bench, hintGap: gap,
                                    available: benchFull - bench[4].full - bench[3].full - 2 * gap - 1).details
        #expect(labels == [.full, .bare, .full, nil, nil, .full])
    }

    @Test func onlyTheEssentialButtonsAreLeftWhenNothingElseFits() {
        let home = [keep(.pad(.south), "Start"), keep(.pad(.north), "All games"), keep(.pad(.menuLeft), "Menu"), keep(.pad(.east), "Back")]
        func bar(_ available: Double, shorten: Bool = true) -> [D?] {
            HintFit.fitBar(noteWidths: [], noteGap: 34, items: home, hintGap: gap, available: available, shortenLabels: shorten).details
        }
        // The buttons alone: 4 × 40 + 3 gaps. One pixel less and the least important secondary hint goes; its room gives A its word back
        #expect(bar(4 * 40 + 3 * gap) == Array(repeating: .bare, count: 4))
        #expect(bar(4 * 40 + 3 * gap - 1) == [.full, .bare, nil, .bare])
        // A full-size bar keeps the labels of A and B until the secondary hints are gone, then drops the labels
        #expect(bar(home[0].full + home[3].full + gap, shorten: false) == [.full, nil, nil, .full])
        #expect(bar(home[0].full + 40 + gap, shorten: false) == [.full, nil, nil, .bare])
        // Not even one button: the least important essential goes too, the bar draws nothing it cannot hold
        #expect(bar(40) == [.bare, nil, nil, nil])
        #expect(bar(39) == [nil, nil, nil, nil])
    }

    @Test func theDrawnBarNeverOverflows() {
        for shorten in [true, false] {
            for room in 0...Int(benchFull + 34 + 500) {
                let fit = HintFit.fitBar(noteWidths: [400, 250], noteGap: 34, items: bench, hintGap: gap, available: Double(room), shortenLabels: shorten)
                #expect(drawn(bench, [400, 250], fit) <= Double(room))
                // Skip stays as long as its button fits
                if room >= 40 { #expect(fit.details[5] != nil) }
            }
        }
    }
}
