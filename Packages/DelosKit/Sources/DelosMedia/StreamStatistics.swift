import AVFoundation
import DelosCore
import Foundation
import Synchronization

/// A cumulative snapshot from a video renderer, not a count of enqueue calls. The three first counters both renderers
/// report; the rest only a renderer that decodes and presents itself (``MetalRenderer``) knows, and stay nil for the display
/// layer, whose system renderer does not expose them.
public struct VideoPresentationCounters: Sendable, Equatable {
    /// Frames the renderer accounted for: shown and dropped.
    public var totalFrames: Int
    /// Frames that were never shown.
    public var droppedFrames: Int
    /// Seconds the shown frames were late against the time they were due, summed.
    public var accumulatedDelaySeconds: Double
    /// Pictures decoded.
    public var decodedFrames: Int?
    /// Seconds the decoding of those pictures took, summed.
    public var accumulatedDecodeSeconds: Double?
    /// Display refreshes the renderer was asked for a picture at.
    public var refreshes: Int?
    /// Refreshes that showed the previous picture again, after the first picture was shown.
    public var repeatedRefreshes: Int?
    /// Frames waiting in the queue, summed over the refreshes.
    public var waitingSum: Int?
    /// Most frames that waited at a refresh since the previous reading.
    public var peakWaiting: Int?
    /// Frames whose drawing the GPU finished after the time of the refresh they were drawn for.
    public var lateRefreshes: Int?
    /// The readings below describe the time since the previous reading or right now, not a cumulative count.
    /// The 1 % low frame rate of the recent shown frames (``FrameTimes``); nil while too few were shown.
    public var onePercentLowFPS: Double?
    /// Decoded picture to the display's presented time over the window (``StageWindow``); nil when the platform reported
    /// no presented time (the display layer reports none).
    public var renderLatency: StageSummary?
    /// The upscaler's smoothed GPU time per frame; nil while it is not drawing.
    public var upscalingMilliseconds: Double?
    /// The upscaler's sizes; nil while it is not drawing.
    public var upscale: UpscalerSizes?
    /// What Sharpen only cost over the window; nil in the other modes and without the upscaler.
    public var sharpen: SharpenCost?
    /// Refresh callbacks blocked by the two-drawing GPU limit, cumulative; queued frames wait rather than being discarded.
    public var gpuBusySkipped: Int?
    /// The average GPU time of DELOS Tide's generated drawings since the previous reading; nil while Tide draws none.
    public var generationMilliseconds: Double?
    /// Variable refresh rate is active for this stream.
    public var vrr = false
    /// DELOS Tide's frames handed to the display, the anchor on each picture's refresh included (Android
    /// `Tide.countPresented`, `countAnchorPresented`).
    public var generatedFrames = 0
    /// New game pictures DELOS Tide has taken, cumulative (Android `Tide.pictures`): the game's own frame rate.
    public var pictures = 0
    public var frameGeneration = false
    /// The client's part of the total latency, cumulative (``ClientTime``); nil while the renderer measures none.
    public var client: ClientTime?

    /// Whether a start has a picture is judged by what was accounted for or handed to the display, whichever is more: a simulator never reports
    /// a drawable as shown, and a picture handed over is on the screen a refresh or two later.
    public var started: Int { max(totalFrames, client?.frames ?? 0) }
    /// The same without the frames that were never shown.
    public var shown: Int { max(totalFrames - droppedFrames, client?.frames ?? 0) }

    public init(
        totalFrames: Int, droppedFrames: Int, accumulatedDelaySeconds: Double, decodedFrames: Int? = nil,
        accumulatedDecodeSeconds: Double? = nil, refreshes: Int? = nil, repeatedRefreshes: Int? = nil,
        waitingSum: Int? = nil, peakWaiting: Int? = nil, lateRefreshes: Int? = nil
    ) {
        self.totalFrames = totalFrames
        self.droppedFrames = droppedFrames
        self.accumulatedDelaySeconds = accumulatedDelaySeconds
        self.decodedFrames = decodedFrames
        self.accumulatedDecodeSeconds = accumulatedDecodeSeconds
        self.refreshes = refreshes
        self.repeatedRefreshes = repeatedRefreshes
        self.waitingSum = waitingSum
        self.peakWaiting = peakWaiting
        self.lateRefreshes = lateRefreshes
    }
}

