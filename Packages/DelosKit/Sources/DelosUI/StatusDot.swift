import DelosData
import SwiftUI

/// The dot of an on / off state (Android `ui/StatusDot.kt · StatusDot`): on, `color` (the theme's online green unless a state colour of
/// ``StatusInks`` says otherwise) with its soft glow (the side menu's PC
/// dot draws the same); off, the muted text colour sunk into the background with a shadow under it and no glow, or, where a theme's off
/// controls have an edge (``DelosColors/offEdge``), that colour, flat. A change cross-fades in `Motion.fade`.
struct StatusDot: View {
    let on: Bool
    /// The diameter in stage pixels (Android `STATUS_DOT`).
    var diameter: Double = 14
    /// The lit colour (StatusDot.kt:43 `color`); nil: the theme's online green.
    var color: RGBA?
    @Environment(\.delosColors) private var colors
    @Environment(\.stage) private var stage

    var body: some View {
        let size = stage.px(diameter), color = color ?? colors.status.online, flat = colors.offEdge.alpha
        ZStack {
            // Off: the dim dot (text3 55 % into the background), its shadow a little below it, a faint light on its upper edge
            Circle().fill(Self.dim(colors).color)
                .textShadow(color: .black.opacity(0.6 * (1 - flat)), radius: size * 0.2, y: size * 0.15)
                .overlay {
                    Circle().fill(Color.white.opacity(0.1)).scaleEffect(0.7).offset(y: -size * 0.125).opacity(1 - flat)
                }
                .opacity(on ? 0 : 1)
            // On: green with its glow (Android `dotGlow`, reaching 5/6 of the radius beyond the dot)
            Circle().fill(color.color)
                .modifier(DotGlow(color: color.color.opacity(0.8), radius: size * 5 / 12))
                .opacity(on ? 1 : 0)
        }
        .frame(width: size, height: size)
        .animation(.timingCurve(0.25, 0.1, 0.25, 1, duration: Motion.fade / 1000), value: on)
        .accessibilityHidden(true)
    }

    /// The off dot's colour: the muted text colour 55 % of the way into the background (Android `lerp(text3, bg, .55f)`), or the theme's
    /// off edge.
    static func dim(_ colors: DelosColors) -> RGBA {
        let sunk = colors.text3.mixed(colors.bg, 0.55)
        return sunk.mixed(colors.offEdge.opacity(1), colors.offEdge.alpha)
    }
}

/// A quiet status line (Android `ui/StatusDot.kt · StatusLine`): the ``StatusDot`` of [on], [label], and while off the [note]
/// after it (muted). Display only: not focusable, read as one text. A narrow stage wraps the note under the label.
struct StatusLine: View {
    let on: Bool
    let label: String
    let note: String?
    @Environment(\.delosColors) private var colors
    @Environment(\.stage) private var stage

    var body: some View {
        HStack(spacing: stage.px(12)) {
            StatusDot(on: on)
            // Only as wide as its text: a frame would take the whole width and leave the dot at the screen's edge
            CappedWidth(max: stage.px(stage.width - 2 * 72 - 26)) {
                text
                    .font(DelosFonts.figtree(stage.tpx(20)))
                    .lineSpacing(stage.tpx(20) * (1.4 - 1.2))
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
                    .backdropInk()
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(note.map { "\(label). \($0)" } ?? label)
    }

    private var text: Text {
        let head = Text(label).foregroundStyle(on ? colors.text.color : colors.text2.color)
        guard let note else { return head }
        return Text("\(head)\(Text("  ·  \(note)").foregroundStyle(colors.onBackdrop.text3.color))")
    }
}

/// The state a check shows: fine, on the edge, a problem, or still being checked (``StatusInks`` ok / warn / bad / warn pulsing;
/// StatusDot.kt:105-106).
enum StatusTone {
    case ok, warn, bad, busy

    /// The tone's text colour on the theme's surfaces (a result sentence beside its ``ToneDot``; StatusDot.kt:141-146).
    func color(_ status: StatusInks) -> RGBA {
        switch self {
        case .ok: status.ok
        case .warn, .busy: status.warn
        case .bad: status.bad
        }
    }
}

/// A lit ``StatusDot`` in [tone]'s state colour (StatusDot.kt:107-120 `ToneDot`); while ``StatusTone/busy`` it pulses 0.3 to 1
/// over 700 ms (a loader that something is being checked), steady with reduced motion.
struct ToneDot: View {
    let tone: StatusTone
    @Environment(\.delosColors) private var colors
    @Environment(\.reducedMotion) private var reduceMotion
    @State private var dim = false

    var body: some View {
        let pulses = tone == .busy && !reduceMotion
        StatusDot(on: true, color: tone.color(colors.status))
            // The pulse alone repeats: a place changing while it runs would swing for ever with it
            .animation(pulses ? .timingCurve(0.25, 0.1, 0.25, 1, duration: 0.7).repeatForever(autoreverses: true).atEffectPace() : nil) {
                $0.opacity(pulses && dim ? 0.3 : 1)
            }
            .onAppear { dim = true }
    }
}

/// A result in a help box as a pill (StatusDot.kt:122-139 `StatusPill`): the ``ToneDot`` of [tone] and [label]. Display only,
/// read as one text.
struct StatusPill: View {
    let tone: StatusTone
    let label: String
    @Environment(\.delosColors) private var colors
    @Environment(\.stage) private var stage

    var body: some View {
        HStack(spacing: stage.px(10)) {
            ToneDot(tone: tone)
            Text(label)
                .font(DelosFonts.figtree(stage.tpx(17), .semibold))
                .foregroundStyle(colors.text.color)
        }
        .padding(.horizontal, stage.px(16))
        .padding(.vertical, stage.px(8))
        .background {
            GlassShape(Capsule(), tint: colors.surface2, role: .badge)
                .overlay(Capsule().strokeBorder(colors.line.color, lineWidth: stage.px(1)))
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(label)
    }
}

extension GpuFitState {
    /// The row dot's and help pill's state of a benchmark result (NativeSettings.kt:389-393 `tone`).
    var tone: StatusTone {
        switch self {
        case .fits: .ok
        case .edge: .warn
        case .tooSlow: .bad
        case .testing: .busy
        }
    }
}

/// The background benchmark's result in a help box (NativeSettings.kt `GpuFitHelp`, owner 2026-12-13): a pill that says the
/// device was tested (or is being tested, its dot pulsing), then the result in the same state colour.
struct GpuFitHelp: View {
    let note: GpuFitNote
    @Environment(\.delosColors) private var colors
    @Environment(\.stage) private var stage

    var body: some View {
        VStack(alignment: .leading, spacing: stage.px(10)) {
            StatusPill(tone: note.state.tone, label: L(note.state == .testing ? "settings_gpu_fit_testing" : "settings_gpu_fit_tested"))
            Text(note.text)
                .font(DelosFonts.figtree(stage.tpx(20)))
                .lineSpacing(stage.tpx(20) * (1.4 - 1.2))
                .foregroundStyle(note.state.tone.color(colors.status).color)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    /// The extra gap above the result where it sits between the icon disc and the title of a wide help panel (GPU_FIT_HELP_GAP).
    static let gap = 14.0
}
