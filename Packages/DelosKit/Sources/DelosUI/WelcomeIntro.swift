import DelosData
import DelosInput
import SwiftUI

/// What the welcome asks for to begin (Android `WelcomePrompt`, owner 2026-12-16: a TV said "Press A or tap the screen"): a TV, or a
/// device without a touch screen, only its input's press; a touch screen with no controller in use only the tap; with one, both.
enum WelcomePrompt: Equatable {
    case press, tap, both

    static func of(tv: Bool, touchscreen: Bool, kind: InputKind) -> WelcomePrompt {
        if tv || !touchscreen { return .press }
        return kind == .touch ? .tap : .both
    }

    /// A's glyph for [kind] (Android `Glyph.forKind`): the pad's (a TV remote's key drawn by ``GlyphButton``), Return, the click, the tap.
    static func pressButton(_ kind: InputKind) -> HintButton {
        switch kind {
        case .controller: .pad(.south)
        case .keyboard: KeyCap.of(.pad(.south)).map { .key($0) } ?? .pad(.south)
        case .pointer: .click
        case .touch: .tap
        }
    }
}

/// One continuous film: gathering dust on black, the ring, the opening wave, then the welcome and prompt.
struct WelcomeIntro: View {
    let focus: FocusModel
    let appearance: Appearance
    let playback: IntroPlayback
    let onBegin: @MainActor () -> Void
    var onSkip: (@MainActor () -> Void)?
    @Environment(\.delosColors) private var colors
    @Environment(\.stage) private var shell
    private var stage: Stage { shell.withoutRail }
    @Environment(\.duo) private var duo
    @Environment(\.reducedMotion) private var reduced
    @Environment(\.scenePhase) private var scenePhase
    @Environment(Navigator.self) private var navigator
    @State private var playhead = 0.0
    @State private var finished = false
    /// The ring's middle as laid out; on iPhone Duo the film has its own (``Duo/filmCenter``).
    @State private var laidOut = CGPoint.zero
    /// The scene is in front (`scenePhase == .active`), kept in state: the film's loop runs in a task that holds the view as it
    /// was when the task began, so it would read the launch's `.inactive` for ever and keep the film on black.
    @State private var inFront = false

    private static let letters = Array("DELOS") // l10n-ignore: product wordmark
    private var time: Double { reduced ? IntroTimeline.end : playhead }
    private var ready: Bool { time >= IntroTimeline.prompt }
    private var halves: Duo.Halves? { duo?.welcome }
    private var compact: Bool { halves != nil || stage.compact }
    private static let ring = 240.0
    private var logoSide: Double { stage.px(Self.ring * (halves == nil && stage.compact ? 0.8 : 1)) }
    /// The middle of the dust, the curtain and the wave: it stays while the ring glides to its place.
    private var center: CGPoint { duo?.filmCenter ?? laidOut }

    var body: some View {
        film.environment(\.stage, stage)
    }

