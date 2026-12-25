import DelosCore
import DelosInput
import Observation
import SwiftUI

/// The one thing a toast offers (Undo, `ToastAction` of DELOS for Android): [run] on Y of the controller or a tap,
/// while the toast is shown.
struct ToastAction {
    let label: String
    let run: @MainActor () -> Void
}

/// A message on the toast stage (`Toast`).
struct Toast: Identifiable {
    let id: Int
    let text: String
    let icon: String?
    let action: ToastAction?
    let durationMs: Double
    let kind: ToastKind
    /// The most lines of text it shows before the ellipsis.
    var maxLines = toastMaxLines
}

/// The toasts of the interface (the toast half of `ShellState`): the one that should show, and its action. A newer
/// toast replaces it; there is never a queue.
@MainActor
@Observable
final class Toasts {
    private(set) var current: Toast?
    /// Counts the presses of a toast's action (Y or a tap), so the toast squeezes its chip before it leaves.
    private(set) var actionPresses = 0
    @ObservationIgnored private var counter = 0

    @ObservationIgnored weak var feedback: Feedback?
    @ObservationIgnored var soundsAllowed: @MainActor () -> Bool = { true }
    /// Shows a toast and returns its id. One with an [action] stays for the Undo time unless a duration is given. Its kind
    /// is [kind], else read from the [icon] (``ToastKind/of(explicit:icon:hasAction:)``). A notice that tells more than a
    /// message gives more [maxLines].
    @discardableResult
    func show(
        _ text: String, icon: String? = nil, action: ToastAction? = nil, durationMs: Double? = nil, kind: ToastKind? = nil,
        maxLines: Int = toastMaxLines
    ) -> Int {
        counter += 1
        let shown = ToastKind.of(explicit: kind, icon: icon, hasAction: action != nil)
        if soundsAllowed() {
            switch shown {
            case .info, .action: feedback?.play(.toastInfo, haptics: false)
            case .warning: feedback?.play(.toastWarning, haptics: false)
            case .success: feedback?.play(.toastSuccess, haptics: false)
            case .error: feedback?.play(.error, haptics: false)
            }
        }
        // A toast that tells of a problem goes into the diagnostic log (`DiagLog.logToast`); the rest is not diagnostic
        switch shown {
        case .error: DiagLog.e("Toast", text)
        case .warning: DiagLog.w("Toast", text)
        case .info, .success, .action: break
        }
        current = Toast(
            id: counter, text: text, icon: icon, action: action,
            durationMs: durationMs ?? (action != nil ? ToastTiming.actionMs : ToastTiming.shellMs), kind: shown, maxLines: maxLines)
        return counter
    }

    /// The toast [id]'s time is up.
    func hide(_ id: Int) {
        if current?.id == id { current = nil }
    }

    /// Runs the action of the toast that is shown and hides it; false when there is none.
    @discardableResult
    func runAction() -> Bool {
        guard let action = current?.action else { return false }
        current = nil
        actionPresses += 1
        action.run()
        return true
    }
}

/// What is on the toast stage and when it started (`ToastStage`): the leaving and the entering toast, whose motion is
/// a function of the clock.
@MainActor
@Observable
private final class ToastStage {
    @ObservationIgnored private let logic = ToastStageLogic<Toast>()
    @ObservationIgnored private var shownID: Int?
    @ObservationIgnored private var seenPresses: Int?
    private(set) var slots: [ToastSlot<Toast>] = []

    /// A new count of presses squeezes the newest toast's chip: true when [count] is a new one.
    func pressed(_ count: Int, now: Double) -> Bool {
        defer { seenPresses = count }
        guard let seen = seenPresses, seen != count else { return false }
        logic.press(now: now)
        slots = logic.slots
        return true
    }

    /// Brings the stage in line with [toast]: a new one replaces (or enters), none dismisses.
    func sync(_ toast: Toast?, now: Double) {
        guard toast?.id != shownID else { return }
        shownID = toast?.id
        if let toast { logic.show(toast, holdMs: toast.durationMs, now: now) } else { logic.dismiss(now: now) }
        slots = logic.slots
    }

    /// Tells [onExpired] about each toast whose time is up and drops the ones that have left; returns when the next
    /// thing happens (ms), nil when the stage is empty.
    func advance(now: Double, onExpired: (Toast) -> Void) -> Double? {
        if logic.advance(now: now, onExit: { onExpired($0.payload) }) { slots = logic.slots }
        let next = slots.flatMap { [$0.exitMs, $0.goneMs] }.filter { $0 > now }.min()
        return next
    }
}

