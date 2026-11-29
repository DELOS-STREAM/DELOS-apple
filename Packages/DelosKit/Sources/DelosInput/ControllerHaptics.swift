import CoreHaptics
import DelosCore
import Foundation
import GameController
import OSLog

/// Owns one physical controller, or the device's Taptic engine. No timer runs for steady amplitude or idle outputs.
@MainActor
final class ControllerHaptics {
    private static let logger = Logger(subsystem: "io.github.meitoncz.delos", category: "Rumble")
    private let controller: GCController?
    private var motors: [GCHapticsLocality: Motor] = [:]
    private var last = (low: UInt16(0), high: UInt16(0), left: UInt16(0), right: UInt16(0))
    private var lastSource = RumbleSource.host
    private(set) var problem: RumbleProblem?
    /// Each reason a motor could not be made is logged once per controller.
    private var loggedMotorFailures: Set<String> = []
    private(set) var adaptiveTriggerUnsupported = false
    /// The strongest amplitude, 0...255, the motors issue now (kick and smoothing included); the Debug laboratory shows it.
    var amplitude: Int { motors.values.map(\.amplitude).max() ?? 0 }
    var configuration = RumbleConfiguration() {
        didSet {
            guard configuration != oldValue else { return }
            let saved = last
            stop()
            if configuration.enabled {
                rumble(low: saved.low, high: saved.high, source: lastSource)
                rumbleTriggers(left: saved.left, right: saved.right)
            }
        }
    }

    init(controller: GCController? = nil) { self.controller = controller }

    static var deviceAvailable: Bool { CHHapticEngine.capabilitiesForHardware().supportsHaptics }

    static func capabilities(of controller: GCController) -> (rumble: Bool, triggers: Bool) {
        let localities = controller.haptics?.supportedLocalities ?? []
        let handles = localities.contains(.handles) || localities.contains(.all)
            || localities.contains(.leftHandle) || localities.contains(.rightHandle)
        let triggers = localities.contains(.triggers)
            || localities.contains(.leftTrigger) || localities.contains(.rightTrigger)
        return (handles, triggers)
    }

    /// [strength]: the device's strength in percent instead of the configured one (the on-screen controls' rumble is full).
    func rumble(low: UInt16, high: UInt16, strength: Int? = nil, source: RumbleSource = .host) {
        last.low = low
        last.high = high
        lastSource = source
        let profile = source == .playStation ? RumbleProfile() : configuration.translation
        guard configuration.enabled else { return }
        if controller == nil {
            motor(.all, active: low != 0 || high != 0)?.set(
                low: low, high: high, profile: profile, strength: strength ?? configuration.deviceStrength, source: source)
        } else if controller?.haptics?.supportedLocalities.contains(.leftHandle) == true
                    && controller?.haptics?.supportedLocalities.contains(.rightHandle) == true {
            motor(.leftHandle, active: low != 0)?.set(low: low, profile: profile, source: source)
            motor(.rightHandle, active: high != 0)?.set(low: high, profile: profile, source: source)
        } else {
            let locality: GCHapticsLocality = controller?.haptics?.supportedLocalities.contains(.handles) == true ? .handles : .all
            motor(locality, active: low != 0 || high != 0)?.set(low: low, high: high, profile: profile, source: source)
        }
    }

    func rumbleTriggers(left: UInt16, right: UInt16) {
        last.left = left
        last.right = right
        guard configuration.enabled, controller != nil else { return }
        motor(.leftTrigger, active: left != 0)?.set(low: left, profile: configuration.translation)
        motor(.rightTrigger, active: right != 0)?.set(low: right, profile: configuration.translation)
    }

    func adaptiveTriggers(flags: UInt8, typeLeft: UInt8, typeRight: UInt8, left: [UInt8], right: [UInt8]) {
        guard let pad = controller?.extendedGamepad as? GCDualSenseGamepad else { return }
        guard configuration.enabled, configuration.adaptiveTriggers else {
            pad.leftTrigger.setModeOff()
            pad.rightTrigger.setModeOff()
            return
        }
        if flags & 0x08 != 0 { apply(type: typeLeft, payload: left, to: pad.leftTrigger) }
        if flags & 0x04 != 0 { apply(type: typeRight, payload: right, to: pad.rightTrigger) }
    }

