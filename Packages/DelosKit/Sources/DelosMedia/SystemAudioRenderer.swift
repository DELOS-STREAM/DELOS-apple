import AVFoundation
import CoreMedia
import DelosCore
import Foundation

/// Which renderer plays a stream's sound.
public enum AudioRendererPath: String, Sendable, Equatable {
    /// `AVAudioEngine` with a source node pulling from ``AudioRing``: stereo streams, PlayStation, surround on an output
    /// with every channel (HDMI, AirPlay receivers, a multichannel interface) or mixed down where nothing spatializes, and
    /// the fallback.
    case engine
    /// The engine with Apple's spatial mixer (`AVAudioEnvironmentNode`, which wraps AUSpatialMixer, the stream as an
    /// ambience bed with the automatic rendering algorithm): surround spatialized for the built-in speakers, with the
    /// engine's latency.
    case spatialMixer
    /// ``SystemAudioRenderer``: the system's own renderer, which keeps every channel so the system spatializes it.
    case system

    /// The renderer for a stream of [channels] on [route]. Stereo (every PlayStation stream) keeps the engine. Surround
    /// on an output with that many channels plays every channel through the engine. Where the route spatializes
    /// (`AVAudioSessionPortDescription.isSpatialAudioEnabled`), the built-in speakers get the spatial mixer and
    /// headphones (AirPods, Beats) the system renderer, so the system's spatial audio with head tracking and the Control
    /// Center choice (Off, Fixed, Head Tracked) stays theirs; most of their delay is Bluetooth's own. Elsewhere the engine
    /// mixes the stream down. The Mac keeps the system renderer for every surround stream (macOS spatializes its
    /// multichannel content on AirPods by itself).
    ///
    /// Technical limit (Apple): the system renderer does not suit the built-in speakers. It takes each block well before
    /// its time (with spatial audio on the iPad's speakers more than the 104 ms DELOS gave it, though the route reports
    /// 16 ms) and cuts a block that comes later, heard as constant crackling; on the device it copies every block the
    /// moment it is enqueued and its clock runs on when it starves, so nothing shows a cut block, and its own measure
    /// (`hasSufficientMediaDataForReliablePlaybackStart`) asks for a fixed 505 ms before it starts. The spatial mixer in
    /// the engine has no such pipeline.
    public static func choose(channels: Int, route: AudioOutputRoute, isMac: Bool = AudioRendererPath.isMac,
                              systemRendererAvailable: Bool = AudioRendererPath.systemRendererAvailable) -> Self {
        guard channels > 2 else { return .engine }
        if isMac { return systemRendererAvailable ? .system : .engine }
        if route.channels >= channels || !route.spatialAudio { return .engine }
        if route.ports.contains(AudioOutputRoute.builtInSpeaker) { return .spatialMixer }
        return systemRendererAvailable ? .system : .engine
    }

    /// Whether this platform can hand multichannel content to the system's spatial renderer: every platform DELOS for Apple
    /// runs on (`AVSampleBufferAudioRenderer.allowedAudioSpatializationFormats`: iOS and tvOS 15, macOS 12).
    public static let systemRendererAvailable = true

    #if os(macOS)
    public static let isMac = true
    #else
    public static let isMac = false
    #endif
}

/// What the stream's sound does now, for the statistics overlay's audio readings and the log.
public struct AudioPlaybackState: Sendable, Equatable {
    /// The stream's channels: 2, 6 (5.1) or 8 (7.1).
    public var channels: Int
    public var path: AudioRendererPath
    /// The stream is heard as spatial audio: the spatial mixer renders it, or the system renderer plays it on a route
    /// that spatializes multichannel content with the user's permission (`isSpatialAudioEnabled`).
    public var spatial: Bool
    /// The sound queued in DELOS and in the renderer ahead of the output, milliseconds (the engine's ring and I/O buffer,
    /// or how far ahead of the system renderer's audible clock each block is enqueued: how long after the video it is
    /// heard); nil before sound has played.
    public var delayMilliseconds: Double?

    public init(channels: Int, path: AudioRendererPath, spatial: Bool, delayMilliseconds: Double?) {
        self.channels = channels
        self.path = path
        self.spatial = spatial
        self.delayMilliseconds = delayMilliseconds
    }

