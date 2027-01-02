#if DELOS_XBOX
import DelosCore
import DelosMedia
import Foundation

/// The audio output as ``XboxSound`` uses it, from one thread at a time.
protocol XboxSpeaker: Sendable {
    /// Opens the output for Opus frames of `samples` per channel at 48 kHz, stereo; false when there is none now.
    func open(samples: Int, swapChannels: Bool) -> Bool
    /// A packet came, before the jitter buffer.
    func received()
    /// The sound to keep waiting and the most the output's ring may hold, in ms; returns what the ring holds at most.
    func hold(keepMs: Int, atMostMs: Int) -> Int
    /// Plays packets in order (nil: conceal a lost one).
    func play(_ units: [[UInt8]?])
    func close()
}

/// ``XboxSpeaker`` over the app's own output, which decodes Opus and paces the playback.
struct XboxAudioOutput: XboxSpeaker {
    let audio: AudioOutput

    func open(samples: Int, swapChannels: Bool) -> Bool {
        let opus = OpusMultistreamConfiguration(sampleRate: XboxSound.rate, channelCount: 2, streams: 1, coupledStreams: 1, samplesPerFrame: samples,
                                                mapping: swapChannels ? [1, 0] : [0, 1])
        guard audio.setup(configuration: .stereo, opus: opus) else { return false }
        audio.start()
        return true
    }

    func received() { audio.receiveAudioUnit() }

    func hold(keepMs: Int, atMostMs: Int) -> Int { audio.keepSound(ms: keepMs, atMost: atMostMs) }

    func play(_ units: [[UInt8]?]) {
        for unit in units {
            if let unit { unit.withUnsafeBytes { audio.decodeAndPlay($0, countUnit: false) } } else { audio.decodeAndPlay(nil, countUnit: false) }
        }
    }

    func close() {
        audio.stop()
        audio.cleanup()
    }
}

/// The stream's Opus packets into the output through the consoles' jitter buffer (XboxSound.kt). The first packet says how long a frame is. All of it
/// runs on a queue of its own, because the packets come on the network's thread.
final class XboxSound: @unchecked Sendable {
    private let speaker: any XboxSpeaker
    private let prefs: UserDefaults
    private let internet: Bool
    private let log: XboxLog
    private let now: @Sendable () -> Int64
    private let queue = DispatchQueue(label: "delos.xbox.audio", qos: .userInteractive)
    // The queue's
    private var jitter: ConsoleAudioJitter?
    private var frameMs = 0
    /// An output that cannot be set up now (another app holds it, a device just changed) is tried again.
    private var tries = 0
    private var againAt: Int64 = 0
    /// The log names the first packet that tells no length; the next one may.
    private var unreadable = false
    private var closed = false

    init(_ speaker: any XboxSpeaker, _ prefs: UserDefaults, _ log: XboxLog, internet: Bool = false, now: @escaping @Sendable () -> Int64 = { SystemXboxClock().now() }) {
        (self.speaker, self.prefs, self.log, self.internet, self.now) = (speaker, prefs, log, internet, now)
    }

    func offer(_ packet: UnsafeBufferPointer<UInt8>, _ sequence: Int) {
        let packet = Array(packet)
        queue.async { [self] in play(packet, sequence) }
    }

    private func play(_ packet: [UInt8], _ sequence: Int) {
        if jitter == nil { open(packet) }
        guard jitter != nil else { return }
        speaker.received()
        let units = jitter!.offer(packet, index: sequence)
        // The chosen start depth stays in the output's ring, which this buffer fills at once
        _ = hold(jitter!)
        speaker.play(units)
    }

    private func hold(_ jitter: ConsoleAudioJitter) -> Int { speaker.hold(keepMs: jitter.startFrames * frameMs, atMostMs: jitter.heldMs(frameMs: frameMs)) }

    private func open(_ packet: [UInt8]) {
        guard !closed, now() >= againAt else { return }
        guard let samples = Self.samples(packet) else {
            if !unreadable { log.line("sound: unreadable packet") }
            unreadable = true
            return
        }
        guard speaker.open(samples: samples, swapChannels: XboxPrefs.flag(prefs, "ps_swap_channels", false)) else {
            log.line("sound: no output")
            tries += 1
            againAt = now() + (tries < Self.manyTries ? Self.againMs : Self.laterMs)
            return
        }
        frameMs = max(1, samples * 1000 / Self.rate)
        let frames = XboxPrefs.audioBuffer(prefs, frameMs: frameMs, internet: internet)
        let made = ConsoleAudioJitter(startFrames: frames.initial, maxFrames: frames.maximum)
        jitter = made
        log.line("sound: frames of \(frameMs) ms, buffer \(frames.initial * frameMs) to \(frames.maximum * frameMs) ms, ring \(hold(made)) ms")
    }

    /// Waits until everything offered so far was taken (tests).
    func settle() { queue.sync {} }

    /// Waits for what is being played; nothing plays after it.
    func close() {
        queue.sync {
            closed = true
            if jitter != nil { speaker.close() }
            jitter = nil
        }
    }

    static let rate = 48_000
    private static let manyTries = 10
    private static let againMs: Int64 = 3_000
    /// After ``manyTries`` of them: another app may hold the output for long.
    private static let laterMs: Int64 = 30_000

    /// The samples per channel in an Opus `packet` at 48 kHz (RFC 6716, 3.1); nil for an empty or impossible one.
    static func samples(_ packet: [UInt8]) -> Int? {
        guard let head = packet.first else { return nil }
        let config = Int(head >> 3)
        let frame = config < 12 ? [480, 960, 1920, 2880][config & 3] : config < 16 ? [480, 960][config & 1] : [120, 240, 480, 960][config & 3]
        let frames: Int
        switch head & 3 {
        case 0: frames = 1
        case 1, 2: frames = 2
        default:
            guard packet.count > 1 else { return nil }
            frames = Int(packet[1] & 0x3F)
        }
        return (1...5760).contains(frame * frames) ? frame * frames : nil
    }
}
#endif
