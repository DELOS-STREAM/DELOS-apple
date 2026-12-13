#if os(iOS)
import DelosCore
import Foundation
import GameController

/// The rumble of a wired Razer Kishi V3 Pro / V3 Pro XL on an iPad, the iPad's counterpart of the Mac's ``KishiHIDHaptics``
/// (both ported from DELOS for Android's `RazerHapticsOutput.kt`). iPadOS lets an app reach the Kishi's haptics interface
/// only through DELOS's own driver (``KishiDriverLink``, docs/ARCHITECTURE.md, "Kishi haptics driver"), which runs once the
/// user turned it on in Settings, while a Kishi is plugged in; ``KishiDriverOutput`` plays the rumble there as
/// ``RazerHapticsStream`` frames (only frames, one every 30 ms while it rumbles, a silent frame on stop, nothing while idle,
/// the echo watchdog).
///
/// One output for the app: the ``ControllerHaptics`` of a Kishi set its two channels (left = heavy, right = light) through
/// ``KishiChannel``. The driver starts with the plug, not always before GameController announces the pad, so the
/// connection opens when a Kishi's rumble asks for it (``connect()``), a failed open again at most once a second. A Kishi
/// that disconnects (unplugged, or the pad's own sleep) closes the connection; the next rumble opens the new driver's.
@MainActor
public final class KishiDriverHaptics {
    public static let shared = KishiDriverHaptics()

    /// How long after a failed open the next rumble may try again.
    static let retrySeconds: Double = 1

    private var output: KishiDriverOutput?
    private var levels = [0, 0]
    private var lastFailedOpen: Double?
    private var observer: NSObjectProtocol?
    /// Called once per silence when an open pad stays silent through ``RazerHaptics/deadAfterUnanswered`` frames (it may
    /// need to be unplugged and plugged in again).
    public var onDead: (@MainActor () -> Void)?

    /// Starts watching for a Kishi that disconnects. Idempotent.
    func start() {
        guard observer == nil else { return }
        observer = NotificationCenter.default.addObserver(forName: .GCControllerDidDisconnect, object: nil, queue: .main) { [weak self] note in
            let kishi = (note.object as? GCController).map(RazerHaptics.isKishi) ?? false
            MainActor.assumeIsolated { if kishi { self?.close(reason: "the Kishi disconnected") } }
        }
    }

    /// Whether a Kishi's haptics are open; opens the driver's connection when it is not open yet. A pad that stopped
    /// answering stays open: the frames go on until it answers again (``RazerHapticsStream``).
    public func connect() -> Bool {
        if output != nil { return true }
        let now = ProcessInfo.processInfo.systemUptime
        if let lastFailedOpen, now - lastFailedOpen < Self.retrySeconds { return false }
        guard let opened = KishiDriverOutput.open(onDead: { [weak self] in
            DiagLog.w("Rumble", "Razer haptics: the Kishi has not answered through 10 s of rumble; it may need to be replugged")
            Task { @MainActor in self?.onDead?() }
        }) else {
            lastFailedOpen = now
            return false
        }
        lastFailedOpen = nil
        output = opened
        let found = (opened.info() ?? "").split(separator: "\n").joined(separator: "; ")
        DiagLog.i("Rumble", "Razer haptics: driver connection open (\(found))")
        return true
    }

    /// Plays [amplitude] (0-255) on [channel] (0 = left/heavy, 1 = right/light) from now on.
    public func set(channel: Int, amplitude: Int) {
        levels[channel] = max(0, min(255, amplitude))
        output?.setLevels(left: levels[0], right: levels[1])
    }

    /// Plays one unit of DualSense haptics PCM as its waveform (``RazerHapticsStream/playWaveform(_:sampleRate:strength:)``).
    public func waveform(_ pcm: [UInt8], sampleRate: Int, strength: Int) {
        output?.playWaveform(pcm, sampleRate: sampleRate, strength: strength)
    }

    /// Plays one interface click's frames (``RazerHapticsStream/playOnce(_:)``).
    public func playOnce(_ frames: [[UInt8]]) {
        output?.playOnce(frames)
    }

    /// The open connection's driver counters and what its sends returned, for Debug info; nil when none is open.
    public var summary: String? {
        guard let output else { return nil }
        return [output.counters()?.summary, output.sendSummary].compactMap(\.self).joined(separator: "\n")
    }

    private func close(reason: String) {
        guard let current = output else { return }
        output = nil
        current.close()
        DiagLog.i("Rumble", "Razer haptics: driver connection closed (\(reason))")
    }
}
#endif