/// One measured window. Missing system/host readings stay nil; submission time is not decoding time.
public struct StreamStatistics: Sendable, Equatable {
    public var width: Int
    public var height: Int
    public var codec: String
    public var hdr: Bool
    public var incomingFPS: Double
    /// Pictures shown per second.
    public var renderingFPS: Double?
    /// Real pictures shown per second, without Tide's generated pictures. Nil when Tide is off.
    public var gameFPS: Double? = nil
    public var bandwidthKiBPerSecond: Double
    /// Missing reassembled video frames, not RTP packet loss or renderer drops.
    public var lostFramesPercent: Double?
    public var networkMilliseconds: Double?
    public var networkVarianceMilliseconds: Double?
    public var hostMinimumMilliseconds: Double?
    public var hostMaximumMilliseconds: Double?
    public var hostAverageMilliseconds: Double?
    /// Average lateness against prescribed presentation time; not decode or input-to-display latency.
    public var presentationDelayMilliseconds: Double?
    public var videoPackets: UInt32
    public var fecPackets: UInt32
    /// The renderer's name for the Decoder row.
    public var renderer = ""
    /// Pictures per second the renderer decoded; for the display layer the frames it handled (shown and dropped), as it
    /// reports no decoding.
    public var decodedFPS: Double?
    /// Average time VideoToolbox took per picture; nil for the display layer.
    public var decodeMilliseconds: Double?
    /// Frames per second that were decoded but not shown.
    public var droppedFramesPerSecond: Double?
    /// Average and peak number of frames that waited in the queue at a refresh; nil for the display layer.
    public var queueWaitingAverage: Double?
    public var queueWaitingPeak: Int?
    /// Refreshes per second that showed the previous picture again.
    public var repeatedRefreshesPerSecond: Double?
    /// Frames per second the GPU finished drawing after the time of their refresh.
    public var lateRefreshesPerSecond: Double?
    /// The 1 % low frame rate of the recent shown frames.
    public var onePercentLowFPS: Double?
    /// Decoded picture to the display's presented time over the last window: average, 95th percentile, maximum.
    public var renderLatency: StageSummary?
    /// The upscaler's GPU time per frame (the Upscaling row).
    public var upscalingMilliseconds: Double?
    /// The upscaler's sizes (the panel's scale line).
    public var upscale: UpscalerSizes?
    /// Sharpen only's pass and preparation.
    public var sharpen: SharpenCost?
    /// Refresh callbacks per second blocked by the two-drawing GPU limit, including when the upscaler is off.
    public var gpuBusySkippedPerSecond: Double?
    /// Variable refresh rate is active: the panel marks it next to the frame rate.
    public var vrr = false
    /// What the connection encrypts (diag/StreamEncryption.kt); nil before it reported.
    public var encryption: StreamEncryption?
    /// Missing reassembled video frames in the window (the A/B summary's drops).
    public var lostFrames = 0
    /// Complete video units received in the window, megabits per second: the video alone, without audio and control
    /// (Android `StreamReceiveWindow.rateMbps`); nil without a unit.
    public var receiveMbps: Double?
    /// The standard deviation of the spacing of complete video units, milliseconds (Android `StreamReceiveWindow.jitterMs`);
    /// nil with fewer than two spacings.
    public var jitterMilliseconds: Double?
    /// The client's part of the total latency over the window, average milliseconds per picture (``ClientTime``); nil
    /// while the renderer handed no picture with a known complete time to the display.
    public var clientMilliseconds: Double?
    /// The statistics overlay's per-frame figures (Android `StreamMeasurements`); nil while the renderer measures none.
    public var measurements: StreamMeasurements?
    /// A PlayStation stream's own figures (Android `StreamStats.console`); nil for a PC stream.
    public var console: ConsoleStatistics?
    /// The bitrate the stream was asked for, kilobits per second (Android `diagBitrateKbps`); set by the stream screen.
    public var targetKbps: Int?
    /// The stream's sound: its channels, renderer, spatial state and delay (``AudioOutput/playbackState``); nil without one.
    public var audio: AudioPlaybackState?

