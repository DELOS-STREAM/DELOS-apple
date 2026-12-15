import DelosData
import DelosInput
import DelosMedia
import SwiftUI

/// The device benchmark (owner, 2026-12-14; Android `DeviceBenchmarkScreen.kt`, prototype `build/bench-proto/a.html`, variant A):
/// a calm page in the intro's look while DELOS measures DELOS Pearl and DELOS Tide (``GpuFitRunner/runDeviceBenchmark(stop:onProgress:)``),
/// then the result in two slides (prototype `f.html`, variant F2): the result per stream size with Run again, then "Your device"
/// with OK. L1 / R1 (or a dot) move between the slides, L2 / R2 the result's frame rate; B (Menu on the Siri Remote) skips from
/// either slide (a run in progress stops); OK and B go back where the page was opened from. Once shown, the start does not offer it
/// again for this benchmark revision. The page moves little while measuring, so it costs the measured chip next to nothing;
/// Apple TV or reduced motion shows it still (no motes, no breath).
struct DeviceBenchmarkScreen: View {
    let focus: FocusModel
    let navigator: Navigator
    let actions: ShellActions
    @State private var owner = InputOwner()
    @State private var runKey = 0
    @State private var phase = Phase.running
    /// The share of the run done, moved on a whole size at a time (the ring shows it; DeviceBenchmarkScreen.kt:110-111).
    @State private var ring = RingSteps()
    @State private var label = ""
    @State private var secondsLeft: Int?
    @State private var stop = DeviceBenchmarkStop()
    /// A finished run waits here until the ring has filled (owner, 2026-12-14: the result must not cut its last move short).
    @State private var finished: DeviceBenchmarkOutcome?
    /// The frame rate the result is shown for (owner, 2026-12-14; DeviceBenchmarkScreen.kt:306-332): the profile's at first, L2 and
    /// R2 or a tap switch it; the costs are measured once, so switching only recounts them.
    @State private var shownFps = 60
    /// The result's slide: 0 the result, 1 the device it ran on (F2).
    @State private var slide = 0
    @Environment(\.stage) private var stage
    @Environment(\.reducedMotion) private var reducedMotion

    private final class InputOwner {}

    /// Where the page is: measuring, its result, or it could not run (DeviceBenchmarkScreen.kt:91-95 `BenchPhase`).
    enum Phase {
        case running
        case done(DeviceBenchmarkOutcome)
        case cannot
    }

    static let continueID = "bench-continue"
    static let againID = "bench-again"
    /// How far a slide reaches below its place, so its buttons' focus ring and glow (offset 30, blur 80, the press's 1.6×) stay whole
    /// while the slide fades; the buttons stay where they are (DeviceBenchmarkScreen.kt `SLIDE_OVERFLOW`).
    private static let slideOverflow = 150.0

