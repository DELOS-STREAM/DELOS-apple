import DelosInput
import SwiftUI

/// The bottom bar (`HintBar` of DELOS for Android's `shell/ui/Bars.kt`): an optional note on the left, the button hints on
/// the right, 92 px high with 72 px at the sides and 34 px between the hints. The buttons are the connected controller's
/// (``GlyphButton``). A compact stage fits as much of the note and the hints as the width holds (``HintFit``): the least
/// important hints lose their labels first.
struct HintBar: View {
    let hints: [Hint]
    var note: String?
    /// A note with a mark and a name before it instead (the cloud's page).
    var mark: CloudNote?
    var noteLabel: String?
    /// A tappable hint was pressed (touch, pointer).
    var onTap: ((Hint) -> Void)?
    @State private var widths: [String: Double] = [:]
    @Environment(\.delosColors) private var colors
    @Environment(\.stage) private var stage
    @Environment(\.reducedMotion) private var reduced

    private static let height = 92.0, inset = 72.0, gap = 34.0, compactGap = 28.0, noteGap = 34.0

    var body: some View {
        // Beside iPhone Duo's rail the row has the content's margin and the centre line of the rail's last button
        let duo = stage.duo != nil, inset = duo ? Duo.margin : Self.inset
        // With a controller the rail has no button there
        let side = inset + stage.safe.leading
        let sideEnd = inset + (duo && ControllerGlyphs.shared.kind == .controller ? 0 : stage.safe.trailing)
        Group {
            fittedBody(side: side, sideEnd: sideEnd)
        }
        .frame(maxWidth: .infinity)
        .frame(height: stage.px(duo ? DuoRailLayout.button : Self.height))
        .padding(.leading, stage.px(side))
        .padding(.trailing, stage.px(sideEnd))
        // On the bottom safe edge: the footer of the content area (ContentArea.swift, `ScreenInsets.footer`)
        .padding(.bottom, stage.px(duo ? DuoRailLayout.bottom : stage.safe.bottom))
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottom)
    }

    private func fittedBody(side: Double, sideEnd: Double) -> some View {
        let gap = stage.compact ? Self.compactGap : Self.gap
        let variants = noteVariants
        let items = hints.enumerated().map { i, hint in
            HintFitItem(
                rank: HintFit.rank(hint.button), bare: widths["h\(i)bare"] ?? 0,
                short: hint.shortLabel.flatMap { _ in widths["h\(i)short"] }.flatMap { $0 < (widths["h\(i)full"] ?? 0) ? $0 : nil },
                full: widths["h\(i)full"] ?? 0, group: HintFit.group(hint.button),
                keep: HintFit.keep(hint))
        }
        let available = max(0, stage.width - side - sideEnd)
        let fit = HintFit.fitBar(
            noteWidths: variants.indices.map { widths["n\($0)"] ?? .infinity }, noteGap: Self.noteGap, items: items,
            hintGap: gap, available: available, shortenLabels: stage.compact)
        return HStack(spacing: stage.px(Self.noteGap)) {
            if let i = fit.note { noteView(withLabel: variants[i]).fixedSize() }
            HStack(spacing: stage.px(gap)) {
                ForEach(Array(hints.enumerated()), id: \.offset) { i, hint in
                    if let detail = fit.details[i] { cell(hint, detail).fixedSize().duoTravel("hint-\(i)-\(hint.label)", look: detail) }
                }
            }
            .frame(maxWidth: .infinity, alignment: .trailing)
            .opacity(items.indices.allSatisfy { widths["h\($0)full"] != nil } ? 1 : 0)
        }
        .background(alignment: .topLeading) {
            ZStack(alignment: .topLeading) {
                ForEach(Array(variants.enumerated()), id: \.offset) { i, with in measured(noteView(withLabel: with), "n\(i)") }
                ForEach(Array(hints.enumerated()), id: \.offset) { i, hint in
                    measured(cell(hint, .bare), "h\(i)bare")
                    measured(cell(hint, .short), "h\(i)short")
                    measured(cell(hint, .full), "h\(i)full")
                }
            }
            .hidden()
            .accessibilityHidden(true)
        }
    }

    /// The note variants, fullest first: with its label, then alone (`noteVariants`).
    private var noteVariants: [Bool] {
        if let mark { return mark.strong != nil && mark.text != nil ? [true, false] : [false] }
        guard note != nil else { return [] }
        return noteLabel != nil ? [true, false] : [false]
    }

    private func measured(_ view: some View, _ key: String) -> some View {
        view.fixedSize()
            .onGeometryChange(for: Double.self) { Double($0.size.width) } action: { widths[key] = $0 / stage.scale }
    }

    /// The note: its small label, then the sentence, on one baseline.
    @ViewBuilder private func noteView(withLabel: Bool) -> some View {
        if let mark { CloudNoteView(note: mark, all: withLabel || mark.strong == nil) } else { plainNote(withLabel: withLabel) }
    }

    private func plainNote(withLabel: Bool) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: stage.px(20)) {
            if withLabel, let noteLabel {
                Text(noteLabel)
                    .font(DelosFonts.figtree(stage.tpx(20), .semibold))
                    .tracking(stage.tpx(20) * 0.14)
                    .foregroundStyle(colors.accent3Text.color)
            }
            Text(note ?? "")
                .font(DelosFonts.figtree(stage.tpx(21)))
                .foregroundStyle(colors.text3.color)
                .lineLimit(1)
        }
    }

    /// One hint: its button and, by `detail`, its full label, its short label or nothing. A tappable hint is a 52 px glass pill
    /// with its symbol before its label (a button, and it looks like one) that takes touches while no controller is the input
    /// (``ControllerGlyphs/kind``), and fades into the hint when one is.
    @ViewBuilder private func cell(_ hint: Hint, _ detail: HintDetail) -> some View {
        // A pill hint is one whatever the input (a TV remote's focusable Skip the tutorial, Bars.kt `HintCell`)
        let pill = hint.pill || (hint.tappable && ControllerGlyphs.shared.kind != .controller)
        let label = detail == .short ? hint.shortLabel ?? hint.label : hint.label
        Group {
            if pill && detail != .bare {
                Button { onTap?(hint) } label: {
                    HStack(spacing: stage.px(10)) {
                        if let icon = hint.icon { SymbolView(symbol: icon, size: 26, color: colors.text) }
                        Text(label)
                            .font(DelosFonts.figtree(stage.tpx(21), .semibold))
                            .foregroundStyle(colors.text.color)
                            .lineLimit(1)
                    }
                    .padding(.leading, stage.px(hint.icon == nil ? 24 : 18))
                    .padding(.trailing, stage.px(24))
                    .frame(height: stage.px(52))
                    .background {
                        GlassShape(Capsule(), tint: colors.surface)
                            .overlay(Capsule().strokeBorder(colors.line.color, lineWidth: stage.px(1)))
                    }
                    .contentShape(Capsule())
                    // FocusSpacing.pill's ring while the hint has the focus: 4 px out, 4 px wide, the pill grown
                    .overlay {
                        Capsule().inset(by: -stage.px(FocusSpacing.pillRing))
                            .stroke(colors.accent.color, lineWidth: stage.px(FocusSpacing.pillRing))
                            .opacity(hint.focused ? 1 : 0)
                    }
                    .scaleEffect(hint.focused ? FocusSpacing.pillScale : 1)
                    .animation(Motion.spring(Motion.focus), value: hint.focused)
                }
                .pressButton()
                .transition(.opacity.combined(with: .scale(scale: Motion.popFromScale)))
            } else {
                HStack(spacing: stage.px(12)) {
                    GlyphButton(button: hint.button)
                        .overlay { if let hold = hint.hold { HoldRing(progress: hold) } }
                    if detail != .bare {
                        Text(label)
                            .font(DelosFonts.figtree(stage.tpx(21)))
                            .foregroundStyle(colors.text2.color)
                            .lineLimit(1)
                            .backdropInk()
                    }
                }
                .allowsHitTesting(false)
                .transition(.opacity)
            }
        }
        .animation(reduced ? .easeOut(duration: Motion.fade / 1000) : Motion.out(Motion.rowIn), value: pill)
        .accessibilityElement(children: .combine)
    }
}

