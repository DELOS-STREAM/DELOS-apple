import CoreHaptics
import GameController

/// Hardware boundary shared by the PC translator and console envelope. A level change must not restart playback.
@MainActor
protocol HapticMotorOutput: AnyObject {
    func set(amplitude: Int, pulseMilliseconds: Double, sharpness: Float?) throws
    func stop() throws
    func reset()
}

/// A plain pattern player, not an advanced one: game controllers' haptics are played by gamecontrollerd, which rejects the
/// advanced player's calls ("Couldn't communicate with a helper application", CoreHaptics -4810/-4811), so a DualSense never
/// vibrated while the adaptive triggers worked. Chromium drives controllers the same way: one continuous event of infinite
/// length at full intensity, scaled live by the intensity control. A pulsed feel is a pattern of on/off events.
@MainActor
final class CoreHapticMotorOutput: HapticMotorOutput {
    private let engine: CHHapticEngine
    /// A controller's engine plays an endless event; the device's Taptic Engine takes events of up to 30 s.
    private let endless: Bool
    private var player: (any CHHapticPatternPlayer)?
    private var playing = false

    init(engine: CHHapticEngine, endless: Bool) {
        self.engine = engine
        self.endless = endless
    }

    /// How long a pulsed pattern runs before it is started again (the plain player cannot loop).
    static let pulsedPatternSeconds = 60.0

    func set(amplitude: Int, pulseMilliseconds: Double, sharpness: Float?) throws {
        if amplitude == 0 {
            if playing { try player?.stop(atTime: CHHapticTimeImmediate) }
            playing = false
            return
        }
        if player == nil {
            try engine.start()
            player = try engine.makePlayer(with: CHHapticPattern(
                events: Self.events(pulse: pulseMilliseconds / 1000, endless: endless, sharpness: sharpness), parameters: []))
        }
        try player?.sendParameters([CHHapticDynamicParameter(
            parameterID: .hapticIntensityControl, value: Float(amplitude) / 255, relativeTime: 0)],
            atTime: CHHapticTimeImmediate)
        if !playing { try player?.start(atTime: CHHapticTimeImmediate); playing = true }
    }

    /// One continuous event (endless on a controller, 30 s on the device), or on/off pulses of `pulse` seconds for
    /// ``pulsedPatternSeconds``.
    static func events(pulse: Double, endless: Bool, sharpness: Float? = nil) -> [CHHapticEvent] {
        var full = [CHHapticEventParameter(parameterID: .hapticIntensity, value: 1)]
        if let sharpness { full.append(CHHapticEventParameter(parameterID: .hapticSharpness, value: sharpness)) }
        guard pulse > 0 else {
            let duration = endless ? TimeInterval(GCHapticDurationInfinite) : 30
            return [CHHapticEvent(eventType: .hapticContinuous, parameters: full, relativeTime: 0, duration: duration)]
        }
        return stride(from: 0, to: pulsedPatternSeconds, by: pulse * 2).map {
            CHHapticEvent(eventType: .hapticContinuous, parameters: full, relativeTime: $0, duration: pulse)
        }
    }

    func stop() throws {
        defer { engine.stop(); reset() }
        if playing { try player?.stop(atTime: CHHapticTimeImmediate) }
    }

    func reset() {
        player = nil
        playing = false
    }
}
