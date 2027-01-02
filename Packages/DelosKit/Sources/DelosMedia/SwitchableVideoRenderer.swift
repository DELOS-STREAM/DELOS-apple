import CoreMedia
import CoreVideo
import QuartzCore
import Synchronization

/// Hands every picture its decoder returns to an observer (Picture in Picture's copy of the stream, ``PictureInPictureVideo``).
protocol DecodedPictureSource: AnyObject {
    func observeDecoded(_ body: (@Sendable (CVPixelBuffer) -> Void)?)
}

extension MetalRenderer: DecodedPictureSource {}

/// The renderer of a stream that is being tested (Debug info's Stream test): one that can be replaced between two
/// connections, because frame pacing, asynchronous decoding and the kind of renderer are fixed when a renderer is made. The
/// video view keeps this one's layer, which holds the current renderer's, so the display (and a TV's mode) stays as it is
/// between the phases. Every other stream uses its renderer directly.
///
/// ``replace(with:)`` is called while no connection runs; the new renderer takes over the display, the size and what the
/// stream menu changed.
public final class SwitchableVideoRenderer: VideoRenderer, DecodedPictureSource {
    private struct State {
        var current: any VideoRenderer
        var display: VideoDisplay?
        var layout: (bounds: CGRect, scale: CGFloat)?
        /// What was set while the stream ran; nil: as the renderer was made.
        var scaleMode: VideoScaleMode?
        var ambient: AmbientSettings?
        var upscaler: UpscalerSettings?
        var frameGeneration: FrameGenerationSettings?
        var decoded: (@Sendable (CVPixelBuffer) -> Void)?
    }

    private let state: Mutex<State>
    private nonisolated(unsafe) let container = CALayer()

    @MainActor
    public init(_ renderer: any VideoRenderer) {
        state = Mutex(State(current: renderer))
        container.addSublayer(renderer.hostLayer)
    }

    private var current: any VideoRenderer { state.withLock { $0.current } }

    @MainActor
    public func replace(with next: any VideoRenderer) {
        let (old, now) = state.withLock { s in
            let old = s.current
            s.current = next
            return (old, s)
        }
        (old as? any DecodedPictureSource)?.observeDecoded(nil)
        old.detached()
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        old.hostLayer.removeFromSuperlayer()
        container.addSublayer(next.hostLayer)
        CATransaction.commit()
        if let decoded = now.decoded { (next as? any DecodedPictureSource)?.observeDecoded(decoded) }
        if let mode = now.scaleMode { next.setScaleMode(mode) }
        if let ambient = now.ambient { next.setAmbient(ambient) }
        if let upscaler = now.upscaler { next.setUpscaler(upscaler) }
        if let frameGeneration = now.frameGeneration { next.setFrameGeneration(frameGeneration) }
        if let layout = now.layout { next.resize(to: layout.bounds, scale: layout.scale) }
        if let display = now.display { _ = next.attached(to: display) }
    }

    /// The mode the display runs, for the test's log; nil before the view is in a window.
    public var displayText: String? {
        state.withLock { $0.display }.map {
            "\($0.currentMode.width)x\($0.currentMode.height)/\(StreamTestRecorder.number($0.currentRefreshRate))Hz"
        }
    }

    func observeDecoded(_ body: (@Sendable (CVPixelBuffer) -> Void)?) {
        let renderer = state.withLock { s in
            s.decoded = body
            return s.current
        }
        (renderer as? any DecodedPictureSource)?.observeDecoded(body)
    }

    // MARK: The current renderer's

    public var name: String { current.name }
    public func enqueue(_ sample: CMSampleBuffer, completeAt: Double?) -> Bool { current.enqueue(sample, completeAt: completeAt) }
    public func enqueue(decoded pixelBuffer: CVPixelBuffer, sourceTime: Double?, decodeSeconds: Double, completeAt: Double?) -> Bool {
        current.enqueue(decoded: pixelBuffer, sourceTime: sourceTime, decodeSeconds: decodeSeconds, completeAt: completeAt)
    }
    public func setHDR(_ active: Bool) { current.setHDR(active) }
    public func flush() { current.flush() }
    public func presentationCounters() async -> VideoPresentationCounters? { await current.presentationCounters() }
    public func cumulativeCounters() async -> VideoPresentationCounters? { await current.cumulativeCounters() }
    public func screenshotBuffer() -> CVPixelBuffer? { current.screenshotBuffer() }
    @MainActor public var hostLayer: CALayer { container }

    @MainActor public func resize(to bounds: CGRect, scale: CGFloat) {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        container.frame = bounds
        CATransaction.commit()
        let renderer = state.withLock { s in
            // The renderer's layer lies in the container, which has the place
            s.layout = (CGRect(origin: .zero, size: bounds.size), scale)
            return s.current
        }
        renderer.resize(to: CGRect(origin: .zero, size: bounds.size), scale: scale)
    }

    @MainActor public func attached(to display: VideoDisplay) -> DisplayRefreshPlanner.Plan {
        let renderer = state.withLock { s in
            s.display = display
            return s.current
        }
        return renderer.attached(to: display)
    }

    @MainActor public func detached() {
        let renderer = state.withLock { s in
            s.display = nil
            return s.current
        }
        renderer.detached()
    }

    public func startArrival(duration: Double, hidden: Bool) { current.startArrival(duration: duration, hidden: hidden) }
    public func cancelArrival() { current.cancelArrival() }

    public func setScaleMode(_ mode: VideoScaleMode) {
        state.withLock { s in
            s.scaleMode = mode
            return s.current
        }.setScaleMode(mode)
    }

    public func setAmbient(_ settings: AmbientSettings) {
        state.withLock { s in
            s.ambient = settings
            return s.current
        }.setAmbient(settings)
    }

    public func setUpscaler(_ settings: UpscalerSettings) {
        state.withLock { s in
            s.upscaler = settings
            return s.current
        }.setUpscaler(settings)
    }

    public func setFrameGeneration(_ settings: FrameGenerationSettings) {
        state.withLock { s in
            s.frameGeneration = settings
            return s.current
        }.setFrameGeneration(settings)
    }

    public func setPearlQuality(_ quality: PearlQuality?) { current.setPearlQuality(quality) }
    public func setBlurred(_ blurred: Bool) { current.setBlurred(blurred) }
    public var upscalerSettings: UpscalerSettings { current.upscalerSettings }
    public var upscalerStatus: UpscalerStatus { current.upscalerStatus }
    public var isSupersampling: Bool { current.isSupersampling }
    public var supportsFrameGeneration: Bool { current.supportsFrameGeneration }
    public var frameGenerationSettings: FrameGenerationSettings { current.frameGenerationSettings }
    public var frameBudget: FrameBudgetTally { current.frameBudget }
    public var abFrames: AbFrames? { current.abFrames }
    public var reportsPresentation: Bool { current.reportsPresentation }
}
