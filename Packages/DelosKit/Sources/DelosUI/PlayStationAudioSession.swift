import AVFAudio
import DelosCore
import DelosMedia
import Foundation

/// Decisions use only route descriptions, so the USB escape policy is covered without an audio device.
struct PlayStationAudioRoutePolicy {
    struct Port: Equatable {
        enum Kind { case usb, bluetooth, speaker, other }
        let name: String
        let kind: Kind
        let channels: Int
        var isDualSense: Bool { kind == .usb && name.localizedCaseInsensitiveContains("DualSense") }
    }

    enum Action: Equatable { case keep, speaker }

    /// `soundOnDevice` (`ps_sound_on_device`, Android's PsPrefs.SOUND_ON_DEVICE): the stream's sound leaves a plugged-in
    /// DualSense for the device; off, it plays on the controller (AndroidAudioRenderer.java:158-166).
    static func action(outputs: [Port], soundOnDevice: Bool = true) -> Action {
        soundOnDevice && outputs.contains(where: \.isDualSense) ? .speaker : .keep
    }

    /// How the stream sets up the audio session.
    enum Setup: Equatable {
        /// `.playback`, `.moviePlayback`: the volume and the volume display of the app's other sound, which DELOS's
        /// volume dial replaces.
        case playback
        /// `.playAndRecord` without capture: Apple's speaker override is valid only there.
        case speakerOverride
        /// `.playAndRecord`, `.voiceChat`: the microphone. iOS gives it a volume of its own.
        case voiceChat
    }

    /// The setup for a stream with [microphone] on [outputs]. Play-and-record has a volume of its own, and in a console
    /// stream set up so iOS showed its own volume display next to DELOS's dial, while the shell's playback session kept it
    /// away (owner's iPad, 2026-12-05): only the microphone and a DualSense output to escape
    /// (``action(outputs:soundOnDevice:)``) take it.
    static func setup(microphone: Bool, outputs: [Port], soundOnDevice: Bool = true) -> Setup {
        if microphone { return .voiceChat }
        return action(outputs: outputs, soundOnDevice: soundOnDevice) == .speaker ? .speakerOverride : .playback
    }
}

/// Owns the session before STREAMINFO starts playback and until both playback and microphone engines stop. A PC stream with
/// "Sound on this device" (`checkbox_sound_on_device`, ``LiveStream``) uses it the same way, without a microphone.
@MainActor final class PlayStationAudioSession {
    /// Whether a USB DualSense's output is left for the device (``PlayStationAudioRoutePolicy/action(outputs:soundOnDevice:)``).
    private let soundOnDevice: Bool
    init(soundOnDevice: Bool = true) { self.soundOnDevice = soundOnDevice }
    /// Told once the session is set up again after a reset of the system's audio services: only then the microphone can record.
    var renewed: (@MainActor () -> Void)?
    #if !os(macOS)
    private var previous: (AVAudioSession.Category, AVAudioSession.Mode, AVAudioSession.CategoryOptions)?
    private var observers: [any NSObjectProtocol] = []
    #endif
    #if os(iOS)
    private var microphone = false
    private var speakerOverridden = false
    #endif

    func prepare(microphone: Bool) async throws {
        #if !os(macOS)
        guard previous == nil else { return }
        let session = AVAudioSession.sharedInstance()
        previous = (session.category, session.mode, session.categoryOptions)
        do {
            try AudioSessionChanges.during {
                #if os(iOS)
                self.microphone = microphone
                try configure()
                #else
                try session.setCategory(.playback, mode: .moviePlayback)
                #endif
                try session.setPreferredIOBufferDuration(AudioIOBuffer.initial.seconds)
                #if os(iOS)
                observe()
                #endif
                do {
                    try session.setActive(true)
                } catch {
                    // A phone call holds the sound: the stream starts without it, keeps its category and is active once the call ends
                    DiagLog.w("Audio", "The audio session cannot be active yet: \(error)")
                    return
                }
                #if os(iOS)
                try recoverRoute(reason: "stream start")
                #endif
            }
        } catch {
            DiagLog.e("Audio", "PlayStation audio session setup failed: \(error)")
            await restore()
            throw error
        }
        DiagLog.i("Audio", "PlayStation audio session set up (microphone=\(microphone))")
        #endif
    }

    #if os(iOS)
    private func configure() throws {
        let outputs = AVAudioSession.sharedInstance().currentRoute.outputs.map(Self.port)
        try apply(PlayStationAudioRoutePolicy.setup(microphone: microphone, outputs: outputs, soundOnDevice: soundOnDevice))
    }

