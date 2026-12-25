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
    @Environment(\.reducedMotion) private var reduced
    @Environment(\.scenePhase) private var scenePhase
    @Environment(Navigator.self) private var navigator
    @State private var playhead = 0.0
    @State private var finished = false
    @State private var center = CGPoint.zero
    /// The scene is in front (`scenePhase == .active`), kept in state: the film's loop runs in a task that holds the view as it
    /// was when the task began, so it would read the launch's `.inactive` for ever and keep the film on black.
    @State private var inFront = false

    private static let letters = Array("DELOS") // l10n-ignore: product wordmark
    private var time: Double { reduced ? IntroTimeline.end : playhead }
    private var ready: Bool { time >= IntroTimeline.prompt }
    private var logoSide: Double { stage.px(240 * (stage.compact ? 0.8 : 1)) }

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
                content
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .padding(.bottom, stage.px(30))
                    .duoFilmRoom()
                // The version, in the info pill of Home's chips, in the bottom right corner 48 px inside the safe area; it rises in with
                // the prompt (owner, 2026-12-15; WelcomeIntro.kt:177)
                InfoChip(icon: Symbols.version, label: AboutSetting.version)
                    .modifier(IntroRise(time: time, start: IntroTimeline.prompt, rise: stage.px(14)))
                    .padding(.trailing, stage.px(48 + stage.safe.trailing))
                    .padding(.bottom, stage.px(48 + stage.safe.bottom))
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

    private var content: some View {
        VStack(spacing: 0) {
            Color.clear
                .frame(width: logoSide, height: logoSide)
                .overlay {
                    Canvas { context, size in drawLogo(&context, size: size) }
                        .frame(width: logoSide * 1.6, height: logoSide * 1.6)
                        .accessibilityHidden(true)
                }
                .onGeometryChange(for: CGPoint.self) { geometry in
                    let rect = geometry.frame(in: .named("welcome-film"))
                    return CGPoint(x: rect.midX, y: rect.midY)
                } action: { center = $0 }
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
                        .font(DelosFonts.unbounded(stage.tpx(stage.compact ? 104 : 150)))
                        .tracking(stage.tpx(stage.compact ? 104 : 150) * 0.24)
                        .foregroundStyle(colors.text.color)
                        .opacity(IntroTimeline.progress(time, start, 620))
                        .offset(y: stage.px(60) * (1 - IntroTimeline.progress(time, start, 620)))
                        .scaleEffect(0.7 + 0.3 * IntroTimeline.spring(time, start, 620))
                }
            }
            .padding(.leading, stage.px((stage.compact ? 104 : 150) * 0.24))
            Text(L("firstrun_boot_tagline"))
                .font(DelosFonts.figtree(stage.tpx(stage.compact ? 32 : 40)))
                .foregroundStyle(colors.text2.color)
                .multilineTextAlignment(.center)
                .padding(.top, stage.px(10))
                .modifier(IntroRise(time: time, start: IntroTimeline.tagline, rise: stage.px(18)))
            FocusItem(id: "begin", model: focus, clickCue: nil, action: begin) { _ in
            HStack(spacing: stage.px(14)) {
                let kind = ControllerGlyphs.shared.kind
                switch WelcomePrompt.of(tv: TutorialHardware.tv, touchscreen: TutorialHardware.touchscreen, kind: kind) {
                case .both:
                    GlyphButton(button: .pad(.south), size: 46)
                    Text(L("tutorial_press_a"))
                    GlyphButton(button: .tap, size: 46)
                    Text(L("tutorial_tap_screen"))
                case .tap:
                    GlyphButton(button: .tap, size: 46)
                    Text(L("welcome_tap_begin"))
                case .press:
                    // "Press [OK] to begin": the glyph where the language puts its key; the remote's key, Return or the click as the
                    // input is (WelcomeIntro.kt)
                    let parts = L("welcome_press_begin", "\u{0}").components(separatedBy: "\u{0}")
                    let before = parts.first?.trimmingCharacters(in: .whitespaces) ?? ""
                    let after = parts.count > 1 ? parts[1].trimmingCharacters(in: .whitespaces) : ""
                    if !before.isEmpty { Text(before) }
                    GlyphButton(button: WelcomePrompt.pressButton(kind), size: 46)
                    if !after.isEmpty { Text(after) }
                }
            }
            .font(DelosFonts.figtree(stage.tpx(28), .medium))
            .foregroundStyle(colors.text2.color)
            .padding(.top, stage.px(stage.compact ? 44 : 80))
            .modifier(IntroRise(time: time, start: IntroTimeline.prompt, rise: stage.px(14)))
            .opacity(time > IntroTimeline.prompt + 600 ? 0.82 + 0.18 * cos((time - IntroTimeline.prompt) / 1400 * 2 * .pi) : 1)
            }
            if let onSkip {
                FocusItem(id: "skip", model: focus, action: { if ready { finish(onSkip) } }) { focused in
                    PillButton(label: L("firstrun_boot_skip"), icon: Symbols.fastForward, focused: focused)
                }
                .padding(.top, stage.px(28))
                .modifier(IntroRise(time: time, start: IntroTimeline.prompt + 200, rise: stage.px(10)))
                .allowsHitTesting(ready)
            }
        }
        .padding(.horizontal, stage.px(48))
        .accessibilityElement(children: ready ? .contain : .ignore)
        .accessibilityAction(named: L("firstrun_boot_begin")) { begin() }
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
        let u = logoSide / 40, stroke = 3 * u, radius = 18.5 * u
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

private struct IntroRise: ViewModifier {
    let time: Double, start: Double, rise: Double
    func body(content: Content) -> some View {
        let p = IntroTimeline.progress(time, start)
        content.opacity(p).offset(y: (1 - p) * rise)
    }
}