    var body: some View {
        ZStack {
            Group {
                switch phase {
                case .running:
                    DeviceBenchmarkRunning(ring: ring, label: label, secondsLeft: secondsLeft) {
                        guard let outcome = finished else { return }
                        finished = nil
                        shownFps = DeviceBenchmarkDone.ownFps(outcome)
                        phase = .done(outcome)
                        place(Self.againID)
                    }
                case .done(let outcome):
                    // The dots stay; the slides glide between them like the tutorial's pages (owner, 2026-12-14: no plain switch,
                    // either way; DeviceBenchmarkScreen.kt `DonePage`). Both slides fill the same height (owner, 2026-12-14): the dots
                    // stay at the top, the titles start at one line and the buttons end at one line, so nothing jumps; nothing is
                    // clipped while they glide
                    VStack(spacing: 0) {
                        DeviceBenchmarkSlideDots(slide: slide, onSlide: show)
                        ZStack(alignment: .top) {
                            Group {
                                if slide == 1 {
                                    DeviceDetailsPage(
                                        title: L("device_details_your_device"), note: L("device_details_benchmark_note"),
                                        details: DeviceDetails.read(), focus: focus, onOk: leave, fill: true)
                                } else {
                                    DeviceBenchmarkDone(outcome: outcome, shown: shownFps, focus: focus, onFrameRate: { rate in
                                        guard rate != shownFps else { return }
                                        shownFps = rate
                                        actions.feedback?.play(.tab)
                                    }, onAgain: { runKey += 1 })
                                }
                            }
                            // The buttons stand on the slide's bottom edge: the fading slide reaches past it, so nothing bounded
                            // by the slide cuts their focus ring and glow (owner, 2026-12-14: the button looked cut off)
                            .padding(.bottom, stage.px(Self.slideOverflow))
                            .id(slide)
                            // Two slides: the device slide is always reached forward, the result always back
                            .transition(.pageSlide(forward: { slide == 1 }, reduced: reducedMotion))
                        }
                        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
                        // The slides' room below takes no place: the buttons end where they did
                        .padding(.bottom, -stage.px(Self.slideOverflow))
                        .padding(.top, stage.px(22))
                    }
                    .frame(maxHeight: .infinity, alignment: .top)
                case .cannot: DeviceBenchmarkCannot(focus: focus, onContinue: leave)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            // The content area (L1–L3): the top edge above, the page's own hint bar below, the buttons' focus ring counted (owner,
            // 2026-12-14: Run again stood against the hints; DeviceBenchmarkScreen.kt `contentArea(EDGE, PAGE_HINT_BAR, reach)`)
            .contentAreaPadding(.edge, .pageHintBar, reach: FocusSpacing.pillReach())
            PageHintBar(hints: ShellHints.adapt(hints, to: ControllerGlyphs.shared.kind, remote: ControllerGlyphs.shared.remote),
                        note: note) { _ in back() }
        }
        .entranceScope()
        .onAppear {
            GpuFitStore().markDeviceBenchmarkSeen()
            navigator.takeInput(owner) { command in handle(command) }
        }
        .onDisappear {
            stop.stop()
            navigator.releaseInput(owner)
        }
        .task(id: runKey) { await run() }
    }

    /// The benchmark, its progress on the page, then its result (DeviceBenchmarkScreen.kt:117-137).
    private func run() async {
        ring.reset()
        finished = nil
        phase = .running
        slide = 0
        secondsLeft = nil
        let stop = DeviceBenchmarkStop()
        self.stop = stop
        let started = Date()
        let outcome = await GpuFitRunner.shared.runDeviceBenchmark(stop: stop) { span, step, size in
            guard !stop.stopped else { return }
            let share = span.lowerBound
            let elapsed = Date().timeIntervalSince(started)
            // The ring moves on once a whole size is measured (and after the warm-up and the heat check), so each move has time to
            // finish and rest before the next (owner, 2026-12-14); the line under it names every step
            if step == .pearl || step == .heat { ring.target = share }
            label = L("device_benchmark_step_line", Self.stepName(step), "\(size.streamWidth) × \(size.streamHeight)", // l10n-ignore: a resolution's numbers
                      L(size.tenBit ? "device_benchmark_hdr_short" : "device_benchmark_sdr_short"))
            secondsLeft = share > 0.05 ? Int((elapsed / share * (1 - share)).rounded()) : nil
        }
        guard !stop.stopped else { return }
        guard let outcome else {
            phase = .cannot
            place(Self.continueID)
            return
        }
        // The Done page shows once the ring has filled (``DeviceBenchmarkRunning``'s `onFull`)
        finished = outcome
        ring.target = 1
    }

    /// Focuses [id] once its item has appeared (the result's parts register a moment after the page changes).
    private func place(_ id: String) {
        Task {
            for _ in 0..<40 where focus.focused != AnyHashable(id) {
                focus.focus(id)
                try? await Task.sleep(for: .milliseconds(50))
            }
        }
    }

    private static func stepName(_ step: GpuFit.Step) -> String {
        switch step {
        case .warmup: L("device_benchmark_step_warmup")
        case .pearl: L("title_sgsr")
        case .tide: L("title_frame_generation")
        case .present: L("device_benchmark_step_present")
        case .heat: L("device_benchmark_step_heat")
        }
    }

    /// The result's slide `index` (L1 / R1, a dot), its button focused: OK on the device, Run again on the result.
    private func show(_ index: Int) {
        guard index != slide else { return }
        slide = index
        place(index == 1 ? DeviceDetailsPage.okID : Self.againID)
    }

    /// B and the hint bar's B leave from either slide (owner, 2026-12-14: no Back on the device slide; DeviceBenchmarkScreen.kt:166).
    private func back() { leave() }

    /// OK, B or Continue where nothing comes after: a run in progress stops, the page goes back where it was opened from.
    private func leave() {
        stop.stop()
        actions.feedback?.play(.back)
        actions.deviceBenchmarkDone()
    }

    /// B skips; on the result L1 / R1 move between the slides and L2 / R2 the frame rate (on the result slide only); the menu
    /// buttons and Y do nothing here; the directions and A are the focused button's (DeviceBenchmarkScreen.kt:310-332).
    private func handle(_ command: MenuCommand) -> Bool {
        switch command {
        case .back:
            back()
            return true
        case .previousTab, .nextTab:
            if case .done = phase {
                let next = min(max(slide + (command == .nextTab ? 1 : -1), 0), DeviceBenchmarkSlideDots.count - 1)
                if next != slide {
                    show(next)
                    actions.feedback?.play(.tab)
                }
            }
            return true
        case .previousSubTab, .nextSubTab:
            if slide == 0 { stepFrameRate(command == .nextSubTab ? 1 : -1) }
            return true
        case .menu, .options, .toastAction, .mute: return true
        case .up, .down, .left, .right, .accept: return false
        }
    }

    /// L2 / R2 on the result: the previous or the next frame rate, stopping at the ends (DeviceBenchmarkScreen.kt:319-325).
    private func stepFrameRate(_ direction: Int) {
        guard case .done(let outcome) = phase else { return }
        let rates = DeviceBenchmarkDone.frameRates(outcome)
        let index = min(max((rates.firstIndex(of: shownFps) ?? 0) + direction, 0), rates.count - 1)
        guard rates[index] != shownFps else { return }
        shownFps = rates[index]
        actions.feedback?.play(.tab)
    }

    private var hints: [Hint] {
        let skip = Hint(button: .pad(.east), label: L("device_benchmark_skip"), tappable: true)
        return switch phase {
        case .running: [skip]
        case .done where slide == 1:
            [Hint(button: .pad(.leftShoulder), label: L("device_benchmark_results")), Hint(button: .pad(.south), label: L("device_details_ok"))]
        case .done: [Hint(button: .pair(.leftTrigger, .rightTrigger), label: L("device_benchmark_frame_rate")),
                     Hint(button: .pad(.rightShoulder), label: L("device_details_your_device")),
                     Hint(button: .pad(.south), label: L("shell_hint_select"), keep: .redundant), skip]
        case .cannot: [Hint(button: .pad(.south), label: L("device_benchmark_continue"))]
        }
    }

    private var note: String? {
        switch phase {
        case .running: L("device_benchmark_note_running")
        case .done: slide == 1 ? L("device_details_benchmark_footer") : nil
        case .cannot: nil
        }
    }
}

/// Apple TV shows the page still, as Android's TV does (DeviceBenchmarkScreen.kt:156).
private enum DeviceBenchmarkLook {
    #if os(tvOS)
    static let tv = true
    #else
    static let tv = false
    #endif

    /// The orbit's radius in the 500 px box, as in the prototype (DeviceBenchmarkScreen.kt:150 `RING_R`).
    static let ringRadius = 226.0
    /// The mark's slow breath and the motes' turn (the prototype's `--d-breathe` and 9 to 25 s orbits).
    static let breatheSeconds = 2.4, moteTurnSeconds = 20.0
    /// The result's parts rise in one after another, 80 ms apart (the prototype's `.rise` delays).
    static let entranceStep = 80.0
    /// A stream that never chose a frame rate is measured as 60 fps.
    static let defaultFPS = 60.0
}

/// A dust mote on a slow orbit (DeviceBenchmarkScreen.kt:367).
private struct Mote {
    let radius: Double, size: Double, alpha: Double, speed: Double, phase: Double, warm: Bool

    /// The prototype's 26 motes from its fixed seed: radius 150 to 260 px, 1.5 to 5 px, warm (accent) about a third of them
    /// (DeviceBenchmarkScreen.kt:370-386).
    static let all: [Mote] = {
        var s: UInt64 = 9
        func rnd() -> Double {
            s = (s &* 1_664_525 &+ 1_013_904_223) & 0xFFFF_FFFF
            return Double(s) / 4_294_967_296
        }
        return (0..<26).map { _ in
            let warm = rnd() < 0.35
            let size = 1.5 + rnd() * 3.5
            let period = 9 + rnd() * 16
            let phase = rnd() * 360
            let radius = 150 + rnd() * 110
            let alpha = 0.25 + rnd() * 0.6
            return Mote(radius: radius, size: size, alpha: alpha, speed: 20 / period, phase: phase, warm: warm)
        }
    }()
}

/// The ring's progress, moved step by step (owner, 2026-12-14; DeviceBenchmarkScreen.kt:200-225): when ``target`` grows the arc
/// moves on to it on the design system's step spring (``StepSpring``, ``Motion/stepStiffness``), slow, overshooting a little and
/// settling back. A move always runs to its end and rests ``rest`` before the next one starts (never redirected halfway); targets
/// set meanwhile are joined into that next move.
@MainActor @Observable
final class RingSteps {
    /// The share of the run the ring is to show (0 to 1); set by the benchmark's progress.
    var target = 0.0
    private var move = StepSpring(from: 0, to: 0)
    private var start: Date?

    /// After a move the ring rests at least this long before the next one (`STEP_REST_MS`).
    static let rest: Duration = .milliseconds(400)

    /// The arc at `date`.
    func value(at date: Date) -> Double {
        guard let start else { return move.to }
        return move.position(date.timeIntervalSince(start))
    }

    /// Moves the ring to each new target until the task is cancelled; `still` (reduced motion, Apple TV) jumps there. `onFull`
    /// runs once the ring has reached 1.
    func drive(still: Bool, onFull: @MainActor () -> Void) async {
        while !Task.isCancelled {
            let next = target
            guard next > move.to else {
                try? await Task.sleep(for: .milliseconds(50))
                continue
            }
            move = StepSpring(from: move.to, to: next)
            if still {
                start = nil
            } else {
                start = Date()
                try? await Task.sleep(for: .seconds(move.duration))
                start = nil
                try? await Task.sleep(for: Self.rest)
            }
            if move.to >= 1, !Task.isCancelled { onFull() }
        }
    }

    /// Back to an empty ring (Run again).
    func reset() {
        target = 0
        move = StepSpring(from: 0, to: 0)
        start = nil
    }
}

/// A move of ``RingSteps`` on the step spring (Compose's `spring(STEP_DAMPING, STEP_STIFFNESS)`, mass 1, from rest): it ends when
/// its envelope is within ``settled`` of the target (Compose's duration estimate with `visibilityThreshold` `RING_SETTLED`; the
/// default 0.01 would end it a whole percent early, a visible snap on its way back from the overshoot).
struct StepSpring {
    let from: Double, to: Double

    /// The spring ends this close to its target (a share of the ring, well under a pixel; `RING_SETTLED`).
    static let settled = 0.0001

    private static let omega = Motion.stepStiffness.squareRoot(), zeta = Motion.stepDamping
    private static let damped = omega * (1 - zeta * zeta).squareRoot()

    /// The seconds the move takes.
    var duration: Double {
        let c1 = from - to, c2 = Self.zeta * Self.omega * c1 / Self.damped
        let reach = abs(c1) + abs(c2)
        guard reach > Self.settled else { return 0 }
        return log(reach / Self.settled) / (Self.zeta * Self.omega)
    }

    /// The position `t` seconds into the move.
    func position(_ t: Double) -> Double {
        guard t < duration else { return to }
        let c1 = from - to, c2 = Self.zeta * Self.omega * c1 / Self.damped
        return to + exp(-Self.zeta * Self.omega * t) * (c1 * cos(Self.damped * t) + c2 * sin(Self.damped * t))
    }
}

/// Measuring: the mark in an orbit ring that fills with the progress, the kicker, the step, a thin bar and the time left
/// (DeviceBenchmarkScreen.kt:190-260 `RunningPage`). The bar and the percentage follow the ring.
private struct DeviceBenchmarkRunning: View {
    let ring: RingSteps
    let label: String
    let secondsLeft: Int?
    let onFull: @MainActor () -> Void
    @Environment(\.delosColors) private var colors
    @Environment(\.stage) private var stage
    @Environment(\.reducedMotion) private var reducedMotion

    var body: some View {
        let still = reducedMotion || DeviceBenchmarkLook.tv
        TimelineView(.animation(paused: still)) { timeline in
            let t = timeline.date.timeIntervalSinceReferenceDate
            let spin = still ? 0 : (t / DeviceBenchmarkLook.moteTurnSeconds).truncatingRemainder(dividingBy: 1) * 360
            let breathe = still ? 1 : 1 + 0.03 * (0.5 - 0.5 * cos(Double.pi * t / DeviceBenchmarkLook.breatheSeconds))
            page(done: min(1, max(0, ring.value(at: timeline.date))), spin: spin, breathe: breathe, still: still)
        }
        .task(id: still) { await ring.drive(still: still, onFull: onFull) }
        .accessibilityElement(children: .combine)
    }

    private func page(done: Double, spin: Double, breathe: Double, still: Bool) -> some View {
        VStack(spacing: 0) {
            ZStack {
                orbit(spin: spin, still: still, done: done)
                LogoMark(size: 240).scaleEffect(breathe)
            }
            .frame(width: stage.px(500), height: stage.px(500))
            .offset(y: stage.px(-40))
            Text(L("device_benchmark_title").uppercased(with: .current))
                .font(DelosFonts.figtree(stage.tpx(26), .semibold))
                .tracking(stage.tpx(26) * 0.32)
                .foregroundStyle(colors.accent.color)
                .offset(y: stage.px(-34))
            HStack(spacing: stage.px(16)) {
                ToneDot(tone: .busy)
                Text(label)
                    .font(DelosFonts.figtree(stage.tpx(32), .medium))
                    .foregroundStyle(colors.text.color)
                    .lineLimit(1)
            }
            .frame(height: stage.px(44))
            .offset(y: stage.px(-12))
            // A progress track: a flat fill, not glass (docs/ARCHITECTURE.md, "Glass")
            Capsule().fill(colors.surface3.color)
                .overlay(alignment: .leading) {
                    Capsule()
                        .fill(LinearGradient(colors: [colors.accent.color, colors.accent2.color], startPoint: .leading, endPoint: .trailing))
                        .frame(width: stage.px(640 * done))
                }
                .frame(width: stage.px(640), height: stage.px(6))
                .offset(y: stage.px(16))
            HStack {
                Text(L("device_benchmark_percent", Int((done * 100).rounded())))
                Spacer(minLength: 0)
                Text(secondsLeft.map { $0 > 0 ? L("device_benchmark_left", $0) : L("device_benchmark_finishing") } ?? "")
            }
            .font(DelosFonts.figtree(stage.tpx(22)))
            .foregroundStyle(colors.text3.color)
            .frame(width: stage.px(640))
            .offset(y: stage.px(30))
        }
    }

    /// The motes (none when still), the ring, the arc from the lower left with its head dot (DeviceBenchmarkScreen.kt:165-190).
    private func orbit(spin: Double, still: Bool, done: Double) -> some View {
        let accent = colors.accent, accent2 = colors.accent2, line = colors.line
        return Canvas { context, size in
            let k = min(size.width, size.height) / 500
            let center = CGPoint(x: size.width / 2, y: size.height / 2)
            let r = DeviceBenchmarkLook.ringRadius * k
            func dot(_ at: CGPoint, _ radius: Double, _ color: RGBA) {
                context.fill(Path(ellipseIn: CGRect(x: at.x - radius, y: at.y - radius, width: 2 * radius, height: 2 * radius)), with: .color(color.color))
            }
            if !still {
                for mote in Mote.all {
                    let a = (spin * mote.speed + mote.phase).truncatingRemainder(dividingBy: 360) * .pi / 180
                    let at = CGPoint(x: center.x + cos(a) * mote.radius * k, y: center.y + sin(a) * mote.radius * k)
                    // A cool mote: the accent at 35 % over white
                    let tint = mote.warm ? accent : RGBA(red: 1 - 0.35 * (1 - accent.red), green: 1 - 0.35 * (1 - accent.green),
                                                         blue: 1 - 0.35 * (1 - accent.blue))
                    dot(at, mote.size * 1.6 * k, tint.opacity(mote.alpha * 0.4))
                    dot(at, mote.size / 2 * k, tint.opacity(mote.alpha))
                }
            }
            context.stroke(Path(ellipseIn: CGRect(x: center.x - r, y: center.y - r, width: 2 * r, height: 2 * r)),
                           with: .color(line.color), lineWidth: 2 * k)
            let sweep = 360 * done
            if sweep > 0 {
                var arc = Path()
                arc.addArc(center: center, radius: r, startAngle: .degrees(135), endAngle: .degrees(135 + sweep), clockwise: false)
                context.stroke(arc, with: .linearGradient(Gradient(colors: [accent.color, accent2.color]),
                                                          startPoint: CGPoint(x: 0, y: size.height), endPoint: CGPoint(x: size.width, y: 0)),
                               style: StrokeStyle(lineWidth: 5 * k, lineCap: .round))
            }
            let head = (135 + sweep) * .pi / 180
            let at = CGPoint(x: center.x + cos(head) * r, y: center.y + sin(head) * r)
            dot(at, 16 * k, accent2.opacity(0.25))
            dot(at, 6 * k, RGBA(red: 1, green: 1, blue: 1))
        }
    }
}

/// The result's first slide, under the page dots (F2, in place of the mark): "Benchmark done", the stream it was measured for, the
/// frame rate tabs (L2 / R2), a glass table per size, HDR and heat, and Run again; R1 is the device slide (DeviceBenchmarkScreen.kt
/// `ResultSlide`).
private struct DeviceBenchmarkDone: View {
    let outcome: DeviceBenchmarkOutcome
    /// The frame rate the result is shown for (one of ``frameRates(_:)``).
    let shown: Int
    let focus: FocusModel
    let onFrameRate: (Int) -> Void
    let onAgain: () -> Void
    @Environment(\.delosColors) private var colors
    @Environment(\.stage) private var stage

    /// The profile's frame rate (a stream that never chose one is measured as 60 fps).
    static func ownFps(_ outcome: DeviceBenchmarkOutcome) -> Int { Int((outcome.stream?.fps ?? DeviceBenchmarkLook.defaultFPS).rounded()) }

    /// The frame rates the result offers (``DeviceBenchmark/frameRates(own:refreshHz:)``).
    static func frameRates(_ outcome: DeviceBenchmarkOutcome) -> [Int] {
        DeviceBenchmark.frameRates(own: ownFps(outcome), refreshHz: outcome.display.refreshHz)
    }

    private var fps: Double { Double(shown) }
    private var multiplier: Int { max(2, outcome.stream?.frameGenerationMultiplier ?? 2) }

    var body: some View {
        let store = GpuFitStore()
        let refresh = outcome.display.refreshHz
        let rates = Self.frameRates(outcome)
        let own = Self.ownFps(outcome)
        let rows = DeviceBenchmark.rows(outcome.plan, costs: outcome.result.costs, fps: fps, refreshHz: refresh, multiplier: multiplier,
                                        choices: rates) { store.base(tenBit: $0) }
        let note = L("device_benchmark_done_note", shown, Int(refresh.rounded()), String(format: "%.1f", locale: .current, 1000 / fps))
        // Every size in SDR and, when measured, HDR (owner, 2026-12-14, prototype E1: SDR above HDR in each cell)
        let twoRanges = rows.contains { $0.hdr != nil }
        // Wider than the prototype's 300 + 3 × 270 (room for the size and its "Your setting" tag); two ranges per cell take a tag
        // each: wider result columns, the size column as narrow as its tag allows; narrower result columns on a compact stage
        // (DeviceBenchmarkScreen.kt:310-316)
        let first = twoRanges ? 300.0 : 380.0
        let column = min(twoRanges ? 320 : 290, (stage.width - 2 * HomeCompact.side - 80 - first) / 3)
        let step = DeviceBenchmarkLook.entranceStep
        // The heading, the table and the buttons spread over the slide's height, like the device slide's (DeviceDetailsPage fill)
        VStack(spacing: 0) {
          VStack(spacing: 0) {
            Text(L("device_benchmark_done"))
                .font(DelosFonts.unbounded(stage.tpx(56)))
                .tracking(-stage.tpx(56) * 0.01)
                .foregroundStyle(colors.text.color)
                .multilineTextAlignment(.center)
                .accessibilityAddTraits(.isHeader)
                .staggerEntrance(index: 0, base: 0, step: step)
            Text(shown == own ? note : note + " " + L("device_benchmark_your_fps", own))
                .font(DelosFonts.figtree(stage.tpx(24)))
                .foregroundStyle(colors.text2.color)
                .multilineTextAlignment(.center)
                .padding(.top, stage.px(10))
                .staggerEntrance(index: 1, base: 0, step: step)
            // The settings' tab row with L2 / R2 badges and the gliding selection (owner, 2026-12-14: the same look as everywhere else)
            TabRow(tabs: rates.map { TabSpec(id: $0, icon: nil, label: L("device_benchmark_fps", $0)) }, selected: shown, focus: focus,
                   focusID: { "bench-fps-\($0)" }, left: 0, right: stage.width, buttons: (.leftTrigger, .rightTrigger)) { onFrameRate($0) }
                .padding(.top, stage.px(22))
                .staggerEntrance(index: 2, base: 0, step: step)
          }
          Spacer(minLength: stage.px(22))
          VStack(spacing: 0) {
            table(rows, first: first, column: column, twoRanges: twoRanges)
                .staggerEntrance(index: 2, base: 0, step: step)
            HStack(spacing: stage.px(40)) {
                let heat = outcome.result.heat
                if heat <= DeviceBenchmark.heatHolds {
                    extra(.ok, L("device_benchmark_heat_holds"))
                } else {
                    extra(.warn, L("device_benchmark_heat_slower", Int(((heat - 1) * 100).rounded())))
                }
            }
            .padding(.top, stage.px(22))
            .staggerEntrance(index: 3, base: 0, step: step)
          }
          Spacer(minLength: stage.px(36))
            HStack(spacing: stage.px(24)) {
                // No button glyph in the pills (owner, 2026-12-14): the hint bar names A and B; no Continue, R1 is the device slide
                FocusItem(id: DeviceBenchmarkScreen.againID, model: focus, action: onAgain) { focused in
                    PillButton(label: L("device_benchmark_again"), icon: Symbols.refresh, focused: focused)
                }
            }
            .tvFocusSection()
            .popEntrance(index: 4, base: 0, step: step)
        }
        .frame(maxHeight: .infinity)
    }

    private func table(_ rows: [DeviceBenchmark.Row], first: Double, column: Double, twoRanges: Bool) -> some View {
        let shape = RoundedRectangle(cornerRadius: stage.px(34), style: .continuous)
        let head = DelosFonts.figtree(stage.tpx(22), .semibold)
        return VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 0) {
                Text(L("device_benchmark_stream_size")).font(head).foregroundStyle(colors.text2.color)
                    .frame(width: stage.px(first), alignment: .leading)
                ForEach([(Symbols.delosPearl, "title_sgsr"), (Symbols.delosTide, "title_frame_generation"), (Symbols.upscaler, "device_benchmark_both")],
                        id: \.1) { icon, name in
                    HStack(spacing: stage.px(14)) {
                        SymbolView(symbol: icon, size: 28, color: colors.accent2)
                        Text(L(name)).font(head).foregroundStyle(colors.text2.color).lineLimit(1)
                    }
                    .frame(width: stage.px(column), alignment: .leading)
                }
            }
            .frame(height: stage.px(58))
            ForEach(rows, id: \.size.key) { row in
                Rectangle().fill(colors.line.color).frame(width: stage.px(first + 3 * column), height: stage.px(1))
                HStack(spacing: 0) {
                    // The own tag under the size (owner, 2026-12-14: beside it, it was squeezed against the first result)
                    VStack(alignment: .leading, spacing: stage.px(6)) {
                        Text(verbatim: "\(row.size.streamWidth) × \(row.size.streamHeight)")
                            .font(DelosFonts.figtree(stage.tpx(26), .semibold))
                            .foregroundStyle(colors.text.color)
                            .lineLimit(1)
                            .fixedSize()
                        if row.own {
                            let own = L("device_benchmark_your_setting")
                            // The own row names its range when the table shows both
                            tag(twoRanges && outcome.plan.own?.tenBit == true ? own + " · " + L("device_benchmark_hdr_short") : own) // l10n-ignore: a separator
                        }
                    }
                    .frame(width: stage.px(first), alignment: .leading)
                    if let hdr = row.hdr {
                        ForEach(0..<3, id: \.self) { index in
                            let (sdr, high) = [(row.pearl, hdr.pearl), (row.tide, hdr.tide), (row.both, hdr.both)][index]
                            VStack(alignment: .leading, spacing: stage.px(8)) {
                                ForEach([("device_benchmark_sdr_short", sdr), ("device_benchmark_hdr_short", high)], id: \.0) { range, value in
                                    HStack(spacing: stage.px(10)) {
                                        tag(L(range), small: true)
                                        cell(value, width: column - Self.rangeTag - 10, small: true)
                                    }
                                }
                            }
                            .frame(width: stage.px(column), alignment: .leading)
                        }
                    } else {
                        ForEach([row.pearl, row.tide, row.both].indices, id: \.self) { index in
                            cell([row.pearl, row.tide, row.both][index], width: column)
                        }
                    }
                }
                .frame(height: stage.px(twoRanges ? 104 : 80))
            }
        }
        .padding(.horizontal, stage.px(40))
        .padding(.vertical, stage.px(16))
        .background {
            GlassShape(shape, tint: colors.surface, role: .panel)
                .overlay(shape.strokeBorder(colors.line.color, lineWidth: stage.px(1)))
        }
    }

