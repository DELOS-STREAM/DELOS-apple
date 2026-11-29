import DelosCore
import Synchronization

/// Decides when the audio engine is started again after the system stopped it: a route or device change (headphones,
/// AirPods, an HDMI sink), a call, Siri or another interruption. Session activation must succeed before a restart, so
/// recovery probes cannot take audio from an ongoing call. The closures make these rules testable without a device.
final class AudioRestarter: Sendable {
    enum Event: Sendable, Equatable {
        case start
        /// `AVAudioEngineConfigurationChange`: the engine stopped because the hardware format changed.
        case configurationChange
        /// `AVAudioSession.routeChangeNotification`.
        case routeChange
        case interruptionBegan
        case interruptionEnded(shouldResume: Bool)
        /// An interruption end is not guaranteed; returning to the app must release the interruption latch.
        case appBecameActive
        /// A low-frequency probe also catches engines stopped without any notification.
        case retry
    }

    private struct State {
        var wanted = false
        var interrupted = false
    }

    private let state = Mutex(State())
    private let isRunning: @Sendable () -> Bool
    private let activate: @Sendable () -> Bool
    private let restart: @Sendable () -> Bool

    /// - Parameters:
    ///   - isRunning: whether the engine runs now.
    ///   - activate: reactivates the session; false while another session (for example a call) owns audio.
    ///   - restart: starts it; true when it runs.
    init(isRunning: @escaping @Sendable () -> Bool, activate: @escaping @Sendable () -> Bool,
         restart: @escaping @Sendable () -> Bool) {
        self.isRunning = isRunning
        self.activate = activate
        self.restart = restart
    }

    /// The stream wants sound (`start`) or no longer does (`stop`, `cleanup`): events after a stop never start it.
    func setWanted(_ wanted: Bool) {
        state.withLock {
            $0.wanted = wanted
            if !wanted { $0.interrupted = false }
        }
    }

    /// Reacts to [event]; returns true when it started the engine again.
    @discardableResult
    func handle(_ event: Event) -> Bool {
        // Serialize probes with each other and with setWanted(false), including activation and engine.start().
        // stop() therefore waits for an in-flight restart before stopping the engine, never the other way around.
        state.withLock { state -> Bool in
            switch event {
            case .interruptionBegan:
                state.interrupted = true
                return false
            case .interruptionEnded, .appBecameActive:
                // shouldResume is a hint: the live stream still wants sound, but activation can refuse it.
                state.interrupted = false
            case .configurationChange, .routeChange:
                if state.interrupted { return false }
            case .start, .retry:
                // Missing interruption ends must not disable recovery forever. Activation still respects a call.
                break
            }
            guard state.wanted, !isRunning() else { return false }
            guard activate() else {
                DiagLog.w("Audio", "Engine restart deferred (\(event)): session activation failed")
                return false
            }
            state.interrupted = false
            let running = restart()
            if running {
                DiagLog.i("Audio", "Engine restart succeeded (\(event))")
            } else {
                DiagLog.e("Audio", "Engine restart failed (\(event))")
            }
            return running
        }
    }
}
