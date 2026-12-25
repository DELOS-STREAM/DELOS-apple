import DelosCore
import Observation
import SwiftUI
#if os(iOS)
import AVFoundation
import MediaPlayer
#endif

/// Where the sound goes, for the dial's icon (Android `VolumeRoute`).
enum VolumeRoute: Equatable, Sendable {
    case speaker
    /// A cable or USB: headphones.
    case wired
    /// Headphones with a Bluetooth badge.
    case bluetooth

    /// The route of an output port (`AVAudioSession.Port` raw value): the device's own speaker or receiver, a Bluetooth
    /// device, or anything else (headphones, USB, HDMI, AirPlay), shown as headphones as Android shows a non-speaker output.
    static func of(port: String?) -> VolumeRoute {
        switch port {
        case nil, "Speaker", "Receiver": .speaker
        case "BluetoothA2DPOutput", "BluetoothLE", "BluetoothHFP": .bluetooth
        default: .wired
        }
    }
}

/// What the audio session is set up for when it reports the volume: category, mode, options and the first output
/// (raw values). Another setup has a volume of its own (a voice-chat category, another output), so a report with a new
/// setup is the setup's, not a volume key's.
struct VolumeSessionSetup: Equatable, Sendable {
    var category: String
    var mode: String
    var options: UInt
    var output: String?
}

/// The dial's entrance and exit over time (Android `VolumeHud.show` and `hide`: the window's alpha and translationY). It
/// fades in over 280 ms and rises 16 stage pixels over 620 ms, ease-out; it leaves fading out and sinking the same 16 px
/// together over 240 ms, ease-in. Each phase starts from what is drawn, so a key during the exit brings the dial back from
/// where it is.
struct VolumeDialMotion: Equatable, Sendable {
    struct Frame: Equatable, Sendable {
        var opacity: Double
        /// How far below its place the dial is, in stage pixels.
        var drop: Double
    }

    /// The rise and the sink, in stage pixels.
    static let distance = 16.0
    /// The rise (Android `Motion.ENTER`), in milliseconds.
    static let enter = 620.0
    static let hidden = Frame(opacity: 0, drop: distance)
    static let shown = Frame(opacity: 1, drop: 0)

    /// The dial leaves (false: it comes).
    let leaving: Bool
    /// What was drawn when the phase started.
    let from: Frame
    let start: Date

    /// How long the phase runs, in milliseconds.
    var duration: Double { leaving ? Motion.exit : Self.enter }
    /// Where the phase ends.
    var end: Frame { leaving ? Self.hidden : Self.shown }

    func frame(at date: Date) -> Frame {
        let ms = date.timeIntervalSince(start) * 1000
        if leaving {
            let out = Motion.progress(ms, delay: 0, duration: Motion.exit, Motion.easeIn)
            return Frame(opacity: Motion.lerp(from.opacity, 0, out), drop: Motion.lerp(from.drop, Self.distance, out))
        }
        return Frame(opacity: Motion.lerp(from.opacity, 1, Motion.progress(ms, delay: 0, duration: Motion.fade, Motion.easeOut)),
                     drop: Motion.lerp(from.drop, 0, Motion.progress(ms, delay: 0, duration: Self.enter, Motion.easeOut)))
    }
}

/// The hardware volume keys' dial (DELOS for Android 1.4.0, `docs/gui/STREAM_MENU.md` §1.7, `shell/ui/VolumeDial.kt`,
/// `shell/VolumeHud.android.kt`), on iPhone and iPad: one display-only dial in the shell and the stream, including the
/// stream menu, with no focus, touch or controller target. It replaces the system's volume display: a volume view kept in
/// the window (``VolumeHider``) makes iOS leave its own display out, and the dial follows the system's output volume.
///
/// iOS reports the volume (0…1, 16 steps), not the key press: Volume Up at full and Volume Down at zero show nothing, and
/// the dial shows the percentage of the system volume (Android: 0–15 steps). A volume the audio session moves itself (a
/// stream setting up or ending its session, another output) is not a key and does not show the dial (``reported(_:setup:lastChange:at:)``).
/// Apple TV's volume belongs to the TV or the receiver and the Mac's volume keys to the system, so neither shows the dial
/// (``isSupported``).
@MainActor @Observable
final class VolumeDialModel {
    /// The dial shows on this platform.
    static var isSupported: Bool {
        #if os(iOS)
        true
        #else
        false
        #endif
    }

