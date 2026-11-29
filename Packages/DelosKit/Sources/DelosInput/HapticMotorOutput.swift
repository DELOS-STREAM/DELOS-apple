import CoreHaptics

/// Hardware boundary shared by the PC translator and console envelope. A level change must not restart playback.
@MainActor
protocol HapticMotorOutput: AnyObject {
    func set(amplitude: Int, pulseMilliseconds: Double) throws
    func stop() throws
    func reset()
}

@MainActor
final class CoreHapticMotorOutput: HapticMotorOutput {
    private let engine: CHHapticEngine
    private var player: (any CHHapticAdvancedPatternPlayer)?
    private var playing = false

    init(engine: CHHapticEngine) { self.engine = engine }

    func set(amplitude: Int, pulseMilliseconds: Double) throws {
        if amplitude == 0 {
            if playing { try player?.stop(atTime: CHHapticTimeImmediate) }
            playing = false
            return
        }
        if player == nil {
            try engine.start()
            let pulse = pulseMilliseconds / 1000
            let event = CHHapticEvent(eventType: .hapticContinuous,
                parameters: [CHHapticEventParameter(parameterID: .hapticIntensity, value: 1)],
                relativeTime: 0, duration: pulse > 0 ? pulse : 30)
            let created = try engine.makeAdvancedPlayer(with: CHHapticPattern(events: [event], parameters: []))
            created.loopEnabled = true
            created.loopEnd = pulse > 0 ? pulse * 2 : 30
            player = created
        }
        try player?.sendParameters([CHHapticDynamicParameter(
            parameterID: .hapticIntensityControl, value: Float(amplitude) / 255, relativeTime: 0)],
            atTime: CHHapticTimeImmediate)
        if !playing { try player?.start(atTime: CHHapticTimeImmediate); playing = true }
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
