import DelosInput
import SwiftUI

extension EnvironmentValues {
    @Entry var textEntry: TextEntry? = nil
}

/// The shell text keyboard and its flying field (Android `TextKeyboardLayer.kt`).
struct TextKeyboardLayer: View {
    let entry: TextEntry
    @Environment(\.stage) private var stage
    @Environment(\.duo) private var duo
    @Environment(\.delosColors) private var colors
    @Environment(\.reducedMotion) private var reduced
    @State private var landed = false
    @State private var visible = false
    @State private var fieldAlpha = 1.0
    @State private var holdProgress = 0.0
    @FocusState private var focused: Bool

    private var state: TextInputState { entry.state }
    static var now: Int64 { Int64(ProcessInfo.processInfo.systemUptime * 1_000) }

    var body: some View {
        GeometryReader { proxy in
            if let session = entry.session {
                let rows = state.rows
                let units = TextKeyboardMetrics.units(rows)
                let place = duo.map { DuoKeyboard($0, digits: session.spec.digits) }
                let area = place?.area ?? CGRect(origin: .zero, size: proxy.size)
                // iPhone Duo has the hint bar's room only while there is one
                let bare = duo != nil && hints.isEmpty
                let safeBottom = duo.map { $0.stage(in: area).safe.bottom } ?? stage.safe.bottom
                let hintHeight = (bare ? DuoKeyboard.foot : 92 * BarZoom.factor) + safeBottom
                let k = stage.scale
                let metrics = TextKeyboardMetrics(width: duo != nil && duo?.pose != .tent ? area.width / k : stage.width - stage.safe.leading - stage.safe.trailing,
                                                  height: duo?.pose == .clamshell ? area.height / k / 0.8 : duo == nil ? stage.height : area.height / k,
                                                  compact: stage.compact, units: units,
                                                  rows: max(1, rows.count), hintBar: hintHeight, maxKey: duo == nil ? KeyboardMetrics.maxKey : DuoKeyboard.maxKey)
                let over = place?.field ?? area
                let fieldWidth = min(metrics.fieldWidth, over.width / k - 2 * KeyboardMetrics.side)
                let destination = CGRect(x: over.midX - stage.px(fieldWidth) / 2,
                                         y: area.maxY - stage.px(metrics.barHeight - KeyboardMetrics.topPad),
                                         width: stage.px(fieldWidth), height: stage.px(TextKeyboardMetrics.fieldHeight))
                let bounds = proxy.frame(in: .global)
                let source = session.from.offsetBy(dx: -bounds.minX, dy: -bounds.minY)
                let rect = landed || source.isEmpty ? destination : source
                ZStack(alignment: .bottom) {
                    Color.clear
                        .contentShape(Rectangle())
                        .onTapGesture { entry.cancel() }
                        .accessibilityHidden(true)
                    let palette = KeyboardPalette(colors)
                    LinearGradient(colors: [palette.barTop.color, palette.barBottom.color], startPoint: .top, endPoint: .bottom)
                        .frame(height: stage.px(metrics.barHeight))
                        .offset(y: area.maxY - proxy.size.height)
                        .opacity(visible ? 1 : 0)
                        .animation(TextKeyboardMotion.ease(visible ? Motion.cardFadeIn : Motion.exit), value: visible)
                        .allowsHitTesting(false)
                    keyboard(metrics, bottom: hintHeight, split: place?.split, units: units)
                        .frame(width: area.width).offset(x: area.midX - proxy.size.width / 2, y: area.maxY - proxy.size.height)
                    ShellHintBar(hints: hints)
                        .environment(\.stage, duo.map { $0.stage(in: over) } ?? stage)
                        .frame(width: over.width).offset(x: over.midX - proxy.size.width / 2, y: area.maxY - proxy.size.height)
                        .opacity(visible ? 1 : 0)
                        .animation(TextKeyboardMotion.ease(visible ? Motion.cardFadeIn : Motion.exit), value: visible)
                    if stage.width >= 1900 && !session.spec.digits {
                        languageTag()
                    }
                    field(session)
                        .frame(width: rect.width, height: rect.height)
                        .position(x: rect.midX, y: rect.midY)
                        .opacity(fieldAlpha)
                }
                .id(ObjectIdentifier(session))
            }
        }
        .duoBleed()
        .allowsHitTesting(entry.session != nil)
        .task(id: FlightID(session: entry.session.map(ObjectIdentifier.init), open: entry.isOpen, sourceGone: entry.sourceGone)) {
            await runFlight()
        }
        .onChange(of: state.holding) { _, holding in
            holdProgress = 0
            if holding {
                withAnimation(reduced ? nil : .linear(duration: Double(TextInputState.holdMs) / 1000)) { holdProgress = 1 }
            }
        }
        .task(id: state.wakeAt) {
            guard let due = state.wakeAt else { return }
            do { try await Task.sleep(for: .milliseconds(max(0, due - Self.now))) } catch { return }
            state.tick(now: Self.now)
        }
        #if !os(tvOS)
        .focusable(entry.isOpen)
        .focused($focused)
        .focusEffectDisabled()
        .onKeyPress(phases: [.down, .repeat]) { press in
            if press.key == .return { entry.finish() }
            else if press.key == .escape { entry.cancel() }
            else if press.key == .delete { state.backspace() }
            else if press.key == .leftArrow { state.moveCursor(forward: false) }
            else if press.key == .rightArrow { state.moveCursor(forward: true) }
            else if !press.modifiers.intersection([.command, .control]).isEmpty || press.characters.isEmpty { return .ignored }
            else { state.insert(press.characters) }
            return .handled
        }
        #endif
    }

