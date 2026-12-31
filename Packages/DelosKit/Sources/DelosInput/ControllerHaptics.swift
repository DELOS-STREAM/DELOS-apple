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
    /// What the host sent last: it sends each level and each trigger's effect once.
    private var last = Held()
    private struct Held {
        var low: UInt16 = 0, high: UInt16 = 0, left: UInt16 = 0, right: UInt16 = 0
        var leftEffect: (type: UInt8, payload: [UInt8])?, rightEffect: (type: UInt8, payload: [UInt8])?
    }
    private(set) var problem: RumbleProblem?
    /// Each reason a motor could not be made is logged once per controller.
    private var loggedMotorFailures: Set<String> = []
    private(set) var adaptiveTriggerUnsupported = false
    /// The strongest amplitude, 0...255, the motors issue now (kick and smoothing included); the Debug laboratory shows it.
    var amplitude: Int { motors.values.map(\.amplitude).max() ?? 0 }
    var configuration = RumbleConfiguration() {
        didSet {
            guard configuration != oldValue else { return }
            silence()
            // A new feel starts without the old one's failures, as Android's new RumblePlayback per profile
            // (ControllerHandler.java:315-316)
            problem = nil
            engineFailures.removeAll()
            playHeld()
        }
    }
    /// While true (the stream menu is open) nothing plays; what the game holds then goes on afterwards.
    var muted = false {
        didSet {
            guard muted != oldValue else { return }
            if muted { silence() } else { playHeld() }
        }
    }
    private var plays: Bool { configuration.enabled && !muted }

    init(controller: GCController? = nil) {
        self.controller = controller
        #if os(macOS) || os(iOS)
        // A Razer Kishi's motors are behind its own haptics interface (the Mac's KishiHIDHaptics, the iPad's
        // KishiDriverHaptics), not GameController's handles
        kishi = controller.map { RazerHaptics.isKishi($0) } ?? false
        sensa = controller.map { RazerHaptics.hasSensa($0) } ?? false
        #endif
        #if os(macOS)
        if kishi { KishiHIDHaptics.shared.start() }
        #elseif os(iOS)
        if kishi { KishiDriverHaptics.shared.start() }
        #endif
    }

    #if os(macOS) || os(iOS)
    private let kishi: Bool
    /// A Kishi V3 Pro XL: its Sensa HD actuators play DualSense haptics as their waveform.
    private let sensa: Bool
    /// The Kishi's two channels as motors, keyed apart from GameController's localities (`rumbleTransport`,
    /// ControllerHandler.java of DELOS for Android).
    private static let kishiLeft = GCHapticsLocality(rawValue: "DELOS Kishi left")
    private static let kishiRight = GCHapticsLocality(rawValue: "DELOS Kishi right")
    #endif
    #if os(macOS)
    private var routesToKishi: Bool { kishi && KishiHIDHaptics.shared.available }
    #elseif os(iOS)
    private var routesToKishi: Bool { kishi && KishiDriverHaptics.shared.connect() }
    #else
    private var routesToKishi: Bool { false }
    #endif

    /// Whether this controller has Sensa HD actuators (a Kishi V3 Pro XL).
    var hasSensa: Bool {
        #if os(macOS) || os(iOS)
        sensa
        #else
        false
        #endif
    }

    /// Whether a console's DualSense haptics play here as their waveform (``waveform(_:)``) instead of as rumble levels: a
    /// Kishi V3 Pro XL whose haptics are open, with rumble on.
    var playsWaveform: Bool {
        #if os(macOS) || os(iOS)
        sensa && configuration.enabled && routesToKishi
        #else
        false
        #endif
    }

    /// One unit of DualSense haptics PCM at [sampleRate] (a console's or a PC's) for a pad that ``playsWaveform``, at the
    /// controller rumble strength.
    func waveform(_ pcm: [UInt8], sampleRate: Int) {
        guard playsWaveform else { return }
        #if os(macOS)
        KishiHIDHaptics.shared.waveform(pcm, sampleRate: sampleRate, strength: configuration.controllerIntensity)
        #elseif os(iOS)
        KishiDriverHaptics.shared.waveform(pcm, sampleRate: sampleRate, strength: configuration.controllerIntensity)
        #endif
    }

    static var deviceAvailable: Bool { CHHapticEngine.capabilitiesForHardware().supportsHaptics }

    static func capabilities(of controller: GCController) -> (rumble: Bool, triggers: Bool) {
        let localities = controller.haptics?.supportedLocalities ?? []
        let handles = localities.contains(.handles) || localities.contains(.all)
            || localities.contains(.leftHandle) || localities.contains(.rightHandle)
        let triggers = localities.contains(.triggers)
            || localities.contains(.leftTrigger) || localities.contains(.rightTrigger)
        return (handles, triggers)
    }

    /// A console's haptics come here as a PC host's rumble does, through the chosen Rumble feel (PsConnection.kt:301).
    /// [strength]: the device's strength in percent instead of the configured one (the vibration tests).
    func rumble(low: UInt16, high: UInt16, strength: Int? = nil) {
        last.low = low
        last.high = high
        let profile = configuration.translation
        guard plays else { return }
        if controller == nil {
            motor(.all, active: low != 0 || high != 0)?.set(
                low: low, high: high, profile: profile, strength: strength ?? configuration.deviceStrength)
        } else if routesToKishi {
            #if os(macOS) || os(iOS)
            motor(Self.kishiLeft, active: low != 0)?.set(low: low, profile: profile, strength: configuration.controllerIntensity)
            motor(Self.kishiRight, active: high != 0)?.set(low: high, profile: profile, strength: configuration.controllerIntensity)
            #endif
        } else if controller?.haptics?.supportedLocalities.contains(.leftHandle) == true
                    && controller?.haptics?.supportedLocalities.contains(.rightHandle) == true {
            motor(.leftHandle, active: low != 0)?.set(low: low, profile: profile, strength: configuration.controllerIntensity)
            motor(.rightHandle, active: high != 0)?.set(low: high, profile: profile, strength: configuration.controllerIntensity)
        } else {
            let locality: GCHapticsLocality = controller?.haptics?.supportedLocalities.contains(.handles) == true ? .handles : .all
            motor(locality, active: low != 0 || high != 0)?.set(low: low, high: high, profile: profile, strength: configuration.controllerIntensity)
        }
    }

    func rumbleTriggers(left: UInt16, right: UInt16) {
        last.left = left
        last.right = right
        guard plays, controller != nil else { return }
        motor(.leftTrigger, active: left != 0)?.set(low: left, profile: configuration.translation, strength: configuration.controllerIntensity)
        motor(.rightTrigger, active: right != 0)?.set(low: right, profile: configuration.translation, strength: configuration.controllerIntensity)
    }

    func adaptiveTriggers(flags: UInt8, typeLeft: UInt8, typeRight: UInt8, left: [UInt8], right: [UInt8]) {
        guard let pad = controller?.extendedGamepad as? GCDualSenseGamepad else { return }
        if flags & 0x08 != 0 { last.leftEffect = (typeLeft, left) }
        if flags & 0x04 != 0 { last.rightEffect = (typeRight, right) }
        guard plays, configuration.adaptiveTriggers else {
            pad.leftTrigger.setModeOff()
            pad.rightTrigger.setModeOff()
            return
        }
        if flags & 0x08 != 0 { apply(type: typeLeft, payload: left, to: pad.leftTrigger) }
        if flags & 0x04 != 0 { apply(type: typeRight, payload: right, to: pad.rightTrigger) }
    }

    private func playHeld() {
        rumble(low: last.low, high: last.high)
        rumbleTriggers(left: last.left, right: last.right)
        guard plays, configuration.adaptiveTriggers, let pad = controller?.extendedGamepad as? GCDualSenseGamepad else { return }
        if let (type, payload) = last.leftEffect { apply(type: type, payload: payload, to: pad.leftTrigger) }
        if let (type, payload) = last.rightEffect { apply(type: type, payload: payload, to: pad.rightTrigger) }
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

    /// Ends what plays; nothing is held any more.
    func stop() {
        silence()
        last = Held()
    }

    private func silence() {
        motors.values.forEach { $0.stop() }
        motors.removeAll()
        if let pad = controller?.extendedGamepad as? GCDualSenseGamepad {
            pad.leftTrigger.setModeOff()
            pad.rightTrigger.setModeOff()
        }
    }

    private func motor(_ locality: GCHapticsLocality, active: Bool) -> Motor? {
        if let motor = motors[locality] { return motor }
        guard active, let output = makeOutput(locality) else { return nil }
        let motor = Motor(output: output, remake: { [weak self] in self?.makeOutput(locality) }) { [weak self] error in
            guard let self else { return }
            // The first start of a controller engine right after a stream's audio session came up failed with "Couldn't
            // communicate with a helper application" (the haptic server). The motor stops the failed engine and makes a
            // new one, a few times, before the failure counts as a problem.
            let failures = (self.engineFailures[locality] ?? 0) + 1
            self.engineFailures[locality] = failures
            let step = (error as? HapticPlaybackError).map { " (\($0.step))" } ?? ""
            DiagLog.e("Rumble", "Haptic playback failed\(step) (\(locality.rawValue), \(failures)/\(Self.engineAttempts)): "
                + error.localizedDescription)
            if failures >= Self.engineAttempts { self.problem = .failed(error.localizedDescription) }
        }
        motors[locality] = motor
        return motor
    }

    /// Makes the motors' outputs in the tests, which have no motor.
    var outputs: (@MainActor (GCHapticsLocality) -> (any HapticMotorOutput)?)?

    /// A new engine for [locality]: the controller's, or this device's when there is no controller.
    private func makeOutput(_ locality: GCHapticsLocality) -> (any HapticMotorOutput)? {
        if let outputs { return outputs(locality) }
        #if os(macOS) || os(iOS)
        if locality == Self.kishiLeft || locality == Self.kishiRight {
            return KishiChannel(channel: locality == Self.kishiLeft ? 0 : 1)
        }
        #endif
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
            let localities = haptics.supportedLocalities.map(\.rawValue).sorted().joined(separator: ", ")
            DiagLog.i("Rumble", "\(name): haptic engine for \(locality.rawValue) (localities: \(localities))")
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
        let label = controller.map { "\($0.vendorName ?? "controller") \(locality.rawValue)" } ?? "Device"
        return CoreHapticMotorOutput(engine: engine, endless: controller != nil, label: label)
    }

    /// How many times a controller's engine is made again after a failed start before the rumble reports a problem.
    private static let engineAttempts = 4
    private var engineFailures: [GCHapticsLocality: Int] = [:]

    private func logMotorFailure(_ reason: String) {
        guard loggedMotorFailures.insert(reason).inserted else { return }
        DiagLog.w("Rumble", reason)
    }

    /// One motor's playback. A failed engine is stopped before it is let go and a new one takes over: on an iPad with a Razer
    /// Kishi V3 Pro XL (2026-12-13), engines dropped after a failure without a stop were followed by every new engine failing
    /// with CoreHaptics -4899 (memory error) about 5 s after it started, and the controller stayed still.
    @MainActor
    final class Motor {
        private var output: (any HapticMotorOutput)?
        /// A new engine after a failure; nil while none can be made.
        private let remake: @MainActor () -> (any HapticMotorOutput)?
        private let nowMilliseconds: () -> Double
        private let failed: @MainActor (any Error) -> Void
        private var state = RumbleChannel()
        private var profile = RumbleProfile()
        private var low: UInt16 = 0
        private var high: UInt16?
        private var strength = 100
        private var issued = -1
        /// The amplitude issued last, 0...255.
        var amplitude: Int { max(0, issued) }
        private var tick: Task<Void, Never>?
        private var pulseFailed = false

        init(output: any HapticMotorOutput, remake: @escaping @MainActor () -> (any HapticMotorOutput)? = { nil },
             nowMilliseconds: @escaping () -> Double = { ProcessInfo.processInfo.systemUptime * 1000 },
             failed: @escaping @MainActor (any Error) -> Void) {
            self.remake = remake
            self.nowMilliseconds = nowMilliseconds
            self.failed = failed
            attach(output)
        }

        private func attach(_ output: (any HapticMotorOutput)?) {
            output?.interrupted = { [weak self] in self?.interrupted() }
            self.output = output
        }

        /// The system stopped or reset the engine: its playback is gone, the next level plays again.
        private func interrupted() {
            tick?.cancel()
            tick = nil
            issued = -1
            state.reset()
        }

        func set(low: UInt16, high: UInt16? = nil, profile: RumbleProfile, strength: Int = 100) {
            if profile != self.profile {
                if issued >= 0 { stop() }
                self.profile = profile; pulseFailed = false
            }
            self.low = low
            self.high = high
            self.strength = strength
            update()
        }

        private func update() {
            tick?.cancel()
            tick = nil
            let now = nowMilliseconds()
            let output: Int
            if let high { output = state.single(low: low, high: high, profile: profile, nowMilliseconds: now) }
            else { output = state.motor(low, profile: profile, nowMilliseconds: now) }
            issue(min(255, max(0, output * strength / 100)))
            if let delay = state.nextUpdateMilliseconds(now: now) {
                tick = Task { [weak self] in
                    do { try await Task.sleep(for: .milliseconds(delay)) } catch { return }
                    guard !Task.isCancelled else { return }
                    self?.update()
                }
            }
        }

        /// [retry]: a failure makes a new engine and plays the level on it once more, so a held level is not lost until the
        /// host changes it (a failed pulse plays steady there).
        private func issue(_ amplitude: Int, retry: Bool = true) {
            guard amplitude != issued else { return }
            if output == nil {
                guard amplitude > 0 else { issued = 0; return }
                attach(remake())
            }
            guard let output else { return }
            let pulsed = !pulseFailed && profile.pulseMilliseconds > 0
            do {
                try output.set(amplitude: amplitude, pulseMilliseconds: pulsed ? profile.pulseMilliseconds : 0,
                               sharpness: profile.haptic ? 1 : nil)
                issued = amplitude
            } catch {
                ControllerHaptics.logger.error("Haptic playback failed: \(error.localizedDescription, privacy: .public)")
                discard()
                failed(error)
                if pulsed { pulseFailed = true }
                if retry { issue(amplitude, retry: false) }
            }
        }

        /// Stops the failed engine and lets it go; the next level makes a new one.
        private func discard() {
            try? output?.stop()
            output?.interrupted = nil
            output = nil
            issued = -1
        }

        func stop() {
            tick?.cancel()
            tick = nil
            do { try output?.stop() } catch {
                ControllerHaptics.logger.error("Haptic stop failed: \(error.localizedDescription, privacy: .public)")
                discard()
                failed(error)
            }
            issued = -1
            state.reset()
        }
    }
}