/// Milliseconds of the toast clock.
private func toastNow() -> Double { Date.timeIntervalSinceReferenceDate * 1000 }

/// The console toast (`ToastHost` of DELOS for Android; docs/gui/MOTION_AND_COLORS.md, "Toasts"): one card at the top
/// right, ``topGap`` under the zoomed status bar (``BarZoom``; it belongs to the header, not to the content) and 44
/// from the right edge. A newer toast replaces the one on the stage: the old
/// card leaves at once, the new one enters ``Motion/rowDelay`` later. A toast leaves its duration after it started to
/// enter (the gold line along the bottom edge shows what is left); one with an action runs it on a tap or Y. The card
/// never takes the focus.
struct ToastHost: View {
    let toasts: Toasts
    @State private var stage = ToastStage()
    @Environment(\.stage) private var stagePx

    /// A toast stands this far under the status bar.
    static let topGap = 8.0

    private struct Key: Equatable {
        let id: Int?
        let presses: Int
    }

    var body: some View {
        // The clock runs only while something is on the stage
        TimelineView(.animation(paused: stage.slots.isEmpty)) { timeline in
            let now = timeline.date.timeIntervalSinceReferenceDate * 1000
            ZStack(alignment: .topTrailing) {
                ForEach(stage.slots, id: \.payload.id) { slot in
                    ToastCard(slot: slot, now: now, isLatest: slot === stage.slots.last) {
                        if slot.payload.id == toasts.current?.id, now >= slot.startMs { toasts.runAction() }
                    }
                }
            }
        }
        // Under the header: the zoomed status bar, below the cutout (ToastHost.kt `TOAST_TOP_GAP`)
        .padding(.top, stagePx.px((stagePx.duo == nil ? ScreenInsets.header(.statusBar, safeTop: stagePx.safe.top) : DuoRailLayout.headerEnd) + Self.topGap))
        .padding(.trailing, stagePx.px((stagePx.duo != nil ? Duo.margin : stagePx.compact ? Compact.margin : 44) + stagePx.safe.trailing))
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topTrailing)
        .onChange(of: toasts.current?.id, initial: true) { _, _ in
            if let toast = toasts.current { ToastAnnouncement(toast).post() }
        }
        .task(id: Key(id: toasts.current?.id, presses: toasts.actionPresses)) {
            if stage.pressed(toasts.actionPresses, now: toastNow()) { try? await Task.sleep(for: .milliseconds(Int(Motion.pressHold))) }
            stage.sync(toasts.current, now: toastNow())
            // Wakes up when a toast's time is up or it has left
            while let next = stage.advance(now: toastNow(), onExpired: { toasts.hide($0.id) }) {
                do { try await Task.sleep(for: .milliseconds(max(1, Int(next - toastNow()) + 1))) } catch { return }
            }
        }
    }
}

/// The card's own colors, in the palette's hue (``DelosColors/inPalette(_:)``): an opaque navy so it reads over any background and over
/// a stream.
private let cardTop = RGBA(red: 0x17 / 255, green: 0x22 / 255, blue: 0x3C / 255)
private let cardBottom = RGBA(red: 0x0E / 255, green: 0x16 / 255, blue: 0x28 / 255)
private let cardText = RGBA(red: 0xEE / 255, green: 0xF3 / 255, blue: 0xFB / 255)
private let cardRing = RGBA(red: 0xA0 / 255, green: 0xB9 / 255, blue: 0xE6 / 255, alpha: 0x2E / 255)

/// A kind's block color and the glyph on it: success, warning and error are fixed semantic colors; information and Undo
/// follow the palette (its secondary and third colors).
private func kindColors(_ kind: ToastKind, _ colors: DelosColors) -> (fill: RGBA, on: RGBA) {
    switch kind {
    case .info:
        // The card is dark in every theme, so the light theme's darker accent is lifted to read on it
        infoColors(Legibility.lifted(colors.accent2, background: Legibility.luminance(colors.inPalette(cardTop)), lighter: true), hue: colors.accent2Hue)
    case .success: (RGBA(red: 0x5E / 255, green: 0xE0 / 255, blue: 0xA0 / 255), RGBA(red: 0x04 / 255, green: 0x26 / 255, blue: 0x1A / 255))
    case .warning: (RGBA(red: 1, green: 0x9D / 255, blue: 0x48 / 255), RGBA(red: 0x2E / 255, green: 0x15 / 255, blue: 0))
    case .error: (RGBA(red: 1, green: 0x65 / 255, blue: 0x77 / 255), RGBA(red: 0x33 / 255, green: 0x06 / 255, blue: 0x0D / 255))
    case .action: (hsl(colors.accent3Hue, 100, 80), hsl(colors.accent3Hue, 60, 15))
    }
}