    /// The layout's short name: "2.0", "5.1", "7.1" (Android `StatsMetric.AUDIO`).
    public var layoutName: String {
        switch channels {
        case 1: "1.0"
        case 6: "5.1"
        case 8: "7.1"
        default: "2.0"
        }
    }
}

/// When each decoded block plays on the system renderer's clock, in frames: the equivalent of ``AudioRing``'s rules for a
/// renderer that is pushed rather than pulled. The synchronizer's clock is the audible time, and the renderer needs each
/// block at least the route's output latency before that time (AirPods over Bluetooth take 150–250 ms, the built-in
/// speaker about 10 ms); a block later than that is dropped by the renderer and heard as crackling. So blocks are kept
/// ``lead`` ahead of the clock: the output latency (``guardFrames``) plus a safety margin for network jitter.
///
/// The clock does not run before sound: the first block after a start or reset plays at ``lead`` and starts the clock at
/// zero (``started``). Blocks then follow one another without gaps. A block that would reach the renderer inside the
/// output latency (the network was late: an underrun, heard as a gap) moves to the clock plus the lead again; a block that
/// would play after the lead plus ``excessFrames`` (a network burst, the ring's 60 ms) is dropped as stale, so a burst
/// cannot add lasting delay. More than ``underrunLimit`` underruns within one second raise the lead by ``raiseFrames``, up
/// to ``maximumLeadFrames``: a route whose renderer needs more than it reports gets it.
struct AudioTimeline: Sendable {
    enum Placement: Equatable {
        /// Play at this frame of the clock; [lead] is how far ahead of the clock it is, frames.
        case play(at: Int64, lead: Int64)
        case drop
    }

    static let marginMilliseconds = 40.0
    static let raiseMilliseconds = 20.0
    static let maximumLeadMilliseconds = 400.0
    /// Underruns within one second the margin absorbs; one more raises the lead.
    static let underrunLimit = 2

    let sampleRate: Int64
    /// The output latency: a block closer to the clock than this reaches the renderer too late.
    let guardFrames: Int64
    let excessFrames: Int64
    let raiseFrames: Int64
    let maximumLeadFrames: Int64
    /// How far ahead of the clock blocks are kept.
    private(set) var lead: Int64
    /// The first block has been placed: the clock runs.
    private(set) var started = false
    private(set) var next: Int64 = 0
    private(set) var underruns = 0
    private(set) var staleFrames = 0
    /// How often the lead was raised.
    private(set) var raises = 0
    private var window: (start: Int64, underruns: Int)?

    /// [latencyMilliseconds] is the route's output latency (with the I/O buffer); the lead adds [marginMilliseconds].
    init(sampleRate: Int, latencyMilliseconds: Double, marginMilliseconds: Double = Self.marginMilliseconds,
         excessMilliseconds: Double = 60, raiseMilliseconds: Double = Self.raiseMilliseconds,
         maximumLeadMilliseconds: Double = Self.maximumLeadMilliseconds) {
        func frames(_ milliseconds: Double) -> Int64 { Int64((Double(sampleRate) * milliseconds / 1000).rounded()) }
        self.sampleRate = Int64(sampleRate)
        maximumLeadFrames = frames(maximumLeadMilliseconds)
        guardFrames = min(frames(max(latencyMilliseconds, 0)), maximumLeadFrames)
        lead = min(frames(max(latencyMilliseconds, 0) + marginMilliseconds), maximumLeadFrames)
        excessFrames = frames(excessMilliseconds)
        raiseFrames = frames(raiseMilliseconds)
    }

    /// Places a block of [frames] when the clock reads [now] (frames since the clock started; ignored for the first
    /// block, which starts the clock).
    mutating func place(frames: Int, now: Int64) -> Placement {
        let count = Int64(frames)
        guard started else {
            started = true
            next = lead + count
            return .play(at: lead, lead: lead)
        }
        if next < now + guardFrames {
            underruns += 1
            noteUnderrun(at: now)
            next = now + lead
        } else if next - now > lead + excessFrames {
            staleFrames += frames
            return .drop
        }
        defer { next += count }
        return .play(at: next, lead: next - now)
    }

    private mutating func noteUnderrun(at now: Int64) {
        guard let current = window, now - current.start < sampleRate else {
            window = (now, 1)
            return
        }
        window = (current.start, current.underruns + 1)
        guard current.underruns + 1 > Self.underrunLimit, lead < maximumLeadFrames else { return }
        lead = min(lead + raiseFrames, maximumLeadFrames)
        raises += 1
        window = nil
    }
}

