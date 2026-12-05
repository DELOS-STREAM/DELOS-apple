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

/// The hardware volume keys' dial (DELOS for Android 1.4.0, `docs/gui/STREAM_MENU.md` §1.7, `shell/ui/VolumeDial.kt`,
/// `shell/VolumeHud.android.kt`), on iPhone and iPad: one display-only dial in the shell and the stream, including the
/// stream menu, with no focus, touch or controller target. It replaces the system's volume display: a volume view kept in
/// the window (``VolumeKeySink``) makes iOS leave its own display out, and the dial follows the system's output volume.
///
/// iOS reports the volume (0…1, 16 steps), not the key press: Volume Up at full and Volume Down at zero show nothing, and
/// the dial shows the percentage of the system volume (Android: 0–15 steps). Apple TV's volume belongs to the TV or the
/// receiver and the Mac's volume keys to the system, so neither shows the dial (``isSupported``).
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

    /// The volume shown, 0…1.
    private(set) var level = 0.0
    /// The volume when the dial appeared (the ring's start).
    private(set) var initialLevel = 0.0
    private(set) var route = VolumeRoute.speaker
    private(set) var visible = false
    private var hide: Task<Void, Never>?
    #if os(iOS)
    private var observation: NSKeyValueObservation?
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
        observation = session.observe(\.outputVolume, options: [.new]) { [weak self] session, _ in
            let volume = Double(session.outputVolume)
            let port = session.currentRoute.outputs.first?.portType.rawValue
            Task { @MainActor in self?.changed(to: volume, route: VolumeRoute.of(port: port)) }
        }
        #endif
    }

    /// The system volume changed (a volume key): the dial shows it and hides 1.5 s after the last change.
    func changed(to volume: Double, route: VolumeRoute) {
        if !visible { initialLevel = level }
        level = min(max(volume, 0), 1)
        self.route = route
        visible = true
        hide?.cancel()
        hide = Task { [weak self] in
            guard let hold = self?.hold else { return }
            try? await Task.sleep(for: hold)
            guard !Task.isCancelled else { return }
            self?.visible = false
        }
    }
}

/// The dial over everything, at the approved place: centred, 864 of the stage's 1080 pixels down (bottom clearance 92).
struct VolumeDialHost: View {
    @State private var model = VolumeDialModel()
    @Environment(\.stage) private var stage
    @Environment(\.reducedMotion) private var reducedMotion

    var body: some View {
        ZStack {
            #if os(iOS)
            VolumeKeySink().frame(width: 1, height: 1).opacity(0.01)
            #endif
            GeometryReader { geometry in
                let side = stage.px(248)
                let centreY = min(geometry.size.height * 0.8, geometry.size.height - stage.px(124 + 92))
                if model.visible {
                    VolumeDial(level: model.level, route: model.route)
                        .frame(width: side, height: side)
                        .position(x: geometry.size.width / 2, y: centreY)
                        .transition(reducedMotion ? .identity : .asymmetric(
                            insertion: .opacity.animation(.timingCurve(0.16, 1, 0.3, 1, duration: Motion.fade / 1000))
                                .combined(with: .offset(y: stage.px(16)).animation(.timingCurve(0.16, 1, 0.3, 1, duration: 0.62))),
                            removal: .opacity.combined(with: .offset(y: stage.px(16)))
                                .animation(.timingCurve(0.5, 0, 0.75, 0, duration: Motion.exit / 1000))))
                }
            }
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
        .onAppear { model.start() }
    }
}

/// The dial itself (Android `VolumeDial`): a circular glass with the level's gold ring, the output's icon and the
/// percentage.
struct VolumeDial: View {
    let level: Double
    let route: VolumeRoute
    @Environment(\.stage) private var stage
    @Environment(\.reducedMotion) private var reducedMotion

