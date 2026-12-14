import DelosInput

/// How much of a hint a compact hint bar shows: only its button, its short label, or its full label. Ordered by width
/// (`HintDetail` of DELOS for Android's `shell/ui/HintFit.kt`).
enum HintDetail: Int, CaseIterable, Sendable { case bare, short, full }

/// One hint as the fit sees it: how important it is (`rank`, 0 most) and how wide it is at each detail. `short` is nil when
/// the hint has no shorter label (or the shorter one is not narrower). Hints with the same non-nil `group` always get the
/// same detail (the two tab hints are either both worded or both buttons).
enum HintKeep: Int, Sendable { case redundant, scroll, secondary, essential }

struct HintFitItem: Sendable {
    var rank: Int
    var bare: Double
    var short: Double?
    var full: Double
    var group: Int?
    var keep: HintKeep = .essential

    func width(_ detail: HintDetail) -> Double {
        switch detail {
        case .bare: bare
        case .short: short ?? full
        case .full: full
        }
    }
}

/// Which note variant is drawn (`note` is an index into the offered widths, nil for no note) and each hint's detail.
struct HintBarFit: Equatable, Sendable {
    var note: Int?
    var details: [HintDetail?]
}

enum HintFit {
    /// How important a hint is, judged by its button: the primary action (south) first, then back (east), then the
    /// screen's own actions (west, north, adjust), then the tab hints (shoulders), then the menu buttons. Lower is
    /// more important (`hintRank`).
    static func rank(_ button: HintButton) -> Int {
        switch button {
        case .pad(.south), .tap, .click, .key(.returnKey): 0
        case .pad(.east), .key(.escape): 1
        case .pad(.leftShoulder), .pad(.rightShoulder), .key(.leftBracket), .key(.rightBracket): 3
        case .pad(.menuLeft), .pad(.menuRight), .key(.tab), .secondaryClick: 4
        default: 2
        }
    }

    static func keep(_ hint: Hint) -> HintKeep {
        if let keep = hint.keep { return keep }
        if hint.button == .pad(.dpad) || hint.button == .key(.arrows) { return .scroll }
        return rank(hint.button) <= 1 ? .essential : .secondary
    }

    /// The tab hints belong together, every other hint stands alone.
    static func group(_ button: HintButton) -> Int? {
        rank(button) == 3 ? 3 : nil
    }

    /// Chooses how much of each hint fits in `available` pixels, `gap` apart. The most important hint gets the most text:
    /// in order of rank (the list order breaks ties) every hint (or group of hints) takes the fullest label that still fits
    /// when all the hints after it are only buttons (`fitHints`).
    static func fitHints(_ items: [HintFitItem], gap: Double, available: Double) -> [HintDetail] {
        var details = [HintDetail](repeating: .bare, count: items.count)
        func total() -> Double {
            items.indices.reduce(0) { $0 + items[$1].width(details[$1]) } + gap * Double(max(items.count - 1, 0))
        }
        let byImportance = items.indices.sorted { (items[$0].rank, $0) < (items[$1].rank, $1) }
        var done = Set<Int>()
        for i in byImportance where !done.contains(i) {
            let members = items.indices.filter { $0 == i || (items[i].group != nil && items[$0].group == items[i].group) }
            done.formUnion(members)
            for detail in [HintDetail.full, .short] {
                if detail == .short, members.allSatisfy({ items[$0].short == nil }) { continue }
                for m in members { details[m] = detail }
                if total() <= available { break }
                for m in members { details[m] = .bare }
            }
        }
        return details
    }

    // Android HintFit.kt:97 — discard the note, then optional hints, then labels; even bare hints must fit.
    static func fitBar(noteWidths: [Double], noteGap: Double, items: [HintFitItem], hintGap: Double,
                       available: Double, shortenLabels: Bool = true) -> HintBarFit {
        let all = Array(items.indices)
        func width(_ shown: [Int], _ details: [HintDetail]) -> Double {
            zip(shown, details).reduce(0) { $0 + items[$1.0].width($1.1) } + hintGap * Double(max(shown.count - 1, 0))
        }
        func result(_ note: Int?, _ shown: [Int], _ details: [HintDetail]) -> HintBarFit {
            var mapped = [HintDetail?](repeating: nil, count: items.count)
            for (i, detail) in zip(shown, details) { mapped[i] = detail }
            return HintBarFit(note: note, details: mapped)
        }
        func worded(_ shown: [Int], _ room: Double) -> [HintDetail]? {
            guard room >= 0 else { return nil }
            let details = shortenLabels ? fitHints(shown.map { items[$0] }, gap: hintGap, available: room)
                : Array(repeating: .full, count: shown.count)
            return !details.contains(.bare) && width(shown, details) <= room ? details : nil
        }
        for (i, w) in noteWidths.enumerated() {
            if let details = worded(all, available - w - (items.isEmpty ? 0 : noteGap)) { return result(i, all, details) }
        }
        let drops = all.sorted { (items[$0].keep.rawValue, -items[$0].rank, -$0) < (items[$1].keep.rawValue, -items[$1].rank, -$1) }
        let cutoff: HintKeep = shortenLabels ? .secondary : .essential
        var shown = all
        var next = 0
        while true {
            if let details = worded(shown, available) { return result(nil, shown, details) }
            if next == drops.count || items[drops[next]].keep.rawValue >= cutoff.rawValue { break }
            shown.removeAll { $0 == drops[next] }; next += 1
        }
        while true {
            let details = fitHints(shown.map { items[$0] }, gap: hintGap, available: available)
            if shown.isEmpty || width(shown, details) <= available { return result(nil, shown, details) }
            shown.removeAll { $0 == drops[next] }; next += 1
        }
    }
}