    private var film: some View {
        GeometryReader { proxy in
            let wave = min(max((time - IntroTimeline.shock) / IntroTimeline.waveDuration, 0), 1)
            let reach = hypot(max(center.x, proxy.size.width - center.x), max(center.y, proxy.size.height - center.y)) + stage.px(160)
            let radius = logoSide * 18.5 / 40 + (reach - logoSide * 18.5 / 40) * IntroTimeline.front(wave)
            ZStack {
                ShellBackdrop(appearance: appearance, showsLibrary: false, inEffect: true)
                    .layerEffect(ShaderLibrary.bundle(.module).delosIntroWave(
                        .float2(center), .float(radius), .float(wave), .float(stage.scale), .float2(proxy.size)),
                        maxSampleOffset: CGSize(width: stage.px(100), height: stage.px(100)),
                        isEnabled: !reduced && time >= IntroTimeline.shock && wave < 1)
                // Open (the shader's clear end), it is gone: the prompt after it waits as long as the player does
                if wave < 1 {
                    Color.black
                        .colorEffect(ShaderLibrary.bundle(.module).delosIntroCurtain(
                            .float2(center), .float(radius), .float(stage.px(150)), .float(time < IntroTimeline.shock ? 0 : wave)))
                        .allowsHitTesting(false)
                }
                if !reduced && time < IntroTimeline.shock + 2600 {
                    IntroDust(time: time, center: center, side: logoSide, stageScale: stage.scale, size: proxy.size,
                              accent: colors.accent, accent2: colors.accent2)
                        .allowsHitTesting(false)
                        .accessibilityHidden(true)
                }
                content(proxy.size)
                // The version, in the info pill of Home's chips, in the bottom right corner 48 px inside the safe area; it rises in with
                // the prompt (owner, 2026-12-15; WelcomeIntro.kt:177)
                InfoChip(icon: Symbols.version, label: AboutSetting.version)
                    .modifier(IntroRise(time: time, start: IntroTimeline.prompt, rise: stage.px(14)))
                    .padding(.trailing, stage.px(48 + stage.safe.trailing))
                    .padding(.bottom, stage.px(48 + (duo.map { $0.stage(in: $0.window) } ?? stage).safe.bottom))
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomTrailing)
                    .duoFilmMain()
                    .allowsHitTesting(false)
            }
            .coordinateSpace(name: "welcome-film")
            .contentShape(Rectangle())
            .onTapGesture { begin() }
        }
        .task(id: reduced) { await run() }
        .onChange(of: scenePhase, initial: true) { _, now in inFront = now == .active }
        .onAppear {
            navigator.takeInput(focus) { command in
                if ready {
                    if command == .accept {
                        if focus.focused == AnyHashable("skip"), let onSkip { finish(onSkip) } else { begin() }
                    } else if command != .back { _ = focus.handle(command) }
                }
                return true // The film cannot be skipped, including with B or a menu button.
            }
        }
        .onDisappear { navigator.releaseInput(focus) }
        .duoFilm()
    }

    private func content(_ size: CGSize) -> some View {
        var room = duo?.main ?? CGRect(origin: .zero, size: size)
        room.size.height -= stage.px(30)
        let settled = IntroTimeline.progress(time, IntroTimeline.settle, IntroTimeline.settleDuration)
        return WelcomeLayout(places: WelcomePlaces(
            halves: halves, room: room, film: duo?.filmCenter, settled: settled, ring: logoSide,
            beginGap: stage.px(halves != nil ? 40 : compact ? 44 : 80), skipGap: stage.px(28), margin: stage.px(48))) {
            brand.welcomePart(.brand)
            if let halves {
                WelcomePoses(time: time, ready: ready, stacked: halves.stacked)
                    // On its way to the other arrangement it would cross the brand
                    .modifier(DuoReturns(to: halves.stacked))
                    .transition(.duoFade(in: DuoMotion.side, out: DuoMotion.sideOut))
                    .welcomePart(.poses)
            }
            FocusItem(id: "begin", model: focus, clickCue: nil, action: begin) { focused in
                // One item in every layout, so the focus stays on it when the pose changes
                VStack(spacing: stage.px(36)) {
                    if halves != nil {
                        PillButton(label: L("tutorial_continue"), icon: Symbols.checkCircle, primary: true, focused: focused, width: WelcomePoses.width)
                            .modifier(IntroRise(time: time, start: IntroTimeline.prompt, rise: stage.px(24)))
                            .transition(.duoFade(in: DuoMotion.side, out: DuoMotion.sideOut))
                    }
                    hint
                        .modifier(IntroRise(time: time, start: IntroTimeline.prompt + (halves == nil ? 0 : 100), rise: stage.px(14)))
                        .opacity(time > IntroTimeline.prompt + 600 ? 0.82 + 0.18 * cos((time - IntroTimeline.prompt) / 1400 * 2 * .pi) : 1)
                }
            }
            .welcomePart(.begin)
            if let onSkip {
                FocusItem(id: "skip", model: focus, action: { if ready { finish(onSkip) } }) { focused in
                    PillButton(label: L("firstrun_boot_skip"), icon: Symbols.fastForward, focused: focused)
                }
                .modifier(IntroRise(time: time, start: IntroTimeline.prompt + 200, rise: stage.px(10)))
                .allowsHitTesting(ready)
                .welcomePart(.skip)
            }
        }
        .accessibilityElement(children: ready ? .contain : .ignore)
        .accessibilityAction(named: L("firstrun_boot_begin")) { begin() }
    }

    /// The ring and the words that rise under it.
    private var brand: some View {
        VStack(spacing: 0) {
            // Drawn at its full size and scaled, so it grows with the glide between iPhone Duo's displays
            Canvas { context, size in drawLogo(&context, size: size) }
                .frame(width: stage.px(Self.ring) * 1.6, height: stage.px(Self.ring) * 1.6)
                .accessibilityHidden(true)
                .scaleEffect(logoSide / stage.px(Self.ring))
                .frame(width: logoSide, height: logoSide)
                .onGeometryChange(for: CGPoint.self) { geometry in
                    let rect = geometry.frame(in: .named("welcome-film"))
                    return CGPoint(x: rect.midX, y: rect.midY)
                } action: { laidOut = $0 }
            Text(L("tutorial_welcome").uppercased())
                .font(DelosFonts.figtree(stage.tpx(26), .semibold))
                .tracking(stage.tpx(26) * 0.32)
                .foregroundStyle(colors.accentText.color)
                .padding(.top, stage.px(36))
                .modifier(IntroRise(time: time, start: IntroTimeline.kicker, rise: stage.px(24)))
            HStack(spacing: 0) {
                ForEach(0..<Self.letters.count, id: \.self) { i in
                    let start = IntroTimeline.wordmark + Double(i) * 90
                    Text(verbatim: String(Self.letters[i]))
                        .font(DelosFonts.unbounded(stage.tpx(compact ? 104 : 150)))
                        .tracking(stage.tpx(compact ? 104 : 150) * 0.24)
                        .foregroundStyle(colors.text.color)
                        .opacity(IntroTimeline.progress(time, start, 620))
                        .offset(y: stage.px(60) * (1 - IntroTimeline.progress(time, start, 620)))
                        .scaleEffect(0.7 + 0.3 * IntroTimeline.spring(time, start, 620))
                }
            }
            .padding(.leading, stage.px((compact ? 104 : 150) * 0.24))
            Text(L("firstrun_boot_tagline"))
                .font(DelosFonts.figtree(stage.tpx(compact ? 32 : 40)))
                .foregroundStyle(colors.text2.color)
                .multilineTextAlignment(.center)
                .padding(.top, stage.px(10))
                .modifier(IntroRise(time: time, start: IntroTimeline.tagline, rise: stage.px(18)))
        }
    }

    /// How to begin with the input in hand.
    @ViewBuilder private var hint: some View {
        let kind = ControllerGlyphs.shared.kind
        Group {
            switch WelcomePrompt.of(tv: TutorialHardware.tv, touchscreen: TutorialHardware.touchscreen, kind: kind) {
            case .both where halves != nil:
                // Under Continue a few words are enough
                HStack(spacing: stage.px(14)) {
                    GlyphButton(button: .pad(.south), size: 46)
                    Text(L("welcome_or_tap"))
                }
                .transition(.duoFade(in: DuoMotion.side, out: DuoMotion.sideOut))
            case .both:
                // Two lines where one is too long (German on iPhone Duo's outer display)
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: stage.px(14)) { pressHint; tapHint }.fixedSize()
                    VStack(spacing: stage.px(8)) { pressHint; tapHint }
                }
                .transition(.duoFade(in: DuoMotion.side, out: DuoMotion.sideOut))
            case .tap:
                HStack(spacing: stage.px(14)) {
                    GlyphButton(button: .tap, size: 46)
                    Text(L("welcome_tap_begin"))
                }
            case .press:
                // "Press [OK] to begin": the glyph where the language puts its key; the remote's key, Return or the click as the
                // input is (WelcomeIntro.kt)
                let parts = L("welcome_press_begin", "\u{0}").components(separatedBy: "\u{0}")
                let before = parts.first?.trimmingCharacters(in: .whitespaces) ?? ""
                let after = parts.count > 1 ? parts[1].trimmingCharacters(in: .whitespaces) : ""
                HStack(spacing: stage.px(14)) {
                    if !before.isEmpty { Text(before) }
                    GlyphButton(button: WelcomePrompt.pressButton(kind), size: 46)
                    if !after.isEmpty { Text(after) }
                }
            }
        }
        .font(DelosFonts.figtree(stage.tpx(28), .medium))
        .foregroundStyle(colors.text2.color)
    }

    private var pressHint: some View {
        HStack(spacing: stage.px(14)) {
            GlyphButton(button: .pad(.south), size: 46)
            Text(L("tutorial_press_a"))
        }
    }

    private var tapHint: some View {
        HStack(spacing: stage.px(14)) {
            GlyphButton(button: .tap, size: 46)
            Text(L("tutorial_tap_screen"))
        }
    }

    private func begin() { if ready { finish(onBegin) } }
    private func finish(_ action: @MainActor () -> Void) {
        guard !finished else { return }
        finished = true
        WelcomeIntroStore.complete()
        action()
    }

    private func run() async {
        if reduced { playback.stop(); return }
        #if DEBUG
        if UserDefaults.standard.object(forKey: "DelosIntroFrame") != nil {
            let frame = UserDefaults.standard.double(forKey: "DelosIntroFrame")
            playhead = frame
            return
        }
        #endif
        var sound = playback.play(enabled: appearance.sounds)
        let clock = ContinuousClock()
        var last = clock.now
        // An output that never reports a heard sample (no audio route) must not hold the film on black forever
        var silentMs = 0.0
        // One step per frame the display shows (120 Hz on ProMotion): a 16 ms sleep stepped the dust at under 60 Hz and
        // out of step with the display
        let display = DisplayFrames()
        var frames = display.frames()?.makeAsyncIterator()
        defer { display.stop() }
        while !Task.isCancelled {
            let now = clock.now
            let delta = last.duration(to: now)
            let ms = Double(delta.components.seconds) * 1000 + Double(delta.components.attoseconds) / 1e15
            if inFront {
                let heard = sound ? playback.positionMs() : nil
                if heard == 0 { silentMs += ms } else { silentMs = 0 }
                if silentMs > IntroTimeline.soundStartTimeout { sound = false }
                playhead = IntroTimeline.advance(playhead, heard: sound ? heard : nil, frameMs: ms)
            }
            last = now
            if frames != nil {
                guard await frames?.next() != nil else { return }
            } else {
                do { try await Task.sleep(for: .milliseconds(8)) } catch { return }
            }
        }
    }

    private func drawLogo(_ context: inout GraphicsContext, size: CGSize) {
        let u = stage.px(Self.ring) / 40, stroke = 3 * u, radius = 18.5 * u
        let c = CGPoint(x: size.width / 2, y: size.height / 2), bump = IntroTimeline.bump(time)
        let solid = min(max((time - IntroTimeline.ring - 450) / 2100, 0), 1)
        let alpha = IntroTimeline.progress(time, IntroTimeline.ring + 450, 1200)
        var ring = Path()
        ring.addArc(center: c, radius: radius * bump, startAngle: .degrees(135), endAngle: .degrees(135 + 360 * solid), clockwise: false)
        let lit = alpha * (1 - min(max((time - IntroTimeline.shock) / 1500, 0), 1))
        if solid > 0 {
            for (width, opacity) in [(3.2, 0.08), (1.9, 0.16)] {
                context.stroke(ring, with: .color(colors.accent.color.opacity(opacity * lit)), style: StrokeStyle(lineWidth: stroke * bump * width, lineCap: .round))
            }
            context.stroke(ring, with: .color(colors.accent.color.opacity(alpha)), style: StrokeStyle(lineWidth: stroke * bump, lineCap: .round))
        }
        let moon = CGPoint(x: c.x + 18.5 * u, y: c.y - 12.5 * u)
        func disc(_ r: Double) -> Path { Path(ellipseIn: CGRect(x: moon.x - r, y: moon.y - r, width: 2 * r, height: 2 * r)) }
        let halo = IntroTimeline.spring(time, IntroTimeline.halo, 520), dot = IntroTimeline.spring(time, IntroTimeline.moon, 420)
        if halo > 0 { context.fill(disc(9 * u * halo), with: .color(colors.accent2.color.opacity(0.35 * min(halo, 1)))) }
        if dot > 0 { context.fill(disc(5.5 * u * dot), with: .color(colors.accent2.color)) }
    }
}