    /// How long the dial stays after the last change (Android: 1500 ms after the last key-down).
    static let holdMilliseconds = 1500
    /// Two reports closer than this are the same volume (iOS has 16 steps of 0.0625).
    static let sameLevel = 0.001

    /// The volume shown, 0…1.
    private(set) var level = 0.0
    /// The volume when the dial appeared (the ring's start).
    private(set) var initialLevel = 0.0
    private(set) var route = VolumeRoute.speaker
    /// The dial shows or comes (false once it leaves).
    private(set) var visible = false
    /// The dial's entrance or exit; nil while it is off screen.
    private(set) var motion: VolumeDialMotion?
    /// The motion runs: only then does the host redraw the dial every frame.
    private(set) var moving = false
    /// Interface motion is reduced: the dial comes and goes at once, as on Android.
    var reducedMotion = false

    /// The session's setup at the last report.
    private var setup: VolumeSessionSetup?
    /// The system's last change to the session (``sessionChanged(at:)``).
    private var systemChange: ContinuousClock.Instant?
    /// Until then a report belongs to the setup the app's last change made (``rebased(_:setup:at:)``).
    private var newSetupUntil: ContinuousClock.Instant?
    private var hide: Task<Void, Never>?
    private var settle: Task<Void, Never>?
    #if os(iOS)
    private var observation: NSKeyValueObservation?
    private var observers: [any NSObjectProtocol] = []
    #endif

    /// How long the dial stays after a change (``holdMilliseconds``; shorter in tests).
    private let hold: Duration

    init(hold: Duration = .milliseconds(VolumeDialModel.holdMilliseconds)) {
        self.hold = hold
    }

    /// The percentage the dial shows for a system volume.
    static func percent(_ level: Double) -> Int { Int((min(max(level, 0), 1) * 100).rounded()) }

