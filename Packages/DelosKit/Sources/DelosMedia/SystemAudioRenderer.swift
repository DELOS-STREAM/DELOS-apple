import AVFoundation
import CoreMedia
import DelosCore
import Foundation

/// Which renderer plays a stream's sound.
public enum AudioRendererPath: String, Sendable, Equatable {
    /// `AVAudioEngine` with a source node pulling from ``AudioRing``: stereo streams, PlayStation, the Mac, and the fallback.
    case engine
    /// ``SystemAudioRenderer``: the system's own renderer, which keeps every channel of a surround stream.
    case system

    /// The renderer for a stream of [channels]. Technical limit (Apple): the system renders spatial audio (AirPods head
    /// tracking, virtual surround on the built-in speakers, the Control Center Off / Fixed / Head Tracked choice) only for
    /// multichannel content an `AVSampleBufferAudioRenderer` hands it; an engine's output reaches it already mixed down to
    /// the route's two channels. So a surround stream goes to the system renderer where the session can announce
    /// multichannel content (`setSupportsMultichannelContent`: iOS, iPadOS and tvOS, not the Mac), and everything else
    /// keeps the engine. A PlayStation stream is stereo (the console sends no more), so it always keeps the engine.
    public static func choose(channels: Int, systemRendererAvailable: Bool = AudioRendererPath.systemRendererAvailable) -> Self {
        channels > 2 && systemRendererAvailable ? .system : .engine
    }

    /// Whether this platform can hand multichannel content to the system's spatial renderer.
    public static var systemRendererAvailable: Bool {
        #if os(iOS) || os(tvOS)
        true
        #else
        false
        #endif
    }
}

/// What the stream's sound does now, for the statistics overlay's audio readings and the log.
public struct AudioPlaybackState: Sendable, Equatable {
    /// The stream's channels: 2, 6 (5.1) or 8 (7.1).
    public var channels: Int
    public var path: AudioRendererPath
    /// The system renders this stream as spatial audio: the system renderer plays it and the route can spatialize
    /// multichannel content with the user's permission (`AVAudioSessionPortDescription.isSpatialAudioEnabled`).
    public var spatial: Bool
    /// The sound queued in DELOS and in the renderer ahead of the output, milliseconds (the engine's ring and I/O buffer,
    /// or how far ahead of the system renderer's clock the newest sample is); nil before sound has played.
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
/// renderer that is pushed rather than pulled. Blocks follow one another without gaps. Before the clock runs (the
/// synchronizer waits until the renderer has enough sound), at most ``preStartFrames`` wait. Once it runs, the lead the
/// renderer started with is its working margin: a block that would play after that lead plus ``excessFrames`` (a network
/// burst, the ring's 60 ms) is dropped as stale, so a burst cannot add lasting delay; a block whose time has already passed
/// (the network was late: an underrun, heard as a gap) moves to the clock plus the starting lead again.
struct AudioTimeline: Sendable, Equatable {
    enum Placement: Equatable {
        /// Play at this frame of the clock; [lead] is how far ahead of the clock it is, frames.
        case play(at: Int64, lead: Int64)
        case drop
    }

    let excessFrames: Int64
    let preStartFrames: Int64
    /// The smallest lead kept when the clock starts, so a renderer that started on almost nothing still gets a margin.
    let minimumLeadFrames: Int64
    private(set) var next: Int64 = 0
    /// The lead when the clock started running.
    private(set) var startLead: Int64?
    private(set) var underruns = 0
    private(set) var staleFrames = 0
    private(set) var overflowFrames = 0

    init(sampleRate: Int, excessMilliseconds: Int = 60, preStartMilliseconds: Int = 500, minimumLeadMilliseconds: Int = 10) {
        excessFrames = Int64(sampleRate * excessMilliseconds / 1000)
        preStartFrames = Int64(sampleRate * preStartMilliseconds / 1000)
        minimumLeadFrames = Int64(sampleRate * minimumLeadMilliseconds / 1000)
    }