    /// No microphone is opened here. MicrophoneCapture still owns permission and recording when requested.
    private func apply(_ setup: PlayStationAudioRoutePolicy.Setup) throws {
        let session = AVAudioSession.sharedInstance()
        switch setup {
        case .playback:
            try session.setCategory(.playback, mode: .moviePlayback)
        case .speakerOverride:
            try session.setCategory(.playAndRecord, mode: .default, options: [.defaultToSpeaker, .allowBluetoothA2DP])
        case .voiceChat:
            try session.setCategory(.playAndRecord, mode: .voiceChat, options: [.defaultToSpeaker, .allowBluetoothA2DP, .mixWithOthers])
            try session.setAllowHapticsAndSystemSoundsDuringRecording(true)
        }
    }

    private static func port(_ port: AVAudioSessionPortDescription) -> PlayStationAudioRoutePolicy.Port {
        let kind: PlayStationAudioRoutePolicy.Port.Kind
        switch port.portType {
        case .usbAudio: kind = .usb
        case .bluetoothHFP, .bluetoothLE, .bluetoothA2DP: kind = .bluetooth
        case .builtInSpeaker: kind = .speaker
        default: kind = .other
        }
        return .init(name: port.portName, kind: kind, channels: port.channels?.count ?? 0)
    }

    private func recoverRoute(reason: String) throws {
        guard previous != nil else { return }
        let session = AVAudioSession.sharedInstance()
        let outputs = session.currentRoute.outputs.map(Self.port)
        let route = outputs.map { "\($0.kind):\($0.name)(\($0.channels)ch)" }.joined(separator: ",")
        let action = PlayStationAudioRoutePolicy.action(outputs: outputs, soundOnDevice: soundOnDevice)
        DiagLog.i("Audio", "PlayStation route decision \(action) (\(reason)); outputs=\(route)")
        if action == .speaker {
            // A DualSense plugged in during a playback stream: the override needs play-and-record
            if session.category != .playAndRecord { try apply(.speakerOverride) }
            // Android DualSenseHaptics.kt:62–82 opens USB independently. iOS cannot keep USB alongside
            // speaker/A2DP (AVAudioSessionTypes.h:123–127,560–561), so retain GameController rumble.
            // Only escape the controller's output. Never select a Bluetooth input (which forces low-quality HFP),
            // and never override the user's A2DP, headphones, or other Control Center route selection.
            try session.overrideOutputAudioPort(.speaker)
            speakerOverridden = true
        }
        let actual = session.currentRoute.outputs.map { "\($0.portType.rawValue):\($0.portName)" }.joined(separator: ",")
        DiagLog.i("Audio", "PlayStation output route=\(actual); GameController rumble retained")
    }

    private func observe() {
        let center = NotificationCenter.default
        let session = AVAudioSession.sharedInstance()
        for name in [AVAudioSession.routeChangeNotification, AVAudioSession.mediaServicesWereResetNotification,
                     AVAudioSession.interruptionNotification] {
            observers.append(center.addObserver(forName: name, object: session, queue: nil) { [weak self] note in
                let reason = note.name.rawValue
                let reset = note.name == AVAudioSession.mediaServicesWereResetNotification
                let interruption = note.name == AVAudioSession.interruptionNotification
                let ended = (note.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt) == AVAudioSession.InterruptionType.ended.rawValue
                guard !interruption || ended else { return }
                Task { @MainActor [weak self] in
                    guard let self, self.previous != nil else { return }
                    do {
                        try AudioSessionChanges.during {
                            if reset {
                                try self.configure()
                                try session.setActive(true)
                                self.renewed?()
                            } else if interruption {
                                try session.setActive(true)
                            }
                            try self.recoverRoute(reason: reason)
                        }
                    } catch { DiagLog.e("Audio", "PlayStation route recovery failed: \(error)") }
                }
            })
        }
    }
    #endif

    /// Gives the session back as it was. The system's calls block while the audio server is busy (a deactivation waits
    /// for the outputs still running), so they run on a thread of their own: the player is in the library by then. A stop
    /// waits for them, and with it the next stream (``StreamStops``), whose ``prepare(microphone:)`` comes after.
    func restore() async {
        #if !os(macOS)
        guard let (category, mode, options) = previous else { return }
        previous = nil
        observers.forEach(NotificationCenter.default.removeObserver)
        observers = []
        #if os(iOS)
        let speakerOverridden = speakerOverridden
        self.speakerOverridden = false
        #endif
        await runOnCoreThread("DELOS audio session restore") {
            let session = AVAudioSession.sharedInstance()
            do {
                try AudioSessionChanges.during {
                    #if os(iOS)
                    if speakerOverridden { try session.overrideOutputAudioPort(.none) }
                    #endif
                    try session.setActive(false, options: .notifyOthersOnDeactivation)
                    try session.setCategory(category, mode: mode, options: options)
                }
            } catch { DiagLog.e("Audio", "PlayStation audio session restore failed: \(error)") }
        }
        #endif
    }
}