    private func apply(type: UInt8, payload: [UInt8], to trigger: GCDualSenseAdaptiveTrigger) {
        guard let effect = AdaptiveTriggerEffect.decode(type: type, payload: payload) else {
            adaptiveTriggerUnsupported = true
            trigger.setModeOff()
            Self.logger.warning("Unsupported or malformed adaptive trigger effect: \(type)")
            return
        }
        effect.apply(to: trigger)
    }

    func stop() {
        motors.values.forEach { $0.stop() }
        motors.removeAll()
        last = (0, 0, 0, 0)
        if let pad = controller?.extendedGamepad as? GCDualSenseGamepad {
            pad.leftTrigger.setModeOff()
            pad.rightTrigger.setModeOff()
        }
    }

    private func motor(_ locality: GCHapticsLocality, active: Bool) -> Motor? {
        if let motor = motors[locality] { return motor }
        guard active else { return nil }
        let engine: CHHapticEngine
        if let controller {
            let name = controller.vendorName ?? "controller"
            guard let haptics = controller.haptics else {
                logMotorFailure("\(name) exposes no haptics")
                return nil
            }
            guard haptics.supportedLocalities.contains(locality) else {
                let supported = haptics.supportedLocalities.map(\.rawValue).sorted().joined(separator: ", ")
                logMotorFailure("\(name) has no \(locality.rawValue) motor (supported: \(supported))")
                return nil
            }
            guard let created = haptics.createEngine(withLocality: locality) else {
                logMotorFailure("\(name) gave no haptic engine for \(locality.rawValue)")
                return nil
            }
            // Haptics only, as for the device's engine: an engine that may also play audio initializes against the app's
            // audio session, and with a stream's session active (a console stream's playback/movie session with a 5 ms
            // buffer) starting it failed with CoreHaptics -4810 (server init failed), so the DualSense never rumbled.
            // The stream keeps the engine running between rumbles instead of letting it shut down when idle.
            created.playsHapticsOnly = true
            created.isAutoShutdownEnabled = false
            engine = created
            DiagLog.i("Rumble", "\(name): haptic engine for \(locality.rawValue)")
        } else {
            guard Self.deviceAvailable else {
                if problem == nil { DiagLog.w("Rumble", "The device has no haptic engine for rumble") }
                problem = .noAmplitudeControl
                return nil
            }
            do {
                engine = try CHHapticEngine()
                engine.playsHapticsOnly = true
            } catch {
                problem = .failed(error.localizedDescription)
                DiagLog.e("Rumble", "Device haptic engine creation failed: \(error.localizedDescription)")
                return nil
            }
        }
        let motor = Motor(engine: engine, endless: controller != nil) { [weak self] message in
            guard let self else { return }
            // The first start of a controller engine right after a stream's audio session came up failed with "Couldn't
            // communicate with a helper application" (the haptic server). The engine is dropped and made again at the next
            // rumble, a few times, before the failure counts as a problem.
            let failures = (self.engineFailures[locality] ?? 0) + 1
            self.engineFailures[locality] = failures
            DiagLog.e("Rumble", "Haptic playback failed (\(locality.rawValue), \(failures)/\(Self.engineAttempts)): \(message)")
            Task { @MainActor [weak self] in self?.motors[locality] = nil }
            if failures >= Self.engineAttempts { self.problem = .failed(message) }
        }
        motors[locality] = motor
        return motor
    }

    /// How many times a controller's engine is made again after a failed start before the rumble reports a problem.
    private static let engineAttempts = 4
    private var engineFailures: [GCHapticsLocality: Int] = [:]

    private func logMotorFailure(_ reason: String) {
        guard loggedMotorFailures.insert(reason).inserted else { return }
        DiagLog.w("Rumble", reason)
    }