    /// The total latency (Android `StreamStats.totalLatencyMs`, StreamStats.kt:117-126, #191), measured as Moonlight measures
    /// it: half the network round trip, the PC's processing when it reports it, and the client's time from the complete
    /// frame until DELOS handed the picture to the display (``ClientTime``). Nil while the client's part is not measured.
    public var totalLatencyMilliseconds: Double? {
        guard let client = clientMilliseconds, client >= 0 else { return nil }
        return client + max(networkMilliseconds ?? 0, 0) / 2 + max(hostAverageMilliseconds ?? 0, 0)
    }
}

/// Scalar-only frame accounting on the core's video thread, sampled from a background actor.
public final class VideoStatistics: Sendable {
    private struct State: Sendable {
        var width = 0
        var height = 0
        var codec = ""
        var hdr = false
        var sampledAt: UInt64 = 0
        var frames: UInt64 = 0
        var bytes: UInt64 = 0
        var received: UInt64 = 0
        var lost: UInt64 = 0
        var previousFrame: UInt32?
        var hostCount = 0
        var hostSum = 0.0
        var hostMinimum = Double.greatestFiniteMagnitude
        var hostMaximum = 0.0
        var renderer: VideoPresentationCounters?
        var rendererSampledAt: UInt64 = 0
        var rendererName = ""
        /// The spacing of complete units (Android `StreamReceiveWindow`): the previous one's time, and Welford's running
        /// mean and sum of squares of this window's spacings, microseconds.
        var previousCompleteUs: UInt64?
        var spacings = 0
        var spacingMean = 0.0
        var spacingM2 = 0.0
    }

    private let state = Mutex(State())

    public init() {}

    func configure(
        width: Int, height: Int, codec: String, renderer: String = "", now: UInt64 = DispatchTime.now().uptimeNanoseconds
    ) {
        state.withLock {
            $0 = State(width: width, height: height, codec: codec, sampledAt: now, rendererName: renderer)
        }
    }

    /// No allocation, formatting, wall clock or UI work per frame. `completeUs`: when the unit was complete, microseconds
    /// on any steady clock (0: unknown).
    func record(frameNumber: UInt32, bytes: Int, hostLatencyTenths: UInt16, hdr: Bool, completeUs: UInt64 = 0) {
        state.withLock { s in
            s.frames += 1
            s.bytes += UInt64(max(0, bytes))
            s.hdr = hdr
            if completeUs > 0 {
                // Android `StreamReceiveWindow.record`: spacings over a second are a pause, not jitter
                if let previous = s.previousCompleteUs, completeUs > previous, completeUs - previous < 1_000_000 {
                    let delta = Double(completeUs - previous)
                    s.spacings += 1
                    let difference = delta - s.spacingMean
                    s.spacingMean += difference / Double(s.spacings)
                    s.spacingM2 += difference * (delta - s.spacingMean)
                }
                s.previousCompleteUs = completeUs
            }
            if let previous = s.previousFrame {
                let advance = frameNumber &- previous
                // Duplicates/reordering do not create an enormous gap; UInt32 rollover is valid.
                if advance > 0, advance < 0x8000_0000 {
                    s.received += 1
                    s.lost += UInt64(advance - 1)
                    s.previousFrame = frameNumber
                }
            } else {
                s.received += 1
                s.previousFrame = frameNumber
            }
            if hostLatencyTenths > 0 {
                let milliseconds = Double(hostLatencyTenths) / 10
                s.hostCount += 1
                s.hostSum += milliseconds
                s.hostMinimum = min(s.hostMinimum, milliseconds)
                s.hostMaximum = max(s.hostMaximum, milliseconds)
            }
        }
    }