private func infoColors(_ fill: RGBA, hue: Double) -> (fill: RGBA, on: RGBA) { (fill, Legibility.inkOn(fill, ink: hsl(hue, 85, 9), hue: hue)) }

private func mix(_ a: RGBA, _ b: RGBA, _ t: Double) -> RGBA {
    RGBA(red: Motion.lerp(a.red, b.red, t), green: Motion.lerp(a.green, b.green, t), blue: Motion.lerp(a.blue, b.blue, t),
         alpha: Motion.lerp(a.alpha, b.alpha, t))
}

/// One card at the clock [now]: a solid icon block in the kind's color, the kind's word, the text (two lines at most)
/// and, for an action, the Y chip; it springs in from the right, glows in the kind's color, a light sweeps across it
/// once and the gold timer line drains along its bottom edge.
private struct ToastCard: View {
    let slot: ToastSlot<Toast>
    let now: Double
    let isLatest: Bool
    let onTap: @MainActor () -> Void
    @Environment(\.delosColors) private var colors
    @Environment(\.stage) private var stage
    @Environment(\.reducedMotion) private var reduced

    private static let radius = 20.0

    var body: some View {
        let toast = slot.payload
        let look = kindColors(toast.kind, colors)
        let age = now - slot.startMs
        let leaving = Motion.progress(now - slot.exitMs, delay: 0, duration: Motion.exit, Motion.easeIn)
        let opacity = age < 0 ? 0 : Motion.progress(age, delay: 0, duration: Motion.fade, Motion.ease) * (1 - leaving)
        let step = ToastTiming.springStep(age)
        let glow = opacity * (1 - Motion.progress(age, delay: ToastTiming.glowAt, duration: max(1, slot.holdMs - ToastTiming.glowAt), Motion.ease))
        let spread = ToastTiming.glowReachFrom + (1 - ToastTiming.glowReachFrom) * Motion.progress(age, delay: 0, duration: max(1, slot.holdMs), Motion.easeOut)
        let shape = RoundedRectangle(cornerRadius: stage.px(Self.radius), style: .continuous)
        let unit = stage.px(1)
        let word = toast.kind.word
        card(toast, look: look, age: age, shape: shape, word: word)
            .opacity(opacity)
            // The soft drop shadow and the kind-colored halo (no glass: an opaque card reads over any frame of a stream):
            // drawn as the Android card draws them, in one-pixel-class rings that fade with the eased falloff
            .background {
                // Not in the light look: some dozens of strokes at every frame the toast shows. The opaque card and its colored edge stay
                if !LightLook.on {
                    Canvas { context, size in
                        drawHalos(&context, size: size, look: look, glow: glow, spread: spread, opacity: opacity)
                    }
                    .padding(-unit * (ToastTiming.glowReach + 4))
                    .allowsHitTesting(false)
                }
            }
            .overlay { shape.inset(by: -unit).stroke(look.fill.opacity(0.35 * glow).color, lineWidth: unit) }
            .scaleEffect(reduced || age < 0 ? 1 : Motion.lerp(ToastTiming.fromScale, 1, step), anchor: .trailing)
            .visualEffect { [slide = reduced || age < 0 ? nil : (stage.px(ToastTiming.slideExtra), stage.px(ToastTiming.exitSlide) * leaving)] content, proxy in
                content.offset(x: slide.map { (proxy.size.width + $0.0) * (1 - step) + $0.1 } ?? 0)
            }
            .allowsHitTesting(toast.action != nil && age >= 0 && leaving == 0)
            // The toast with an action is its button: the light hover for the pointer (its chip has its own press)
            .hoverLook()
            .onTapGesture(perform: onTap)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(toast.action.map { L("toast_description_action", word, toast.text, $0.label) } ?? L("toast_description", word, toast.text))
            .accessibilityHidden(!isLatest)
    }

