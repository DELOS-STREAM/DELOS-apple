import AVFoundation
import CoreHaptics
import DelosCore
import Foundation
import OSLog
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

    /// The cue's feel on every haptic output (`Cue.haptic`, CueHaptics.kt): a move is a tick, going back a soft click,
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

/// The five feels of the interface haptics (owner, 2026-12-13), one vocabulary every haptic output renders in its own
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
        set { haptics.enabled = newValue }
    }

    private let sounds: any CueSoundPlaying
    private var focusSilenced = true
    #if os(iOS)
    /// The iPhone's Taptic Engine (an iPad has none: nothing plays).
    private let taptic = CueTapPlayer(label: "the device") {
        CHHapticEngine.capabilitiesForHardware().supportsHaptics ? try? CHHapticEngine() : nil
    }
    #endif
    /// Each cue's haptics: on every connected controller that can vibrate, else on the device (``CueHaptics``).
    private var haptics: CueHaptics!

    public init() {
        sounds = MediaCueSounds()
        let pads = ControllerCueRumblers()
        haptics = CueHaptics(device: { [weak self] in self?.deviceHaptic($0) }, controllers: { pads.current() })
    }

    init(sounds: any CueSoundPlaying, controllers: @escaping @MainActor () -> [any Rumbler] = { [] }) {
        self.sounds = sounds
        haptics = CueHaptics(device: { [weak self] in self?.deviceHaptic($0) }, controllers: controllers)
    }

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
        if soundsEnabled, !Self.debugMuted { sounds.play(cue) }
        if haptics { self.haptics.play(cue) }
    }

    /// The device's own haptics for [haptic] (``CueTaps`` on the Taptic Engine; only iPhone has one).
    private func deviceHaptic(_ haptic: CueHaptic) {
        #if os(iOS)
        taptic.play(haptic)
        #endif
    }

    /// DEBUG only: `-DelosMuteMedia YES` keeps simulator runs silent (no interface cues).
    #if DEBUG
    private static let debugMuted = UserDefaults.standard.bool(forKey: "DelosMuteMedia")
    #else
    private static let debugMuted = false
    #endif

}

protocol CueSoundPlaying: Sendable {
    func play(_ cue: Cue)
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
                if !engine.isRunning { try engine.start() }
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