    func sample(
        renderer: VideoPresentationCounters?, roundTrip: (rtt: Duration, variance: Duration)?,
        videoPackets: UInt32 = 0, fecPackets: UInt32 = 0, now: UInt64 = DispatchTime.now().uptimeNanoseconds
    ) -> StreamStatistics? {
        state.withLock { s in
            guard s.width > 0, now > s.sampledAt else { return nil }
            let seconds = Double(now - s.sampledAt) / 1_000_000_000
            var renderingFPS: Double?
            var presentationDelay: Double?
            var extra = RendererWindow()
            if let renderer {
                if let previous = s.renderer, now > s.rendererSampledAt,
                   renderer.totalFrames >= previous.totalFrames,
                   renderer.droppedFrames >= previous.droppedFrames,
                   renderer.accumulatedDelaySeconds >= previous.accumulatedDelaySeconds {
                    let total = renderer.totalFrames - previous.totalFrames
                    let dropped = renderer.droppedFrames - previous.droppedFrames
                    if total >= dropped {
                        let displayed = total - dropped
                        let rendererSeconds = Double(now - s.rendererSampledAt) / 1_000_000_000
                        renderingFPS = Double(displayed) / rendererSeconds
                        if displayed > 0 {
                            presentationDelay = (renderer.accumulatedDelaySeconds - previous.accumulatedDelaySeconds)
                                * 1000 / Double(displayed)
                        }
                        extra = RendererWindow(renderer, since: previous, total: total, dropped: dropped, seconds: rendererSeconds)
                    }
                }
                // First reading, reset/flush or missing readings: establish a fresh cumulative baseline.
                s.renderer = renderer
                s.rendererSampledAt = now
            }
            let expected = s.received + s.lost
            var result = StreamStatistics(
                width: s.width, height: s.height, codec: s.codec, hdr: s.hdr,
                incomingFPS: Double(s.frames) / seconds, renderingFPS: renderingFPS,
                bandwidthKiBPerSecond: Double(s.bytes) / 1024 / seconds,
                lostFramesPercent: expected > 0 ? Double(s.lost) * 100 / Double(expected) : nil,
                networkMilliseconds: roundTrip.map { Self.milliseconds($0.rtt) },
                networkVarianceMilliseconds: roundTrip.map { Self.milliseconds($0.variance) },
                hostMinimumMilliseconds: s.hostCount > 0 ? s.hostMinimum : nil,
                hostMaximumMilliseconds: s.hostCount > 0 ? s.hostMaximum : nil,
                hostAverageMilliseconds: s.hostCount > 0 ? s.hostSum / Double(s.hostCount) : nil,
                presentationDelayMilliseconds: presentationDelay,
                videoPackets: videoPackets, fecPackets: fecPackets, renderer: s.rendererName,
                decodedFPS: extra.decodedFPS, decodeMilliseconds: extra.decodeMilliseconds,
                droppedFramesPerSecond: extra.droppedFramesPerSecond, queueWaitingAverage: extra.queueWaitingAverage,
                queueWaitingPeak: extra.queueWaitingPeak, repeatedRefreshesPerSecond: extra.repeatedRefreshesPerSecond,
                lateRefreshesPerSecond: extra.lateRefreshesPerSecond)
            result.lostFrames = Int(s.lost)
            // Android `StreamReceiveWindow.drain`
            result.receiveMbps = s.frames > 0 ? Double(s.bytes) * 8 / seconds / 1_000_000 : nil
            result.jitterMilliseconds = s.spacings >= 2 ? (s.spacingM2 / Double(s.spacings)).squareRoot() / 1000 : nil
            if let renderer {
                result.gameFPS = extra.gameFPS
                result.onePercentLowFPS = renderer.onePercentLowFPS
                result.renderLatency = renderer.renderLatency
                result.clientMilliseconds = extra.clientMilliseconds
                result.upscalingMilliseconds = renderer.upscalingMilliseconds
                result.upscale = renderer.upscale
                result.sharpen = renderer.sharpen
                result.vrr = renderer.vrr
                result.gpuBusySkippedPerSecond = extra.gpuBusySkippedPerSecond
            }
            s.sampledAt = now
            s.frames = 0; s.bytes = 0; s.received = 0; s.lost = 0
            s.hostCount = 0; s.hostSum = 0; s.hostMinimum = .greatestFiniteMagnitude; s.hostMaximum = 0
            s.spacings = 0; s.spacingMean = 0; s.spacingM2 = 0
            return result
        }
    }

    private static func milliseconds(_ duration: Duration) -> Double {
        let c = duration.components
        return Double(c.seconds) * 1000 + Double(c.attoseconds) / 1_000_000_000_000_000
    }
}

/// What the renderer's counters say about one sampling window (the difference of two cumulative readings).
struct RendererWindow {
    var decodedFPS: Double?
    var gameFPS: Double?
    var decodeMilliseconds: Double?
    var droppedFramesPerSecond: Double?
    var queueWaitingAverage: Double?
    var queueWaitingPeak: Int?
    var repeatedRefreshesPerSecond: Double?
    var lateRefreshesPerSecond: Double?
    var gpuBusySkippedPerSecond: Double?
    var clientMilliseconds: Double?

    init() {}

