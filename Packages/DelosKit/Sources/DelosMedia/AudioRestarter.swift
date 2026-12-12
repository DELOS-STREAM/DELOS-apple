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
        case probe(samples: Int, callbacks: Int)
        case mediaServicesReset
    }

    private struct State {
        var wanted = false
        var interrupted = false
        var previousSamples = 0
        var previousCallbacks = 0
        var rebuildPending = false
    }

    private let state = Mutex(State())
    private let isRunning: @Sendable () -> Bool
    private let activate: @Sendable () -> Bool
    private let restart: @Sendable () -> Bool
    private let rebuild: @Sendable () -> Bool
    private let diagnose: @Sendable () -> Void

    /// - Parameters:
    ///   - isRunning: whether the engine runs now.
    ///   - activate: reactivates the session; false while another session (for example a call) owns audio.
    ///   - restart: starts it; true when it runs.
    init(isRunning: @escaping @Sendable () -> Bool, activate: @escaping @Sendable () -> Bool,
         restart: @escaping @Sendable () -> Bool,
         rebuild: @escaping @Sendable () -> Bool = { false },
         diagnose: @escaping @Sendable () -> Void = {}) {
        self.isRunning = isRunning
        self.activate = activate
        self.restart = restart
        self.rebuild = rebuild
        self.diagnose = diagnose
    }

    /// The stream wants sound (`start`) or no longer does (`stop`, `cleanup`): events after a stop never start it.
    func setWanted(_ wanted: Bool) {
        state.withLock {
            $0.wanted = wanted
            if !wanted { $0.interrupted = false }
            $0.previousSamples = 0
            $0.previousCallbacks = 0
        }
    }

    /// Reacts to [event]; returns true when it started the engine again.
    @discardableResult
    func handle(_ event: Event) -> Bool {
        // Serialize probes with each other and with setWanted(false), including activation and engine.start().
        // stop() therefore waits for an in-flight restart before stopping the engine, never the other way around.
        // Nothing under the lock may wait for a thread that can wait for it: the end of an activation waited for the
        // volume dial's observer on the main thread, which was stopping a console stream and waited for this lock, and
        // the Disconnect hung (owner's iPad, 2026-12-12; AudioSessionChanges now posts its end without waiting).
        state.withLock { state -> Bool in
            switch event {
            case let .probe(samples, callbacks):
                defer {
                    state.previousSamples = samples
                    state.previousCallbacks = callbacks
                }
                guard state.wanted else { return false }
                diagnose()
                if samples > state.previousSamples, callbacks == state.previousCallbacks {
                    state.rebuildPending = true
                    DiagLog.w("Audio", "Render callbacks stalled for 1 s with incoming samples; rebuilding engine")
                }
                // During an interruption the sound stays with its owner until it ends or the app becomes active again
                if state.interrupted { return false }
            case .mediaServicesReset:
                state.rebuildPending = true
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
            guard state.wanted, state.rebuildPending || !isRunning() else { return false }
            guard activate() else {
                DiagLog.w("Audio", "Engine restart deferred (\(event)): session activation failed")
                return false
            }
            state.interrupted = false
            let running = state.rebuildPending ? rebuild() : restart()
            if running { state.rebuildPending = false }
            if running {
                DiagLog.i("Audio", "Engine restart succeeded (\(event))")
            } else {
                DiagLog.e("Audio", "Engine restart failed (\(event))")
            }
            return running
        }
    }
}
