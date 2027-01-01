import CoreHaptics
import DelosCore
import DelosInput
import Foundation
import GameController

/// Something that can play a cue's feel (``CueHaptic``) in its own way: one game controller's haptics (`Rumbler`,
/// CueHaptics.kt).
@MainActor
protocol Rumbler: AnyObject {
    func play(_ haptic: CueHaptic)
}

/// Where the interface haptics of a cue go (`CueHaptics`, CueHaptics.kt): every connected game controller that can vibrate
/// ([controllers], asked on each cue), and the device itself ([device]) only when no such controller is there (owner,
/// 2026-11-29: with a controller in hand the player feels the controller, not the device). Cues in ``noHaptics`` and the
/// haptics switch off play nothing anywhere. A controller plays the five feels (``CueHaptic``) as well as it can, the iPhone each cue's
/// own pattern (``PhoneCuePlayer``).
@MainActor
final class CueHaptics {
    var enabled = true
    private let device: @MainActor (Cue) -> Void
    private let controllers: @MainActor () -> [any Rumbler]

    init(device: @escaping @MainActor (Cue) -> Void, controllers: @escaping @MainActor () -> [any Rumbler]) {
        self.device = device
        self.controllers = controllers
    }

    func play(_ cue: Cue) {
        guard enabled else { return }
        let pads = controllers()
        if pads.isEmpty {
            // The device knows by itself which cues have a pattern
            device(cue)
            return
        }
        let haptic = cue.haptic
        guard haptic != .none else { return }
        pads.forEach { $0.play(haptic) }
    }

    /// A connected controller takes the haptics, not the device.
    var onControllers: Bool { !controllers().isEmpty }

    /// Cues without a feel (`NO_HAPTICS`): undo (the toast's action), and what the app announces on its own (toasts, a
    /// controller coming or going, the end of a stream): a vibration there would feel like a press that did not happen.
    static let noHaptics: Set<Cue> = Set(Cue.allCases.filter { $0.haptic == .none })

    /// The time from the start of one half of a double (an error) to the start of the other, on every output
    /// (`DOUBLE_GAP_MS`): long enough that the two buzzes feel clearly apart.
    nonisolated static let doubleGapMilliseconds = 200
}

/// One tap of a cue on Core Haptics (GameController pads, the iPhone's Taptic Engine): a transient tap, or with a
/// [duration] a continuous one shaped by its [envelope].
struct CueTap: Equatable, Sendable {
    var time: Double
    var intensity: Float
    var sharpness: Float
    var duration: Double = 0
    var envelope: Envelope = .flat

    /// How a continuous tap's strength (and a sweep's sharpness) moves over its duration.
    enum Envelope: Equatable, Sendable {
        /// Held as it is.
        case flat
        /// Full at the start, fading out: the ringing body of a click.
        case decay
        /// Fading in slowly to the top late in the tap, then out: a soft swell.
        case swell
        /// Ramping up to full while the sharpness rises from dull to crisp: a sweep.
        case sweep
        /// Growing from half to full, and easing off at the very end: the soft body under rising taps.
        case rise
        /// Sinking from full to less than half: the soft body under falling taps.
        case fall

        /// The strength over the tap (0...1 of its duration); empty: held.
        var strength: [(at: Double, level: Float)] {
            switch self {
            case .flat: []
            case .decay: [(0, 1), (1, 0.15)]
            case .swell: [(0, 0.15), (0.7, 1), (1, 0)]
            case .sweep: [(0, 0.4), (0.8, 1), (1, 0.6)]
            case .rise: [(0, 0.5), (0.9, 1), (1, 0.7)]
            case .fall: [(0, 1), (1, 0.4)]
            }
        }

        /// The strength [fraction] of the way through the tap; after it, its last.
        func level(at fraction: Double) -> Float {
            let points = strength
            guard let after = points.firstIndex(where: { $0.at >= fraction }) else { return points.last?.level ?? 1 }
            guard after > 0 else { return points[after].level }
            let from = points[after - 1], to = points[after]
            return from.level + (to.level - from.level) * Float((fraction - from.at) / (to.at - from.at))
        }
    }
}