    init(_ now: VideoPresentationCounters, since before: VideoPresentationCounters, total: Int, dropped: Int, seconds: Double) {
        if now.frameGeneration {
            // The game's new pictures (Android `DelosOutput.takeFrameGenRates`): with interpolation a picture's first refresh
            // shows a generated frame and the picture itself may give its step to the next picture
            gameFPS = Double(max(0, now.pictures - before.pictures)) / seconds
        }
        droppedFramesPerSecond = Double(dropped) / seconds
        if let decoded = now.decodedFrames, let earlier = before.decodedFrames, decoded >= earlier {
            decodedFPS = Double(decoded - earlier) / seconds
            if let time = now.accumulatedDecodeSeconds, let earlierTime = before.accumulatedDecodeSeconds,
               decoded > earlier, time >= earlierTime {
                decodeMilliseconds = (time - earlierTime) * 1000 / Double(decoded - earlier)
            }
        } else if now.decodedFrames == nil {
            // The display layer reports no decoding: the frames it handled, shown and dropped
            decodedFPS = Double(total) / seconds
        }
        if let refreshes = now.refreshes, let earlier = before.refreshes, refreshes > earlier {
            if let sum = now.waitingSum, let earlierSum = before.waitingSum, sum >= earlierSum {
                queueWaitingAverage = Double(sum - earlierSum) / Double(refreshes - earlier)
                queueWaitingPeak = now.peakWaiting
            }
        }
        if let repeated = now.repeatedRefreshes, let earlier = before.repeatedRefreshes, repeated >= earlier {
            repeatedRefreshesPerSecond = Double(repeated - earlier) / seconds
        }
        if let late = now.lateRefreshes, let earlier = before.lateRefreshes, late >= earlier {
            lateRefreshesPerSecond = Double(late - earlier) / seconds
        }
        if let busy = now.gpuBusySkipped, busy >= (before.gpuBusySkipped ?? 0) {
            gpuBusySkippedPerSecond = Double(busy - (before.gpuBusySkipped ?? 0)) / seconds
        }
        if let client = now.client {
            clientMilliseconds = client.averageMilliseconds(since: before.client ?? ClientTime())
        }
    }
}

/// Where the statistics overlay's readings come from, once a second.
public protocol StreamReadings: Sendable {
    func sample() async -> StreamStatistics?
    func finishAB() async
}

