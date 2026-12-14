import Testing
@testable import DelosUI

struct HintFitTests {
    private let gap = 28.0
    private var bench: [HintFitItem] {
        [(2, "Frame rate", HintKeep.secondary), (3, "Your device", .secondary),
         (2, "SDR / HDR", .secondary), (2, "Scroll", .scroll),
         (0, "Select", .redundant), (1, "Skip", .essential)].map { rank, label, priority in
            HintFitItem(rank: rank, bare: 40, short: nil, full: 52 + 10 * Double(label.count),
                        group: rank == 3 ? 3 : nil, keep: priority)
        }
    }
    private var full: Double { bench.reduce(0) { $0 + $1.full } + 5 * gap }
    private func fit(_ room: Double, compact: Bool = false) -> HintBarFit {
        HintFit.fitBar(noteWidths: [400], noteGap: 34, items: bench, hintGap: gap, available: room, shortenLabels: compact)
    }
    @Test func defaultPrioritiesFollowTheButtons() {
        #expect(HintFit.keep(Hint(button: .pad(.south), label: "Start")) == .essential)
        #expect(HintFit.keep(Hint(button: .key(.escape), label: "Back")) == .essential)
        #expect(HintFit.keep(Hint(button: .pad(.dpad), label: "Scroll")) == .scroll)
        #expect(HintFit.keep(Hint(button: .key(.arrows), label: "Scroll")) == .scroll)
        #expect(HintFit.keep(Hint(button: .pad(.north), label: "Filter")) == .secondary)
        #expect(HintFit.keep(Hint(button: .pad(.south), label: "Select", keep: .redundant)) == .redundant)
    }
    @Test func theNoteGoesBeforeAnyHint() {
        #expect(fit(full + 434).note == 0)
        #expect(fit(full + 434).details == Array(repeating: .full, count: 6))
        #expect(fit(full + 433).note == nil)
        #expect(fit(full + 433).details == Array(repeating: .full, count: 6))
        #expect(fit(full).details == Array(repeating: .full, count: 6))
    }
    @Test func hintsAreRemovedInAndroidPriorityOrder() {
        let select = bench[4].full + gap, scroll = bench[3].full + gap
        #expect(fit(full - 1).details == [.full, .full, .full, .full, nil, .full])
        #expect(fit(full - select).details == [.full, .full, .full, .full, nil, .full])
        #expect(fit(full - select - 1).details == [.full, .full, .full, nil, nil, .full])
        #expect(fit(full - select - scroll - 1).details == [.full, nil, .full, nil, nil, .full])
        #expect(fit(bench[5].full).details == [nil, nil, nil, nil, nil, .full])
        #expect(fit(full - 1, compact: true).details == [.full, .full, .full, .full, nil, .full])
        #expect(fit(full - select - scroll - 1, compact: true).details == [.full, .bare, .full, nil, nil, .full])
    }
    @Test func everyWidthFitsAndBackIsLastToGo() {
        for compact in [true, false] {
            for room in 0...Int(full + 534) {
                let fit = fit(Double(room), compact: compact)
                let widths = zip(bench, fit.details).compactMap { item, detail in detail.map(item.width) }
                let note = fit.note == nil ? 0.0 : 400 + (widths.isEmpty ? 0 : 34)
                #expect(widths.reduce(0, +) + gap * Double(max(0, widths.count - 1)) + note <= Double(room))
                #expect((fit.details[5] != nil) == (room >= 40))
            }
        }
    }
}