    /// The SDR / HDR tag's least width in a two-range cell (it grows to fit its text; DeviceBenchmarkScreen.kt:392 `RANGE_TAG`).
    private static let rangeTag = 52.0

    /// A small pill tag (the own size's "Your setting", a cell's SDR / HDR; DeviceBenchmarkScreen.kt:395-401 `Tag`): nested in the
    /// glass card, a flat fill, not glass in glass.
    private func tag(_ text: String, small: Bool = false) -> some View {
        Text(text)
            .font(DelosFonts.figtree(stage.tpx(16), .semibold))
            .foregroundStyle(colors.text2.color)
            .lineLimit(1)
            .fixedSize()
            .padding(.horizontal, stage.px(small ? 8 : 12))
            .padding(.vertical, stage.px(3))
            .frame(minWidth: small ? stage.px(Self.rangeTag) : nil)
            .background(Capsule().fill(colors.surface3.color))
    }

    /// One result: its dot, its word in the dot's colour and the milliseconds, smaller in a two-range cell
    /// (DeviceBenchmarkScreen.kt:403-420 `ResultCell`).
    private func cell(_ cell: DeviceBenchmark.Cell, width: Double, small: Bool = false) -> some View {
        let tone = cell.fit.tone
        return HStack(spacing: stage.px(small ? 10 : 14)) {
            ToneDot(tone: tone)
            Text(word(cell)).font(DelosFonts.figtree(stage.tpx(small ? 21 : 24), .medium)).foregroundStyle(tone.color.color).lineLimit(1)
                .fixedSize()
            if let ms = cell.ms, cell.fit != .tooSlow || cell.maxFps == nil {
                Text(L("device_benchmark_ms", String(format: "%.1f", locale: .current, ms)))
                    .font(DelosFonts.figtree(stage.tpx(small ? 17 : 19)))
                    .foregroundStyle(colors.text3.color)
                    .lineLimit(1)
                    .fixedSize()
            }
            // What helps: the highest frame rate offered where it fits
            if let max = cell.maxFps {
                Text(L("device_benchmark_max_fps", max))
                    .font(DelosFonts.figtree(stage.tpx(small ? 17 : 19), .semibold))
                    .foregroundStyle(colors.text2.color)
                    .lineLimit(1)
                    .fixedSize()
            }
        }
        .frame(width: stage.px(width), alignment: .leading)
    }