/// The ring round a held button's glyph (Bars.kt `HoldRing`): it fills clockwise with the hold ([progress], 0 to 1), 52 px across, 3 wide.
private struct HoldRing: View {
    let progress: Double
    @Environment(\.delosColors) private var colors
    @Environment(\.stage) private var stage

    var body: some View {
        let w = stage.px(3)
        Circle()
            .inset(by: w / 2)
            .trim(from: 0, to: min(max(progress, 0), 1))
            .rotation(.degrees(-90))
            .stroke(colors.accent.color, lineWidth: w)
            .frame(width: stage.px(52), height: stage.px(52))
            .opacity(progress > 0 ? 1 : 0)
            .allowsHitTesting(false)
    }
}

/// The hint bar of the shell on the bottom safe edge, zoomed by ``BarZoom`` (Android `Shell.kt`'s `ZoomedBar { HintBar }`):
/// the content keeps the content area's gap above its glyphs (``ScreenInsets/footerContent(_:safeBottom:)``).
struct ShellHintBar: View {
    let hints: [Hint]
    var note: String?
    var mark: CloudNote?
    var noteLabel: String?
    var onTap: ((Hint) -> Void)?

    @Environment(\.stage) private var stage
    @Environment(\.duo) private var duo

    var body: some View {
        if stage.duo != nil {
            let hints = Self.beside(hints, kind: ControllerGlyphs.shared.kind)
            // Unfolded the hints stand on the half beside the rail, none of them in the fold; the note is the same view in every pose
            ZStack {
                let apart = duo?.unfolded == true
                HintBar(hints: apart ? [] : hints, note: note, mark: mark, noteLabel: noteLabel, onTap: onTap)
                HintBar(hints: apart ? hints : [], onTap: onTap).duoLayer()
            }
        } else {
            HintBar(hints: hints, note: note, mark: mark, noteLabel: noteLabel, onTap: onTap)
                // BarZoom zooms the whole bar
                .modifier(ZoomedBar())
        }
    }

