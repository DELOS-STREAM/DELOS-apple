import AVFoundation
import CoreHaptics
import DelosCore
import Foundation
import OSLog
import Synchronization
#if os(iOS)
import UIKit
#endif

/// The interface's sound and haptic cues.
public enum Cue: String, CaseIterable, Sendable {
    case move, select, back, open, error, toggle, step, tab, complete, undo, screenshot
    case toastInfo = "toast_info", toastWarning = "toast_warning", toastSuccess = "toast_success"
    case padConnect = "pad_connect", padDisconnect = "pad_disconnect"
    case streamStart = "stream_start", streamEnd = "stream_end"
    case menuOpen = "menu_open", menuClose = "menu_close"

    /// The cue's feel on a controller (`Cue.haptic`, CueHaptics.kt; the iPhone plays ``CuePatterns``): a move is a tick, going back a soft click,
    /// switching tabs a swipe, an error a double, everything else that buzzes a click.
    var haptic: CueHaptic {
        switch self {
        case .move, .step, .menuOpen, .menuClose: .tick
        case .back: .soft
        case .tab: .swipe
        case .error: .double
        case .undo, .toastInfo, .toastWarning, .toastSuccess, .padConnect, .padDisconnect, .streamEnd: .none
        default: .click
        }
    }
}

/// The five feels of the interface haptics (owner, 2026-12-13), one vocabulary every controller renders in its own
/// way, the same on both grips (`CueHaptic`, CueHaptics.kt): a tick (short and crisp), a click (fuller), a soft click
/// (softer and deeper), a double (two taps) and a swipe (a short soft sweep).
enum CueHaptic: Equatable, CaseIterable { case none, tick, click, soft, double, swipe }

/// Independent random selection per cue. Drawing from the other indices avoids retries and fixed cycles.
struct CueTakeSelection {
    static let count = 4
    private var last: [Cue: Int] = [:]

    mutating func next<R: RandomNumberGenerator>(_ cue: Cue, using random: inout R) -> Int {
        let previous = last[cue]
        let draw = Int.random(in: 0..<(previous == nil ? Self.count : Self.count - 1), using: &random)
        let selected = previous.map { draw >= $0 ? draw + 1 : draw } ?? draw
        last[cue] = selected
        return selected
    }
}

/// A duplicate report within one frame is not another press; different cues must still mix.
struct CueRepeatGuard {
    static let interval = 0.035
    private var last: [Cue: Double] = [:]

    mutating func accepts(_ cue: Cue, at now: Double) -> Bool {
        if let previous = last[cue], now - previous < Self.interval { return false }
        last[cue] = now
        return true
    }
}

/// Interface cues use media-volume playback. Audio-server work and WAV preparation stay off the main actor.
/// The stream owns its audio-session mode; UI cues never deactivate it or replace an existing playback category.
@MainActor
public final class Feedback {
    public var soundsEnabled = true
    public var hapticsEnabled: Bool {
        get { haptics.enabled }
        set {
            haptics.enabled = newValue
            if newValue { phone?.prepare() }
        }
    }

    private let sounds: any CueSoundPlaying
    private var focusSilenced = true
    /// The iPhone's own haptics; nil where there is no Taptic Engine (an iPad, an Apple TV, a Mac): nothing plays.
    private let phone: PhoneCuePlayer?
    /// The trial page's choice, in a debug build only; else the defaults.
    private(set) var tuning = CueTuning()
    /// When a held direction last repeated a command (``directionRepeated()``).
    private var repeatedAt = -Double.infinity
    #if os(iOS)
    private var activeObserver: (any NSObjectProtocol)?
    #endif
    /// Each cue's haptics: on every connected controller that can vibrate, else on the device (``CueHaptics``).
    private var haptics: CueHaptics!

