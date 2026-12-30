import CoreHaptics
import DelosCore
import Foundation
import GameController

/// Hardware boundary shared by the PC translator and console envelope. A level change must not restart playback.
@MainActor
protocol HapticMotorOutput: AnyObject {
    func set(amplitude: Int, pulseMilliseconds: Double, sharpness: Float?) throws
    /// Ends the playback and stops the engine; a later level starts both again.
    func stop() throws
    /// Called after the system stopped or reset the engine: its playback is gone and starts again with the next level.
    var interrupted: (@MainActor () -> Void)? { get set }
}

/// A failed haptic call and the step it failed in; the message stays CoreHaptics' own.
struct HapticPlaybackError: LocalizedError {
    let step: String
    let underlying: any Error
    var errorDescription: String? { underlying.localizedDescription }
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
    var interrupted: (@MainActor () -> Void)?
    /// Names the engine in the diagnostic log ("Razer Kishi V3 Pro XL Left Handle").
    private let label: String
    /// What the engine played since the last summary line (``summarize(now:)``).
    private var starts = 0
    private var sends = 0
    private var peak = 0
    private var summaryAt: TimeInterval?

    init(engine: CHHapticEngine, endless: Bool, label: String) {
        self.engine = engine
        self.endless = endless
        self.label = label
        // CoreHaptics calls them on a queue of its own. Neither runs for our own stop(). The next level starts the engine again (player == nil).
        engine.stoppedHandler = { @Sendable [weak self] reason in
            Task { @MainActor in
                DiagLog.w("Rumble", "\(label): haptic engine stopped by the system (reason \(reason.rawValue))")
                self?.interrupt()
            }
        }
        engine.resetHandler = { @Sendable [weak self] in
            Task { @MainActor in
                DiagLog.w("Rumble", "\(label): haptic server reset")
                self?.interrupt()
            }
        }
    }

    /// How long a pulsed pattern runs before it is started again (the plain player cannot loop).
    static let pulsedPatternSeconds = 60.0
    /// How long the device's continuous event runs before it is started again (the Taptic Engine's longest event).
    static let deviceEventSeconds = 30.0

    func set(amplitude: Int, pulseMilliseconds: Double, sharpness: Float?) throws {
        if amplitude == 0 {
            restart?.cancel()
            if playing { try step("stop the player") { try player?.stop(atTime: CHHapticTimeImmediate) } }
            playing = false
            return
        }
        if player == nil {
            try step("start the engine") { try engine.start() }
            DiagLog.i("Rumble", "\(label): engine started, player made (pulse \(pulseMilliseconds) ms)")
            player = try step("make the player") {
                try engine.makePlayer(with: CHHapticPattern(
                    events: Self.events(pulse: pulseMilliseconds / 1000, endless: endless, sharpness: sharpness), parameters: []))
            }
        }
        intensity = Float(amplitude) / 255
        try step("send the intensity") { try sendIntensity() }
        sends += 1
        peak = max(peak, amplitude)
        if !playing {
            try step("start the player") { try player?.start(atTime: CHHapticTimeImmediate) }
            playing = true
            starts += 1
            scheduleRestart(after: Self.patternSeconds(pulse: pulseMilliseconds / 1000, endless: endless))
        }
        summarize(now: ProcessInfo.processInfo.systemUptime)
    }

    /// One line per engine at most every ``summarySeconds`` while it plays (the first level at once): what was accepted.
    private func summarize(now: TimeInterval) {
        if let summaryAt, now - summaryAt < Self.summarySeconds { return }
        DiagLog.i("Rumble", "\(label): \(starts) player start(s), \(sends) level(s) accepted, peak \(peak)/255")
        summaryAt = now
        starts = 0
        sends = 0
        peak = 0
    }

    static let summarySeconds = 10.0

    private func step<T>(_ name: String, _ body: () throws -> T) throws -> T {
        do { return try body() } catch { throw HapticPlaybackError(step: name, underlying: error) }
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
        DiagLog.i("Rumble", "\(label): engine stopped")
        defer { engine.stop(); clear() }
        if playing { try step("stop the player") { try player?.stop(atTime: CHHapticTimeImmediate) } }
    }

    private func interrupt() {
        clear()
        interrupted?()
    }

    private func clear() {
        restart?.cancel()
        restart = nil
        player = nil
        playing = false
    }
}