    private struct FlightID: Hashable {
        var session: ObjectIdentifier?
        var open: Bool
        var sourceGone: Bool
    }

    private func runFlight() async {
        guard entry.session != nil else { return }
        let open = entry.isOpen
        focused = open
        visible = open
        if open {
            fieldAlpha = 1
            withAnimation(reduced ? nil : geometrySpring) { landed = true }
            return
        }
        do {
            if entry.sourceGone || reduced {
                if reduced { entry.fieldHidden = false }
                withAnimation(TextKeyboardMotion.ease(Motion.exit)) { fieldAlpha = 0 }
                try await Task.sleep(for: .milliseconds(Int(Motion.exit)))
            } else {
                try await Task.sleep(for: .milliseconds(TextKeyboardMotion.back))
                await withCheckedContinuation { continuation in
                    withAnimation(geometrySpring, completionCriteria: .removed) { landed = false }
                    completion: { continuation.resume() }
                }
                try Task.checkCancellation()
                entry.fieldHidden = false
                withAnimation(TextKeyboardMotion.ease(Motion.ringIn)) { fieldAlpha = 0 }
                try await Task.sleep(for: .milliseconds(Int(Motion.ringIn)))
            }
            landed = false
            entry.ended()
        } catch { }
    }

    private func field(_ session: TextEntrySession) -> some View {
        let text = session.target.text
        let secret = session.spec.secret && !state.revealed
        let shown = secret ? String(repeating: "•", count: text.utf16.count) : text
        let cursor = session.target.selection.lowerBound
        return HStack(spacing: stage.px(16)) {
            SymbolView(symbol: session.icon, size: 34, color: colors.text3)
            VStack(alignment: .leading, spacing: 0) {
                if let title = session.title {
                    Text(title.uppercased(with: .current))
                        .font(DelosFonts.figtree(stage.tpx(17), .semibold))
                        .tracking(stage.tpx(17) * 0.08)
                        .foregroundStyle(colors.text3.color)
                        .lineLimit(1)
                        .opacity(visible ? 1 : 0)
                        .fixedSize(horizontal: false, vertical: true)
                        .frame(height: visible ? nil : 0, alignment: .top)
                        .clipped()
                        .animation(TextKeyboardMotion.label(visible, reduced: reduced), value: visible)
                }
                ScrollViewReader { reader in
                    ScrollView(.horizontal) {
                        HStack(spacing: 0) {
                            Text(String(decoding: shown.utf16.prefix(cursor), as: UTF16.self))
                            Rectangle().fill(colors.accent.color).frame(width: stage.px(2), height: stage.px(34))
                                .opacity(landed ? 1 : 0)
                                .id("cursor")
                            if shown.isEmpty {
                                Text(session.label).foregroundStyle(colors.text3.color)
                            } else {
                                Text(String(decoding: shown.utf16.dropFirst(cursor), as: UTF16.self))
                            }
                        }
                        .lineLimit(1)
                    }
                    .scrollIndicators(.hidden)
                    .scrollDisabled(true)
                    .onChange(of: cursor, initial: true) { _, _ in reader.scrollTo("cursor") }
                }
            }
            if session.spec.maxLength < Int.max {
                Text(verbatim: "\(text.utf16.count) / \(session.spec.maxLength)")
                    .font(DelosFonts.figtree(stage.tpx(20), .semibold))
                    .foregroundStyle(colors.text3.color)
                    .monospacedDigit()
                    .fixedSize()
                    .opacity(visible ? 1 : 0)
                    .animation(TextKeyboardMotion.count(visible, reduced: reduced), value: visible)
            }
        }
        .font(DelosFonts.figtree(stage.tpx(30), .semibold))
        .foregroundStyle(colors.text.color)
        .padding(.horizontal, stage.px(28))
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background {
            GlassShape(Capsule(), tint: colors.surface2)
                .overlay(Capsule().strokeBorder(colors.accent2.color.opacity(landed ? 1 : 0), lineWidth: stage.px(2)))
        }
        .accessibilityLabel(session.label)
        .accessibilityValue(shown)
    }

