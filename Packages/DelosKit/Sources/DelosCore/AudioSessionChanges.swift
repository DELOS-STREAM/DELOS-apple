import Foundation
import Synchronization

/// The app's own changes to the shared audio session: category, mode, output route, activation and deactivation. The
/// system volume reported during one, and for ``settle`` after it, belongs to the new setup (a voice-chat category has its
/// own volume, a deactivation gives the volume back to the system's), not to a volume key: the volume dial
/// (`VolumeDialModel`) takes such a report as its new baseline instead of showing.
public enum AudioSessionChanges {
    /// How long after a change a volume report still belongs to it.
    public static let settle: Duration = .milliseconds(500)
    /// How long after a change a volume report with another setup (category, mode, options, output) than the last report
    /// still belongs to it: iOS may report the new setup's volume later than ``settle``. A report with another setup after
    /// that is a volume key: the setup changed earlier without moving the volume, so iOS reported nothing then.
    public static let newSetupSettle: Duration = .seconds(2)

    private struct State {
        var running = 0
        var ended: ContinuousClock.Instant?
    }

    private static let state = Mutex(State())

    /// Posted after the app's own changes end (none still runs), on ``notifications``.
    public static let endedNotification = Notification.Name("DelosAudioSessionChangesEnded")
    /// The queue ``endedNotification`` is posted on, one after another. A change never waits for an observer: an observer
    /// with a queue (the volume dial's is the main queue) makes the posting thread wait until it ran, and a change can run
    /// while the main thread waits for it, as the audio restarter's activation under the lock that stopping a console
    /// stream on the main thread waited for. Posted on the changing thread, that wait hung the Disconnect for good
    /// (owner's iPad, 2026-12-12).
    static let notifications = DispatchQueue(label: "io.github.meitoncz.delos.audio.session-changes")

    /// Runs [change] on the audio session, marked as the app's own change.
    @discardableResult
    public static func during<T>(_ change: () throws -> T) rethrows -> T {
        state.withLock { $0.running += 1 }
        defer {
            let idle = state.withLock {
                $0.running -= 1
                $0.ended = .now
                return $0.running == 0
            }
            if idle { notifications.async { NotificationCenter.default.post(name: endedNotification, object: nil) } }
        }
        return try change()
    }

    /// When the app last changed the session, seen at [now]: [now] while a change runs, else when the last one ended; nil
    /// before the first.
    public static func lastChange(at now: ContinuousClock.Instant = .now) -> ContinuousClock.Instant? {
        state.withLock { state in state.running > 0 ? now : state.ended }
    }
}