    private func extra(_ tone: StatusTone, _ text: String) -> some View {
        HStack(spacing: stage.px(12)) {
            ToneDot(tone: tone)
            Text(text).font(DelosFonts.figtree(stage.tpx(22))).foregroundStyle(colors.text2.color)
        }
    }

    private func word(_ cell: DeviceBenchmark.Cell) -> String {
        if cell.ms == nil { return L("device_benchmark_no_room") }
        return switch cell.fit {
        case .fits: L("device_benchmark_fits")
        case .edge: L("device_benchmark_edge")
        case .tooSlow: L("device_benchmark_too_slow")
        }
    }
}

/// It could not run (no Metal device for DELOS Pearl and DELOS Tide): the mark dimmed, why, and Continue
/// (DeviceBenchmarkScreen.kt:315-336 `CannotPage`).
private struct DeviceBenchmarkCannot: View {
    let focus: FocusModel
    let onContinue: () -> Void
    @Environment(\.delosColors) private var colors
    @Environment(\.stage) private var stage

    var body: some View {
        let step = DeviceBenchmarkLook.entranceStep
        VStack(spacing: 0) {
            LogoMark(size: 240).opacity(0.7)
            Text(L("device_benchmark_cannot"))
                .font(DelosFonts.unbounded(stage.tpx(56)))
                .tracking(-stage.tpx(56) * 0.01)
                .foregroundStyle(colors.text.color)
                .accessibilityAddTraits(.isHeader)
                .padding(.top, stage.px(30))
                .staggerEntrance(index: 0, base: 0, step: step)
            Text(L("device_benchmark_cannot_note"))
                .font(DelosFonts.figtree(stage.tpx(26)))
                .foregroundStyle(colors.text2.color)
                .lineSpacing(stage.tpx(26 * 0.4))
                .frame(maxWidth: stage.px(1000))
                .padding(.top, stage.px(14))
                .staggerEntrance(index: 1, base: 0, step: step)
            FocusItem(id: DeviceBenchmarkScreen.continueID, model: focus, action: onContinue) { focused in
                PillButton(label: L("device_benchmark_continue"), icon: Symbols.arrowForward, primary: true, focused: focused)
            }
            .padding(.top, stage.px(48))
            .staggerEntrance(index: 2, base: 0, step: step)
        }
        .multilineTextAlignment(.center)
    }
}

