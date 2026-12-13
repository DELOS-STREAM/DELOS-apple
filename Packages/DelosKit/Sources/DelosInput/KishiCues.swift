import Foundation
import GameController

/// A wired Razer Kishi V3 Pro (XL) as a controller of the interface haptics (DELOS for Android's `kishiPulses`,
/// Feedback.android.kt): GameController lists no working motors on it, so a cue pulses its two channels through the Kishi
/// output the stream uses, ``KishiHIDHaptics`` on a Mac and ``KishiDriverHaptics`` on an iPad. Apple TV and iPhone reach
/// no Kishi haptics.
@MainActor
public enum KishiCues {
    /// Whether [controller] is a Razer Kishi V3 Pro or V3 Pro XL, whose GameController motors do nothing.
    public static func isKishi(_ controller: GCController) -> Bool {
        RazerHaptics.isKishi(controller)
    }

    /// Whether DELOS can vibrate [controller] as a Kishi: on a Mac always (its haptics open without asking), on an iPad
    /// while DELOS's driver runs for it (the connection opens here, a failed open again at most once a second).
    public static func vibrates(_ controller: GCController) -> Bool {
        guard isKishi(controller) else { return false }
        #if os(macOS)
        KishiHIDHaptics.shared.start()
        return true
        #elseif os(iOS)
        KishiDriverHaptics.shared.start()
        return KishiDriverHaptics.shared.connect()
        #else
        return false
        #endif
    }

    /// Plays [timings] (ms) at [amplitudes] (0-255) on both channels, then silence. A new pulse replaces one still playing.
    public static func pulse(timings: [Int], amplitudes: [Int]) {
        generation &+= 1
        let current = generation
        var at = 0
        for (index, milliseconds) in timings.enumerated() {
            let level = index < amplitudes.count ? amplitudes[index] : 0
            step(at: at, level: level, generation: current)
            at += milliseconds
        }
        step(at: at, level: 0, generation: current)
    }

    /// Counts the pulses, so the steps of one a newer pulse replaced do nothing.
    private static var generation = 0

    private static func step(at milliseconds: Int, level: Int, generation current: Int) {
        guard milliseconds > 0 else {
            set(level)
            return
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + .milliseconds(milliseconds)) {
            MainActor.assumeIsolated {
                if generation == current { set(level) }
            }
        }
    }

    private static func set(_ level: Int) {
        #if os(macOS)
        KishiHIDHaptics.shared.set(channel: 0, amplitude: level)
        KishiHIDHaptics.shared.set(channel: 1, amplitude: level)
        #elseif os(iOS)
        KishiDriverHaptics.shared.set(channel: 0, amplitude: level)
        KishiDriverHaptics.shared.set(channel: 1, amplitude: level)
        #endif
    }
}