    /// Places a block of [frames] when the clock reads [now] (frames since the timeline's zero; zero until it runs).
    mutating func place(frames: Int, now: Int64) -> Placement {
        let count = Int64(frames)
        guard now > 0 else {
            // Waiting for the renderer to start: keep a bounded queue, as a full ring keeps what fits.
            guard next - now + count <= preStartFrames else {
                overflowFrames += frames
                return .drop
            }
            defer { next += count }
            return .play(at: next, lead: next - now)
        }
        let start = startLead ?? max(next - now, minimumLeadFrames)
        startLead = start
        if next < now {
            underruns += 1
            next = now + start
        } else if next - now > start + excessFrames {
            staleFrames += frames
            return .drop
        }
        defer { next += count }
        return .play(at: next, lead: next - now)
    }
}

/// Plays interleaved float PCM through the system's renderer (`AVSampleBufferAudioRenderer` on an
/// `AVSampleBufferRenderSynchronizer`), so a 5.1 or 7.1 stream reaches the system with every channel and its WAVE layout:
/// the system spatializes it on AirPods and the built-in speakers (the user's Control Center choice) and plays every
/// channel on HDMI and AirPlay receivers. Each decoded block is enqueued as soon as it is decoded (``AudioTimeline``).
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
    private var logged = false
    /// The lead's moving average, frames; the overlay's delay.
    private var averageLead: Double?
    /// Health since the stream started, across resets.
    private var health = (underruns: 0, staleFrames: 0, overflowFrames: 0)
    private var submitted = 0
    private var accepted = 0
    private var observers: [any NSObjectProtocol] = []
    private let resets = DispatchQueue(label: "io.github.meitoncz.delos.audio.system")

    /// Nil when the format cannot be described (not a stream layout).
    init?(sampleRate: Int, channels: Int) {
        guard let format = Self.formatDescription(sampleRate: Double(sampleRate), channels: channels) else { return nil }
        self.channels = channels
        self.sampleRate = sampleRate
        self.format = format
        (renderer, synchronizer) = Self.makeRenderer()
        timeline = AudioTimeline(sampleRate: sampleRate)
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
        synchronizer.addRenderer(renderer)
        return (renderer, synchronizer)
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

    /// The clock in frames: zero until the synchronizer runs.
    private func now() -> Int64 {
        max(synchronizer.currentTime().convertScale(Int32(sampleRate), method: .roundTowardNegativeInfinity).value, 0)
    }

    /// The stream wants sound: the clock starts at the first block once the renderer has enough of it.
    func start() {
        lock.withLock {
            wanted = true
            if synchronizer.rate == 0 { synchronizer.setRate(1, time: .zero) }
        }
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
            guard case let .play(frame, lead) = timeline.place(frames: frames, now: now()) else {
                count(from: before)
                return
            }
            count(from: before)
            guard let buffer = Self.sampleBuffer(UnsafeBufferPointer(samples), frames: frames, at: frame, sampleRate: sampleRate,
                                                 format: format) else { return }
            renderer.enqueue(buffer)
            accepted += 1
            if let start = timeline.startLead {
                averageLead = averageLead.map { $0 * 0.95 + Double(lead) * 0.05 } ?? Double(lead)
                if !logged {
                    logged = true
                    DiagLog.i("Audio", String(format: "System renderer started: channels=%d lead=%.1f ms %@", channels,
                                              Double(start) * 1000 / Double(sampleRate), Self.routeText()))
                }
            }
        }
    }

    private func count(from before: AudioTimeline) {
        health.underruns += timeline.underruns - before.underruns
        health.staleFrames += timeline.staleFrames - before.staleFrames
        health.overflowFrames += timeline.overflowFrames - before.overflowFrames
    }

    /// Empties the renderer and starts the clock again from zero: the renderer learns its lead anew (a new route can need
    /// a different one). Caller holds the lock.
    private func resetLocked() {
        synchronizer.setRate(0, time: .zero)
        renderer.flush()
        timeline = AudioTimeline(sampleRate: sampleRate)
        averageLead = nil
        logged = false
        if wanted { synchronizer.setRate(1, time: .zero) }
    }

    /// A new renderer and synchronizer (media services were reset, the renderer failed, or its clock stalled).
    func rebuild() -> Bool {
        let running = lock.withLock {
            synchronizer.setRate(0, time: .zero)
            renderer.flush()
            (renderer, synchronizer) = Self.makeRenderer()
            timeline = AudioTimeline(sampleRate: sampleRate)
            averageLead = nil
            logged = false
            if wanted { synchronizer.setRate(1, time: .zero) }
            return renderer.status != .failed
        }
        observeRenderer()
        return running
    }

    /// The renderer can still play.
    var isRunning: Bool { lock.withLock { renderer.status != .failed } }

    /// For the restarter's probe: the samples handed in, and a count that moves while sound is accepted before the clock
    /// runs and then with the clock, so a clock that stopped with sound coming in reads as stalled.
    var activity: (submitted: Int, progress: Int) {
        lock.withLock { (submitted, Int(now() * 1000 / Int64(sampleRate)) + (timeline.startLead == nil ? accepted : 0)) }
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
                queue.async {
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
        return ""
        #endif
    }
}