/// Plays interleaved float PCM through the system's renderer (`AVSampleBufferAudioRenderer` on an
/// `AVSampleBufferRenderSynchronizer`), so a 5.1 or 7.1 stream reaches the system with every channel and its WAVE layout:
/// the system spatializes it on AirPods and the built-in speakers (the user's Control Center choice) and plays every
/// channel on HDMI and AirPlay receivers. Each decoded block is enqueued as soon as it is decoded, ahead of the clock by
/// the route's output latency plus a margin (``AudioTimeline``).
///
/// The decoder thread enqueues; the audio control queue resets and rebuilds. One lock orders them; neither waits long.
final class SystemAudioRenderer: @unchecked Sendable {
    let channels: Int
    let sampleRate: Int
    private let format: CMAudioFormatDescription
    private let lock = NSLock()
    private var renderer: AVSampleBufferAudioRenderer
    private var synchronizer: AVSampleBufferRenderSynchronizer
    private var timeline: AudioTimeline
    private var wanted = false
    /// The lead's moving average, frames; the overlay's delay.
    private var averageLead: Double?
    /// Health since the stream started, across resets.
    private var health = (underruns: 0, staleFrames: 0, overflowFrames: 0)
    private var submitted = 0
    private var accepted = 0
    /// The last health line: when (uptime, nanoseconds), the health and the accepted blocks then.
    private var healthLogged: (time: UInt64, health: (underruns: Int, staleFrames: Int, overflowFrames: Int), accepted: Int)?
    static let healthInterval: UInt64 = 5_000_000_000
    private var observers: [any NSObjectProtocol] = []
    private let resets = DispatchQueue(label: "io.github.meitoncz.delos.audio.system")

    /// Nil when the format cannot be described (not a stream layout).
    init?(sampleRate: Int, channels: Int) {
        guard let format = Self.formatDescription(sampleRate: Double(sampleRate), channels: channels) else { return nil }
        self.channels = channels
        self.sampleRate = sampleRate
        self.format = format
        (renderer, synchronizer) = Self.makeRenderer()
        timeline = AudioTimeline(sampleRate: sampleRate, latencyMilliseconds: Self.outputLatencyMilliseconds())
        observeRenderer()
    }

    deinit {
        observers.forEach(NotificationCenter.default.removeObserver)
        synchronizer.setRate(0, time: .zero)
        renderer.flush()
    }

    private static func makeRenderer() -> (AVSampleBufferAudioRenderer, AVSampleBufferRenderSynchronizer) {
        let renderer = AVSampleBufferAudioRenderer()
        let synchronizer = AVSampleBufferRenderSynchronizer()
        // The clock starts with the first block (``enqueue``), never earlier and never later
        synchronizer.delaysRateChangeUntilHasSufficientMediaData = false
        synchronizer.addRenderer(renderer)
        return (renderer, synchronizer)
    }

    /// How long the route takes from the renderer to the ear: the session's output latency and I/O buffer, milliseconds
    /// (on the Mac, which has no session, the default output device's own latencies, ``MacAudioDevice``).
    static func outputLatencyMilliseconds() -> Double {
        #if os(iOS) || os(tvOS)
        let session = AVAudioSession.sharedInstance()
        return (session.outputLatency + session.ioBufferDuration) * 1000
        #else
        return MacAudioDevice.defaultOutput.map(MacAudioDevice.outputLatencyMilliseconds) ?? 0
        #endif
    }

