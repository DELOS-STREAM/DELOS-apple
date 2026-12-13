import Foundation
import GameController

/// A wired Razer Kishi V3 Pro (XL) as a controller of the interface haptics (DELOS for Android's `kishiPulses`,
/// Feedback.android.kt): GameController lists no working motors on it, so a cue clicks its two channels through the Kishi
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

    /// Plays [timings] (ms) at [amplitudes] (0-255) as clicks (``RazerHaptics/clicks(timings:amplitudes:sensa:)``): one
    /// short frame at the start of each pulse, the silent frame after it, nothing between them. A new cue replaces the
    /// clicks of one still playing.
    public static func click(timings: [Int], amplitudes: [Int]) {
        generation &+= 1
        let current = generation
        for click in RazerHaptics.clicks(timings: timings, amplitudes: amplitudes, sensa: RazerHaptics.sensaConnected) {
            guard click.milliseconds > 0 else {
                play(click.report)
                continue
            }
            DispatchQueue.main.asyncAfter(deadline: .now() + .milliseconds(click.milliseconds)) {
                MainActor.assumeIsolated {
                    if generation == current { play(click.report) }
                }
            }
        }
    }

    /// Counts the cues, so the clicks of one a newer cue replaced do nothing.
    private static var generation = 0

    private static func play(_ report: [UInt8]) {
        #if os(macOS)
        KishiHIDHaptics.shared.playOnce(report)
        #elseif os(iOS)
        KishiDriverHaptics.shared.playOnce(report)
        #endif
    }
}