    /// What stays of [hints] beside iPhone Duo's rail: nothing for a finger (the rail has every button), for the pointer and the keyboard
    /// all but the buttons the rail has.
    nonisolated static func beside(_ hints: [Hint], kind: InputKind) -> [Hint] {
        switch kind {
        case .touch: []
        case .pointer: hints.filter { !$0.tappable }
        case .controller, .keyboard: hints
        }
    }
}

/// A page's own hint bar (the tutorial, the benchmark): ``ScreenInsets/pageHintLift`` above the bottom edge and zoomed by the
/// ``BarZoom`` like the shell's hint bar, so ``ScreenFooter/pageHintBar`` holds its height (Android `ZoomedBar { HintBar(…,
/// Modifier.padding(ScreenInsets.PAGE_HINT_LIFT.px)) }`).
struct PageHintBar: View {
    let hints: [Hint]
    var note: String?
    var onTap: ((Hint) -> Void)?

    var body: some View {
        Lifted(hints: hints, note: note, onTap: onTap)
            .modifier(ZoomedBar())
            .offset(y: drop)
    }

    @Environment(\.duo) private var duo
    @Environment(\.stage) private var stage

    /// Above iPhone Duo's fold it stands where the shell's hint bar does, at the bottom of the half below it.
    private var drop: CGFloat {
        guard let duo, let lower = duo.lower else { return 0 }
        return lower.maxY - duo.column.maxY - duo.safe.bottom + stage.px(ScreenInsets.pageHintLift * BarZoom.factor)
    }

    /// Inside the zoomed bar, so the lift is zoomed too.
    private struct Lifted: View {
        let hints: [Hint]
        let note: String?
        let onTap: ((Hint) -> Void)?
        @Environment(\.stage) private var stage

        var body: some View {
            HintBar(hints: hints, note: note, onTap: onTap)
                .padding(.bottom, stage.px(ScreenInsets.pageHintLift))
        }
    }
}

/// The line at the bottom left of the cloud's page: a name or a count in the text's own colour, what is said of it, and a mark before them
/// (`XboxCloudScreen.kt · CloudNote`).
struct CloudNote: Equatable, Sendable {
    var strong: String?
    var text: String?
    var icon: String?
    var busy = false
    var warns = false
}

/// Draws ``CloudNote``; its name alone where the bar is too narrow for [all] of it.
private struct CloudNoteView: View {
    let note: CloudNote
    let all: Bool
    @Environment(\.delosColors) private var colors
    @Environment(\.stage) private var stage

    var body: some View {
        let size = stage.tpx(stage.compact ? 22 : 24)
        HStack(spacing: stage.px(12)) {
            if note.busy { RingSpinner(size: 28) } else if let icon = note.icon { SymbolView(symbol: icon, size: 28, color: note.warns ? colors.status.warn : colors.accentText) }
            if let strong = note.strong { Text(strong).font(DelosFonts.figtree(size, .semibold)).foregroundStyle(colors.text.color) }
            if let text = note.text, all { Text(text).font(DelosFonts.figtree(size)).foregroundStyle(colors.text2.color) }
        }
        .lineLimit(1)
        .backdropInk()
        .accessibilityElement(children: .combine)
    }
}