/// Core/renderer reads run off the main actor; only the immutable result crosses into the interface.
public actor StreamStatisticsSource: StreamReadings {
    private let video: VideoStatistics
    private let renderer: any VideoRenderer
    private let session: StreamSession?
    private let roundTrip: (@Sendable () async -> (rtt: Duration, variance: Duration)?)?
    private let watchdog: WatchdogVideoRenderer
    /// The A/B measurement (debug builds, ``StreamAb``): what the run line names as the source, the stream's recorder once
    /// its first window came, and the frames lost on the network so far.
    private let abSource: String
    private var abRecorder: AbRecorder?
    private var abNoted = false
    private var abLostFrames = 0
    /// A console stream's own figures (Android `PsConnection.consoleStats`); nil for a PC stream.
    private let console: (@Sendable () async -> ConsoleStatistics?)?
    /// The previous console reading's repaired frames and its time, for the repairs per second
    /// (Android `DelosStreamActivity.onPerfStats`).
    private var lastRepaired: (frames: Int, at: Double)?
    /// The stream's sound (``AudioOutput/playbackState``).
    private let audio: (@Sendable () -> AudioPlaybackState?)?
    /// The phase of the stream test this connection belongs to, and the sound's health for it (``AudioOutput/playbackHealth``);
    /// nil for every other stream.
    private let test: StreamTestRecorder?
    private let audioHealth: (@Sendable () -> StreamTestRecorder.AudioHealth?)?

    public init(video: VideoStatistics, renderer: any VideoRenderer, session: StreamSession, watchdog: WatchdogVideoRenderer,
                audio: (@Sendable () -> AudioPlaybackState?)? = nil, test: StreamTestRecorder? = nil,
                audioHealth: (@Sendable () -> StreamTestRecorder.AudioHealth?)? = nil) {
        self.test = test
        self.audioHealth = audioHealth
        self.video = video
        self.renderer = renderer
        self.session = session
        self.watchdog = watchdog
        self.audio = audio
        roundTrip = nil
        console = nil
        abSource = "gamestream"
    }

    /// A console session supplies its measured reliable-message RTT without creating a PC streaming core, and its own
    /// figures (the bitrate it aims at, FEC repairs, keyframe waits).
    public init(video: VideoStatistics, renderer: any VideoRenderer, watchdog: WatchdogVideoRenderer,
                roundTrip: @escaping @Sendable () async -> (rtt: Duration, variance: Duration)?,
                console: @escaping @Sendable () async -> ConsoleStatistics?,
                audio: (@Sendable () -> AudioPlaybackState?)? = nil) {
        self.video = video
        self.renderer = renderer
        self.watchdog = watchdog
        self.roundTrip = roundTrip
        self.console = console
        self.audio = audio
        test = nil
        audioHealth = nil
        session = nil
        abSource = "ps"
    }

    public func sample() async -> StreamStatistics? {
        let presentation = await renderer.presentationCounters()
        guard !Task.isCancelled else { return nil }
        // Reuse this always-on stream sampler and its actual presentation reading; no second timer or metric query.
        watchdog.observe(presentation, now: DispatchTime.now().uptimeNanoseconds)
        let packets = session?.videoStatistics()
        // Nil once the session stops; the session orders this read before the core's teardown.
        let roundTrip = if let session { await session.estimatedRoundTrip() } else { await roundTrip?() }
        var reading = video.sample(
            renderer: presentation, roundTrip: roundTrip, videoPackets: packets?.packets ?? 0, fecPackets: packets?.fecPackets ?? 0)
        reading?.encryption = await session?.encryption
        reading?.audio = audio?()
        let now = Double(DispatchTime.now().uptimeNanoseconds) / 1_000_000_000
        // One window of the per-frame figures for the overlay and the A/B measurement (Android drains it once for both)
        let window = renderer.abFrames?.drain(now: now)
        if let frames = renderer.abFrames, let window, window.seconds > 0 {
            reading?.measurements = StreamMeasurements(window: window, frames: frames, streamFPS: frames.streamFPS)
            reading?.measurements?.generationMilliseconds = presentation?.generationMilliseconds
            reading?.measurements?.colourMilliseconds = presentation?.sharpen.flatMap { $0.gpuTimed ? $0.prepareAverageMilliseconds : nil }
        }
        if let console, let figures = await console() {
            reading?.console = figures
            if let last = lastRepaired, now > last.at, figures.repairedFrames >= last.frames {
                reading?.console?.repairedPerSecond = Double(figures.repairedFrames - last.frames) / (now - last.at)
            }
            lastRepaired = (figures.repairedFrames, now)
        }
        if let reading, StreamAb.current.armed { recordAB(reading, window: window, now: now) }
        // The renderer's first window only opens its figures; a renderer without any (the system's) has no window at all
        if let test, let reading, window != nil || renderer.abFrames == nil {
            test.window(
                reading, frames: window, presents: renderer.reportsPresentation, audio: audioHealth?(), now: now)
        }
        return reading
    }

    /// One statistics window of the A/B measurement (Android `MediaCodecDecoderRenderer.recordAbWindow`): the renderer's
    /// frame figures and this window's network figures; unknown values stay unknown, never 0.
    private func recordAB(_ reading: StreamStatistics, window: AbFrames.Window?, now: Double) {
        guard let frames = renderer.abFrames else {
            if !abNoted {
                abNoted = true
                AbMetrics.log("run: not measured, \(renderer.name) decodes and presents out of sight")
            }
            return
        }
        abLostFrames += reading.lostFrames
        let recorder: AbRecorder
        if let abRecorder {
            recorder = abRecorder
        } else {
            recorder = AbRecorder(streamFPS: Double(frames.streamFPS))
            abRecorder = recorder
            AbMetrics.log(String(
                format: "run: source=%@ framePacing=%@ presentation=%@ output=%@ upscaler=%@ %@%@ %dx%d@%d display=%@",
                abSource, frames.pacing.rawValue, frames.legacyPacing ? "legacy" : "new", renderer.name,
                renderer.upscalerSettings.enabled ? "on" : "off", reading.codec, reading.hdr ? " HDR" : "", reading.width,
                reading.height, frames.streamFPS, frames.displayHz.map { AbMetrics.number($0) + "Hz" } ?? "-"))
        }
        guard let window else { return }
        let network = AbRecorder.Network(
            receivedFPS: reading.incomingFPS, lossPercent: reading.lostFramesPercent,
            rttMilliseconds: reading.networkMilliseconds, rttVarianceMilliseconds: reading.networkVarianceMilliseconds,
            hostMilliseconds: reading.hostAverageMilliseconds)
        recorder.window(window, network: network, onePercentLowFPS: frames.onePercentLowFPS, now: now)
    }

    /// The stream stops: the A/B summary, once. Its drops are the frames lost on the network, dropped before they were drawn
    /// and never presented.
    public func finishAB() {
        guard let abRecorder, let frames = renderer.abFrames else { return }
        abRecorder.summary(drops: abLostFrames + frames.droppedTotal, now: Double(DispatchTime.now().uptimeNanoseconds) / 1_000_000_000)
    }
}