    /// Starts following the system volume (the app's audio session is active for the interface sounds and the stream).
    func start() {
        #if os(iOS)
        guard observation == nil else { return }
        let session = AVAudioSession.sharedInstance()
        level = Double(session.outputVolume)
        setup = Self.setup(of: session)
        observation = session.observe(\.outputVolume, options: [.new]) { [weak self] session, _ in
            // Read on the session's thread: the setup and the app's last own change as they are when the volume moves
            let volume = Double(session.outputVolume)
            let setup = Self.setup(of: session)
            let now = ContinuousClock.now
            let own = AudioSessionChanges.lastChange(at: now)
            Task { @MainActor in self?.reported(volume, setup: setup, lastChange: own, at: now) }
        }
        // The system's own changes: another output, an interruption (a call, Siri), a reset of the media services
        for name in [AVAudioSession.routeChangeNotification, AVAudioSession.interruptionNotification,
                     AVAudioSession.mediaServicesWereResetNotification] {
            observers.append(NotificationCenter.default.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                let now = ContinuousClock.now
                MainActor.assumeIsolated { self?.sessionChanged(at: now) }
            })
        }
        // The app's own change ended: the volume and setup as they are now are the next key's baseline
        observers.append(NotificationCenter.default.addObserver(forName: AudioSessionChanges.endedNotification, object: nil,
                                                                queue: .main) { [weak self] _ in
            let session = AVAudioSession.sharedInstance()
            let volume = Double(session.outputVolume)
            let setup = Self.setup(of: session)
            let now = ContinuousClock.now
            MainActor.assumeIsolated { self?.rebased(volume, setup: setup, at: now) }
        })
        #endif
    }

    #if os(iOS)
    nonisolated private static func setup(of session: AVAudioSession) -> VolumeSessionSetup {
        VolumeSessionSetup(category: session.category.rawValue, mode: session.mode.rawValue,
                           options: session.categoryOptions.rawValue, output: session.currentRoute.outputs.first?.portType.rawValue)
    }
    #endif

    /// The session reported the system volume [volume] with [setup]; [lastChange] is when the app last changed the session
    /// (``AudioSessionChanges/lastChange(at:)``). A volume key moves the volume and nothing else, so the dial shows for a
    /// new volume unless the app or the system (``sessionChanged(at:)``) changed the session within
    /// ``AudioSessionChanges/settle``, or within ``AudioSessionChanges/newSetupSettle`` when the setup is not the last
    /// report's. Any other report only becomes the level the next key starts from: a stream starting or ending its session
    /// does not show the dial (Android shows it for the key-down itself, which iOS does not report). A setup that changed
    /// longer ago without moving the volume (iOS reported nothing then) does not hold back the next key.
    func reported(_ volume: Double, setup: VolumeSessionSetup, lastChange: ContinuousClock.Instant?,
                  at now: ContinuousClock.Instant = .now) {
        let volume = min(max(volume, 0), 1)
        let window = setup == self.setup ? AudioSessionChanges.settle : AudioSessionChanges.newSetupSettle
        self.setup = setup
        func recent(_ change: ContinuousClock.Instant?) -> Bool { change.map { now < $0 + window } ?? false }
        let quiet = recent(lastChange) || recent(systemChange) || newSetupUntil.map { now < $0 } ?? false
        guard !quiet, abs(volume - level) >= Self.sameLevel else {
            level = volume
            return
        }
        changed(to: volume, route: VolumeRoute.of(port: setup.output))
    }

    /// The system changed the session (route, interruption, media services reset): reports soon after it are the
    /// session's (``reported(_:setup:lastChange:at:)``).
    func sessionChanged(at now: ContinuousClock.Instant = .now) {
        systemChange = now
    }

    /// The app's own session change ended with the session at [volume] and [setup]: they are the level and setup the next
    /// key starts from, so the first key after a console stream sets up its session shows the dial even when iOS reported
    /// nothing for the change. A report within ``AudioSessionChanges/newSetupSettle`` of a new setup is still the setup's.
    func rebased(_ volume: Double, setup: VolumeSessionSetup, at now: ContinuousClock.Instant = .now) {
        if setup != self.setup { newSetupUntil = now + AudioSessionChanges.newSetupSettle }
        self.setup = setup
        level = min(max(volume, 0), 1)
    }

    /// The volume changed by a key: the dial shows it and leaves 1.5 s after the last change.
    func changed(to volume: Double, route: VolumeRoute) {
        if motion == nil { initialLevel = level }
        level = min(max(volume, 0), 1)
        self.route = route
        visible = true
        let now = Date()
        run(VolumeDialMotion(leaving: false, from: reducedMotion ? VolumeDialMotion.shown : motion?.frame(at: now) ?? VolumeDialMotion.hidden,
                             start: now))
        hide?.cancel()
        hide = Task { [weak self] in
            guard let hold = self?.hold else { return }
            try? await Task.sleep(for: hold)
            guard !Task.isCancelled, let self else { return }
            visible = false
            if reducedMotion {
                run(nil)
            } else {
                let now = Date()
                run(VolumeDialMotion(leaving: true, from: motion?.frame(at: now) ?? VolumeDialMotion.shown, start: now))
            }
        }
    }

    /// Starts [next] (nil: off screen); the dial is gone when an exit ends.
    private func run(_ next: VolumeDialMotion?) {
        motion = next
        settle?.cancel()
        guard let next, !reducedMotion else {
            moving = false
            return
        }
        moving = true
        settle = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(Int(next.duration)))
            guard !Task.isCancelled, let self else { return }
            moving = false
            if next.leaving { motion = nil }
        }
    }
}

/// The dial over everything, at the approved place: centred, 864 of the stage's 1080 pixels down (bottom clearance 92).
struct VolumeDialHost: View {
    /// The PlayStation tab or a PlayStation stream: the dial in the PlayStation palette (Android `VolumeHud`'s `playStation`).
    let playStation: Bool
    /// The chosen palette's colours over the video (Android `VolumeDial`'s `palette`).
    let palette: DelosColors
    @State private var model = VolumeDialModel()
    @Environment(\.duo) private var duo
    @Environment(\.stage) private var stage
    @Environment(\.reducedMotion) private var reducedMotion

