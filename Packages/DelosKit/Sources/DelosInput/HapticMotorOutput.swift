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
    /// The intensity control of the playing pattern, sent again when the pattern is started again.
    private var intensity: Float = 0
    /// Starts the pattern again when it has run out while the rumble goes on (``patternSeconds(pulse:endless:)``).
    private var restart: Task<Void, Never>?

    init(engine: CHHapticEngine, endless: Bool) {
        self.engine = engine
        self.endless = endless
    }

    /// How long a pulsed pattern runs before it is started again (the plain player cannot loop).
    static let pulsedPatternSeconds = 60.0
    /// How long the device's continuous event runs before it is started again (the Taptic Engine's longest event).
    static let deviceEventSeconds = 30.0

    func set(amplitude: Int, pulseMilliseconds: Double, sharpness: Float?) throws {
        if amplitude == 0 {
            restart?.cancel()
            if playing { try player?.stop(atTime: CHHapticTimeImmediate) }
            playing = false
            return
        }
        if player == nil {
            try engine.start()
            player = try engine.makePlayer(with: CHHapticPattern(
                events: Self.events(pulse: pulseMilliseconds / 1000, endless: endless, sharpness: sharpness), parameters: []))
        }
        intensity = Float(amplitude) / 255
        try sendIntensity()
        if !playing {
            try player?.start(atTime: CHHapticTimeImmediate)
            playing = true
            scheduleRestart(after: Self.patternSeconds(pulse: pulseMilliseconds / 1000, endless: endless))
        }
    }

    private func sendIntensity() throws {
        try player?.sendParameters([CHHapticDynamicParameter(parameterID: .hapticIntensityControl, value: intensity, relativeTime: 0)],
                                   atTime: CHHapticTimeImmediate)
    }

    /// A pattern of fixed length ends on its own while `playing` stays true; it is started again at its end for as long
    /// as the rumble goes on (an endless event never ends).
    private func scheduleRestart(after seconds: Double?) {
        restart?.cancel()
        restart = nil
        guard let seconds else { return }
        restart = Task { [weak self] in
            try? await Task.sleep(for: .seconds(seconds))
            guard !Task.isCancelled, let self, self.playing, let player = self.player else { return }
            try? player.start(atTime: CHHapticTimeImmediate)
            try? self.sendIntensity()
            self.scheduleRestart(after: seconds)
        }
    }

    /// How long the pattern of ``events(pulse:endless:sharpness:)`` runs; nil: it never ends.
    static func patternSeconds(pulse: Double, endless: Bool) -> Double? {
        if pulse > 0 { return pulsedPatternSeconds }
        return endless ? nil : deviceEventSeconds
    }

    /// One continuous event (endless on a controller, ``deviceEventSeconds`` on the device), or on/off pulses of `pulse`
    /// seconds for ``pulsedPatternSeconds``.
    static func events(pulse: Double, endless: Bool, sharpness: Float? = nil) -> [CHHapticEvent] {
        var full = [CHHapticEventParameter(parameterID: .hapticIntensity, value: 1)]
        if let sharpness { full.append(CHHapticEventParameter(parameterID: .hapticSharpness, value: sharpness)) }
        guard pulse > 0 else {
            let duration = endless ? TimeInterval(GCHapticDurationInfinite) : deviceEventSeconds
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
        restart?.cancel()
        restart = nil
        player = nil
        playing = false
    }
}
