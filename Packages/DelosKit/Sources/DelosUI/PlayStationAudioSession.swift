import AVFAudio
import DelosCore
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
}

/// Owns the session before STREAMINFO starts playback and until both playback and microphone engines stop.
@MainActor final class PlayStationAudioSession {
    /// Whether a USB DualSense's output is left for the device (``PlayStationAudioRoutePolicy/action(outputs:soundOnDevice:)``).
    private let soundOnDevice: Bool
    init(soundOnDevice: Bool = true) { self.soundOnDevice = soundOnDevice }
    #if !os(macOS)
    private var previous: (AVAudioSession.Category, AVAudioSession.Mode, AVAudioSession.CategoryOptions)?
    private var observers: [any NSObjectProtocol] = []
    #endif
    #if os(iOS)
    private var microphone = false
    private var speakerOverridden = false
    #endif

    func prepare(microphone: Bool) throws {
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
                try session.setPreferredIOBufferDuration(0.005)
                try session.setActive(true)
                #if os(iOS)
                try recoverRoute(reason: "stream start")
                observe()
                #endif
            }
        } catch {
            DiagLog.e("Audio", "PlayStation audio session setup failed: \(error)")
            restore()
            throw error
        }
        DiagLog.i("Audio", "PlayStation audio session active (microphone=\(microphone))")
        #endif
    }

    #if os(iOS)
    private func configure() throws {
        var options: AVAudioSession.CategoryOptions = [.defaultToSpeaker, .allowBluetoothA2DP]
        if microphone { options.insert(.mixWithOthers) }
        // playAndRecord is needed even without capture: Apple's speaker override is invalid for playback.
        // No microphone is opened here. MicrophoneCapture still owns permission and recording when requested.
        let session = AVAudioSession.sharedInstance()
        try session.setCategory(.playAndRecord, mode: microphone ? .voiceChat : .default, options: options)
        if microphone { try session.setAllowHapticsAndSystemSoundsDuringRecording(true) }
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
                            if reset { try self.configure(); try session.setActive(true) }
                            try self.recoverRoute(reason: reason)
                        }
                    } catch { DiagLog.e("Audio", "PlayStation route recovery failed: \(error)") }
                }
            })
        }
    }
    #endif

    func restore() {
        #if !os(macOS)
        guard let previous else { return }
        self.previous = nil
        observers.forEach(NotificationCenter.default.removeObserver)
        observers = []
        let session = AVAudioSession.sharedInstance()
        do {
            try AudioSessionChanges.during {
                #if os(iOS)
                if speakerOverridden { try session.overrideOutputAudioPort(.none) }
                speakerOverridden = false
                #endif
                try session.setActive(false, options: .notifyOthersOnDeactivation)
                try session.setCategory(previous.0, mode: previous.1, options: previous.2)
            }
        } catch { DiagLog.e("Audio", "PlayStation audio session restore failed: \(error)") }
        #endif
    }
}