    var body: some View {
        ZStack {
            if let motion = model.motion {
                GeometryReader { geometry in
                    let side = stage.px(248)
                    // Over a stream on iPhone Duo in the half that keeps it whole; the shell stands in one half anyway
                    let room = duo.flatMap { $0.window.size == geometry.size ? StreamDuo.single($0) : nil } ?? CGRect(origin: .zero, size: geometry.size)
                    let centreY = room.minY + min(room.height * 0.8, room.height - stage.px(124 + 92))
                    // The frames of ``VolumeDialMotion`` drawn as they are, not a transition: the dial's offset transition was
                    // not animated, so the exit dropped it 16 px in one frame and only then faded it out
                    TimelineView(.animation(paused: !model.moving)) { context in
                        let frame = model.moving ? motion.frame(at: context.date) : motion.end
                        VolumeDial(level: model.level, initialLevel: model.initialLevel, route: model.route, look: playStation ? .playStation : .of(palette))
                            .frame(width: side, height: side)
                            .opacity(frame.opacity)
                            .offset(y: stage.px(frame.drop))
                            .position(x: room.midX, y: centreY)
                    }
                }
            }
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
        .onAppear {
            model.reducedMotion = reducedMotion
            model.start()
            #if os(iOS)
            VolumeHider.shared.start()
            #endif
        }
        .onChange(of: reducedMotion) { _, now in model.reducedMotion = now }
    }
}

/// The dial itself (Android `VolumeDial`): a Liquid Glass circle with the level's ring, the output's icon and the
/// percentage on it.
struct VolumeDial: View {
    let level: Double
    /// The volume before the keys: the ring fills from it.
    let initialLevel: Double
    let route: VolumeRoute
    let look: Look
    @Environment(\.stage) private var stage
    @Environment(\.reducedMotion) private var reducedMotion
    /// The level the ring draws, retargeted from where it is (nil: the initial level).
    @State private var fill: Double?

    /// The dial's colours: the approved prototype's (`volume-C-final.html`) in the chosen palette, or the PlayStation palette's (Android
    /// `VolumeDial`'s `palette` and `playStation`). It stays dark over the video and the shell in either.
    struct Look: Equatable {
        let text: RGBA
        let text2: RGBA
        let accent: RGBA
        /// ``accent`` as the colour of the Bluetooth glyph on its badge.
        let accentText: RGBA
        let badge: RGBA
        /// The glass's tint: the darker end of the prototype's 72 % gradient.
        let glass: RGBA

        /// The prototype's in [palette] (the dark theme's colours), with the palette's accent (VolumeDial.kt:43-49).
        static func of(_ palette: DelosColors) -> Look {
            Look(
                text: RGBA(red: 0xEE / 255, green: 0xF3 / 255, blue: 0xFB / 255),
                text2: RGBA(red: 0xB9 / 255, green: 0xC5 / 255, blue: 0xD8 / 255),
                accent: palette.accent, accentText: palette.accentText,
                badge: palette.inPalette(RGBA(red: 0x17 / 255, green: 0x23 / 255, blue: 0x35 / 255)),
                glass: palette.inPalette(RGBA(red: 0x0A / 255, green: 0x11 / 255, blue: 0x1D / 255, alpha: 0.72)))
        }
        static let playStation = Look(
            text: DelosColors.playStation.text, text2: DelosColors.playStation.text2, accent: DelosColors.playStation.accent, accentText: DelosColors.playStation.overVideo.accentText,
            badge: DelosColors.playStation.surface.opacity(1), glass: DelosColors.playStation.bg.opacity(0.72))
    }