    @MainActor
    final class Motor {
        private let output: any HapticMotorOutput
        private let nowMilliseconds: () -> Double
        private let failed: @MainActor (String) -> Void
        private var state = RumbleChannel()
        private var profile = RumbleProfile()
        private var console = ConsoleRumbleChannel()
        private var source = RumbleSource.host
        private var low: UInt16 = 0
        private var high: UInt16?
        private var strength = 100
        private var issued = -1
        /// The amplitude issued last, 0...255.
        var amplitude: Int { max(0, issued) }
        private var tick: Task<Void, Never>?
        private var pulseFailed = false

        init(output: any HapticMotorOutput, nowMilliseconds: @escaping () -> Double = {
            ProcessInfo.processInfo.systemUptime * 1000
        }, failed: @escaping @MainActor (String) -> Void) {
            self.output = output
            self.nowMilliseconds = nowMilliseconds
            self.failed = failed
        }

        convenience init(engine: CHHapticEngine, endless: Bool, failed: @escaping @MainActor (String) -> Void) {
            self.init(output: CoreHapticMotorOutput(engine: engine, endless: endless), failed: failed)
            engine.stoppedHandler = { [weak self] _ in Task { @MainActor in self?.reset() } }
            engine.resetHandler = { [weak self] in Task { @MainActor in self?.reset() } }
        }

        private func reset() {
            tick?.cancel()
            tick = nil
            output.reset()
            issued = -1
            state.reset()
            console = ConsoleRumbleChannel()
        }

        func set(low: UInt16, high: UInt16? = nil, profile: RumbleProfile, strength: Int = 100, source: RumbleSource = .host) {
            if profile != self.profile || source != self.source {
                if issued >= 0 { stop() }
                self.profile = profile; self.source = source; pulseFailed = false
            }
            self.low = low
            self.high = high
            self.strength = strength
            if source == .playStation {
                let now = nowMilliseconds()
                issue(min(255, console.set(low: low, high: high, nowMilliseconds: now) * strength / 100))
                scheduleConsoleUpdate(now: now)
            } else {
                update()
            }
        }

        func updateConsole() {
            let now = nowMilliseconds()
            issue(min(255, console.advance(nowMilliseconds: now) * strength / 100))
            scheduleConsoleUpdate(now: now)
        }

        /// One outstanding wake-up, not a cancel/restart per PCM unit. issue() updates the existing continuous player.
        private func scheduleConsoleUpdate(now: Double) {
            guard tick == nil, let delay = console.nextUpdateMilliseconds(now: now) else { return }
            // Capture the deadline before hopping to the task, so a busy main actor cannot add another full hold.
            let deadline = ContinuousClock.now.advanced(by: .milliseconds(delay))
            tick = Task { [weak self] in
                do { try await Task.sleep(until: deadline, clock: .continuous) } catch { return }
                guard !Task.isCancelled, let self else { return }
                self.tick = nil
                self.updateConsole()
            }
        }

        private func update() {
            tick?.cancel()
            tick = nil
            let now = nowMilliseconds()
            let output: Int
            if let high { output = state.single(low: low, high: high, profile: profile, nowMilliseconds: now) }
            else { output = state.motor(low, profile: profile, nowMilliseconds: now) }
            issue(min(255, output * strength / 100))
            if let delay = state.nextUpdateMilliseconds(now: now) {
                tick = Task { [weak self] in
                    do { try await Task.sleep(for: .milliseconds(delay)) } catch { return }
                    guard !Task.isCancelled else { return }
                    self?.update()
                }
            }
        }

        private func issue(_ amplitude: Int) {
            guard amplitude != issued else { return }
            do {
                try output.set(amplitude: amplitude, pulseMilliseconds: pulseFailed ? 0 : profile.pulseMilliseconds)
                issued = amplitude
            } catch {
                ControllerHaptics.logger.error("Haptic playback failed: \(error.localizedDescription, privacy: .public)")
                failed(error.localizedDescription)
                reset()
                if profile.pulseMilliseconds > 0 && !pulseFailed {
                    pulseFailed = true
                    issue(amplitude)
                }
            }
        }

        func stop() {
            tick?.cancel()
            do { try output.stop() }
            catch { ControllerHaptics.logger.error("Haptic stop failed: \(error.localizedDescription, privacy: .public)"); failed(error.localizedDescription) }
            reset()
        }
    }
}