    private func card(_ toast: Toast, look: (fill: RGBA, on: RGBA), age: Double, shape: RoundedRectangle, word: String) -> some View {
        let gold = colors.accent
        let pop = Motion.progress(age, delay: ToastTiming.iconDelay, duration: Motion.pillPop, Motion.easeSpring)
        // Beside iPhone Duo's rail the card is as wide as the content: the action stands under the text, which gets more lines
        let narrow = stage.duo != nil
        let parts = narrow ? AnyLayout(VStackLayout(alignment: .leading, spacing: stage.px(14))) : AnyLayout(HStackLayout(spacing: stage.px(22)))
        return HStack(spacing: 0) {
            // The solid icon block
            SymbolView(symbol: toast.icon ?? toast.kind.defaultIcon, size: 44, color: look.on, filled: true)
                .scaleEffect(reduced ? 1 : Motion.lerp(Motion.popFromPill, 1, pop))
                .rotationEffect(.degrees(reduced ? 0 : (1 - pop) * -50))
                .opacity(Motion.progress(age, delay: ToastTiming.iconDelay, duration: Motion.fade, Motion.ease))
                .frame(width: stage.px(92))
                .frame(maxHeight: .infinity)
                .background(look.fill.color)
            parts {
                VStack(alignment: .leading, spacing: stage.px(3)) {
                    Text(word)
                        .font(DelosFonts.figtree(stage.tpx(16), .heavy))
                        .tracking(stage.tpx(16) * 0.18)
                        .foregroundStyle(look.fill.color)
                        .rising(age: age, delay: ToastTiming.rowAt, reduced: reduced, unit: stage.px(1))
                    CappedWidth(max: stage.px(narrow ? toastTextDuoWidth(stageWidth: stage.width, rail: stage.railWidth) : toastTextMaxWidth(stageWidth: stage.width))) {
                        Text(toast.text.keepingLines)
                            .font(DelosFonts.figtree(stage.tpx(25), .semibold))
                            .tracking(stage.tpx(25) * 0.005)
                            // Line height 1.28 em; Figtree's own is 1.2 em
                            .lineSpacing(stage.tpx(25) * (1.28 - 1.2))
                            .foregroundStyle(cardText.color)
                            .lineLimit(narrow ? max(toast.maxLines, 4) : toast.maxLines)
                            .truncationMode(.tail)
                    }
                    .rising(age: age, delay: ToastTiming.rowAt + Motion.staggerRow, reduced: reduced, unit: stage.px(1))
                }
                if let action = toast.action {
                    HStack(spacing: stage.px(10)) {
                        // Only a controller has a button for the action; a finger or a pointer presses the chip itself
                        if ControllerGlyphs.shared.kind == .controller { GlyphButton(.north, disc: cardText, ink: colors.inPalette(cardBottom)) }
                        Text(action.label)
                            .font(DelosFonts.figtree(stage.tpx(24), .heavy))
                            .foregroundStyle(mix(gold, RGBA(red: 1, green: 1, blue: 1), 0.45).color)
                            .lineLimit(1)
                    }
                    .padding(.leading, stage.px(ControllerGlyphs.shared.kind == .controller ? 8 : 22))
                    .padding(.vertical, stage.px(7))
                    .padding(.trailing, stage.px(22))
                    .background(Capsule().fill(gold.opacity(0.16).color))
                    .overlay(Capsule().strokeBorder(gold.opacity(0.6).color, lineWidth: stage.px(1.5)))
                    .scaleEffect(ToastTiming.pressScale(sinceMs: slot.pressMs.map { now - $0 } ?? -1))
                    .rising(age: age, delay: ToastTiming.rowAt + 2 * Motion.staggerRow, reduced: reduced, unit: stage.px(1))
                }
            }
            .padding(.leading, stage.px(24))
            .padding(.top, stage.px(16))
            .padding(.trailing, stage.px(toast.action != nil ? 18 : 26))
            .padding(.bottom, stage.px(20))
        }
        .fixedSize()
        .background(LinearGradient(colors: [colors.inPalette(cardTop).color, colors.inPalette(cardBottom).color], startPoint: .top, endPoint: .bottom))
        .overlay { if !reduced { sweep(age: age) } }
        .overlay(alignment: .bottomLeading) { timerLine(age: age, gold: gold) }
        .clipShape(shape)
        .overlay { shape.strokeBorder(colors.inPalette(cardRing).color, lineWidth: stage.px(1)) }
    }

