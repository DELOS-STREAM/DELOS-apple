import CoreMedia
import QuartzCore
import Foundation
import Synchronization

/// Actual presentation telemetry, never enqueue/decode submission counts. Metal renderers can adopt this additively.
public protocol VideoPresentationProgress: Sendable {
    func presentationCounters() async -> VideoPresentationCounters?
}

/// Five seconds of arriving frames without renderer progress. Network silence is not a decoder failure.
public struct DecoderWatchdog: Sendable {
    private let timeout: UInt64
    private var previousArrival: UInt64?
    private var previousPresentation: Int?
    private var previousTime: UInt64?
    private var stalledSince: UInt64?

    public init(timeoutNanoseconds: UInt64 = 5_000_000_000) { timeout = timeoutNanoseconds }
    public mutating func reset() {
        previousArrival = nil; previousPresentation = nil; previousTime = nil; stalledSince = nil
    }
    /// The renderer's progress: pictures it accounted for as shown, plus the pictures its decoder put out when it reports
    /// them. DELOS Tide queues only new pictures, so in a still scene every decoded picture repeats the last one and none
    /// is shown: the decoder is not stuck, and flushing it then cost a keyframe wait about every seven seconds on a
    /// PlayStation stream (DELOS-android #276). Nil when the counters are missing or inconsistent.
    public static func progress(_ counters: VideoPresentationCounters?) -> Int? {
        guard let counters, counters.totalFrames >= 0, counters.droppedFrames >= 0,
              counters.totalFrames >= counters.droppedFrames, (counters.decodedFrames ?? 0) >= 0 else { return nil }
        return counters.totalFrames - counters.droppedFrames + (counters.decodedFrames ?? 0)
    }
    /// Returns true once per timeout while an observable stall continues.
    public mutating func observe(arrivedFrames: UInt64, presentedFrames: Int?, now: UInt64) -> Bool {
        defer { previousArrival = arrivedFrames; previousPresentation = presentedFrames; previousTime = now }
        guard let presentedFrames, presentedFrames >= 0,
              let oldArrival = previousArrival, let oldPresentation = previousPresentation,
              let oldTime = previousTime, now >= oldTime,
              arrivedFrames >= oldArrival, presentedFrames >= oldPresentation else {
            stalledSince = previousArrival == nil && arrivedFrames > 0 && presentedFrames == 0 ? now : nil
            return false
        }
        guard arrivedFrames > oldArrival, presentedFrames == oldPresentation else {
            stalledSince = nil
            return false
        }
        let start = stalledSince ?? now
        stalledSince = start
        guard now - start >= timeout else { return false }
        stalledSince = now
        return true
    }
}

/// A decorator: all flushes/IDR answers remain on the core video thread; no work is allocated per frame.
public final class WatchdogVideoRenderer: VideoRenderer {
    private struct State: Sendable {
        var arrivals: UInt64 = 0
        var policy = DecoderWatchdog()
        var recoveryPending = false
        var presentedFrames: Int?
    }
    private let renderer: any VideoRenderer
    private let state = Mutex(State())

    public init(renderer: any VideoRenderer) {
        self.renderer = renderer
    }

    public func enqueue(_ sample: CMSampleBuffer, completeAt: Double?) -> Bool {
        let recover = state.withLock { s in
            s.arrivals &+= 1
            guard s.recoveryPending else { return false }
            s.recoveryPending = false
            s.policy.reset()
            return true
        }
        if recover {
            renderer.flush()
            // VideoOutput maps false to DR_NEED_IDR: the core requests a fresh reference chain from the host.
            return false
        }
        return renderer.enqueue(sample, completeAt: completeAt)
    }
    /// A picture another decoder made (PyroWave's): an arrival like a sample. A stall flushes the renderer, and the picture
    /// is still shown: a PyroWave frame stands alone, there is no reference chain to ask for.
    public func enqueue(decoded pixelBuffer: CVPixelBuffer, sourceTime: Double?, decodeSeconds: Double, completeAt: Double?) -> Bool {
        let recover = state.withLock { s in
            s.arrivals &+= 1
            guard s.recoveryPending else { return false }
            s.recoveryPending = false
            s.policy.reset()
            return true
        }
        if recover { renderer.flush() }
        return renderer.enqueue(decoded: pixelBuffer, sourceTime: sourceTime, decodeSeconds: decodeSeconds, completeAt: completeAt)
    }
    public func setHDR(_ active: Bool) { renderer.setHDR(active) }
    public func flush() {
        state.withLock { $0 = State() }
        renderer.flush()
    }

    // The rest is the wrapped renderer's: the view and the statistics talk to the original, the decorator only sits on
    // the core's video thread.
    public var name: String { renderer.name }
    public func presentationCounters() async -> VideoPresentationCounters? { await renderer.presentationCounters() }
    public func cumulativeCounters() async -> VideoPresentationCounters? { await renderer.cumulativeCounters() }
    public func screenshotBuffer() -> CVPixelBuffer? { renderer.screenshotBuffer() }
    @MainActor public var hostLayer: CALayer { renderer.hostLayer }
    @MainActor public func resize(to bounds: CGRect, scale: CGFloat) { renderer.resize(to: bounds, scale: scale) }
    @MainActor public func attached(to display: VideoDisplay) -> DisplayRefreshPlanner.Plan { renderer.attached(to: display) }
    @MainActor public func detached() { renderer.detached() }
    public func startArrival(duration: Double, hidden: Bool) { renderer.startArrival(duration: duration, hidden: hidden) }
    public func cancelArrival() { renderer.cancelArrival() }
    public func setScaleMode(_ mode: VideoScaleMode) { renderer.setScaleMode(mode) }
    public func setAmbient(_ settings: AmbientSettings) { renderer.setAmbient(settings) }
    public func setUpscaler(_ settings: UpscalerSettings) { renderer.setUpscaler(settings) }
    public func setPearlQuality(_ quality: PearlQuality?) { renderer.setPearlQuality(quality) }
    public func setBlurred(_ blurred: Bool) { renderer.setBlurred(blurred) }
    public var upscalerSettings: UpscalerSettings { renderer.upscalerSettings }
    public var upscalerStatus: UpscalerStatus { renderer.upscalerStatus }
    public var isSupersampling: Bool { renderer.isSupersampling }
    public var supportsFrameGeneration: Bool { renderer.supportsFrameGeneration }
    public var frameGenerationSettings: FrameGenerationSettings { renderer.frameGenerationSettings }
    public func setFrameGeneration(_ settings: FrameGenerationSettings) { renderer.setFrameGeneration(settings) }
    public var frameBudget: FrameBudgetTally { renderer.frameBudget }

    func observe(_ counters: VideoPresentationCounters?, now: UInt64) {
        let progress = DecoderWatchdog.progress(counters)
        state.withLock { s in
            if let progress, let previous = s.presentedFrames, progress != previous {
                s.recoveryPending = false
            }
            s.presentedFrames = progress
            if s.policy.observe(arrivedFrames: s.arrivals, presentedFrames: progress, now: now) {
                s.recoveryPending = true
            }
        }
    }
}