    public init() {
        sounds = MediaCueSounds()
        if AboutSetting.debugBuild { tuning = CueTuningStore().load() }
        #if os(iOS)
        phone = CHHapticEngine.capabilitiesForHardware().supportsHaptics ? PhoneCuePlayer(tuning: tuning) { try TapticCueEngine() } : nil
        #else
        phone = nil
        #endif
        let pads = ControllerCueRumblers()
        haptics = CueHaptics(device: { [weak self] in self?.playOnPhone($0) }, controllers: { pads.current() })
        if tuning != CueTuning() { logTuning() }
        #if os(iOS)
        // The system stops the engine in the background: it runs again before the first press
        activeObserver = NotificationCenter.default.addObserver(forName: UIApplication.didBecomeActiveNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self, self.hapticsEnabled else { return }
                self.phone?.prepare()
            }
        }
        #endif
    }

    init(sounds: any CueSoundPlaying, phone: PhoneCuePlayer? = nil, controllers: @escaping @MainActor () -> [any Rumbler] = { [] }) {
        self.sounds = sounds
        self.phone = phone
        haptics = CueHaptics(device: { [weak self] in self?.playOnPhone($0) }, controllers: controllers)
    }

    #if os(iOS)
    isolated deinit {
        if let activeObserver { NotificationCenter.default.removeObserver(activeObserver) }
    }
    #endif

    /// The next focus change is not announced: the first focus of a screen is silent, like in the prototype.
    public func silenceNextFocus() {
        focusSilenced = true
    }

    /// Called whenever an item gains the focus.
    public func focusMoved() {
        if focusSilenced { focusSilenced = false } else { play(.move) }
    }

    /// How many cues were played: an activation sees whether the action it ran announced itself.
    private(set) var playedCount = 0

    /// An activation (A, a tap, a click): runs [run] and then plays [cue], unless [run] played a cue itself, so one
    /// activation is never two sounds. [cue] nil: the activation is silent on its own. [run] returns whether it did
    /// anything; nothing, no cue.
    @discardableResult
    public func activate(_ cue: Cue?, _ run: () -> Bool) -> Bool {
        let before = playedCount
        guard run() else { return false }
        if let cue, playedCount == before { play(cue) }
        return true
    }

    public func play(_ cue: Cue, haptics: Bool = true) {
        playedCount += 1
        if soundPlays { sounds.play(cue) }
        if haptics { self.haptics.play(cue) }
    }

    /// A held direction sends its command again: the move or step it makes now is a weaker one on the iPhone.
    func directionRepeated() { repeatedAt = ProcessInfo.processInfo.systemUptime }

    /// How long after a repeated command its move may come: some lists announce the focus with the next drawing.
    private static let repeatWindow = 0.1

    private var soundPlays: Bool { soundsEnabled && tuning.sound && !Self.debugMuted }

    private func playOnPhone(_ cue: Cue) {
        phone?.play(cue, repeating: ProcessInfo.processInfo.systemUptime - repeatedAt < Self.repeatWindow,
                    delay: soundPlays ? Self.hapticDelay(soundLatency: sounds.latency) : 0)
    }

    /// The haptics wait for the sound to leave the speaker, so both are one event. A wireless headphone's sound comes too late for
    /// that: the press is felt at once.
    nonisolated static func hapticDelay(soundLatency: Double) -> Double { soundLatency <= 0.06 ? max(soundLatency, 0) : 0 }

    // MARK: The trial page (``HapticsTrial``)

    enum HapticsOutput { case phone, controller, off, none }

    /// Where the interface's haptics go now.
    var hapticsOutput: HapticsOutput {
        if !hapticsEnabled { return .off }
        if haptics.onControllers { return .controller }
        return phone == nil ? .none : .phone
    }

    /// Plays [cue] on the iPhone whatever the settings and the controllers say, with its sound unless the trial turned it off.
    func audition(_ cue: Cue, repeating: Bool = false) {
        playedCount += 1
        let sound = tuning.sound && !Self.debugMuted
        if sound { sounds.play(cue) }
        phone?.play(cue, repeating: repeating, delay: sound ? Self.hapticDelay(soundLatency: sounds.latency) : 0)
    }

    /// The whole app plays as [tuning] says from now on.
    func tune(_ tuning: CueTuning) {
        self.tuning = tuning
        phone?.tune(tuning)
    }

    func logTuning() { DiagLog.i("CueHaptics", tuning.logLine) }

    /// DEBUG only: `-DelosMuteMedia YES` keeps simulator runs silent (no interface cues).
    #if DEBUG
    private static let debugMuted = UserDefaults.standard.bool(forKey: "DelosMuteMedia")
    #else
    private static let debugMuted = false
    #endif

}

protocol CueSoundPlaying: Sendable {
    func play(_ cue: Cue)
    /// From asking for a cue until it is heard, in seconds.
    var latency: Double { get }
}

extension CueSoundPlaying {
    var latency: Double { 0 }
}