    /// The drop shadow and the glow behind the card, laid out as `drawBehind` of Android's card: [size] is the canvas, which
    /// reaches beyond the card by the halo's margin on every side.
    private func drawHalos(_ context: inout GraphicsContext, size: CGSize, look: (fill: RGBA, on: RGBA), glow: Double, spread: Double, opacity: Double) {
        let unit = stage.px(1)
        let margin = unit * (ToastTiming.glowReach + 4)
        let card = CGRect(x: margin, y: margin, width: size.width - 2 * margin, height: size.height - 2 * margin)
        let radius = stage.px(Self.radius)
        // The shadow: from the card inset by `shadowInset`, dropped by `shadowDrop`; filled inside, then fading out over its reach
        if opacity > 0 {
            let inset = unit * ToastTiming.shadowInset
            let rect = card.insetBy(dx: inset, dy: inset).offsetBy(dx: 0, dy: unit * ToastTiming.shadowDrop)
            let shadowRadius = max(radius - inset, 0)
            context.fill(Path(roundedRect: rect, cornerRadius: shadowRadius), with: .color(.black.opacity(ToastTiming.shadowPeak * opacity)))
            rings(&context, rect: rect, radius: shadowRadius, reach: unit * ToastTiming.shadowReach, peak: ToastTiming.shadowPeak * opacity, color: .black, ring: unit * 2)
        }
        // The glow: rings that fade with the eased falloff, the halo spreading while the toast is shown
        if glow > 0 {
            rings(&context, rect: card, radius: radius, reach: unit * ToastTiming.glowReach * spread, peak: ToastTiming.glowPeak * glow, color: look.fill.color, ring: unit * 2)
        }
    }

    /// One-ring steps of a halo around [rect]: ring i has `peak` times the smoothstep falloff of its distance.
    private func rings(_ context: inout GraphicsContext, rect: CGRect, radius: Double, reach: Double, peak: Double, color: Color, ring: Double) {
        let steps = max(Int(reach / ring), 1)
        for i in 1...steps {
            let alpha = min(max(peak * ToastTiming.haloFalloff(Double(i) / Double(steps)), 0), 1)
            if alpha < 0.004 { continue }
            let o = Double(i) * ring - ring / 2
            context.stroke(
                Path(roundedRect: rect.insetBy(dx: -o, dy: -o), cornerRadius: radius + o),
                with: .color(color.opacity(alpha)), lineWidth: ring * 1.1)
        }
    }

    /// The light sweep: a soft band of white, tilted 12°, that crosses the card once right after it lands.
    private func sweep(age: Double) -> some View {
        let progress = Motion.progress(age, delay: ToastTiming.sweepAt, duration: ToastTiming.sweepMs, Motion.easeOut)
        let strength = sin(Double.pi * progress)
        return GeometryReader { proxy in
            let band = stage.px(190)
            LinearGradient(stops: (0...10).map { i in
                let t = Double(i) / 10
                return .init(color: .white.opacity(0.30 * 0.5 * (1 - cos(2 * Double.pi * t))), location: t)
            }, startPoint: .leading, endPoint: .trailing)
            .frame(width: band, height: proxy.size.height * 1.4)
            .rotationEffect(.degrees(12))
            .offset(x: proxy.size.width * Motion.lerp(-0.4, 1.4, progress) - band / 2, y: -proxy.size.height * 0.2)
            .opacity(strength)
        }
        .allowsHitTesting(false)
    }

    /// The timer: one thin gold line along the bottom edge that draws in from the left, then drains toward it.
    private func timerLine(age: Double, gold: RGBA) -> some View {
        GeometryReader { proxy in
            LinearGradient(colors: [mix(gold, RGBA(red: 0xB8 / 255, green: 0x78 / 255, blue: 0), 0.6).color, gold.color],
                           startPoint: .leading, endPoint: .trailing)
                .frame(width: proxy.size.width * ToastTiming.timerFraction(age: age, holdMs: slot.holdMs), height: stage.px(4))
                .frame(maxHeight: .infinity, alignment: .bottom)
        }
        .allowsHitTesting(false)
    }
}

private extension View {
    /// An element of the card that fades in and rises ``Motion/rise`` stage pixels from [delay] ms after the card
    /// started to enter.
    func rising(age: Double, delay: Double, reduced: Bool, unit: CGFloat) -> some View {
        let appear = Motion.progress(age, delay: delay, duration: Motion.rowIn, Motion.easeOut)
        return opacity(appear).offset(y: reduced ? 0 : Motion.rise * unit * (1 - appear))
    }
}