/// The free half of the unfolded iPhone Duo at the film's end: DELOS bends with the device, and its four poses. The one the device is in is lit first,
/// then each in turn; with reduced motion it stays lit.
struct WelcomePoses: View {
    let time: Double
    let ready: Bool
    let stacked: Bool
    @Environment(\.duo) private var duo
    @Environment(\.delosColors) private var colors
    @Environment(\.stage) private var stage
    @Environment(\.reducedMotion) private var reduced
    @State private var lit: DuoPose?

    /// The block's width beside the brand and the button's in both arrangements; the block's under the brand. Stage pixels.
    static let width = 660.0, stackedWidth = 1060.0, headingSize = 44.0
    static let turn = Duration.milliseconds(1800)
    static func width(stacked: Bool) -> Double { stacked ? stackedWidth : width }

    private var now: DuoPose { duo?.pose.drawn ?? .open }

    var body: some View {
        let width = Self.width(stacked: stacked)
        VStack(alignment: .leading, spacing: stage.px(28)) {
            Text(L("duo_poses_title"))
                .font(DelosFonts.unbounded(stage.tpx(Self.headingSize), .bold))
                .foregroundStyle(colors.text.color)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityAddTraits(.isHeader)
                .modifier(IntroRise(time: time, start: IntroTimeline.prompt - 260, rise: stage.px(24)))
            DuoPoseGrid(lit: reduced ? now : lit ?? now, width: width, beside: stacked)
                .modifier(IntroRise(time: time, start: IntroTimeline.prompt - 160, rise: stage.px(24)))
        }
        .frame(width: stage.px(width), alignment: .leading)
        .task(id: Turn(pose: now, runs: ready && !reduced)) { await turn() }
    }

    private struct Turn: Equatable { let pose: DuoPose, runs: Bool }

    private func turn() async {
        lit = now
        guard ready, !reduced, var at = DuoPose.shown.firstIndex(of: now) else { return }
        while (try? await Task.sleep(for: Self.turn)) != nil {
            at = (at + 1) % DuoPose.shown.count
            withAnimation(.easeOut(duration: 0.4)) { lit = DuoPose.shown[at] }
        }
    }
}

private struct IntroRise: ViewModifier {
    let time: Double, start: Double, rise: Double
    func body(content: Content) -> some View {
        let p = IntroTimeline.progress(time, start)
        content.opacity(p).offset(y: (1 - p) * rise)
    }
}