    static let accent = Color(red: 0xF6 / 255, green: 0xB7 / 255, blue: 0x3C / 255)
    static let text = Color(red: 0xEE / 255, green: 0xF3 / 255, blue: 0xFB / 255)
    static let text2 = Color(red: 0xB9 / 255, green: 0xC5 / 255, blue: 0xD8 / 255)
    static let glassTop = Color(red: 0x1E / 255, green: 0x2A / 255, blue: 0x3F / 255).opacity(0.72)
    static let glassBottom = Color(red: 0x0A / 255, green: 0x11 / 255, blue: 0x1D / 255).opacity(0.72)
    static let badge = Color(red: 0x17 / 255, green: 0x23 / 255, blue: 0x35 / 255)

    var body: some View {
        let muted = VolumeDialModel.percent(level) == 0
        ZStack {
            // Glass (DESIGN_SYSTEM: every translucent surface), tinted with the prototype's darker glass colour
            GlassShape(Circle(), tint: RGBA(red: 0x0A / 255, green: 0x11 / 255, blue: 0x1D / 255, alpha: 0.72), role: .panel, share: 1)
            Circle().fill(LinearGradient(colors: [Self.glassTop, Self.glassBottom], startPoint: .topLeading, endPoint: .bottomTrailing))
            Circle().strokeBorder(Self.text2.opacity(0.18), lineWidth: stage.px(1))
            Circle()
                .stroke(Self.text.opacity(0.125), lineWidth: stage.px(8))
                .frame(width: stage.px(182), height: stage.px(182))
            Circle()
                .trim(from: 0, to: muted ? 0 : level)
                .stroke(Self.accent, style: StrokeStyle(lineWidth: stage.px(8), lineCap: .round))
                .rotationEffect(.degrees(-90))
                .frame(width: stage.px(182), height: stage.px(182))
                .animation(reducedMotion ? nil : .timingCurve(0.34, 1.56, 0.64, 1, duration: Motion.focus / 1000), value: level)
            VStack(spacing: stage.px(8)) {
                ZStack(alignment: .bottomTrailing) {
                    Text(muted ? Symbols.playerMuted : route == .speaker ? Symbols.speaker : Symbols.volumeHeadphones)
                        .font(DelosFonts.symbol(stage.tpx(42), filled: false))
                        .foregroundStyle(muted ? Self.text2 : Self.text)
                        .frame(width: stage.px(46), height: stage.px(42))
                    if !muted, route == .bluetooth {
                        Text(Symbols.volumeBluetooth)
                            .font(DelosFonts.symbol(stage.tpx(22), filled: false))
                            .foregroundStyle(Self.accent)
                            .frame(width: stage.px(24), height: stage.px(28))
                            .background(Self.badge, in: RoundedRectangle(cornerRadius: stage.px(8)))
                            .offset(x: stage.px(10), y: stage.px(3))
                    }
                }
                HStack(alignment: .firstTextBaseline, spacing: stage.px(4)) {
                    Text("\(VolumeDialModel.percent(level))")
                        .font(DelosFonts.unbounded(stage.tpx(32), .medium))
                        .tracking(-stage.tpx(32) * 0.05)
                        .foregroundStyle(Self.text)
                    Text(verbatim: "%")
                        .font(DelosFonts.figtree(stage.tpx(17), .medium))
                        .foregroundStyle(Self.text2)
                }
            }
        }
        .clipShape(Circle())
        .environment(\.colorScheme, .dark)
    }
}

#if os(iOS)
/// A system volume view kept in the window: while one is on screen, iOS does not show its own volume display for the
/// volume keys (the dial replaces it, as Android's replaces the system panel).
private struct VolumeKeySink: UIViewRepresentable {
    func makeUIView(context: Context) -> MPVolumeView {
        let view = MPVolumeView(frame: CGRect(x: 0, y: 0, width: 1, height: 1))
        view.isUserInteractionEnabled = false
        return view
    }

    func updateUIView(_ uiView: MPVolumeView, context: Context) {}
}
#endif
