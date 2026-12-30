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
/// reduced motion shows it still (no motes, no breath). Apple TV moves as the iPad does (Android's TV keeps it still for its slow
/// boxes; owner, 2026-12-16).
struct DeviceBenchmarkScreen: View {
    let focus: FocusModel
    let navigator: Navigator
    let actions: ShellActions
    @State private var owner = InputOwner()
    @State private var runKey = 0
    /// The slides' width and their place (in slides) while a touch drag or a turn moves them.
    @State private var slideWidth: CGFloat = 1
    @State private var slidePosition: Double = 0
    @State private var slideDragging = false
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
    /// What the result shows that the hint bar names: its SDR | HDR switch (X), its scrolling groups (D-pad ↑ / ↓), its pages
    /// (D-pad ← →) (DeviceBenchmarkScreen.kt `controls`).
    @State private var controls = ResultControls.none
    /// The range a one-range table shows (HDR or SDR), the pager's page and C2's D-pad scroll.
    @State private var hdr = false
    @State private var page = 0
    @State private var resultScroll = DpadScroll()
    /// The device slide's pages (DeviceDetailsFit, D-pad ← → while OK keeps the focus).
    @State private var devicePages = DeviceDetailsPages()
    @Environment(\.stage) private var shell
    private var stage: Stage { shell.withoutRail }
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

    /// Whether the result shows (its slides take a touch drag anywhere on the screen).
    private var isDone: Bool { if case .done = phase { true } else { false } }

    var body: some View {
        whole.environment(\.stage, stage)
    }