/// The statistics overlay's per-frame figures of one window (Android `StreamMeasurements`, #162): Moonlight's decode, the
/// frame wait, queue, hand-off and render-plus-sync stages, the cadence of what the display really presented (its real
/// presented times, `presentedTime`), and the display's refresh. A figure nobody measured is nil, never 0.
public struct StreamMeasurements: Sendable, Equatable {
    public var decodedFPS: Double?
    public var decodeMilliseconds: Double?
    public var frameWaitMilliseconds: Double?
    public var handOffMilliseconds: Double?
    public var presentedOnePercentLowFPS: Double?
    public var refreshHz: Double?
    /// The last presentation intervals, milliseconds, oldest first (the trace); nil with fewer than two.
    public var presentIntervalsMilliseconds: [Double]?
    public var judderPerSecond: Double?
    public var queueMilliseconds: Double?
    public var renderSyncMilliseconds: Double?
    /// DELOS Tide's generated drawings' GPU time.
    public var generationMilliseconds: Double?
    /// The colour conversion before Sharpen only (its preparation).
    public var colourMilliseconds: Double?

    public init() {}

    /// The figures of [window] and of [frames]' presentations (Android `MediaCodecDecoderRenderer`, the overlay's
    /// `StreamMeasurements`), for a stream at [streamFPS].
    public init(window: AbFrames.Window, frames: AbFrames, streamFPS: Int) {
        decodedFPS = Double(window.decoded) / window.seconds
        decodeMilliseconds = window.decode?.averageMilliseconds
        frameWaitMilliseconds = window.frameWait?.averageMilliseconds
        handOffMilliseconds = window.handOff?.averageMilliseconds
        presentedOnePercentLowFPS = frames.presentedOnePercentLowFPS
        refreshHz = frames.displayHz
        let intervals = frames.presentIntervals
        presentIntervalsMilliseconds = intervals.count >= 2 ? intervals : nil
        judderPerSecond = Self.judder(intervals, fps: streamFPS)
        queueMilliseconds = window.queue?.averageMilliseconds
        renderSyncMilliseconds = window.renderSync?.averageMilliseconds
    }

    /// Missed frame opportunities per second, estimated from validated presentation intervals rather than display refresh
    /// repeats (Android `statsJudder`): an interval of n frame times missed n − 1.
    public static func judder(_ intervals: [Double], fps: Int) -> Double? {
        guard intervals.count >= 2, fps > 0 else { return nil }
        var duration = 0.0
        var missed = 0
        for interval in intervals {
            duration += interval
            missed += max(0, Int((interval * Double(fps) / 1000).rounded()) - 1)
        }
        return Double(missed) * 1000 / duration
    }
}

/// A console stream's figures since it started (Android `ConsoleStats`): the bitrate the console aims at (its connection
/// quality message; nil before the first), frames FEC repaired and lost, and how often the picture waited for a keyframe.
public struct ConsoleStatistics: Sendable, Equatable {
    public var targetKbps: Int?
    public var repairedFrames: Int
    public var lostFrames: Int
    public var keyframeWaits: Int
    /// FEC repairs per second since the previous reading; nil on the first.
    public var repairedPerSecond: Double?

    public init(targetKbps: Int?, repairedFrames: Int, lostFrames: Int, keyframeWaits: Int) {
        self.targetKbps = targetKbps
        self.repairedFrames = repairedFrames
        self.lostFrames = lostFrames
        self.keyframeWaits = keyframeWaits
    }
}
