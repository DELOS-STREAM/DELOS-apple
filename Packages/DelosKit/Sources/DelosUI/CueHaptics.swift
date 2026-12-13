import CoreHaptics
import DelosCore
import DelosInput
import Foundation
import GameController

/// One cue's buzz (`Buzz`, CueHaptics.kt:3-4): a waveform of on/off timings (ms) and their strength (0 off, 255 full).
struct Buzz: Equatable, Sendable {
    let timings: [Int]
    let amplitudes: [Int]
}

/// Something that can play a ``Buzz``: one game controller's haptics (`Rumbler`, CueHaptics.kt:6-9).
@MainActor
protocol Rumbler: AnyObject {
    func play(_ buzz: Buzz)
}

/// Where the interface haptics of a cue go (`CueHaptics`, CueHaptics.kt:11-53): every connected game controller that can
/// vibrate ([controllers], asked on each cue), and the device itself ([device]) only when no such controller is there
/// (owner, 2026-11-29: with a controller in hand the player feels the controller, not the device). Cues in ``noHaptics``
/// and the haptics switch off play nothing anywhere.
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
        guard enabled, !Self.noHaptics.contains(cue) else { return }
        let pads = controllers()
        if pads.isEmpty {
            device(cue)
            return
        }
        guard let buzz = Self.buzz(for: cue) else { return }
        pads.forEach { $0.play(buzz) }
    }

    /// Cues without a buzz (`NO_HAPTICS`): undo (the toast's action), and what the app announces on its own (toasts, a
    /// controller coming or going, the end of a stream): a vibration there would feel like a press that did not happen.
    static let noHaptics: Set<Cue> = Set(Cue.allCases.filter { $0.haptic == .none })

    /// The controller pulses (`buzzFor`, CueHaptics.kt:40-51): long enough for a rumble motor to spin up, tested on the
    /// Odin (40 ms at 70 % cannot be felt, 80 ms at full strength clearly; 70 / 100 ms felt too strong).
    static func buzz(for cue: Cue) -> Buzz? {
        switch cue.haptic {
        case .tick: Buzz(timings: [0, 50], amplitudes: [0, full])
        case .confirm: Buzz(timings: [0, 70], amplitudes: [0, full])
        case .reject: Buzz(timings: [0, 60, 80, 60], amplitudes: [0, full, 0, full])
        case .none: nil
        }
    }

    static let full = 255
}

/// The interface haptics of one connected game controller (Android's `InputDevice` vibrator manager,
/// Feedback.kt:419-449): a haptics-only engine on its handles, made on the first cue and made again after a failure.
@MainActor
final class ControllerCueRumbler: Rumbler {
    private let controller: GCController
    private var engine: CHHapticEngine?

    init(controller: GCController) { self.controller = controller }

    /// Whether [controller] gets interface haptics: an external controller with rumble motors. One attached to the device
    /// (a phone grip) is left out like Android's built-in controls: the device's own haptics reach the hand. A Razer Kishi
    /// is left out too: its GameController motors do nothing (``KishiCueRumbler`` plays its cues).
    static func vibrates(_ controller: GCController) -> Bool {
        guard !controller.isAttachedToDevice, !KishiCues.isKishi(controller), let haptics = controller.haptics else { return false }
        return locality(haptics) != nil
    }

    private static func locality(_ haptics: GCDeviceHaptics) -> GCHapticsLocality? {
        let localities = haptics.supportedLocalities
        return [GCHapticsLocality.handles, .all, .default].first { localities.contains($0) }
    }

    func play(_ buzz: Buzz) {
        var events: [CHHapticEvent] = []
        var time = 0.0
        for (index, milliseconds) in buzz.timings.enumerated() {
            let duration = Double(milliseconds) / 1000
            let amplitude = index < buzz.amplitudes.count ? buzz.amplitudes[index] : 0
            if amplitude > 0, duration > 0 {
                events.append(CHHapticEvent(
                    eventType: .hapticContinuous,
                    parameters: [CHHapticEventParameter(parameterID: .hapticIntensity, value: Float(amplitude) / Float(CueHaptics.full))],
                    relativeTime: time, duration: duration))
            }
            time += duration
        }
        guard !events.isEmpty, let engine = engine ?? makeEngine() else { return }
        do {
            try engine.start()
            try engine.makePlayer(with: CHHapticPattern(events: events, parameters: [])).start(atTime: CHHapticTimeImmediate)
        } catch {
            // Made again on the next cue (the haptic server may have restarted)
            DiagLog.w("Feedback", "Interface haptics failed on \(controller.vendorName ?? "controller"): \(error.localizedDescription)")
            self.engine = nil
        }
    }

    private func makeEngine() -> CHHapticEngine? {
        guard let haptics = controller.haptics, let locality = Self.locality(haptics),
              let created = haptics.createEngine(withLocality: locality) else { return nil }
        // Haptics only, as the stream's rumble engines: one that may play audio initializes against the app's audio session
        created.playsHapticsOnly = true
        created.isAutoShutdownEnabled = true
        created.resetHandler = { [weak self] in Task { @MainActor in self?.engine = nil } }
        engine = created
        return created
    }
}

/// A wired Razer Kishi V3 Pro (XL)'s interface haptics (`kishiPulses`, Feedback.android.kt): each pulse of a buzz plays as a
/// short click on both of its channels through the Kishi output (``KishiCues``). Counted whenever DELOS can vibrate the
/// Kishi, also on an iPad it is clipped to: the iPad has no motor of its own to reach the hand.
@MainActor
final class KishiCueRumbler: Rumbler {
    func play(_ buzz: Buzz) {
        KishiCues.click(timings: buzz.timings, amplitudes: buzz.amplitudes)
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