/// The result's two slides as page dots (prototype F2 `.f-dots`; DeviceBenchmarkScreen.kt `SlideDots`): a glass pill with a line,
/// a dot per slide, the current one a gold bar that widens on a spring, between the settings' L1 / R1 badges (they move between
/// the slides); a tap on a dot goes to its slide.
private struct DeviceBenchmarkSlideDots: View {
    let slide: Int
    let onSlide: (Int) -> Void
    @Environment(\.delosColors) private var colors
    @Environment(\.stage) private var stage
    @Environment(\.reducedMotion) private var reducedMotion

    /// The result and the device.
    static let count = 2

    var body: some View {
        HStack(spacing: 0) {
            ShoulderLabel(role: .leftShoulder)
            dots
            ShoulderLabel(role: .rightShoulder)
        }
    }

    private var dots: some View {
        HStack(spacing: 0) {
            ForEach(0..<Self.count, id: \.self) { index in
                let on = index == slide
                let width = on ? 40.0 : 12.0
                Capsule()
                    .fill((on ? colors.accent : colors.text3).color)
                    .frame(width: stage.px(width), height: stage.px(12))
                    .frame(width: stage.px(width + 14), height: stage.px(56))
                    .contentShape(Rectangle())
                    .onTapGesture { if !on { onSlide(index) } }
            }
        }
        // Compose's spring(dampingRatio .6, stiffness 300): damping 2 · 0.6 · √300
        .animation(reducedMotion ? nil : .interpolatingSpring(mass: 1, stiffness: 300, damping: 20.8), value: slide)
        .padding(.horizontal, stage.px(21))
        .frame(height: stage.px(56))
        .background {
            GlassShape(Capsule(), tint: colors.surface2, role: .panel)
                .overlay(Capsule().strokeBorder(colors.line.color, lineWidth: stage.px(1)))
        }
        .accessibilityElement(children: .ignore)
        .accessibilityValue("\(slide + 1) / \(Self.count)") // l10n-ignore: a page count
    }
}

extension GpuFit.Fit {
    /// A result's dot (DeviceBenchmarkScreen.kt:338-342 `tone`).
    var tone: StatusTone {
        switch self {
        case .fits: .ok
        case .edge: .warn
        case .tooSlow: .bad
        }
    }
}