    private var whole: some View {
        ZStack {
            Group {
                switch phase {
                case .running:
                    DeviceBenchmarkRunning(ring: ring, label: label, secondsLeft: secondsLeft) {
                        guard let outcome = finished else { return }
                        finished = nil
                        shownFps = DeviceBenchmarkResultSlide.ownFps(outcome)
                        // The range a one-range table shows: the own setting's first (HDR when the profile streams HDR); the pager
                        // opens on the own size
                        hdr = outcome.plan.own?.tenBit == true
                        page = BenchmarkResultFit.firstPage(
                            own: DeviceBenchmarkResultSlide.rows(outcome, shown: shownFps).firstIndex { $0.own } ?? -1,
                            count: DeviceBenchmarkResultSlide.rows(outcome, shown: shownFps).count)
                        phase = .done(outcome)
                        place(Self.againID)
                    }
                case .done(let outcome):
                    // The dots stay; the slides glide between them like the tutorial's pages (owner, 2026-12-14: no plain switch,
                    // either way; DeviceBenchmarkScreen.kt `DonePage`). Both slides fill the same height (owner, 2026-12-14): the dots
                    // stay at the top, the titles start at one line and the buttons end at one line, so nothing jumps; nothing is
                    // clipped while they glide
                    VStack(spacing: 0) {
                        DeviceBenchmarkSlideDots(slide: slide, onSlide: show).duoTravel("dots", anchor: .center)
                        // The two slides lie side by side and `slidePosition` (in slides: 0 the result, 1 the device) places them.
                        // Touch drags it with the finger like the start screen's PC | PlayStation swipe (owner, 2026-12-16; Android
                        // DeviceBenchmarkScreen.kt `DonePage`), rubber-banded past the ends, and a let-go swipe settles by
                        // WorldSwipe.target (a fifth of a slide or a flick); L1 / R1 and the dots glide it on the gallery's 260 ms curve.
                        ZStack(alignment: .top) {
                            ForEach(0..<DeviceBenchmarkSlideDots.count, id: \.self) { index in
                                // Only the slides in view: the one shown, and its neighbour while the slides move
                                if abs(Double(index) - slidePosition) < 1 {
                                    Group {
                                        if index == 1 {
                                            DeviceDetailsPage(
                                                title: L("device_details_your_device"), note: L("device_details_benchmark_note"),
                                                details: DeviceDetails.read(), focus: focus, pages: devicePages, onOk: leave, fill: true)
                                        } else {
                                            DeviceBenchmarkResultSlide(
                                                outcome: outcome, shown: shownFps, hdr: hdr, page: page, focus: focus, scroll: resultScroll,
                                                onShown: { rate in
                                                    guard rate != shownFps else { return }
                                                    shownFps = rate
                                                    actions.feedback?.play(.tab)
                                                },
                                                onRange: { next in
                                                    guard next != hdr else { return }
                                                    hdr = next
                                                    actions.feedback?.play(.tab)
                                                },
                                                onPage: turnPage,
                                                onControls: { controls = $0 },
                                                onAgain: { runKey += 1 })
                                                // Another table in another width
                                                .duoTravel("result", look: stage.width)
                                        }
                                    }
                                    // The buttons stand on the slide's bottom edge: the slide reaches past it, so nothing bounded by
                                    // the slide cuts their focus ring and glow (owner, 2026-12-14: the button looked cut off)
                                    .padding(.bottom, stage.px(Self.slideOverflow))
                                    .offset(x: (Double(index) - slidePosition) * slideWidth)
                                }
                            }
                        }
                        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
                        .clipped()
                        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { slideWidth = max($0, 1) }
                        .onChange(of: slide) { _, next in
                            guard !slideDragging else { return }
                            withAnimation(reducedMotion ? .easeOut(duration: 0.1) : .timingCurve(0.2, 0, 0, 1, duration: 0.26)) {
                                slidePosition = Double(next)
                            }
                        }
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
        .duoTravels(.shell)
        #if os(iOS)
        // The whole screen drags the result's slides (owner, 2026-12-16: not only the slide boxes; the empty background too, by
        // its content shape); while measuring or on the Cannot page only the children see the touch
        .contentShape(Rectangle())
        .sureDrag(minimumDistance: 20, simultaneous: true, including: isDone ? .all : .subviews, onChanged: { value in
                let dx = value.translation.width, dy = value.translation.height
                guard isDone, slideDragging || abs(dx) > abs(dy) else { return }
                slideDragging = true
                slidePosition = WorldSwipe.position(from: slide, dx: dx, width: slideWidth, count: 2)
            }, onEnded: { value in
                guard slideDragging else { return }
                let target = WorldSwipe.target(from: slide, position: slidePosition, predictedDx: value.predictedEndTranslation.width - value.translation.width,
                                               width: slideWidth, count: 2)
                slideDragging = false
                withAnimation(reducedMotion ? .easeOut(duration: 0.1) : target == slide ? .spring(response: 0.35, dampingFraction: 0.85) : .timingCurve(0.2, 0, 0, 1, duration: 0.26)) {
                    slidePosition = Double(target)
                }
                if target != slide {
                    show(target)
                    actions.feedback?.play(.tab)
                }
            }, onCancelled: { _ in
                guard slideDragging else { return }
                slideDragging = false
                withAnimation(reducedMotion ? .easeOut(duration: 0.1) : .spring(response: 0.35, dampingFraction: 0.85)) { slidePosition = Double(slide) }
            })
        #endif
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
        slidePosition = 0
        secondsLeft = nil
        #if DEBUG
        // -DelosBenchmarkCannot YES: the page of a device that cannot run it (layout screenshots, Android `preview_state cannot`)
        if DemoHarness.on, UserDefaults.standard.bool(forKey: "DelosBenchmarkCannot") {
            phase = .cannot
            place(Self.continueID)
            return
        }
        #endif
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
        case .options:
            // X switches the one-range table between SDR and HDR (DeviceBenchmarkScreen.kt `onScreenX`)
            if slide == 0, controls.rangeSwitch {
                hdr.toggle()
                actions.feedback?.play(.tab)
            }
            return true
        case .menu, .toastAction, .mute: return true
        case .up, .down:
            // C2's groups scroll while Run again keeps the focus; a press they cannot scroll further passes on (DpadScroll.kt)
            guard slide == 0, controls.scroll, focus.focused == AnyHashable(Self.againID) else { return false }
            return resultScroll.step(direction: command == .down ? 1 : -1, scale: stage.scale)
        case .left, .right:
            // The device slide's pages turn while OK keeps the focus
            if slide == 1 {
                guard focus.focused == AnyHashable(DeviceDetailsPage.okID), devicePages.turn(by: command == .right ? 1 : -1) else { return false }
                actions.feedback?.play(.tab)
                return true
            }
            // The pager turns while Run again keeps the focus; past either end the press passes on (`dpadPages`)
            guard slide == 0, controls.pages, focus.focused == AnyHashable(Self.againID), case .done(let outcome) = phase,
                  let next = BenchmarkResultFit.turn(page, by: command == .right ? 1 : -1,
                                                     count: DeviceBenchmarkResultSlide.rows(outcome, shown: shownFps).count) else { return false }
            turnPage(next)
            return true
        case .accept: return false
        }
    }

    /// The pager's page [next] (an arrow, D-pad ← →): it stays while the frame rate changes.
    private func turnPage(_ next: Int) {
        guard next != page else { return }
        page = next
        actions.feedback?.play(.tab)
    }

    /// L2 / R2 on the result: the previous or the next frame rate, stopping at the ends (DeviceBenchmarkScreen.kt:319-325).
    private func stepFrameRate(_ direction: Int) {
        guard case .done(let outcome) = phase else { return }
        let rates = DeviceBenchmarkResultSlide.frameRates(outcome)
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
            [Hint(button: .pad(.leftShoulder), label: L("device_benchmark_results"))]
            + (devicePages.paged ? [Hint(button: .adjust, label: L("overview_hint_browse"))] : [])
            + [Hint(button: .pad(.south), label: L("device_details_ok"))]
        case .done:
            [Hint(button: .pair(.leftTrigger, .rightTrigger), label: L("device_benchmark_frame_rate")),
             Hint(button: .pad(.rightShoulder), label: L("device_details_your_device"))]
            // Only while the result shows one range with its switch, scrolls its groups (C2) or pages its sizes (2A, 2A2)
            + (controls.rangeSwitch ? [Hint(button: .pad(.west), label: L("device_benchmark_sdr_short") + " / " + L("device_benchmark_hdr_short"))] : []) // l10n-ignore: a separator
            + (controls.scroll ? [Hint(button: .pad(.dpad), label: L("device_benchmark_scroll"))] : [])
            // No horizontal D-pad glyph on Apple yet: the two arrows of the adjust cue (Android `Glyph.DPAD_HORIZONTAL` → ARROWS)
            + (controls.pages ? [Hint(button: .adjust, label: L("device_benchmark_size"))] : [])
            // The focused button shows its A: the first hint a narrow bar leaves out
            + [Hint(button: .pad(.south), label: L("shell_hint_select"), keep: .redundant), skip]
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

private enum DeviceBenchmarkLook {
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

    /// Moves the ring to each new target until the task is cancelled; `still` (reduced motion) jumps there. `onFull`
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
        // The page takes no GPU time from what it measures in the light look, as on a TV on Android (DeviceBenchmarkScreen.kt `still`)
        let still = !LightLook.loops(reduced: reducedMotion)
        TimelineView(.animation(minimumInterval: AmbientSchedule.interval, paused: still)) { timeline in
            let t = timeline.date.timeIntervalSinceReferenceDate
            let spin = still ? 0 : (t / DeviceBenchmarkLook.moteTurnSeconds).truncatingRemainder(dividingBy: 1) * 360
            let breathe = still ? 1 : 1 + 0.03 * (0.5 - 0.5 * cos(Double.pi * t / DeviceBenchmarkLook.breatheSeconds))
            page(done: min(1, max(0, ring.value(at: timeline.date))), spin: spin, breathe: breathe, still: still)
        }
        .task(id: still) { await ring.drive(still: still, onFull: onFull) }
        .accessibilityElement(children: .combine)
    }

    /// The orbit's scale (prototype A, audit P1 #19): the orbit and the mark give way so the kicker, the step row, the bar and the
    /// percentage keep their size in the content area (``BenchmarkRunning``); the texts' lines are measured with Core Text.
    private var orbitScale: Double {
        let area = stage.contentArea(.edge, .pageHintBar, reach: FocusSpacing.pillReach())
        func line(_ font: CTFont) -> Double { Double(DelosFonts.height("0", font, width: .greatestFiniteMagnitude)) / stage.scale }
        let rest = BenchmarkRunning.rest(kicker: line(DelosFonts.figtreeFont(stage.tpx(26), weight: 600)),
                                         stepRow: line(DelosFonts.figtreeFont(stage.tpx(32), weight: 500)),
                                         percent: line(DelosFonts.figtreeFont(stage.tpx(22))))
        return BenchmarkRunning.orbitScale(areaHeight: area.height, restHeight: rest)
    }

    private func page(done: Double, spin: Double, breathe: Double, still: Bool) -> some View {
        let scale = orbitScale
        let gaps = BenchmarkRunning.gaps
        // Real spacing (no drawn offsets): the column measures what it draws
        return VStack(spacing: 0) {
            ZStack {
                orbit(spin: spin, still: still, done: done)
                LogoMark(size: 240 * scale).scaleEffect(breathe)
            }
            .frame(width: stage.px(BenchmarkRunning.orbit * scale), height: stage.px(BenchmarkRunning.orbit * scale))
            .duoTravel("orbit", size: scale, anchor: .center)
            Text(L("device_benchmark_title").uppercased(with: .current))
                .font(DelosFonts.figtree(stage.tpx(26), .semibold))
                .tracking(stage.tpx(26) * 0.32)
                .foregroundStyle(colors.accentText.color)
                .duoTravel("title", wraps: true, anchor: .top)
                .padding(.top, stage.px(gaps[0]))
            HStack(spacing: stage.px(16)) {
                ToneDot(tone: .busy)
                Text(label)
                    .font(DelosFonts.figtree(stage.tpx(32), .medium))
                    .foregroundStyle(colors.text.color)
                    .fixedSize()
            }
            .frame(minHeight: stage.px(BenchmarkRunning.stepRow))
            .duoTravel("step", anchor: .top)
            .padding(.top, stage.px(gaps[1]))
            // A progress track: a flat fill, not glass (docs/ARCHITECTURE.md, "Glass")
            Capsule().fill(colors.surface3.color)
                .overlay(alignment: .leading) {
                    Capsule()
                        .fill(LinearGradient(colors: [colors.accent.color, colors.gradientEnd.color], startPoint: .leading, endPoint: .trailing))
                        .frame(width: stage.px(640 * done))
                }
                .frame(width: stage.px(640), height: stage.px(BenchmarkRunning.bar))
                .duoTravel("bar")
                .padding(.top, stage.px(gaps[2]))
            HStack {
                Text(L("device_benchmark_percent", Int((done * 100).rounded())))
                Spacer(minLength: 0)
                Text(secondsLeft.map { $0 > 0 ? L("device_benchmark_left", $0) : L("device_benchmark_finishing") } ?? "")
            }
            .font(DelosFonts.figtree(stage.tpx(22)))
            .foregroundStyle(colors.text3.color)
            .frame(width: stage.px(640))
            .duoTravel("percent")
            .padding(.top, stage.px(gaps[3]))
        }
    }

    /// The motes (none when still), the ring, the arc from the lower left with its head dot (DeviceBenchmarkScreen.kt:165-190).
    private func orbit(spin: Double, still: Bool, done: Double) -> some View {
        let accent = colors.accent, accent2 = colors.accent2, end = colors.gradientEnd, line = colors.line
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
                context.stroke(arc, with: .linearGradient(Gradient(colors: [accent.color, end.color]),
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

/// The cannot page's numbers (Android DeviceBenchmarkScreen.kt `CANNOT_LOGO_GAP`, `CANNOT_LOGO_MIN`, `CANNOT_SCROLL_ROOM`,
/// `cannotLogoSize`), stage pixels.
enum DeviceBenchmarkCannotFit {
    static let logoGap = 30.0
    /// The smallest mark (L12: still reasonably large).
    static let logoMin = 120.0
    /// Room inside the last-resort scroll above the title and under the pill, for the pill's ring and glow.
    static let scrollRoom = 24.0

    /// The mark's size for a content area [room] high over texts and pill [texts] high (the gap over the title counted in
    /// [texts]): 240 where it fits, else what is left down to ``logoMin``; nil where even that does not fit (the mark steps out).
    static func logoSize(room: Double, texts: Double) -> Double? {
        let size = min(room - texts, 240)
        return size >= logoMin ? size : nil
    }
}

/// It could not run (no Metal device for DELOS Pearl and DELOS Tide): the mark dimmed, why, and Continue
/// (DeviceBenchmarkScreen.kt `CannotPage`). Smaller before scrolling (L12): the mark takes what the texts and the pill leave of
/// the content area, from 240 down to 120, then steps out; only where the texts and the pill alone do not fit does it scroll.
private struct DeviceBenchmarkCannot: View {
    let focus: FocusModel
    let onContinue: @MainActor () -> Void
    @State private var textsHeight = 0.0
    @Environment(\.delosColors) private var colors
    @Environment(\.stage) private var stage

    var body: some View {
        GeometryReader { proxy in
            let unit = stage.px(1)
            let logo = DeviceBenchmarkCannotFit.logoSize(room: proxy.size.height / unit, texts: textsHeight / unit)
            // A scroll clips what reaches out of it (the mark's dot, the pill's ring): it is there only when nothing else fits
            let scrolls = logo == nil && textsHeight > proxy.size.height
            Group {
                if scrolls {
                    ScrollView(.vertical, showsIndicators: false) {
                        page(logo: nil).padding(.vertical, stage.px(DeviceBenchmarkCannotFit.scrollRoom)).frame(maxWidth: .infinity)
                    }
                } else {
                    page(logo: logo)
                }
            }
            .frame(width: proxy.size.width, height: proxy.size.height)
        }
        // The texts and the pill as drawn (with the gap over the title), to know what the mark may take; never seen, never focused
        .background {
            texts(gapAbove: true, measuring: true)
                .fixedSize(horizontal: false, vertical: true)
                .hidden()
                .accessibilityHidden(true)
                .onGeometryChange(for: Double.self) { $0.size.height } action: { textsHeight = $0 }
        }
    }

    private func page(logo: Double?) -> some View {
        VStack(spacing: 0) {
            if let logo { LogoMark(size: logo).opacity(0.7).duoTravel("orbit", size: logo, anchor: .center) }
            texts(gapAbove: logo != nil, measuring: false)
        }
        .multilineTextAlignment(.center)
    }

    @ViewBuilder private func texts(gapAbove: Bool, measuring: Bool) -> some View {
        let step = DeviceBenchmarkLook.entranceStep
        VStack(spacing: 0) {
            Text(L("device_benchmark_cannot"))
                .font(DelosFonts.unbounded(stage.tpx(56)))
                .tracking(-stage.tpx(56) * 0.01)
                .foregroundStyle(colors.text.color)
                .accessibilityAddTraits(.isHeader)
                .duoTravel(measuring ? nil : "title", wraps: true, anchor: .top)
                .padding(.top, stage.px(gapAbove ? DeviceBenchmarkCannotFit.logoGap : 0))
                .staggerEntrance(index: 0, base: 0, step: step)
            Text(L("device_benchmark_cannot_note"))
                .font(DelosFonts.figtree(stage.tpx(26)))
                .foregroundStyle(colors.text2.color)
                .lineSpacing(stage.tpx(26) * 0.4)
                .duoTravel(measuring ? nil : "note", wraps: true, anchor: .top)
                .frame(maxWidth: stage.px(min(1000, stage.width - stage.safe.leading - stage.safe.trailing - 2 * stage.compactMargin)))
                .padding(.top, stage.px(14))
                .staggerEntrance(index: 1, base: 0, step: step)
            Group {
                if measuring {
                    PillButton(label: L("device_benchmark_continue"), icon: Symbols.arrowForward, primary: true, focused: false)
                } else {
                    FocusItem(id: DeviceBenchmarkScreen.continueID, model: focus, action: onContinue) { focused in
                        PillButton(label: L("device_benchmark_continue"), icon: Symbols.arrowForward, primary: true, focused: focused).duoTravel("done", anchor: .center)
                    }
                }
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
            GlassShape(Capsule(), tint: colors.surface2, role: .badge)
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