    private func keyboard(_ metrics: TextKeyboardMetrics, bottom: Double, split: DuoKeyboard.Split?, units: Double) -> some View {
        let palette = KeyboardPalette(colors)
        let body = split.map { TextKeyboardMetrics.splitBody(metrics.bodyWidth, $0, units: units) } ?? metrics.bodyWidth
        let whole = split?.total ?? metrics.bodyWidth
        return VStack(spacing: stage.px(TextKeyboardMetrics.keyGap)) {
            ForEach(state.rows.indices, id: \.self) { row in
                ZStack(alignment: .leading) {
                    let spans = KeyGrid.layoutSpans(state.rows[row], width: body, gap: TextKeyboardMetrics.keyGap)
                    ForEach(TextKeyboardMetrics.places(spans, body: body, split: split, units: units)) { span in
                        let col = span.col
                        let key = state.rows[row][col]
                        TextEntryCap(key: key, state: state, palette: palette, height: metrics.keyHeight, width: span.end - span.start,
                                     selected: state.focus == KeyPos(row: row, col: col))
                            .frame(width: stage.px(span.end - span.start))
                            .offset(x: stage.px(span.start))
                            .overlay(alignment: .topLeading) {
                                if let strip = state.strip, strip.code == key.code, !span.second {
                                    let cell = metrics.keyHeight * 1.1
                                    let stripWidth = Double(strip.choices.count) * cell + Double(strip.choices.count - 1) * TextKeyboardMetrics.keyGap + 16
                                    let leading = min(whole - stripWidth, max(0, span.center - 8 - cell / 2))
                                    accents(strip, palette: palette, height: metrics.keyHeight)
                                        .fixedSize()
                                        .offset(x: stage.px(max(0, leading)), y: -stage.px(metrics.keyHeight * 1.15 + 26))
                                } else if state.popupOn, let popup = state.popup, popup.code == key.code, !span.second {
                                    Text(popup.text)
                                        .font(DelosFonts.figtree(stage.tpx(metrics.keyHeight * 0.55), .semibold))
                                        .foregroundStyle(palette.onPopup.color)
                                        .frame(width: stage.px(metrics.keyHeight), height: stage.px(metrics.keyHeight))
                                        .background(palette.popup.color, in: RoundedRectangle(cornerRadius: stage.px(KeyRing.corner)))
                                        .allowsHitTesting(false)
                                        .offset(x: stage.px(span.center - metrics.keyHeight / 2), y: -stage.px(metrics.keyHeight + 10))
                                }
                            }
                            .zIndex(state.strip?.code == key.code || (state.popupOn && state.popup?.code == key.code) ? 1 : 0)
                    }
                }
                .frame(width: stage.px(whole), height: stage.px(metrics.keyHeight), alignment: .leading)
                .opacity(visible ? 1 : 0)
                .offset(y: !reduced && !visible ? stage.px(Motion.rise) : 0)
                .animation(TextKeyboardMotion.row(row, shown: visible), value: visible)
                .zIndex(state.rows[row].contains { $0.code == state.strip?.code || (state.popupOn && $0.code == state.popup?.code) } ? 1 : 0)
            }
            Color.clear.frame(height: stage.px(bottom - TextKeyboardMetrics.keyGap))
        }
        .frame(maxWidth: .infinity)
        .padding(.top, stage.px(KeyboardMetrics.topPad))
    }