    /// Interleaved 32-bit float with the stream's channel layout (Windows' order, which is WAVE's; ``AudioOutput/format``).
    static func formatDescription(sampleRate: Double, channels: Int) -> CMAudioFormatDescription? {
        let tag: AudioChannelLayoutTag
        switch channels {
        case 1: tag = kAudioChannelLayoutTag_Mono
        case 2: tag = kAudioChannelLayoutTag_Stereo
        case 6: tag = kAudioChannelLayoutTag_WAVE_5_1_A
        case 8: tag = kAudioChannelLayoutTag_WAVE_7_1
        default: return nil
        }
        guard let layout = AVAudioChannelLayout(layoutTag: tag) else { return nil }
        return AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: sampleRate, interleaved: true, channelLayout: layout)
            .formatDescription
    }

    /// One block of interleaved samples ([frames] × the format's channels) at [frame] of the clock, as a ready sample buffer.
    static func sampleBuffer(_ samples: UnsafeBufferPointer<Float>, frames: Int, at frame: Int64, sampleRate: Int,
                             format: CMAudioFormatDescription) -> CMSampleBuffer? {
        let bytes = samples.count * MemoryLayout<Float>.size
        guard frames > 0, let source = samples.baseAddress else { return nil }
        var block: CMBlockBuffer?
        guard CMBlockBufferCreateWithMemoryBlock(
            allocator: kCFAllocatorDefault, memoryBlock: nil, blockLength: bytes, blockAllocator: kCFAllocatorDefault,
            customBlockSource: nil, offsetToData: 0, dataLength: bytes, flags: kCMBlockBufferAssureMemoryNowFlag,
            blockBufferOut: &block) == noErr, let block,
            CMBlockBufferReplaceDataBytes(with: source, blockBuffer: block, offsetIntoDestination: 0, dataLength: bytes) == noErr
        else { return nil }
        var buffer: CMSampleBuffer?
        guard CMAudioSampleBufferCreateReadyWithPacketDescriptions(
            allocator: kCFAllocatorDefault, dataBuffer: block, formatDescription: format, sampleCount: frames,
            presentationTimeStamp: CMTime(value: frame, timescale: CMTimeScale(sampleRate)), packetDescriptions: nil,
            sampleBufferOut: &buffer) == noErr else { return nil }
        return buffer
    }

    /// The clock in frames since the first block started it.
    private func now() -> Int64 {
        max(synchronizer.currentTime().convertScale(Int32(sampleRate), method: .roundTowardNegativeInfinity).value, 0)
    }

    /// The stream wants sound: the clock starts with the first block (a stream's first sound can come long after this).
    func start() {
        lock.withLock { wanted = true }
    }

    func stop() {
        lock.withLock {
            wanted = false
            resetLocked()
        }
    }

    /// Enqueues one decoded block (interleaved, a multiple of the channels); [muted] sends silence in its place.
    func enqueue(_ samples: UnsafeMutableBufferPointer<Float>, muted: Bool) {
        let frames = samples.count / channels
        guard frames > 0 else { return }
        if muted { samples.update(repeating: 0) }
        lock.withLock {
            submitted += samples.count
            guard wanted else { return }
            guard renderer.status != .failed else { return }
            guard renderer.isReadyForMoreMediaData else {
                health.overflowFrames += frames
                return
            }
            let before = timeline
            let placement = timeline.place(frames: frames, now: before.started ? now() : 0)
            count(from: before)
            logHealthLocked()
            if timeline.raises > before.raises {
                DiagLog.i("Audio", String(format: "System renderer lead raised to %.1f ms after repeated underruns",
                                          milliseconds(timeline.lead)))
            }
            guard case let .play(frame, lead) = placement,
                  let buffer = Self.sampleBuffer(UnsafeBufferPointer(samples), frames: frames, at: frame, sampleRate: sampleRate,
                                                 format: format) else { return }
            renderer.enqueue(buffer)
            accepted += 1
            averageLead = averageLead.map { $0 * 0.95 + Double(lead) * 0.05 } ?? Double(lead)
            if !before.started {
                // The first block plays one lead from now: the clock starts at zero with it queued
                synchronizer.setRate(1, time: .zero)
                DiagLog.i("Audio", String(format: "System renderer started: channels=%d lead=%.1f ms latency=%.1f ms %@",
                                          channels, milliseconds(timeline.lead), milliseconds(timeline.guardFrames),
                                          Self.routeText()))
            }
        }
    }

    private func milliseconds(_ frames: some BinaryInteger) -> Double { Double(frames) * 1000 / Double(sampleRate) }

    private func count(from before: AudioTimeline) {
        health.underruns += timeline.underruns - before.underruns
        health.staleFrames += timeline.staleFrames - before.staleFrames
    }

    /// Every five seconds while playing, what the renderer did since the last line (like the PlayStation audio line).
    /// Caller holds the lock.
    private func logHealthLocked() {
        let time = DispatchTime.now().uptimeNanoseconds
        guard let last = healthLogged else {
            healthLogged = (time, health, accepted)
            return
        }
        guard time - last.time >= Self.healthInterval else { return }
        healthLogged = (time, health, accepted)
        DiagLog.i("Audio", String(
            format: "System audio 5 s: blocks=%d underruns=%d dropped-stale-ms=%.0f dropped-full-ms=%.0f lead-ms=%.1f average-lead-ms=%.1f output-latency-ms=%.1f",
            accepted - last.accepted, health.underruns - last.health.underruns,
            milliseconds(health.staleFrames - last.health.staleFrames),
            milliseconds(health.overflowFrames - last.health.overflowFrames), milliseconds(timeline.lead),
            (averageLead ?? 0) * 1000 / Double(sampleRate), Self.outputLatencyMilliseconds()))
    }

    /// Empties the renderer and stops the clock; the next block starts it again with a lead for the current route (a new
    /// route can need a different one). Caller holds the lock.
    private func resetLocked() {
        synchronizer.setRate(0, time: .zero)
        renderer.flush()
        timeline = AudioTimeline(sampleRate: sampleRate, latencyMilliseconds: Self.outputLatencyMilliseconds())
        averageLead = nil
    }

    /// A new renderer and synchronizer (media services were reset, the renderer failed, or its clock stalled).
    func rebuild() -> Bool {
        let running = lock.withLock {
            synchronizer.setRate(0, time: .zero)
            renderer.flush()
            (renderer, synchronizer) = Self.makeRenderer()
            timeline = AudioTimeline(sampleRate: sampleRate, latencyMilliseconds: Self.outputLatencyMilliseconds())
            averageLead = nil
            return renderer.status != .failed
        }
        observeRenderer()
        return running
    }

    /// The renderer can still play.
    var isRunning: Bool { lock.withLock { renderer.status != .failed } }

    /// For the restarter's probe: the samples handed in, and the clock, which runs from the first block; a clock that
    /// stopped with sound coming in reads as stalled.
    var activity: (submitted: Int, progress: Int) {
        lock.withLock { (submitted, Int(now() * 1000 / Int64(sampleRate))) }
    }

    var playbackHealth: (underruns: Int, staleFrames: Int, overflowFrames: Int) { lock.withLock { health } }

    /// The average lead ahead of the renderer's clock, milliseconds; nil before the clock runs.
    var delayMilliseconds: Double? { lock.withLock { averageLead.map { $0 * 1000 / Double(sampleRate) } } }

    /// The renderer flushed itself (a route change) or its output changed: start the clock again so the lead fits the new
    /// output; a failed renderer is rebuilt by the restarter's probe. The reset runs on its own queue: the renderer may post
    /// from inside a call made under the lock.
    private func observeRenderer() {
        let center = NotificationCenter.default
        let current = lock.withLock { renderer }
        let queue = resets
        observers.forEach(center.removeObserver)
        func watch(_ name: Notification.Name, _ message: @escaping @Sendable () -> String) -> any NSObjectProtocol {
            center.addObserver(forName: name, object: current, queue: nil) { [weak self] _ in
                queue.async { [weak self] in
                    guard let self else { return }
                    DiagLog.i("Audio", message())
                    self.lock.withLock { self.resetLocked() }
                }
            }
        }
        observers = [
            watch(.AVSampleBufferAudioRendererWasFlushedAutomatically) { "System renderer flushed itself; restarting its clock" },
            watch(.AVSampleBufferAudioRendererOutputConfigurationDidChange) { "System renderer output changed: \(Self.routeText())" },
        ]
    }

    /// The route and whether it spatializes multichannel content, for the log.
    static func routeText() -> String {
        #if os(iOS) || os(tvOS)
        let session = AVAudioSession.sharedInstance()
        let outputs = session.currentRoute.outputs
            .map { "\($0.portType.rawValue):\($0.portName) spatial=\($0.isSpatialAudioEnabled ? 1 : 0)" }
            .joined(separator: ",")
        return String(format: "route=%@ outputLatency=%.1f ms", outputs, session.outputLatency * 1000)
        #else
        guard let device = MacAudioDevice.defaultOutput else { return "route=none" }
        return String(format: "route=%@ channels=%d outputLatency=%.1f ms", MacAudioDevice.transport(device),
                      MacAudioDevice.outputChannels(device), MacAudioDevice.outputLatencyMilliseconds(device))
        #endif
    }
}
