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
/// haptics switch off play nothing anywhere. Every output plays the same five feels (``CueHaptic``) as well as it can.
@MainActor
final class CueHaptics {
    var enabled = true
    private let device: @MainActor (CueHaptic) -> Void
    private let controllers: @MainActor () -> [any Rumbler]

    init(device: @escaping @MainActor (CueHaptic) -> Void, controllers: @escaping @MainActor () -> [any Rumbler]) {
        self.device = device
        self.controllers = controllers
    }

    func play(_ cue: Cue) {
        let haptic = cue.haptic
        guard enabled, haptic != .none else { return }
        let pads = controllers()
        if pads.isEmpty {
            device(haptic)
            return
        }
        pads.forEach { $0.play(haptic) }
    }

    /// Cues without a feel (`NO_HAPTICS`): undo (the toast's action), and what the app announces on its own (toasts, a
    /// controller coming or going, the end of a stream): a vibration there would feel like a press that did not happen.
    static let noHaptics: Set<Cue> = Set(Cue.allCases.filter { $0.haptic == .none })

    /// The time between the two taps of a double (an error), on every output (`DOUBLE_GAP_MS`).
    nonisolated static let doubleGapMilliseconds = 140
}

/// One tap of a cue's feel on Core Haptics (GameController pads, the iPhone's Taptic Engine): a transient tap, or with a
/// [duration] a continuous one whose strength rises and falls and whose sharpness rises (a swipe).
struct CueTap: Equatable {
    var time: Double
    var intensity: Float
    var sharpness: Float
    var duration: Double = 0
}

/// The feels as Core Haptics taps, the same on both grips (``ControllerCueRumbler``, the iPhone's own haptics): a tick is
/// short and sharp, a click full, a soft click weak and dull, a double two full taps, a swipe a brief continuous sweep.
enum CueTaps {
    static func taps(for haptic: CueHaptic) -> [CueTap] {
        switch haptic {
        case .tick: [CueTap(time: 0, intensity: 0.8, sharpness: 0.9)]
        case .click: [CueTap(time: 0, intensity: 1, sharpness: 0.6)]
        case .soft: [CueTap(time: 0, intensity: 0.6, sharpness: 0.1)]
        case .double:
            [CueTap(time: 0, intensity: 1, sharpness: 0.7),
             CueTap(time: Double(CueHaptics.doubleGapMilliseconds) / 1000, intensity: 1, sharpness: 0.7)]
        case .swipe: [CueTap(time: 0, intensity: 0.6, sharpness: 0.3, duration: swipeSeconds)]
        case .none: []
        }
    }

    /// How long a swipe lasts.
    static let swipeSeconds = 0.1

    /// [haptic] as a pattern; nil for no feel.
    static func pattern(for haptic: CueHaptic) throws -> CHHapticPattern? {
        let taps = taps(for: haptic)
        guard !taps.isEmpty else { return nil }
        let events = taps.map { tap in
            let parameters = [CHHapticEventParameter(parameterID: .hapticIntensity, value: tap.intensity),
                              CHHapticEventParameter(parameterID: .hapticSharpness, value: tap.sharpness)]
            return tap.duration > 0
                ? CHHapticEvent(eventType: .hapticContinuous, parameters: parameters, relativeTime: tap.time, duration: tap.duration)
                : CHHapticEvent(eventType: .hapticTransient, parameters: parameters, relativeTime: tap.time)
        }
        // A swipe swells and fades while its sharpness rises: a short soft sweep
        let curves = taps.filter { $0.duration > 0 }.flatMap { tap in
            [CHHapticParameterCurve(parameterID: .hapticIntensityControl, controlPoints: [
                .init(relativeTime: tap.time, value: 0.3),
                .init(relativeTime: tap.time + tap.duration * 0.6, value: 1),
                .init(relativeTime: tap.time + tap.duration, value: 0)], relativeTime: 0),
             CHHapticParameterCurve(parameterID: .hapticSharpnessControl, controlPoints: [
                .init(relativeTime: tap.time, value: -0.3),
                .init(relativeTime: tap.time + tap.duration, value: 0.5)], relativeTime: 0)]
        }
        return try CHHapticPattern(events: events, parameterCurves: curves)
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
        created.resetHandler = { [weak self] in Task { @MainActor in self?.engine = nil } }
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

    /// [haptic] as Kishi clicks (``RazerHaptics/clickReport(_:sensa:)``, `kishiClicks`): a tick, a firm click, a soft click,
    /// two ticks ``CueHaptics/doubleGapMilliseconds`` apart, or a swipe.
    static func clicks(for haptic: CueHaptic, sensa: Bool) -> [RazerClick] {
        func click(_ kind: RazerClickKind, at milliseconds: Int = 0) -> RazerClick {
            RazerClick(milliseconds: milliseconds, report: RazerHaptics.clickReport(kind, sensa: sensa))
        }
        return switch haptic {
        case .tick: [click(.tick)]
        case .click: [click(.firm)]
        case .soft: [click(.soft)]
        case .double: [click(.tick), click(.tick, at: CueHaptics.doubleGapMilliseconds)]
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