    /// Android Shell.kt:1383–1402; use the shared bar for placement, fitting and controller glyphs.
    private var hints: [Hint] {
        func hint(_ button: GlyphRole, _ key: String) -> Hint { Hint(button: .pad(button), label: L(key)) }
        if ControllerGlyphs.shared.kind == .keyboard {
            return [Hint(button: .key(.returnKey), label: L("keyboard_hint_done")),
                    Hint(button: .key(.escape), label: L("keyboard_hint_close"))]
        }
        guard state.input == .controller else { return [] }
        var type = hint(.south, "keyboard_hint_type")
        type.hold = state.holding ? holdProgress : nil
        if state.strip != nil { return [type, hint(.east, "keyboard_hint_close")] }
        var items = [type, hint(.east, "keyboard_hint_delete")]
        if !state.field.digits {
            items.append(hint(.west, "keyboard_hint_space"))
            if !state.symbols { items.append(hint(.north, "keyboard_hint_shift")) }
        }
        items.append(Hint(button: .pair(.leftShoulder, .rightShoulder), label: L("keyboard_hint_cursor")))
        if state.hasAccents { items.append(hint(.leftTrigger, "keyboard_hint_accents")) }
        items.append(hint(.menuRight, "keyboard_hint_done"))
        return items
    }

    private func languageTag() -> some View {
        let locale = Locale(identifier: state.letters.tag)
        let stage = self.stage.zoomed(by: BarZoom.factor)
        return HStack(spacing: stage.px(10)) {
            SymbolView(symbol: Symbols.public, size: 22, color: colors.text3)
                .environment(\.stage, stage)
            Text(state.letters.name.uppercased(with: locale))
                .font(DelosFonts.figtree(stage.tpx(17), .semibold))
                .tracking(stage.tpx(17) * 0.14)
                .foregroundStyle(colors.text3.color)
                .lineLimit(1)
        }
        .padding(.leading, stage.px(72 + stage.safe.leading))
        .frame(maxWidth: .infinity, alignment: .leading)
        .frame(height: stage.px(92))
        .padding(.bottom, stage.px(stage.safe.bottom))
        .opacity(visible ? 1 : 0)
        .animation(TextKeyboardMotion.ease(visible ? Motion.cardFadeIn : Motion.exit), value: visible)
        .allowsHitTesting(false)
    }

    private func accents(_ strip: AccentStrip, palette: KeyboardPalette, height: Double) -> some View {
        HStack(spacing: stage.px(TextKeyboardMetrics.keyGap)) {
            ForEach(strip.choices.indices, id: \.self) { index in
                Text(strip.choices[index])
                    .font(DelosFonts.figtree(stage.tpx(height * KeyboardMetrics.fontPerKey), .semibold))
                    .foregroundStyle((index == strip.index ? palette.onFocus : palette.text).color)
                    .frame(width: stage.px(height * 1.1), height: stage.px(height * 1.15))
                    .background((index == strip.index ? palette.focus : palette.key).color, in: RoundedRectangle(cornerRadius: stage.px(12)))
                    .onTapGesture { state.touchChoice(index) }
            }
        }
        .padding(stage.px(8))
        .background(palette.barTop.color, in: RoundedRectangle(cornerRadius: stage.px(19)))
    }
}

/// Android TextKeyboardLayer.kt:136–145, 184–225.
enum TextKeyboardMotion {
    static let back = 120
    private static let land = 420.0
    private static let countDelay = 120.0

    static func ease(_ ms: Double) -> Animation { .timingCurve(0.25, 0.1, 0.25, 1, duration: ms / 1_000) }
    static func inward(_ ms: Double) -> Animation { .timingCurve(0.5, 0, 0.75, 0, duration: ms / 1_000) }

    static func row(_ index: Int, shown: Bool) -> Animation {
        shown ? Motion.out(Motion.rowIn).delay(Motion.staggerDelay(index) / 1_000) : inward(Motion.exit)
    }

    static func label(_ shown: Bool, reduced: Bool) -> Animation? {
        guard !reduced else { return nil }
        return shown ? Motion.out(Motion.fade).delay(land / 1_000) : inward(200)
    }

    static func count(_ shown: Bool, reduced: Bool) -> Animation? {
        guard !reduced else { return nil }
        return shown ? ease(Motion.fade).delay((land + countDelay) / 1_000) : inward(120)
    }

    static func cover(_ open: Bool, reduced: Bool) -> Animation {
        open ? ease(Motion.exit) : Motion.out(reduced ? Motion.fade : Motion.popIn)
    }
}