    var body: some View {
        let muted = VolumeDialModel.percent(level) == 0
        ZStack {
            // The body is the top bar's glass (one glass pass, its own rim and light), in the palette's tint: the ring,
            // the icon and the percentage lie on it
            ChromeGlass(Circle(), tint: look.glass)
            Circle()
                .stroke(look.text.opacity(0.125).color, lineWidth: stage.px(8))
                .frame(width: stage.px(182), height: stage.px(182))
            Circle()
                .trim(from: 0, to: muted ? 0 : min(max(fill ?? initialLevel, 0), 1))
                .stroke(look.accent.color, style: StrokeStyle(lineWidth: stage.px(8), lineCap: .round))
                .rotationEffect(.degrees(-90))
                .frame(width: stage.px(182), height: stage.px(182))
            VStack(spacing: stage.px(8)) {
                ZStack(alignment: .bottomTrailing) {
                    Text(muted ? Symbols.playerMuted : route == .speaker ? Symbols.speaker : Symbols.volumeHeadphones)
                        .font(DelosFonts.symbol(stage.tpx(42), filled: false))
                        .foregroundStyle((muted ? look.text2 : look.text).color)
                        .frame(width: stage.px(46), height: stage.px(42))
                    if !muted, route == .bluetooth {
                        Text(Symbols.volumeBluetooth)
                            .font(DelosFonts.symbol(stage.tpx(22), filled: false))
                            .foregroundStyle(look.accentText.color)
                            .frame(width: stage.px(24), height: stage.px(28))
                            .background(look.badge.color, in: RoundedRectangle(cornerRadius: stage.px(8)))
                            .offset(x: stage.px(10), y: stage.px(3))
                    }
                }
                HStack(alignment: .firstTextBaseline, spacing: stage.px(4)) {
                    Text("\(VolumeDialModel.percent(level))")
                        .font(DelosFonts.unbounded(stage.tpx(32), .medium))
                        .tracking(-stage.tpx(32) * 0.05)
                        .foregroundStyle(look.text.color)
                    Text(verbatim: "%")
                        .font(DelosFonts.figtree(stage.tpx(17), .medium))
                        .foregroundStyle(look.text2.color)
                }
            }
        }
        .environment(\.colorScheme, .dark)
        // Switching between the PC and the PlayStation world while the dial shows cross-fades its colours (Android: 600 ms)
        .animation(reducedMotion ? nil : Motion.fastOutSlowIn(600), value: look)
        .onAppear { follow(level) }
        .onChange(of: level) { _, now in follow(now) }
    }

    /// The ring fills to [level] with the focus spring (Android: 420 ms `EaseSpring`), at once with reduced motion.
    private func follow(_ level: Double) {
        if reducedMotion {
            fill = level
        } else {
            withAnimation(Motion.spring(Motion.focus)) { fill = level }
        }
    }
}

/// Where the volume hider goes: iOS shows its own volume display for the volume keys unless a system volume view
/// (`MPVolumeView`) lies, not hidden, in a window that is on screen. Each foreground scene's key window gets one (the shell's,
/// the stream's, an external display's), re-planned when another window becomes key or a scene comes to the foreground:
/// a view in a SwiftUI layer was not enough, iOS showed its display next to the dial.
enum VolumeHiderPlan {
    /// The windows of [keyWindows] that do not hold a hider yet ([hosting]: the windows that hold one).
    static func attach<Window: Equatable>(keyWindows: [Window], hosting: [Window]) -> [Window] {
        keyWindows.filter { !hosting.contains($0) }
    }
}

#if os(iOS)
/// The system volume views that keep iOS's volume display away while DELOS is in the foreground: one per foreground key
/// window, 1 × 1 pixel just outside the window's corner, opaque and not hidden (the known-good form; an alpha of 0.01 in
/// a SwiftUI layer let the system display through).
@MainActor
final class VolumeHider {
    static let shared = VolumeHider()
    private var views: [MPVolumeView] = []
    private var observers: [any NSObjectProtocol] = []

    /// Starts keeping the hiders in place (once; ``VolumeDialHost`` calls it).
    func start() {
        guard observers.isEmpty else { return }
        for name in [UIWindow.didBecomeKeyNotification, UIScene.didActivateNotification, UIScene.willEnterForegroundNotification] {
            observers.append(NotificationCenter.default.addObserver(forName: name, object: nil, queue: .main) { _ in
                MainActor.assumeIsolated { VolumeHider.shared.update() }
            })
        }
        update()
    }

    /// The key windows of the foreground scenes.
    var keyWindows: [UIWindow] {
        UIApplication.shared.connectedScenes
            .filter { $0.activationState == .foregroundActive || $0.activationState == .foregroundInactive }
            .compactMap { ($0 as? UIWindowScene)?.keyWindow }
    }

    /// The windows that hold a hider now.
    var hosting: [UIWindow] { views.compactMap(\.window) }

    func update() {
        views.removeAll { $0.window == nil }
        for window in VolumeHiderPlan.attach(keyWindows: keyWindows, hosting: hosting) {
            let view = MPVolumeView(frame: CGRect(x: -100, y: -100, width: 1, height: 1))
            view.isUserInteractionEnabled = false
            view.isAccessibilityElement = false
            window.addSubview(view)
            views.append(view)
        }
    }
}
#endif
