import AVFoundation
import DelosCore
import Foundation
import Observation
import OSLog

/// The film follows rendered audio samples, never a timer pretending to be an audio clock.
@MainActor @Observable
final class IntroPlayback {
    private var engine: AVAudioEngine?
    private var player: AVAudioPlayerNode?
    private var sampleRate = 48_000.0
    private var playID = UUID()
    private var frames: AVAudioFramePosition = 0

    @discardableResult
    func play(enabled: Bool) -> Bool {
        let playID = UUID()
        self.playID = playID
        stop()
        guard enabled else { return false }
        #if DEBUG
        guard !UserDefaults.standard.bool(forKey: "DelosMuteMedia") else { return false }
        #endif
        do {
            guard let url = Bundle.module.url(forResource: "intro_fx", withExtension: "wav") else { return false }
            let file = try AVAudioFile(forReading: url)
            let engine = AVAudioEngine()
            let player = AVAudioPlayerNode()
            engine.attach(player)
            engine.connect(player, to: engine.mainMixerNode, format: file.processingFormat)
            #if os(iOS) || os(tvOS)
            let session = AVAudioSession.sharedInstance()
            try AudioSessionChanges.during {
                if session.category != .playback { try session.setCategory(.playback, mode: .default, options: [.mixWithOthers]) }
                try session.setActive(true)
            }
            #endif
            sampleRate = file.processingFormat.sampleRate
            frames = file.length
            player.scheduleFile(file, at: nil, completionCallbackType: .dataPlayedBack) { [weak self] _ in
                Task { @MainActor in
                    guard self?.playID == playID else { return }
                    self?.stop()
                }
            }
            try engine.start()
            player.play()
            self.engine = engine
            self.player = player
            return true
        } catch {
            Logger(subsystem: "io.github.meitoncz.delos", category: "Intro").error("Intro playback failed: \(error.localizedDescription, privacy: .public)")
            stop()
            return false
        }
    }

    /// Zero until the first sample reaches the output; nil after the complete track, including its final tail.
    func positionMs() -> Double? {
        guard let engine, let player, engine.isRunning else { return nil }
        guard let render = player.lastRenderTime, let time = player.playerTime(forNodeTime: render) else { return 0 }
        let heard = max(0, Double(time.sampleTime) / sampleRate - engine.outputNode.presentationLatency)
        if heard >= Double(frames) / sampleRate { stop(); return nil }
        return heard * 1000
    }

    func pause() {
        player?.pause()
        engine?.pause()
    }

    func resume() {
        guard let engine, let player else { return }
        do {
            #if os(iOS) || os(tvOS)
            try AudioSessionChanges.during { try AVAudioSession.sharedInstance().setActive(true) }
            #endif
            try engine.start()
            player.play()
        } catch {
            stop()
        }
    }

    func stop() {
        player?.stop()
        engine?.stop()
        player = nil
        engine = nil
    }
}

/// Milliseconds and curves of the welcome film. The 350 ms offset belongs to the original soundtrack.
enum IntroTimeline {
    static let ring = 3800.0, shock = 6850.0, moon = 7100.0, halo = 7350.0
    static let kicker = 7750.0, wordmark = 7950.0, tagline = 8750.0, prompt = 9350.0, end = 10600.0
    static let waveDuration = 3600.0
    /// On iPhone Duo the ring glides from the display's middle to its place: behind the wave's front, just before the words that rise under it.
    static let settle = 7500.0, settleDuration = 900.0
    /// How long the film waits for the first heard sample before frames drive it instead.
    static let soundStartTimeout = 1500.0

    static func progress(_ time: Double, _ start: Double, _ length: Double = 700) -> Double {
        Motion.easeOut(min(max((time - start) / length, 0), 1))
    }
    static func spring(_ time: Double, _ start: Double, _ length: Double) -> Double {
        Motion.easeSpring(min(max((time - start) / length, 0), 1))
    }
    static func advance(_ time: Double, heard: Double?, frameMs: Double) -> Double {
        if let heard { return max(time, heard > 0 ? heard - 350 : 0) }
        return time + min(max(frameMs, 0), 50)
    }
    static func front(_ p: Double) -> Double {
        p < 0.2 ? 0.38 * (p / 0.2) : 0.38 + 0.62 * (1 - pow(1 - (p - 0.2) / 0.8, 2.4))
    }
    static func bump(_ time: Double) -> Double {
        if time < shock - 420 { return 1 }
        if time < shock { return 1 - 0.12 * CubicBezier(0.4, 0, 0.2, 1)((time - shock + 420) / 420) }
        let k = min((time - shock) / 1000, 1), w = 3 * 3.1416 * min((time - shock) / 1000, 1)
        return 1 + exp(-3.5 * k) * (-0.12 * cos(w) + 0.14 * sin(w)) * (1 - k * k * k)
    }
}

@MainActor enum WelcomeIntroStore {
    static let key = "welcomeIntroVersion"
    static let version = 1
    static func needsIntro(_ defaults: UserDefaults = .standard) -> Bool { defaults.integer(forKey: key) < version }
    static func complete(_ defaults: UserDefaults = .standard) { defaults.set(version, forKey: key) }
}