/// WAVs decode once, off the main actor. A bounded voice pool mixes cues without cutting off a popup's closing tail
/// when focus returns. No player or decoded PCM allocation occurs on a press.
final class MediaCueSounds: CueSoundPlaying, @unchecked Sendable {
    private static let logger = Logger(subsystem: "io.github.meitoncz.delos", category: "InterfaceAudio")
    private let queue = DispatchQueue(label: "io.github.meitoncz.delos.interface-audio", qos: .userInitiated)
    private lazy var engine = AVAudioEngine()
    private var buffers: [Cue: [AVAudioPCMBuffer]] = [:]
    private var voices: [AVAudioPlayerNode] = []
    private var busyUntil = Array(repeating: 0.0, count: 8)
    private var selection = CueTakeSelection()
    private var random = SystemRandomNumberGenerator()
    private var repeatGuard = CueRepeatGuard()
    private let heardAfter = Mutex(0.0)
    var latency: Double { heardAfter.withLock { $0 } }

    init() {
        queue.async { [self] in
            do {
                try configureSession(activate: false)
                buffers = try Self.loadBuffers()
                guard let format = buffers[.move]?.first?.format else { return }
                for _ in busyUntil.indices {
                    let voice = AVAudioPlayerNode()
                    engine.attach(voice)
                    engine.connect(voice, to: engine.mainMixerNode, format: format)
                    voices.append(voice)
                }
                engine.prepare()
            } catch {
                Self.logger.error("Interface audio preparation failed: \(error.localizedDescription, privacy: .public)")
            }
        }
    }

    /// Kept reachable by tests so the bundled resources are actually decoded, not just counted by filename.
    static func loadBuffers() throws -> [Cue: [AVAudioPCMBuffer]] {
        var loaded: [Cue: [AVAudioPCMBuffer]] = [:]
        for cue in Cue.allCases {
            var takes: [AVAudioPCMBuffer] = []
            for take in 1...CueTakeSelection.count {
                let suffix = take == 1 ? "" : "_v\(take)"
                guard let url = Bundle.module.url(forResource: "ui_\(cue.rawValue)\(suffix)", withExtension: "wav") else {
                    throw CocoaError(.fileNoSuchFile)
                }
                let file = try AVAudioFile(forReading: url)
                guard let buffer = AVAudioPCMBuffer(pcmFormat: file.processingFormat, frameCapacity: AVAudioFrameCount(file.length)) else {
                    throw CocoaError(.coderInvalidValue)
                }
                try file.read(into: buffer)
                takes.append(buffer)
            }
            loaded[cue] = takes
            logger.info("Interface cue \(cue.rawValue, privacy: .public): \(takes.count) decoded takes")
        }
        return loaded
    }

    func play(_ cue: Cue) {
        let requestedAt = ProcessInfo.processInfo.systemUptime
        queue.async { [self] in
            guard repeatGuard.accepts(cue, at: requestedAt), let takes = buffers[cue], !voices.isEmpty else { return }
            do {
                try configureSession(activate: true)
                if !engine.isRunning {
                    try engine.start()
                    measureLatency()
                }
                let now = ProcessInfo.processInfo.systemUptime
                let index = busyUntil.firstIndex(where: { $0 <= now })
                    ?? busyUntil.indices.min(by: { busyUntil[$0] < busyUntil[$1] })!
                let voice = voices[index]
                // Only steal a voice when every voice is busy. Ordinary focus return never interrupts menuClose.
                if busyUntil[index] > now { voice.stop() }
                let buffer = takes[selection.next(cue, using: &random)]
                voice.scheduleBuffer(buffer)
                if !voice.isPlaying { voice.play() }
                busyUntil[index] = now + Double(buffer.frameLength) / buffer.format.sampleRate
            } catch {
                Self.logger.error("Interface audio playback failed: \(error.localizedDescription, privacy: .public)")
            }
        }
    }

    /// The engine starts anew on every other route (the speaker, a headphone), so this stays true.
    private func measureLatency() {
        #if os(iOS)
        let session = AVAudioSession.sharedInstance()
        heardAfter.withLock { $0 = session.outputLatency + session.ioBufferDuration }
        #endif
    }

    private func configureSession(activate: Bool) throws {
        #if os(iOS) || os(tvOS)
        let session = AVAudioSession.sharedInstance()
        // The stream owns moviePlayback, a console stream's play-and-record and the output route; leave an existing
        // playback or play-and-record session unchanged.
        if session.category != .playback && session.category != .playAndRecord {
            try AudioSessionChanges.during { try session.setCategory(.playback, mode: .default, options: [.mixWithOthers]) }
        }
        if activate { try session.setActive(true) }
        #endif
    }
}