/// The feels as Core Haptics taps, the same on both grips (``ControllerCueRumbler``). They differ
/// in length, rhythm, sharpness and envelope at once (owner, 2026-12-13: a bit stronger, and clearly different): a tick is
/// one short, full, sharpest tap; a click a firm tap over a dull body that rings and fades (a two-stage thunk, 70 ms); a
/// soft click a dull, gentle swell (180 ms, the longest and weakest); a double two buzzes (a sharp tap over a 50 ms
/// continuous buzz) ``CueHaptics/doubleGapMilliseconds`` apart; a swipe a 140 ms sweep that ramps up while it sharpens.
enum CueTaps {
    static func taps(for haptic: CueHaptic) -> [CueTap] {
        switch haptic {
        case .tick: [CueTap(time: 0, intensity: 1, sharpness: 1)]
        case .click:
            [CueTap(time: 0, intensity: 1, sharpness: 0.5),
             CueTap(time: 0, intensity: 0.9, sharpness: 0.15, duration: 0.07, envelope: .decay)]
        case .soft: [CueTap(time: 0, intensity: 0.75, sharpness: 0, duration: 0.18, envelope: .swell)]
        case .double:
            [0, Double(CueHaptics.doubleGapMilliseconds) / 1000].flatMap { time in
                [CueTap(time: time, intensity: 1, sharpness: 0.8),
                 CueTap(time: time, intensity: 1, sharpness: 0.6, duration: 0.05)]
            }
        case .swipe: [CueTap(time: 0, intensity: 0.9, sharpness: 0.4, duration: 0.14, envelope: .sweep)]
        case .none: []
        }
    }

    /// [haptic] as a pattern; nil for no feel.
    static func pattern(for haptic: CueHaptic) throws -> CHHapticPattern? {
        let taps = taps(for: haptic)
        return taps.isEmpty ? nil : try pattern(taps)
    }

    /// [taps] as a pattern. A shaped tap's curve scales everything that plays while it runs, so a pattern shapes one tap at most,
    /// and the transient taps over it are raised by what the curve takes from them.
    static func pattern(_ taps: [CueTap]) throws -> CHHapticPattern {
        let events = taps.map { tap in
            let parameters = [CHHapticEventParameter(parameterID: .hapticIntensity, value: intensity(of: tap, in: taps)),
                              CHHapticEventParameter(parameterID: .hapticSharpness, value: tap.sharpness)]
            return tap.duration > 0
                ? CHHapticEvent(eventType: .hapticContinuous, parameters: parameters, relativeTime: tap.time, duration: tap.duration)
                : CHHapticEvent(eventType: .hapticTransient, parameters: parameters, relativeTime: tap.time)
        }
        return try CHHapticPattern(events: events, parameterCurves: taps.flatMap(curves))
    }

    /// What [tap] asks for so that its own strength is felt under the curve of the shaped tap of [taps].
    static func intensity(of tap: CueTap, in taps: [CueTap]) -> Float {
        guard tap.duration == 0, let shaped = taps.first(where: { $0.envelope != .flat }), tap.time >= shaped.time else { return tap.intensity }
        return min(tap.intensity / shaped.envelope.level(at: (tap.time - shaped.time) / shaped.duration), 1)
    }

    /// The control curves that shape a continuous [tap] (``CueTap/Envelope``).
    private static func curves(_ tap: CueTap) -> [CHHapticParameterCurve] {
        func curve(_ parameter: CHHapticDynamicParameter.ID, _ points: [(at: Double, level: Float)]) -> CHHapticParameterCurve {
            CHHapticParameterCurve(parameterID: parameter, controlPoints: points.map {
                .init(relativeTime: tap.time + tap.duration * $0.at, value: $0.level)
            }, relativeTime: 0)
        }
        guard tap.envelope != .flat else { return [] }
        let strength = curve(.hapticIntensityControl, tap.envelope.strength)
        return tap.envelope == .sweep ? [strength, curve(.hapticSharpnessControl, [(0, -0.6), (1, 0.6)])] : [strength]
    }
}

/// Plays feels as ``CueTaps`` on one haptics engine, made on the first cue by [make] and made again after a failure.
@MainActor
final class CueTapPlayer {
    private let label: String
    private let make: @MainActor () -> CHHapticEngine?
    private var engine: CHHapticEngine?

    init(label: String, make: @escaping @MainActor () -> CHHapticEngine?) {
        self.label = label
        self.make = make
    }

    func play(_ haptic: CueHaptic) {
        guard let engine = engine ?? makeEngine() else { return }
        do {
            guard let pattern = try CueTaps.pattern(for: haptic) else { return }
            try engine.start()
            try engine.makePlayer(with: pattern).start(atTime: CHHapticTimeImmediate)
        } catch {
            // Made again on the next cue (the haptic server may have restarted)
            DiagLog.w("Feedback", "Interface haptics failed on \(label): \(error.localizedDescription)")
            self.engine = nil
        }
    }