private struct TextEntryCap: View {
    let key: KeyDef
    let state: TextInputState
    let palette: KeyboardPalette
    let height: Double
    let width: Double
    let selected: Bool
    @Environment(\.stage) private var stage
    @Environment(\.duo) private var duo
    @Environment(\.delosColors) private var colors
    #if !os(tvOS)
    @GestureState private var touching = false
    #endif

    private var symbol: String? {
        switch key.code {
        case TextKeys.backspace: Symbols.backspace
        case TextKeys.left: Symbols.arrowBack
        case TextKeys.right: Symbols.arrowForward
        case TextKeys.shift: Symbols.highWeight
        case TextKeys.reveal: state.revealed ? Symbols.visibilityOff : Symbols.visibility
        case TextKeys.done: Symbols.check
        case TextKeys.paste: Symbols.clipboardSync
        default: nil
        }
    }

    /// Done and Paste under their symbols. On iPhone Duo no text is under its floor: where the capitals are wider than the key it is written as it is, and
    /// where that is too wide the symbol stands alone.
    @ViewBuilder private func actionLabel(_ text: String, size: Double) -> some View {
        let capitals = text.uppercased(with: .current)
        if duo == nil {
            actionText(capitals, size: stage.px(size), tracking: 0.10)
        } else {
            let points = stage.tpx(size)
            ViewThatFits(in: .horizontal) {
                actionText(capitals, size: points, tracking: 0.10)
                actionText(capitals, size: points, tracking: 0)
                actionText(text, size: points, tracking: 0)
                Color.clear.frame(width: 0, height: 0).accessibilityLabel(text)
            }
            .padding(.horizontal, stage.px(6))
        }
    }

    private func actionText(_ text: String, size: CGFloat, tracking: Double) -> some View {
        Text(text).font(DelosFonts.figtree(size, .bold)).tracking(size * tracking).lineLimit(1).fixedSize()
    }

    var body: some View {
        let focused = selected && state.isOpen && state.input == .controller && state.strip == nil
        let pressed = state.pressed.contains(key.code)
        let label = state.label(key)
        let size = height * KeyboardMetrics.fontPerKey
        let done = key.code == TextKeys.done
        let paste = key.code == TextKeys.paste
        let latched = (key.code == TextKeys.shift && state.shift != .off) || (key.code == TextKeys.reveal && state.revealed)
        let ink = pressed ? palette.onPressed : focused ? palette.onFocus : latched ? palette.onLatched : palette.text
        let content = VStack(spacing: stage.px((done || paste) ? size * 0.1 : 0)) {
            if key.code == TextKeys.space {
                RoundedRectangle(cornerRadius: stage.px(2))
                    .fill(ink.opacity(0.55).color)
                    .frame(width: stage.px(min(width * 0.38, 120)), height: stage.px(3))
                    .accessibilityLabel(L("keyboard_hint_space"))
            } else if let symbol {
                SymbolView(symbol: symbol, size: size * (done || paste ? 1.05 : 1.1),
                           color: done && !pressed ? palette.hideIcon : ink,
                           filled: (done || paste) ? focused : key.code == TextKeys.shift && state.shift == .caps)
                if done || paste { actionLabel(done ? L("keyboard_key_done") : L("keyboard_key_paste"), size: size * 0.52) }
            } else {
                if let secondary = label.secondary { Text(secondary).font(DelosFonts.figtree(stage.tpx(size * 0.65), .semibold)) }
                Text(label.primary).font(DelosFonts.figtree(stage.tpx(size), .semibold))
            }
        }
        .foregroundStyle(ink.color)
        .frame(maxWidth: .infinity)
        .frame(height: stage.px(height))
        .background((pressed ? palette.pressed : focused ? palette.focus : latched ? palette.latched
                     : done ? palette.hide : key.quiet ? palette.quiet : palette.key).color,
                    in: RoundedRectangle(cornerRadius: stage.px(KeyRing.corner)))
        .overlay {
            if focused {
                RoundedRectangle(cornerRadius: stage.px(KeyRing.corner))
                    .strokeBorder(colors.accent.color, lineWidth: stage.px(KeyRing.width))
            }
        }
        .contentShape(Rectangle())
        #if os(tvOS)
        content
        #else
        content
            .gesture(DragGesture(minimumDistance: 0).updating($touching) { _, down, _ in down = true })
            .onChange(of: touching) { _, down in
                if down { state.touchDown(key.code, now: TextKeyboardLayer.now) }
                else { state.touchUp(key.code, now: TextKeyboardLayer.now) }
            }
        #endif
    }
}