    private func makeEngine() -> CHHapticEngine? {
        guard let created = make() else { return nil }
        // Haptics only, as the stream's rumble engines: one that may play audio initializes against the app's audio session
        created.playsHapticsOnly = true
        created.isAutoShutdownEnabled = true
        created.resetHandler = { @Sendable [weak self] in Task { @MainActor in self?.engine = nil } }
        engine = created
        return created
    }
}

/// The interface haptics of one connected game controller (Android's `InputDevice` vibrator manager, Feedback.android.kt):
/// ``CueTaps`` on a haptics-only engine on its handles (both grips alike).
@MainActor
final class ControllerCueRumbler: Rumbler {
    private let player: CueTapPlayer

    init(controller: GCController) {
        player = CueTapPlayer(label: controller.vendorName ?? "controller") { [weak controller] in
            guard let haptics = controller?.haptics, let locality = Self.locality(haptics) else { return nil }
            return haptics.createEngine(withLocality: locality)
        }
    }

    /// Whether [controller] gets interface haptics: an external controller with rumble motors. One attached to the device
    /// (a phone grip) is left out like Android's built-in controls: the device's own haptics reach the hand. A Razer Kishi
    /// is left out too: its GameController motors do nothing (``KishiCueRumbler`` plays its cues).
    static func vibrates(_ controller: GCController) -> Bool {
        guard !controller.isAttachedToDevice, !KishiCues.isKishi(controller), let haptics = controller.haptics else { return false }
        return locality(haptics) != nil
    }

    /// Both grips alike: the handles together, else the whole controller.
    private nonisolated static func locality(_ haptics: GCDeviceHaptics) -> GCHapticsLocality? {
        let localities = haptics.supportedLocalities
        return [GCHapticsLocality.handles, .all, .default].first { localities.contains($0) }
    }

    func play(_ haptic: CueHaptic) {
        player.play(haptic)
    }
}

/// A wired Razer Kishi V3 Pro (XL)'s interface haptics (`kishiPulses`, Feedback.android.kt): each feel as its Kishi clicks
/// (``clicks(for:sensa:)``) through the Kishi output (``KishiCues``). Counted whenever DELOS can vibrate the Kishi, also on
/// an iPad it is clipped to: the iPad has no motor of its own to reach the hand.
@MainActor
final class KishiCueRumbler: Rumbler {
    func play(_ haptic: CueHaptic) {
        KishiCues.play(Self.clicks(for: haptic, sensa: RazerHaptics.sensaConnected))
    }

    /// [haptic] as Kishi clicks (``RazerHaptics/clickFrames(_:sensa:)``, `kishiClicks`): a tick, a firm click, a soft click,
    /// two buzzes ``CueHaptics/doubleGapMilliseconds`` apart, or a swipe.
    static func clicks(for haptic: CueHaptic, sensa: Bool) -> [RazerClick] {
        func click(_ kind: RazerClickKind, at milliseconds: Int = 0) -> RazerClick {
            RazerClick(milliseconds: milliseconds, frames: RazerHaptics.clickFrames(kind, sensa: sensa))
        }
        return switch haptic {
        case .tick: [click(.tick)]
        case .click: [click(.firm)]
        case .soft: [click(.soft)]
        case .double: [click(.buzz), click(.buzz, at: CueHaptics.doubleGapMilliseconds)]
        case .swipe: [click(.swipe)]
        case .none: []
        }
    }
}

/// The connected controllers that can vibrate, each with its own ``ControllerCueRumbler`` kept while it stays connected,
/// and a Kishi DELOS can vibrate (one Kishi output for the app, ``KishiCueRumbler``).
@MainActor
final class ControllerCueRumblers {
    private var rumblers: [ObjectIdentifier: ControllerCueRumbler] = [:]
    private let kishi = KishiCueRumbler()

    /// Whether [controller] gets interface haptics (``DeviceHardware/interfaceHaptics``).
    static func vibrates(_ controller: GCController) -> Bool {
        ControllerCueRumbler.vibrates(controller) || KishiCues.vibrates(controller)
    }

    func current() -> [any Rumbler] {
        let connected = GCController.controllers()
        let pads = connected.filter(ControllerCueRumbler.vibrates)
        let ids = Set(pads.map(ObjectIdentifier.init))
        rumblers = rumblers.filter { ids.contains($0.key) }
        let rumbling: [any Rumbler] = pads.map { pad in
            let id = ObjectIdentifier(pad)
            if let rumbler = rumblers[id] { return rumbler }
            let rumbler = ControllerCueRumbler(controller: pad)
            rumblers[id] = rumbler
            return rumbler
        }
        return rumbling + (connected.contains(where: KishiCues.vibrates) ? [kishi] : [])
    }
}
